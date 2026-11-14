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


audio_io.PcmBuffer = _Buffer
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

pt = ra.pt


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


def build(statuses, speaker=None, chat=None, platform_live=False, stage=None, rounds=None):
    """A Relay whose Paltalk shows `statuses` (one per round)."""
    clock = Clock()
    calls = {"join": 0, "press": 0, "dua": 0, "start": 0, "cues": []}
    script = list(statuses)
    speaker_script = list(speaker or [])
    chat_script = list(chat or [])
    rounds = rounds or len(script)

    ra.time.time = lambda: clock.now

    async def fake_sleep(seconds):
        clock.now += max(seconds, 0)

    ra.asyncio.sleep = fake_sleep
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

# 11b. In the Bayan after the Zikr a few aameen answer its short prayers (13 November): not the dua;
# the dua's many aameen are.
silence, ra.DUA_SILENCE = ra.DUA_SILENCE, 10 ** 9  # the room is talking: only the aameen count here
relay, calls, _ = build([IN] * 8, platform_live=True, stage="bayan-after",
                        chat=[[], [("a", "aameen"), ("b", "Ameen")], [("c", "آمین")]])
run(relay)
check("3 aameen in the Bayan after is not the dua", "dua" not in calls["cues"], f"cues={calls['cues']}")
relay, calls, _ = build([IN] * 8, platform_live=True, stage="bayan-after",
                        chat=[[], [("a", "aameen"), ("b", "Ameen"), ("c", "آمین")],
                              [("d", "ameen"), ("e", "aameen"), ("a", "Aameen")], [("f", "آمین"), ("b", "ameen")]])
run(relay)
check("the dua's many aameen after the Bayan show the dua", "dua" in calls["cues"], f"cues={calls['cues']}")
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


asyncio.run(lease_blip())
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
        self.heard = [(self.clock - i, talk) for i in range(40)]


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
check("no session yet: cues and the dua as before (no sessionID)", "sessionID" not in sent[0] and sent[1] == {"state": "dua"},
      f"{sent[:2]}")
check("with a session: sessionID in every cue and dua; the closed dua says so",
      sent[2] == {"id": "id-2", "stageID": "latifa-2", "sessionID": "s-42"}
      and sent[3] == {"state": "dua", "reason": "closed", "closed": True, "sessionID": "s-42"}
      and sent[4] == {"state": "dua", "reason": "silent", "sessionID": "s-42"}, f"{sent[2:]}")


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

ra.log = _real_log

ra.DUA_FILE.unlink(missing_ok=True)
ra.PENDING_FILE.unlink(missing_ok=True)
print(f"{failures} failure(s)")
sys.exit(failures)
