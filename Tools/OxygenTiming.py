"""Summarize a single Mac capture without exposing individual health readings."""
import argparse
import json
from pathlib import Path
from statistics import median

from SignalReport import frames


def sequences(packets, times, requests):
    if len(times)!=len(packets) or any(a>b for a,b in zip(times,times[1:])):
        raise ValueError("Inconsistent receipt times")
    boundaries = {}
    for event in requests or []:
        index = event["notificationsBefore"]
        if not 0<=index<=len(packets):
            raise ValueError("Request outside recording")
        if event["kind"] in ("oxygen","stopOxygen"):
            boundaries.setdefault(index,[]).append(event)
    active = None
    progress = []
    for index,(p,t) in enumerate(zip(packets,times)):
        for event in boundaries.get(index,[]):
            active = event["time"] if event["kind"]=="oxygen" else None
            progress = []
        if p[0]==0x28 or p[:2]==bytes([0x23,0]):
            if progress or active is not None:
                yield dict(request="unknown" if requests is None else
                           ("requested" if active is not None else "no local request"),
                           completed=False,progress=len(progress),
                           boundary=hex(p[0]),
                           request_to_boundary_ms=None if active is None else round(t-active))
            active = None
            progress = []
        if p[0]!=0x24:
            continue
        if p[4]==0:
            progress.append((t,p[1]))
            continue
        if p[4]>100:
            progress = []
            continue
        pulses = [(s,v) for s,v in progress if 0<v<255]
        intervals = [b[0]-a[0] for a,b in zip(progress,progress[1:])]
        yield dict(request="unknown" if requests is None else
                   ("requested" if active is not None else "no local request"),
                   completed=True,progress=len(progress), pulse_frames=len(pulses),
                   request_to_final_ms=None if active is None else round(t-active),
                   progress_interval_ms=round(median(intervals)) if intervals else None,
                   first_pulse_to_final_ms=round(t-pulses[0][0]) if pulses else None,
                   final_matches_last=pulses[-1][1]==p[1] if pulses else None,
                   followed_by_28=index+1<len(packets) and packets[index+1][0]==0x28)
        active = None
        progress = []
    if progress or active is not None:
        yield dict(request="unknown" if requests is None else
                   ("requested" if active is not None else "no local request"),
                   completed=None,progress=len(progress),boundary="capture ended")


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture",type=Path)
    path=parser.parse_args().capture
    timeline=path.with_name("received-ms.json")
    log=path.with_name("requests.json")
    if not timeline.exists():
        parser.error("No timestamps in this capture. Use OxygenReport.py for frame counts.")
    packets=frames(path)
    results=list(sequences(packets,json.loads(timeline.read_bytes()),
                           json.loads(log.read_bytes()) if log.exists() else None))
    print(json.dumps(results,indent=2) if results else "No completed result or bounded attempt")
