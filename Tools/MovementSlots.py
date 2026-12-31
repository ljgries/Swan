"""Check 0x10 slot ordering against 0x03 counters without printing personal readings.

Run python3 -B Tools/MovementSlots.py archive.json or supply a Swan CSV.
Use one ring per run. Calculations use device wall seconds, without applying
the phone's current clock offset to historical data.
"""
import argparse
from bisect import bisect_right
from collections import defaultdict
from itertools import accumulate
from pathlib import Path

from PulseSignal import records

DAY = 86400


def observed(rows):
    blocks, counters = {}, {}
    for row in rows:
        f = row.get("frame", b"")
        if len(f) != 20 or f[0] not in (3, 0x10):
            continue
        t = int.from_bytes(f[1:5], "little")
        if t in (0, 0xffffffff):
            continue
        if f[0] == 0x10:
            if t % 900:
                raise ValueError("Movement timestamps are off the quarter-hour grid.")
            if blocks.setdefault(t, f[5:]) != f[5:]:
                raise ValueError("Conflicting movement blocks. Analyze clock epochs separately.")
        else:
            steps = int.from_bytes(f[5:9], "little")
            distance = int.from_bytes(f[9:13], "little")
            key = row["date"], t
            if counters.setdefault(key, (steps,distance)) != (steps,distance):
                raise ValueError("Conflicting live counters at one timestamp.")
    # The phone timestamp is used only to detect clock discontinuities.
    periods = []
    previous = None
    for phone,t in sorted(counters):
        offset = phone - t
        if previous is None or abs(offset-previous) > 90:
            periods.append([])
        periods[-1].append((t,*counters[phone,t]))
        previous = offset
    return blocks, periods


def cumulative(blocks, reverse):
    # Group by the packet's own ring day for all models so changing the
    # slot hypothesis cannot change which observations are scored.
    days = defaultdict(list)
    for t,payload in sorted(blocks.items()):
        for i,count in enumerate(payload[::-1] if reverse else payload):
            if count:
                days[t//DAY].append((t+i*60,count))
    result = {}
    for day,slots in days.items():
        times,values = zip(*slots)
        result[day] = times, list(accumulate(values, initial=0))
    return result


def score(series, observations, shift=0):
    """Bracket each live counter by complete slots and the open minute."""
    fits = exact = 0
    for t,steps,_ in observations:
        times,prefix = series[t//DAY]
        low = prefix[bisect_right(times,t-shift-60)]
        high = prefix[bisect_right(times,t-shift)]
        fits += low <= steps <= high
        exact += low == high == steps
    return fits, exact


def report(rows):
    blocks, periods = observed(rows)
    series = [cumulative(blocks, reverse) for reverse in (False, True)]
    print(f"{len(blocks)} distinct movement blocks, {sum(map(len,periods))} live observations, "
          f"{len(periods)} clock periods.")
    for index,period in enumerate(periods,1):
        available = [obs for obs in period if obs[0]//DAY in series[0]]
        n = len(available)
        print(f"Period {index}: {n}/{len(period)} polls on days with nonzero movement blocks.")
        if not n:
            continue
        meters = sum(distance == steps*7//8 for _,steps,distance in available)
        print(f"Distance matches floor(7 × steps / 8) in {meters}/{n} polls.")
        for name,data in zip(("Forward","Reversed"),series):
            for interpretation,shift in (("start",0),("end",-900)):
                fits,exact = score(data,available,shift)
                print(f"{name}, timestamp as {interpretation}: {fits}/{n} in range, {exact} exact without ambiguity.")
            shifts = [m for m in range(-15,16) if score(data,available,m*60)[0]==n]
            matches = "all 31 (no timing discrimination)" if len(shifts) == 31 else str(shifts)
            print(f"{name} whole-minute shifts fitting every poll within ±15 min: {matches}")
    print("Assumes complete ring-day history, treating absent blocks as zero. "
          "Clock periods split on offset jumps over 90s. Repeated polls are correlated. "
          "An interval fit does not establish second-level timing or step accuracy.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive",type=Path)
    args = parser.parse_args()
    try:
        report(records(args.archive))
    except ValueError as error:
        parser.error(str(error))
