"""Check coverage of a proposed two-minute session before each ring half hour.
Use only --observe startup.bin captures. No scores, dates or identifiers printed.
"""
import argparse
import json
from pathlib import Path

from SignalReport import frames, number


def window(packets, stamps, requests, info):
    if requests != []:
        raise ValueError("Only use captures with an empty local request log")
    if len(packets)!=len(stamps) or any(b<a for a,b in zip(stamps,stamps[1:])):
        raise ValueError("Missing or unordered receipt times")
    anchors = [(number(b,1),t) for b,t in zip(packets,stamps) if b[0]==3]
    if not anchors or any(s in (0,0xffffffff) for s,_ in anchors):
        raise ValueError("Missing valid ring clock anchor")
    origin, received = anchors[0]
    def ring(t):
        return origin+(t-received)/1000
    start,end = ring(info["start"]), ring(info["end"])
    if not 0<end-start<300 or not start<=origin<=end or any(
            abs(s-ring(t))>2 for s,t in anchors):
        raise ValueError("Check clock continuity and window length")
    # Use the nearest half-hour and allow two seconds for clock quantization.
    boundary = round((start+end+120)/3600)*1800
    status = "partial"
    if not info["interrupted"] and end-start>=235:
        if start<=boundary-122 and end>=boundary+2:
            status="target"
        elif end<boundary-122 or start>boundary+2:
            status="control"
    events=[(ring(t),b[4]) for b,t in zip(packets,stamps) if b[0]==0x24 and start<=ring(t)<=end]
    return dict(coverage=status,duration_s=round(end-start,1),
                progress=sum(v==0 for _,v in events),results=sum(0<v<=100 for _,v in events),
                in_target=sum(boundary-120<=s<boundary for s,_ in events),
                first_relative_s=round(events[0][0]-boundary,1) if events else None)


def analyze(path):
    def read(name):
        return json.loads(path.with_name(name+".json").read_text())
    return window(frames(path),read("received-ms"),read("requests"),read("window"))


if __name__=="__main__":
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("capture",nargs="+",type=Path)
    for path in ap.parse_args().capture:
        print(json.dumps(analyze(path)))
