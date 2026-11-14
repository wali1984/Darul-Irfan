"""The relay's recording queue, health line and garbage-collection watch
(relay_agent.py), offline: no Paltalk, no network, no sound device.

    python tests/test_runtime_health.py      (prints "0 failure(s)")"""

from __future__ import annotations

import gc
import sys
import threading
import time
import types
from pathlib import Path

import numpy as np

RELAY = Path(__file__).resolve().parents[1] / "relay"
sys.path.insert(0, str(RELAY))
for name in ("aiortc", "aiortc.mediastreams", "av"):
    sys.modules.setdefault(name, types.ModuleType(name))
sys.modules["aiortc"].MediaStreamTrack = object
sys.modules["aiortc.mediastreams"].MediaStreamError = Exception
sys.modules["av"].AudioFrame = sys.modules["av"].AudioResampler = object
live_client = types.ModuleType("live_client")
live_client.ApiError = Exception
live_client.Worker = lambda *a, **k: types.SimpleNamespace(call=None)
live_client.publish = live_client.pull = None
sys.modules["live_client"] = live_client

import relay_agent as ra  # noqa: E402
from audio_io import CHANNELS, FRAME  # noqa: E402

failures = 0


def check(ok: bool, what: str) -> None:
    global failures
    print(("PASS  " if ok else "FAIL  ") + what)
    failures += 0 if ok else 1


cfg = {"WORKER_URL": "http://x", "RELAY_KEY": "k", "AUDIO_PICKER": "0", "RECORD_SESSIONS": "0", "PALTALK_ROOM": "Our Sheikh"}
relay = ra.Relay(cfg)
check(relay.room_audio.max_frames == 2 * 48_000 and relay.room_audio.cushion == int(0.4 * 48_000), "room_audio: 2 s, 0.4 s cushion")


# The recording never waits on the picker: a picker stuck for good still
# leaves every block in the recording.
class Recorder:
    def __init__(self):
        self.file, self.samples = object(), 0

    def write(self, samples):
        self.samples += len(samples)


class StuckPicker:
    dropped = skipped = 0

    def feed(self, samples):
        time.sleep(3600)


relay.recorder = Recorder()
relay.picker = StuckPicker()
threading.Thread(target=relay._record, daemon=True).start()
threading.Thread(target=relay._feed_picker, daemon=True).start()
block = np.full((FRAME, CHANNELS), 500, dtype=np.int16)
for _ in range(400):  # 8 s of sound at once
    relay._tap(block)
for _ in range(100):
    if relay.recorder.samples >= 400 * FRAME // 3:
        break
    time.sleep(0.05)
check(relay.recorder.samples == 400 * FRAME // 3, f"recording complete with the picker stuck ({relay.recorder.samples} of {400 * FRAME // 3} samples)")
check(relay.picker_drops > 0 and relay.record_drops == 0, f"the picker's queue dropped ({relay.picker_drops}), the recording's did not")
relay.mode = "app"
before = relay.recorder.samples
relay._tap(block)
time.sleep(0.2)
check(relay.recorder.samples == before + FRAME // 3, "the room is recorded whatever is on air")

# A full recording queue is counted, never blocks the capture.
relay.record_audio = ra.queue.Queue(maxsize=1)
relay.record_audio.put(block)
started = time.perf_counter()
relay._tap(block)
check(relay.record_drops == 1 and time.perf_counter() - started < 0.05, "a full recording queue: counted, the capture goes on")


# The health line: per-minute changes, the round, the walk, the gaps.
class Capture:
    overflows = 3

    def __init__(self):
        self.lost = 1.5

    def lost_seconds(self):
        return self.lost


lines: list[str] = []
ra.log = lambda message: lines.append(message)
relay.capture = Capture()
relay.joined = "room open"
relay.round_seconds, relay.round_max = 12.0, 40.0
relay.walk_seconds = 0.7
relay.chat = types.SimpleNamespace(seconds=0.05)
ra.pt.looked = (0.7, 2635)
relay.room_audio.gap_frames, relay.room_audio.underruns = 48_000, 2
ra.GC_SLOW.append(("Dummy-1", 2, 120.0))
relay._health(1000.0)
first = lines[-1] if lines else ""
print(first)
for part in ("round=12.0s(max 40.0s)", "walk=0.7s", "elements=2635", "chat=0.05s", "lost=1.5s(total 1.5s)", "overflows=3",
             "listener-gaps=1.0s/2", "gc-slow=1/120ms(Dummy-1)", "procs="):
    check(part in first, f"health line has {part}")
check(relay.round_max == 0.0, "the longest round starts again after each line")
relay.capture.lost = 2.0
relay.room_audio.gap_frames = 48_000
relay._health(1030.0)
check(len(lines) == 1, "no second line within the minute")
relay._health(1061.0)
second = lines[-1]
print(second)
check("lost=0.5s(total 2.0s)" in second and "listener-gaps=0.0s/0" in second and "gc-slow=0" in second and "overflows=0" in second,
      "the next line gives the change since the last")
cpu = float(second.split(" cpu=")[1].split("%")[0])
check(0 <= cpu <= 100, f"cpu is a share of the minute ({cpu:.0f}%)")
relay.capture = Capture()
relay.capture.lost = 0.2
relay._health(1122.0)
check("lost=0.2s(total 0.2s)" in lines[-1], "a reopened capture counts from zero")

# Picker jobs are per-minute changes too; the loop's lag and the recording's
# position are on the line.
relay.picker = types.SimpleNamespace(dropped=5, skipped=2)
relay._health(1183.0)
relay.picker.dropped, relay.picker.skipped = 7, 2
relay.loop_lag_max = 1.25
relay.recorder = types.SimpleNamespace(file=object(), frames=16000 * 90)
relay._health(1244.0)
check("picker-jobs=2/0" in lines[-1], f"picker-jobs is the change since the last line ({lines[-1].split('picker-jobs=')[1].split()[0]})")
check("loop-lag=1.25s" in lines[-1] and relay.loop_lag_max == 0.0, "loop-lag= is the worst since the last line, then starts again")
check(" rec=90.0s" in lines[-1], "rec= gives the recording's position against the line's time")

# The loop probe measures a blocked event loop.
import asyncio  # noqa: E402


async def blocked() -> None:
    probe = asyncio.ensure_future(relay.watch_loop(every=0.05))
    await asyncio.sleep(0.1)
    time.sleep(0.4)  # something holding the loop
    await asyncio.sleep(0.1)
    probe.cancel()

relay.loop_lag_max = 0.0
asyncio.run(blocked())
check(0.3 < relay.loop_lag_max < 1.0, f"a 0.4 s block is seen as loop lag ({relay.loop_lag_max:.2f}s)")

# The real recorder counts what it wrote.
import tempfile  # noqa: E402
recorder = ra.SessionRecorder(Path(tempfile.mkdtemp(prefix="rec-test-")))
recorder.start()
recorder.write(np.zeros(16000, dtype=np.int16))
check(recorder.frames == 16000 and recorder.started_at > 0, "SessionRecorder counts its frames from its stamped start")
recorder.stop()

# The garbage-collection watch notes collections over GC_SLOW_MS.
ra.GC_SLOW.clear()
ra.GC_SLOW_MS = -1  # every collection, for the test
gc.callbacks.append(ra._gc_watch)
try:
    gc.collect()
finally:
    gc.callbacks.remove(ra._gc_watch)
check(len(ra.GC_SLOW) == 1 and ra.GC_SLOW[0][0] == threading.current_thread().name and ra.GC_SLOW[0][1] == 2,
      f"a collection is noted with its thread and generation ({list(ra.GC_SLOW)})")

print(f"{failures} failure(s)")
sys.exit(1 if failures else 0)
