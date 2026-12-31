"""Compare unmodified ring timestamps in a private Swan archive or exported CSV."""
import argparse
import csv
import os
from datetime import datetime, timezone
from collections import Counter, defaultdict
from bisect import bisect_right
from pathlib import Path
from PulseSignal import records

DAY = 86400

def stamp(frame):
    start = 2 if frame[0] == 0x16 else 1
    return int.from_bytes(frame[start:start+4], "little")

def clock_windows(counters):
    """Estimate sample times only between successive stable live readings."""
    windows = defaultdict(list)
    ordered = sorted(counters)
    for (start,a,_),(stop,b,_) in zip(ordered,ordered[1:]):
        if 0 < b-a <= 3600 and 0 < stop-start and abs((stop-start)-(b-a)) <= 5:
            for hour in range(a//3600,b//3600+1):
                windows[hour].append((a,b,start))
    def estimate(t):
        matches = [start+t-a for a,b,start in windows.get(t//3600,()) if a <= t < b]
        return matches[0] if len(matches)==1 else None
    return estimate

def export_alignment(path, chunks, estimate):
    """Write a separate private review table. Never modify the source archive."""
    def utc(epoch):
        return datetime.fromtimestamp(epoch, timezone.utc).isoformat(timespec="milliseconds")
    with os.fdopen(os.open(path, os.O_CREAT | os.O_WRONLY | os.O_EXCL, 0o600), "w", newline="") as file:
        writer = csv.writer(file)
        writer.writerow(["ring_wall_seconds","stored_utc","estimated_utc","shift_seconds","status"])
        for k,values in sorted(chunks.items()):
            inferred = estimate(k) if len(values)==1 else None
            for _,stored in sorted(values):
                if inferred is None:
                    writer.writerow([k,utc(stored),"","","conflicting chunks" if len(values)>1 else "no unique stable window"])
                else:
                    shift = inferred-stored
                    writer.writerow([k,utc(stored),utc(inferred),round(shift,3),
                                     "review shift" if abs(shift)>90 else "aligned"])

def audit(rows, alignment=None):
    # Use ring wall time throughout. A later phone calibration may have shifted
    # imported samples by hours, even though the original clocks matched.
    blocks, chunks = defaultdict(set), defaultdict(set)
    counters, pulses = [], []
    for row in rows:
        f = row.get("frame", b"")
        if len(f) != 20 or stamp(f) in (0, 0xffffffff):
            continue
        t = stamp(f)
        if f[0] == 0x11:
            blocks[t].add(f[5:])
        elif f[0] == 3:
            counters.append((row["date"], t, int.from_bytes(f[17:], "little")))
        elif f[:2] == b"\x16\xa0":
            chunks[t].add((f[8:],row["date"]))
        elif f[0] == 0x14 and 0 < f[5] < 255:
            pulses.append((row["date"], t, f[5]))
    out = Counter()
    totals = Counter()
    for phone, t, n in sorted(counters):
        if n == 0:
            out["zero counters"] += 1
            continue
        if n > DAY:
            out["out of range"] += 1
            continue
        # Compare only completed blocks in the same noon-to-noon window.
        start = (t - DAY//2)//DAY*DAY + DAY//2
        seen = [v for k,v in blocks.items() if start <= k and k+900 <= t]
        if not seen or any(len(v)!=1 for v in seen):
            out["missing or conflicting block history"] += 1
            continue
        seconds = 60*sum(b in (40,99) for v in seen for b in next(iter(v)))
        totals[n,seconds] += 1
    estimate = clock_windows(counters)
    if alignment is not None:
        export_alignment(alignment,chunks,estimate)
    starts = sorted(chunks)
    for k,values in chunks.items():
        inferred = estimate(k)
        if len(values)==1 and inferred is not None:
            _,stored = next(iter(values))
            out["chunks between stable anchors"] += 1
            out["chunks shifted over 90s"] += abs(inferred-stored)>90
    for phone,t,value in pulses:
        options = [(k,chunks[k]) for k in starts[bisect_right(starts,t-120):bisect_right(starts,t)]]
        if len(options)!=1 or len(options[0][1])!=1:
            out["no unique pulse window"] += 1
            continue
        k,v = options[0]
        payload,stored = next(iter(v))
        out["pulse windows"] += 1
        if len(set(payload))==1:
            out["constant windows"] += 1
            out["constant value matches"] += value == payload[0]
        else:
            out["varying windows"] += 1
            out["value present anywhere"] += value in payload
        out["stored time mismatch over 90s"] += abs((phone-stored)-(t-k)) > 90
        inferred = estimate(k)
        if inferred is not None:
            out["pulse windows with clock anchors"] += 1
            out["anchor alignment within 5s"] += abs((phone-inferred)-(t-k)) <= 5
    return totals,out

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive",type=Path)
    parser.add_argument("--alignment",type=Path,help="Create a private CSV of candidate 0x16 timestamps")
    args = parser.parse_args()
    totals,counts = audit(records(args.archive),args.alignment)
    for (device,blocks),n in sorted(totals.items()):
        print(f"0x03 candidate {device}s vs completed 0x11 {blocks}s in {n} snapshots")
    for label,n in sorted(counts.items()):
        print(label,n)
