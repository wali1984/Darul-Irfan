"""PcmBuffer's cushion and underrun counts (audio_io.py).

    python tests/test_audio_buffer.py      (prints "0 failure(s)")"""

from __future__ import annotations

import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "relay"))
from audio_io import CHANNELS, FRAME, RATE, PcmBuffer  # noqa: E402

failures = 0


def check(ok: bool, what: str) -> None:
    global failures
    print(("PASS  " if ok else "FAIL  ") + what)
    failures += 0 if ok else 1


def block(value: int = 1000) -> np.ndarray:
    return np.full((FRAME, CHANNELS), value, dtype=np.int16)


# Without a cushion: as before (whatever is there is played; silence fills the rest).
plain = PcmBuffer()
plain.write(block(5))
check(int(plain.read(FRAME)[0, 0]) == 5 and int(plain.read(FRAME)[0, 0]) == 0, "no cushion: plays at once, silence when dry")
check(plain.underruns == 1 and plain.gap_frames == FRAME, "no cushion: the dry read is counted")
empty = PcmBuffer()
for _ in range(50):
    empty.read(FRAME)
check(empty.underruns == 0 and empty.gap_frames == 0, "a buffer that never played is not counted (no app broadcast)")

# With a cushion: silent until 0.4 s is banked, at the start and after an underrun.
buffer = PcmBuffer(max_seconds=2.0, cushion=0.4)
for _ in range(10):  # 0.2 s: not enough yet
    buffer.write(block())
check(not buffer.read(FRAME).any(), "cushion: nothing played before 0.4 s is banked")
for _ in range(11):
    buffer.write(block())
check(buffer.read(FRAME).all(), "cushion: plays once 0.4 s is banked")
for _ in range(20):
    buffer.read(FRAME)
check(buffer.underruns == 0, "cushion: played down to empty without an underrun")
buffer.read(FRAME)
check(buffer.underruns == 1, "cushion: the first dry read is an underrun")
import time  # noqa: E402
check(len(buffer.underrun_times) == 1 and abs(buffer.underrun_times[0] - time.time()) < 5, "the underrun's wall time is noted")
check(len(plain.underrun_times) == 1 and len(empty.underrun_times) == 0, "...one per underrun, none for a buffer that never played")
buffer.write(block())
check(not buffer.read(FRAME).any() and buffer.gap_frames == 2 * FRAME, "cushion: after an underrun it waits for the cushion again (gap counted)")

# The audit's case: the capture is held up (garbage collection, a busy
# server) and then delivers what it held all at once - the sound is late, not
# lost. Without a cushion each hold-up longer than any before is a hole for
# listeners; with 0.4 s banked, hold-ups up to 0.4 s are never heard.
def stalls(cushion: float) -> tuple[int, int]:
    buf = PcmBuffer(max_seconds=2.0, cushion=cushion)
    held = 0
    stall_at = {150 * (k + 1): 5 + 2 * k for k in range(8)}  # 100, 140 ... 380 ms, every 3 s
    stalled_until = -1
    for tick in range(30 * 50):  # 30 s of 20 ms ticks
        held += 1
        if tick in stall_at:
            stalled_until = tick + stall_at[tick]
        if tick >= stalled_until:
            for _ in range(held):
                buf.write(block())
            held = 0
        buf.read(FRAME)
    return buf.underruns, buf.gap_frames


raw_runs, raw_gap = stalls(0.0)
cushion_runs, cushion_gap = stalls(0.4)
print(f"hold-ups of 100-380 ms every 3 s over 30 s: no cushion {raw_runs} holes ({raw_gap / RATE:.2f} s); "
      f"0.4 s cushion {cushion_runs} holes ({cushion_gap / RATE:.2f} s)")
check(raw_runs == 8 and cushion_runs == 0, "the cushion hides capture hold-ups up to 0.4 s")
many = PcmBuffer()
for _ in range(500):
    many.write(block())
    many.read(FRAME)
    many.read(FRAME)
check(many.underruns == 500 and len(many.underrun_times) == 100, "the noted times are bounded (the last 100)")

# Overfilled: the oldest goes and is counted.
full = PcmBuffer(max_seconds=0.1)
for _ in range(10):
    full.write(block())
check(full.frames <= full.max_frames and full.trimmed_frames == 5 * FRAME, "overfilled: oldest dropped and counted")
full.clear()
check(full.frames == 0 and full.refilling, "clear empties it")

print(f"{failures} failure(s)")
sys.exit(1 if failures else 0)
