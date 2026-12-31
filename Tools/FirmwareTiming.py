"""Check the V138 candidate timer within one uninterrupted ring clock epoch.
Pass startup .bin files from the same ring. Hold out the latest for prediction.
"""
import argparse
import json
import math
from pathlib import Path
from statistics import median
from SignalReport import frames, number


def observation(items):
    identities = [b for b in items if len(b)==20 and b[0]==12]
    # Some sessions include later activity polls. Only pair the first after identity.
    if len(identities)!=1:
        raise ValueError("Expected one identity per capture")
    tail = items[items.index(identities[0])+1:]
    clocks = [number(b,1) for b in tail if len(b)==20 and b[0]==3]
    if not clocks:
        raise ValueError("Missing subsequent activity timestamp")
    b = identities[0]
    if b[1:3]!=bytes.fromhex("8a00") or b[9:13]!=bytes.fromhex("3a002a00"):
        raise ValueError("Unexpected firmware")
    return clocks[0], int.from_bytes(b[13:16],"little")


def check(points):
    points = sorted(set(points))
    if len(points)<3:
        raise ValueError("Need three or more distinct snapshots")
    t,v = points[0]
    if points[-1][0]==t or points[-1][0]-t >= 2**24/1000 or any(y<x for (_,x),(_,y) in zip(points,points[1:])):
        raise ValueError("Split the interval at possible wraps or resets")
    offsets = [x-1000*s for s,x in points]
    base = median(offsets[:-1])
    print(len(points),"snapshots over",points[-1][0]-t,"seconds")
    print("Observed counts/s",round((points[-1][1]-v)/(points[-1][0]-t),3))
    print("Largest absolute training error (ms)",max(abs(x-base) for x in offsets[:-1]))
    print("Final prediction error (ms)",offsets[-1]-base)


def timed_point(path):
    """Use the host arrival of the identity itself, independent of ring wall time."""
    items = frames(path)
    _,tick = observation(items)
    stamps = json.loads(path.with_name("received-ms.json").read_text())
    if len(stamps)!=len(items) or any(not math.isfinite(x) for x in stamps) or any(
            a>b for a,b in zip(stamps,stamps[1:])):
        raise ValueError("Unusable arrival timestamps")
    index = next(i for i,b in enumerate(items) if b[0]==12)
    return stamps[index], tick


def host_errors(points, training):
    """Fix the baseline before evaluating new captures. Units are milliseconds."""
    points = sorted(set(points))
    if not 3<=training<len(points):
        raise ValueError("Need at least three baseline captures plus one new capture")
    if points[-1][0]-points[0][0]>=2**24 or any(
            a>=b or x>=y for (a,x),(b,y) in zip(points,points[1:])):
        raise ValueError("Use a single monotonic interval without resets or wraps")
    offsets = [stamp-ticks for stamp,ticks in points]
    center = median(offsets[:training])
    return [v-center for v in offsets[:training]], [v-center for v in offsets[training:]]


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths",type=Path,nargs="+")
    parser.add_argument("--host-baseline",type=int,help="Use first N timed snapshots as the fixed baseline")
    args=parser.parse_args()
    try:
        if args.host_baseline is None:
            check(observation(frames(p)) for p in args.paths)
        else:
            points=[timed_point(p) for p in args.paths if p.with_name("received-ms.json").exists()]
            training,errors=host_errors(points,args.host_baseline)
            print("Untimed captures excluded:",len(args.paths)-len(points))
            print("Baseline spread (ms):",round(max(training)-min(training),2))
            print("Arrival minus prediction (ms):",[round(x,2) for x in errors])
    except (OSError,ValueError) as error:
        parser.error(str(error))
