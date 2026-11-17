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
check(relay.room_audio.target == 2.0 and relay.room_audio.resume == 0.4 and relay.room_audio.max_frames == 5 * 48_000,
      "room_audio: 2 s held against the server's freezes, 0.4 s before the sound resumes after a hole")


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
check("lost=0.2s(total 2.2s)" in lines[-1], "a reopened capture counts from zero, on top of the total so far")

# 14 November: lost_seconds() wobbles by 0.1 s, and each dip printed the whole
# total as the minute's loss ("8.0 s lost at 10:31" never happened; 29 lines).
relay.capture = Capture()
relay.capture.lost = 8.1
relay._health(2000.0)
relay.capture.lost = 8.0  # the reading dips 0.1 s
relay._health(2061.0)
check("lost=0.0s(total " in lines[-1], f"a dip in the reading is no loss ({lines[-1].split(' lost=')[1].split()[0]})")
relay.capture.lost = 8.1  # ...and back up to where it had been
relay._health(2122.0)
check("lost=0.0s(total " in lines[-1], f"...nor is the reading coming back to its highest ({lines[-1].split(' lost=')[1].split()[0]})")
relay.capture.lost = 9.7  # a real loss of 1.6 s
relay._health(2183.0)
check("lost=1.6s(total " in lines[-1], f"a rise over the highest reading is the loss ({lines[-1].split(' lost=')[1].split()[0]})")
# The total is the session's own: what was lost before it began is not in it,
# nor in the session's first line.
kept = relay.recorder, relay.picker
relay.recorder = relay.picker = None
relay.capture.lost = 12.0  # 2.3 s more went before the session began
relay._new_session(True)
relay.capture.lost = 12.3
relay._health(2244.0)
check("lost=0.3s(total 0.3s)" in lines[-1], f"a session starts its own total ({lines[-1].split(' lost=')[1].split()[0]})")
relay.capture.lost = 12.2
relay._health(2305.0)
relay.capture.lost = 12.4
relay._health(2366.0)
check("lost=0.1s(total 0.4s)" in lines[-1], f"...and adds only rises to it ({lines[-1].split(' lost=')[1].split()[0]})")
# Out of the room there is no health line: what went then is not the next join's first "minute".
relay.capture.lost = 20.0
relay._entered("room open", None)
relay.capture.lost = 20.1
relay._health(2427.0)
check("lost=0.1s(total " in lines[-1], f"sound lost while out of the room is not the first line's minute ({lines[-1].split(' lost=')[1].split()[0]})")
# With a Zikr live the lines go on while out of the room: what went in the
# minute of the rejoin is that minute's (it read lost=0.0s while the total rose).
relay.platform_is_live = True
relay.joined = None
relay.capture.lost = 20.2
relay._health(2428.0 + 61)
total_before = relay.lost_session
check("lost=0.1s(total " in lines[-1], f"out of the room with the Zikr live: the line goes on ({lines[-1].split(' lost=')[1].split()[0]})")
relay.capture.lost = 21.8
relay._entered("room open", None)
relay._health(2428.0 + 122)
check(f"lost=1.6s(total {total_before + 1.6:.1f}s)" in lines[-1],
      f"sound lost in the minute of a rejoin mid-Zikr is said in that minute ({lines[-1].split(' lost=')[1].split()[0]})")
relay.platform_is_live = False
relay.health_at = 2427.0
relay.recorder, relay.picker = kept
broken = types.SimpleNamespace(overflows=0, lost_seconds=lambda: 1 / 0)
relay.capture = broken
relay._health(2488.0)
check("lost=0.0s(total " in lines[-1], "a capture that cannot be read: no loss said, the line is written")
relay.capture = Capture()
relay.capture.lost = 0.0

# walks=: paltalk_ui's count of how each walk went, as the change since the last line.
# (paltalk_ui's own count, when it has one, is put back afterwards.)
walks_kept = getattr(ra.pt, "walks", None)
if hasattr(ra.pt, "walks"):
    del ra.pt.walks
relay._health(2520.0 + 28.5)
check(" walks=- " in lines[-1], "walks=- while paltalk_ui does not count its walks")
ra.pt.walks = {"whole": 10, "parts": 2, "partial": 1, "slow": 3, "none": 0}
relay._health(2610.0)
check(" walks=whole:10/parts:2/partial:1/slow:3/none:0 " in lines[-1], f"walks= the counts ({lines[-1].split(' walks=')[1].split()[0]})")
ra.pt.walks = {"whole": 25, "parts": 2, "partial": 1, "slow": 7, "none": 1}
relay._health(2671.0)
check(" walks=whole:15/parts:0/partial:0/slow:4/none:1 " in lines[-1], f"walks= the change since the last line ({lines[-1].split(' walks=')[1].split()[0]})")
ra.pt.walks = {"whole": 3}  # counted from zero again, keys missing
relay._health(2732.0)
check(" walks=whole:3/parts:0/partial:0/slow:0/none:0 " in lines[-1], "walks= counts started over (and keys missing) do not break the line")
ra.pt.walks = "?"
relay._health(2793.0)
check(" walks=- " in lines[-1], "walks=- when it is not a dict")
del ra.pt.walks
if walks_kept is not None:
    ra.pt.walks = walks_kept

# Each loss of captured sound and each underrun is logged with its own time,
# from the main loop (the sound threads only note them).
from audio_io import LossWatch  # noqa: E402
relay.capture.losses = LossWatch()
at = time.mktime((2026, 11, 14, 11, 33, 29, 0, 0, -1)) + 0.4
relay.capture.losses.events.append((at, 1.6, 48_000 * 100))
relay.room_audio.underrun_times.append(at + 1)
relay.room_audio.underrun_times.append(at + 2.5)
relay.programme = types.SimpleNamespace(buffer=types.SimpleNamespace(underrun_times=ra.collections.deque([at + 3])), state="idle")
said_before = len(lines)
relay._log_audio_events()
new = lines[said_before:]
print("\n".join(new))
check(any("[audio] capture lost 1.60 s of sound just before 11:33:29.4 (100.0 s into the capture)" in line for line in new),
      "a capture loss is logged with its wall time and size")
check(any("[audio] listener underrun at 11:33:30.4, 11:33:31.9" in line for line in new), "listener underruns are logged with their times")
check(any("[audio] youtube underrun at 11:33:32.4" in line for line in new), "YouTube underruns are logged with their times")
said_before = len(lines)
relay._log_audio_events()
check(len(lines) == said_before, "...once each")
for _ in range(30):
    relay.room_audio.underrun_times.append(at)
said_before = len(lines)
relay._log_audio_events()
check(len(lines) == said_before + 1 and "and 22 more" in lines[-1] and not relay.room_audio.underrun_times, "a burst of underruns is one line")
relay.programme = None
plain = types.SimpleNamespace(overflows=0, lost_seconds=lambda: 0.0)  # a capture without the watch (an older audio_io)
relay.capture = plain
relay._log_audio_events()
check(True, "a capture or buffer without the notes logs nothing and does not fail")

# The health line has its own clock: a watch_room round that never ends cannot hide a minute.
import asyncio  # noqa: E402


async def own_clock() -> None:
    task = asyncio.ensure_future(relay.watch_health(every=0.01))
    await asyncio.sleep(0.1)
    task.cancel()

relay.health_at = 0.0
relay.room_audio.underrun_times.append(at)
said_before = len(lines)
asyncio.run(own_clock())
new = lines[said_before:]
check(sum("[health]" in line for line in new) == 1, f"watch_health writes the line without watch_room, once a minute ({sum('[health]' in line for line in new)})")
check(any("listener underrun" in line for line in new), "...and logs the sound's events")
real_health = relay._health


def failing(now):
    raise RuntimeError("boom")


relay._health = failing
said_before = len(lines)
asyncio.run(own_clock())
relay._health = real_health
check(sum("not written from its own clock" in line for line in lines[said_before:]) == 1, "a failure there is said once and the loop goes on")
import inspect  # noqa: E402
check("self.watch_health" in inspect.getsource(ra.Relay.run), "run() starts watch_health")
relay.health_at = 0.0

# Picker jobs are per-minute changes too; the loop's lag and the recording's
# position are on the line.
relay.picker = types.SimpleNamespace(dropped=5, skipped=2)
relay._health(3183.0)
relay.picker.dropped, relay.picker.skipped = 7, 2
relay.loop_lag_max = 1.25
relay.recorder = types.SimpleNamespace(file=object(), frames=16000 * 90)
relay._health(3244.0)
check("picker-jobs=2/0" in lines[-1], f"picker-jobs is the change since the last line ({lines[-1].split('picker-jobs=')[1].split()[0]})")
check("loop-lag=1.25s" in lines[-1] and relay.loop_lag_max == 0.0, "loop-lag= is the worst since the last line, then starts again")
check(" rec=90.0s" in lines[-1], "rec= gives the recording's position against the line's time")

# The loop probe measures a blocked event loop.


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

# 15 November: recorded from the join, the last PREROLL s heard before the
# start written first (the speaker comes on at the room's link, the relay is
# "in" a slow walk later), the first sample's wall time logged (rec= maps the
# WAV to the clock from it); a recording that never held a Zikr is deleted
# and costs no kept recording its place.
import shutil  # noqa: E402
import wave  # noqa: E402

shutil.rmtree(recorder.folder, ignore_errors=True)
folder = Path(tempfile.mkdtemp(prefix="rec-test-"))
recorder = ra.SessionRecorder(folder)
t0 = 1_700_000_000.0
for i in range(130 * 50):  # 130 s of 20 ms blocks (320 samples at 16 kHz), block i arriving at t0 + 0.02 (i + 1)
    recorder.feed(np.full(320, i % 1000, dtype=np.int16), t0 + 0.02 * (i + 1))
check(recorder.file is None and recorder.preroll_frames == 120 * 16000, "nothing recorded: the last 120 s kept, no more")
recorder.start(session=False)
start_line = lines[-1]
check(abs(recorder.first_at - (t0 + 10.0)) < 1e-6 and "(from the join): its first sample is" in start_line
      and "120.0 s heard before the start" in start_line, f"its first sample is the pre-roll's, logged ({start_line})")
check(recorder.frames == 0 and recorder.preroll_due, "...the pre-roll waits for the recording's own thread (never written on the loop)")
recorder.feed(np.full(320, 7, dtype=np.int16), t0 + 130.02)
check(recorder.frames == 120 * 16000 + 320 and recorder.preroll_frames == 0, "the pre-roll written first, then the sound as it comes")
path = recorder.path
recorder.stop()
check(not path.exists() and "deleted: no Zikr was live while it ran" in lines[-1], "a recording from a join that held no Zikr is deleted")

for i in range(50):
    recorder.feed(np.full(320, i, dtype=np.int16), t0 + 200 + 0.02 * (i + 1))
recorder.start(session=False)
recorder.start(session=True)  # the platform's Zikr went live during it
recorder.feed(np.full(320, 9, dtype=np.int16), t0 + 201.02)
path = recorder.path
recorder.stop()
with wave.open(str(path), "rb") as kept:
    head = np.frombuffer(kept.readframes(640), dtype=np.int16)
    check(kept.getnframes() == 51 * 320 and kept.getframerate() == 16000 and head[0] == 0 and head[320] == 1,
          f"a join recording that came to hold the Zikr is kept, its pre-roll first ({kept.getnframes()} samples)")

for n in range(ra.SessionRecorder.KEEP - len(list(folder.glob("session-*.wav")))):  # older recordings: the folder full (KEEP)
    (folder / f"session-20261101-0{n}0000.wav").write_bytes(b"")
before = sorted(p.name for p in folder.glob("session-*.wav"))
recorder.start(session=False)
recorder.stop()
check(sorted(p.name for p in folder.glob("session-*.wav")) == before, "a deleted join recording costs no kept recording its place")
recorder.start(session=True)
newest = recorder.path.name
recorder.stop()
names = sorted(p.name for p in folder.glob("session-*.wav"))
check(len(names) == ra.SessionRecorder.KEEP and newest in names and before[0] not in names,
      f"a kept one: the newest {ra.SessionRecorder.KEEP} stay, the oldest goes")
recorder.start(session=True)
taken = recorder.path
recorder.stop()
recorder.start(session=True)
check(recorder.path != taken and taken.exists(), "two recordings in one second: never one over the other")
recorder.stop()
shutil.rmtree(folder, ignore_errors=True)

# The relay: the recording thread keeps the pre-roll; in the room it records
# from the join; leaving without a Zikr deletes it; the platform's session
# keeps it; and a join recording with no Zikr for JOIN_RECORD_FOR stops.
folder = Path(tempfile.mkdtemp(prefix="rec-test-"))
joined = ra.Relay(cfg)
joined.recorder = ra.SessionRecorder(folder)
joined.record_audio = ra.queue.Queue(maxsize=500)
threading.Thread(target=joined._record, name="recorder-test", daemon=True).start()


def tapped(blocks: int, target) -> bool:  # noqa: ANN001
    for _ in range(blocks):
        joined._tap(block)
    for _ in range(100):
        if target():
            return True
        time.sleep(0.02)
    return False


check(tapped(100, lambda: joined.recorder.preroll_frames == 100 * FRAME // 3), "between sessions the recording thread keeps the pre-roll")
joined._entered("room open", None)
check(joined.recorder.file is not None and not joined.recorder.session, "in the room: recorded from the join (not yet a Zikr's)")
check(tapped(1, lambda: joined.recorder.frames == 101 * FRAME // 3), "...the 2 s heard before the join first, then the room")
joined.health_at = 0.0
joined._health(time.time())
check(" rec=2.0s" in lines[-1], f"rec= counts the pre-roll ({lines[-1].split(' rec=')[1].split()[0] if ' rec=' in lines[-1] else '-'})")
path = joined.recorder.path
joined._left("test")
check(not path.exists() and joined.recorder.file is None, "left with no Zikr live: that recording is deleted")
joined._entered("room open", None)
joined.platform_is_live = True
joined._new_session(True)
check(joined.recorder.session, "the platform's Zikr live: the join's recording is the session's")
path = joined.recorder.path
joined._left("test")
check(joined.recorder.file is not None, "...and goes on while out of the room with the Zikr live")
joined.platform_is_live = False
joined._new_session(False)
check(path.exists() and joined.recorder.file is None, "the session's end: closed and kept")
joined._entered("room open", None)
joined.recorder.started_at -= ra.JOIN_RECORD_FOR + 1
path = joined.recorder.path
joined._recording_watch()
check(not path.exists() and joined.recorder.file is None and "with no Zikr live: stopped" in "".join(lines[-3:]),
      f"a join recording with no Zikr for {ra.JOIN_RECORD_FOR / 60:.0f} min: stopped and deleted")
joined.joined = None
shutil.rmtree(folder, ignore_errors=True)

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

# The capture's loss watch (audio_io.LossWatch): a jump of over 100 ms between
# the callback's time and the samples delivered, that stays.
from audio_io import RATE, DeviceInput  # noqa: E402


def feed(watch, plan, start_adc=500.0, wall0=1_700_000_000.0):
    """Runs callbacks through the watch. `plan` is a list of (callbacks,
    seconds added to the clock before the first of them): 20 ms of sound
    each, the clock moving 20 ms a callback plus what the plan adds."""
    adc, frames, n = start_adc, 0, 0
    for callbacks, jump in plan:
        adc += jump
        for _ in range(callbacks):
            watch.step(adc, frames, wall0 + n * 0.02)
            frames += FRAME
            adc += FRAME / RATE
            n += 1
    return watch


steady = feed(LossWatch(), [(3000, 0.0)])
check(not steady.events, "a steady capture: no loss")
lost = feed(LossWatch(), [(1000, 0.0), (1000, 1.6)])
check(len(lost.events) == 1 and abs(lost.events[0][1] - 1.6) < 0.01, f"1.6 s that never arrive: one loss of 1.6 s ({list(lost.events)})")
check(abs(lost.events[0][0] - (1_700_000_000.0 + 1000 * 0.02)) < 0.001 and lost.events[0][2] == 1000 * FRAME,
      "...timed at the callback where the jump came, with the samples delivered before it")
small = feed(LossWatch(), [(1000, 0.0), (1000, 0.08)])
check(not small.events, "a jump of 80 ms is not a loss")
drift = feed(LossWatch(), [(150, 0.03)] * 40)  # 30 ms every 3 s: 1.2 s in two minutes
check(not drift.events, "two clocks drifting apart slowly are not a loss")


def stall(watch, seconds, delivered, wall0=1_700_000_000.0):
    """A hold-up: the clock jumps by the stall, and the device then hands
    over the `delivered` seconds it held in callbacks that come at once."""
    adc, frames, n = 500.0, 0, 0
    for _ in range(500):
        watch.step(adc, frames, wall0 + n * 0.02)
        frames += FRAME
        adc += FRAME / RATE
        n += 1
    adc += seconds
    for _ in range(int(delivered * 50)):  # the backlog: no time passes between these
        watch.step(adc, frames, wall0 + n * 0.02 + seconds)
        frames += FRAME
    for _ in range(500):
        watch.step(adc, frames, wall0 + n * 0.02 + seconds)
        frames += FRAME
        adc += FRAME / RATE
        n += 1
    return watch


late = stall(LossWatch(), 0.54, 0.54)
check(not late.events, "a 540 ms hold-up the device then delivers in full is late, not lost")
part = stall(LossWatch(), 1.6, 1.0)
check(len(part.events) == 1 and abs(part.events[0][1] - 0.6) < 0.03,
      f"a 1.6 s hold-up of which the device kept 1.0 s: 0.6 s lost ({[round(e[1], 2) for e in part.events]})")
check(abs(part.events[0][0] - (1_700_000_000.0 + 500 * 0.02 + 1.6)) < 0.001, "...timed when the hold-up ended")
full = LossWatch()
for _ in range(100):
    feed(full, [(150, 0.0), (150, 0.5)])
check(len(full.events) <= 200, "the notes are bounded")

# DeviceInput's callback feeds the watch and never fails on it.
device = DeviceInput.__new__(DeviceInput)
device.buffers, device.tap, device.overflows, device.frames, device.t0 = (), None, 0, 0, None
device.losses = LossWatch()
import audio_io  # noqa: E402
ticking = {"now": 10.0}
real_time = audio_io.time
audio_io.time = types.SimpleNamespace(monotonic=lambda: ticking["now"], time=real_time.time)
samples = np.zeros((FRAME, CHANNELS), dtype=np.int16)
try:
    # As MME delivers: five 20 ms callbacks at once every 100 ms (the 0.1 s
    # wobble of lost_seconds()), and 0.5 s that never comes after 4 s.
    for index in range(600):
        ticking["now"] = 10.0 + (index // 5 + 1) * 0.1 + (0.5 if index >= 200 else 0.0)
        device._callback(samples, FRAME, None, None)
    check(device.frames == 600 * FRAME and len(device.losses.events) == 1 and abs(device.losses.events[0][1] - 0.5) < 0.01,
          f"the callback notes 0.5 s lost, MME's bursts of five callbacks notwithstanding ({list(device.losses.events)})")
    device.losses = None  # anything wrong with the watch
    device._callback(samples, FRAME, None, None)
    check(device.frames == 601 * FRAME, "a broken watch never costs the sound")
finally:
    audio_io.time = real_time


def mme(holes, seconds=320.0, jitter=0.03):
    """MME as measured: five 20 ms callbacks at once every 100 ms, each
    burst up to `jitter` s late; `holes` = {burst number: seconds that never
    arrive}. Wall times are seconds from the start."""
    import random
    rnd, watch, frames, t = random.Random(1), LossWatch(), 0, 100.0
    for burst in range(int(seconds * 10)):
        t += 0.1 + holes.get(burst, 0.0)
        at = t + rnd.uniform(0, jitter)
        for i in range(5):
            watch.step(at + i * 0.0002, frames, at - 100.0)
            frames += FRAME
    return [(round(when, 2), round(size, 2)) for when, size, _ in watch.events]


two = mme({3000: 0.25, 3020: 0.25})  # the holes end at 300.35 and 302.6 s
check(len(two) == 2 and all(size == 0.25 for _, size in two) and abs(two[0][0] - 300.35) < 0.15 and abs(two[1][0] - 302.6) < 0.15,
      f"two losses 2 s apart: each with its own time (the second was logged up to 3 s late) ({two})")
three = mme({3000: 0.3, 3008: 0.3, 3016: 0.3})  # three inside one window: sizes add up, nothing invented
check(abs(sum(size for _, size in three) - 0.9) < 0.02 and all(300.3 <= when <= 302.7 for when, _ in three),
      f"three losses inside 2 s: all of the sound counted, timed inside those 2 s ({three})")
worst = 0.0
for offset in range(30):  # one loss at every place in the window: timed as before
    one = mme({3000 + offset: 1.6})
    worst = max(worst, abs(one[0][0] - (300.1 + offset * 0.1 + 1.6)) if len(one) == 1 and abs(one[0][1] - 1.6) < 0.05 else 99.0)
check(worst < 0.15, f"a single loss is timed within 0.15 s wherever it falls in the window (worst {worst:.2f} s)")
check(mme({}, seconds=1200.0) == [], "20 minutes of MME's bursts with 30 ms of jitter: no loss")
bursts = LossWatch()
for index in range(3000):  # a minute of MME's bursts and nothing lost
    bursts.step(10.0 + (index // 5 + 1) * 0.1, index * FRAME, 0.0)
check(not bursts.events, "MME's bursts alone (a 0.1 s wobble) are never a loss")
device.losses = LossWatch()
started = time.perf_counter()
for index in range(5000):
    device.losses.step(10.0 + index * 0.02, index * FRAME, 0.0)
per_call = (time.perf_counter() - started) / 5000
check(per_call < 0.0002, f"the watch costs the callback next to nothing ({per_call * 1e6:.1f} microseconds)")

print(f"{failures} failure(s)")
sys.exit(1 if failures else 0)
