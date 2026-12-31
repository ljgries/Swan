"""Offline check for pulse cadence and index consistency. No raw values are printed.

python3 Tools/PulseSignal.py archive.json
python3 Tools/PulseSignal.py Swan.csv
python3 Tools/PulseSignal.py archive.json --capture packets.bin --timezone America/New_York

A "slot" is a hypothesis: a 12-byte chunk may cover 120 seconds. The live
timestamp is when the app received a reading. A numeric match does not prove
independent optical measurements or identify a proprietary algorithm.
"""
import argparse
import base64
from bisect import bisect_right
from collections import Counter, defaultdict
import csv
from datetime import datetime, timezone
from itertools import combinations
import json
from pathlib import Path
from statistics import median
from zoneinfo import ZoneInfo

APPLE_EPOCH = 978307200


def timestamp(value):
    return datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp()


def records(path):
    if path.suffix.lower() == ".csv":
        with path.open(encoding="utf-8-sig", newline="") as source:
            for row in csv.DictReader(source):
                reading = {
                    "date": timestamp(row["timestamp_utc"]),
                    "raw": bytes.fromhex(row.get("unclassified_hex") or "")
                }
                if row.get("original_ring_time_utc"):
                    reading["originalRingDate"] = timestamp(row["original_ring_time_utc"])
                if row.get("ring_frame_hex"):
                    reading["frame"] = bytes.fromhex(row["ring_frame_hex"])
                if row.get("oxygen_progress_utc_hex"):
                    reading["oxygenProgress"] = []
                    for event in row["oxygen_progress_utc_hex"].split("|"):
                        stamp, raw = event.split("=",1)
                        reading["oxygenProgress"].append({
                            "received":timestamp(stamp)-APPLE_EPOCH,
                            "data":base64.b64encode(bytes.fromhex(raw)).decode("ascii")
                        })
                if row.get("activity_summary_hex"):
                    reading["summaryFrame"] = bytes.fromhex(row["activity_summary_hex"])
                for field, column in [
                    ("pulse", "pulse_bpm"), ("oxygen", "oxygen_pct"),
                    ("fatigue", "experimental_fatigue"), ("stress", "experimental_stress"),
                    ("reportedHRV", "experimental_hrv_raw"), ("reportedHRV", "experimental_hrv_ms")
                ]:
                    if row.get(column):
                        reading[field] = int(row[column])
                yield reading
    else:
        archive = json.loads(path.read_bytes())
        for row in archive if isinstance(archive, list) else archive["rows"]:
            if not row.get("starter"):
                row["date"] += APPLE_EPOCH
                if "originalRingDate" in row:
                    row["originalRingDate"] += APPLE_EPOCH
                if row.get("ringFrame"):
                    row["frame"] = base64.b64decode(row["ringFrame"], validate=True)
                if row.get("activitySummary"):
                    row["summaryFrame"] = base64.b64decode(row["activitySummary"], validate=True)
                yield row


def check_capture(rows, packets, zone):
    """Match by ring wall time, allowing for multiple archived epochs."""
    saved = defaultdict(set)
    for row in rows:
        chunk = bytes(row.get("raw") or [])
        if len(chunk) != 12:
            continue
        frame = row.get("frame", b"")
        if len(frame) == 20 and frame[:2] == b"\x16\xa0":
            stamp = int.from_bytes(frame[2:6], "little")
        elif "originalRingDate" in row:
            original = datetime.fromtimestamp(row["originalRingDate"], zone)
            stamp = int(original.replace(tzinfo=timezone.utc).timestamp())
        else:
            continue
        saved[stamp].add(chunk)
    counts = Counter()
    for frame in packets:
        if len(frame) != 20 or frame[:2] != b"\x16\xa0":
            continue
        versions = saved.get(int.from_bytes(frame[2:6], "little"))
        if not versions:
            counts["unmatched"] += 1
        elif len(versions) > 1:
            counts["ambiguous"] += 1
        elif frame[8:] in versions:
            counts["exact"] += 1
        else:
            counts["different"] += 1
    return counts


def check_indices(rows):
    """Check storage fidelity only. This cannot establish the fields' meaning."""
    fields = {"pulse":1, "oxygen":4, "fatigue":5, "stress":6, "reportedHRV":8}
    checked = Counter()
    for row in rows:
        if row.get("oxygen") is None:
            continue
        frame = row.get("frame", b"")
        if len(frame) != 20 or frame[0] != 0x24:
            checked["unavailable"] += 1
            continue
        if all(row.get(k) is None or row[k] == frame[i] for k, i in fields.items()):
            checked["exact"] += 1
        else:
            checked["different"] += 1
    return checked


def packet_profile(rows, zone):
    """Summarize original frames, without printing dates, IDs or sample values."""
    counts = Counter()
    oxygen_values = defaultdict(set)
    phase = Counter()
    starts = set()
    followups = []
    pulses = []
    archived = set()
    for row in rows:
        frame = row.get("frame") or b""
        if len(frame) != 20:
            continue
        if frame[0] == 0x24 and row.get("oxygen") is not None:
            counts["combined"] += 1
            for position in (2, 3, 7):
                oxygen_values[position].add(frame[position])
                counts[f"present_{position}"] += bool(frame[position])
            counts["tail"] += any(frame[9:])
        elif frame[0] == 0x14 and row.get("pulse") is not None:
            counts["direct"] += 1
            counts["direct_agree"] += frame[5] == row["pulse"]
            ring_time = int.from_bytes(frame[1:5], "little")
            local = datetime.fromtimestamp(row["date"], zone)
            delta = local.replace(tzinfo=timezone.utc).timestamp() - ring_time
            counts["close_clock"] += abs(delta) < 3
        elif frame[:2] == b"\x16\xa0":
            start = int.from_bytes(frame[2:6], "little")
            index = frame[6]
            phase[start % 1800, index] += 1
            counts["chunks"] += 1
            counts["payload_agree"] += frame[8:] == bytes(row.get("raw") or [])
            if index == 0:
                starts.add(start)
            else:
                followups.append(start - 120 * index)
            archived.add(row["date"])
        if frame[0] in (0x14, 0x24) and row.get("pulse") is not None:
            pulses.append(row["date"])
    counts["followups"] = len(followups)
    counts["found_starts"] = sum(start in starts for start in followups)
    ordered = sorted(archived)
    for t in pulses:
        i = bisect_right(ordered, t) - 1
        counts["fresh_overlap"] += i >= 0 and t - ordered[i] < 120
    counts["fresh_pulses"] = len(pulses)
    for position, values in oxygen_values.items():
        counts[f"distinct_{position}"] = len(values)
    return counts, phase


def packet_report(rows, zone):
    counts, phase = packet_profile(rows, zone)
    if counts["combined"]:
        print("0x24 unassigned fields: byte / nonzero count / distinct count")
        for i in (2, 3, 7):
            print(i, counts[f"present_{i}"], counts[f"distinct_{i}"])
        print(f"Nonzero bytes after byte 8 in {counts['tail']}/{counts['combined']} frames.")
    if counts["direct"]:
        print(f"0x14: {counts['direct_agree']}/{counts['direct']} match saved pulse;"
              f" {counts['close_clock']} within three seconds of the phone clock.")
    if counts["chunks"]:
        print(f"0x16 A0: {counts['payload_agree']}/{counts['chunks']} intact payloads;"
              f" {counts['found_starts']}/{counts['followups']} follow-ups link to a start.")
        print("Common phases (seconds since half-hour, chunk index, count):",
              [(t, index, n) for (t, index), n in phase.most_common(5)])
        print(f"Live observations with source frames in preserved A0 windows:"
              f" {counts['fresh_overlap']}/{counts['fresh_pulses']}")


def index_directions(rows, index):
    """Compare changing pulse at the same oxygen value; sample pairs overlap."""
    groups = defaultdict(list)
    for row in rows:
        if all(row.get(k) is not None for k in ("oxygen", "pulse", index)):
            groups[row["oxygen"]].append((row["pulse"], row[index]))
    counts = Counter()
    for pairs in groups.values():
        for (p, x), (q, y) in combinations(sorted(pairs), 2):
            if q > p:
                counts["higher" if y > x else "lower" if y < x else "equal"] += 1
    return counts


def aligned(rows, shift=0):
    chunks = {r["date"]: r["raw"] for r in rows if len(r.get("raw") or []) == 12}
    starts = sorted(chunks)
    for row in rows:
        if not row.get("pulse"):
            continue
        timestamp = row["date"] + shift
        i = bisect_right(starts, timestamp) - 1
        if i < 0:
            continue
        age = timestamp-starts[i]
        if age >= 120:
            continue
        yield starts[i], chunks[starts[i]], int(age//10), row["pulse"]


def score(matches):
    placed = sum(chunk[i] == pulse for _, chunk, i, pulse in matches)
    baseline = sum(median(chunk) == pulse for _, chunk, i, pulse in matches)
    reversed_count = sum(chunk[11-i] == pulse for _, chunk, i, pulse in matches)
    absent = sum(pulse not in chunk for _, chunk, i, pulse in matches)
    return len(matches), placed, baseline, reversed_count, absent


def report(rows):
    chunks = [r["raw"] for r in rows if len(r.get("raw") or []) == 12]
    deviations = Counter(12 - max(Counter(block).values()) for block in chunks)
    print(f"Stored chunks {len(chunks)}; constant {deviations[0]}; one nonmodal byte {deviations[1]}")
    overlaps = list(aligned(rows))
    per_chunk = Counter(item[0] for item in overlaps)
    varying = [item for item in overlaps if len(set(item[1])) > 1]
    single = [item for item in varying if per_chunk[item[0]] == 1]
    print(f"Live observations {sum(bool(r.get('pulse')) for r in rows)}; overlapping chunks {len(per_chunk)}")
    print("Subset: observations / 10s slot matches / median matches / reversed matches / absent from chunk")
    for label, group in [("All overlaps", overlaps), ("Varying", varying),
                         ("Varying with only one live observation", single)]:
        print(label + ":", *score(group))
    print("Shift of live timestamp in seconds: matches / overlaps (denominator may change)")
    for lag in [-10, -5, -2, 0, 2, 5, 10]:
        count, exact, *_ = score(list(aligned(rows, lag)))
        print(f"{lag:+d}: {exact}/{count}")
    print("Matches test agreement with ring reports, not independent sensor samples.")
    unique = [(chunk.index(pulse),i) for _, chunk, i, pulse in overlaps if chunk.count(pulse) == 1]
    print(f"Single-occurrence values: {len(unique)}; predicted slot {sum(x == i for x,i in unique)};"
          f" adjacent slot {sum(abs(x-i)==1 for x,i in unique)}")
    checked = check_indices(rows)
    print(f"0x24 saved fields vs source: {checked['exact']} agree, {checked['different']} differ,"
          f" {checked['unavailable']} missing source frames.")
    for index in ("stress", "reportedHRV", "fatigue"):
        by_input = defaultdict(set)
        observed = []
        for row in rows:
            if all(row.get(key) is not None for key in ("pulse", "oxygen", index)):
                by_input[row["pulse"], row["oxygen"]].add(row[index])
                observed.append(row[index])
        conflicts = sum(len(outputs) > 1 for outputs in by_input.values())
        print(f"{index}: {len(observed)} checks; {len(set(observed))} distinct outputs;"
              f" {len(observed)-len(by_input)} repeated pulse/oxygen pairs; {conflicts} conflicting pairs.")
        directions = index_directions(rows, index)
        print("  At equal oxygen and higher pulse, observed index was"
              f" higher {directions['higher']}, lower {directions['lower']}, equal {directions['equal']} times."
              " Pairs share observations.")
    print("Without repeated inputs, there is no direct test of deterministic index mappings.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("readings", type=Path)
    parser.add_argument("--capture", type=Path, help="Ordered raw .bin or .bin.json capture")
    parser.add_argument("--timezone", type=ZoneInfo, help="Recording time zone, default local")
    args = parser.parse_args()
    rows = list(records(args.readings))
    report(rows)
    packet_report(rows, args.timezone)
    if args.capture:
        from SignalReport import frames
        counts = check_capture(rows, frames(args.capture), args.timezone)
        print(f"A0 by original timestamp: {counts['exact']} identical, {counts['different']} changed,"
              f" {counts['ambiguous']} ambiguous, {counts['unmatched']} no corresponding archive row.")
