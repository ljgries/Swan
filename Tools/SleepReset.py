"""Test fixed daily reset times for the candidate 0x03 sleep counter.

Run python3 -B Tools/SleepReset.py archive.json [another.json or export.csv].
Combine captures from the same ring only. Only raw device wall times are used.
"""
import argparse
from bisect import bisect_left, bisect_right
from itertools import accumulate, chain
from pathlib import Path

from PulseSignal import records

DAY = 86400
BLOCK = 900


def observations(rows):
    """Deduplicate overlapping captures, refusing contradictory device timestamps."""
    counters, blocks = {}, {}
    for row in rows:
        frame = row.get("frame", b"")
        if len(frame) != 20 or frame[0] not in (3, 0x11):
            continue
        t = int.from_bytes(frame[1:5], "little")
        if t in (0, 0xffffffff):
            continue
        if frame[0] == 3:
            target = counters
            value = int.from_bytes(frame[17:20], "little")
            if value > DAY:
                raise ValueError("Candidate counter exceeds one day. Check the device format.")
        else:
            target = blocks
            value = frame[5:]
        if target.setdefault(t, value) != value:
            raise ValueError("Conflicting packets for one ring timestamp. Analyze clock epochs separately.")
    starts = sorted(blocks)
    if any(b-a < BLOCK for a, b in zip(starts, starts[1:])):
        raise ValueError("Overlapping sleep blocks could double count time. Check the archive.")
    return counters, blocks


def candidates(counters, blocks):
    """Return all matching minutes since midnight, assuming block start timestamps."""
    starts = sorted(blocks)
    durations = (60 * sum(code in (40, 99) for code in blocks[t]) for t in starts)
    prefix = list(accumulate(durations, initial=0))
    # A block ending at the observation time counts. A block crossing a reset
    # belongs to the previous window and does not contribute to this one.
    remaining = set(range(1440))
    for t, observed in counters.items():
        end = bisect_right(starts, t-BLOCK)
        def matches(minute):
            reset = t - (t - 60*minute) % DAY
            first = bisect_left(starts, reset, 0, end)
            return prefix[end] - prefix[first] == observed
        remaining = {m for m in remaining if matches(m)}
        if not remaining:
            break
    return sorted(remaining)


def ranges(minutes):
    """Format sorted candidates as inclusive, non-wrapping clock ranges."""
    def clock(m):
        return f"{m//60:02d}:{m%60:02d}"
    spans = []
    for m in minutes:
        if spans and m == spans[-1][1]+1:
            spans[-1][1] = m
        else:
            spans.append([m,m])
    return ", ".join(clock(a) if a == b else f"{clock(a)}–{clock(b)}" for a,b in spans)


def report(rows):
    counters, blocks = observations(rows)
    zeros = sum(n == 0 for n in counters.values())
    print(f"{len(counters)} distinct counter timestamps including {zeros} zeros, "
          f"{len(blocks)} distinct sleep blocks.")
    if not counters or not blocks:
        print("Insufficient data. Both 0x03 and 0x11 frames are required.")
        return
    unknown = sum(code not in (0,40,99) for data in blocks.values() for code in data)
    print(f"Counting only completed blocks and codes 40 and 99. Unknown slots skipped: {unknown}.")
    matches = candidates(counters, blocks)
    if matches:
        print(f"{len(matches)}/1440 matching daily reset minutes in ring time (inclusive): {ranges(matches)}")
        print("A fit assumes complete history and a fixed reset. It cannot establish the actual rule.")
    else:
        print("No exact fit. Check for delayed blocks, missing history, clock changes or a different reset rule.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path, nargs="+")
    args = parser.parse_args()
    try:
        report(chain.from_iterable(records(path) for path in args.archive))
    except ValueError as error:
        parser.error(str(error))
