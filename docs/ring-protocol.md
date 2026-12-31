# Reading a JRing with Swan

These observations come from one SMART_RING reporting firmware `003A002AV138`, using the [community protocol](https://github.com/saksham2001/Smart-Ring-Protocol) as a starting point. Other rings may use the same Bluetooth name. Byte offsets start at zero. Multi-byte values below use little-endian order.

| Packet | Observation | How Swan uses it |
| --- | --- | --- |
| `03` | Ring clock at 1–4, steps at 5–8, distance at 9–12 and energy at 13–16 | Keeps the original counters and applies clock and rollover corrections for display. |
| `03` tail | Bytes 17–19 tracked sleep duration in seconds across two nonzero totals. Byte 19 stayed zero. | Width and reset rule remain uncertain. Never added to the sleep blocks. |
| `10` | Quarter-hour blocks with 15 step counts | Compares completed minutes with the running step count. |
| `11` | Sleep slots often repeat the same code for the whole block | Groups by the morning of the night. Reports missing intervals separately. Codes 40 and 99 are tentative stage labels. |
| `13` | Shares its timestamp with a live activity packet | Pairs matching replies from one poll. The estimated active time uses bytes 13–16. |
| `14` | A pulse result at byte 5 | Uses valid readings. Completed days use the mean of valid readings. Today uses the latest. |
| `16` | F0 header, AA groups and A0 blocks with twelve stored values | Checks group order, counts and two-minute block spacing. The first block can start after the midnight header. Individual slot timing is unknown. |
| `24` | Oxygen at byte 4, pulse at byte 1. Zero oxygen marks progress. | Retains up to 96 progress packets with a completed check. Community labels for 5, 6 and 8 remain unverified. Bytes 2, 3 and 7 are unresolved. |
| `28` | Observed after both a completed result and an attempt without a result | Never counts as an oxygen reading. |
| `0C` | Version fields plus a possible counter in bytes 13–15 | The counter tracked about 1,000 ticks per second. Its origin and rollover are unknown. Swan does not use it to date readings. |
| `20`, `F6` | A stable payload and identity echoes | No confirmed sensor inventory. Identity packets can contain a hardware address. |

## Activity timing

Among whole-minute intervals from 1 to 60 and their whole-minute phases, only the quarter-hour schedule matched all 17 reconciled checkpoints over two ring dates. Four changes were observed. This assumes complete minute histories and no fixed publication lag. Allowing two seconds of timing uncertainty gave the same fit.

The best explanation for offset 13 is 60 seconds per minute containing steps, through the previous completed quarter hour on the ring clock. Offset 9 fits a threshold of either 50 or 51 steps per minute. A controlled observation at exactly 50 could separate those hypotheses. Offset 5 is still unknown.

The Movement goal counts distinct local minutes with steps in corrected minute blocks. It also accepts matching V138 summaries when the ring and phone agree on the date and are within 90 seconds. The larger count wins to avoid adding the same minutes twice. Ring controls show the original ring-day estimate, which can differ from the local goal when the clocks disagree.

## Oxygen and pulse

One listening window captured 24 progress messages and a final result beginning about 57 seconds before the ring's noon. The Mac sent no measurement request. Seven progress packets contained a pulse value. The next history transfer added a block with twelve copies of the final pulse. An earlier observation showed the same pattern. One off-cycle window was quiet. Another recording lost its connection and was excluded.

The evidence is compatible with a repeating schedule. Another connected client could also be responsible. No raw optical waveform, beat intervals, accelerometer stream, firmware image or supported firmware export has been verified.

## Reproduce locally

Use data from a single ring. Keep capture files, exports and device identifiers outside the repository. The Python tools use the standard library. Run these commands from the repository root with Python 3.10 or newer.

```sh
python3 -B -m unittest discover -s Tools -p '*Tests.py'
python3 -B Tools/MovementSlots.py /path/to/Swan.csv
python3 -B Tools/OxygenReport.py /path/to/Swan.csv
python3 -B Tools/PulsePositions.py /path/to/Swan.csv
```

For ordered binary captures, each file contains consecutive 20-byte notifications from one session. Each activity checkpoint needs a live counter, its matching summary and reconciled minute blocks. Include multiple sessions with movement near an update boundary.

```sh
python3 -B Tools/BatchIntervals.py /path/to/captures/*.bin --jitter 2
python3 -B Tools/SignalReport.py /path/to/first.bin --compare /path/to/second.bin
```

The optional timing tools use private per-session files alongside each binary. `received-ms.json` contains one host arrival time in Unix milliseconds per packet. `requests.json` lists local submissions with time, kind and notificationsBefore. `window.json` contains subscription start and end in milliseconds and an interrupted flag. Without a request log the trigger is unknown. The local dashboard and personal recordings are omitted.
