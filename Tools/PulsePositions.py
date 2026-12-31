"""Compare pulse slot hypotheses offline, without printing readings or timestamps.

Pass one or more overlapping Swan archives from the same ring and calibration,
in JSON or CSV format. Add ordered .bin captures from that ring if available.
Pass captures oldest first to compare the first and last stored transfers.
"""
import argparse
from bisect import bisect_right
from collections import Counter, defaultdict
from pathlib import Path

from PulseSignal import records
from SignalReport import frames, stored_groups

WIDTHS = (9, 9.5, 10, 10.5, 11, 60)
WINDOW = 120


def samples(paths):
    for path in paths:
        if path.suffix.lower()==".bin" or path.name.endswith(".bin.json"):
            for frame in frames(path):
                if frame:
                    yield {"frame":frame}
        else:
            yield from records(path)


def retained(previous,current):
    """Compare payloads at identical original timestamps, counting conflicts separately."""
    def payloads(items):
        _,chunks = observations({"frame":b} for b in items if b)["wire"]
        return chunks
    a,b = payloads(previous),payloads(current)
    counts=Counter()
    for k in a.keys()|b.keys():
        if len(a.get(k,()))>1 or len(b.get(k,()))>1:
            counts["ambiguous"]+=1
        elif k not in a:
            counts["new"]+=1
        elif k not in b:
            counts["absent"]+=1
        elif a[k]==b[k]:
            counts["identical"]+=1
        else:
            counts["changed"]+=1
    return counts


def transfer_report(paths):
    first=last=None
    for path in paths:
        if path.suffix.lower()!=".bin" and not path.name.endswith(".bin.json"):
            continue
        items=frames(path)
        if any(len(b)!=20 for b in items) or stored_groups(items)[:2]!=(1,1):
            continue
        if first is None:
            first=items
        else:
            last=items
    if last is not None:
        counts=retained(first,last)
        print("First vs last complete transfer in argument order: " + ", ".join(
            f"{key}={counts[key]}" for key in ("identical","changed","new","absent","ambiguous")))


def observations(rows):
    """Never compare a BLE wall timestamp against a phone receipt timestamp."""
    groups = {name: (defaultdict(set), defaultdict(set)) for name in ("legacy", "wire")}
    for row in rows:
        if row.get("starter"):
            continue
        frame = row.get("frame")
        if frame:
            if len(frame) != 20:
                continue
            pulses, chunks = groups["wire"]
            if frame[0] == 0x14 and 0 < frame[5] < 255:
                target, start, value = pulses, 1, frame[5]
            elif frame[:2] == b"\x16\xa0":
                target, start, value = chunks, 2, frame[8:]
            else:
                continue
            stamp = int.from_bytes(frame[start:start+4], "little")
            if stamp not in (0, 0xffffffff):
                target[stamp].add(value)
        else:
            pulses, chunks = groups["legacy"]
            if row.get("oxygen") is None and 0 < (row.get("pulse") or 0) < 255:
                pulses[row["date"]].add(row["pulse"])
            if len(row.get("raw") or []) == 12:
                chunks[row["date"]].add(bytes(row["raw"]))
    return groups


def compare(pulses, chunks):
    """Hold the matched population fixed at 120 s for all width hypotheses."""
    starts = sorted(chunks)
    results = Counter()
    touched = set()
    for stamp, readings in pulses.items():
        lo = bisect_right(starts, stamp - WINDOW)
        hi = bisect_right(starts, stamp)
        if lo == hi:
            results["unmatched"] += 1
            continue
        start = starts[lo]
        if hi - lo != 1 or len(chunks[start]) != 1 or len(readings) != 1:
            results["ambiguous"] += 1
            continue
        payload = next(iter(chunks[start]))
        pulse = next(iter(readings))
        ranked = Counter(payload).most_common()
        if len(ranked) > 1 and ranked[0][1] == ranked[1][1]:
            results["tied mode"] += 1
            continue
        touched.add(start)
        modal = ranked[0][0] == pulse
        categories = ["all"]
        if len(ranked) > 1:
            categories.append("varying")
            if not modal:
                categories.append("nonmodal")
        for label in categories:
            results[label] += 1
            results[label, "mode"] += modal
            results[label, "any"] += pulse in payload
            for width in WIDTHS:
                index = int((stamp - start) // width)
                if index < len(payload):
                    results[label, width] += payload[index] == pulse
                else:
                    results[label, width, "outside"] += 1
    results["distinct chunks"] = len(touched)
    return results


def report(rows):
    for name, (pulses, chunks) in observations(rows).items():
        values = compare(pulses, chunks)
        print("Legacy phone dates (pulse only)" if name == "legacy"
              else "Original ring timestamps (0x14 and 0x16 A0)")
        if name=="wire":
            earlier = compare(pulses,{t-WINDOW:v for t,v in chunks.items()})
            print(f"  {len(pulses)} unique live timestamps. Scorable as start: {values['all']}, as end: {earlier['all']}")
        print(f"  {values['distinct chunks']} distinct matched chunks, "
              f"{values['unmatched']} unmatched, {values['ambiguous']} ambiguous, "
              f"{values['tied mode']} tied modes")
        for label in ("all", "varying", "nonmodal"):
            if values[label]:
                print(f"  {label} n={values[label]}, mode={values[label,'mode']}, "
                      f"any position={values[label,'any']}")
                print("    " + "  ".join(
                    f"{w:g}s={values[label,w]} ({values[label,w,'outside']} out)" for w in WIDTHS))
    print("Fixed 120-second windows. Out-of-range predictions count as misses.")
    print("Only varying chunks discriminate positions. Slot spacing cannot establish sensor cadence.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archives", type=Path, nargs="+")
    args = parser.parse_args()
    report(samples(args.archives))
    transfer_report(args.archives)
