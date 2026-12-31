"""Compare daily update schedules for 0x13's candidate active-minute field.

Run python3 -B Tools/BatchIntervals.py capture.bin [more.bin ...] for one ring.
Periods restart at ring midnight. A phase of 4 for a 10-minute period means
updates at minute 4, 14, 24, etc. The day starts at zero before the first tick.
"""
import argparse
from collections import defaultdict
from pathlib import Path

from SignalReport import frames, movement_checks, number

DAY = 86400


def checkpoints(captures):
    """Use each capture's own completed history, then check cross-capture consistency."""
    by_day = defaultdict(dict)
    excluded = set()
    for capture in captures:
        observations = {}
        _, conflicts = movement_checks(capture, observations=observations)
        excluded.update(conflicts)
        for t, (steps, count, summary) in observations.items():
            day = t // DAY
            # movement_checks has rejected conflicting completed prefixes and
            # required that their step sum agree with the contemporaneous 0x03.
            slots = {}
            for frame in capture:
                if len(frame) != 20 or frame[0] != 0x10:
                    continue
                start = number(frame, 1)
                if start // DAY != day or not 0 < start <= t:
                    continue
                for i, value in enumerate(frame[5:]):
                    end = start + 60*(i+1)
                    if value and end <= t:
                        slots[end] = value
            sample = tuple(sorted(slots.items())), summary
            if (len(slots) != count or sum(slots.values()) != steps
                    or by_day[day].setdefault(t, sample) != sample):
                excluded.add(day)

    result = []
    for day, samples in sorted(by_day.items()):
        last = max(samples)
        final = samples[last][0]
        if any(slots != tuple(pair for pair in final if pair[0] <= t)
               for t,(slots,_) in samples.items()):
            excluded.add(day)
        if day in excluded:
            continue
        for t,(slots,summary) in sorted(samples.items()):
            result.append((t, tuple(end % DAY for end,_ in slots), summary))
    return result, excluded


def fits(samples, period, phase, lag=0, jitter=0):
    """Allow independent receipt jitter about a fixed publication lag, in seconds."""
    if not samples:
        return False
    interval = period*60
    for stamp, ends, summary in samples:
        n, remainder = divmod(summary,60)
        if remainder or n > len(ends):
            return False
        # The last published tick must cover exactly n occupied slots.
        lo = ends[n-1] if n else 0
        hi = ends[n]-1 if n < len(ends) else DAY-1
        t = stamp % DAY - lag
        first = max(0, t-jitter)
        last = min(DAY-1, t+jitter)
        if last < first:
            return False
        # Receipt jitter may straddle a tick. Check whether any reachable
        # tick lies inside the permissible range, including pre-tick zero.
        if lo == 0 and first < phase*60:
            continue
        limit = min(last,hi)
        tick = limit - (limit - phase*60) % interval
        if tick < lo or tick + interval <= first:
            return False
    return True


def sweep(samples, lag=0, jitter=0):
    return {period: [phase for phase in range(period)
                     if fits(samples,period,phase,lag,jitter)]
            for period in range(1,61)}


def next_batch(samples,period=15):
    """Predict a change using only observed, completed slots. No additional movement assumed."""
    if not fits(samples,period,0):
        return None
    t,ends,summary=max(samples)
    boundary=(t//(period*60)+1)*period*60
    if boundary//DAY!=t//DAY:
        return None
    return boundary-t,60*len(ends)-summary


def report(captures, lag=0, jitter=0):
    samples, excluded = checkpoints(captures)
    changes = sum(a//DAY == b//DAY and x != y
                  for (a,_,x),(b,_,y) in zip(samples,samples[1:]))
    print(f"{len(samples)} distinct reconciled timestamps, "
          f"{len({t//DAY for t,_,_ in samples})} ring days, {changes} within-day summary changes, "
          f"{len(excluded)} conflicting days excluded.")
    if not samples:
        print("No usable checkpoints. Supply captures with matching 0x03, 0x10 and 0x13 data.")
        return
    results = sweep(samples,lag,jitter)
    print(f"Fixed publication lag {lag}s, receipt jitter ±{jitter}s. Periods and phases in minutes.")
    print("Midnight-aligned periods:", [p for p,phases in results.items() if 0 in phases])
    print("Fitting periods and all matching phases:",
          {p:phases for p,phases in results.items() if phases})
    forecast = next_batch(samples) if not lag and not jitter else None
    if forecast is not None:
        seconds,delta=forecast
        print(f"15-minute model at latest checkpoint: next boundary in {seconds}s. "
              f"Predicted change {delta:+d}s if no more movement.")
    print("Assumes complete history, 60 seconds per occupied minute and a fixed schedule. "
          "A fit does not establish the actual update rule.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("captures",type=Path,nargs="+")
    parser.add_argument("--lag",type=int,default=0,help="Publication lag in seconds")
    parser.add_argument("--jitter",type=int,default=0,help="Receipt uncertainty in seconds")
    args = parser.parse_args()
    if min(args.lag,args.jitter)<0:
        parser.error("Lag and jitter must be nonnegative.")
    try:
        report((frames(path) for path in args.captures),args.lag,args.jitter)
    except ValueError as error:
        parser.error(str(error))
