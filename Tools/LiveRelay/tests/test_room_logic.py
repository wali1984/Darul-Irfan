"""Offline checks of the relay's room logic (no Paltalk, no network).

Replays what Paltalk showed on 6 November and the other ways a session ends,
against relay_agent.Relay.watch_room with a fake clock:

    python tests/test_room_logic.py

Each scenario prints PASS or FAIL; the exit code is the number of failures."""

from __future__ import annotations

import asyncio
import sys
import types
from pathlib import Path

RELAY = Path(__file__).resolve().parents[1] / "relay"
sys.path.insert(0, str(RELAY))

# The relay's audio and WebRTC modules are not needed here.
for name in ("aiortc", "aiortc.mediastreams", "av"):
    sys.modules.setdefault(name, types.ModuleType(name))
audio_io = types.ModuleType("audio_io")


class _Buffer:
    def __init__(self, *a, **k):
        self.last_sound = 0.0

    def take_peak(self):
        return 0

    def write(self, *_):
        pass


audio_io.PcmBuffer = audio_io.ElasticBuffer = _Buffer
audio_io.elastic_switch = lambda: ""
audio_io.BufferTrack = audio_io.DeviceInput = audio_io.DeviceOutput = object
audio_io.drain = None
sys.modules["audio_io"] = audio_io
live_client = types.ModuleType("live_client")
live_client.ApiError = Exception
live_client.Worker = lambda *a, **k: types.SimpleNamespace(call=None)
live_client.publish = live_client.pull = None
sys.modules["live_client"] = live_client
programme = types.ModuleType("programme")
programme.Programme = object
sys.modules["programme"] = programme
stage_picture = types.ModuleType("stage_picture")
stage_picture.StagePicture = lambda *a, **k: None
sys.modules["stage_picture"] = stage_picture
audio_picker = types.ModuleType("audio_picker")
audio_picker.ORDER = ["tasbih", "latifa-1", "latifa-2", "latifa-3", "latifa-4", "latifa-5", "latifa-6", "latifa-7",
                      "raabta", "ahadiyat", "maiyyat", "aqrabiyyat", "sair-kaaba", "rauza-athar", "masjid-nabawi", "shajra"]
# As the real one: anything is ahead of no stage (or a phase), and after the
# 7th Latifa the return to the 1st is ahead.
audio_picker.ahead = lambda a, b: (b not in audio_picker.ORDER or (b == "latifa-7" and a == "latifa-1")
                                   or (a in audio_picker.ORDER and audio_picker.ORDER.index(a) > audio_picker.ORDER.index(b)))
audio_picker.WAITING, audio_picker.BAYAN, audio_picker.BAYAN_AFTER = "waiting", "bayan", "bayan-after"
audio_picker.RETURN = "raabta"  # the picker's return to the 1st Latifa, posted as "latifa-1"
audio_picker.platform_id = lambda stage: "latifa-1" if stage == audio_picker.RETURN else stage
sys.modules["audio_picker"] = audio_picker

import relay_agent as ra  # noqa: E402

_real_join_window = ra.join_window  # build() puts a test window in its place

pt = ra.pt
REAL_FOLLOWER = pt.MessageFollower  # build() puts a fake in its place
import atexit  # noqa: E402
import shutil  # noqa: E402
import tempfile  # noqa: E402

RECORDINGS = Path(tempfile.mkdtemp(prefix="relay-test-recordings-"))  # the scenarios' recordings, removed at the end
RECORDERS: list = []


def _remove_recordings() -> None:
    for recorder in RECORDERS:
        try:
            if recorder.file:
                recorder.file.close()
        except Exception:  # noqa: BLE001
            pass
    shutil.rmtree(RECORDINGS, ignore_errors=True)


atexit.register(_remove_recordings)


def loud(clock):
    """Room audio that has sound right now, whatever the clock says."""
    class Loud(_Buffer):
        last_sound = property(lambda self: clock.now, lambda self, value: None)
    return Loud()


class Clock:
    def __init__(self):
        self.now = 1_000_000.0


class Stop(Exception):
    pass


def build(statuses, speaker=None, chat=None, platform_live=False, stage=None, rounds=None, unmute=("absent", 0.0)):
    """A Relay whose Paltalk shows `statuses` (one per round); the speaker
    probe after each join try (paltalk_ui.unmute_room) answers `unmute`."""
    clock = Clock()
    calls = {"join": 0, "press": 0, "dua": 0, "start": 0, "cues": [], "unmute": 0}
    script = list(statuses)
    speaker_script = list(speaker or [])
    chat_script = list(chat or [])
    rounds = rounds or len(script)

    ra.time.time = lambda: clock.now

    async def fake_sleep(seconds):
        clock.now += max(seconds, 0)

    ra.asyncio.sleep = fake_sleep
    # Inside a join window, whatever the fake clock says (the windows' own
    # scenarios set ra.join_window after build).
    ra.join_window = lambda now=None: ("test", 0.0, float("inf"), "tests")
    ra.DUA_FILE = Path(__file__).with_name("_dua_test.txt")
    ra.DUA_FILE.unlink(missing_ok=True)
    ra.PENDING_FILE = Path(__file__).with_name("_pending_test.json")
    ra.PENDING_FILE.unlink(missing_ok=True)

    async def to_thread(fn, *args, **kwargs):
        return fn(*args, **kwargs)

    ra.asyncio.to_thread = to_thread
    pt.ensure_running = lambda: None
    view = types.SimpleNamespace(ok=True, seconds=0.5, first=lambda **k: None)
    pt.look = lambda: view

    def status(_view, _markers, _room=""):
        if not script:
            raise Stop
        return script.pop(0)

    pt.room_status = status
    pt.close_popups_in = lambda v: False
    pt.signed_in_view = lambda v: True
    pt.dismiss_prompt = lambda: False
    pt.login_form = lambda: False
    pt.remote_desktop_connected = lambda: False

    def try_join(*a):
        calls["join"] += 1
        return True

    pt.try_join = try_join

    answers = list(unmute) if isinstance(unmute, list) else [unmute]  # a list: one answer per try, the last kept
    calls["holds"] = []

    def unmute_room(room, budget=None, hold=None, **kwargs):
        calls["unmute"] += 1
        calls["holds"].append(hold)
        calls.setdefault("probe_args", []).append(kwargs)
        return answers.pop(0) if len(answers) > 1 else answers[0]

    pt.unmute_room = unmute_room  # never the real one: it would look at this PC's windows
    pt.unmute_switch = lambda: ""  # the probe's switch is the tests' (never this PC's flags or environment)
    pt.probe_saw = {}
    def read_icon(*_):
        return speaker_script.pop(0) if speaker_script else (speaker_script_default[0])

    speaker_script_default = [speaker_script[-1] if speaker_script else True]
    pt.speaker_on = read_icon
    pt.icon_on = read_icon
    pt.speaker_icon = lambda v: object()

    def leave(_view, _room):
        calls["leave"] = calls.get("leave", 0) + 1
        return True

    pt.leave_room = leave

    def press(v):
        calls["press"] += 1
        return True

    pt.press_speaker = press

    class Follower:
        def new(self, v):
            return chat_script.pop(0) if chat_script else []

    pt.MessageFollower = Follower
    cfg = {"WORKER_URL": "http://x", "RELAY_KEY": "k", "PLATFORM_CUE_TOKEN": "t", "AUDIO_PICKER": "0",
           "CUE_HOSTS": "ameer_imam,ghazi_faiz", "PALTALK_ROOM": "Our Sheikh", "PALTALK_USER": "Our Shiekh TEST"}
    relay = ra.Relay(cfg)
    if relay.recorder is not None:
        relay.recorder.folder = RECORDINGS / f"relay-{len(RECORDERS)}"  # never the relay's own recordings/
        RECORDERS.append(relay.recorder)
    relay.lease = True
    relay.lease_deadline = float("inf")  # the lease holds for the whole scenario (the monotonic clock is real here)
    relay.platform_is_live = platform_live
    relay.platform_stage = stage

    def start(title):
        calls["start"] += 1
        return 201, "{}"

    def dua(reason=None):  # the relay says why it sent the dua (the room closed, the room fell silent)
        calls["dua"] += 1
        calls.setdefault("dua_reasons", []).append(reason)
        return 200, "{}"

    def post(stage_id, cue_id=None):
        calls["cues"].append(stage_id)
        return 201, "{}"

    relay.platform_cues.start, relay.platform_cues.dua, relay.platform_cues.post = start, dua, post

    async def worker_call(*a, **k):
        return {}

    relay.worker.call = worker_call
    return relay, calls, clock


def run(relay):
    async def go():
        try:
            await relay.watch_room()
        except Stop:
            pass
        await asyncio.sleep(0)
        # let scheduled typed cues finish
        for task in [t for t in asyncio.all_tasks() if t is not asyncio.current_task()]:
            try:
                await task
            except Exception:  # noqa: BLE001
                pass
    asyncio.run(go())


failures = 0


def check(name, ok, detail=""):
    global failures
    print(f"{'PASS' if ok else 'FAIL'}  {name}{'' if ok else '  ' + detail}")
    failures += 0 if ok else 1


IN = ("in", "room open")
UNKNOWN = ("unknown", "walk: COMError")
OUT = ("out", "no room open in Paltalk")
CLOSED = ("closed", "Paltalk says the room is not open")

# 1. 6 November: a minute of failed reads in the middle of the Zikr.
relay, calls, _ = build([IN] * 3 + [UNKNOWN] * 30 + [IN] * 3, platform_live=True)
run(relay)
check("failed reads never leave the room", relay.joined == "room open" and calls["join"] == 0 and calls["dua"] == 0,
      f"joined={relay.joined} joins={calls['join']} dua={calls['dua']}")

# 2. A blip of "no room" shorter than LEAVE_AFTER is not leaving.
relay, calls, _ = build([IN] * 3 + [OUT] * 5 + [IN] * 3, platform_live=True)
run(relay)
check("a short 'no room' blip is not leaving", relay.joined == "room open" and calls["join"] == 0)

# 3. Really out of the room: left after LEAVE_AFTER, then rejoins, never a dua.
relay, calls, _ = build([IN] * 3 + [OUT] * 40, platform_live=True)
run(relay)
check("out for real: leaves, tries to rejoin, no dua", relay.joined is None and calls["join"] >= 1 and calls["dua"] == 0,
      f"joined={relay.joined} joins={calls['join']} dua={calls['dua']}")

# 4. The room closes after the Zikr: Paltalk's notice twice, a join apart -> one dua.
relay, calls, _ = build([IN] * 3 + [CLOSED] + [OUT] * 32 + [CLOSED] + [OUT] * 5 + [CLOSED], platform_live=True)
run(relay)
check("room closed (seen twice): one dua", calls["dua"] == 1, f"dua={calls['dua']}")

# 5. A single "closed" notice (a failed join of an open room) is not the end.
relay, calls, _ = build([IN] * 3 + [CLOSED] + [IN] * 10, platform_live=True)
run(relay)
check("one 'closed' notice alone sends no dua", calls["dua"] == 0, f"dua={calls['dua']}")

# 5b. Joining a closed room flashes the room once before "not open": not a join, no start.
relay, calls, _ = build([OUT] * 3 + [IN] + [CLOSED] + [OUT] * 5)
run(relay)
check("a closed room's flash is not a join", relay.joined is None and calls["start"] == 0 and relay.joined_at == 0.0,
      f"joined={relay.joined} starts={calls['start']}")

# 6. Speaker muted at join: one press, kept when the icon turns green.
relay, calls, _ = build([IN] * 10, speaker=[False, True, True, True])
run(relay)
check("muted at join: switched on with one press", calls["press"] == 1 and relay.speaker_state is True,
      f"presses={calls['press']} state={relay.speaker_state}")

# 7. Speaker cannot be confirmed: the press is undone (never left guessing).
relay, calls, _ = build([IN] * 10, speaker=[False, False] + [False] * 20)
run(relay)
check("unconfirmed press is undone", calls["press"] % 2 == 0 and calls["press"] >= 2, f"presses={calls['press']}")

# 7b. Two unconfirmed presses, then no more (6 November: twice a minute for an hour).
# The room has sound here: a silent live room is rejoined sooner (7g).
relay, calls, clock = build([IN] * 60, speaker=[False] * 2000)
relay.room_audio = loud(clock)
run(relay)
check("unconfirmed presses stop after two tries", calls["press"] == 4 and relay.speaker_tries == 2 and "speaker" in (relay.problem or ""),
      f"presses={calls['press']} tries={relay.speaker_tries} problem={relay.problem}")

# 7c. ...and after 10 minutes in that room the relay leaves it once to join again.
relay, calls, clock = build([IN] * 400, speaker=[False] * 4000)
relay.room_audio = loud(clock)
run(relay)
check("a room whose speaker cannot be switched on is rejoined once (then two fresh tries)",
      calls.get("leave", 0) == 1 and calls["press"] == 8 and relay.joined == "room open",
      f"leaves={calls.get('leave', 0)} presses={calls['press']} joined={relay.joined}")

# 7d. Paltalk's own "Reconnecting" dialog: not the room, not leaving it; after 4 minutes Paltalk is started over, once.
RECONNECTING = ("unknown", "Paltalk is reconnecting to its servers")
relay, calls, clock = build([IN] * 3 + [RECONNECTING] * 200)

def restart():
    calls["restart"] = calls.get("restart", 0) + 1

pt.restart = restart
run(relay)
check("Paltalk stuck reconnecting is started over once", calls.get("restart", 0) == 1 and calls["dua"] == 0 and relay.joined is None,
      f"restarts={calls.get('restart', 0)} dua={calls['dua']} joined={relay.joined}")

# 7d2. 15 November review: the dialog read only by the old walk (its place unreadable to the quick walks:
#      one read in eight), and paltalk_ui holding "reconnecting" on the blind reads between (they read "in"
#      before, and the 4-minute count never got there): started over once, as when every read shows it.
HELD = ("unknown", f"{pt.RECONNECTING} (read 4 s ago; this read cannot show it gone)")
relay, calls, clock = build([IN] * 3 + ([RECONNECTING] + [HELD] * 7) * 25)
pt.restart = restart
run(relay)
check("the dialog read one look in eight, held between: Paltalk started over once",
      calls.get("restart", 0) == 1 and calls["dua"] == 0 and relay.joined is None,
      f"restarts={calls.get('restart', 0)} dua={calls['dua']} joined={relay.joined}")
# 7d3. ...but only with the dialog itself read in the last RECONNECT_SEEN s: held readings alone (a reconnect
#      that ended while paltalk_ui still held it, its old walk failing) start nothing over.
relay, calls, clock = build([IN] * 3 + [RECONNECTING] * 87 + [HELD] * 44 + [IN] * 5)
pt.restart = restart
run(relay)
check(f"held readings past 4 minutes, the dialog itself last read over {ra.RECONNECT_SEEN:.0f} s before: no restart;"
      " the count ends with the hold", calls.get("restart", 0) == 0 and relay.reconnecting_since is None and relay.joined,
      f"restarts={calls.get('restart', 0)} since={relay.reconnecting_since} joined={relay.joined}")

# 7e. 7-8 November: after a session's dua the room closed, and the NEXT opening waited for
# "20 minutes and sound after the dua". A closed room ends that state: the next opening starts
# at once (once the room has stayed open ROOM_OPEN_STEADY s: 13 November, see 20).
relay, calls, clock = build([CLOSED] * 3 + [OUT] * 2 + [IN] * 18)
relay.dua_given, relay.dua_at = True, clock.now - 3600
run(relay)
check("after a dua and the room closing, the next opening starts the Zikr at once",
      calls["start"] == 1 and not relay.dua_given, f"starts={calls['start']} dua_given={relay.dua_given}")

# 7f. A room left open after its dua does not start a new Zikr straight away.
relay, calls, clock = build([IN] * 6)
relay.dua_given, relay.dua_at = True, clock.now - 60
run(relay)
check("a room left open after its dua starts nothing at once", calls["start"] == 0, f"starts={calls['start']}")

# 8. Speaker unreadable (screen not drawn): never pressed.
relay, calls, _ = build([IN] * 10, speaker=[None] * 20)
run(relay)
check("unreadable speaker is never pressed", calls["press"] == 0, f"presses={calls['press']}")

# 9. Chat: "Astaghfirullah" from a host is not a cue; "2nd" is; the same cue twice counts once.
relay, calls, _ = build([IN] * 12, platform_live=True, stage="latifa-1",
                        chat=[[], [("ghazi_faiz", "Astaghfirullah")], [("ameer_imam", "2nd")], [("ameer_imam", "2nd")]])
run(relay)
check("host 'Astaghfirullah' is not a cue", "istighfar" not in calls["cues"], f"cues={calls['cues']}")
check("host '2nd' is one cue", calls["cues"].count("latifa-2") == 1, f"cues={calls['cues']}")

# 10. Members' aameen after the last Muraqaba shows the dua (a cue), without ending the session.
relay, calls, _ = build([IN] * 8, platform_live=True, stage="masjid-nabawi",
                        chat=[[], [("a", "aameen"), ("b", "Ameen")], [("c", "آمین")]])
run(relay)
check("aameen after the last Muraqaba shows the dua", "dua" in calls["cues"] and calls["dua"] == 0,
      f"cues={calls['cues']} dua={calls['dua']}")

# 11. Aameen in the middle of the Latifas is not the dua.
relay, calls, _ = build([IN] * 8, platform_live=True, stage="latifa-3",
                        chat=[[], [("a", "aameen"), ("b", "Ameen")], [("c", "آمین")]])
run(relay)
check("aameen mid-Zikr is not the dua", "dua" not in calls["cues"], f"cues={calls['cues']}")

# 11b. In the Bayan after a Daily Zikr members' aameen answer the Bayan's own sentences (13 November:
# the card 4 minutes early) and no dua follows it (10-14 November). Owner, 14 November: no Dua card
# after a Daily's Bayan, however many aameen; a host's typed "Dua" still shows it.
silence, ra.DUA_SILENCE = ra.DUA_SILENCE, 10 ** 9  # the room is talking: only the aameen count here
MANY_AMEEN = [[], [("a", "aameen"), ("b", "Ameen"), ("c", "آمین")],
              [("d", "ameen"), ("e", "aameen"), ("a", "Aameen")], [("f", "آمین"), ("b", "ameen")]]
relay, calls, _ = build([IN] * 8, platform_live=True, stage="bayan-after",
                        chat=[[], [("a", "aameen"), ("b", "Ameen")], [("c", "آمین")]])
relay.session_tahajjud = False
run(relay)
check("3 aameen in the Bayan after is not the dua", "dua" not in calls["cues"], f"cues={calls['cues']}")
relay, calls, _ = build([IN] * 8, platform_live=True, stage="bayan-after", chat=MANY_AMEEN)
relay.session_tahajjud = False
run(relay)
check("a Daily's Bayan after: many aameen show no Dua card either", "dua" not in calls["cues"], f"cues={calls['cues']}")
relay, calls, _ = build([IN] * 8, platform_live=True, stage="shajra", chat=MANY_AMEEN)
relay.session_tahajjud = False
run(relay)
check("...but aameen at the Shajra (a Daily with no Bayan) still show it", "dua" in calls["cues"], f"cues={calls['cues']}")
relay, calls, _ = build([IN] * 8, platform_live=True, stage="bayan-after", chat=[[], [("ghazi_faiz", "Dua")]])
relay.session_tahajjud = False
run(relay)
check("...and a host's typed Dua in a Daily's Bayan after still shows it", "dua" in calls["cues"], f"cues={calls['cues']}")
ra.DUA_SILENCE = silence

# 12. Start: an open room starts the Zikr once it has stayed open ROOM_OPEN_STEADY s
# (13 November: a closed room shows itself for up to 26 s; see 20), once.
relay, calls, clock = build([IN] * 18)
run(relay)
check("an open room starts the Zikr once it has stayed open, once", calls["start"] == 1, f"starts={calls['start']}")
relay, calls, clock = build([IN] * 8)


class Loud(_Buffer):
    @property
    def last_sound(self):
        return clock.now

    @last_sound.setter
    def last_sound(self, value):
        pass


relay.room_audio = Loud()
run(relay)
check("sound in the room changes nothing: still one start", calls["start"] == 1, f"starts={calls['start']}")


# ---------------------------------------------------------------------------
# 13 November audit: the room and session logic (relay/roomlogic).

import time as _time  # noqa: E402

import numpy as np  # noqa: E402

said_lines: list[str] = []
_real_log = ra.log


def _capture(message):
    said_lines.append(message)
    _real_log(message)


ra.log = _capture


def said(fragment):
    return sum(1 for line in said_lines if fragment in line)


async def settle():
    """Lets tasks scheduled on the loop run (the fake sleep never yields)."""
    loop = asyncio.get_running_loop()
    for _ in range(3):
        turn = loop.create_future()
        loop.call_soon(turn.set_result, None)
        await turn
    for task in [t for t in asyncio.all_tasks() if t is not asyncio.current_task()]:
        try:
            await task
        except Exception:  # noqa: BLE001
            pass


def level_block(db, frames=960):
    """20 ms of 48 kHz stereo at about `db` (the relay's own level scale)."""
    rms = max(10 ** (db / 20) - 1, 0.0)
    wave = np.sin(np.arange(frames) * 0.3) * rms * np.sqrt(2)
    return np.repeat(wave[:, None], 2, axis=1).astype(np.int16)


def feed(levels, start, seconds, db):
    """`seconds` whole seconds at `db`, 50 blocks a second, from `start`."""
    block = level_block(db)
    for second in range(int(seconds)):
        for i in range(50):
            levels.add(block, start + second + i / 50)


def live_relay(stage):
    relay, calls, clock2 = build([], platform_live=True, stage=stage)
    relay.joined, relay.joined_at = "room open", clock2.now - 3600
    relay.in_streak = 2
    return relay, calls, clock2


# 13. Lease blip (12 November: 68 failed lease calls, 4 broadcasts and 5 audio
#     stop/starts in 7 minutes). The Worker not answering past the deadline:
#     the room's sound keeps publishing, YouTube keeps its broadcast, new cues
#     wait and go when the lease is renewed; another relay holding it stops
#     everything at once; the broadcast is completed only after the platform
#     has said "not live" for a minute.
class _Programme:
    def __init__(self):
        self.started = self.stopped = 0
        self.state = "idle"
        self.buffer = types.SimpleNamespace(write=lambda *a: None)

    def start(self):
        self.started += 1

    def stop(self):
        self.stopped += 1

    def set_picture(self, png):
        pass


class _YouTube:
    def __init__(self):
        self.made, self.completed = [], 0

    def ensure(self, key, title=None):
        self.made.append(key)

    def go_live_if_ready(self):
        return "live"

    def complete(self):
        self.completed += 1

    def watch_url(self):
        return "https://youtube/x"


async def programme_rounds(relay, clock, platform, rounds):
    """`rounds` rounds of run_programme (each one waits 10 x 0.5 s)."""
    sleeps = {"n": 0}
    fake = ra.asyncio.sleep

    async def sleep(seconds):
        sleeps["n"] += 1
        await fake(seconds)
        if sleeps["n"] >= rounds * 10:
            raise Stop

    ra.asyncio.sleep = sleep
    real_get = ra._get_json
    ra._get_json = lambda url: {"halqahs": [{"id": "our-sheikh", "live": platform["live"]}]}
    try:
        await relay.run_programme()
    except Stop:
        pass
    finally:
        ra.asyncio.sleep = fake
        ra._get_json = real_get


async def lease_blip():
    relay, calls, clock = live_relay("latifa-3")
    relay.programme, relay.youtube = _Programme(), _YouTube()
    relay.picture = types.SimpleNamespace(ready=lambda stage, age: b"png", refresh=lambda: b"png", prepare=lambda: None)
    platform = {"live": {"sessionID": "s-1", "title": "Tahajjud Zikr"}}
    await programme_rounds(relay, clock, platform, 1)
    made = list(relay.youtube.made)
    # The Worker stops answering: the deadline passes, inside the grace.
    relay.lease_deadline = _time.monotonic() - 5
    stops_before = relay.programme.stopped
    await programme_rounds(relay, clock, platform, 3)
    check("lease lapsed (no answer): no lease for cues, but YouTube's encoder and broadcast carry on",
          not relay.has_lease and relay.carrying and relay.programme.stopped == stops_before
          and relay.youtube.completed == 0 and relay.youtube_for == "s-1" and relay.youtube.made == made == ["s-1"],
          f"has={relay.has_lease} carrying={relay.carrying} stops={relay.programme.stopped - stops_before} "
          f"completed={relay.youtube.completed} made={relay.youtube.made} for={relay.youtube_for}")

    class _Pc:
        connectionState = "connected"
        closed = 0

        async def close(self):
            _Pc.closed += 1

    relay.pub_pc, relay.pub_session = _Pc(), "pub-1"
    fake = ra.asyncio.sleep

    async def one_round(seconds):
        raise Stop

    ra.asyncio.sleep = one_round
    try:
        await relay.publish_room()
    except Stop:
        pass
    check("lease lapsed (no answer): the room's sound is still published", relay.pub_pc is not None and _Pc.closed == 0,
          f"pub={relay.pub_pc} closed={_Pc.closed}")

    # A typed cue during the lapse waits, and goes when the lease is renewed.
    waited = {"n": 0}

    async def renew_after_three(seconds):
        waited["n"] += 1
        if waited["n"] == 3:
            relay.lease_deadline = float("inf")
        await fake(seconds)

    ra.asyncio.sleep = renew_after_three
    await relay._typed_cue("latifa-4", "4th")
    ra.asyncio.sleep = fake
    check("a cue during the lapse waits for the lease and is sent when it is renewed",
          calls["cues"] == ["latifa-4"] and said("cue latifa-4 waits") == 1 and relay.platform_stage == "latifa-4",
          f"cues={calls['cues']} stage={relay.platform_stage}")

    # Another relay holds the lease: everything stops at once - but the
    # broadcast is kept, so the lease coming back carries on in it.
    async def other(*a, **k):
        return {"granted": False, "holder": "relay-b"}

    relay.worker.call = other
    await relay._lease_round()
    ra.asyncio.sleep = one_round
    try:
        await relay.publish_room()
    except Stop:
        pass
    ra.asyncio.sleep = fake
    await programme_rounds(relay, clock, platform, 1)
    check("lease held by another relay: publishing and the encoder stop at once, the broadcast is not completed",
          not relay.carrying and relay.pub_pc is None and relay.programme.stopped > stops_before
          and relay.youtube.completed == 0 and relay.youtube_for == "s-1",
          f"carrying={relay.carrying} pub={relay.pub_pc} completed={relay.youtube.completed} for={relay.youtube_for}")
    relay.lease, relay.lease_deadline = True, float("inf")
    await programme_rounds(relay, clock, platform, 1)
    check("the lease back: the same broadcast, no new one", relay.youtube.made == ["s-1"] and relay.youtube.completed == 0,
          f"made={relay.youtube.made} completed={relay.youtube.completed}")
    platform["live"] = None
    await programme_rounds(relay, clock, platform, 5)  # about 25 s
    check("the platform not live for under a minute: the broadcast is not completed", relay.youtube.completed == 0,
          f"completed={relay.youtube.completed}")
    await programme_rounds(relay, clock, platform, 15)  # (run_programme starts its count again) 75 s
    check("...and completed once it has said so for a minute", relay.youtube.completed == 1 and relay.youtube_for is None,
          f"completed={relay.youtube.completed} for={relay.youtube_for}")

    # keep_lease: renewed every 3 s, a failed call tried again after 1 s.
    gaps, answers_ = [], [True, False, False, True]

    async def lease_round():
        return answers_.pop(0) if answers_ else True

    async def record(seconds):
        gaps.append(seconds)
        if len(gaps) >= 4:
            raise Stop

    relay._lease_round = lease_round
    ra.asyncio.sleep = record
    try:
        await relay.keep_lease()
    except Stop:
        pass
    ra.asyncio.sleep = fake
    check("the lease is renewed every 3 s, and tried again 1 s after a failure", gaps == [3.0, 1.0, 1.0, 3.0], f"gaps={gaps}")


async def youtube_tail():
    """14 November: YouTube stayed live 3 min after the room closed - the last
    minute (YOUTUBE_END_AFTER) with no encoder. After the closed room's dua
    the room is known closed: the broadcast ends at the platform's "not live"."""
    def session():
        relay, calls, clock = live_relay("bayan-after")
        relay.programme, relay.youtube = _Programme(), _YouTube()
        relay.picture = types.SimpleNamespace(ready=lambda stage, age: b"png", refresh=lambda: b"png", prepare=lambda: None)
        return relay, calls, clock

    # Without a close-dua (the platform's own end, a blip): the full wait, as before.
    relay, calls, clock = session()
    platform = {"live": {"sessionID": "s-1", "title": "Daily Zikr"}}
    await programme_rounds(relay, clock, platform, 1)
    platform["live"] = None
    relay.platform_is_live = False
    await programme_rounds(relay, clock, platform, 6)  # 30 s of "not live"
    check("no close-dua: the broadcast waits YOUTUBE_END_AFTER as before", relay.youtube.completed == 0 and relay.youtube_for == "s-1",
          f"completed={relay.youtube.completed}")
    await programme_rounds(relay, clock, platform, 15)  # (run_programme starts its count again) 75 s
    check("...and is completed after it", relay.youtube.completed == 1 and relay.youtube_for is None, f"completed={relay.youtube.completed}")

    # The room closes, the platform takes the dua, and later says "not live".
    relay, calls, clock = session()
    platform = {"live": {"sessionID": "s-2", "title": "Daily Zikr"}}
    await programme_rounds(relay, clock, platform, 1)
    relay.joined = None
    relay.was_in_session = True
    relay.first_closed_at, relay.close_generation = clock.now - 50, relay.generation
    await relay._room_closed(clock.now)
    check("the closed room's dua is taken", calls["dua"] == 1 and relay.close_dua_sent and relay.closed_dua_at == clock.now,
          f"dua={calls['dua']} sent={relay.close_dua_sent}")
    await programme_rounds(relay, clock, platform, 6)  # the platform is still live (its 60 s to the end)
    check("after the close-dua, while the platform is still live: the broadcast stays", relay.youtube.completed == 0,
          f"completed={relay.youtube.completed}")
    platform["live"] = None
    relay.platform_is_live = False
    relay._new_session(False)  # as follow_platform does when it sees the end (close_dua_sent is cleared there)
    before = clock.now
    said_lines.clear()
    await programme_rounds(relay, clock, platform, 1)
    check("after the close-dua: the broadcast is completed at the platform's 'not live', without the extra minute",
          relay.youtube.completed == 1 and relay.youtube_for is None and clock.now - before < 10
          and said("completing the broadcast at the session's end") == 1,
          f"completed={relay.youtube.completed} after {clock.now - before:.0f} s")
    await programme_rounds(relay, clock, platform, 3)
    check("...once", relay.youtube.completed == 1, f"completed={relay.youtube.completed}")

    # Back in the room after the close-dua (the close was misread, or the room reopened): the full wait.
    relay, calls, clock = session()
    platform = {"live": {"sessionID": "s-3", "title": "Daily Zikr"}}
    await programme_rounds(relay, clock, platform, 1)
    relay.closed_dua_at = clock.now
    platform["live"] = None
    relay.platform_is_live = False
    relay.joined = "room open"
    await programme_rounds(relay, clock, platform, 3)
    check("back in the room after the close-dua: the usual wait", relay.youtube.completed == 0, f"completed={relay.youtube.completed}")

    # A "not live" from before the dua, or a dua long ago, does not count.
    relay, calls, clock = session()
    relay.joined = None
    relay.closed_dua_at = clock.now
    check("a 'not live' from before the dua does not count", not relay._closed_for_good(clock.now - 5) and relay._closed_for_good(clock.now + 1))
    relay.closed_dua_at = clock.now - ra.YOUTUBE_CLOSED_FOR - 1
    check("nor a close-dua older than YOUTUBE_CLOSED_FOR", not relay._closed_for_good(clock.now))
    relay.closed_dua_at = clock.now
    relay._new_session(True)
    check("a new session forgets the last one's close", relay.closed_dua_at == 0.0 and not relay._closed_for_good(clock.now))


asyncio.run(lease_blip())
asyncio.run(youtube_tail())
check("a lease call has 4 s at most", ra.LEASE_TIMEOUT == 4.0 and ra.LEASE_GRACE == 90.0, f"{ra.LEASE_TIMEOUT} {ra.LEASE_GRACE}")


# 14. A silent room left open after the Shajra (12 November: 'Shajra' for
#     3 h 53 min): the Dua card after 5 minutes, and 10 minutes later the
#     session is ended through the real dua path, once.
async def silent_room():
    relay, calls, clock = live_relay("shajra")
    relay.session_tahajjud = False
    relay.room_audio.last_sound = clock.now - ra.DUA_SILENCE - 1
    await relay._session_end(clock.now)
    await settle()
    shown = relay.dua_shown and relay.dua_source == "silence" and calls["cues"] == ["dua"] and calls["dua"] == 0
    clock.now += 300
    await relay._session_end(clock.now)
    early = calls["dua"]
    clock.now += 301
    await relay._session_end(clock.now)
    await relay._session_end(clock.now + 60)
    check("silent room after the Shajra: the Dua card at 5 min, the session ended 10 min later, once",
          shown and early == 0 and calls["dua"] == 1 and calls["dua_reasons"] == ["silent"] and relay.dua_given
          and not relay.platform_live, f"shown={shown} early={early} dua={calls['dua']} reasons={calls.get('dua_reasons')}")
    # A Daily's Bayan after the Zikr, then silence in the open room: no Dua
    # card at any time; fifteen silent minutes on, the session is ended as a
    # closed room's is ("The Zikr has ended"), once.
    relay, calls, clock = live_relay("bayan-after")
    relay.session_tahajjud = False
    relay.room_audio.last_sound = clock.now - ra.DUA_SILENCE - 1
    await relay._session_end(clock.now)
    await settle()
    clock.now += ra.SILENT_END - 10
    await relay._session_end(clock.now)
    await settle()
    early = (list(calls["cues"]), calls["dua"])
    clock.now += 20
    await relay._session_end(clock.now)
    await relay._session_end(clock.now + 60)
    check("silent room after a Daily's Bayan: no Dua card, the session ended after 15 min as ended, once",
          early == ([], 0) and calls["cues"] == [] and calls["dua"] == 1 and calls["dua_reasons"] == ["ended"]
          and not relay.dua_shown and relay.dua_given and not relay.platform_live,
          f"early={early} cues={calls['cues']} dua={calls['dua']} reasons={calls.get('dua_reasons')}")
    # A relay restarted into the quiet room has heard nothing yet: that is not silence.
    relay, calls, clock = live_relay("shajra")
    relay.joined_at = clock.now - 10
    await relay._session_end(clock.now)
    await settle()
    check("just joined, nothing heard yet: no Dua card", not relay.dua_shown and calls["cues"] == [], f"cues={calls['cues']}")


asyncio.run(silent_room())


# 15. Tahajjud: the Dua card when the Shajra's chant stops (it came only after
#     the room closed, 1-2 min after the real dua). A chant of loud lines with
#     2-3 s pauses, then the quiet dua: the card ~4 s after the last line,
#     never in a pause, never without a chant, never in the Daily.
async def tahajjud_dua():
    relay, calls, clock = live_relay("shajra")
    relay.session_tahajjud = True
    levels = relay.room_audio.levels
    t0 = int(clock.now)
    feed(levels, t0 - 200, 200, 50)            # the Zikr's own sound
    relay.stage_seen, relay.stage_seen_at = "shajra", float(t0)
    t = t0
    for line in range(8):                      # 8 lines of 6 s, 3 s apart: 72 s
        feed(levels, t, 6, 72)
        feed(levels, t + 6, 3, 50)
        t += 9
    chant_end = t - 3
    feed(levels, t, 120, 51)                   # the quiet dua
    shown_at = None
    for now in range(t0 + 1, t0 + 200):
        clock.now = float(now)
        relay.room_audio.last_sound = clock.now  # the room has sound throughout (the dua is quiet, not silent)
        await relay._session_end(clock.now)
        await settle()
        if relay.dua_shown:
            shown_at = now
            break
    check("Tahajjud: the Dua card 4 s after the Shajra's chant stops, not in its pauses",
          shown_at is not None and 0 < shown_at - chant_end <= 6 and relay.dua_source == "chant" and calls["dua"] == 0,
          f"shown {None if shown_at is None else shown_at - chant_end} s after the chant, source={relay.dua_source}")

    relay, calls, clock = live_relay("shajra")
    relay.session_tahajjud = True
    t0 = int(clock.now)
    relay.room_audio.last_sound = clock.now
    feed(relay.room_audio.levels, t0 - 200, 400, 0)   # a cue in a silent Muraqaba: no chant at all
    relay.stage_seen, relay.stage_seen_at = "shajra", float(t0)
    for now in range(t0 + 1, t0 + 200):
        await relay._session_end(float(now))
    await settle()
    check("Tahajjud: no chant heard after the cue, no Dua card", not relay.dua_shown, f"cues={calls['cues']}")

    relay, calls, clock = live_relay("shajra")
    relay.session_tahajjud = False
    relay.room_audio.last_sound = clock.now
    t0 = int(clock.now)
    feed(relay.room_audio.levels, t0 - 200, 200, 50)
    feed(relay.room_audio.levels, t0, 60, 72)
    feed(relay.room_audio.levels, t0 + 60, 60, 50)
    relay.stage_seen, relay.stage_seen_at = "shajra", float(t0)
    for now in range(t0 + 1, t0 + 120):
        await relay._session_end(float(now))
    await settle()
    check("Daily: the chant stopping is not the dua (the Bayan after the Zikr follows)", not relay.dua_shown,
          f"cues={calls['cues']}")


asyncio.run(tahajjud_dua())


# 16. Daily, 13 November: 3 aameen in the Bayan after the Zikr showed the Dua
#     card five minutes early and froze the stage. A Dua card from aameen
#     followed by a minute of steady sound, with the picker hearing talk and
#     no aameen burst, goes back to bayan-after.
class _Picker:
    def __init__(self, talk):
        self.clock = 5000.0
        self.heard = [(self.clock - 5 * i, talk) for i in range(40)]  # one every 5 s, as the follower reads


async def dua_undo():
    def setup(talk=True, ameens=0, picker=True):
        relay, calls, clock = live_relay("bayan-after")
        relay.session_tahajjud = False
        relay.dua_shown, relay.dua_source, relay.dua_shown_at = True, "aameen", clock.now - 70
        relay.room_audio.last_sound = clock.now
        feed(relay.room_audio.levels, int(clock.now) - 70, 70, 60)
        relay.picker = _Picker(talk) if picker else None
        relay.ameens = [(clock.now - 5, f"m{i}") for i in range(ameens)]
        return relay, calls, clock

    relay, calls, clock = setup()
    await relay._session_end(clock.now)
    check("a minute of talk after an aameen Dua card: bayan-after again, the card gone",
          calls["cues"] == ["bayan-after"] and not relay.dua_shown and relay.platform_stage == "bayan-after"
          and relay.ameens == [] and calls["dua"] == 0, f"cues={calls['cues']} shown={relay.dua_shown}")
    relay, calls, clock = setup(ameens=3)
    await relay._session_end(clock.now)
    check("...not while members keep answering aameen (a dua spoken at length)", calls["cues"] == [] and relay.dua_shown,
          f"cues={calls['cues']}")
    relay, calls, clock = setup(talk=False)
    await relay._session_end(clock.now)
    check("...not when the picker hears no talk", calls["cues"] == [] and relay.dua_shown, f"cues={calls['cues']}")
    relay, calls, clock = setup(picker=False)
    relay._from_picker("bayan-after", "talk in 30 of 40 readings after the Shajra")  # the picker's own phase callback
    await relay._session_end(clock.now)
    check("...and the picker's bayan-after callback during the card counts as talk", calls["cues"] == ["bayan-after"],
          f"cues={calls['cues']}")
    relay, calls, clock = setup()
    relay.dua_source = "silence"
    await relay._session_end(clock.now)
    check("a Dua card from silence or the chant is never taken back this way", calls["cues"] == [], f"cues={calls['cues']}")


asyncio.run(dua_undo())


# 17. Joining: every 5 s in the session windows, every 2 min outside them;
#     the first "in" read again after half a second, the speaker at once; the
#     closed/out flip-flop is not logged, a count every 10 minutes is.
real_window, real_margin = ra.in_session_window, ra.in_pakistan_margin
ra.in_pakistan_margin = lambda now=None: False
ra.in_session_window = lambda now=None: True
relay, calls, clock = build([OUT] * 60)
run(relay)
fast = calls["join"]
ra.in_session_window = lambda now=None: False
relay, calls, clock = build([OUT] * 60)
run(relay)
slow = calls["join"]
ra.in_pakistan_margin = lambda now=None: True
relay, calls, clock = build([OUT] * 60)
run(relay)
margin = calls["join"]
ra.in_pakistan_margin = lambda now=None: False
check("join tries: every 5 s in a session window, every 20 s in the Pakistan margins, every 2 min outside",
      15 <= fast <= 25 and 4 <= margin <= 8 and slow <= 2,
      f"in the window {fast} tries in 120 s, in the margins {margin}, outside {slow}")
said_lines.clear()
relay, calls, clock = build([CLOSED, OUT] * 200)
run(relay)
check("closed/out flip-flop: one line, then a count every 10 minutes",
      said("[room] closed") + said("[room] out") == 1 and said("[room] not in the room for the last 10 min") >= 1,
      f"status lines={said('[room] closed') + said('[room] out')} counts={said('not in the room for the last')}")
ra.in_session_window, ra.in_pakistan_margin = real_window, real_margin

relay, calls, clock = build([OUT, OUT, IN, IN], speaker=[True])
started = clock.now
run(relay)
check("first 'in' read again in half a second and the speaker read at once",
      relay.joined == "room open" and relay.speaker_state is True and clock.now - started < 7,
      f"joined={relay.joined} speaker={relay.speaker_state} after {clock.now - started:.1f} s")

import calendar  # noqa: E402

instants = [calendar.timegm((2026, 11, 13, 15, 0, 0)), calendar.timegm((2026, 7, 1, 22, 15, 0)),
            calendar.timegm((2026, 3, 8, 6, 59, 0)), calendar.timegm((2026, 3, 8, 7, 0, 0))]
zoned = [ra.new_york_minutes(t) for t in instants]
saved_zoneinfo = sys.modules.get("zoneinfo")
sys.modules["zoneinfo"] = None  # as on a server without tzdata: the US rule on the UTC clock
fallback = [ra.new_york_minutes(t) for t in instants]
if saved_zoneinfo is not None:
    sys.modules["zoneinfo"] = saved_zoneinfo
else:
    del sys.modules["zoneinfo"]
check("New York minutes (zoneinfo, and the US rule without it): 10:00 EST, 18:15 EDT, 01:59 EST, 03:00 EDT",
      zoned == fallback == [600, 1095, 119, 180], f"zoned={zoned} fallback={fallback}")
check("session windows: Daily 09:45-13:00, Tahajjud 18:15-20:00 (New York)",
      ra.in_session_window(instants[0]) and ra.in_session_window(instants[1])
      and ra.in_session_window(calendar.timegm((2026, 11, 13, 14, 50, 0)))       # 09:50 EST
      and not ra.in_session_window(calendar.timegm((2026, 11, 13, 20, 0, 0))), "")
check("Pakistan-time margins: 19:00-00:30 and 01:30-06:30 PKT, not 12:00 or 07:00 PKT",
      ra.in_pakistan_margin(calendar.timegm((2026, 6, 1, 16, 30, 0)))             # 21:30 PKT, a summer Daily
      and ra.in_pakistan_margin(calendar.timegm((2026, 6, 1, 21, 45, 0)))         # 02:45 PKT, a summer Tahajjud
      and not ra.in_pakistan_margin(calendar.timegm((2026, 6, 1, 7, 0, 0)))       # 12:00 PKT
      and not ra.in_pakistan_margin(calendar.timegm((2026, 6, 1, 2, 0, 0))), "")  # 07:00 PKT


# 18. The speaker: never pressed unless the room read "in" twice in a row;
#     a speaker seen on during this join that reads off (the room closing:
#     D10, D11, D13 were each pressed into) waits SPEAKER_OFF_WAIT before a
#     press, and the closing ends the join first; a live, silent room whose
#     speaker is off is rejoined after 90 s, not 10 minutes (T09: seven
#     silent minutes) - but not a room heard since the join whose icon just
#     cannot be read (the Tahajjud's Muraqabat are minutes of silence).
async def speaker_guard():
    relay, calls, clock = build([], speaker=[False] * 50)
    relay.joined, relay.joined_at = "room open", clock.now - 300
    view = types.SimpleNamespace(ok=True, first=lambda **k: None)
    relay.in_streak = 1
    await relay._check_speaker(view)
    once = calls["press"]
    relay.in_streak = 5
    relay.speaker_fixed_at = 0.0
    await relay._check_speaker(view)
    check("speaker: not pressed on one 'in' read; pressed at once when steadily in and never seen on",
          once == 0 and calls["press"] >= 1, f"one read={once} steady={calls['press']}")

    relay, calls, clock = build([], speaker=[True] + [False] * 50)
    relay.joined, relay.joined_at, relay.in_streak = "room open", clock.now - 3600, 5
    await relay._check_speaker(view)            # on
    clock.now += 15
    await relay._check_speaker(view)            # off: the room is closing, most likely
    held = calls["press"]
    clock.now += 30
    await relay._check_speaker(view)            # 30 s on, still off: still waiting
    still = calls["press"]
    clock.now += 20
    await relay._check_speaker(view)            # 50 s on: pressed (it was not a closing)
    check("speaker on, then off: not pressed for 45 s (a closing room greys it), pressed after",
          held == 0 and still == 0 and calls["press"] >= 1 and said("[speaker] went off") >= 1,
          f"at once={held} at 30 s={still} at 50 s={calls['press']}")


asyncio.run(speaker_guard())
relay, calls, clock = build([IN] * 70, speaker=[False] * 2000, platform_live=True)
run(relay)
check("a live, silent room with the speaker not on: rejoined after 90 s, not 10 minutes",
      calls.get("leave", 0) == 1 and said("[speaker] rejoining the room") >= 1, f"leaves={calls.get('leave', 0)}")
relay, calls, clock = build([IN] * 70, speaker=[None] * 2000, platform_live=True)
relay.room_audio.last_sound = clock.now + 20  # heard once joined, then a long silent Muraqaba
run(relay)
check("...but a room heard since the join, its icon unreadable, in a long silence: left alone",
      calls.get("leave", 0) == 0, f"leaves={calls.get('leave', 0)}")


# 19. The session id with every cue and dua (the platform's PR2 check did
#     nothing: the relay never sent it); without one, the cue is as before.
import cues as cue_module  # noqa: E402

sent = []
platform_cues = cue_module.PlatformCues("https://p", "our-sheikh", "t")
platform_cues._send = lambda url, body: (sent.append(dict(body)), (201, "{}"))[1]
platform_cues.post("latifa-1", "id-1")
platform_cues.dua()
platform_cues.session_id = "s-42"
platform_cues.post("latifa-2", "id-2")
platform_cues.dua("closed")
platform_cues.dua("silent")
platform_cues.dua("ended")
check("no session yet: cues and the dua as before (no sessionID)", "sessionID" not in sent[0] and sent[1] == {"state": "dua"},
      f"{sent[:2]}")
check("with a session: sessionID in every cue and dua; the closed dua says so",
      sent[2] == {"id": "id-2", "stageID": "latifa-2", "sessionID": "s-42"}
      and sent[3] == {"state": "dua", "reason": "closed", "closed": True, "sessionID": "s-42"}
      and sent[4] == {"state": "dua", "reason": "silent", "sessionID": "s-42"}, f"{sent[2:]}")
check("a long silence with no dua to show ends as a closed room does (no Dua card)",
      sent[5] == {"state": "dua", "reason": "ended", "closed": True, "sessionID": "s-42"}, f"{sent[5:]}")


async def session_traced():
    relay, calls, clock = build([], platform_live=False)
    real_get, fake = ra._get_json, ra.asyncio.sleep
    ra._get_json = lambda url: {"halqahs": [{"id": "our-sheikh", "live": {"sessionID": "s-7"}, "stage": {"stageID": "latifa-1"}}]}

    async def one_round(seconds):
        raise Stop

    ra.asyncio.sleep = one_round
    try:
        await relay.follow_platform()
    except Stop:
        pass
    ra.asyncio.sleep, ra._get_json = fake, real_get
    check("the session id read from the platform's live entry reaches the cue sender",
          relay.session_id == "s-7" and relay.platform_cues.session_id == "s-7", f"{relay.session_id}")
    relay.platform_cues.start = lambda title: (201, '{"state":"live","sessionID":"s-8","started":true}')
    relay.platform_live, relay.last_start_try = False, 0.0
    await relay._start_now("test")
    check("...and from the start answer", relay.platform_cues.session_id == "s-8", f"{relay.platform_cues.session_id}")


asyncio.run(session_traced())
relay, calls, clock = build([IN] * 3 + [CLOSED] + [OUT] * 32 + [CLOSED] + [OUT] * 5 + [CLOSED], platform_live=True)
run(relay)
check("the room-closed dua goes with its reason", calls.get("dua_reasons") == ["closed"], f"{calls.get('dua_reasons')}")

# ---------------------------------------------------------------------------
# 13 November review of relay/roomlogic.

# 20. A closed room shows itself for 2-26 s before Paltalk's "not open" (24
#     times in 5 days). With the first "in" read again after half a second,
#     that is two reads: the relay may join, but must not start the platform's
#     Zikr (a notice to every member) until the room has stayed open
#     ROOM_OPEN_STEADY s, or is heard.
relay, calls, clock = build([OUT, OUT] + [IN] * 4 + [CLOSED] + [OUT] * 5)
run(relay)
check("a closed room 'in' for ~10 s, then 'not open': no platform start", calls["start"] == 0 and relay.joined is None,
      f"starts={calls['start']} joined={relay.joined}")
relay, calls, clock = build([OUT, OUT] + [IN] * 10 + [CLOSED] + [OUT] * 5)
run(relay)
check("...nor 'in' for ~22 s", calls["start"] == 0, f"starts={calls['start']}")
relay, calls, clock = build([OUT] + [IN] * 4)
began = clock.now
relay.room_audio = loud(clock)
starts_at = {}
real_start = relay.platform_cues.start


def timed_start(title):
    starts_at.setdefault("t", clock.now - began)
    return real_start(title)


relay.platform_cues.start = timed_start
run(relay)
check("an open room with sound in it starts at once (a closed room has none)",
      calls["start"] == 1 and starts_at.get("t", 99) < 8, f"starts={calls['start']} after {starts_at.get('t')} s")


# 20b. 14 November: two closed rooms read "in" for 21 and 27 s (09:04:51 and
#      09:56:17); the speaker was pressed and never showed on; the second was
#      3 s short of starting a Daily Zikr 34 minutes early. Steadiness alone
#      starts the Zikr only when the speaker has been confirmed on; without
#      that, only sound, or ROOM_OPEN_UNCONFIRMED s of steady "in".
def start_time(relay, calls, clock):
    """Runs the relay; seconds from the room's first "in" to the platform start (None: never)."""
    at = {}
    real = relay.platform_cues.start

    def timed(title):
        at.setdefault("t", clock.now - (relay.in_since or clock.now))
        return real(title)

    relay.platform_cues.start = timed
    run(relay)
    return at.get("t")


relay, calls, clock = build([OUT, OUT] + [IN] * 3 + [CLOSED] + [OUT] * 5, speaker=[False] * 200)
after = start_time(relay, calls, clock)
check("14 Nov 09:04: 'in' ~21 s, speaker pressed and never on, then 'not open': no start",
      calls["start"] == 0 and relay.joined is None and calls["press"] == 2, f"starts={calls['start']} presses={calls['press']}")
# The same phantom lasting 60 s (it would have started a Zikr at 30 s before today).
relay, calls, clock = build([OUT, OUT] + [IN] * 12 + [CLOSED] + [OUT] * 5, speaker=[False] * 200)
ins = {}
real_status = pt.room_status


def stamped(view, markers, room=""):
    answer = real_status(view, markers, room)
    if answer[0] == "in":
        ins.setdefault("first", clock.now)
        ins["last"] = clock.now
    return answer


pt.room_status = stamped
after = start_time(relay, calls, clock)
check("...nor when such a room stays 'in' past ROOM_OPEN_STEADY with its speaker never on",
      calls["start"] == 0 and ra.ROOM_OPEN_STEADY + 5 < ins["last"] - ins["first"] < ra.ROOM_OPEN_UNCONFIRMED,
      f"starts={calls['start']} in for {ins['last'] - ins['first']:.0f} s")
# The speaker cannot be read at all (None): the same.
relay, calls, clock = build([IN] * 14, speaker=[None] * 200)
after = start_time(relay, calls, clock)
check("a room whose speaker cannot be read does not start on 30 s of steadiness", calls["start"] == 0, f"start after {after} s")
# ...but it does start once it has stayed in ROOM_OPEN_UNCONFIRMED s.
relay, calls, clock = build([IN] * 60, speaker=[None] * 400)
after = start_time(relay, calls, clock)
check("...and starts after ROOM_OPEN_UNCONFIRMED s of steady 'in'",
      calls["start"] == 1 and after is not None and ra.ROOM_OPEN_UNCONFIRMED <= after < ra.ROOM_OPEN_UNCONFIRMED + 6,
      f"starts={calls['start']} after {after} s")
# ...or at once when it is heard, whatever the speaker's icon says.
relay, calls, clock = build([IN] * 5, speaker=[None] * 200)
relay.room_audio = loud(clock)
after = start_time(relay, calls, clock)
check("...or at once when heard, speaker read or not (the Tahajjud: joined with the Zikr sounding)",
      calls["start"] == 1 and after is not None and after < 8, f"starts={calls['start']} after {after} s")
# Today's real opening: 10:29:48 in, speaker off, pressed, on 2 s later; started 10:30:19 (31 s).
relay, calls, clock = build([IN] * 20, speaker=[False, True, True])
after = start_time(relay, calls, clock)
check("14 Nov 10:29:48: muted at join, switched on at once: starts as it did, on ROOM_OPEN_STEADY",
      calls["start"] == 1 and after is not None and ra.ROOM_OPEN_STEADY <= after <= 31 and calls["press"] == 1,
      f"starts={calls['start']} after {after} s presses={calls['press']}")
# Confirmed on, then one read of the icon fails as the 30 s come up: not held up.
relay, calls, clock = build([IN] * 20, speaker=[True] + [None] * 200)
after = start_time(relay, calls, clock)
check("the speaker confirmed on earlier in the join, unreadable later: still starts on ROOM_OPEN_STEADY",
      calls["start"] == 1 and after is not None and ra.ROOM_OPEN_STEADY <= after <= 31, f"after {after} s")
# The speaker already on at the join: as before.
relay, calls, clock = build([IN] * 20)
after = start_time(relay, calls, clock)
check("the speaker on at the join: starts on ROOM_OPEN_STEADY as before",
      calls["start"] == 1 and after is not None and ra.ROOM_OPEN_STEADY <= after <= 31, f"after {after} s")
pt.room_status = real_status
# A real, silent room whose speaker cannot be read and which reads "out" once
# every 80 s (the relay stays joined: LEAVE_AFTER): the 90 s count from the
# join, not from the last "out" read (it never started: 0 starts in 466 s).
relay, calls, clock = build(([IN] * 38 + [OUT]) * 3, speaker=[None] * 2000)
joined_for = {}
real_start = relay.platform_cues.start


def start_since_join(title):
    joined_for.setdefault("t", clock.now - relay.joined_at)
    return real_start(title)


relay.platform_cues.start = start_since_join
run(relay)
check("speaker unreadable, silent, one 'out' read every 80 s: starts ROOM_OPEN_UNCONFIRMED s after the join",
      calls["start"] == 1 and ra.ROOM_OPEN_UNCONFIRMED <= joined_for.get("t", 0) < ra.ROOM_OPEN_UNCONFIRMED + 8,
      f"starts={calls['start']} after {joined_for.get('t')} s in the room")
# ...and never on a round that reads "out", however long the join.
relay, calls, clock = build([IN] * 3 + [OUT], speaker=[None] * 50)
run(relay)
relay.joined_at = clock.now - 500
asyncio.run(relay._track_on_air())
check("...but not while the room reads 'out'", calls["start"] == 0 and relay.joined and relay.in_since is None, f"starts={calls['start']}")
# A closed room that flickers in and out for a while before "not open": each
# join is far shorter than ROOM_OPEN_UNCONFIRMED, and nothing starts.
relay, calls, clock = build(([IN] * 4 + [OUT] * 2) * 4 + [CLOSED] + [OUT] * 12 + [IN] * 4 + [CLOSED] + [OUT] * 3, speaker=[None] * 2000)
run(relay)
check("a closed room flickering 'in' and 'out' before 'not open', twice: no start", calls["start"] == 0 and relay.joined is None,
      f"starts={calls['start']}")
# A closed room, then the real (silent, muted) room 10 s later: the speaker is
# not pressed again within 90 s of the last press, so it is confirmed on, and
# the Zikr started, later than 30 s - but within ROOM_OPEN_UNCONFIRMED of the
# real join. Left so on purpose: one press per 90 s, closed rooms included.
relay, calls, clock = build([OUT, OUT] + [IN] * 3 + [CLOSED] + [OUT] * 4 + [IN] * 60, speaker=[False])
room = {"reads": 0, "on": False}
real_status = pt.room_status


def counted(view, markers, name=""):
    room["reads"] += 1
    return real_status(view, markers, name)


def pressed(view):
    calls["press"] += 1
    if room["reads"] > 10:  # the real room's speaker answers a press; the closed room's never did
        room["on"] = not room["on"]
    return True


pt.room_status = counted
pt.speaker_on = pt.icon_on = lambda *_: room["on"]
pt.press_speaker = pressed
started = {}


def started_now(title):
    started.setdefault("t", clock.now - relay.joined_at)
    calls["start"] += 1
    return 201, "{}"


relay.platform_cues.start = started_now
run(relay)
check("a closed room, then the real one 10 s later: starts within ROOM_OPEN_UNCONFIRMED s of the real join, 3 presses in all",
      calls["start"] == 1 and ra.ROOM_OPEN_STEADY <= started.get("t", 0) <= ra.ROOM_OPEN_UNCONFIRMED and calls["press"] == 3,
      f"starts={calls['start']} after {started.get('t')} s presses={calls['press']}")
pt.room_status = real_status


# 21. pywin32 that will not load (9 November): a few tries, then a fresh
#     process (the scheduled task does not restart a program that exited with
#     an error code), at most PYWIN32_STARTS times.
import builtins  # noqa: E402
import os  # noqa: E402


def pywin32_case(fails, starts_env=None):
    real_import = builtins.__import__
    tries = {"n": 0}

    def fake_import(name, *a, **k):
        if name == "win32ui":
            tries["n"] += 1
            if tries["n"] <= fails:
                raise ImportError("DLL load failed while importing win32ui")
            return types.ModuleType("win32ui")
        if name == "win32gui":
            return types.ModuleType("win32gui")
        return real_import(name, *a, **k)

    spawned, slept = [], []
    saved = os.environ.get("RELAY_PYWIN32_STARTS")
    if starts_env is None:
        os.environ.pop("RELAY_PYWIN32_STARTS", None)
    else:
        os.environ["RELAY_PYWIN32_STARTS"] = starts_env
    builtins.__import__ = fake_import
    exited = None
    try:
        ra.check_pywin32(sleep=slept.append, spawn=lambda args, **k: spawned.append((args, k["env"]["RELAY_PYWIN32_STARTS"])))
    except SystemExit as stop:
        exited = stop.code
    finally:
        builtins.__import__ = real_import
        if saved is None:
            os.environ.pop("RELAY_PYWIN32_STARTS", None)
        else:
            os.environ["RELAY_PYWIN32_STARTS"] = saved
    return tries["n"], spawned, slept, exited


n, spawned, slept, exited = pywin32_case(fails=1)
check("pywin32: a failed first import tried again in-process, no exit", n == 2 and not spawned and exited is None,
      f"tries={n} spawned={spawned} exited={exited}")
n, spawned, slept, exited = pywin32_case(fails=99)
check("pywin32 never loads: 3 tries, then a fresh relay process (counted) and exit 3",
      n == 3 and len(spawned) == 1 and spawned[0][1] == "1" and exited == 3 and slept[-1] == 30.0,
      f"tries={n} spawned={spawned} slept={slept} exited={exited}")
n, spawned, slept, exited = pywin32_case(fails=99, starts_env=str(ra.PYWIN32_STARTS))
check("...and after PYWIN32_STARTS fresh starts: gives up, no more processes", not spawned and exited == 3,
      f"spawned={spawned} exited={exited}")


# 22. The aameen Dua card is taken back only in its first UNDO_WINDOW s, and
#     never once members have answered it with UNDO_AMEENS aameen: a real
#     Urdu dua goes on for minutes and reads as talk just like the Bayan.
async def undo_limits():
    def setup(age):
        relay, calls, clock = live_relay("bayan-after")
        relay.session_tahajjud = False
        relay.dua_shown, relay.dua_source, relay.dua_shown_at = True, "aameen", clock.now - age
        relay.room_audio.last_sound = clock.now
        feed(relay.room_audio.levels, int(clock.now) - 70, 70, 60)
        relay.picker = _Picker(True)
        return relay, calls, clock

    relay, calls, clock = setup(ra.UNDO_WINDOW + 30)
    await relay._session_end(clock.now)
    check("an aameen Dua card older than UNDO_WINDOW is never taken back", calls["cues"] == [] and relay.dua_shown,
          f"cues={calls['cues']}")
    relay, calls, clock = setup(90)
    relay.ameens_after_card = ra.UNDO_AMEENS
    await relay._session_end(clock.now)
    check("...nor one members have answered with UNDO_AMEENS aameen", calls["cues"] == [] and relay.dua_shown,
          f"cues={calls['cues']}")


asyncio.run(undo_limits())
relay, calls, clock = build([IN] * 4, platform_live=True, stage="bayan-after",
                            chat=[[], [("a", "aameen"), ("b", "Ameen")], [("c", "آمین")]])
relay.dua_shown = True
run(relay)
check("aameen while the card is up are counted", relay.ameens_after_card == 3, f"{relay.ameens_after_card}")


# 23. The Tahajjud's chant rule is armed only for a Shajra after at least
#     CHANT_AFTER_FOR s of Masjid-e-Nabawi (a Shajra cue that came early by
#     mistake brought the card up mid-Muraqaba in the replays).
async def chant_armed(before, lasted):
    relay, calls, clock = live_relay(before)
    relay.session_tahajjud = True
    levels = relay.room_audio.levels
    t0 = int(clock.now)
    relay.room_audio.last_sound = clock.now           # the room has sound: no silence card here
    feed(levels, t0 - 300, 300, 50)
    await relay._session_end(float(t0 - lasted))      # the stage before, seen `lasted` s ago
    relay.platform_stage = "shajra"
    await relay._session_end(float(t0))               # the Shajra's cue
    feed(levels, t0, 60, 72)                          # its chant
    feed(levels, t0 + 60, 60, 51)                     # the quiet dua
    for now in range(t0 + 1, t0 + 120):
        clock.now = float(now)
        relay.room_audio.last_sound = clock.now
        await relay._session_end(clock.now)
        await settle()
        if relay.dua_shown:
            break
    return relay.dua_shown and relay.dua_source == "chant"


check("chant rule: armed for a Shajra after 60 s of Masjid-e-Nabawi", asyncio.run(chant_armed("masjid-nabawi", 60)), "")
check("...not after only 20 s of it (a misread mid-stage)", not asyncio.run(chant_armed("masjid-nabawi", 20)), "")
check("...not after Rauza-e-Athar or Sair-e-Kaaba (a misread call)",
      not asyncio.run(chant_armed("rauza-athar", 120)) and not asyncio.run(chant_armed("sair-kaaba", 120)), "")
from room_levels import CHANT_CAP, RoomLevels, chant_over  # noqa: E402

meter = RoomLevels()
feed(meter, 0, 300, 40)
feed(meter, 300, 140, 40)                             # the cue at 300: quiet for its first 140 s
feed(meter, 440, 40, 70)                              # then a loud voice
feed(meter, 480, 20, 40)
late = [now for now in range(301, 500) if chant_over(meter.since(now - 180), 300.0, now)]
check("CHANT_CAP is a deadline: loud seconds that only come after it show no card", late == [],
      f"card at {late[:1]} (cap {CHANT_CAP})")


# 24. A lease lapse: a stage the picker hears waits for the lease like a
#     typed cue (it was dropped as "no Zikr is being relayed"); the silent
#     end is never sent without the lease (a standby relay ends nothing).
async def lapse_picker():
    relay, calls, clock = live_relay("latifa-2")
    relay.loop = asyncio.get_running_loop()
    relay.lease_deadline = _time.monotonic() - 5      # lapsed, inside the grace
    waited = {"n": 0}
    fake = ra.asyncio.sleep

    async def renew_after_three(seconds):
        waited["n"] += 1
        if waited["n"] == 3:
            relay.lease_deadline = float("inf")
        await fake(seconds)

    ra.asyncio.sleep = renew_after_three
    said_lines.clear()
    relay._picked("latifa-3", "a call")
    await settle()
    ra.asyncio.sleep = fake
    check("lease lapsed: the picker's stage waits and is sent when the lease is renewed",
          calls["cues"] == ["latifa-3"] and said("no Zikr is being relayed") == 0, f"cues={calls['cues']}")

    relay, calls, clock = live_relay("shajra")
    relay.dua_shown, relay.dua_shown_at, relay.dua_source = True, clock.now - 2000, "silence"
    relay.room_audio.last_sound = clock.now - 2000
    relay.lease = False
    await relay._session_end(clock.now)
    check("no lease: the silent end is not sent", calls["dua"] == 0 and not relay.silent_end_sent, f"dua={calls['dua']}")


asyncio.run(lapse_picker())


# ---------------------------------------------------------------------------
# 15 November: the start path. Paltalk joins rooms muted (the speaker came on
# 44-99 s after the room's link on the Tahajjud joins), the picker was wiped
# at the platform's session start (8-31 s after the relay could hear), and
# the join's first chat read threw away what was on screen.

class OldPicker:
    """The picker as the relay drives it: reset() and tahajjud only (v2)."""

    def __init__(self, relay=None, stage=None):
        self.calls: list = []
        self.tahajjud = None
        self.relay, self.stage = relay, stage

    def reset(self):
        self.calls.append("reset")


class NewPicker(OldPicker):
    """The follower: announce() gives what it heard since the join (here at
    once, from the caller's thread: the strictest case for the relay), and
    speaker_on() is told when the room can be heard."""

    def announce(self):
        self.calls.append(("announce", self.relay.platform_is_live if self.relay else None))
        if self.stage and self.relay is not None:
            self.relay._from_picker(self.stage, "heard before the Zikr was live @12.0")

    def speaker_on(self):
        self.calls.append("speaker_on")


def platform_round(relay, live=True, stage=None):
    """One round of follow_platform reading the platform as `live`."""
    real_get, fake = ra._get_json, ra.asyncio.sleep
    entry = {"id": "our-sheikh", "live": {"sessionID": "s-15"} if live else None, "stage": {"stageID": stage} if stage else None}
    ra._get_json = lambda url: {"halqahs": [entry]}

    async def one_round(seconds):
        raise Stop

    async def go():
        ra.asyncio.sleep = one_round
        try:
            await relay.follow_platform()
        except Stop:
            pass
        finally:
            ra.asyncio.sleep, ra._get_json = fake, real_get
    return go()


# 25. The speaker at the join: right after each join try in a session window
#     (or with a Zikr live) the relay switches the speaker on at once
#     (paltalk_ui.unmute_room), and the picker listens afresh from then - not
#     again when the relay is in the room - and is told once that the room
#     can be heard. Never outside the windows; "unsure" leaves the press to
#     _check_speaker in the room, as before.
real_window, real_margin = ra.in_session_window, ra.in_pakistan_margin
try:
    ra.in_session_window = lambda now=None: True
    ra.in_pakistan_margin = lambda now=None: False
    said_lines.clear()
    relay, calls, clock = build([OUT, OUT, IN, IN] + [IN] * 3, speaker=[True], unmute=("on", 3.2))
    picker = relay.picker = NewPicker(relay)
    run(relay)
    check("a join try in a session window: the speaker switched on right after it, and said so",
          calls["unmute"] == 1 and said("[speaker] switched on 3.2 s after the room's link") == 1 and calls["press"] == 0,
          f"probes={calls['unmute']} presses={calls['press']}")
    check("the picker listens afresh from the speaker coming on, and not again when in the room (one session a join)",
          picker.calls[:2] == ["reset", "speaker_on"] and picker.calls.count("reset") == 1 and relay.joined
          and relay.picker_serial == relay.join_serial and picker.tahajjud == ra.tahajjud_hours(), f"{picker.calls}")
    check("...and is told the room can be heard once, though the icon reads on again in the room",
          picker.calls.count("speaker_on") == 1, f"{picker.calls}")

    said_lines.clear()
    relay, calls, clock = build([OUT] * 4 + [IN, IN, IN], speaker=[True], unmute=[("on", 2.0), ("already", 0.4)])
    picker = relay.picker = NewPicker(relay)
    run(relay)
    check("16 Nov: the speaker confirmed on at the link is the room open - in the room at once, no second try "
          "while walks still read 'out' (under LEAVE_AFTER), the picker not wiped",
          calls["unmute"] == 1 and calls["join"] == 1 and relay.joined and picker.calls == ["reset", "speaker_on"]
          and relay.join_serial == 1 and relay.picker_serial == relay.join_serial
          and said("in the room: the room is open: its speaker came on") == 1,
          f"probes={calls['unmute']} joins={calls['join']} {picker.calls} serial={relay.join_serial} joined={relay.joined}")

    # "already" (the tab of the last try still open, its speaker on): the same
    # join, the picker not wiped - as before.
    relay, calls, clock = build([OUT] * 2 + [CLOSED] + [OUT] * 2 + [IN, IN, IN], speaker=[True],
                                unmute=[("unsure", 2.0), ("already", 0.4)])
    picker = relay.picker = NewPicker(relay)
    run(relay)
    check("a later try finding the speaker on already: the same join - the picker is not wiped",
          calls["unmute"] >= 2 and picker.calls.count("reset") == 1 and relay.picker_serial == relay.join_serial,
          f"probes={calls['unmute']} {picker.calls} serial={relay.join_serial}")

    said_lines.clear()
    relay, calls, clock = build([OUT, IN, IN] + [IN] * 30, unmute=("unsure", 4.1))
    picker = relay.picker = NewPicker(relay)
    pressed_at = []
    speaker = {"on": False}   # a real room whose icon was slow to redraw: off until the room's own press

    def press_on(v):
        pressed_at.append(clock.now)
        calls["press"] += 1
        speaker["on"] = True
        return True

    pt.speaker_on = pt.icon_on = lambda *a: speaker["on"]
    pt.press_speaker = press_on
    run(relay)
    check("'unsure' (pressed, never green, pressed back): said; the picker afresh at the join; the room's own press waits "
          f"{ra.PROBE_PRESS_HOLD:.0f} s after the probe's pair (a closed room that read 'in' took both on 14 Nov), then as before",
          said("pressed 4.1 s after the room's link") == 1 and calls["press"] == 1 and relay.speaker_state is True
          and pressed_at and pressed_at[0] - relay.probe_pressed_at >= ra.PROBE_PRESS_HOLD
          and said("off, not pressed: the probe's press") == 1 and picker.calls == ["reset", "speaker_on"],
          f"presses={calls['press']} at {[round(t - relay.probe_pressed_at, 1) for t in pressed_at]} picker={picker.calls}")

    # A closed room whose tab takes presses and counts a stale 187 chatters (review: the 30 s pause after its
    # press kept the probe from 12 of 14 openings that fell in it): probed at every try, pressed once, and not
    # again while it counts 187 - a room opening counts its own first members.
    def stale_tab(room, budget=None, hold=None, **_):
        calls["unmute"] += 1
        calls["holds"].append(hold)
        pt.probe_saw = {"chatters": 187, "icon": False, "button": True}
        return ("unchanged", 0.1) if hold == 187 else ("unsure", 4.5)

    said_lines.clear()
    relay, calls, clock = build([OUT] * 40)
    pt.unmute_room = stale_tab
    run(relay)
    holds = calls["holds"]
    check("a closed room that takes presses: probed at every try (not paused), pressed once, then held at its 187 chatters",
          calls["join"] >= 10 and calls["unmute"] == calls["join"] and holds[0] is None and holds[1:] == [187] * (len(holds) - 1)
          and said("not pressed again at 187 chatters") == 1 and said("(187 chatters, icon off): pressed again") == 1,
          f"tries={calls['join']} probes={calls['unmute']} holds={holds[:4]}")
    check("...what the probes saw is counted for the 10-minute [room] line",
          relay.unmute_seen.get("unsure (187 chatters, icon off)") == 1
          and relay.unmute_seen.get("unchanged (187 chatters, icon off)") == calls["unmute"] - 1, f"{relay.unmute_seen}")
    answers = iter([("unsure", 4.5, 187), ("unchanged", 0.1, 187), ("on", 1.0, 4)])

    def opens(room, budget=None, hold=None, **_):
        calls["holds"].append(hold)
        what, took, count = next(answers)
        pt.probe_saw = {"chatters": count, "icon": what == "on", "button": True}
        return what, took

    relay, calls, clock = build([OUT] * 7 + [IN] * 4, speaker=[True])
    pt.unmute_room = opens
    run(relay)
    check("...the room opening meanwhile (its own count) is switched on at its try, and the hold ends",
          calls["holds"] == [None, 187, 187] and relay.unmute_hold is None and relay.joined
          and said("[speaker] switched on 1.0 s after the room's link") == 1,
          f"holds={calls['holds']} hold={relay.unmute_hold} joined={relay.joined}")

    ra.in_session_window = lambda now=None: False
    relay, calls, clock = build([OUT, IN, IN, IN], speaker=[True], unmute=("on", 1.0))
    picker = relay.picker = OldPicker(relay)
    run(relay)
    check("outside the session windows and the Pakistan-time margins: no probe; the picker (v2: no speaker_on) afresh at the join",
          calls["unmute"] == 0 and picker.calls == ["reset"] and relay.join_serial == 1, f"probes={calls['unmute']} {picker.calls}")
    ra.in_pakistan_margin = lambda now=None: True
    relay, calls, clock = build([OUT, IN, IN, IN], speaker=[True], unmute=("on", 1.0))
    run(relay)
    check("...in the Pakistan-time margins (the sessions drift into them over the year): probed",
          calls["unmute"] == 1, f"probes={calls['unmute']}")
    ra.in_pakistan_margin = lambda now=None: False
    relay, calls, clock = build([OUT, IN, IN, IN], speaker=[True], unmute=("on", 1.0))
    relay.left_room_at = clock.now - 300
    run(relay)
    check("...and within 10 minutes of leaving the room (a drop mid-Zikr): probed", calls["unmute"] == 1, f"probes={calls['unmute']}")

    relay, calls, clock = build([OUT, IN, IN, IN], speaker=[True], unmute=("already", 0.6), platform_live=True)
    picker = relay.picker = NewPicker(relay)
    run(relay)
    check("a Zikr live (a rejoin): the speaker looked at after the link even outside the windows; the picker not wiped",
          calls["unmute"] == 1 and said("[speaker] on already 0.6 s after the room's link") == 1
          and picker.calls == ["speaker_on"], f"probes={calls['unmute']} {picker.calls}")

    # The switch: the probe off (unmute-off.flag, PALTALK_UNMUTE=off, or the walk switch), said once; back on, said once.
    ra.in_session_window = lambda now=None: True
    said_lines.clear()
    relay, calls, clock = build([OUT] * 36, unmute=("not open", 5.0))
    switch = {"now": "walk-old.flag"}
    pt.unmute_switch = lambda: switch["now"]
    real_try = pt.try_join

    def try_join(*a):
        if calls["join"] == 6:
            switch["now"] = ""   # the flag taken away
        return real_try(*a)

    pt.try_join = try_join
    run(relay)
    check("the walk switch on: no probe after the link (as on 14 November), said once; taken away: probed again, said once",
          calls["join"] >= 10 and calls["unmute"] == calls["join"] - 6
          and said("[speaker] walk-old.flag: no speaker probe after the room's link") == 1
          and said("the speaker probe after the room's link is on again") == 1,
          f"tries={calls['join']} probes={calls['unmute']}")

    # 25b. The 16 November Tahajjud: the room's tab open from 18:43:44, "in"
    #      read only at 18:45:24, the speaker on at 18:45:47 - the whole
    #      opening recited into a muted Paltalk. The probe at the link found
    #      the room still drawing; nothing looked again until the two walks.
    #      Now the probe is repeated while the tab is open and not "in" yet.
    said_lines.clear()
    relay, calls, clock = build([OUT] + [UNKNOWN] * 8 + [IN] * 4, speaker=[True],
                                unmute=[("absent", 8.0), ("not open", 5.0), ("on", 2.0)])
    picker = relay.picker = NewPicker(relay)
    run(relay)
    first_on = next((i for i, line in enumerate(said_lines) if "switched on while joining" in line), None)
    first_in = next((i for i, line in enumerate(said_lines) if line.startswith("in the room")), None)
    check("16 Nov: the room still drawing at the link - probed again while joining, the speaker on before 'in'",
          calls["join"] == 1 and calls["unmute"] == 3 and first_on is not None and first_in is not None and first_on < first_in
          and relay.join_serial == 1 and picker.calls[:2] == ["reset", "speaker_on"] and picker.calls.count("reset") == 1,
          f"tries={calls['join']} probes={calls['unmute']} on@{first_on} in@{first_in} serial={relay.join_serial} {picker.calls}")
    check("...the reprobes press (the first unconfirmed press not reached yet) and hear the room",
          all(a.get("press") is True and callable(a.get("heard")) for a in calls["probe_args"]), f"{calls['probe_args']}")

    # A tab that never confirms (a closed room's, before its notice): one press
    # at the link; later probes only look until REPROBE_PRESS_AFTER s after it,
    # then at most REPROBE_PRESSES unconfirmed presses for the link.
    said_lines.clear()
    relay, calls, clock = build([OUT] + [UNKNOWN] * 60, unmute=("unsure", 4.0))
    relay.picker = NewPicker(relay)
    link_at = []
    real_try = pt.try_join

    def try_join_at(*a):
        link_at.append(clock.now)
        return real_try(*a)

    pt.try_join = try_join_at

    def never_green(room, budget=None, hold=None, press=True, **kwargs):
        calls["unmute"] += 1
        calls["probe_args"].append({"press": press, **kwargs})
        return ("unsure", 4.0) if press else ("unchanged", 0.2)

    calls["probe_args"] = []
    pt.unmute_room = never_green
    run(relay)
    presses = [a.get("press") for a in calls["probe_args"]]
    check("an unconfirmed tab: pressed at the link, then only looked at, at most "
          f"{ra.REPROBE_PRESSES} presses for the link",
          calls["join"] == 1 and presses[0] is True and presses[1] is False and presses.count(True) == ra.REPROBE_PRESSES
          and relay.unsure_count == ra.REPROBE_PRESSES,
          f"probes={calls['unmute']} presses={presses[:12]} unsure={relay.unsure_count}")
    check("...no reprobe after REPROBE_FOR s from the link",
          calls["unmute"] <= 1 + ra.REPROBE_FOR / ra.REPROBE_EVERY + 1, f"probes={calls['unmute']}")

    # Once in the room the backstop (_check_speaker) is the speaker's: no reprobes.
    relay, calls, clock = build([OUT, IN, IN] + [IN] * 10, speaker=[True], unmute=("absent", 0.2))
    relay.picker = NewPicker(relay)
    run(relay)
    check("in the room: no reprobe (the in-room check reads the icon)", calls["unmute"] == 1, f"probes={calls['unmute']}")
finally:
    ra.in_session_window, ra.in_pakistan_margin = real_window, real_margin

# 25c. Outside the session windows (a join every JOIN_SLOW s): no reprobe either.
relay, calls, clock = build([OUT] + [UNKNOWN] * 10, unmute=("absent", 0.2))
run(relay)
check("outside the windows: no probe at the link and none while joining", calls["unmute"] == 0, f"probes={calls['unmute']}")

# 25d. watch_joining_speaker: the probe while joining runs on its own, not held
#      up by watch_room inside one long look (100-136 s on 16 November). Its
#      last read ("closed") predates the link: the tab is taken as open.
ra.in_session_window, real_window = (lambda now=None: True), ra.in_session_window
try:
    relay, calls, clock = build([OUT], unmute=("on", 1.5))
    picker = relay.picker = NewPicker(relay)
    pass  # build() holds the lease
    # The 16 Nov order: "closed" read, the link opened just after (in the
    # same round), then watch_room inside its next look for minutes.
    relay.room_status, relay.room_status_at = "closed", clock.now - 5
    relay.last_join_try = clock.now - 6   # the round's `now`, from before the read
    relay.link_at = clock.now - 2
    said_lines.clear()

    async def blocked_look():
        relay.probing = True   # a probe already running: the loop waits for it
        await relay._speaker_while_joining(clock.now, relay.room_status)
        busy = calls["unmute"]
        relay.probing = False
        await relay._speaker_while_joining(clock.now, relay.room_status)
        return busy

    busy = asyncio.run(blocked_look())
    check("while watch_room is inside a look: the probe still runs (its last read predates the link), "
          "never two at once, and a confirmed speaker puts the relay in the room",
          busy == 0 and calls["unmute"] == 1 and relay.joined and relay.speaker_state is True
          and picker.calls == ["reset", "speaker_on"] and relay.in_since is not None,
          f"busy={busy} probes={calls['unmute']} joined={relay.joined} {picker.calls}")
    relay.joined = None
    relay.room_status, relay.room_status_at = "closed", clock.now + 1   # read after the link: the tab is closed
    relay.picker_on_serial = -1
    relay.reprobe_at = 0.0
    asyncio.run(relay._speaker_while_joining(clock.now + 2, relay.room_status))
    check("...a 'closed' read after the link: no probe", calls["unmute"] == 1, f"probes={calls['unmute']}")
    check("the relay runs the loop", any(getattr(j, "__name__", "") == "watch_joining_speaker" for j in (
        relay.watch_joining_speaker,)) and "watch_joining_speaker" in Path(ra.__file__).read_text(encoding="utf-8").split(
        "await asyncio.gather(")[1].split(")))")[0])
finally:
    ra.in_session_window = real_window


# 25b. 15 November review: a reading of the speaker from the last tab is not carried into the next join
#      (a stale "on" kept the backstop from looking at a muted rejoin for 45 s), and "Hide Video Area" is
#      pressed on a later round when the join's read (a walk in parts) did not reach it - once.
relay, calls, clock = build([])
pt._speaker_last = (True, clock.now)
relay.joined = "room open"
relay._left("test")
check("leaving the room forgets the last speaker reading", pt._speaker_last == (None, 0.0), f"{pt._speaker_last}")
hidden = []


class _HideButton:
    def invoke(self):
        hidden.append(clock.now)


looks = {"n": 0}
video_view = types.SimpleNamespace(ok=True, seconds=0.5, blind=False,
                                   first=lambda name="", kind="", **k: _HideButton() if name == "Hide Video Area" and looks["n"] >= 5 else None)
said_lines.clear()
relay, calls, clock = build([OUT, IN, IN] + [IN] * 6)


def counted_look():
    looks["n"] += 1
    return video_view


pt.look = counted_look
run(relay)
check("'Hide Video Area' not in the join's read: pressed on a later round, once (was: never in that join)",
      len(hidden) == 1 and relay.video_hidden and said("video area hidden") == 1, f"presses={len(hidden)} hidden={relay.video_hidden}")
relay._entered("room open", None)
check("...and a new join looks for it again", relay.video_hidden is False and relay.video_tries == 0, "")


# 25c. PALTALK_WALK / PALTALK_UNMUTE in relay.env reach paltalk_ui (settings() keeps relay.env in its own
#      dictionary, so a switch put there did nothing).
import os as _os  # noqa: E402

_saved_env = {name: _os.environ.get(name) for name in ra.SWITCHES}
try:
    for name in ra.SWITCHES:
        _os.environ.pop(name, None)
    ra.export_switches({"PALTALK_WALK": " old ", "PALTALK_UNMUTE": ""})
    exported = {name: _os.environ.get(name) for name in ra.SWITCHES}
    check("relay.env's PALTALK_WALK is put into the relay's environment at its start; an empty one changes nothing",
          exported == {"PALTALK_WALK": "old", "PALTALK_UNMUTE": None, "JOIN_WINDOWS": None}, f"{exported}")
    ra.export_switches({"PALTALK_UNMUTE": "off"})
    check("...and PALTALK_UNMUTE=off likewise", _os.environ.get("PALTALK_UNMUTE") == "off", "")
    ra.export_switches({"JOIN_WINDOWS": "off"})
    check("...and JOIN_WINDOWS=off turns the join windows off (a window at any hour)",
          ra.join_windows.switch() == "JOIN_WINDOWS=off" and _real_join_window(0.0)[0] == "any hour", "")
finally:
    for name, value in _saved_env.items():
        if value is None:
            _os.environ.pop(name, None)
        else:
            _os.environ[name] = value


# 26. One picker session per join: afresh at the join with no Zikr live (not
#     with one live); at the platform's session start what it heard since the
#     join is announced, not wiped (a start 8 s into the opening lost the whole
#     opening and the 1st Latifa), and the relay is live by then, so a stage
#     given at once is posted through _picked. A v2 picker, a start while out
#     of the room or after leaving, and the session's end start it afresh.
async def picker_sessions():
    relay, calls, clock = build([])
    relay.loop = asyncio.get_running_loop()
    picker = relay.picker = NewPicker(relay, stage="latifa-1")
    relay._entered("room open", None)
    check("in the room with no Zikr live: the picker afresh, its Tahajjud flag set",
          picker.calls == ["reset"] and picker.tahajjud == ra.tahajjud_hours(), f"{picker.calls}")
    said_lines.clear()
    await platform_round(relay, live=True)
    await settle()
    check("the platform's Zikr starts: announced (not reset), the relay already live when told",
          picker.calls == ["reset", ("announce", True)] and said("what the picker heard since is kept") == 1, f"{picker.calls}")
    check("...and the stage it heard before (the 1st Latifa) is posted through _picked",
          calls["cues"] == ["latifa-1"] and said("no Zikr is being relayed") == 0, f"cues={calls['cues']}")
    await platform_round(relay, live=False)
    check("the session's end: the picker afresh", picker.calls[-1] == "reset" and relay.picker_serial == -1, f"{picker.calls}")

    relay, calls, clock = build([], platform_live=True)
    picker = relay.picker = NewPicker(relay)
    relay._entered("room open", None)
    check("in the room of a Zikr already live: the picker goes on (not reset)", picker.calls == [], f"{picker.calls}")

    relay, calls, clock = build([])
    picker = relay.picker = OldPicker(relay)
    relay._entered("room open", None)
    await platform_round(relay, live=True)
    check("a picker without announce(): reset at the platform's start, as before", picker.calls == ["reset", "reset"], f"{picker.calls}")

    relay, calls, clock = build([])
    picker = relay.picker = NewPicker(relay)
    relay._entered("room open", None)
    relay._left("test")
    await platform_round(relay, live=True)
    check("the Zikr goes live after the relay left the room: reset, nothing announced", picker.calls == ["reset", "reset"],
          f"{picker.calls}")
    relay._entered("room open", None)
    check("...and back in the room of the live Zikr: not reset again", picker.calls == ["reset", "reset"], f"{picker.calls}")

    relay, calls, clock = build([])
    picker = relay.picker = NewPicker(relay)
    relay._entered("room open", None)
    relay._left("test")
    clock.now += 30
    relay._entered("room open", None)
    await platform_round(relay, live=True)
    check("left and back before the Zikr: afresh at each join, then announced",
          picker.calls == ["reset", "reset", ("announce", True)], f"{picker.calls}")

    relay, calls, clock = build([])
    picker = relay.picker = NewPicker(relay)

    def broken():
        raise RuntimeError("announce failed")

    picker.announce = broken
    relay._entered("room open", None)
    await platform_round(relay, live=True)
    check("an announce that fails: started afresh, as before", picker.calls == ["reset", "reset"], f"{picker.calls}")


asyncio.run(picker_sessions())


# 27. The chat on screen at the join: the first read used only to note what
#     was there, and a host's cue typed while the relay joined was lost. Now
#     the newest host cue in it is kept (never an aameen, never a Dua) and
#     sent through _typed_cue once the Zikr is live, if read under 10 min ago.
class _Part:
    def __init__(self, aid, text):
        self.element_info = types.SimpleNamespace(automation_id=aid, name="", control_type="")
        self.words = text

    def window_text(self):
        return self.words

    @property
    def iface_text(self):
        return types.SimpleNamespace(DocumentRange=types.SimpleNamespace(GetText=lambda n: self.words))


class _Line:
    """One chat message as pywinauto shows it (sender blank on a run's later lines)."""
    serial = 0

    def __init__(self, sender, text):
        _Line.serial += 1
        self.element_info = types.SimpleNamespace(automation_id="x.ui::chatlog::TextMessageWidget",
                                                  runtime_id=(7, _Line.serial), name="", control_type="")
        self.top = _Line.serial
        self.parts = [_Part("a.QLabel", sender), _Part("a.QTextBrowser", text)]

    def rectangle(self):
        return types.SimpleNamespace(top=self.top)

    def descendants(self):
        return self.parts


def chat_view(lines, blind=False):
    view = pt.View()
    view.ok, view.elements, view.blind = True, list(lines), blind
    return view


def joined_relay(**kwargs):
    relay, calls, clock = build([], **kwargs)
    relay._entered("room open", None)
    relay.chat = REAL_FOLLOWER()  # the real follower and messages_in, on the lines below
    relay.in_streak = 2
    return relay, calls, clock


async def chat_backlog():
    screen = [_Line("member7", "salaam"), _Line("ghazi_faiz", "1st Latifa"), _Line("member7", "aameen"),
              _Line("member8", "Ameen"), _Line("ameer_imam", "2nd"), _Line("member9", "3rd")]
    relay, calls, clock = joined_relay()
    said_lines.clear()
    await relay._read_chat(chat_view(screen))
    check("the join's first read: the newest host cue kept (a member's '3rd' is no cue), nothing sent yet, no aameen counted",
          relay.backlog_cue is not None and relay.backlog_cue[:3] == ("latifa-2", "2nd", "ameer_imam")
          and calls["cues"] == [] and relay.ameens == [] and said("on screen at the join: ameer_imam's '2nd'") == 1,
          f"kept={relay.backlog_cue} cues={calls['cues']} ameens={relay.ameens}")
    clock.now += 40
    await relay._read_chat(chat_view(screen))
    await settle()
    check("...not sent while the platform's Zikr is not live", calls["cues"] == [] and relay.backlog_cue is not None,
          f"cues={calls['cues']}")
    relay.platform_is_live = True
    relay._new_session(True)
    await relay._read_chat(chat_view(screen))
    await settle()
    check("the Zikr live: the cue goes through _typed_cue, once", calls["cues"] == ["latifa-2"] and relay.backlog_cue is None
          and said("(on screen at the join, read 40 s ago)") == 1, f"cues={calls['cues']}")
    await relay._read_chat(chat_view(screen + [_Line("ameer_imam", "3rd")]))
    await settle()
    check("...and what is typed after the first read goes as before", calls["cues"] == ["latifa-2", "latifa-3"], f"cues={calls['cues']}")

    relay, calls, clock = joined_relay()
    await relay._read_chat(chat_view([_Line("ghazi_faiz", "4th"), _Line("ghazi_faiz", "Dua"), _Line("m", "aameen")]))
    relay.platform_is_live = True
    relay._new_session(True)
    await relay._read_chat(chat_view([]))
    await settle()
    check("a host's Dua after the cue: neither the cue nor a Dua card from the join's screen",
          relay.backlog_cue is None and calls["cues"] == [] and not relay.dua_shown, f"cues={calls['cues']}")

    relay, calls, clock = joined_relay()
    await relay._read_chat(chat_view([_Line("ghazi_faiz", "1st Latifa")]))
    clock.now += ra.BACKLOG_FOR + 1
    relay.platform_is_live = True
    relay._new_session(True)
    said_lines.clear()
    await relay._read_chat(chat_view([]))
    await settle()
    check("read over 10 minutes before the Zikr went live: not sent", calls["cues"] == [] and said("not sent: read 601 s ago") == 1,
          f"cues={calls['cues']}")

    relay, calls, clock = joined_relay(platform_live=True, stage="latifa-2")
    await relay._read_chat(chat_view([_Line("ameer_imam", "2nd")]))
    await relay._read_chat(chat_view([]))
    await settle()
    check("a rejoin mid-Zikr: a cue for the stage already on the platform is not sent again", calls["cues"] == [],
          f"cues={calls['cues']}")
    relay, calls, clock = joined_relay(platform_live=True, stage="latifa-3")
    await relay._read_chat(chat_view([_Line("ameer_imam", "4th")]))
    await settle()
    check("...one for the next stage (typed while the relay was out) is sent at once", calls["cues"] == ["latifa-4"],
          f"cues={calls['cues']}")

    relay, calls, clock = joined_relay()
    await relay._read_chat(chat_view([_Line("ghazi_faiz", "1st Latifa")], blind=True))
    blind_kept = relay.backlog_cue
    await relay._read_chat(chat_view([_Line("ghazi_faiz", "1st Latifa")]))
    check("a blind first read takes nothing; the next whole read is the first, and keeps the cue",
          blind_kept is None and relay.backlog_cue is not None and relay.backlog_cue[0] == "latifa-1", f"kept={relay.backlog_cue}")
    relay._left("test")
    check("leaving the room forgets it", relay.backlog_cue is None, f"kept={relay.backlog_cue}")


asyncio.run(chat_backlog())


# 27b. 15 November review: after a restart mid-session (or a rejoin, if Paltalk keeps the chat) the
#      screen holds the session's old cues, and _typed_cue's order check takes any stage as ahead of a
#      phase or the Dua. The join's cue now goes only with no stage on the platform or a phase before
#      the Zikr, or as the very stage after the platform's - never after a 1st Latifa that may be the
#      return when the stage before it was not seen.
def restarted(stage, tahajjud=False, **kwargs):
    """A relay restarted into a live Zikr: the platform's session and stage read, then in the room."""
    relay, calls, clock = build([], platform_live=True, **kwargs)
    relay._new_session(True)
    relay.platform_stage = stage
    relay.session_tahajjud = tahajjud
    relay._entered("room open", None)
    relay.chat = REAL_FOLLOWER()
    relay.in_streak = 2
    return relay, calls, clock


async def backlog_never_back():
    # A. A Daily's Bayan after the Zikr: 'Masjid Nabvee' still on screen (14 November: typed at 11:59:32,
    #    the Bayan went on until 12:17), then members' aameen to the Bayan's prayers.
    relay, calls, clock = restarted("bayan-after")
    relay.loop = asyncio.get_running_loop()
    screen = [_Line("ghazi_faiz", "Masjid Nabvee"), _Line("member1", "subhan Allah"), _Line("ghazi_faiz", "Wa alaikum Assalam"),
              _Line("member2", "aameen")]
    said_lines.clear()
    await relay._read_chat(chat_view(screen))
    await settle()
    check("restarted in a Daily's Bayan after the Zikr: the Masjid-e-Nabawi cue on screen is not posted back",
          calls["cues"] == [] and relay.platform_stage == "bayan-after" and said("not sent: the platform shows bayan-after") == 1,
          f"cues={calls['cues']}")
    clock.now += 30
    await relay._read_chat(chat_view(screen + [_Line("member3", "aameen"), _Line("member4", "Ameen"), _Line("member3", "ameen")]))
    await settle()
    check("...and members' aameen to the Bayan's prayers bring no Dua card (owner, 14 November)",
          calls["cues"] == [] and not relay.dua_shown, f"cues={calls['cues']} dua={relay.dua_shown}")
    # B. The Tahajjud's Dua card up; the newest host cue on screen a Muraqaba.
    relay, calls, clock = restarted("dua", tahajjud=True)
    await relay._read_chat(chat_view([_Line("ghazi_faiz", "R-Athar"), _Line("member1", "subhan Allah"),
                                      _Line("ghazi_faiz", "Alhamdo Lillah")]))
    await settle()
    check("restarted with the Tahajjud's Dua card up: the Rauza-e-Athar cue on screen does not replace it",
          calls["cues"] == [] and relay.platform_stage == "dua", f"cues={calls['cues']}")
    # B2. The same on a rejoin (Paltalk showing the chat from before it): the card this relay showed stays.
    relay, calls, clock = build([], platform_live=True)
    relay._new_session(True)
    relay.session_tahajjud = True
    relay._entered("room open", None)
    relay.dua_shown, relay.dua_source, relay.platform_stage = True, "chant", "dua"
    relay._left("dropped from the room")
    clock.now += 20
    relay._entered("room open", None)
    relay.chat = REAL_FOLLOWER()
    relay.in_streak = 2
    said_lines.clear()
    await relay._read_chat(chat_view([_Line("ghazi_faiz", "R-Athar"), _Line("member1", "aameen")]))
    await settle()
    check("...nor on a rejoin: the Dua card stays (no 'the host's cue wins')",
          calls["cues"] == [] and relay.dua_shown and said("the host's cue wins") == 0, f"cues={calls['cues']}")
    # C. The return to the 1st Latifa on the platform (posted as latifa-1); the hosts typed '6th', '7th' and
    #    nothing for the return (14 November: '7th' at 11:42:26).
    relay, calls, clock = restarted("latifa-1")
    said_lines.clear()
    await relay._read_chat(chat_view([_Line("ghazi_faiz", "6th"), _Line("ghazi_faiz", "7th"), _Line("member1", "subhan Allah")]))
    await settle()
    check("restarted in the return to the 1st Latifa: the 7th on screen is not posted back",
          calls["cues"] == [] and said("may be the return") == 1, f"cues={calls['cues']}")
    relay, calls, clock = restarted("latifa-1")
    await relay._read_chat(chat_view([_Line("ghazi_faiz", "2nd")]))
    await settle()
    check("...nor the 2nd: whether that 1st Latifa is the first or the return is not known after a restart",
          calls["cues"] == [], f"cues={calls['cues']}")
    relay, calls, clock = restarted("latifa-1")
    relay.stage_before = "latifa-7"   # seen by this relay: the return
    await relay._read_chat(chat_view([_Line("ghazi_faiz", "7th"), _Line("ghazi_faiz", "Ahdiat")]))
    await settle()
    check("the return seen after the 7th, and 'Ahdiat' on screen: posted (the stage after the return)",
          calls["cues"] == ["ahadiyat"], f"cues={calls['cues']}")
    # D. Mid-Lataif: the stage on the platform, or two ahead, is not posted; the next one is.
    relay, calls, clock = restarted("latifa-5")
    await relay._read_chat(chat_view([_Line("ghazi_faiz", "4th"), _Line("ghazi_faiz", "5th")]))
    relay2, calls2, _ = restarted("latifa-5")
    await relay2._read_chat(chat_view([_Line("ghazi_faiz", "7th")]))
    relay3, calls3, _ = restarted("latifa-5")
    await relay3._read_chat(chat_view([_Line("ghazi_faiz", "6th")]))
    await settle()
    check("platform at the 5th: '5th' and '7th' on screen not posted, '6th' posted",
          calls["cues"] == [] and calls2["cues"] == [] and calls3["cues"] == ["latifa-6"],
          f"5th={calls['cues']} 7th={calls2['cues']} 6th={calls3['cues']}")
    # The session's start, which the cue is for: the platform's stage none, a phase before the Zikr, an
    # opening recitation, or the 1st Latifa (first, since the screen was read before the Zikr was live).
    for stage, text, wanted in ((None, "1st Latifa", "latifa-1"), ("waiting", "1st Latifa", "latifa-1"),
                                ("bayan", "1st Latifa", "latifa-1"), ("basmalah", "1st Latifa", "latifa-1"),
                                ("latifa-1", "2nd", "latifa-2")):
        relay, calls, clock = joined_relay()
        await relay._read_chat(chat_view([_Line("ghazi_faiz", text)]))   # read before the Zikr is live
        relay.platform_is_live = True
        relay._new_session(True)
        relay.platform_stage = stage
        await relay._read_chat(chat_view([]))
        await settle()
        check(f"the session's start, the platform at {stage}: the join's '{text}' posted", calls["cues"] == [wanted],
              f"cues={calls['cues']}")


asyncio.run(backlog_never_back())


# 27c. 15 November review: at a session's start the picker's announce() gives the 1st Latifa it heard
#      before the session, and the host's '1st Latifa' on screen at the join is posted too - one cue, not
#      two (the typed cue checked _being_sent before the picker's had reached it, and the picker's checked
#      before the typed cue's staging call).
async def one_cue_at_the_start(staging_turns):
    relay, calls, clock = joined_relay()
    loop = asyncio.get_running_loop()
    relay.loop = loop

    async def staging(*a, **k):   # the staging page's log: a network call, a few loop turns
        for _ in range(staging_turns):
            turn = loop.create_future()
            loop.call_soon(turn.set_result, None)
            await turn
        return {}

    relay.worker.call = staging
    relay.picker = NewPicker(relay, stage="latifa-1")
    relay.picker_serial = relay.join_serial   # it listened afresh at this join
    await relay._read_chat(chat_view([_Line("ghazi_faiz", "1st Latifa")]))   # the join's first read: kept
    relay.platform_is_live = True
    relay._new_session(True)                  # announce(): the 1st Latifa at once
    await relay._read_chat(chat_view([]))     # the kept cue's turn
    await settle()
    for _ in range(20):
        turn = loop.create_future()
        loop.call_soon(turn.set_result, None)
        await turn
    await settle()
    return calls["cues"]


for turns in (0, 1, 3):
    cues = asyncio.run(one_cue_at_the_start(turns))
    check(f"the picker's 1st Latifa and the host's on screen at the session's start: one cue (staging call {turns} loop turns)",
          cues == ["latifa-1"], f"cues={cues}")


async def typed_then_picked(staging_turns):
    """The other order: a host's typed cue already on its way (its staging call out) when the picker gives
    the same stage - the cue counts as on its way from before that call, so the picker's is not sent too."""
    relay, calls, clock = live_relay("latifa-1")
    loop = asyncio.get_running_loop()
    relay.loop = loop

    async def staging(*a, **k):
        for _ in range(staging_turns):
            turn = loop.create_future()
            loop.call_soon(turn.set_result, None)
            await turn
        return {}

    relay.worker.call = staging
    asyncio.ensure_future(relay._typed_cue("latifa-2", "2nd", relay.generation))
    turn = loop.create_future()
    loop.call_soon(turn.set_result, None)
    await turn                                   # the typed cue's send has begun: its staging call is out
    relay._picked("latifa-2", "its call heard")  # the picker hears the same stage meanwhile
    await settle()
    for _ in range(20):
        turn = loop.create_future()
        loop.call_soon(turn.set_result, None)
        await turn
    await settle()
    return calls["cues"]


for turns in (1, 3):
    cues = asyncio.run(typed_then_picked(turns))
    check(f"a typed cue on its way, then the picker's same stage: one cue (staging call {turns} loop turns)",
          cues == ["latifa-2"], f"cues={cues}")


# The chat on its own (4 December). In a full room a round - one whole read of
# Paltalk's window - took 56 s at the median and up to 237 s, and the chat was
# read once a round: a host's typed cue reached the platform minutes late. On
# the days the leader's microphone did not work (22, 25, 27 November) the typed
# cues were all there was, and siqarian2's "ameer_imam: 2nd" was not taken for
# a cue at all. watch_chat reads the chat alone every few seconds.
class Done(BaseException):
    pass


async def chat_alone(mode, lines):
    relay, calls, clock = build([IN] * 3, platform_live=True, stage="latifa-1")
    try:
        await relay.watch_room()
    except Stop:
        pass
    script = [list(lines), []]
    looks = {"n": 0}

    def look_chat():
        looks["n"] += 1
        return types.SimpleNamespace(ok=True, seconds=0.4, elements=[None] * 120, scope="chat")

    follower = types.SimpleNamespace(new=lambda v: script.pop(0) if script else [], primed=True, seconds=0.0)
    relay.chat = relay.chat_shadow = follower
    pt.look_chat = look_chat
    ra.chat_fast_mode = lambda cfg=None: mode
    sleeps = {"n": 0}

    async def few(seconds):
        sleeps["n"] += 1
        if sleeps["n"] > 4:
            raise Done
        clock.now += seconds

    ra.asyncio.sleep = few
    try:
        await relay.watch_chat()
    except Done:
        pass
    await settle()
    # The round's whole read comes later and shows the same line: the one follower gives it once.
    await relay._read_chat(types.SimpleNamespace(ok=True, seconds=20.0, first=lambda **k: None))
    await settle()
    return calls["cues"], looks["n"]


ra.log = _capture
said_lines.clear()
cues, looks = asyncio.run(chat_alone("on", [("ghazi_faiz", "ameer_imam: 2nd"), ("ghazi_faiz", "subhan Allah")]))
check("the chat read on its own: a cue passed on by another host reaches the platform, once",
      cues == ["latifa-2"] and looks == 4 and said("cue from ghazi_faiz: 'ameer_imam: 2nd' -> latifa-2"), f"cues={cues} looks={looks}")
said_lines.clear()
cues, looks = asyncio.run(chat_alone("shadow", [("ghazi_faiz", "ameer_imam: 3rd"), ("ghazi_faiz", "subhan Allah")]))
check("chat-fast in shadow: the line is read and said, and nothing is taken from it",
      cues == [] and looks == 4 and said("[chat-fast] shadow: ghazi_faiz: 'ameer_imam: 3rd' -> latifa-3")
      and said("[chat-fast] shadow: ghazi_faiz: 'subhan Allah' (not a cue)"), f"cues={cues} looks={looks}")
cues, looks = asyncio.run(chat_alone("off", [("ghazi_faiz", "ameer_imam: 4th")]))
check("chat-fast off: the chat is not read on its own (the round's read takes the line)", looks == 0 and cues == ["latifa-4"], f"cues={cues} looks={looks}")


# 4 December Tahajjud: Haleem9 typed '1st latifa' at the start and again at the
# return after the 7th; the second was left out unseen (the stage was "done").
async def typed_return(stage, fresh, on_screen=None):
    relay, calls, clock = build([IN] * 3, platform_live=True, stage=stage)
    try:
        await relay.watch_room()
    except Stop:
        pass
    relay.cues_done.update({"latifa-1", "latifa-7"})
    script = [list(fresh)]
    relay.chat = types.SimpleNamespace(new=lambda v: script.pop(0) if script else [], primed=True, seconds=0.0,
                                       read=dict(enumerate(on_screen or fresh)))
    await relay._read_chat(types.SimpleNamespace(ok=True, seconds=0.3, scope="chat"))
    await settle()
    return calls["cues"]


said_lines.clear()
cues = asyncio.run(typed_return("latifa-7", [("ghazi_faiz", "1st latifa")]))
check("a host's '1st latifa' after the 7th is the return, though the first one is done",
      cues == ["latifa-1"] and said("cue from ghazi_faiz: '1st latifa' -> latifa-1 (the return)"), f"cues={cues}")
cues = asyncio.run(typed_return("latifa-7", [("ghazi_faiz", "1st latifa")],
                                on_screen=[("ghazi_faiz", "1st latifa"), ("", "bayshak"), ("ghazi_faiz", "7th")]))
check("a redraw's old '1st latifa' with the 7th under it on screen is not the return", cues == [], f"cues={cues}")
cues = asyncio.run(typed_return("latifa-3", [("ghazi_faiz", "1st latifa")]))
check("a repeated '1st latifa' in the 3rd Latifa is not a cue", cues == [], f"cues={cues}")


# The Zikr's start is looked at every second (watch_session), not once a round:
# the speaker came on at the room's link (the relay is in the room), sound is
# heard, and the round that would have started the Zikr is still reading the window.
async def start_between_rounds():
    relay, calls, clock = build([OUT] * 2)
    try:
        await relay.watch_room()
    except Stop:
        pass
    relay.join_serial += 1
    relay.in_since, relay.in_streak = clock.now, 2
    relay._entered("the room is open: its speaker came on", None)
    relay.speaker_state, relay.speaker_was_on = True, True
    clock.now += 3
    relay.room_audio.last_sound = clock.now      # the room is heard
    sleeps = {"n": 0}

    async def few(seconds):
        sleeps["n"] += 1
        if sleeps["n"] > 3:
            raise Done
        clock.now += seconds

    ra.asyncio.sleep = few
    try:
        await relay.watch_session()
    except Done:
        pass
    await settle()
    return calls["start"]


check("the Zikr starts between two rounds once the room is in and heard (watch_session)", asyncio.run(start_between_rounds()) == 1)


# 21, 22 and 28 November: the follower gave a 1st Latifa from the room's sound
# alone, the real opening began a moment later, the follower took the 1st
# Latifa back ("waiting") - and the relay refused the Tasbih as behind it.
async def opening_after_taken_back():
    relay, calls, clock = build([IN] * 3, platform_live=True)
    try:
        await relay.watch_room()
    except Stop:
        pass
    relay.loop = asyncio.get_running_loop()
    answers = [relay._picked("latifa-1", "the Zikr's own sound for 58 s after a quiet, no opening heard")]
    await settle()
    answers.append(relay._picked("waiting", "the latifa-1 shown was not the Zikr's opening"))
    answers.append(relay._picked("tasbih", "the Tasbih heard"))
    await settle()
    answers.append(relay._picked("latifa-1", "the 1st Latifa: its words"))
    await settle()
    answers.append(relay._picked("tasbih", "a second reading"))  # behind the 1st Latifa now: refused as before
    await settle()
    return calls["cues"], answers


cues, answers = asyncio.run(opening_after_taken_back())
check("an opening after a 1st Latifa the follower took back is shown (and the order holds again after it)",
      cues == ["latifa-1", "waiting", "tasbih", "latifa-1"] and answers == [None, None, None, None, False], f"cues={cues} answers={answers}")


# 7 December 18:26 (New York): a closed room's tab read "in" for 97 s. Its
# speaker read off, the probe's press at the link and the relay's own press
# pair did nothing, nothing was heard - and 91 s after the join "its speaker
# not confirmed on in 90 s" started a Tahajjud Zikr 37 minutes early (a notice
# to every member, a public YouTube broadcast). Six seconds later the relay
# left that room as one it could not hear (_recover_room), and Paltalk said
# "not open". The leave goes first now: a room whose speaker reads off, or was
# pressed in vain, is joined again before a Zikr is started in it.
def muted_room(first, second=None, back="in", press_from=None, lease=True, reads=260):
    """A silent room that reads "in" with its speaker off. `first`: its tab's speaker - "deaf" (presses do
    nothing, as a closed room's), "press" (a press switches it on) or "on"; `second`: the same for the tab of
    the room joined again (None: as the first). `back`: what the room's link gives after the relay left -
    "in" (a real room) or "closed" (Paltalk's "not open"). `press_from`: the speaker is not pressed before
    this many seconds into the first join (a press of another tab less than 90 s before it)."""
    relay, calls, clock = build([])
    relay.lease = lease
    room = {"on": first == "on", "tab": first, "reads": 0, "leaves": 0, "joins": 0, "answered": 0}
    seen = {}

    def status(view, markers, name=""):
        room["reads"] += 1
        if room["reads"] > reads:
            raise Stop
        if not room["leaves"]:
            if press_from is not None and "held" not in seen:
                seen["held"] = True
                relay.speaker_fixed_at = clock.now + press_from - 90
            return IN
        tries = calls["join"] - room["joins"]
        if tries == 0:
            return OUT  # its tab is gone: this round opens the room's link again
        if back == "in":
            return IN
        if tries > room["answered"]:  # a closed room: "not open" at each try of its link
            room["answered"] = tries
            return CLOSED
        return OUT

    def press(view):
        calls["press"] += 1
        if room["tab"] == "press":
            room["on"] = not room["on"]
        return True

    def leave(view, name):
        room["leaves"] += 1
        room["joins"] = calls["join"]
        seen.setdefault("left_after", clock.now - relay.joined_at)
        room["tab"] = second or first
        room["on"] = room["tab"] == "on"
        return True

    def start(title):
        calls["start"] += 1
        seen.setdefault("started_after", clock.now - relay.joined_at)
        seen.setdefault("leaves_at_start", room["leaves"])
        return 201, "{}"

    pt.room_status = status
    pt.speaker_on = pt.icon_on = lambda *_: room["on"]
    pt.press_speaker = press
    pt.leave_room = leave
    relay.platform_cues.start = start
    run(relay)
    return relay, calls, room, seen


said_lines.clear()
relay, calls, room, seen = muted_room("deaf", back="closed")
check("7 Dec 18:26: a closed room's tab 'in' for over 90 s, its speaker off and deaf to presses: no Zikr started",
      calls["start"] == 0, f"starts={calls['start']} after {seen.get('started_after')} s")
check("...it is left once, as the unconfirmed start comes due, and Paltalk's 'not open' ends it",
      room["leaves"] == 1 and ra.ROOM_OPEN_UNCONFIRMED <= seen.get("left_after", 0) < ra.ROOM_OPEN_UNCONFIRMED + 20
      and relay.joined is None and calls["join"] >= 1 and said("joined again before a Zikr is started in it") == 1,
      f"leaves={room['leaves']} after {seen.get('left_after')} s joined={relay.joined} joins={calls['join']}")
relay, calls, room, seen = muted_room("deaf", second="on")
check("a real room drawn without its speaker: joined again, it comes back whole and starts once, as an open room does",
      calls["start"] == 1 and room["leaves"] == 1 and seen.get("leaves_at_start") == 1
      and ra.ROOM_OPEN_STEADY <= seen.get("started_after", 0) <= ra.ROOM_OPEN_STEADY + 6 and relay.joined == "room open",
      f"starts={calls['start']} leaves={room['leaves']} started {seen.get('started_after')} s after the second join")
relay, calls, room, seen = muted_room("deaf", second="deaf")
check("a real room still deaf after that: started ROOM_OPEN_UNCONFIRMED s after the second join, never left a second time before it",
      calls["start"] == 1 and seen.get("leaves_at_start") == 1
      and ra.ROOM_OPEN_UNCONFIRMED <= seen.get("started_after", 0) < ra.ROOM_OPEN_UNCONFIRMED + 20,
      f"starts={calls['start']} leaves before it={seen.get('leaves_at_start')} started {seen.get('started_after')} s after the second join")
check("...and the live room's own rejoin (one in REJOIN_EVERY) is still its own", room["leaves"] == 2, f"leaves={room['leaves']}")
said_lines.clear()
relay, calls, room, seen = muted_room("press", press_from=95)
check("a muted room whose first press falls just after ROOM_OPEN_UNCONFIRMED s: the press is waited for, it starts, and it is never left",
      calls["start"] == 1 and room["leaves"] == 0 and 95 <= seen.get("started_after", 0) < 125 and calls["press"] == 1
      and said("joined again before a Zikr is started in it") == 0,
      f"starts={calls['start']} leaves={room['leaves']} presses={calls['press']} started {seen.get('started_after')} s after the join")
relay, calls, room, seen = muted_room("deaf", press_from=100_000)
check("a speaker that reads off and is never pressed holds the start only twice ROOM_OPEN_UNCONFIRMED s (then as before)",
      calls["start"] == 1 and seen.get("leaves_at_start") == 0
      and 2 * ra.ROOM_OPEN_UNCONFIRMED <= seen.get("started_after", 0) < 2 * ra.ROOM_OPEN_UNCONFIRMED + 6,
      f"starts={calls['start']} leaves before it={seen.get('leaves_at_start')} started {seen.get('started_after')} s after the join")
relay, calls, room, seen = muted_room("deaf", lease=False)
check("a relay without the lease starts nothing and leaves nothing", calls["start"] == 0 and room["leaves"] == 0,
      f"starts={calls['start']} leaves={room['leaves']}")
relay, calls, clock = build([IN] * 60, speaker=[None] * 400)
left = {}
pt.leave_room = lambda view, name: (left.setdefault("starts", calls["start"]), True)[1]
after = start_time(relay, calls, clock)
check("a speaker that cannot be read, never pressed: started on ROOM_OPEN_UNCONFIRMED s as before, not left first",
      calls["start"] == 1 and after is not None and ra.ROOM_OPEN_UNCONFIRMED <= after < ra.ROOM_OPEN_UNCONFIRMED + 6
      and left.get("starts", 1) == 1, f"starts={calls['start']} after {after} s; starts at the first leave={left.get('starts')}")


# watch_session looks at the start every second, the round's press included:
# 92 s into the join the speaker reads off and its press is being watched.
async def press_in_flight():
    relay, calls, clock = build([])
    relay.join_serial += 1
    relay.in_since, relay.in_streak = clock.now, 2
    relay._entered("room open", None)
    clock.now += 92
    relay.speaker_state, relay.speaker_tries = False, 1  # read off, pressed, the icon not yet seen green
    await relay._track_on_air()
    held = calls["start"]
    relay.speaker_state, relay.speaker_was_on = True, True  # the press turned it on
    await relay._track_on_air()
    return held, calls["start"], calls.get("leave", 0)


held, started, leaves = asyncio.run(press_in_flight())
check("a press still being watched as the unconfirmed start comes due: no start on it; the start when the icon turns green",
      held == 0 and started == 1 and leaves == 0, f"starts while watched={held} after={started} leaves={leaves}")


# ...and the leave itself takes seconds (a walk of the window, a press): the
# time the start is held for may run out inside it.
async def start_while_leaving():
    relay, calls, clock = build([])
    relay.join_serial += 1
    relay.in_since, relay.in_streak = clock.now, 2
    relay._entered("room open", None)
    clock.now += 2 * ra.ROOM_OPEN_UNCONFIRMED - 2
    relay.speaker_state, relay.speaker_tries = False, 1
    during = {}

    async def slow_thread(fn, *args, **kwargs):
        if "starts" not in during:  # the leave's own thread: ten seconds, and watch_session's look in them
            during["starts"] = None
            clock.now += 10  # past the time the start is held for
            await relay._track_on_air()
            during["starts"] = calls["start"]
        return fn(*args, **kwargs)

    ra.asyncio.to_thread = slow_thread
    await relay._prove_room(clock.now)
    await relay._track_on_air()
    return during.get("starts"), calls["start"], relay.joined


during, started, joined = asyncio.run(start_while_leaving())
check("nothing starts while the room is being left, though the held time runs out in it",
      during == 0 and started == 0 and joined is None, f"starts during the leave={during} after={started} joined={joined}")


# 9 December: the Daily's room closed at 12:11 (New York) after its dua, the
# session ended, and the admins opened the room again at 12:19 and left it
# silent. The relay started a new "Daily Zikr" on that opening alone: live on
# every screen and on YouTube, silent, for 1 h 41 min until ended by hand.
# A room opened less than an hour after the last end starts on sound only;
# any live session an hour without sound or a new stage is ended.
check("the platform's lastEnded is read as epoch seconds (and nothing else as one)",
      abs(ra.ended_at("2026-12-09T19:01:57.130Z") - 1796842917.13) < 0.001 and ra.ended_at(None) == 0.0
      and ra.ended_at("") == 0.0 and ra.ended_at("not a time") == 0.0,
      f"{ra.ended_at('2026-12-09T19:01:57.130Z')}")

said_lines.clear()
relay, calls, clock = build([CLOSED] * 3 + [OUT] * 2 + [IN] * 60)
relay.dua_given, relay.dua_at = True, clock.now - 60
relay.last_end_at = clock.now - 60   # the close's dua, taken a minute before
run(relay)
check("the room closed after its dua and opened again minutes later, silent: no Zikr started",
      calls["start"] == 0 and relay.joined and not relay.dua_given and said("min after the last Zikr ended") == 1,
      f"starts={calls['start']} joined={relay.joined} dua_given={relay.dua_given} said={said('min after the last Zikr ended')}")

relay, calls, clock = build([IN] * 60)
relay.platform_last_ended = clock.now - 8 * 60   # a restarted relay knows the end from the platform only
run(relay)
check("a room joined 8 min after the platform's last end, silent for two minutes: no Zikr started",
      calls["start"] == 0 and relay.joined, f"starts={calls['start']}")

relay, calls, clock = build([IN] * 60)
relay.platform_last_ended = clock.now - 8 * 60
relay.room_audio = loud(clock)
joined_for.clear()
real_start = relay.platform_cues.start
relay.platform_cues.start = start_since_join
run(relay)
check("...the same room with someone on the mic: the Zikr starts once, about 10 s into the sound",
      calls["start"] == 1 and 10 <= joined_for.get("t", 0) <= 20, f"starts={calls['start']} after {joined_for.get('t')} s in the room")

relay, calls, clock = build([IN] * 60)
relay.platform_last_ended = clock.now - 5 * 3600   # the Daily ended, the Tahajjud's room opens hours later
run(relay)
check("a room opened hours after the last end starts at once, silent as it is (owner, 6 November)",
      calls["start"] == 1, f"starts={calls['start']}")

relay, calls, clock = build([IN] * 60)
relay.platform_last_ended = clock.now - ra.REOPEN_GATE - 60
run(relay)
check("...and so does one opened just over an hour after it", calls["start"] == 1, f"starts={calls['start']}")


async def quiet_session():
    results = {}
    # Live, the stage left at the opening, nothing heard since the join.
    relay, calls, clock = live_relay("waiting")
    relay.joined_at = clock.now - 120
    relay.room_audio.last_sound = 0.0
    await relay._session_end(clock.now)   # the stage as first seen (the session's start): the hour runs from here
    clock.now += ra.QUIET_END - 10
    await relay._session_end(clock.now)
    results["early"] = calls["dua"]
    clock.now += 20
    await relay._session_end(clock.now)
    await relay._session_end(clock.now + 60)
    results["ended"] = (calls["dua"], calls.get("dua_reasons"), relay.dua_given, relay.quiet_ended)
    # The room still open: a minute later someone takes the mic. Sound alone
    # starts the next Zikr (no 20 minutes to wait: there was no dua's tail).
    relay.platform_is_live = False
    clock.now += 60
    relay.voice_since = clock.now - 5
    await relay._track_on_air()
    results["five_seconds"] = calls["start"]
    relay.voice_since = clock.now - 12
    await relay._track_on_air()
    results["twelve_seconds"] = (calls["start"], relay.dua_given, relay.quiet_ended)
    # A host's typed cue moved the stage half an hour in (the relay deaf):
    # the hour counts from that.
    relay, calls, clock = live_relay("latifa-1")
    relay.joined_at = clock.now - 7200
    relay.room_audio.last_sound = clock.now - 1800
    await relay._session_end(clock.now)
    clock.now += 1800
    relay.platform_stage = "latifa-2"
    await relay._session_end(clock.now)
    clock.now += ra.QUIET_END - 10
    await relay._session_end(clock.now)
    results["moved"] = calls["dua"]
    clock.now += 20
    await relay._session_end(clock.now)
    results["moved_then"] = calls["dua"]
    # 18 November: the relay deaf for 38 minutes mid-Zikr, the stage unchanged: not ended.
    relay, calls, clock = live_relay("latifa-3")
    relay.room_audio.last_sound = clock.now
    await relay._session_end(clock.now)
    clock.now += 38 * 60
    await relay._session_end(clock.now)
    results["deaf"] = calls["dua"]
    # A standby relay (no lease) ends nothing.
    relay, calls, clock = live_relay("waiting")
    relay.room_audio.last_sound = 0.0
    relay.lease = False
    await relay._session_end(clock.now)
    clock.now += ra.QUIET_END + 10
    await relay._session_end(clock.now)
    results["standby"] = calls["dua"]
    return results


quiet = asyncio.run(quiet_session())
check("a live session an hour without sound or a new stage is ended as 'ended', once",
      quiet["early"] == 0 and quiet["ended"] == (1, ["ended"], True, True), f"{quiet}")
check("...and sound alone (10 s) starts the next in the open room, at once", quiet["five_seconds"] == 0
      and quiet["twelve_seconds"] == (1, False, False), f"{quiet}")
check("a stage moved by a typed cue counts as life: the hour runs from it",
      quiet["moved"] == 0 and quiet["moved_then"] == 1, f"{quiet}")
check("38 min deaf mid-Zikr (18 November): not ended", quiet["deaf"] == 0, f"{quiet}")
check("no lease: the hour's end is not sent", quiet["standby"] == 0, f"{quiet}")


# 9 December: the room opened again at 12:18 and was joined with its speaker
# reading on; Paltalk sent digital zero for 7 h 25 min, through the whole
# Tahajjud and Haleem9's typed stages. A host's typed stage in a live Zikr with
# nothing heard since the join is a join that cannot hear: it is joined again.
def deaf_room(audio="silent", cue_round=30, rounds=260, live=True):
    chat = [[] for _ in range(rounds)]
    if cue_round is not None:
        chat[cue_round] = [("ghazi_faiz", "2nd latifa")]
    relay, calls, clock = build([IN] * rounds, speaker=[True], chat=chat, platform_live=live, stage="latifa-1")
    if audio == "loud":
        relay.room_audio = loud(clock)
    elif audio == "chime":
        relay.room_audio.last_sound = clock.now + 2  # one second of Paltalk's chime just after the join, then nothing
    elif audio == "heard-then-quiet":
        relay.room_audio.last_sound = clock.now + 20  # heard once joined (the room's Zikr), then a long Muraqaba
    else:
        relay.room_audio.last_sound = clock.now - 7 * 3600  # last heard before this join
    left = []
    pt.leave_room = lambda view, name: (left.append(clock.now - relay.joined_at if relay.joined_at else None), True)[1]
    run(relay)
    return relay, calls, left


said_lines.clear()
relay, calls, left = deaf_room()
check("9 Dec: a typed stage in a live Zikr never heard since the join (speaker on): the room is joined again, once",
      len(left) == 1 and said("[speaker] rejoining the room (left it): a host's typed stage, and nothing heard in") == 1,
      f"leaves={left}")
check("...not before REJOIN_QUIET s in the room", left and left[0] is not None and left[0] >= ra.REJOIN_QUIET, f"leaves={left}")
relay, calls, left = deaf_room(audio="chime")
check("a chime 2 s into the join and nothing since: still a join that cannot hear (joined again once, at REJOIN_QUIET)",
      len(left) == 1 and left[0] is not None and ra.REJOIN_QUIET <= left[0] < ra.REJOIN_QUIET + 10, f"leaves={left}")
relay, calls, left = deaf_room(audio="loud")
check("the same typed stage in a room heard throughout: never left", left == [], f"leaves={left}")
relay, calls, left = deaf_room(audio="heard-then-quiet")
check("a room heard after the join and silent since (a Muraqaba): never left", left == [], f"leaves={left}")
relay, calls, left = deaf_room(cue_round=None)
check("a silent live room with no typed stage (an early opening): never left (the hour's end is for it)", left == [],
      f"leaves={left}")
relay, calls, left = deaf_room(live=False)
check("9 Dec 19:00: the typed stage starts the Zikr in the silent room, and the room is joined again once",
      calls["start"] == 1 and len(left) == 1, f"starts={calls['start']} leaves={left}")
relay, calls, left = deaf_room(live=False, cue_round=None)
check("no Zikr live and no typed stage: a silent room is never left (whatever its opening starts)", left == [],
      f"starts={calls['start']} leaves={left}")
relay, calls, clock = build([IN] * 3, platform_live=True, stage="latifa-1")
run(relay)
relay.joined, relay.joined_at, relay.typed_cue_at = "room open", clock.now - 60, clock.now - 5
relay.room_audio.last_sound = clock.now - 7 * 3600
check("a typed stage 60 s into a silent join: not yet (REJOIN_QUIET)", not relay._deaf_join(clock.now))
relay.typed_cue_at = relay.joined_at - 5
clock.now += ra.REJOIN_QUIET
check("a typed stage before the join only: not a sign", not relay._deaf_join(clock.now))

# 10 December 18:55: a room admin bounced the relay's account for 24 hours.
# Paltalk's bounce notice over the room's panel read "in" until 19:40 - live
# and silent on every screen. Now "bounced": out of the room, the live Zikr
# ended a minute in, and the link only once in BOUNCED_RETRY (its tab first).
BOUNCED = ("bounced", "Paltalk says the relay's account was bounced from the room (only a room admin can lift it)")
relay, calls, clock = build([IN] * 3 + [BOUNCED] * 40, platform_live=True, stage="latifa-1")
run(relay)
check("bounced: out of the room, the live Zikr ended once as an hour without sound is, no join tries",
      relay.joined is None and calls["dua"] == 1 and calls.get("dua_reasons") == ["ended"] and calls["join"] == 0
      and calls.get("leave", 0) == 0 and relay.quiet_ended,
      f"joined={relay.joined} dua={calls.get('dua_reasons')} joins={calls['join']} leaves={calls.get('leave', 0)}")
relay, calls, clock = build([IN] * 3 + [BOUNCED] * 20, platform_live=True, stage="latifa-1")
run(relay)
check("bounced for less than BOUNCED_END: nothing ended yet", calls["dua"] == 0 and relay.joined is None,
      f"dua={calls['dua']} joined={relay.joined}")
relay, calls, clock = build([IN] * 3 + [BOUNCED] * 40, platform_live=True, stage="latifa-1")
relay.mode = "app"
run(relay)
check("bounced while the app leads the Zikr: the app's session is not ended", calls["dua"] == 0, f"dua={calls['dua']}")
relay, calls, clock = build([BOUNCED] * 600)
began = clock.now
run(relay)
check("bounced and not live: no end sent; the link once in BOUNCED_RETRY, its notice's tab closed first",
      calls["dua"] == 0 and calls["join"] == int((clock.now - began) // ra.BOUNCED_RETRY) >= 1
      and calls.get("leave", 0) == calls["join"],
      f"dua={calls['dua']} joins={calls['join']} leaves={calls.get('leave', 0)} over {clock.now - began:.0f} s")
relay, calls, clock = build([BOUNCED] * 5 + [OUT] * 150, platform_live=True)
run(relay)
check("the notice's tab closed by hand: still no join tries inside BOUNCED_RETRY (not every 5 s), the live Zikr ended",
      calls["join"] == 0 and relay._join_wait(clock.now) == ra.BOUNCED_RETRY and calls.get("dua_reasons") == ["ended"],
      f"joins={calls['join']} dua={calls.get('dua_reasons')}")
relay, calls, clock = build([BOUNCED] * 5 + [IN] * 3)
run(relay)
check("the bounce lifted: back in the room, and joins as before", relay.joined == "room open" and relay.bounced_at is None,
      f"joined={relay.joined} bounced_at={relay.bounced_at}")
relay, calls, clock = build([BOUNCED] * 5 + [CLOSED] * 3)
run(relay)
check("Paltalk's 'not open' in place of the notice: the bounce is over for the joins", relay.bounced_at is None
      and relay._join_wait(clock.now) != ra.BOUNCED_RETRY, f"bounced_at={relay.bounced_at}")
relay, calls, clock = build([BOUNCED] * 3)
run(relay)
check("bounced: the health line's problem says so", "bounced from the room" in (relay.problem or ""), relay.problem)

# Owner, 10 December: join tries only in the session windows (join_windows),
# not at other times even with the room open; a Zikr live still brings them.
ra.log = _capture
said_lines.clear()
relay, calls, clock = build([OUT] * 400)
ra.join_window = lambda now=None: None
run(relay)
check("outside the join windows, no Zikr live: not one join try in 800 s, and the log says when the next window opens",
      calls["join"] == 0 and any("no join window" in m for m in said_lines), f"joins={calls['join']}")
check("the 10-minute count says no join tries now",
      any("none now: outside the join windows" in m for m in said_lines), "")
relay, calls, clock = build([OUT] * 60, platform_live=True)
ra.join_window = lambda now=None: None
run(relay)
check("outside the windows with a Zikr live (a drop): joins as before", calls["join"] >= 5, f"joins={calls['join']}")
relay, calls, clock = build([BOUNCED] * 600)
ra.join_window = lambda now=None: None
run(relay)
check("bounced outside the windows: no retry of the link at all", calls["join"] == 0 and calls.get("leave", 0) == 0,
      f"joins={calls['join']} leaves={calls.get('leave', 0)}")
relay, calls, clock = build([OUT] * 200)
opens = clock.now + 200
ra.join_window = lambda now=None: ("Daily", opens, opens + 3 * 3600, "test") if (now or clock.now) >= opens else None
tried_at = []
counted_join = pt.try_join


def timed_join(*args):
    tried_at.append(clock.now)
    return counted_join(*args)


pt.try_join = timed_join
said_lines.clear()
run(relay)
check("the window opens: join tries from then on only, and the log says so",
      tried_at and min(tried_at) >= opens and any("join window: Daily" in m for m in said_lines),
      f"tries at {[round(t - opens) for t in tried_at[:5]]} s from the opening")

pt.try_join = counted_join

# Owner, 10 December: "why does Paltalk keep reopening" - after the Tahajjud
# the room's link was tried every 5-20 s until the window closed. A Zikr of
# 20 min or more seen from its start, ended in the window, the room not back
# for 15 min: no more tries in that window.
relay, calls, clock = build([CLOSED] * 300)
window_start = clock.now - 3600
ra.join_window = lambda now=None: ("Tahajjud", window_start, window_start + 4 * 3600, "test")
relay._saw_live_change(True, clock.now - 3000)
relay._saw_live_change(False, clock.now - 600)
relay.last_end_at = clock.now - 600
said_lines.clear()
run(relay)
check("a 40-min Zikr over: join tries for 15 min after its end (a quick reopen), then none for the rest of the window",
      relay.zikr_lasted == 2400 and calls["join"] >= 1 and relay._join_wait(clock.now) == float("inf")
      and any("Tahajjud Zikr is over" in m for m in said_lines), f"joins={calls['join']} lasted={relay.zikr_lasted}")
now = clock.now
relay.zikr_lasted = 300
check("a 5-min opening and close (a false start) stops nothing", relay._join_wait(now) != float("inf"))
relay.zikr_lasted = 2400
relay.last_end_at = window_start - 60
check("a Zikr that ended before this window opened stops nothing", relay._join_wait(now) != float("inf"))
relay.last_end_at, relay.zikr_lasted = now - 1200, 0.0
check("a relay restarted since knows no length: tries on until the window closes", relay._join_wait(now) != float("inf"))
relay.zikr_lasted, relay.platform_is_live = 2400, True
check("a Zikr live again: joins", relay._join_wait(now) != float("inf"))
relay.platform_is_live = False
ra.join_window = _real_join_window
check("the windows switched off ('any hour'): never over", not relay._window_zikr_over(("any hour", 0.0, float("inf"), "x"), now))


# 12 December: a Remote Desktop connection at 10:36 (and the desktop's move back to the console at
# 11:24) changed the audio devices under Paltalk; its sound to the cable stopped until the room was
# joined again (31 minutes of a live session, 9 of its Zikr; the speaker off and on did not help).
# The devices changed in the room and only digital zero since: joined again, once for that change.
def devices_changed(after=40.0, nonzero=None, rounds=160, live=True, speaker=None, again=False):
    relay, calls, clock = build([IN] * rounds, speaker=speaker or [True], platform_live=live, stage="latifa-3")
    relay.room_audio = loud(clock)                 # the room is heard (the Zikr)...
    relay.room_audio.last_nonzero = clock.now      # ...and Paltalk sends samples
    left = []
    room = {"open": True, "reads": 0}              # the room's tab: closed by the leave, open again at the next link

    def status(_view, _markers, _room=""):
        room["reads"] += 1
        if room["reads"] > rounds:
            raise Stop
        return IN if room["open"] else OUT

    def leave(_view, _room):
        left.append(clock.now)
        room["open"] = False
        return True

    def try_join(*a):
        calls["join"] += 1
        calls.setdefault("joined_at", []).append(clock.now)
        room["open"] = True
        return True

    pt.room_status, pt.leave_room, pt.try_join = status, leave, try_join
    changed = {"at": None, "times": 0}
    real_sleep = ra.asyncio.sleep

    async def sleep(seconds):
        await real_sleep(seconds)
        if changed["at"] is None and relay.joined_at and clock.now - relay.joined_at >= after:
            changed["at"] = relay.devices_changed_at = clock.now   # open_devices saw dead streams and reopened them
            changed["times"] += 1
        elif again and changed["times"] == 1 and left and relay.joined and clock.now - left[0] >= 60:
            changed["again"] = relay.devices_changed_at = clock.now
            changed["times"] += 1
        if changed["at"] is not None and nonzero is not None:
            # Paltalk's samples after the change: `nonzero` s after it (None: never again)
            if clock.now - changed["at"] >= nonzero:
                relay.room_audio.last_nonzero = clock.now

    ra.asyncio.sleep = sleep
    run(relay)
    return relay, calls, left, changed


said_lines.clear()
ra.log = _capture
relay, calls, left, changed = devices_changed()
check("12 Dec: the audio devices change in the room and Paltalk sends only digital zero after: the room is left and its link "
      "opened again, once",
      len(left) == 1 and said("the audio devices changed at") == 1 and calls["join"] == 1 and relay.joined == "room open",
      f"leaves={len(left)} joins={calls['join']} joined={relay.joined}")
check("...the link within 15 s of the leave (not the 2-minute wait between tries)",
      calls.get("joined_at") and left and 0 <= calls["joined_at"][0] - left[0] <= 15,
      f"{calls['joined_at'][0] - left[0] if calls.get('joined_at') and left else None}")
check("...DEVICES_QUIET s after the change, not before, and not many seconds later",
      left and ra.DEVICES_QUIET <= left[0] - changed["at"] <= ra.DEVICES_QUIET + 15, f"{left[0] - changed['at'] if left else None}")
check("...and the live Zikr goes on (no dua, no end)", calls["dua"] == 0 and relay.platform_is_live, f"dua={calls['dua']}")
relay, calls, left, changed = devices_changed(nonzero=5.0)
check("the devices change and Paltalk's sound goes on (samples 5 s after): the room is never left", left == [], f"leaves={left}")
relay, calls, left, changed = devices_changed(live=False)
check("no Zikr live yet (the room open before it): joined again too - the Zikr's first words must be heard",
      len(left) == 1 and calls["join"] == 1, f"leaves={left} joins={calls['join']}")
relay, calls, left, changed = devices_changed(speaker=[None])
check("the same with the speaker's icon unreadable (the screen not drawn): joined again all the same", len(left) == 1,
      f"leaves={left}")
relay, calls, left, changed = devices_changed(again=True)
check("a second change later (Remote Desktop left again): joined again a second time, once each",
      len(left) == 2 and calls["join"] == 2 and changed.get("again")
      and ra.DEVICES_QUIET <= left[1] - changed["again"] <= ra.DEVICES_QUIET + 15,
      f"leaves={[round(t - changed['at']) for t in left]} joins={calls['join']}")
relay, calls, clock = build([IN] * 3, platform_live=True, stage="latifa-1")
run(relay)
relay.room_audio.last_nonzero = clock.now - 3600
relay.devices_changed_at = relay.joined_at - 30
clock.now += 100
check("a change before this join is not this join's: not a sign", not relay._devices_deaf(clock.now))
relay.devices_changed_at = clock.now - 5
check("5 s after a change: not yet (DEVICES_QUIET)", not relay._devices_deaf(clock.now))
relay.joined = None
relay.devices_changed_at = clock.now - 60
check("not in the room: nothing to join again", not relay._devices_deaf(clock.now))
relay, calls, clock = build([IN] * 3, platform_live=False)
run(relay)
relay.platform_is_live = relay.platform_live = False
relay.room_audio.last_nonzero = clock.now - 3600
clock.now += 100
relay.devices_changed_at = clock.now - 60
relay.ended_in_room_at, relay.dua_given, relay.dua_at = 0.0, False, 0.0
check("(deaf in a room with nothing live and no Zikr ended in it: joined again)", relay._devices_deaf(clock.now))
relay.ended_in_room_at = clock.now - 90
check("a Zikr ended in this room 90 s ago and the room stays open: not left (leaving would let the goodbyes start a new "
      "Zikr on 10 s of sound, without the 20 minutes)", not relay._devices_deaf(clock.now))
relay.ended_in_room_at = clock.now - 1300
check("...still deaf 20 minutes after that end: joined again", relay._devices_deaf(clock.now))
relay.ended_in_room_at, relay.dua_given, relay.dua_at = 0.0, True, clock.now - 90
check("the same in the 20 minutes after a dua", not relay._devices_deaf(clock.now))
relay.dua_at = clock.now - 1300
check("...and joined again after them", relay._devices_deaf(clock.now))
relay.dua_at, relay.platform_is_live = clock.now - 90, True
check("a Zikr live again inside those 20 minutes (a host's cue): joined again at once", relay._devices_deaf(clock.now))

# 12 December, the unseen press: the probe's "blind" (the screen not drawn; one press left in place).
real_window, real_margin = ra.in_session_window, ra.in_pakistan_margin
try:
    ra.in_session_window = lambda now=None: True
    ra.in_pakistan_margin = lambda now=None: False
    said_lines.clear()
    relay, calls, clock = build([OUT] * 2 + [IN] * 6, speaker=[None], unmute=("blind", 4.0))
    picker = relay.picker = NewPicker(relay)
    run(relay)
    check("the probe's unseen press is said once, and the picker listens afresh and is told the room is heard from now",
          said("pressed once 4.0 s after the room's link without seeing its icon") == 1
          and picker.calls == ["reset", "speaker_on"] and relay.joined == "room open",
          f"said={said('without seeing its icon')} picker={picker.calls} joined={relay.joined}")
    check("...with no second press from the relay's own look in the room (the icon does not read)", calls["press"] == 0,
          f"press={calls['press']}")
finally:
    ra.in_session_window, ra.in_pakistan_margin = real_window, real_margin


# 12 December 11:36: the picker gave a 7th Latifa 39 s into the 6th; an admin put the 6th back by hand;
# ameer_imam's typed "7th" at 11:40:05 was dropped as "already heard" (223 s after the false one).
def typed_after(heard_ago, platform_stage, typed=("latifa-7", "7th"), heard="latifa-7"):
    relay, calls, clock = build([IN] * 3, platform_live=True, stage="latifa-6")
    run(relay)
    relay.platform_is_live, relay.platform_stage = True, platform_stage
    relay.stage_set_at = clock.now - heard_ago
    relay.heard_at[heard] = clock.now - heard_ago
    asyncio.run(relay._typed_cue(*typed))
    return relay, calls


said_lines.clear()
relay, calls = typed_after(223, "latifa-6")
check("12 Dec: a stage heard 223 s ago and put back by hand since: the host's typed cue for it is sent",
      calls["cues"] == ["latifa-7"] and relay.platform_stage == "latifa-7" and said("but the platform was put back to latifa-6 since") == 1,
      f"cues={calls['cues']} stage={relay.platform_stage}")
relay, calls = typed_after(223, "latifa-7")
check("heard 223 s ago and still on the platform: the typed cue is the same stage - not sent", calls["cues"] == [], f"cues={calls['cues']}")
relay, calls = typed_after(10, "latifa-6")
check("heard 10 s ago, the platform not yet showing it (its cue on its way): not sent twice", calls["cues"] == [], f"cues={calls['cues']}")
relay, calls = typed_after(223, "ahadiyat")
check("heard 223 s ago and the platform further on by now: the typed cue is not sent (never a stage back)", calls["cues"] == [],
      f"cues={calls['cues']}")
relay, calls = typed_after(400, "latifa-6")
check("heard over 5 min ago: sent, as before", calls["cues"] == ["latifa-7"], f"cues={calls['cues']}")


ra.log = _real_log

ra.DUA_FILE.unlink(missing_ok=True)
ra.PENDING_FILE.unlink(missing_ok=True)
print(f"{failures} failure(s)")
sys.exit(failures)
