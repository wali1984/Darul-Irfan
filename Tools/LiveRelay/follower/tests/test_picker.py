"""Tests of the follower's audio_picker.py (v3) against the relay's contract:
the module's exports, the parameters it loads, the relay's calls (reset,
announce, speaker_on, tahajjud: flags only, served by the feeding thread),
the one worker thread (call checks never dropped, the feeding thread never
waiting on a reading), the platform's stage (its own echo, a host's cue),
and the talk readings the relay reads (heard: (t, talk)). The model
readings are stubbed: no Whisper here.

    python follower/tests/test_picker.py        ->  "0 failure(s)"
    python -m pytest follower/tests/test_picker.py
"""
from __future__ import annotations

import ast
import os
import sys
import threading
import time
import traceback
from pathlib import Path

import numpy as np

FOLLOWER = Path(__file__).resolve().parent.parent
if str(FOLLOWER) not in sys.path:
    sys.path.insert(0, str(FOLLOWER))

import audio_picker as ap  # noqa: E402
import stages as ST  # noqa: E402

RATE = ap.RATE


def quiet(seconds: float) -> np.ndarray:
    return np.zeros(int(seconds * RATE), dtype=np.int16)


def noise(seconds: float, db: float, seed: int = 1) -> np.ndarray:
    rng = np.random.default_rng(seed)
    return np.clip(rng.normal(0, 10 ** (db / 20), int(seconds * RATE)), -32000, 32000).astype(np.int16)


def burst_signal(seconds: float = 2.0, db: float = 80.0) -> np.ndarray:
    """A loud voiced-like shout (a 200 Hz tone with harmonics): a gated burst."""
    t = np.arange(int(seconds * RATE)) / RATE
    wave = sum(np.sin(2 * np.pi * 200 * k * t) / k for k in (1, 2, 3))
    return np.clip(wave / np.abs(wave).max() * 10 ** (db / 20) * 1.4, -32000, 32000).astype(np.int16)


class Room:
    """A picker with stubbed readings and a platform that shows what it is given."""

    def __init__(self, inline: bool = True, tahajjud: bool = False, call_scores=None, talk: str = "",
                 gate: threading.Event | None = None) -> None:
        self.stage = None
        self.given: list = []
        self.lines: list = []
        self.gate = gate
        self.checks = 0
        self.call_scores = call_scores or (lambda phrases: {p: -3.0 for p in phrases})
        self.talk = talk
        self.p = ap.Picker(self.on_stage, lambda: self.stage, inline=inline)
        self.p.tahajjud = tahajjud
        self.p.score = self.score
        self.p.recite = lambda clip, phrases=("tasbih",), language="ar": {p: -6.0 for p in phrases}
        self.p.transcribe = lambda clip, padded=False, language="ur": self.talk

    def score(self, clip, phrases=ap.DEFAULT_CHECK, language="ur"):
        self.checks += 1
        if self.gate is not None:
            self.gate.wait(10)
        return self.call_scores(phrases)

    def on_stage(self, stage, why):
        if stage is None:
            self.lines.append(why)
            return None
        self.given.append(stage)
        self.stage = ST.platform_id(stage) if stage in ST.ORDER else stage
        return None


# MARK: - the tests

def test_module_exports():
    for name in ("BAYAN", "BAYAN_AFTER", "ORDER", "RETURN", "WAITING", "ahead", "platform_id", "RATE", "FRAME",
                 "READINGS", "CLIP_BEFORE", "Picker"):
        assert hasattr(ap, name), name
    assert ap.ORDER == ST.ORDER and ap.RETURN == "raabta" and ap.platform_id("raabta") == "latifa-1"
    assert ap.ahead("latifa-1", "latifa-7") and not ap.ahead("latifa-6", "latifa-7") and ap.ahead("latifa-1", None)
    p = ap.Picker(lambda s, w: None, lambda: None, inline=True)
    for name in ("tahajjud", "clock", "heard", "check_seconds", "scorer", "load_problem", "dropped", "skipped",
                 "generation", "warm_in_background", "feed", "reset", "announce", "speaker_on"):
        assert hasattr(p, name), name
    for name in ap.READINGS:
        assert callable(getattr(p, name)), name


def test_no_regular_expressions_in_the_follower():
    """Calls and recitations come from closed-set scores and levels only."""
    for name in ("audio_picker.py", "decoder.py", "evidence.py", "opening.py", "stages.py"):
        tree = ast.parse((FOLLOWER / name).read_text(encoding="utf-8"))
        for node in ast.walk(tree):
            if isinstance(node, ast.Import):
                assert all(a.name != "re" for a in node.names), name
            if isinstance(node, ast.ImportFrom):
                assert node.module != "re", name


def test_params_held_out_and_all():
    old = os.environ.get("FOLLOWER_HOLDOUT")
    try:
        os.environ["FOLLOWER_HOLDOUT"] = "d13"
        _, used = ap.load_params()
        for name in ("opening", "evidence", "durations"):
            assert used[name] == f"{name}-loso-d13.json", used
        assert used.get("decision", "decision-loso-d13.json") == "decision-loso-d13.json", used
        os.environ["FOLLOWER_HOLDOUT"] = "bayan-2"  # no call-evidence fit ever saw it: the -all file
        _, used = ap.load_params()
        assert used["evidence"] == "evidence-all.json" and used["opening"] == "opening-loso-bayan-2.json", used
        os.environ.pop("FOLLOWER_HOLDOUT")
        _, used = ap.load_params()
        for name in ("opening", "evidence", "durations"):
            assert used[name] == f"{name}-all.json", used
        assert used.get("decision", "decision-all.json") == "decision-all.json", used
    finally:
        if old is None:
            os.environ.pop("FOLLOWER_HOLDOUT", None)
        else:
            os.environ["FOLLOWER_HOLDOUT"] = old


def test_reset_keeps_the_tahajjud_and_speaker_given_after_it():
    room = Room()
    room.p.feed(noise(2, 30))
    room.p.reset()
    room.p.tahajjud = True
    room.p.speaker_on()
    assert room.p.decoder.tahajjud is False  # nothing served yet: flags only
    room.p.feed(quiet(0.1))
    assert room.p.decoder.tahajjud is True
    assert abs(room.p.audible_from - (room.p.clock - 0.1)) < 1e-6  # from the frame it was served at
    assert any("speaker is on" in line for line in room.lines)


def test_relay_calls_return_at_once_while_a_check_runs():
    """announce(), reset(), speaker_on() and tahajjud never wait on a reading or the frame lock."""
    gate = threading.Event()
    room = Room(inline=False, gate=gate)
    feeder = threading.Thread(target=lambda: (room.p.feed(noise(4, 30)), room.p.feed(burst_signal(2.0, 82)),
                                              room.p.feed(noise(8, 30))), daemon=True)
    feeder.start()
    for _ in range(500):
        if room.checks:
            break
        time.sleep(0.01)
    assert room.checks, "no call check started"
    took = []
    for call in (room.p.announce, room.p.speaker_on, lambda: setattr(room.p, "tahajjud", True), room.p.reset):
        t = time.perf_counter()
        call()
        took.append(time.perf_counter() - t)
    gate.set()
    feeder.join(10)
    assert max(took) < 0.05, took


def test_feeding_never_waits_for_the_worker():
    gate = threading.Event()
    room = Room(inline=False, gate=gate)
    room.p.feed(noise(4, 30))
    room.p.feed(burst_signal(2.0, 82))
    t = time.perf_counter()
    room.p.feed(noise(30, 30))  # the check is stuck in score() meanwhile
    took = time.perf_counter() - t
    for _ in range(300):  # (the burst's onset is read first: its checks wait for the opening's readings)
        if room.checks:
            break
        time.sleep(0.01)
    gate.set()
    assert room.checks >= 1
    assert took < 5.0, took


def test_call_checks_are_never_dropped_talk_readings_are_superseded():
    gate = threading.Event()
    room = Room(inline=False, gate=gate)
    p = room.p
    clip = np.zeros(RATE * 5, dtype=np.int16)
    ready = dict(kind="ready", id=0, t=100.0, at=105.0, early=False, clip_seconds=5.3, follows=None, after_id=None,
                 sound=dict(peak=80.0, over=40.0, voiced=1.0, bg=40.0, dur=1.5, pre_zero=0.0, pre_db=40.0,
                            clip_zero=0.0, post_db=40.0, quiet_before=20.0), candidates=["latifa-2", "latifa-3"])
    p.clock = 105.0
    p._queue(p._judge, clip, dict(ready), p.generation, call=True)
    for _ in range(300):
        if room.checks:
            break
        time.sleep(0.01)
    for i in range(3):
        p._queue(p._judge, clip, dict(ready, id=i + 1), p.generation, call=True)
    for _ in range(4):
        p._queue(p._listen, clip, p.clock, p.generation, kind="talk")
    assert len(p.calls) == 3 and p.listen_job is not None and p.dropped == 3, (len(p.calls), p.dropped)
    gate.set()
    for _ in range(500):
        if room.checks == 4 and not p.calls:
            break
        time.sleep(0.01)
    assert room.checks == 4
    def checks():
        return [r for r in list(p.results) if r[1] == "burst"]

    for _ in range(300):
        if len(checks()) == 4:
            break
        time.sleep(0.01)
    assert len(checks()) == 4


def test_the_opening_is_read_before_call_checks():
    """While the opening detector reads an onset or follows the recitations, call
    checks wait (never dropped) and run once it is done."""
    room = Room(inline=False)
    p = room.p
    order = []
    clip = np.zeros(RATE * 5, dtype=np.int16)
    ready = dict(kind="ready", id=0, t=100.0, at=105.0, early=False, clip_seconds=5.3, follows=None, after_id=None,
                 sound=dict(peak=80.0, over=40.0, voiced=1.0, bg=40.0, dur=1.5, pre_zero=0.0, pre_db=40.0,
                            clip_zero=0.0, post_db=40.0, quiet_before=20.0), candidates=["latifa-2"])
    room.score = lambda *a, **k: (order.append("check"), {x: -3.0 for x in a[1]})[1]
    p.score = room.score
    p.opening.mode = "follow"
    p._set_deferral()                           # the feeding thread decides at each frame
    p._queue(p._judge, clip, ready, p.generation, call=True)
    p._queue(lambda: order.append("opening"), kind="opening")
    time.sleep(0.3)
    assert order == ["opening"], order          # the call waits while the opening is followed
    p.clock += 30.0                             # ... however long (a call check is never stale)
    p.opening.mode = "done"
    p._set_deferral()
    for _ in range(200):
        if "check" in order:
            break
        time.sleep(0.01)
    assert order == ["opening", "check"], order


def test_a_check_in_progress_at_reset_gives_nothing():
    gate = threading.Event()
    room = Room(inline=False, gate=gate,
                call_scores=lambda phrases: {p: (-0.5 if p == "latifa-2" else -3.5) for p in phrases})
    p = room.p
    clip = np.zeros(RATE * 5, dtype=np.int16)
    ready = dict(kind="ready", id=0, t=100.0, at=105.0, early=False, clip_seconds=5.3, follows=None, after_id=None,
                 sound=dict(peak=80.0, over=40.0, voiced=1.0, bg=40.0, dur=1.5, pre_zero=0.0, pre_db=40.0,
                            clip_zero=0.0, post_db=40.0, quiet_before=20.0), candidates=["latifa-2"])
    p._queue(p._judge, clip, ready, p.generation, call=True)
    for _ in range(300):
        if room.checks:
            break
        time.sleep(0.01)
    p.reset()
    gate.set()
    time.sleep(0.3)
    p.feed(quiet(0.5))
    assert not p.results and not [s for s in room.given if s in ST.ORDER]


def test_heard_is_time_and_talk():
    room = Room(talk="آج ہم بات کریں گے اس کے بارے میں")
    room.p.feed(noise(30, 45))
    assert room.p.heard and all(len(item) == 2 and isinstance(item[1], bool) for item in room.p.heard)
    clock = room.p.clock
    recent = [talk for t, talk in list(room.p.heard) if clock - t <= 60]  # relay_agent._picker_hears_talk
    assert all(recent)


def test_waiting_then_a_bayan_before_the_zikr():
    """The picker starts not knowing whether the Zikr is under way (a relay may
    join mid-Zikr): "waiting" once silence has made that unlikely (no call
    came when one was due), not over a Muraqaba's silence 20 s after a join."""
    room = Room(talk="آج ہم بات کریں گے اس کے بارے میں")
    room.p.feed(quiet(25))
    assert room.given == [], room.given
    room.p.feed(quiet(120))
    assert room.given == [], room.given          # 15 Nov review: not yet sure enough (PHASE_BEFORE_P 0.95)
    room.p.feed(quiet(200))
    assert room.given == [ap.WAITING], room.given
    room.p.feed(noise(50, 50))
    assert room.given == [ap.WAITING, ap.BAYAN], room.given


def test_no_bayan_in_the_tahajjud():
    room = Room(tahajjud=True, talk="آج ہم بات کریں گے اس کے بارے میں")
    room.p.feed(quiet(25))
    room.p.feed(noise(60, 50))
    assert ap.BAYAN not in room.given


def test_own_echo_is_not_a_host_cue_but_a_host_cue_is_followed():
    room = Room()
    p = room.p
    p.feed(quiet(1))
    p._on_change("latifa-3", "test")       # given by the decoder: the platform shows it
    p.feed(quiet(1))
    assert not any("following the platform" in line for line in room.lines)
    room.stage = "latifa-5"                 # a host's cue
    p.feed(quiet(1))
    assert any("following the platform: latifa-5" in line for line in room.lines)
    assert p.decoder.shown() == "latifa-5"


def test_announce_gives_again_what_was_heard_recently():
    import decoder as D
    room = Room()
    p = room.p
    p.feed(quiet(1))
    p.decoder._show(D.IDX["latifa-2"], "test")  # the decoder shows the 2nd Latifa
    assert room.given == ["latifa-2"]
    room.given.clear()
    p.feed(quiet(30))
    p.announce()
    p.feed(quiet(0.2))
    assert room.given == ["latifa-2"], room.given
    room.given.clear()
    p.feed(quiet(ap.ANNOUNCE_WITHIN + 5))
    p.announce()
    p.feed(quiet(0.2))
    assert "latifa-2" not in room.given  # too old: not given again


def test_shift_hooks_for_the_bench():
    """grade_truth's call-clip shift replaces _check and calls _queue/_judge itself."""
    p = ap.Picker(lambda s, w: None, lambda: None, inline=True)
    for name in ("_check", "_queue", "_judge", "generation"):
        assert hasattr(p, name)
    assert ap.CLIP_BEFORE == 0.3 and ap.FRAME == 1600


# MARK: - the 15 Nov review's findings

def test_a_retracted_opening_gives_the_room_its_phase_back():
    """An opening its own words never confirmed (a Bayan quoting the 3rd Kalimah) is retracted:
    the recitation shown is replaced by the room's phase, and the decoder is back before the Zikr."""
    room = Room()
    p = room.p
    p.feed(quiet(1))
    p._opening_event(dict(kind="opening", t=p.clock, at=p.clock, stage="tasbih", conf=0.8, found=True,
                          confirmed=False, why="test"))
    assert room.given == ["tasbih"], room.given
    p.feed(quiet(1))
    p._opening_event(dict(kind="opening", t=p.clock - 1.0, at=p.clock, stage="tasbih", conf=0.0, retract=True,
                          why="test"))
    assert room.given[-1] in ST.PHASES and p.decoder.shown() is None, (room.given, p.decoder.shown())


def test_call_checks_wait_only_while_the_opening_is_read():
    """15 Nov review: a join's call checks waited 8-14 s behind every onset's readings. They wait
    while the recitations are followed, or an onset's first ONSET_DEFER_S, never after that, and
    never once the Zikr is shown past its 1st Latifa."""
    room = Room()
    p = room.p
    p.feed(quiet(1))
    p.opening.mode, p.opening.onset_t = "onset", p.clock - 1.0
    p._set_deferral()
    assert p.defer_calls
    p.opening.onset_t = p.clock - ap.ONSET_DEFER_S - 0.1
    p._set_deferral()
    assert not p.defer_calls
    p.opening.mode = "follow"
    p._set_deferral()
    assert p.defer_calls
    import decoder as D
    p.decoder._show(D.IDX["latifa-2"], "test")
    p._set_deferral()
    assert not p.defer_calls


def test_a_burst_early_check_is_dropped_when_its_final_is_queued():
    """15 Nov review: the worker made early checks whose final check was already waiting."""
    gate = threading.Event()
    room = Room(inline=False, gate=gate)
    p = room.p
    clip = np.zeros(RATE * 5, dtype=np.int16)
    ready = dict(kind="ready", id=0, t=100.0, at=105.0, early=False, clip_seconds=5.3, follows=None, after_id=None,
                 sound=dict(peak=80.0, over=40.0, voiced=1.0, bg=40.0, dur=1.5, pre_zero=0.0, pre_db=40.0,
                            clip_zero=0.0, post_db=40.0, quiet_before=20.0), candidates=["latifa-2"])
    p._queue(p._judge, clip, dict(ready), p.generation, call=True)          # the worker is busy with this one
    for _ in range(300):
        if room.checks:
            break
        time.sleep(0.01)
    p._queue(p._judge, clip, dict(ready, id=7, early=True), p.generation, call=True)
    assert len(p.calls) == 1
    skipped = p.skipped
    p._queue(p._judge, clip, dict(ready, id=7, early=False), p.generation, call=True)
    assert len(p.calls) == 1 and not p.calls[0][3][1]["early"] and p.skipped == skipped + 1, (len(p.calls), p.skipped)
    gate.set()


def test_a_mics_hum_after_a_silent_start_is_not_the_zikr():
    """15 Nov review: 10 s of a mic's hum after a silent start showed a false 1st Latifa in the
    Tahajjud. With no voice over it (no gated burst), nothing is shown."""
    room = Room(tahajjud=True, talk="")
    room.p.feed(quiet(60))
    room.p.feed(noise(25, 52))
    room.p.feed(quiet(30))
    assert "latifa-1" not in room.given, room.given


def test_the_platform_showing_the_decoders_own_stage_is_not_followed():
    """15 Nov review: re-reading the platform's stage the decoder already shows is no news (the
    refused stage was offered again every second)."""
    import decoder as D
    room = Room()
    p = room.p
    p.feed(quiet(1))
    p.decoder._show(D.IDX["latifa-3"], "test")
    p.given.clear()                       # older than the picker's echo window
    room.stage = "latifa-3"
    p.platform_seen = object()
    p.feed(quiet(1))
    assert not any("following the platform" in line for line in room.lines), room.lines[-3:]


# The stage read back from the platform at the start, on trial (TRIAL_*): a relay restarted while the
# platform showed a 1st Latifa that was not the room's (11 December) believed it until the real Zikr.
TALK = "آج ہم بات کریں گے اس کے بارے میں"


def restarted(stage: str, talk: str = TALK, tahajjud: bool = False) -> Room:
    room = Room(talk=talk, tahajjud=tahajjud)
    room.stage = stage  # what the platform shows as the follower starts
    return room


def test_a_first_latifa_read_back_at_the_start_is_taken_back_by_running_talk():
    room = restarted("latifa-1")
    room.p.feed(noise(50, 50))
    assert room.given == [] and room.p.trial == "latifa-1" and room.p.decoder.shown() == "latifa-1", room.given
    room.p.feed(noise(40, 50))            # a minute of talk and nothing that moved the stage: a Bayan
    assert room.given == [ap.BAYAN], room.given
    assert room.p.trial is None and room.p.decoder.shown() is None
    assert sum("read back from the platform at the start is taken back" in line for line in room.lines) == 1, room.lines[-3:]
    room.p.feed(noise(120, 50))           # ...once: the Bayan goes on, nothing more is given
    assert room.given == [ap.BAYAN], room.given


def test_an_opening_recitation_read_back_at_the_start_is_taken_back_too():
    room = restarted("tasbih")
    room.p.feed(noise(90, 50))
    assert room.given == [ap.BAYAN] and room.p.decoder.shown() is None, room.given


def test_a_first_latifa_read_back_in_the_zikr_stands():
    for sound in (noise(300, 50), quiet(300)):
        room = restarted("latifa-1", talk="")   # the Zikr's own sound, or its silence: no talk
        room.p.feed(sound)
        assert room.given == [] and room.p.decoder.shown() == "latifa-1", room.given
        assert room.p.trial is None           # the trial is over after TRIAL_FOR, and the readings with it
        heard = len(room.p.heard)
        room.p.feed(noise(30, 50))
        assert len(room.p.heard) == heard and not any("taken back" in line for line in room.lines)


def test_talk_now_and_then_in_the_first_latifa_is_no_bayan():
    """Under TRIAL_TALK of the readings talk (a word between the breaths): it stands."""
    room = restarted("latifa-1")
    said = {"n": 0}

    def some(clip, padded=False, language="ur"):
        said["n"] += 1
        return TALK if said["n"] % 2 else ""

    room.p.transcribe = some
    room.p.feed(noise(300, 50))
    assert room.given == [] and room.p.decoder.shown() == "latifa-1", room.given


def test_a_later_stage_read_back_is_not_on_trial():
    room = restarted("latifa-3")
    room.p.feed(noise(120, 50))
    assert room.p.trial is None and room.given == [] and room.p.decoder.shown() == "latifa-3", room.given
    assert not room.p.heard                 # no talk readings in the Zikr, as before


def test_no_trial_in_the_tahajjud():
    room = restarted("latifa-1", tahajjud=True)
    room.p.feed(noise(120, 50))
    assert room.given == [] and room.p.decoder.shown() == "latifa-1", room.given


def test_a_stage_moved_by_a_host_ends_the_trial():
    room = restarted("latifa-1")
    room.p.feed(noise(30, 50))
    room.stage = "latifa-2"                 # a host's typed cue: the Zikr is where they say
    room.p.feed(noise(120, 50))
    assert room.p.trial is None and ap.BAYAN not in room.given and room.p.decoder.shown() == "latifa-2", room.given
    assert not any("taken back" in line for line in room.lines)


TESTS = [value for name, value in sorted(globals().items()) if name.startswith("test_") and callable(value)]


if __name__ == "__main__":
    failures = 0
    for test in TESTS:
        try:
            test()
            print(f"ok    {test.__name__}")
        except Exception:  # noqa: BLE001
            failures += 1
            print(f"FAIL  {test.__name__}")
            traceback.print_exc()
    print(f"{failures} failure(s)")
