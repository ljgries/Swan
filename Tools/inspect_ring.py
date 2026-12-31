"""Read a Swan CSV on stdin. Write a long-form table of recorded packet fields."""
import csv
import sys
from datetime import datetime, timedelta

def extract(row):
    data = bytes.fromhex(row.get("ring_frame_hex") or "")
    if not data:
        return
    if len(data) != 20:
        raise ValueError("Expected a 20-byte JRING frame")
    stamp = datetime.fromisoformat(row["timestamp_utc"].replace("Z", "+00:00"))
    kind = data[0]

    def field(label, offset, size=1, minute=None):
        when = stamp if minute is None else stamp + timedelta(minutes=minute)
        value = int.from_bytes(data[offset:offset+size], "little")
        return (when.isoformat(), f"0x{kind:02x}", offset, size, label, value)

    if kind == 0x11:
        for minute, code in enumerate(data[5:]):
            label = {40:"light_estimate", 99:"deep_estimate", 0:"empty"}.get(code, "unknown_stage")
            yield field(label, minute+5, minute=minute)
    elif kind == 0x10:
        # Preserve positions in the 15-minute block without assuming exact timing.
        for offset in range(5,20):
            yield field("movement_slot", offset)
    elif kind == 0x03:
        for label, offset in (("steps",5), ("distance_estimate",9), ("activity_kcal_estimate",13)):
            yield field(label, offset, 4)
        yield field("candidate_sleep_seconds", 17, 3)
        if row.get("activity_summary_hex"):
            companion = bytes.fromhex(row["activity_summary_hex"])
            if len(companion)!=20 or companion[0]!=0x13 or companion[1:5]!=data[1:5]:
                raise ValueError("Unpaired activity summary")
            yield from extract(dict(timestamp_utc=row["timestamp_utc"],ring_frame_hex=companion.hex()))
    elif kind == 0x13:
        for offset in (5,9,13):
            yield field("activity_summary_raw_"+str(offset), offset, 4)
    elif kind == 0x14:
        yield field("pulse_bpm",5)
    elif kind == 0x24:
        labels = {1:"pulse_bpm", 4:"oxygen_pct", 5:"fatigue_raw",
                  6:"stress_raw", 8:"hrv_raw"}
        for offset in range(1,20):
            yield field(labels.get(offset, "unknown_byte"), offset)
    elif kind == 0x0c:
        yield field("firmware_build", 1, 2)
        yield field("firmware_family", 9, 2)
        yield field("firmware_model", 11, 2)
    elif kind == 0x16 and data[1] == 0xa0:
        for offset in range(6,20):
            yield field("unclassified_byte", offset)
    else:
        for offset in range(1,20):
            yield field("unknown_byte", offset)

if __name__ == "__main__":
    reader = csv.DictReader(sys.stdin)
    if not {"ring_frame_hex", "timestamp_utc"}.issubset(reader.fieldnames or []):
        sys.exit("Use an unmodified CSV exported from Swan build 24 or later.")
    writer = csv.writer(sys.stdout)
    writer.writerow(["timestamp_utc","packet","byte_offset","length","field","value"])
    for row in reader:
        try:
            writer.writerows(extract(row))
        except ValueError as error:
            sys.exit(f"CSV line {reader.line_num}: {error}")
