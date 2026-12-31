"""Compare oxygen progress to final packets without exposing personal values.
Pass startup.bin (with received-ms.json), a Swan CSV or a Swan JSON archive.
"""
import argparse
import base64
import json
from pathlib import Path
from PulseSignal import APPLE_EPOCH, records, timestamp
from SignalReport import frames


def checks(path, passive=False):
    if passive:
        for row in json.loads(path.read_bytes()).get("passiveOxygen", []):
            yield [(event["received"]+APPLE_EPOCH,base64.b64decode(event["data"],validate=True))
                   for event in row["oxygenProgress"]], (row["date"]+APPLE_EPOCH,
                   base64.b64decode(row["ringFrame"],validate=True))
        return
    if path.suffix == ".bin":
        packets = frames(path)
        times = path.with_name("received-ms.json")
        stamps = json.loads(times.read_text()) if times.exists() else [None]*len(packets)
        if len(stamps) != len(packets):
            raise ValueError("Arrival time count differs from packet count")
        progress = []
        for stamp, packet in zip(stamps, packets):
            if packet[0] == 0x28 or (packet[0] == 0x23 and packet[1] == 0):
                progress = []
            if packet[0] != 0x24:
                continue
            if packet[4] == 0:
                progress.append((stamp/1000 if stamp is not None else None, packet))
            elif packet[4] <= 100:
                yield progress, (stamp/1000 if stamp is not None else None, packet)
                progress = []
        return
    for row in records(path):
        packet = row.get("frame") or b""
        if len(packet)!=20 or packet[0]!=0x24 or not 1<=packet[4]<=100:
            continue
        progress = [(event["received"]+APPLE_EPOCH,base64.b64decode(event["data"],validate=True))
                    for event in row.get("oxygenProgress",[])]
        yield progress, (row["date"],packet)


def summarize(items):
    count = with_progress = events = 0
    changed, early = set(), set()
    for progress, (end, final) in items:
        count += 1
        previous = None
        for time, data in progress:
            if len(data)!=20 or data[0]!=0x24 or data[4]!=0:
                raise ValueError("Invalid oxygen progress packet")
            if time is not None and (time>end or (previous is not None and time<previous)):
                raise ValueError("Check device clock and progress order")
            previous = time
            events += 1
            early.update(i for i in range(1,20) if data[i])
            changed.update(i for i in (2,3,7) if data[i]!=final[i])
        with_progress += bool(progress)
    return count,with_progress,events,sorted(early),sorted(changed)


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive",type=Path)
    parser.add_argument("--passive",action="store_true",help="Read only unsolicited sequences from a Swan JSON archive")
    args=parser.parse_args()
    n,paired,events,early,changed=summarize(checks(args.archive,args.passive))
    print(n,"completed checks,",paired,"with saved progress,",events,"progress frames")
    print("Nonzero progress offsets",early,"Unassigned offsets differing from final",changed)
