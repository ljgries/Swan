"""Offline JRING packet checks. No Bluetooth, network, identifiers or individual readings.

    python3 Tools/SignalReport.py capture.bin --readings readings.csv
    python3 Tools/SignalReport.py capture.bin.json --readings archive.json
    python3 Tools/SignalReport.py first.bin --compare second.bin third.bin

Input: concatenated 20-byte notifications or a JSON array of base64 notifications.
Optional readings: Swan CSV or its JSON archive. Pulse checks use the timestamps
already corrected by Swan. Historical group validation needs ordered notifications.
Movement checks prefer the original 0x03 timestamps. For older records without
frames use a single pre-clock-change archive or specify --offset-seconds for a
CSV. --timezone is the recording location, defaulting to the Mac's local zone.
"""

import argparse
import base64
from bisect import bisect_right
from collections import Counter, defaultdict
import csv
from datetime import datetime, timezone
import json
from pathlib import Path
from statistics import median
from zoneinfo import ZoneInfo


def frames(path):
    if path.suffix == ".json":
        items = json.loads(path.read_text())
        if not isinstance(items, list):
            raise ValueError("Expected an ordered list of notifications")
        return [base64.b64decode(x, validate=True) for x in items]
    data = path.read_bytes()
    if len(data) % 20:
        raise ValueError("Truncated binary capture, expected 20-byte records")
    return [data[i:i+20] for i in range(0, len(data), 20)]


def number(frame, offset):
    return int.from_bytes(frame[offset:offset+4], "little")


def stored_groups(records):
    """Only validate complete streams; never invent missing samples."""
    declared = start = index = chunks = expected = complete = transfers = valid = 0
    failed = False
    midnight = None
    for b in list(records) + [b"\x16\xff"]:
        if b[0] != 0x16:
            continue
        if b[1] in (0xf0, 0xff):
            if declared:
                transfers += 1
                if index == declared and chunks == expected and not failed:
                    valid += 1
            declared = b[6] if b[1] == 0xf0 else 0
            start = number(b, 2)
            midnight = start if start % 86400 == 0 else None
            index = chunks = expected = 0
            failed = start in (0,0xffffffff)
        elif b[1] == 0xaa:
            failed |= not declared or b[2] != index+1 or chunks != expected
            index = b[2]
            if midnight is not None:
                failed |= not midnight <= number(b,3) < midnight+86400
            elif index == 1:
                failed |= number(b, 3) != start
            start = number(b, 3)
            failed |= start in (0,0xffffffff)
            expected = b[7]
            chunks = 0
            failed |= not expected
        elif b[1] == 0xa0:
            failed |= not index or b[6] != chunks or chunks >= expected
            failed |= number(b, 2) != start + 120*chunks
            chunks += 1
            complete += 1
    return transfers, valid, complete


def startup_report(items):
    """Match adjacent identity notifications without exposing hardware addresses."""
    stats = Counter()
    configs, times = set(),set()
    for i,b in enumerate(items):
        if len(b)!=20 or b[0]!=0x0c:
            continue
        stats["status"] += 1
        pair = items[i+1:i+3]
        if len(pair)!=2 or any(len(p)!=20 or p[0]!=0xf6 for p in pair):
            continue
        stats["pair"] += 1
        identity = b[3:9]
        match = any(p[1:4]==bytes(3) and p[4:8]==b[1:3]+b[11:13]
                    and other[1:7]==identity for p,other in (pair,pair[::-1]))
        if match and identity not in (bytes(6),bytes([255])*6) and any(b[1:3]) and any(b[11:13]):
            stats["match"] += 1
        if i>0 and i+3<len(items):
            config,activity = items[i-1],items[i+3]
            if len(config)==len(activity)==20 and config[0]==0x20 and activity[0]==3:
                configs.add(config)
                times.add(number(activity,1))
    if stats["status"]:
        print(f"Startup status: {stats['status']}; adjacent F6 pairs: {stats['pair']}; "
              f"build, model and address agree: {stats['match']}")
    if times:
        print(f"Distinct associated 0x20 payloads: {len(configs)}; distinct 0x03 timestamps: {len(times)}")
    return stats


def movement_checks(records, cadence=60, observations=None):
    """Return distinct reconciled states by ring day, plus days with ambiguity."""
    if cadence not in (60,300,900):
        raise ValueError("Use a minute, five minutes or a quarter hour")
    blocks, live, summaries = defaultdict(set), defaultdict(set), defaultdict(set)
    for b in records:
        if len(b)!=20 or b[0] not in (3,0x10,0x13):
            continue
        t = number(b,1)
        if t in (0,0xffffffff):
            continue
        if b[0]==0x10:
            blocks[t].add(b[5:])
        elif b[0]==3:
            live[t].add(number(b,5))
        else:
            summaries[t].add((number(b,9),number(b,13)))
    checked = defaultdict(set)
    conflicts = set()
    previous = {}
    for t in sorted(live):
        day = t//86400
        if len(summaries.get(t,()))>1:
            conflicts.add(day)
            continue
        # Several steps can arrive in one second. No unique pairing is
        # possible for that second, but other checkpoints are still usable.
        if len(live[t])!=1:
            continue
        steps = next(iter(live[t]))
        if steps < previous.get(day,0):
            conflicts.add(day)
        previous[day] = steps
        if t not in summaries or not steps:
            continue
        stamps = [s for s in blocks if s//86400==day and s<=t]
        if any(s%900 for s in stamps):
            conflicts.add(day)
            continue
        # Repeated syncs can extend a partially filled quarter hour. Compare
        # only completed prefixes. A captured open minute may increase later.
        prefixes = [{payload[:min(15,(t-s)//60)] for payload in blocks[s]} for s in stamps]
        if any(len(versions)!=1 for versions in prefixes):
            conflicts.add(day)
            continue
        # Do not count the in-progress minute or any future minute.
        if sum(sum(next(iter(versions))) for versions in prefixes)==steps:
            # The live counter must still reconcile to *all* completed minutes.
            # Only the proposed summary uses the earlier batch boundary.
            cutoff = t-t%cadence
            values = [v for s,versions in zip(stamps,prefixes)
                      for i,v in enumerate(next(iter(versions))) if v and s+(i+1)*60<=cutoff]
            medium,total = next(iter(summaries[t]))
            if observations is not None:
                observations[t] = (steps,len(values),total)
            checked[day].add((steps,len(values),total,medium,tuple(sorted(values))))
    return {day:v for day,v in checked.items() if day not in conflicts}, conflicts


def archived_activity(path):
    """Read paired summaries from Swan archives or CSV, ignoring older unpaired polls."""
    from PulseSignal import records
    for row in records(path):
        live = row.get("frame",b"")
        if len(live)==20 and live[0]==0x10:
            yield live
        if "summaryFrame" not in row:
            continue
        summary = row["summaryFrame"]
        if (len(live)!=20 or live[0]!=3 or len(summary)!=20 or summary[0]!=0x13
                or live[1:5]!=summary[1:5]):
            raise ValueError("Unpaired activity summary")
        yield live
        yield summary


def movement_duration(records):
    """One vote per day. A later match must never erase a mismatch."""
    days,_ = movement_checks(records)
    return sum(all(n*60==seconds for _,n,seconds,_,_ in states)
               for states in days.values()),len(days)


def movement_evidence(records):
    return checkpoint_evidence(*movement_checks(records))


def capture_evidence(captures):
    """Keep each sync's partial history with that sync's live observations."""
    return checkpoint_evidence(*capture_states(captures,60))


def capture_states(captures,cadence):
    days,excluded = defaultdict(set),set()
    for capture in captures:
        states,conflicts = movement_checks(capture,cadence)
        excluded.update(conflicts)
        for day,values in states.items():
            days[day].update(values)
    for day in excluded:
        days.pop(day,None)
    return days,excluded


def cadence_results(captures):
    """Compare fixed hypotheses without treating duplicate polls as new states."""
    periods = (60,300,900)
    states,excluded = set(),set()
    for capture in captures:
        by_period = [{} for _ in periods]
        for period,obs in zip(periods,by_period):
            _,conflicts = movement_checks(capture,period,obs)
            excluded.update(conflicts)
        for t,(steps,_,total) in by_period[0].items():
            predictions = tuple(60*obs[t][1] for obs in by_period)
            states.add((t//86400,steps,total,predictions))
    valid = [s for s in states if s[0] not in excluded]
    return {period:(sum(s[2]==s[3][i] for s in valid),len(valid))
            for i,period in enumerate(periods)}


def checkpoint_evidence(days,conflicts):
    changes = matches = 0
    thresholds = set(range(1,256))
    for states in days.values():
        ordered = sorted(states)
        for _,_,_,field,values in ordered:
            thresholds = {k for k in thresholds if 60*sum(v>=k for v in values)==field}
        for a,b in zip(ordered,ordered[1:]):
            if b[0]>a[0] and b[1]>a[1]:
                changes += 1
                matches += b[2]-a[2]==60*(b[1]-a[1])
    return matches,changes,(sorted(thresholds) if days else []),len(conflicts)


def capture_report(items):
    startup_report(items)
    records = [b for b in items if len(b) == 20]
    print(f"20-byte records: {len(records)}; other lengths: {len(items)-len(records)}")
    print("Packet counts:", " ".join(f"{k:02X}={v}" for k,v in sorted(Counter(b[0] for b in records).items())))
    streams, valid, chunks = stored_groups(records)
    print(f"0x16 streams matching header counts, indices and 120 s spacing: {valid}/{streams}; A0 records: {chunks}")
    print("0x16 FF markers:", sum(b[:2] == b"\x16\xff" for b in records))
    live = {number(b, 1): b for b in records if b[0] == 0x03}
    summary = [b for b in records if b[0] == 0x13]
    if summary:
        hits,n = movement_duration(records)
        print(f"0x13 offset 13 vs 60 × nonzero movement slots: {hits}/{n} reconciled nonzero ring days")
        matched,changed,limits,conflicts = movement_evidence(records)
        print(f"Distinct increases matching duration changes: {matched}/{changed}; excluded conflicting days: {conflicts}")
        if limits:
            print(f"0x13 offset 9: {len(limits)} compatible threshold(s) from {limits[0]} to {limits[-1]} steps/minute. Hypothesis only.")
        paired = [(b,live[number(b,1)]) for b in summary if number(b,1) in live]
        print(f"0x13 summaries with same-time 0x03 records: {len(paired)}/{len(summary)}")
        for pos in (5,9,13):
            changes = len({number(b,pos) for b in summary})
            hits = [sum(number(b,pos)==number(c,i) for b,c in paired) for i in (5,9,13)]
            print(f"0x13 field at {pos}: {changes} distinct; equal to steps, distance, energy: {hits}.")
    movement = {}
    counters = {}
    sleep = {}
    for b in records:
        when = number(b, 1)
        if b[0] == 0x10:
            movement[when] = sum(b[5:])
        elif b[0] == 0x03:
            counters[when] = number(b, 5)
        elif b[0] == 0x11:
            sleep[when] = b[5:]
    days = defaultdict(int)
    for when, steps in movement.items():
        days[when//86400] += steps
    if days:
        missing = max(days)-min(days)+1-len(days)
        print(f"Ring-local dates with movement: {len(days)}; dates skipped within span: {missing}")
    if counters:
        latest = max(counters)
        total = days.get(latest//86400)
        print("Latest live counter vs same-day movement sum:",
              "no blocks" if total is None else "match" if total == counters[latest] else "different")
    sleep_payload_report(sleep, "Capture")


def sleep_coverage(blocks, stored=()):
    """Compare packet availability only. Short gaps can also separate bouts.

    Use original wall-time seconds and noon boundaries for each capture.
    Empty/unknown 0x11 records count as present; never fill missing records.
    """
    result = Counter()
    nights = defaultdict(list)
    for stamp, payload in blocks.items():
        if not stamp or stamp == 0xffffffff or stamp % 900 or len(payload) != 15:
            result["invalid"] += 1
            continue
        nights[(stamp+43200)//86400].append(stamp)
        result["light_slots"] += payload.count(40)
        result["deep_slots"] += payload.count(99)
        result["uniform"] += len(set(payload)) == 1
        result["blocks"] += 1
    result["windows"] = len(nights)
    # A0 timing is provisional. Count overlapping two-minute containers,
    # never treating their contents as sleep evidence.
    overlap = set()
    for stamp in stored:
        overlap.add(stamp//900)
        overlap.add((stamp+119)//900)
    for stamps in nights.values():
        lo, hi = min(stamps), max(stamps)
        for slot in range(lo,hi+1,900):
            result["span"] += 1
            if slot not in blocks:
                result["missing"] += 1
                result["covered_by_a0"] += slot//900 in overlap
    return result


def sleep_payload_report(blocks, source):
    """Only packet bytes can distinguish empty, unknown and mixed-stage slots."""
    values = Counter(code for block in blocks.values() for code in block)
    unknown = {k:v for k,v in values.items() if k not in (0,40,99)}
    mixed = sum(40 in b and 99 in b for b in blocks.values())
    print(f"{source} 0x11 blocks: {len(blocks)}; mixed stages: {mixed}; "
          f"empty slots: {values[0]}; unidentified slots: {sum(unknown.values())}.")
    if unknown:
        print("Unidentified stage frequencies:", " ".join(f"{k:02X}={v}" for k,v in sorted(unknown.items())))
    print("Absence does not prove wakefulness.")


def sleep_records(path, zone):
    """Load original ring time, before adjustment. Skip unsupported and starter records."""
    def wall_time(epoch):
        return int(datetime.fromtimestamp(epoch, zone).replace(tzinfo=timezone.utc).timestamp())

    if path.suffix == ".csv":
        with path.open(encoding="utf-8-sig",newline="") as source:
            for row in csv.DictReader(source):
                frame = bytes.fromhex(row.get("ring_frame_hex") or "")
                orig = row.get("original_ring_time_utc")
                stamp = wall_time(datetime.fromisoformat(orig.replace("Z","+00:00")).timestamp()) if orig else None
                light, deep = row.get("light_min"), row.get("deep_min")
                totals = (int(light),int(deep)) if light and deep else None
                yield stamp, totals, bool(row.get("unclassified_hex")), frame
    else:
        state = json.loads(path.read_text())
        for row in state if isinstance(state,list) else state["rows"]:
            if row.get("starter"):
                continue
            orig = row.get("originalRingDate")
            stamp = wall_time(orig+978307200) if orig is not None else None
            light, deep = row.get("lightMinutes"),row.get("deepMinutes")
            totals = (light,deep) if light is not None and deep is not None else None
            yield stamp, totals, bool(row.get("raw")), base64.b64decode(row.get("ringFrame") or "")


def sleep_stats(records):
    payloads, stages, stored = {}, {}, set()
    for stamp, totals, raw, frame in records:
        if len(frame)==20 and frame[0]==0x11:
            stamp = number(frame,1)
            payloads[stamp] = frame[5:]
        elif len(frame)==20 and frame[:2]==bytes([0x16,0xa0]):
            stamp = number(frame,2)
            raw = True
        if stamp is None or stamp in (0,0xffffffff):
            continue
        if totals is not None:
            stages[stamp] = totals
        if raw:
            stored.add(stamp)

    discrepancies = sum((v.count(40),v.count(99)) != stages.get(t,(0,0)) for t,v in payloads.items())
    stats = Counter(total=len(stages), inconsistent=discrepancies, slots=len(stored))
    for t, stage in stages.items():
        stats["aligned"] += t % 900 == 0
        stats["light"] += stage == (15,0)
        stats["deep"] += stage == (0,15)
        stats["without_frame"] += t not in payloads
        stats["after10"] += 10 <= t//3600%24 < 11
    for stamp in stored:
        # Exploratory split from one JRING archive. This is not a device specification.
        mode = "overnight" if stamp//3600%24 >= 21 or stamp//3600%24 < 10 else "daytime"
        stats[mode] += 1
        if stamp//60%60 in (14,44):
            stats[mode+"_markers"] += 1
    stats.update(sleep_coverage(payloads,stored))
    return stats, payloads


def sleep_report(records):
    stats, payloads = sleep_stats(records)
    if payloads:
        sleep_payload_report(payloads,"Archive")
        print(f"Ring-local noon windows: {stats['windows']}. Quarter-hour packet coverage: "
              f"{stats['blocks']}/{stats['span']} slots between first and last packets; "
              f"{stats['missing']} missing, {stats['covered_by_a0']} overlapping a stored A0 chunk.")
        print(f"Uniform 15-byte packets: {stats['uniform']}; light slots: {stats['light_slots']}; "
              f"deep slots: {stats['deep_slots']}; invalid timestamps or lengths: {stats['invalid']}.")
        print("Packet spans can include separate episodes. Missing intervals are unclassified.")
        print(f"Stage totals inconsistent with packet: {stats['inconsistent']}")
    print(f"Archived stage records: {stats['total']}; quarter-hour aligned: {stats['aligned']}; "
          f"all-light blocks: {stats['light']}; all-deep blocks: {stats['deep']}; "
          f"without packet bytes: {stats['without_frame']}")
    print("Exploratory ring-clock split, stored records starting at :14 or :44: "
          f"21:00–09:59 {stats['overnight_markers']}/{stats['overnight']}, "
          f"10:00–20:59 {stats['daytime_markers']}/{stats['daytime']}. "
          f"Stage records starting 10:00–10:59: {stats['after10']}.")
    print("A change in stored-sample cadence does not establish a sleep cutoff.")


def counter_times(path, offset, zone):
    """Recover wall-clock ring seconds. Never use the phone's date as ring time."""
    def convert(epoch, steps, frame):
        if len(frame) == 20 and frame[0] == 3:
            return number(frame,1), steps
        if offset is None:
            return None, steps
        original = datetime.fromtimestamp(epoch-offset,zone)
        # Apply offset before zone conversion to preserve DST at the source date.
        return int(original.replace(tzinfo=timezone.utc).timestamp()), steps

    if path.suffix == ".csv":
        with path.open(encoding="utf-8-sig", newline="") as source:
            for row in csv.DictReader(source):
                if row.get("steps"):
                    epoch = datetime.fromisoformat(row["timestamp_utc"].replace("Z","+00:00")).timestamp()
                    yield convert(epoch,int(row["steps"]),bytes.fromhex(row.get("ring_frame_hex") or ""))
    else:
        state = json.loads(path.read_text())
        if isinstance(state,dict) and offset is None:
            offset = state.get("offset")
        for row in state if isinstance(state,list) else state["rows"]:
            if row.get("steps") is not None and not row.get("starter"):
                yield convert(row["date"]+978307200,row["steps"],base64.b64decode(row.get("ringFrame") or ""))


def movement_report(items, observations):
    """Test one-minute slot totals, treating missing blocks as zero only for this check."""
    blocks = {number(b,1):b[5:] for b in items if len(b)==20 and b[0]==0x10 and number(b,1)%900==0}
    totals = Counter()
    before = {}
    for t, payload in sorted(blocks.items()):
        day = t//86400
        for i, n in enumerate(payload):
            before[t + 60*i] = totals[day]
            totals[day] += n
    counts = Counter()
    for t, steps in observations:
        if t is None or t//86400 not in totals:
            counts["unaligned"] += 1
            continue
        start = t-t%900
        if start not in blocks:
            counts["missing"] += 1
            continue
        minute = t-t%60
        low = before[minute]
        high = low + blocks[start][(minute-start)//60]
        counts["matched"] += low <= steps <= high
        counts["tested"] += 1
        if high > low:
            counts["active_match"] += low <= steps <= high
            counts["active"] += 1
    if not counts["tested"]:
        print("No live counters aligned with the supplied movement capture. Check time zones and clock changes.")
        return
    print("Live counters inside one-minute step bounds (before through after): "
          f"{counts['matched']}/{counts['tested']}; nonzero slots: {counts['active_match']}/{counts['active']}")
    print(f"Skipped: {counts['unaligned']} outside represented days or without a clock anchor; "
          f"{counts['missing']} without matching movement blocks.")
    print("Assumes earlier missing blocks add no steps. Archived clock offsets can change across resets.")


def readings(path):
    if path.suffix == ".csv":
        with path.open(encoding="utf-8-sig", newline="") as source:
            for row in csv.DictReader(source):
                yield (datetime.fromisoformat(row["timestamp_utc"].replace("Z","+00:00")).timestamp(),
                       int(row["pulse_bpm"]) if row["pulse_bpm"] else None,
                       bytes.fromhex(row["unclassified_hex"]))
    else:
        data = json.loads(path.read_text())
        for row in data if isinstance(data,list) else data["rows"]:
            if not row.get("starter"):
                yield row["date"] + 978307200, row.get("pulse"), bytes(row.get("raw") or [])


def pulse_report(rows, seconds):
    pulses = []
    chunks = {}
    for stamp, pulse, raw in rows:
        if pulse:
            pulses.append((stamp,pulse))
        if len(raw) == 12:
            chunks[stamp] = raw
    starts = sorted(chunks)
    variable = sum(len(set(v)) > 1 for v in chunks.values())
    print(f"A0 chunks with varying values: {variable}/{len(chunks)}")
    results = Counter()
    for stamp,pulse in pulses:
        i = bisect_right(starts,stamp)-1
        if i < 0:
            continue
        slot = int((stamp-starts[i])//seconds)
        if slot >= 12:
            continue
        raw = chunks[starts[i]]
        for name in (["all","varying"] if len(set(raw)) > 1 else ["all"]):
            results[name] += 1
            results[name+"slot"] += pulse == raw[slot]
            results[name+"median"] += pulse == median(raw)
    for name in ["all","varying"]:
        n = results[name]
        print(f"Live pulse matches ({name}): {seconds:g}s slots {results[name+'slot']}/{n}; median {results[name+'median']}/{n}")
    print("A positional match supports a timing hypothesis, not independent samples or a raw optical waveform.")


def main():
    parser = argparse.ArgumentParser(description=__doc__,formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("capture", type=Path)
    parser.add_argument("--compare",type=Path,nargs="+",
                        help="Other ordered captures from the same ring for movement comparison")
    parser.add_argument("--readings", type=Path)
    parser.add_argument("--slot-seconds", type=float, default=10)
    parser.add_argument("--offset-seconds",type=int,help="Swan offset for older live records (phone minus original ring time)")
    parser.add_argument("--timezone",type=ZoneInfo,help="Recording time zone, e.g. America/New_York")
    args = parser.parse_args()
    if not 0 < args.slot_seconds <= 3600:
        parser.error("Supply a positive slot length up to 3600 seconds")
    items = frames(args.capture)
    capture_report(items)
    if args.compare:
        captures = [items]+[frames(path) for path in args.compare]
        matched,total,limits,excluded = capture_evidence(captures)
        print(f"Assuming minute updates: {matched}/{total} changes agree with 0x13 duration; "
              f"{excluded} conflicting days excluded.")
        if limits:
            print(f"Offset 9 compatible thresholds across captures: {limits[0]}–{limits[-1]} steps/minute (unverified).")
        for seconds,(hits,count) in cadence_results(captures).items():
            print(f"0x13 offset 13 assuming {seconds//60}-minute updates: {hits}/{count} reconciled states")
        _,_,batch_limits,_ = checkpoint_evidence(*capture_states(captures,900))
        if batch_limits:
            print(f"Offset 9 assuming 15-minute updates: compatible with {batch_limits[0]}–{batch_limits[-1]} steps/minute (unverified).")
    if args.readings:
        saved = list(archived_activity(args.readings))
        if any(f[0]==0x13 for f in saved):
            for seconds,(hits,count) in cadence_results([saved]).items():
                print(f"Archived 0x13 assuming {seconds//60}-minute updates: {hits}/{count} reconciled states")
        pulse_report(readings(args.readings), args.slot_seconds)
        sleep_report(sleep_records(args.readings,args.timezone))
        movement_report(items, counter_times(args.readings,args.offset_seconds,args.timezone))


if __name__ == "__main__":
    main()
