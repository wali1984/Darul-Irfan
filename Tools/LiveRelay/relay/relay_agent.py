"""Darul Irfan live relay (Windows). Joins the Paltalk room with its own
account and carries the programme both ways through the staging Worker:

  Paltalk room  -> speaker cable -> SFU track "paltalk-<id>" -> app listeners
  app broadcast -> SFU -> mic cable -> Paltalk room          (not LISTEN_ONLY)
  room cues     -> the platform's cue list (app, websites)
  app cues      -> room chat                                 (posting: not LISTEN_ONLY)
  programme     -> ffmpeg -> YouTube                         (when YOUTUBE_URL is set)

Only the relay holding the Worker's lease acts; a standby relay waits.
LISTEN_ONLY=1 never touches the room's mic or chat (used in Our Sheikh).
Settings: relay.env beside this file (see relay.env.example).
"""

from __future__ import annotations

import asyncio
import collections
import gc
import concurrent.futures
import json
import os
import queue
import re
import sys
import threading
import time
import uuid
from pathlib import Path

import numpy as np
import psutil

HERE = Path(__file__).resolve().parent
DUA_FILE = HERE / "dua_given.txt"  # when the last dua was given, kept across restarts
PENDING_FILE = HERE / "pending_cues.json"  # cues the platform has not acknowledged yet, kept across restarts
sys.path.insert(0, str(HERE))

import paltalk_ui as pt  # noqa: E402
from audio_picker import BAYAN, BAYAN_AFTER, ORDER, RETURN, WAITING, ahead, platform_id  # noqa: E402
PHASES = (WAITING, BAYAN, BAYAN_AFTER)  # the room outside the stages (11 November)
from audio_io import BufferTrack, DeviceInput, DeviceOutput, ElasticBuffer, PcmBuffer, drain, elastic_switch  # noqa: E402
from cues import PlatformCues, is_dua, stage_id  # noqa: E402
import join_windows  # noqa: E402
from leader import LEADER_KEYS, SOURCE_KEYS, Strips, accounts_from, leader_of, leader_switch, source_switch  # noqa: E402
from live_client import ApiError, Worker, publish, pull  # noqa: E402
from programme import Programme  # noqa: E402
from room_levels import CHANT_BACKGROUND, RoomLevels, chant_over  # noqa: E402
from stage_picture import StagePicture  # noqa: E402
from youtube_live import YouTube  # noqa: E402


LEAVE_AFTER = 20.0   # seconds of a clear "no room open" before the relay has left the room
SPEAKER_TRIES = 2    # unconfirmed speaker presses before the relay stops pressing (then: one rejoin)
REJOIN_AFTER = 600.0  # seconds in a room whose speaker cannot be switched on before leaving and rejoining it
REJOIN_EVERY = 1200.0  # at most one such rejoin this often
RECONNECT_RESTART = 240.0  # seconds of Paltalk's "Reconnecting" dialog before the relay starts Paltalk over
# ...and only with the dialog itself read this recently: between its reads
# (the old walk's, at most every 30 s, when no quick walk can read it)
# paltalk_ui holds "reconnecting" for up to 90 s, which may outlast the
# dialog (15 November review).
RECONNECT_SEEN = 45.0
PALTALK_RESTART_EVERY = 900.0  # and not again this soon
REJOIN_QUIET = 90.0  # ...but only this long when a live Zikr's room is silent and its speaker not on (T09: 7 silent minutes)
JOIN_CHIME = 5.0     # seconds after a join or a speaker press whose sound may be Paltalk's own chime, not the room (9 Dec 12:18: one second of it)
# 12 December: a Remote Desktop connection to the server at 10:36 (and the
# session's move back to the console at 11:24) changed the audio devices under
# Paltalk. The relay reopened its own cable, but Paltalk's sound to it had
# stopped: digital zero until the room was joined again - 31 minutes of a live
# session and nine of its Zikr. A switch of the speaker off and on did not
# bring it back; leaving the room and joining it did, at once. So: the devices
# changed in the room, and nothing but digital zero from then on for
# DEVICES_QUIET s - joined again, once for that change, whatever the speaker
# reads. A room with no microphone open is digital zero too: it is joined
# again for nothing, which costs a silent room nothing.
HEARD_SETTLED = 30.0   # a stage heard this long ago is on the platform, unless someone moved the platform back since
DEVICES_QUIET = 12.0
DEVICES_SETTLE = 3.0  # samples this soon after the change may be from before it
# A speaker seen on during this join that reads off again is most likely the
# room closing: Paltalk greys the icon some 26 s before its "not open" notice
# (D10, D11, D13 closings, each pressed into). It is pressed only if still off
# this long after.
SPEAKER_OFF_WAIT = 45.0
# The speaker at the join (15 November): Paltalk joins every room muted, and
# the relay switched the speaker on only once it had read the room "in" twice
# - 44-99 s after the room's link on the Tahajjud joins of 10-14 November,
# while the opening is recited 58-154 s after the link (lost on 11 and 14
# November). Right after each join try while the room may open (_join_wait:
# the session windows, the Pakistan margins, a Zikr live, a recent leave)
# paltalk_ui.unmute_room switches it on from a few exact-name queries,
# within this many seconds; _check_speaker stays the backstop in the room.
# Off with unmute-off.flag or PALTALK_UNMUTE=off
# (paltalk_ui.unmute_switch).
UNMUTE_BUDGET = 12.0
# After a press there that did not turn the icon green (a closed room that
# takes presses, as two did on 14 November), the room's chatter count then
# is held for this long: probes go on at every try, but a room still counting
# exactly that many is not pressed again (a closed room's stale tab keeps its
# count; an opening room's grows). It used to be no probe at all for 30 s,
# which missed 12 of 14 openings that fell in it (15 November review).
UNMUTE_HOLD = 600.0
# ...and _check_speaker does not repeat the probe's press pair this soon
# after it (the 14 November closed rooms read "in" for 21 and 27 s).
PROBE_PRESS_HOLD = 30.0
# The probe is repeated every REPROBE_EVERY s (each look at most REPROBE_BUDGET
# s) while the tab of a link opened in the last REPROBE_FOR s is open and the
# relay is not in the room yet (_speaker_while_joining, 16 November Tahajjud).
REPROBE_EVERY = 3.0
REPROBE_BUDGET = 8.0
REPROBE_FOR = 300.0
REPROBE_PRESS_AFTER = 20.0  # a second press of the same link only this long after it...
REPROBE_PRESS_GAP = 15.0    # ...and this long after its last unconfirmed press...
REPROBE_PRESSES = 3         # ...at most this many unconfirmed presses per link
PROBE_HEARD_AFTER = 1.5     # sound still arriving this long after the probe's press confirms it
VIDEO_TRIES = 3  # presses of "Hide Video Area" that raised, per join, before it is left alone
# A host's cue already on screen at the relay's first chat read of a join
# (that read used to only note what was there: a "1st Latifa" typed while the
# relay joined was lost) is posted once the Zikr is live, if read this recently.
BACKLOG_FOR = 600.0
# A recording made from the join that has had no Zikr live for this long is
# stopped and deleted (a room left open after its dua, a relay restarted in it).
JOIN_RECORD_FOR = 1800.0
# Starting the platform's Zikr ("the room is open") needs the room read "in"
# for ROOM_OPEN_STEADY s, or for ROOM_OPEN_HEARD s with sound heard in it:
# joining a closed room shows it for 2-26 s before Paltalk's "not open" notice
# (24 times in 5 days), and a start pushes a notice to every member. A closed
# room has no sound, so sound proves it is open sooner.
ROOM_OPEN_STEADY = 30.0
ROOM_OPEN_HEARD = 2.0
# 14 November: two closed rooms read "in" for 21 and 27 s (09:04:51, 09:56:17),
# the second 3 s short of starting a Daily Zikr 34 minutes early. Neither let
# its speaker be switched on (a real room's turned on in 2 s), so steadiness
# alone starts a Zikr only with the speaker confirmed on; a room whose speaker
# is not confirmed must stay in this long (or be heard, as before).
ROOM_OPEN_UNCONFIRMED = 90.0
LEASE_MARGIN = 3.0   # seconds taken off the Worker's lease deadline: the network, and the two clocks
LEASE_FALLBACK = 20.0  # the Worker's lease length, for a reply that does not say when it ends
# The lease is renewed every LEASE_EVERY s, and a failed call is tried again
# after LEASE_RETRY s, each call LEASE_TIMEOUT s at most: one slow call used to
# lose a 17 s lease (6 s timeout + 5 s sleep), and with it YouTube's broadcast
# and the app's sound (68 failed calls, 4 broadcasts in 7 minutes on 12 Nov).
LEASE_EVERY = 3.0
LEASE_RETRY = 1.0
LEASE_TIMEOUT = 4.0
# A lease that lapses because the Worker does not answer (not because another
# relay holds it) keeps the room's sound, the encoder and YouTube going this
# long; only new cues wait. Past it, everything stops as before.
LEASE_GRACE = 90.0
YOUTUBE_END_AFTER = 60.0  # seconds the platform must say "not live" before the broadcast is completed
YOUTUBE_CLOSED_FOR = 600.0  # ...but none after the closed room's dua was taken, for this long after it (14 Nov: 3 silent minutes)
CUE_BACKOFF = (2, 4, 8, 16, 30)  # seconds between the six tries of a cue the platform did not take
PENDING_FOR = 600.0  # seconds an unacknowledged cue is kept for a restart to send again
CLOSE_DUA_EVERY = 10.0  # seconds between tries of the dua after the room closed...
CLOSE_DUA_FOR = 600.0   # ...and how long before giving up on it
TOKEN_REFUSED = "the platform refused the relay token"
# Who leads the Zikr (leader.py). A name read this long before a session
# began is that session's - the typed line that started it; an older one was
# the last session's, and is dropped.
LEADER_FRESH = 180.0
LEADER_POST_EVERY = 5.0   # seconds between tries to tell the platform who leads
LEADER_ASK_AGAIN = 600.0  # ...after an answer that will not change by itself (no such route yet, a refused token)
START_VOICE = 5.0    # (kept for tests) seconds of sound; the Zikr now starts on joining the open room
DUA_SILENCE = 300  # seconds of silence after the last Muraqaba that mean the Zikr is over
SILENT_END = 600   # seconds more of silence after the Dua card before the session is ended (12 Nov: 'Shajra' for 3 h 53 min)
# 9 December: the Daily's room closed at 12:11 (New York) and the session
# ended; the admins opened the room again at 12:19 and left it silent, and
# the relay started a new "Daily Zikr" on the opening alone - live on every
# screen and on YouTube, silent, for 1 h 41 min until it was ended by hand.
# A room opened less than REOPEN_GATE s after the last Zikr ended starts a
# new one on sound only (the Daily and the Tahajjud are hours apart: no
# opening in time is held). Any live session with no sound and no new stage
# for QUIET_END s is ended. Both an hour: in 63 sessions (12 Nov - 9 Dec)
# real silences that were followed by the Zikr went to 52 min (rooms opened
# early), and the relay was deaf mid-Zikr for 38 min (18 Nov).
REOPEN_GATE = 3600.0
QUIET_END = 3600.0
UNDO_TALK = 60     # seconds of talk after an aameen Dua card that mean the Bayan goes on (13 Nov: the card 5 min early)
UNDO_READS = 8     # ...of the picker's readings in that time (one every 5 s: 12 at most; 11 Dec: 30 were asked for, never there)
UNDO_WINDOW = 240  # ...looked for only this long after the card: a real dua can go on for minutes and reads as talk too
UNDO_AMEENS = 6    # ...and never once members have answered this many aameen since the card (they answer a real dua)
# The Tahajjud's chant rule is armed only when the Shajra follows Masjid-e-
# Nabawi after at least CHANT_AFTER_FOR s of it (or the relay has not seen
# what came before, after a restart). A Shajra cue that came early by mistake
# would otherwise bring the Dua card up mid-Muraqaba, and the picker is
# ignored while it shows: replayed on t9-t12, a false Shajra cue at any call
# from Sair-e-Kaaba on showed the card 100-230 s before the real Shajra. Live,
# Masjid-e-Nabawi lasted 65-123 s before the Shajra's cue (9-12 Nov).
CHANT_AFTER = "masjid-nabawi"
CHANT_AFTER_FOR = 45.0
DUA_AFTER = {"masjid-nabawi", "shajra", "bayan-after"}  # stages after which members' "aameen" means the dua
DUA_AMEENS = {"bayan-after": (8, 5)}  # aameen in 2 minutes, and from how many members (else 3 from 2)
# The Daily's Bayan after the Zikr has no dua after it (10-14 November: the
# talk runs until the sound stops, three days of five mid-sentence; the only
# supplication is the Shajra's). Owner, 14 November: no Dua card after a
# Daily's Bayan - "The Zikr has ended" when the room closes. Members' aameen
# there answer the Bayan's own sentences (13 November: the card 4 min early).
AMEEN = re.compile(r"\b(aa?mee?n|ameen|amin|aameen)\b|آمین|آمِین|امین", re.IGNORECASE)
# Opening recitations come from the room's sound only: a host's "Astaghfirullah"
# during the dua is devotion, not a cue (6 November).
OPENING_STAGES = {"tasbih", "istighfar", "shahadah", "taawwudh", "basmalah"}
GC_SLOW_MS = 50  # a garbage collection longer than this is logged in [health]
HEALTH_PROCESSES = ("paltalk.exe", "ffmpeg.exe", "msedge.exe", "audiodg.exe", "python.exe", "pythonw.exe")
# Joining: every JOIN_FAST s in the session windows (New York time, minutes
# from midnight: Daily 09:45-13:00, Tahajjud 18:15-20:00) or while a Zikr is
# live; every JOIN_MID s (the old pace) in wider margins on Pakistan time,
# where the sessions really follow the prayer times and may drift with the
# season; every JOIN_SLOW s otherwise - a closed room's link every 20 s
# around the clock was 75% of the log (10,056 tab open/close cycles in 5 days).
JOIN_FAST = 5.0
JOIN_MID = 20.0
JOIN_SLOW = 120.0
# Bounced from the room by its admins (Paltalk: for 24 hours; 10 December
# 18:55): the link once in BOUNCED_RETRY (its tab closed first) to see the
# bounce lifted, and a live Zikr ended after BOUNCED_END s of the bounce -
# the relay hears nothing of it.
BOUNCED_RETRY = 900.0
BOUNCED_END = 60.0
# A window's Zikr over (owner, 10 December: "why does Paltalk keep reopening"
# - the room's link tried every 5-20 s until the window closed, an hour after
# the Tahajjud had ended): a Zikr that ran ZIKR_DONE_AFTER s or more ended
# in the window, and the room not back REOPEN_GRACE s on (8 December it was
# opened again 4 min after its close) - no join tries until the next window.
# A shorter one (a room opened and closed again) stops nothing.
ZIKR_DONE_AFTER = 1200.0
REOPEN_GRACE = 900.0
SESSION_WINDOWS =((9 * 60 + 45, 13 * 60), (18 * 60 + 15, 20 * 60))
# Pakistan time (UTC+5, no daylight time): today's sessions are 20:00-22:30
# and 04:15-05:30 there; these margins cover a season's drift either way.
PAKISTAN_MARGINS = ((19 * 60, 24 * 60), (0, 30), (1 * 60 + 30, 6 * 60 + 30))
ROOM_COUNT_EVERY = 600.0  # seconds between the counts of the room's reads while not in it


class SessionRecorder:
    """The room's sound as a 16 kHz mono WAV in recordings/ (about 115 MB an
    hour), from the join on (15 November): the relay's own way into the
    room - the speaker coming on, the opening - is in it, not only the
    platform's session. While nothing is recorded the last PREROLL seconds
    are kept, and a recording starts with them. A recording is kept only if
    a platform session was live while it ran (`session`); one from a join
    that never became a Zikr (a closed room read "in" for a few seconds) is
    deleted when it stops, and costs no other recording its place. The
    newest KEEP are kept."""

    KEEP = 120  # two months of both Zikrs, some 18 GB (4 December: 8 left four days to learn from)
    PREROLL = 120.0  # seconds kept while nothing is recorded, written first when a recording starts
    RATE = 16000

    def __init__(self, folder: Path) -> None:
        self.folder = folder
        self.file = None
        self.path: Path | None = None
        self.lock = threading.Lock()
        # Where the recording is against the clock: the health line prints
        # rec= (seconds written so far, the pre-roll included) next to its
        # own time, so an offset in the WAV maps to the wall clock even after
        # dropped blocks.
        self.frames = 0
        self.started_at = 0.0   # when the file was opened
        self.first_at = 0.0     # the wall time of the WAV's first sample (the pre-roll's first, when there is one)
        self.session = False    # a platform session was live while it ran: kept at the stop (else deleted)
        self.preroll: collections.deque = collections.deque()  # (wall time the block arrived, 16 kHz mono int16)
        self.preroll_frames = 0
        self.preroll_due: list = []  # the pre-roll of the open file, written before its next block

    def start(self, session: bool = True) -> None:
        """Opens a recording, or, with one open, marks it as holding a
        session when `session`. The pre-roll is written by the recording's
        own thread with the next block (never on the relay's event loop)."""
        import wave
        with self.lock:
            if self.file:
                self.session = self.session or session
                return
            try:
                self.folder.mkdir(exist_ok=True)
                # The newest KEEP stay beside the new one: if it is deleted at
                # its stop (no Zikr in it), no kept recording went for it.
                self._rotate()
                stamp = time.strftime("session-%Y%m%d-%H%M%S")
                path, n = self.folder / f"{stamp}.wav", 0
                while path.exists() and n < 1000:  # never over another recording (two in one second)
                    n += 1
                    path = self.folder / f"{stamp}-{n}.wav"
                self.file = wave.open(str(path), "wb")
                self.file.setnchannels(1)
                self.file.setsampwidth(2)
                self.file.setframerate(self.RATE)
                self.path, self.session = path, session
                self.frames, self.started_at = 0, time.time()
                due = list(self.preroll)
                self.preroll.clear()
                self.preroll_frames = 0
                self.preroll_due = due
                held = sum(len(block) for _, block in due) / self.RATE
                # A block arrives just after its last sample was heard: the
                # first sample of the pre-roll is its length before the end of
                # its newest block (the sound is continuous in it).
                self.first_at = due[-1][0] - held if due else self.started_at
                log(f"recording the room's sound to {path.name} ({'a live Zikr' if session else 'from the join'}): its first "
                    f"sample is {time.strftime('%H:%M:%S', time.localtime(self.first_at))}.{int(self.first_at % 1 * 1000):03d}"
                    f"{f', {held:.1f} s heard before the start' if due else ''}")
            except OSError as error:
                log(f"session not recorded: {error}")
                self.file = None

    def feed(self, samples: np.ndarray, at: float | None = None) -> None:
        """Every block of the room's sound (16 kHz mono int16), from the
        recording's thread: written while recording, else kept in the
        pre-roll (`at`: when the block arrived)."""
        with self.lock:
            if self.file is not None:
                self._write(samples)
                return
            self.preroll.append((time.time() if at is None else at, samples))
            self.preroll_frames += len(samples)
            limit = int(self.PREROLL * self.RATE)
            while self.preroll and self.preroll_frames > limit:
                self.preroll_frames -= len(self.preroll.popleft()[1])

    def write(self, samples: np.ndarray) -> None:
        with self.lock:
            if self.file:
                self._write(samples)

    def _write(self, samples: np.ndarray) -> None:
        """Under the lock, with a file open: the pre-roll first, once."""
        if self.preroll_due:
            due, self.preroll_due = self.preroll_due, []
            self._frames_out(np.concatenate([block for _, block in due]))
        if self.file:
            self._frames_out(samples)

    def _frames_out(self, samples: np.ndarray) -> None:
        try:
            self.file.writeframes(np.asarray(samples, dtype=np.int16).tobytes())
            self.frames += len(samples)
        except OSError:
            self.file = None

    def stop(self) -> None:
        """Closes the recording: kept when a session was live in it, else
        deleted (the room never held a Zikr while it ran)."""
        with self.lock:
            if not self.file:
                return
            if self.preroll_due:
                self._write(np.zeros(0, dtype=np.int16))
            try:
                if self.file:
                    self.file.close()
            except OSError:
                pass
            self.file = None
            path, kept = self.path, self.session
            self.preroll_due, self.session = [], False
            if path is None:
                return
            if kept:
                self._rotate()
            else:
                try:
                    path.unlink(missing_ok=True)
                    log(f"recording {path.name} deleted: no Zikr was live while it ran")
                except OSError as error:
                    log(f"recording {path.name} not deleted: {error}")

    def _rotate(self) -> None:
        """The newest KEEP recordings, the one being written not counted."""
        try:
            old = [p for p in sorted(self.folder.glob("session-*.wav")) if not (self.file and p == self.path)]
            for path in old[: max(0, len(old) - self.KEEP)]:
                path.unlink(missing_ok=True)
        except OSError as error:
            log(f"old recordings not removed: {error}")


FOLLOWER_FLAG = Path(__file__).resolve().parent / "follower-inside.flag"
CHAT_FLAG = Path(__file__).resolve().parent / "chat-fast.flag"
_chat_mode = ("on", 0.0)


def chat_fast_mode(cfg: dict | None = None) -> str:
    """How the chat is read between rounds (paltalk_ui.look_chat): "on" (its
    lines are taken as the round's are), "shadow" (read and logged, nothing
    taken) or "off". The first word of the file chat-fast.flag (or .txt)
    beside the relay, else CHAT_FAST, else on. Looked at every few seconds
    while running: no restart."""
    global _chat_mode
    now = time.monotonic()
    if now - _chat_mode[1] < 5.0:
        return _chat_mode[0]
    mode = ((cfg or {}).get("CHAT_FAST") or os.environ.get("CHAT_FAST") or "on").strip().lower()
    for path in (CHAT_FLAG, CHAT_FLAG.with_name(CHAT_FLAG.name + ".txt")):
        try:
            if path.exists():
                words = path.read_text(encoding="utf-8", errors="replace").split()
                mode = words[0].lower() if words else "off"
                break
        except OSError:
            pass
    if mode not in ("on", "shadow", "off"):
        mode = "off"
    _chat_mode = (mode, now)
    return mode


def follower_switch(cfg: dict | None = None) -> str:
    """"" when the follower runs in its own process (the default), else what
    keeps it inside the relay's: the file follower-inside.flag (or .txt)
    beside the relay, or FOLLOWER_PROCESS=0. Read when the relay starts."""
    for path in (FOLLOWER_FLAG, FOLLOWER_FLAG.with_name(FOLLOWER_FLAG.name + ".txt")):
        try:
            if path.exists():
                return path.name
        except OSError:
            pass
    value = ((cfg or {}).get("FOLLOWER_PROCESS") or os.environ.get("FOLLOWER_PROCESS") or "").strip().lower()
    return "FOLLOWER_PROCESS" if value in ("0", "off", "no", "false") else ""


def typed_stage(text: str) -> str | None:
    """A host's typed cue: a Latifa or a Muraqaba, never a recitation."""
    stage = stage_id(text)
    return None if stage in OPENING_STAGES else stage


def tahajjud_hours() -> bool:
    """The Tahajjud Zikr's time: before 07:00 in Pakistan (UTC+5)."""
    return (time.gmtime().tm_hour + 5) % 24 < 7


def ended_at(value) -> float:  # noqa: ANN001 - the platform's JSON
    """The platform's lastEnded ("2026-12-09T19:01:57.130Z") as epoch
    seconds; 0.0 when absent or unreadable."""
    if not isinstance(value, str) or not value:
        return 0.0
    try:
        from datetime import datetime
        return datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp()
    except ValueError:
        return 0.0


def new_york_minutes(now: float | None = None) -> int:
    """Minutes since midnight in New York, where the session windows are set.
    zoneinfo needs the tzdata package on Windows; without it, the US rule
    (daylight time from the second Sunday of March to the first Sunday of
    November, at 2:00) on the UTC clock."""
    now = time.time() if now is None else now
    try:
        from datetime import datetime
        from zoneinfo import ZoneInfo
        local = datetime.fromtimestamp(now, ZoneInfo("America/New_York"))
        return local.hour * 60 + local.minute
    except Exception:  # noqa: BLE001 - no time zone data on this machine
        pass
    import calendar
    utc = time.gmtime(now)

    def sunday(month: int, nth: int) -> int:
        first = calendar.weekday(utc.tm_year, month, 1)  # Monday is 0
        return 1 + (6 - first) % 7 + 7 * (nth - 1)

    starts = calendar.timegm((utc.tm_year, 3, sunday(3, 2), 7, 0, 0))   # 2:00 EST
    ends = calendar.timegm((utc.tm_year, 11, sunday(11, 1), 6, 0, 0))   # 2:00 EDT
    offset = -4 if starts <= now < ends else -5
    local = time.gmtime(now + offset * 3600)
    return local.tm_hour * 60 + local.tm_min


def in_session_window(now: float | None = None) -> bool:
    minutes = new_york_minutes(now)
    return any(start <= minutes < end for start, end in SESSION_WINDOWS)


def join_window(now: float | None = None) -> tuple[str, float, float, str] | None:
    """The session window (join_windows) `now` is in - (name, start, end, why)
    - else None: no join tries then unless a Zikr is live. Under
    join-windows-off.flag or JOIN_WINDOWS=off, always a window (as before)."""
    off = join_windows.switch()
    if off:
        return ("any hour", 0.0, float("inf"), off)
    return join_windows.window_at(time.time() if now is None else now)


def in_pakistan_margin(now: float | None = None) -> bool:
    utc = time.gmtime(time.time() if now is None else now)
    minutes = (utc.tm_hour * 60 + utc.tm_min + 5 * 60) % (24 * 60)
    return any(start <= minutes < end for start, end in PAKISTAN_MARGINS)


class RoomBuffer(ElasticBuffer):
    """The room's sound for the listeners - played slightly slower over the
    server's freezes instead of with holes (audio_io.ElasticBuffer) - plus
    how loud it has been each second (room_levels): the Tahajjud's Dua card
    and the talk after a Dua card are read from it."""

    def __init__(self, *args, **kwargs) -> None:
        super().__init__(*args, **kwargs)
        self.levels = RoomLevels()
        self.last_nonzero = 0.0  # when Paltalk last sent anything but digital zero (_devices_deaf)

    def write(self, samples, *args, **kwargs) -> None:  # noqa: ANN001
        super().write(samples, *args, **kwargs)
        if getattr(samples, "size", 0):
            self.levels.add(samples)
            if samples.any():
                self.last_nonzero = time.time()


PYWIN32_STARTS = 5  # fresh processes started for a pywin32 that will not load, before giving up


def check_pywin32(tries: int = 3, wait: float = 5.0, settle: float = 30.0, sleep=time.sleep, spawn=None) -> None:  # noqa: ANN001
    """9 November: pywin32's win32ui DLL did not load at the first start, and
    watch_room failed every 5 s for a minute ("DLL load failed while
    importing win32ui") until a restart mended it - a new process, not a
    loop. So: a few quick tries here, then a fresh relay process started
    from this one (PYWIN32_STARTS at most, counted in its environment), and
    this one exits. Not left to the scheduled task: its only trigger is the
    sign-in, and its "restart on failure" does not cover a program that ran
    and exited with an error code."""
    error: ImportError | None = None
    for attempt in range(tries):
        try:
            import win32gui  # noqa: F401
            import win32ui  # noqa: F401
            return
        except ImportError as failed:
            error = failed
            if attempt == 0:
                log(f"pywin32 cannot load ({error}); trying {tries - 1} more times, {wait:.0f} s apart")
            if attempt < tries - 1:
                sleep(wait)
    starts = int(os.environ.get("RELAY_PYWIN32_STARTS", "0") or 0)
    if starts >= PYWIN32_STARTS:
        log(f"pywin32 still cannot load after {starts} fresh starts ({error}); giving up -"
            " on the server: python -m pywin32_postinstall -install, then restart.ps1")
        raise SystemExit(3) from error
    log(f"pywin32 cannot load ({error}): starting a fresh relay process in {settle:.0f} s ({starts + 1} of {PYWIN32_STARTS})")
    sleep(settle)
    env = dict(os.environ, RELAY_PYWIN32_STARTS=str(starts + 1))
    if spawn is None:
        import subprocess
        spawn = subprocess.Popen
    # A list, so a path with spaces (C:\Program Files\Python312) is quoted;
    # os.execv on Windows does not quote it.
    spawn([sys.executable, *sys.argv], env=env, cwd=str(HERE), close_fds=True)
    raise SystemExit(3) from error


def _clock(at: float) -> str:
    """A wall time to the tenth of a second, as the log's own times read."""
    return time.strftime("%H:%M:%S", time.localtime(at)) + f".{int(at % 1 * 10)}"


def log(message: str) -> None:
    print(f"{time.strftime('%H:%M:%S')} {message}", flush=True)


def settings() -> dict[str, str]:
    """relay.env, then relay.override.env on top of it when present (tests:
    delete the override and the relay is back on its production settings)."""
    values = dict(os.environ)
    for name in ("relay.env", "relay.override.env"):
        env = HERE / name
        if env.exists():
            for line in env.read_text(encoding="utf-8").splitlines():
                key, sep, value = line.strip().partition("=")
                if sep and key and not key.startswith("#"):
                    values[key.strip()] = value.strip()
    return values


SWITCHES = ("PALTALK_WALK", "PALTALK_UNMUTE", "JOIN_WINDOWS")  # read from the process's environment (paltalk_ui, join_windows)


def export_switches(cfg: dict[str, str]) -> None:
    """PALTALK_WALK and PALTALK_UNMUTE from relay.env (or relay.override.env)
    into this process's environment, where paltalk_ui looks for them:
    settings() keeps relay.env's values in its own dictionary, so a switch
    put in relay.env, where every other setting lives, did nothing
    (15 November review). A value left empty changes nothing."""
    for name in SWITCHES:
        value = (cfg.get(name) or "").strip()
        if value:
            os.environ[name] = value


def _get_json(url: str) -> dict:
    import json
    import urllib.request
    request = urllib.request.Request(url, headers={"user-agent": "DarulIrfanRelay/1.0"})
    with urllib.request.urlopen(request, timeout=10) as response:
        return json.loads(response.read().decode("utf-8"))


class Relay:
    def __init__(self, cfg: dict[str, str]) -> None:
        self.cfg = cfg
        self.id = cfg.get("RELAY_ID", "relay-a")
        self.worker = Worker(cfg["WORKER_URL"], cfg["RELAY_KEY"])
        self.listen_only = cfg.get("LISTEN_ONLY", "1") != "0"
        self.room = cfg.get("PALTALK_ROOM", "")
        self.markers = [m.strip() for m in cfg.get("ROOM_MARKERS", self.room).split(",") if m.strip()]
        self.cue_hosts = {h.strip().lower() for h in cfg.get("CUE_HOSTS", "").split(",") if h.strip()}
        self.capture_name = cfg.get("ROOM_CAPTURE_DEVICE", "CABLE Output")
        self.mic_name = cfg.get("MIC_DEVICE", "Hi-Fi Cable Input")
        self.track_name = f"paltalk-{self.id}"

        self.lease = False          # granted by the Worker (for reporting); has_lease says whether it still holds
        self.lease_until = 0.0      # when it ends, ms epoch on the Worker's clock
        self.lease_deadline = 0.0   # the same on this machine's monotonic clock, less LEASE_MARGIN
        self.lease_error = ""
        self.lease_failed_at: float | None = None  # monotonic: the first unanswered call of a run of them
        self.lease_lapsed = False   # past the deadline with no answer, inside LEASE_GRACE (said once)
        # Steps when the lease, the room or the platform's session is lost:
        # work queued before (a typed cue waiting, a retry asleep, a picker
        # reading) belongs to that generation and must not reach the platform.
        self.generation = 0
        self.state: dict = {}
        self.joined: str | None = None
        self.problem: str | None = None
        self.mode = "idle"
        self.mic_held = False

        # What the room sounds like, for app listeners: 2 s held and played
        # slightly slower when the server's freezes have taken some of it
        # (17 November: the cable hands over less sound than time passes);
        # 0.4 s banked after a hole so it is one short gap, not a stutter.
        self.room_audio = RoomBuffer()  # 2 s held against the server's freezes ...and how loud each second (room_levels)
        self.app_audio = PcmBuffer()   # the app broadcast, into Paltalk's mic
        self.stretch_failed: list = []  # buffers whose stretch failed (logged once each)
        self.capture: DeviceInput | None = None
        self.mic_out: DeviceOutput | None = None
        self.pub_pc = None
        self.pub_session: str | None = None
        self.pull_pc = None
        self.pull_key: str | None = None
        self.pull_task: asyncio.Task | None = None
        self.posted_seq = 0
        self.chat = pt.MessageFollower()
        self.chat_shadow = pt.MessageFollower()  # chat-fast in "shadow": what the chat's own read would have given
        self.chat_lock = asyncio.Lock()          # the round's read and the chat's own never at once
        self.chat_fast_at = 0.0
        # A host's cue that was on screen at the first chat read of the join:
        # (stage, text, sender, when read), posted once the Zikr is live.
        self.backlog_cue: tuple | None = None
        self.last_join_try = 0.0
        self.join_tries = 0
        self.unmute_seen: dict[str, int] = {}  # what the speaker probe found at the join tries, for the 10-minute line
        self.unmute_hold: tuple | None = None  # (chatter count, when): an unconfirmed probe press's count, not pressed at again
        self.probe_pressed_at = 0.0  # the probe's last press pair that did not turn green (_check_speaker waits PROBE_PRESS_HOLD)
        self.reprobe_at = 0.0  # the probe's last look (at the link or while joining)
        self.link_at = 0.0  # when the room's link was last opened (a join try), by the clock after it
        self.unsure_serial, self.unsure_count = -1, 0  # the join whose probe presses did not confirm, and how many
        self.probe_hold_said = 0.0
        self.probe_off_said = ""     # the switch that stops the probe, as last logged ("" none)
        self.window_said = None      # the join window last logged ((name, start) or "none"; None: nothing said yet)
        self.video_hidden = False    # "Hide Video Area" pressed in this join
        self.video_tries = 0
        # One picker session per join: join_serial counts the room's links
        # opened (and the leavings); the picker last listened afresh for
        # picker_serial (from the speaker coming on at the link, or from
        # _entered), and was told the room can be heard for picker_on_serial.
        self.join_serial = 0
        self.picker_serial = -1
        self.picker_on_serial = -1
        self.picker_join_at = 0.0
        self.not_ready_since: float | None = None
        self.last_start_try = 0.0
        self.last_cue_from_room = 0.0
        self.left_room_at: float | None = None
        self.bounced_at: float | None = None  # Paltalk's bounce notice first read (until back in, or "not open" instead)
        # The room as last read: in / out / closed / bounced / unknown (paltalk_ui.room_status).
        self.room_status = ""  # so the first read is logged, whatever it says
        self.room_status_at = 0.0  # when watch_room last read it (a look of a filling room took 100-136 s, 16 Nov)
        self.probing = False  # a speaker probe is running (at the link, or while joining): never two at once
        self.in_streak = 0
        self.in_since: float | None = None  # the first of this run of "in" reads (unread rounds do not break it)
        self.room_reads: dict[str, int] = {}  # reads of the room while not in it, counted for one line every 10 minutes
        self.room_reads_at = 0.0
        self.walk_seconds = 0.0
        self.joined_at = 0.0
        self.out_since: float | None = None
        self.unknown_since: float | None = None
        self.first_closed_at: float | None = None
        self.close_dua_sent = False      # the platform has the dua for the closed room (never before it says so)
        self.close_generation = 0        # the generation the closing was seen in
        self.close_dua_tries = 0
        self.close_dua_next = 0.0        # no try before this
        self.close_dua_first = 0.0       # when the first try was made
        self.close_dua_given_up = False
        self.dua_status = 0              # the platform's last answer to the dua
        # The room's speaker: True on, False muted, None not readable.
        self.speaker_state: bool | None = None
        self.speaker_due = 0.0
        self.speaker_fixed_at = 0.0
        self.speaker_tries = 0      # unconfirmed presses in a row
        self.speaker_was_on = False  # seen on during this join (an "off" after it is most likely the room closing)
        self.speaker_off_at: float | None = None
        self.rejoined_at = 0.0
        self.proof_left_at = 0.0    # when a room not shown to be open was last left to join it again (_prove_room)
        self.proof_leaving = False  # that leave is being made now (a walk and a press, seconds): nothing starts meanwhile
        self.unproven_said = 0.0    # the join (joined_at) whose held start has been said in the log
        self.reconnecting_since: float | None = None  # Paltalk's own "Reconnecting" dialog
        self.reconnect_read_at = 0.0  # when the dialog itself was last read (not paltalk_ui's hold of it)
        self.paltalk_restarted_at = 0.0
        self.voice_since: float | None = None
        self.cues_done: set[str] = set()
        self.ameens: list[tuple[float, str]] = []
        self.dua_shown = False
        self.dua_shown_at = 0.0
        self.dua_source = ""        # what showed the Dua card: aameen, silence, chant, a host, the room closing
        self.dua_undone = 0         # Dua cards taken back this session because the Bayan went on
        self.silent_end_sent = False
        self.stage_seen: str | None = None  # the stage as last seen, and since when (the Shajra's chant is timed from it)
        self.stage_before: str | None = None  # the stage seen before it, and for how long (the chant rule needs the Shajra after Masjid-e-Nabawi)
        self.stage_before_for = 0.0
        self.ameens_after_card = 0  # members' aameen since the Dua card: they answer a real dua, which is never taken back
        self.stage_seen_at = 0.0
        self.session_tahajjud = tahajjud_hours()
        self.session_id: str | None = None  # the platform's live session, sent with every cue and dua
        self.picker_phase_at: dict[str, float] = {}  # phase -> when the picker last gave it
        self.health_at = 0.0
        self.prompt_checked_at = 0.0
        # A refused token, a dua the platform never took: shown as the
        # problem until a write to the platform succeeds again.
        self.platform_problem: str | None = None
        # Cues the platform has not acknowledged (cue id -> the cue), on disk
        # too, so a restart can send them again; `sending` are those being
        # tried right now.
        self.pending: dict[str, dict] = self._load_pending()
        self.sending: set[str] = set()
        self.pending_replayed = False
        self.dua_task: asyncio.Task | None = None  # the "dua" cue on its way to the platform
        # PUBLISH_AUDIO=0: tests in other rooms never reach listeners.
        self.publish_audio = cfg.get("PUBLISH_AUDIO", "1") != "0"
        try:
            self.dua_at = float(DUA_FILE.read_text().strip())
        except (OSError, ValueError):
            self.dua_at = 0.0
        # A restart in a room still open after its dua must not start
        # another Zikr; a dua older than two hours belongs to an earlier one.
        self.dua_given = time.time() - self.dua_at < 7200
        self.platform_live = False  # a Zikr this relay started on the platform
        outputs = [cfg.get("YOUTUBE_URL", ""), cfg.get("FACEBOOK_URL", "")]
        self.programme = Programme(outputs, HERE / "daily_zikr_frame.png") if any(outputs) else None
        # YouTube's broadcast for each session, made and ended through its API
        # (youtube_live.py) when the OAuth files are beside the relay.
        self.youtube: YouTube | None = None
        if cfg.get("YOUTUBE_URL"):
            candidate = YouTube(cfg["YOUTUBE_URL"].rstrip("/").rsplit("/", 1)[-1],
                                cfg.get("YOUTUBE_TITLE", "Online Zikr with Sheikh-ul-Mukarram Hazrat Ameer Abdul Qadeer Awan MZA"),
                                cfg.get("YOUTUBE_PRIVACY", "public"), cfg.get("YOUTUBE_DESCRIPTION", ""))
            self.youtube = candidate if candidate.configured else None
        self.youtube_for: str | None = None  # the platform session the broadcast was made for
        self.youtube_life = "-"
        self.youtube_checked_at = 0.0
        self.youtube_warned_at = 0.0
        self.youtube_remade = 0
        self.was_in_session = False  # this relay was in the room while the platform's Zikr was live
        # Each live session's room sound, 16 kHz mono, for tuning the picker
        # on real sessions (the Tasbihat were never recognised).
        self.recorder = SessionRecorder(HERE / "recordings") if cfg.get("RECORD_SESSIONS", "1") != "0" else None
        platform = cfg.get("PLATFORM_URL", "https://darul-irfan-platform.wajidmahmoodali1984-e23.workers.dev")
        self.platform = platform
        self.halqah = cfg.get("HALQAH_ID", "our-sheikh")
        # Paltalk's camera: the "Darul Irfan Stage" virtual camera shows the
        # same stage picture YouTube gets (paltalk_camera.py).
        self.camera = None
        if cfg.get("PALTALK_CAMERA", "0") == "1":  # not proven yet: other members got no picture
            from paltalk_camera import PaltalkCamera
            self.camera = PaltalkCamera()
        self.picture = StagePicture(cfg.get("BROADCAST_PAGE", f"https://oursheikh.wajidali.us/broadcast?halqah={self.halqah}"),
                                    platform, self.halqah, HERE / "stage.png")
        self.programme_live = False  # the stream was on at the last look
        self.picture_stage: str | None = None  # the stage the stream's picture follows, and since when
        self.picture_since = 0.0
        self.picture_shown: bytes | None = None  # the ready picture on the stream now
        token = cfg.get("PLATFORM_CUE_TOKEN", "")
        # PLATFORM_TEST=1 (simulations): the platform's Test Zikr - admins
        # only, no notifications.
        self.platform_cues = PlatformCues(platform, self.halqah, token, test=cfg.get("PLATFORM_TEST") == "1") if token else None
        # Who leads the Zikr (leader.py): read from the hosts' typed stage
        # lines, told to the platform, and laid as a heading on the stream's
        # picture. With no name read, none is shown.
        self.leader: str | None = None           # "sheikh", "ghazi-faiz" or "haleem"
        self.leader_at = 0.0                     # when a host's line last said so
        self.leader_session: str | None = None   # the platform's session the name is held for
        self.leader_posted: tuple | None = None  # (leader, session) as the platform last took it
        self.leader_retry_at = 0.0               # the platform is not told again before this
        self.leader_posting = False              # a try is on its way
        self.leader_said: set[str] = set()       # its troubles, each logged once
        self.leader_accounts = accounts_from(cfg.get("LEADER_ACCOUNTS"))
        self.leader_strips = Strips(HERE / "leader", lambda message: log(message))
        # Where the Zikr comes from, in a box at the foot of the stream's
        # picture (owner, 10 December 2026): the Paltalk room, or the app.
        self.source_strips = Strips(HERE / "source", lambda message: log(message), keys=SOURCE_KEYS, what="source", noun="box")
        self.stream_raw: bytes | None = None     # the stage picture last given to the stream, as it came...
        self.stream_mark: tuple | None = None    # ...and (leader's heading, "live from" box) it went out under (Strips.mark)
        # The audio picker names the stage from the room's sound; typed cues
        # are its backup (owner, 2026-11-06).
        self.platform_is_live = False
        self.ended_in_room_at = 0.0  # the platform ended its session while the room stayed open
        self.last_end_at = 0.0          # when this relay last saw a Zikr end (its dua taken, or the platform not live)
        self.live_seen_at = 0.0         # when this relay saw the platform's Zikr go live (0: not since its start)
        self.zikr_lasted = 0.0          # how long the last Zikr this relay saw from its start to its end ran
        self.platform_last_ended = 0.0  # ...and when the platform says it last ended one (lastEnded; kept over restarts)
        self.reopen_said = 0.0          # the join the reopening's hold was logged for
        self.quiet_ended = False        # the last session was ended for an hour without sound: a new one needs sound only
        self.typed_cue_at = 0.0         # when a host's typed stage was last taken from the chat (_deaf_join)
        self.devices_changed_at = 0.0   # when the audio devices last changed under the relay (open_devices)
        self.devices_rejoined = 0.0     # the change the room was joined again for (_devices_deaf: once each)
        self.platform_stage: str | None = None
        self.stage_set_at = 0.0     # when this relay last set the stage itself
        self.heard_at: dict[str, float] = {}  # stage -> when the picker gave it
        self.loop: asyncio.AbstractEventLoop | None = None
        self.picker = None
        # 20 ms blocks on their way to the follower. A second of them while it
        # ran in this process (the oldest block went when it fell behind: 170
        # blocks in the four minutes before the 1st Latifa on 4 December, and
        # the opening with them); a minute now that it has its own process,
        # which takes them as they come - sound late is read late, in order.
        self.picker_audio: queue.Queue = queue.Queue(maxsize=50)
        self.picker_drops = 0
        self.picker_drops_logged = 0
        self.picker_drops_logged_at = 0.0
        if self.platform_cues and cfg.get("AUDIO_PICKER", "1") != "0":
            # PICKER_VERSION=v2 rolls back to the 13 November picker kept in
            # audio_picker_v2.py (same module names and stage ids); anything
            # else runs the follower (v3, audio_picker.py + stages, opening,
            # evidence, decoder and params/).
            module = "audio_picker_v2" if cfg.get("PICKER_VERSION", "v3").strip().lower() == "v2" else "audio_picker"
            # PICKER_MODEL reads talk before the Zikr and after the Shajra;
            # PICKER_CALL_MODEL checks each call against the call phrases.
            # Four of the server's eight processors: a call check takes 3.6 s there, 5 s with two.
            settings = {"model_name": cfg.get("PICKER_MODEL", "base"), "call_model": cfg.get("PICKER_CALL_MODEL", "small"),
                        "threads": int(cfg.get("PICKER_THREADS", "4"))}
            self.follower_own = follower_switch(cfg) == ""
            if self.follower_own:
                # In a process of its own (follower_process.py): the reading of
                # Paltalk's window in this one cannot hold it or cost it sound.
                from follower_process import FollowerProcess
                self.picker_audio = queue.Queue(maxsize=3000)
                self.picker = FollowerProcess(self._from_picker, lambda: self.platform_stage, module=module,
                                              priority=cfg.get("FOLLOWER_PRIORITY", "same").strip().lower(), **settings)
            else:
                Picker = __import__(module).Picker  # loads its Whisper models when a session begins
                self.picker = Picker(self._from_picker, lambda: self.platform_stage, **settings)
            # PICKER_SHADOW=1: the picker hears and logs what it would post,
            # and posts nothing (a trial alongside the hosts' typed cues).
            self.picker_shadow = cfg.get("PICKER_SHADOW", "0") == "1"
            self.picker.warm_in_background()  # at start-up: a model missing on this machine shows in the log now
            threading.Thread(target=self._feed_picker, daemon=True).start()
        # The session recording has its own queue and thread (10 s deep): it
        # used to be written by the picker's feed thread, after the picker's
        # one-second queue, so a picker that fell behind cut holes in the
        # recording too, and the two could not be told apart.
        self.record_audio: queue.Queue = queue.Queue(maxsize=500)
        self.record_drops = 0
        if self.recorder:
            threading.Thread(target=self._record, name="recorder", daemon=True).start()
        # The health line's per-minute figures: each is the change since the
        # last line (psutil.cpu_percent() was shared with report() and only
        # covered its last three seconds).
        self.cpu_prev = psutil.cpu_times()
        self.proc_prev: dict[int, tuple[float, float]] = {}  # pid -> (processor seconds used, when read)
        self.proc_read_at = 0.0
        self.health_prev: dict[str, float] = {}
        # lost=: capture.lost_seconds() wobbles by 0.1 s, and each dip used to
        # print the whole total as the minute's loss (14 November: "8.0 s lost
        # at 10:31" never happened). Only a rise over its highest reading
        # counts; the total is this session's own.
        self.lost_capture = None    # the capture the mark belongs to (a reopened one counts from zero)
        self.lost_high = 0.0        # its highest lost_seconds() so far
        self.lost_session = 0.0     # rises counted since the session began
        self.walks_prev: dict = {}  # paltalk_ui.walks at the last health line
        self.health_failed_at = 0.0
        self.closed_dua_at = 0.0    # when the platform took the closed room's dua (YouTube then ends at "not live")
        self.round_seconds = 0.0  # the last watch_room round, start to end (the walk is only part of it)
        self.round_max = 0.0      # the longest since the last health line
        self.loop_lag_max = 0.0   # the event loop's longest late wake-up since the last health line
        # Ready stage pictures drawn between sessions, never at their start.
        if self.programme and hasattr(self.picture, "schedule"):
            self.picture.schedule(lambda: self.platform_is_live or self.programme_live)

    # MARK: - Worker

    @property
    def has_lease(self) -> bool:
        """Whether this relay may act now: the Worker granted the lease and,
        by the Worker's own deadline, it has not run out."""
        return self.lease and time.monotonic() < self.lease_deadline

    @property
    def carrying(self) -> bool:
        """Whether the room's sound, the encoder and YouTube keep going: the
        lease is held, or it lapsed only because the Worker has not answered
        for less than LEASE_GRACE. Lost to another relay, or past the grace,
        _lease_lost clears `lease` and this is False at once."""
        return self.lease and time.monotonic() < self.lease_deadline + LEASE_GRACE

    async def keep_lease(self) -> None:
        """The Worker's lease (20 s) says which relay acts, and the Worker's
        clock says how long it lasts: a failed call extends nothing. Past
        the deadline (less a margin) has_lease is False and new cues wait;
        the sound and YouTube carry on through LEASE_GRACE of no answer."""
        while True:
            answered = await self._lease_round()
            # Quick retries only while there is a lease to save: a standby
            # relay, or one whose lease has gone, asks at the usual pace.
            await asyncio.sleep(LEASE_RETRY if not answered and self.lease else LEASE_EVERY)

    async def _lease_round(self) -> bool:
        """One renewal. True when the Worker answered (granted or not)."""
        answered = False
        try:
            # LEASE_TIMEOUT at most: a call slower than that is a failed round
            # (the deadline from the last good round still decides has_lease),
            # never a hang past the deadline that drops the lease unseen.
            result = await asyncio.wait_for(self.worker.call("POST", "/api/lease", {"relayId": self.id}), LEASE_TIMEOUT)
            answered = True
            if result["granted"]:
                until = float(result.get("until") or 0)
                worker_now = (result.get("state") or {}).get("now")
                # Only the Worker's own clock measures its lease; without it
                # (or with a strange answer) the lease is its usual length.
                left = min((until - float(worker_now)) / 1000, LEASE_FALLBACK) if until and worker_now else LEASE_FALLBACK
                if left <= 0:
                    left = LEASE_FALLBACK
                self.lease_until = until
                self.lease_deadline = time.monotonic() + left - LEASE_MARGIN
                if not self.lease:
                    log("holding the lease")
                elif self.lease_lapsed:
                    log(f"lease renewed after {time.monotonic() - (self.lease_failed_at or time.monotonic()):.0f} s"
                        " without an answer: nothing was stopped, the waiting cues go now")
                self.lease = True
                self.lease_lapsed = False
            elif self.lease:
                # Another relay has it: two relays must never act at once, so
                # everything stops now, grace or not.
                self._lease_lost(f"lease held by {result.get('holder')}")
            self.lease_error = ""
            self.lease_failed_at = None
        except Exception as error:  # noqa: BLE001 - the network; next round
            self.lease_error = str(error) or type(error).__name__
            if self.lease and self.lease_failed_at is None:
                # Once a run of failures, not once a second while it lasts.
                log(f"lease call failed (it holds until its deadline; trying every {LEASE_RETRY:.0f} s): {self.lease_error}")
            self.lease_failed_at = self.lease_failed_at or time.monotonic()
        now = time.monotonic()
        if self.lease and now >= self.lease_deadline + LEASE_GRACE:
            self._lease_lost(f"lease expired: the Worker has not answered for {LEASE_GRACE:.0f} s past its deadline"
                             f" ({self.lease_error or 'no answer'})")
        elif self.lease and now >= self.lease_deadline and not self.lease_lapsed:
            self.lease_lapsed = True
            log(f"lease lapsed: no answer from the Worker ({self.lease_error or 'no answer'}); the room's sound, the encoder"
                f" and YouTube carry on for {LEASE_GRACE:.0f} s, new cues wait for the lease")
        return answered

    def _lease_lost(self, why: str) -> None:
        log(f"standby: {why}")
        self.lease = False
        self.lease_lapsed = False
        self.generation += 1

    # MARK: - Cues the platform has not acknowledged yet

    def _load_pending(self) -> dict[str, dict]:
        try:
            cues = json.loads(PENDING_FILE.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            return {}
        if not isinstance(cues, dict):
            return {}
        now = time.time()
        return {i: c for i, c in cues.items() if isinstance(c, dict) and now - c.get("created_at", 0) <= PENDING_FOR}

    def _save_pending(self) -> None:
        """pending_cues.json, whole or not at all: written beside it and then
        put in its place, so a crash mid-write cannot leave half a file."""
        now = time.time()
        self.pending = {i: c for i, c in self.pending.items() if now - c["created_at"] <= PENDING_FOR}
        tmp = PENDING_FILE.with_suffix(".json.tmp")
        try:
            if not self.pending:
                PENDING_FILE.unlink(missing_ok=True)
                return
            tmp.write_text(json.dumps(self.pending), encoding="utf-8")
            os.replace(tmp, PENDING_FILE)
        except OSError as error:
            log(f"pending cues not saved: {error}")

    def _remember_cue(self, cue_id: str, stage: str, text: str, created_at: float, generation: int) -> None:
        self.pending[cue_id] = {"cue_id": cue_id, "stage": stage, "text": text, "created_at": created_at, "generation": generation}
        self._save_pending()

    def _forget_cue(self, cue_id: str) -> None:
        if self.pending.pop(cue_id, None) is not None:
            self._save_pending()

    def _forget_stage(self, stage: str) -> None:
        """The platform has a cue for `stage` now: older ones for it that it
        never took are moot (sent after a restart, they would double it)."""
        for cue_id, cue in list(self.pending.items()):
            if cue["stage"] == stage and cue_id not in self.sending:
                self._forget_cue(cue_id)

    def _being_sent(self, stage: str) -> bool:
        """Whether a cue for `stage` is being tried right now."""
        return any(cue["stage"] == stage for cue_id, cue in list(self.pending.items()) if cue_id in self.sending)

    def _replay_pending(self) -> None:
        """Cues the last run never got acknowledged: sent again, with their
        ids (the platform dedups), under this run's generation, once the
        platform is live and this relay holds the lease and is in the room.
        Older than PENDING_FOR they are dropped: the Zikr has moved on."""
        self.pending_replayed = True
        now = time.time()
        for cue_id, cue in list(self.pending.items()):
            if cue_id in self.sending:
                continue  # this run is already trying it
            if now - cue["created_at"] > PENDING_FOR:
                self._forget_cue(cue_id)
                continue
            log(f"cue {cue['stage']} from before the restart: sending it again")
            asyncio.ensure_future(self._replay_one(cue_id, cue))

    async def _replay_one(self, cue_id: str, cue: dict) -> None:
        # A stage the Zikr has passed, or a dua before the last Muraqaba,
        # would move the apps backwards and notify everyone again: dropped.
        stage, current = cue["stage"], self.platform_stage
        behind = (stage in ORDER and current in ORDER and not ahead(stage, current))             or (stage == "dua" and current not in DUA_AFTER)
        if behind:
            log(f"cue {stage} from before the restart: the Zikr has moved on ({current}); dropped")
            self._forget_cue(cue_id)
            return
        ok = await self._send_cue(cue["stage"], cue["text"], self.generation, cue_id, cue["created_at"])
        if ok and cue["stage"] == "dua":
            self.dua_shown = True

    def _stale(self, generation: int) -> str | None:
        """Why work made at `generation` must not reach the platform now, or
        None: it is still this generation, and the relay holds the lease and
        is in the room."""
        if generation != self.generation:
            return f"generation {generation} is over ({self.generation} now)"
        if not self.has_lease:
            return "no lease"
        if not self.joined:
            return "not in the room"
        return None

    def _token_refused(self, what: str) -> None:
        """401/403: the platform refuses the relay's token. Said once; shown
        as the problem until a write to the platform succeeds again."""
        if self.platform_problem != TOKEN_REFUSED:
            log(f"{what}: {TOKEN_REFUSED} (401/403); check PLATFORM_CUE_TOKEN")
        self.platform_problem = self.problem = TOKEN_REFUSED

    def _platform_answered(self) -> None:
        if self.platform_problem:
            log("the platform takes the relay's writes again")
            self.platform_problem = None

    async def follow_state(self) -> None:
        while True:
            try:
                self.state = await self.worker.call("GET", "/api/state")
            except Exception as error:  # noqa: BLE001
                log(f"state read failed: {error}")
            await asyncio.sleep(1)

    async def report(self) -> None:
        while True:
            if self.lease:
                sound_ago = time.time() - self.room_audio.last_sound
                status = {
                    "mode": self.mode,
                    "listenOnly": self.listen_only,
                    "paltalk": await asyncio.to_thread(pt.running),
                    "joined": bool(self.joined),
                    "room": self.joined,
                    "roomStatus": self.room_status,
                    "speaker": {True: "on", False: "off", None: "unknown"}[self.speaker_state],
                    "lastSoundSecondsAgo": None if sound_ago > 1e8 else int(sound_ago),
                    "platformLive": self.platform_is_live,
                    "stage": self.platform_stage,
                    "duaShown": self.dua_shown,
                    "cpu": psutil.cpu_percent(),
                    "micHeld": self.mic_held,
                    "roomPeak": self.room_audio.take_peak(),
                    "appPeak": self.app_audio.take_peak(),
                    "youtube": f"{self.programme.state}/{self.youtube_life}" if self.programme else "not configured",
                    "freeMB": int(psutil.virtual_memory().available / 1_048_576),
                    "problem": self.problem,
                }
                try:
                    await self.worker.call("POST", "/api/relay-status", {"relayId": self.id, "status": status})
                except Exception:  # noqa: BLE001
                    pass
            await asyncio.sleep(3)

    # MARK: - Paltalk room

    async def watch_room(self) -> None:
        """One read of Paltalk per round, and a steady idea of the room.

        6 November: misreads of Paltalk's window were taken for leaving the
        room; the relay reopened a room it was in (each reopen toggled the
        speaker) and, a minute later, sent the dua in the middle of the Zikr.
        Now a read that fails is "unknown" and changes nothing, leaving takes
        LEAVE_AFTER seconds of a clear "no room open", and only Paltalk's own
        "this room is not open" - seen twice, a join attempt apart - is the
        room closing. The room's speaker is read from its icon and switched
        on only when it is seen off, and kept only when seen on after."""
        while True:
            round_began = time.monotonic()
            problem = await asyncio.to_thread(pt.ensure_running)
            view = await asyncio.to_thread(pt.look) if not problem else None
            now = time.time()
            if view is not None:
                self.walk_seconds = view.seconds
            if view is not None and view.ok:
                await asyncio.to_thread(pt.close_popups_in, view)
            if view is None:
                status, detail = "unknown", problem or "Paltalk is not running"
            else:
                status, detail = await asyncio.to_thread(pt.room_status, view, self.markers, self.room)
            if status == "in" and not self.joined and self.in_streak == 0:
                # The room's first "in": read it again in half a second rather
                # than a whole round later (rounds took 3-76 s; 32-58 s went
                # from the room opening to its sound). Two reads in a row are
                # still needed - a closed room flashes "in" once.
                await asyncio.sleep(0.5)
                again = await asyncio.to_thread(pt.look)
                if again is not None and again.ok:
                    second = await asyncio.to_thread(pt.room_status, again, self.markers, self.room)
                else:
                    second = ("unknown", getattr(again, "error", "") or "window not read")
                if second[0] == "in":
                    self.in_streak = 1  # the first read; the line below makes it two
                    view = again
                status, detail = second
            self._log_room(status, detail, now)
            self._say_window(now)
            self.room_status = status
            self.room_status_at = time.time()
            if detail.startswith("Paltalk is reconnecting"):
                # Paltalk lost its servers: nothing can be read or heard until
                # it is back. Its own retry usually takes seconds; stuck for
                # RECONNECT_RESTART it is started over (auto-login is on), at
                # most once in PALTALK_RESTART_EVERY and never under Remote
                # Desktop, where someone may be signing in - and only with the
                # dialog itself read in the last RECONNECT_SEEN s (paltalk_ui
                # holds "reconnecting" between its reads, which may outlast it).
                self.reconnecting_since = self.reconnecting_since or now
                if detail == getattr(pt, "RECONNECTING", detail):
                    self.reconnect_read_at = now
                problem = problem or "Paltalk is reconnecting to its servers"
                if (now - self.reconnecting_since > RECONNECT_RESTART and now - self.reconnect_read_at <= RECONNECT_SEEN
                        and now - self.paltalk_restarted_at > PALTALK_RESTART_EVERY
                        and not pt.remote_desktop_connected()):
                    self.paltalk_restarted_at = now
                    self.reconnecting_since = None
                    log(f"Paltalk stuck reconnecting for {RECONNECT_RESTART / 60:.0f} min: starting it over")
                    await asyncio.to_thread(pt.restart)
                    if self.joined:
                        self._left("Paltalk restarted")
            else:
                self.reconnecting_since = None

            self.in_streak = self.in_streak + 1 if status == "in" else 0
            if status == "in":
                self.in_since = self.in_since or now
            elif status in ("out", "closed"):
                self.in_since = None
            if status == "in":
                self.out_since = self.unknown_since = None
                # Two reads in a row: joining a closed room shows the room for
                # a moment before Paltalk's "not open" (6 November 12:52).
                if not self.joined and self.in_streak >= 2:
                    self.first_closed_at = None
                    self._forget_close()
                    self._entered(detail, view)
            elif status == "bounced":
                self.unknown_since = None
                if self.bounced_at is None:
                    self.bounced_at = self.last_join_try = now  # the first look again BOUNCED_RETRY on
                    log(f"[room] BOUNCED: {detail}; the room's link once in {BOUNCED_RETRY / 60:.0f} min from now on")
                if self.joined:
                    self._left("bounced from the room")
                await self._bounced_end(now)
            elif status == "closed":
                self.unknown_since = None
                if self.bounced_at is not None:
                    # Paltalk's "not open" now, not its bounce notice.
                    log("[room] the bounce notice is gone (Paltalk says the room is not open): joins as before")
                    self.bounced_at = None
                if self.joined:
                    self._left("Paltalk says the room is not open")
                await self._room_closed(now)
                if self.dua_given and (self.close_dua_sent or not (self.platform_is_live or self.platform_live)):
                    # The room has closed after its dua: its next opening is a
                    # new Zikr, started at once (7-8 November: this state was
                    # never cleared, and every session started 17-31 minutes
                    # late, on sound "after the dua", or on the first cue).
                    log("the room closed after its dua: its next opening is a new Zikr")
                    self._clear_dua()
            elif status == "out":
                self.unknown_since = None
                if self.bounced_at is not None:
                    await self._bounced_end(now)  # the notice's tab closed by hand: still bounced
                if self.joined:
                    self.out_since = self.out_since or now
                    if now - self.out_since >= LEAVE_AFTER:
                        self._left(f"no room open for {LEAVE_AFTER:.0f} s")
            else:
                self.unknown_since = self.unknown_since or now
                if now - self.unknown_since > 120:
                    problem = problem or f"cannot read Paltalk's window for 2 minutes ({detail})"
                if detail.startswith("the room's tab is open") and now - self.unknown_since > 30 \
                        and now - self.last_join_try > 120 and self.has_lease:
                    # Joined, but another page is in front: bring the room back.
                    self.last_join_try = now
                    await asyncio.to_thread(pt.try_join, self.room, self.cfg.get("PALTALK_ROOM_LINK") or None)

            if not self.joined and not problem:
                # The room's tab open from a recent link, not "in" twice yet:
                # its speaker switched on now, not after the two walks.
                await self._speaker_while_joining(now, status)
            if not self.joined and status in ("out", "closed", "bounced") and not problem:
                if view is not None and pt.signed_in_view(view):
                    self.not_ready_since = None
                    if now - self.prompt_checked_at > 30:  # its own walk: not every round
                        self.prompt_checked_at = now
                        await asyncio.to_thread(pt.dismiss_prompt)
                    # Every JOIN_FAST s when the room may open: the Tahajjud room
                    # opens a minute or two before the Zikr (8 November: joined
                    # 2 minutes in, the opening missed). Every JOIN_SLOW s
                    # otherwise: each try opens and closes a tab in Paltalk.
                    wait = self._join_wait(now)
                    if self.has_lease and self.room and now - self.last_join_try > wait:
                        self.last_join_try = now
                        self.join_tries += 1
                        if status == "bounced":
                            # The notice's tab closed first: the link then opens
                            # the room afresh, or the notice again.
                            if await asyncio.to_thread(pt.leave_room, view, self.room):
                                await asyncio.sleep(2)
                        await asyncio.to_thread(pt.try_join, self.room, self.cfg.get("PALTALK_ROOM_LINK") or None)
                        await self._speaker_at_join()
                else:
                    # Stuck on the loading or sign-in screen: say so, and
                    # after ten minutes start Paltalk over once - never while
                    # someone is on Remote Desktop, who may be signing in.
                    self.not_ready_since = self.not_ready_since or now
                    problem = "Paltalk is not signed in"
                    if await asyncio.to_thread(pt.login_form):
                        # Signed out: a restart cannot sign in again (and each
                        # one risks Paltalk hanging on its splash). Someone
                        # must sign in on the server; say so, leave it alone.
                        problem = "Paltalk is signed out: sign in as the relay account on the server"
                        self.not_ready_since = now
                    elif pt.remote_desktop_connected():
                        self.not_ready_since = now
                    elif now - self.not_ready_since > 600:
                        await asyncio.to_thread(pt.restart)
                        self.not_ready_since = now

            # Sound in the room: what starts a Zikr, and the health line.
            if self.joined and now - self.room_audio.last_sound < 3:
                self.voice_since = self.voice_since or now
            else:
                self.voice_since = None

            if status in ("out", "unknown") and self.close_dua_tries and self.first_closed_at is not None:
                # A dua the platform did not take is tried again, whatever
                # Paltalk shows meanwhile.
                await self._room_closed(now)

            if self.joined and view is not None and view.ok:
                if now >= self.speaker_due:
                    await self._check_speaker(view)
                if not self.video_hidden:
                    # The join's own read may have been a walk in parts that
                    # did not reach the button: looked for again each round.
                    await asyncio.to_thread(self._hide_video, view)
                if self.carrying:  # a lapsed lease: typed cues are read and wait for it in _post_cue
                    await self._read_chat(view)
            if self.joined and self.speaker_tries >= SPEAKER_TRIES and self.speaker_state is not True:
                problem = problem or "the room's speaker could not be switched on (Paltalk may not have drawn the room)"
            fresh = time.time()  # this round's `now` may be a minute old (the look, the speaker's press)
            if self._devices_deaf(fresh):
                await self._rejoin_for_devices(fresh)
            elif self.speaker_tries and self._unproven(fresh):
                # Here only, after this round's look at the speaker: a press
                # still being watched is never cut short by the leave.
                await self._prove_room(fresh)
            elif self.joined and self.speaker_state is not True and (self.speaker_tries >= SPEAKER_TRIES or self._unheard(now)):
                await self._recover_room(now)
            elif self._deaf_join(now):
                await self._recover_room(now, deaf=True)
            # The session's end (_session_end) is watch_session's alone, once
            # a second: this round's `now` can be a minute old by here, and a
            # cue sent from it would hold up the room, chat and speaker.
            await self._track_on_air()
            self._recording_watch()
            if self.bounced_at is not None and not self.joined:
                problem = problem or (f"the relay's account was bounced from the room at {_clock(self.bounced_at)}:"
                                      " only a room admin can lift it")
            self.problem = problem or self.platform_problem
            self.round_seconds = time.monotonic() - round_began
            self.round_max = max(self.round_max, self.round_seconds)
            self._health(now)
            await asyncio.sleep(2)

    def _entered(self, detail: str, view) -> None:  # noqa: ANN001
        log(f"in the room: {detail}")
        if self.bounced_at is not None:
            log(f"[room] back in the room: the bounce read at {_clock(self.bounced_at)} is over")
            self.bounced_at = None
        self.joined = detail
        self.joined_at = time.time()
        live = bool(self.platform_is_live or self.platform_live)
        if live:
            # Back in the room of a Zikr already live (a relay or Paltalk
            # restart): it is this room's session, its end is ours to send.
            self.was_in_session = True
        if self.recorder:
            # Recorded from the join, with the PREROLL s heard before it
            # (the speaker may have come on at the link, a slow walk before
            # this); kept only if a Zikr is live while it runs.
            self.recorder.start(session=live)
        # One picker session per join, unless the speaker came on at this
        # join's link and the picker has listened since (_speaker_at_join).
        self._picker_join("in the room")
        self.join_tries = 0
        self.out_since = None
        if not self.platform_is_live:
            # Sound lost while out of the room, with no health line written
            # then, is not the first line's "minute". With a Zikr live the
            # lines went on while out (_health's own condition): what was
            # lost since the last one is the next line's (it printed
            # lost=0.0s while the total rose).
            self._lost_step()
        # Its first read keeps the newest host cue on screen (_read_chat).
        self.chat = pt.MessageFollower()
        self.chat_shadow = pt.MessageFollower()
        pt.forget_chat()  # the chat's own container is found again from this join's first whole read
        self.backlog_cue = None
        # Paltalk joins rooms muted: look this very round (an icon not drawn
        # yet is looked at again 2 s later, in _check_speaker).
        self.speaker_due = 0.0
        self.speaker_state = None
        self.speaker_tries = 0
        self.speaker_was_on = False
        self.speaker_off_at = None
        self.unmute_hold = None  # in the room: a count held from the join tries before is moot
        self.video_hidden, self.video_tries = False, 0
        self._hide_video(view)

    def _hide_video(self, view) -> None:  # noqa: ANN001
        """"Hide Video Area", once per join: the relay needs only the sound
        and the chat, and the server's processors are shared with ffmpeg and
        the picker. Pressed at the join (as before) and, if the button was not
        in that read (a walk in parts can miss it), on a later round's read -
        at most VIDEO_TRIES presses that fail, so a press that did go through
        is not undone by another."""
        if self.video_hidden or self.video_tries >= VIDEO_TRIES or view is None or not getattr(view, "ok", True):
            return
        first = getattr(view, "first", None)
        hide = first(name="Hide Video Area", kind="Button") if first is not None else None
        if hide is None:
            return
        self.video_tries += 1
        try:
            hide.invoke()
        except Exception:  # noqa: BLE001 - the next round looks again
            return
        self.video_hidden = True
        log("video area hidden" + (f" (try {self.video_tries})" if self.video_tries > 1 else ""))

    def _log_room(self, status: str, detail: str, now: float) -> None:
        """The room's status in the log only when it changes between in,
        not in (closed or out) and unread: a closed room reads "closed" and
        "out" in turn, and each was a line (18,200 lines in 5 days). While
        not in, a count every ROOM_COUNT_EVERY seconds instead."""
        def kind(value: str) -> str:
            return value if value in ("in", "unknown", "") else "not in"  # "": the first read is always said

        if kind(status) != kind(self.room_status):
            log(f"[room] {status}: {detail}")
        if status == "in" or self.joined:
            self.room_reads, self.room_reads_at = {}, now
            self.unmute_seen = {}
            return
        self.room_reads[status] = self.room_reads.get(status, 0) + 1
        if not self.room_reads_at:
            self.room_reads_at = now
        elif now - self.room_reads_at >= ROOM_COUNT_EVERY:
            reads = ", ".join(f"{n} {s}" for s, n in sorted(self.room_reads.items()))
            probes = ", ".join(f"{n} {what}" for what, n in sorted(self.unmute_seen.items()))
            wait = self._join_wait(now)
            pace = ("none now: outside the join windows, or this window's Zikr is over" if wait == float("inf")
                    else f"every {wait:.0f} s now")
            log(f"[room] not in the room for the last {ROOM_COUNT_EVERY / 60:.0f} min: {reads}; {self.join_tries} join tries so far"
                f" ({pace}){f'; the speaker at the join tries: {probes}' if probes else ''}")
            self.room_reads, self.room_reads_at = {}, now
            self.unmute_seen = {}

    def _saw_live_change(self, live: bool, now: float) -> None:
        """The platform's Zikr went live (its start, as this relay saw it) or
        ended (how long it ran: only from a start this relay saw)."""
        if live:
            self.live_seen_at = now
        elif self.live_seen_at:
            self.zikr_lasted = now - self.live_seen_at
            self.live_seen_at = 0.0

    def _window_zikr_over(self, window, now: float) -> bool:  # noqa: ANN001
        """This window's Zikr is over: one of ZIKR_DONE_AFTER s or more,
        seen from its start, ended in the window REOPEN_GRACE s ago or more,
        and the relay is not in the room nor a Zikr live. A relay restarted
        since knows no length, and tries on until the window closes."""
        return bool(window and window[0] != "any hour" and not self.joined
                    and not (self.platform_is_live or self.platform_live)
                    and self.last_end_at >= window[1] and self.zikr_lasted >= ZIKR_DONE_AFTER
                    and now - self.last_end_at >= REOPEN_GRACE)

    def _say_window(self, now: float) -> None:
        """Each opening and closing of a join window, and the end of its
        tries when its Zikr is over, once each, in the log."""
        window = join_window(now)
        over = self._window_zikr_over(window, now)
        key = (window[0], window[1], over) if window else "none"
        if key == self.window_said:
            return
        self.window_said = key

        def at(t: float) -> str:
            return time.strftime("%a %H:%M", time.localtime(t))

        if window and over:
            name, start, _, why = join_windows.next_window(now)
            log(f"[room] the {window[0]} Zikr is over (it ran {self.zikr_lasted / 60:.0f} min, ended {at(self.last_end_at)},"
                f" the room not back since): no join tries until the {name} window at {at(start)} ({why})")
        elif window:
            until = "" if window[2] == float("inf") else f" until {at(window[2])}"
            log(f"[room] join window: {window[0]}{until} ({window[3]})")
        else:
            name, start, _, why = join_windows.next_window(now)
            log(f"[room] no join window: no join tries until the {name} window at {at(start)} ({why});"
                " a Zikr live still brings them")

    def _join_wait(self, now: float) -> float:
        """Seconds between tries of the room's link: JOIN_FAST inside a
        session window, while a Zikr is live, or within 10 minutes of leaving
        the room (a drop mid-Zikr, or a Daily that runs past its window);
        JOIN_MID in the Pakistan-time margins; JOIN_SLOW otherwise. Bounced
        from the room: BOUNCED_RETRY, whatever else holds. And none at all
        (infinity) outside the session windows (join_window) with no Zikr
        live: owner, 10 December - not at other times, even with the room open."""
        window = join_window(now)
        if not (self.platform_is_live or self.platform_live) and (window is None or self._window_zikr_over(window, now)):
            return float("inf")
        if self.bounced_at is not None:
            return BOUNCED_RETRY
        if (in_session_window(now) or self.platform_is_live or self.platform_live
                or (self.left_room_at is not None and now - self.left_room_at < 600)):
            return JOIN_FAST
        return JOIN_MID if in_pakistan_margin(now) else JOIN_SLOW

    def _unheard(self, now: float) -> bool:
        """A live Zikr's room that has been silent for a minute: with its
        speaker not on, listeners hear nothing, and a rejoin is the cure
        (T09 18:23-18:30: seven silent minutes until a manual restart)."""
        if not (self.platform_is_live or self.platform_live) or now - self.room_audio.last_sound < 60:
            return False
        # The Tahajjud's Muraqabat are minutes of silence: only a speaker seen
        # off, one pressed without success, or a room never heard since the
        # join says the silence is the relay's, not the room's.
        return (self.speaker_state is False or self.speaker_tries > 0
                or self.room_audio.last_sound < self.joined_at)

    def _deaf_join(self, now: float) -> bool:
        """A live Zikr's room joined with its speaker reading on, a host's
        typed stage taken since the join, and not one sound heard since it:
        the silence is the relay's. 9 December: the room was opened again at
        12:18 (New York) and joined, its icon on; Paltalk sent digital zero
        from then on, 7 h 25 min, through the whole Tahajjud and Haleem9's 14
        typed stages - every screen and YouTube carried silence, and the
        rejoin (_recover_room) was only for a speaker that reads off. In 68
        sessions (9 Nov - 9 Dec, 722 typed stages in a live room) this was
        seen only on 10-13 November and 9 December: Tahajjuds led aloud for
        20 minutes or more that the relay did not hear.
        A typed stage is the Zikr being led; a quiet room without one (an
        early opening, a Muraqaba after sound) is left alone. A second of
        sound at the join or at a press of the speaker may be Paltalk's own
        chime, not the room's (JOIN_CHIME)."""
        heard_from = max(self.joined_at, self.speaker_fixed_at) + JOIN_CHIME
        return (bool(self.joined) and (self.platform_is_live or self.platform_live)
                and self.typed_cue_at > self.joined_at
                and self.room_audio.last_sound < heard_from
                and now - self.joined_at >= REJOIN_QUIET)

    def _devices_deaf(self, now: float) -> bool:
        """The audio devices changed while the relay was in the room, and
        Paltalk has sent nothing but digital zero since (DEVICES_QUIET):
        its sound stopped with the change, and only a new join brings it
        back (12 December). Once for each change. Not in the 20 minutes
        after a Zikr ended in this room: nothing is broadcast then, and a
        leave would turn the open room's "20 minutes and some sound"
        (_track_on_air) into the "some sound" of a room come into again -
        the goodbyes after the end would start a new Zikr. Still deaf when
        the 20 minutes are over, it is joined again then."""
        changed = self.devices_changed_at
        if not (self.platform_is_live or self.platform_live):
            ended = max(self.ended_in_room_at, self.dua_at if self.dua_given else 0.0)
            if ended and now - ended < 1200:
                return False
        return (bool(self.joined) and changed > self.joined_at and changed != self.devices_rejoined
                and now - changed >= DEVICES_QUIET
                and getattr(self.room_audio, "last_nonzero", 0.0) < changed + DEVICES_SETTLE)

    async def _rejoin_for_devices(self, now: float) -> None:
        """Leaves the room to join it again (_devices_deaf). Not counted as
        the speaker's rejoin (rejoined_at): that one is still owed if this
        join's speaker cannot be switched on."""
        changed = self.devices_rejoined = self.devices_changed_at
        left = await asyncio.to_thread(lambda: pt.leave_room(pt.look(), self.room))
        log(f"[audio] the audio devices changed at {_clock(changed)} and Paltalk has sent only digital zero in the "
            f"{now - changed:.0f} s since: rejoining the room ({'left it' if left else 'could not find its close button'})"
            " - a session moved to or from Remote Desktop stops its sound until the room is joined again")
        if left:
            self._left("rejoining: Paltalk's sound stopped when the audio devices changed")
            self.last_join_try = now - 60  # join on the next round

    def _open_room(self, now: float) -> tuple[str, bool]:
        """Why the open room's Zikr may start now ("" for not yet), and
        whether that is on the last rule alone: no sound in the room and its
        speaker never confirmed on, only ROOM_OPEN_UNCONFIRMED s in it."""
        # Joined after two reads half a second apart, but a closed room shows
        # itself for 2-26 s before Paltalk's "not open": the start (a notice
        # to every member) waits until the room has stayed in, or is heard.
        since = self.in_since or now
        steady = now - since
        heard_in_it = self.room_audio.last_sound > since
        if heard_in_it and steady >= ROOM_OPEN_HEARD:
            # As before: "and heard" is said only when the sound is what starts it.
            return "the room is open" + ("" if steady >= ROOM_OPEN_STEADY else ", and heard"), False
        if steady >= ROOM_OPEN_STEADY and (self.speaker_state is True or self.speaker_was_on):
            # Confirmed on at some point in this join: one later read that
            # fails (a partial walk) must not hold the start up.
            return "the room is open", False
        if self.in_since and now - self.joined_at >= ROOM_OPEN_UNCONFIRMED:
            # No sound and the speaker never confirmed on (14 November's
            # closed rooms were gone in 27 s): only this long in the room.
            # Counted from the join, not from in_since: one "out" read
            # clears in_since while the relay stays joined (LEAVE_AFTER), and
            # a real, silent room that gave one every 80 s never started. A
            # closed room ends the join ("closed", or LEAVE_AFTER of "out")
            # long before this as a rule, and the read just now must be "in".
            return f"the room is open, its speaker not confirmed on in {ROOM_OPEN_UNCONFIRMED:.0f} s", True
        return "", False

    def _unproven(self, now: float) -> bool:
        """The Zikr's start has come due on the last rule alone (_open_room)
        in a room whose speaker reads off, or was pressed in vain in this
        join: nothing in it says the room is open, and something says it is
        not. 7 December 18:26: a closed room's tab read "in" for 97 s, its
        speaker off and deaf to the probe's press and to the relay's own;
        91 s in, "its speaker not confirmed on in 90 s" started a Tahajjud
        Zikr 37 minutes early (a notice to every member, a public YouTube
        broadcast) - and six seconds later the relay left that room as one
        it could not hear (_recover_room), and Paltalk said "not open". The
        two rules read the same signs two ways. Now the leave goes first
        (_prove_room, once the press has been tried): a closed room's link
        answers "not open", a real room comes back with its speaker on (as
        in every real opening: 2-8 s after its link) and starts as an open
        room does. Once in REJOIN_EVERY, and for at most as long again as
        ROOM_OPEN_UNCONFIRMED: after either the start is as it was, so a real
        room that stays deaf is still started. A speaker that cannot be read
        and was never pressed is no sign against the room: as before."""
        if not (self.joined and self.has_lease and self.platform_cues) or self.mode == "app":
            return False
        if self.platform_is_live or self.platform_live or self.ended_in_room_at or self.dua_given or self._reopened_soon():
            return False  # nothing would start on the opening alone: no leaving to prove it
        if self.speaker_state is not False and not self.speaker_tries:
            return False
        if not self._open_room(now)[1]:
            return False
        return now - self.proof_left_at >= REJOIN_EVERY and now - self.joined_at < 2 * ROOM_OPEN_UNCONFIRMED

    async def _prove_room(self, now: float) -> None:
        """Leaves a room that has not shown itself open (_unproven) to join
        it again on the next round. A close button not found leaves
        everything as it was: looked for again next round, and the start is
        as before once _unproven's time is up."""
        waited = now - self.joined_at
        # The walk inside the thread too, as in _recover_room. watch_session
        # looks at the start every second meanwhile: nothing starts while the
        # room is being left, though _unproven's time may run out in it.
        self.proof_leaving = True
        try:
            left = await asyncio.to_thread(lambda: pt.leave_room(pt.look(), self.room))
        finally:
            self.proof_leaving = False
        log(f"[room] in for {waited:.0f} s, never heard, and its speaker would not switch on: "
            + ("left, and joined again before a Zikr is started in it" if left
               else "its close button was not found (looked for again next round)"))
        if left:
            self.proof_left_at = now
            self._left("rejoining: never heard, its speaker not switched on")
            self.last_join_try = now - 60  # join on the next round

    def _left(self, why: str) -> None:
        log(f"not in the room ({why})")
        self.joined = None
        self.left_room_at = time.time()
        self.out_since = None
        self.speaker_state = None
        self.generation += 1  # cues heard or typed in the room are over with it
        self.join_serial += 1  # ...and so is this join: the next one listens afresh
        self.backlog_cue = None
        # The speaker last read was this tab's: a rejoin's new tab is muted,
        # and a carried-over "on" kept the backstop from pressing it (review).
        forget = getattr(pt, "forget_speaker", None)
        if forget is not None:
            forget()
        if self.recorder and not (self.platform_is_live or self.platform_live):
            # A recording from the join that never held a Zikr (a closed room
            # read "in" for a few seconds) is deleted; a live Zikr's goes on.
            self.recorder.stop()

    async def _speaker_at_join(self) -> None:
        """Right after a join try while the room may open (_join_wait under
        JOIN_SLOW: the session windows, the Pakistan-time margins the
        sessions drift into over the year, a Zikr live, a recent leave) the
        room's speaker is switched on from a few exact-name queries
        (paltalk_ui.unmute_room), seconds after the room's link rather than
        after two whole walks of a filling room (44-99 s on the Tahajjud
        joins of 10-14 November). It presses only an icon that reads off in
        a room that counts chatters, and presses again unless the icon turns
        green; _check_speaker stays the backstop once in the room. With the
        speaker on, the picker starts this join's session at once
        (_picker_join): what the room says from now on is kept. Off while
        paltalk_ui.unmute_switch() names a switch (unmute-off.flag,
        or PALTALK_UNMUTE=off)."""
        what, took = "", 0.0
        probe = getattr(pt, "unmute_room", None)
        now = self.link_at = time.time()
        # A probe of the last tab still running (watch_joining_speaker): this
        # tab is looked at by the next one, REPROBE_EVERY s on.
        if probe is not None and self._join_wait(now) < JOIN_SLOW and not self.probing and not self._probe_off():
            hold = self.unmute_hold[0] if self.unmute_hold and now - self.unmute_hold[1] < UNMUTE_HOLD else None
            try:
                self.probing = True
                try:
                    what, took = await asyncio.to_thread(probe, self.room, UNMUTE_BUDGET, **self._probe_args(hold, True))
                finally:
                    self.probing = False
            except Exception as error:  # noqa: BLE001 - the backstop in the room still switches it on
                log(f"[speaker] not looked at after the room's link ({error!r}); looked at in the room")
        if what != "already":
            # A new opening of the room's link is a new join. Not when the
            # speaker is on already: Paltalk joins every room muted, so that
            # is the tab of the last try still open (a round read "out" in
            # between), whose sound the picker has been hearing since.
            self.join_serial += 1
        self.reprobe_at = time.time()
        self._probe_result(what, f"{took:.1f} s after the room's link")

    async def _speaker_while_joining(self, now: float, status: str) -> None:
        """The probe again, every REPROBE_EVERY s, while the room's tab is
        open from a recent link but the relay has not read it "in" twice yet
        and its speaker is not confirmed on (16 November Tahajjud: the room
        opened at 18:43:30, its tab was open from 18:43:44, "in" was read only
        at 18:45:24 and the speaker came on at 18:45:47 - the whole opening
        was recited into a muted Paltalk). One probe right after the link was
        all there was: a room still drawing then, and nothing more until the
        two whole walks. Not a new join: the picker's session starts when the
        speaker comes on, as at the link."""
        # A read older than the last link says nothing of its tab (watch_room
        # may be inside one look for minutes): the tab is taken as open.
        open_tab = status in ("in", "unknown") or self.room_status_at < self.link_at
        if (self.joined or not open_tab or not self.has_lease or not self.room or self.probing or not self.link_at
                or now - self.link_at > REPROBE_FOR or now - self.reprobe_at < REPROBE_EVERY
                or self.picker_on_serial == self.join_serial or self._join_wait(now) >= JOIN_SLOW):
            return
        probe = getattr(pt, "unmute_room", None)
        if probe is None or self._probe_off():
            return
        hold = self.unmute_hold[0] if self.unmute_hold and now - self.unmute_hold[1] < UNMUTE_HOLD else None
        # A press this link has had already, not confirmed: pressed again only
        # with the tab still open REPROBE_PRESS_AFTER s after the link (a
        # closed room's tab has its "not open" notice by then) and
        # REPROBE_PRESS_GAP s after that press, at most REPROBE_PRESSES times.
        tries = self.unsure_count if self.unsure_serial == self.join_serial else 0
        press = tries == 0 or (tries < REPROBE_PRESSES and now - self.link_at >= REPROBE_PRESS_AFTER
                                and now - self.probe_pressed_at >= REPROBE_PRESS_GAP)
        self.reprobe_at = now
        what, took = "", 0.0
        self.probing = True
        try:
            what, took = await asyncio.to_thread(probe, self.room, REPROBE_BUDGET, **self._probe_args(hold, press))
        except Exception as error:  # noqa: BLE001 - the backstop in the room still switches it on
            log(f"[speaker] not looked at while joining ({error!r})")
        finally:
            self.probing = False
        self.reprobe_at = time.time()
        self._probe_result(what, f"while joining, {time.time() - self.link_at:.0f} s after the room's link")

    def _probe_args(self, hold, press: bool) -> dict:  # noqa: ANN001
        """unmute_room's keywords: the held chatter count, whether it may
        press, and how it hears the room (sound still arriving 1.5 s after
        its press: Paltalk muted sends digital zero, and a short chime of its
        own is over by then)."""
        audio = self.room_audio

        def heard(since: float) -> bool:
            return audio is not None and audio.last_sound - since >= PROBE_HEARD_AFTER

        args: dict = {"press": press, "heard": heard}
        if hold is not None:
            args["hold"] = hold
        return args

    def _probe_result(self, what: str, when: str) -> None:
        """What a probe found (unmute_room), acted on and counted; `when` says
        when it looked, for the log ("3.2 s after the room's link")."""
        if not what:
            return
        saw = self._probe_saw()
        # The 10-minute [room] line counts the probes by what they found and
        # saw: a closed room's tab (a count? an icon?) is settled on the
        # first live night from it.
        key = f"{what} ({saw})" if saw and what not in ("on", "already") else what
        self.unmute_seen[key] = self.unmute_seen.get(key, 0) + 1
        if what in ("on", "already"):
            self.unmute_hold = None
            log(f"[speaker] {'switched on' if what == 'on' else 'on already'} {when}")
            self._picker_join("the speaker came on at the room's link")
            self._picker_speaker_on()
            if not self.joined and what == "on":
                # Confirmed on (its icon green, or the room heard): only an
                # open room does that - a closed room's tab never turned green
                # (14 November) and has no sound. The relay is in the room
                # from now, not after two whole walks (100 s on 16 November):
                # its recording, publishing and the Zikr's start follow at once.
                self.in_since = self.in_since or time.time()
                self.in_streak = max(self.in_streak, 2)
                self.first_closed_at = None
                self._forget_close()
                self._entered("the room is open: its speaker came on", None)
                self.speaker_state, self.speaker_was_on, self.speaker_off_at = True, True, None
        elif what == "unsure":
            self.probe_pressed_at = time.time()
            if self.unsure_serial != self.join_serial:
                self.unsure_serial, self.unsure_count = self.join_serial, 0
            self.unsure_count += 1
            count = (getattr(pt, "probe_saw", None) or {}).get("chatters")
            self.unmute_hold = (count, self.probe_pressed_at) if count else None
            log(f"[speaker] pressed {when}, but the icon did not turn green"
                f"{f' ({saw})' if saw else ''}: pressed again to leave it as it was (the room may not be open)"
                + (f"; not pressed again at {count} chatters for {UNMUTE_HOLD / 60:.0f} min" if count else ""))
        elif what == "blind":
            # The screen is not being drawn, so no icon reads: a newly joined
            # room is muted (Paltalk joins every room muted), and the one
            # press is left in place. The picker hears the room from here.
            log(f"[speaker] pressed once {when} without seeing its icon: the screen is not being drawn (a Remote Desktop "
                "window minimized?), and a newly joined room is muted - the press is left in place")
            self._picker_join("the speaker was pressed at the room's link, unseen")
            self._picker_speaker_on()
        elif what == "failed":
            log(f"[speaker] the speaker button could not be pressed ({when}); looked at again in the room")

    def _probe_off(self) -> str:
        """What stops the speaker probe now (paltalk_ui.unmute_switch), each
        change said once; "" while it runs."""
        check = getattr(pt, "unmute_switch", None)
        try:
            off = check() if check is not None else ""
        except Exception:  # noqa: BLE001 - a switch that cannot be read is off
            off = ""
        if off != self.probe_off_said:
            self.probe_off_said = off
            log(f"[speaker] {off}: no speaker probe after the room's link (switched on in the room, as on 14 November)"
                if off else "[speaker] the speaker probe after the room's link is on again")
        return off

    def _probe_saw(self) -> str:
        """What the last probe saw of the room's Active Rooms item ("187
        chatters, icon off"), or ""."""
        seen = getattr(pt, "probe_seen", None)
        try:
            return seen() if seen is not None else ""
        except Exception:  # noqa: BLE001 - the log matters less than the probe
            return ""

    def _picker_join(self, why: str) -> None:
        """One picker session per join. The picker hears the room all the
        time; a join with no platform session live starts its session
        afresh, once: when the speaker came on at the room's link, else at
        _entered. The platform's session start (_new_session) then announces
        what it heard since, rather than wiping it (14 November: a start 8 s
        into the opening lost the whole opening and the 1st Latifa)."""
        picker = self.picker
        if picker is None or self.platform_is_live or self.platform_live or self.picker_serial == self.join_serial:
            return
        try:
            picker.reset()
            picker.tahajjud = tahajjud_hours()
        except Exception as error:  # noqa: BLE001 - the picker's own; the typed cues still carry the stage
            log(f"[picker] not started afresh for the join: {error!r}")
            return
        self.picker_serial, self.picker_join_at = self.join_serial, time.time()
        log(f"[picker] listening afresh for this join ({why})")

    def _picker_speaker_on(self) -> None:
        """The picker is told once per join that the room can be heard (its
        speaker confirmed on): Paltalk sends digital zero while the room is
        muted, and that is not the room beginning in silence. Only a picker
        that has speaker_on()."""
        picker = self.picker
        if picker is None or self.picker_on_serial == self.join_serial or not hasattr(picker, "speaker_on"):
            return
        self.picker_on_serial = self.join_serial
        try:
            picker.speaker_on()
        except Exception as error:  # noqa: BLE001
            log(f"[picker] not told the speaker is on: {error!r}")

    def _recording_watch(self) -> None:
        """A recording from the join that has run JOIN_RECORD_FOR s with no
        Zikr live (a room left open after its dua, a relay restarted in it,
        no platform) is stopped and deleted: the pre-roll takes over again,
        and a Zikr that starts later still begins its recording with it."""
        recorder = self.recorder
        if recorder is None or getattr(recorder, "file", None) is None or getattr(recorder, "session", True):
            return
        if self.platform_is_live or self.platform_live:
            return
        ran = time.time() - getattr(recorder, "started_at", time.time())
        if ran >= JOIN_RECORD_FOR:
            log(f"[record] {ran / 60:.0f} min recorded from the join with no Zikr live: stopped")
            recorder.stop()

    async def _check_speaker(self, view) -> None:  # noqa: ANN001
        """The room's speaker, from its icon. Off: press it once, look again,
        and keep the press only if the icon turned green; anything else is
        put back as it was - a guess is never left in place. After
        SPEAKER_TRIES unconfirmed presses the relay stops pressing (on
        6 November it pressed twice a minute for an hour in a room Paltalk
        had not drawn): the next rung is a rejoin, in _recover_room."""
        if self.probing:
            # The probe of the join is pressing or watching the icon: a press
            # from here now would undo its press (looked at again in 2 s).
            self.speaker_due = time.time() + 2
            return
        on = await asyncio.to_thread(pt.speaker_on, view)
        now = time.time()
        # Just joined and the icon not drawn yet: look again in 2 s, not 15
        # (11 November: joined muted, switched on 45 s later; the 1st
        # Latifa's call was lost in between).
        self.speaker_due = now + (2 if on is None and now - self.joined_at < 60 else 15)
        if on is not self.speaker_state:
            log(f"[speaker] {'on' if on else 'off' if on is False else 'cannot be read (is the screen drawn?)'}")
        self.speaker_state = on
        if on is True:
            self.speaker_tries = 0
            self.speaker_was_on = True
            self.speaker_off_at = None
            self._picker_speaker_on()
            return
        if on is None or now - self.speaker_fixed_at < 90 or self.speaker_tries >= SPEAKER_TRIES:
            return
        if now - self.probe_pressed_at < PROBE_PRESS_HOLD:
            # The probe pressed it at the link and pressed again when the
            # icon did not turn green: not that pair again at once (a closed
            # room that read "in" for a moment took both pairs on 14 Nov).
            if self.probe_hold_said != self.probe_pressed_at:
                self.probe_hold_said = self.probe_pressed_at
                log(f"[speaker] off, not pressed: the probe's press {now - self.probe_pressed_at:.0f} s ago did not turn it on"
                    f" (pressed from {PROBE_PRESS_HOLD:.0f} s after it)")
            self.speaker_due = min(self.speaker_due, self.probe_pressed_at + PROBE_PRESS_HOLD)
            return
        if self.in_streak < 2:
            log("[speaker] off, not pressed: the room is not steadily in")
            return
        if self.speaker_was_on:
            # On earlier in this join and off now: a closing room greys the
            # icon about 26 s before Paltalk's "not open" (D10, D11, D13: each
            # pressed into the closing, and Paltalk's prompts came up). Look
            # again later; the room closing in between ends this join.
            if self.speaker_off_at is None:
                self.speaker_off_at = now
                log(f"[speaker] went off: not pressed for {SPEAKER_OFF_WAIT:.0f} s (a closing room greys it)")
            if now - self.speaker_off_at < SPEAKER_OFF_WAIT:
                self.speaker_due = min(self.speaker_due, self.speaker_off_at + SPEAKER_OFF_WAIT)
                return
        self.speaker_tries += 1
        self.speaker_fixed_at = now
        icon = pt.speaker_icon(view)
        if not await asyncio.to_thread(pt.press_speaker, view):
            log("[speaker] off, and the Toggle Speaker button was not found")
            return
        # A slow server can take seconds to redraw: watch the icon for 15 s.
        if await self._icon_becomes(icon, True, 15):
            self.speaker_state, self.speaker_was_on, self.speaker_off_at = True, True, None
            log("[speaker] switched on (Paltalk had the room muted)")
            self._picker_speaker_on()
            return
        await asyncio.to_thread(pt.press_speaker, view)
        back = await self._icon_becomes(icon, False, 15)
        log(f"[speaker] pressed, but the icon did not turn on in 15 s; pressed again to leave it as it was"
            f"{'' if back else ' (and it did not show off either: check the server)'}"
            f"{'; no more presses - a rejoin follows' if self.speaker_tries >= SPEAKER_TRIES else ''}")
        self.speaker_state = None if not back else False

    async def _recover_room(self, now: float, deaf: bool = False) -> None:
        """The speaker could not be switched on after SPEAKER_TRIES presses:
        after REJOIN_AFTER seconds in the room, leave it and join again (a
        half-drawn room comes back whole), at most once in REJOIN_EVERY
        seconds - and never while a Zikr is live and the room is heard. A
        live Zikr's room with its speaker not on and a silent minute waits
        only REJOIN_QUIET: listeners are hearing nothing meanwhile. `deaf`:
        its speaker reads on, but a host's typed stage came and nothing has
        been heard since the join (_deaf_join)."""
        wait = REJOIN_QUIET if deaf or self._unheard(now) else REJOIN_AFTER
        if now - self.joined_at < wait or now - self.rejoined_at < REJOIN_EVERY:
            return
        if self.platform_is_live and now - self.room_audio.last_sound < 60:
            return  # listeners are hearing the room: leave it alone
        self.rejoined_at = now
        # The walk inside the thread too: on the event loop it held up the
        # listeners' sound for as long as it took.
        left = await asyncio.to_thread(lambda: pt.leave_room(pt.look(), self.room))
        why = (f"a host's typed stage, and nothing heard in {(now - self.joined_at) / 60:.0f} min since the join"
               " with the speaker on" if deaf else "")
        log(f"[speaker] rejoining the room ({'left it' if left else 'could not find its close button'})"
            + (f": {why}" if why else ""))
        if left:
            self._left("rejoining: " + (why or "the speaker could not be switched on"))
            self.last_join_try = now - 60  # join on the next round

    async def _icon_becomes(self, icon, wanted: bool, seconds: float) -> bool:  # noqa: ANN001
        end = time.time() + seconds
        while time.time() < end:
            await asyncio.sleep(1.5)
            if await asyncio.to_thread(pt.icon_on, icon) is wanted:
                return True
        return False

    async def _read_chat(self, view) -> None:  # noqa: ANN001
        """The room's chat, from the round's whole read or from the chat's own
        (watch_chat): one at a time, each line taken once (self.chat)."""
        async with self.chat_lock:
            await self._read_chat_now(view)

    async def watch_chat(self, every: float = 3.0) -> None:
        """The chat read on its own every few seconds while a Zikr is carried
        (paltalk_ui.look_chat: only the chat log's controls), whatever the
        round is doing: a host's typed cue reaches the platform seconds after
        it is typed, not a round later - one to four minutes in a full room,
        and all there is when the leader's microphone does not work (22, 25,
        27 November, 2 December). chat-fast.flag: on, shadow (read and
        logged, nothing taken) or off, looked at while running."""
        while True:
            await asyncio.sleep(every)
            mode = chat_fast_mode(self.cfg)
            if mode == "off" or not (self.joined and self.carrying) or self.mode == "app":
                continue
            try:
                view = await asyncio.to_thread(pt.look_chat)
                if view is None:
                    continue  # not found yet, or rebuilt: the round's whole read finds it again
                self.chat_fast_at = time.time()
                if mode == "on":
                    await self._read_chat(view)
                    continue
                for sender, text in await asyncio.to_thread(self.chat_shadow.new, view):
                    if sender.lower() in self.cue_hosts:
                        stage = "dua" if is_dua(text) else typed_stage(text)
                        log(f"[chat-fast] shadow: {sender}: {text[:60]!r}" + (f" -> {stage}" if stage else " (not a cue)")
                            + f" (the chat alone, read in {view.seconds:.2f} s, {len(view.elements)} controls)")
            except Exception as error:  # noqa: BLE001 - the round's read remains
                log(f"[chat-fast] failed ({error!r}): the round's read remains")
                await asyncio.sleep(30)

    async def _read_chat_now(self, view) -> None:  # noqa: ANN001
        """The room's chat: hosts' typed cues (the backup to the sound), a
        host's "Dua", and the members' "aameen" that means the dua is on."""
        me = self.cfg.get("PALTALK_USER", "").lower()
        if getattr(self.chat, "primed", True) is False and not getattr(view, "blind", False):
            # The join's first read only notes what is on screen (it is all
            # "new" to a new follower): a host's cue typed while the relay
            # was joining was lost (14 November: the first read 78 s after
            # the room opened). Now the newest such cue is kept for later.
            backlog, raw = await asyncio.to_thread(self._chat_backlog, view)
            self._keep_backlog_cue(backlog, me)
        else:
            raw = await asyncio.to_thread(self.chat.new, view)
        self._post_backlog_cue()
        fresh = [(s, t) for s, t in raw if s.lower() != me]
        now = time.time()
        for sender, text in fresh:
            if AMEEN.search(text):
                self.ameens.append((now, sender.lower()))
                if self.dua_shown:
                    self.ameens_after_card += 1
        self.ameens = [(t, s) for t, s in self.ameens if now - t < 120]
        cues = [(s, t) for s, t in fresh if s.lower() in self.cue_hosts and (is_dua(t) or typed_stage(t))]
        if len(cues) > 2:
            # The chat jumped and old lines read as new: hosts call one cue
            # at a time, so only the newest counts.
            log(f"{len(cues)} cues at once: only the newest is current")
            cues = cues[-1:]
        if cues:
            # Whose Zikr it is, from the newest of them - before the skip of
            # a cue seen already: a repeated cue still names the leader.
            self._read_leader(*cues[-1])
        for sender, text in cues:
            if is_dua(text):
                await self._show_dua(f"{sender} wrote it", "host")
                continue
            stage = typed_stage(text)
            # A host's "1st Latifa" after the 6th or the 7th is the return to
            # it (_typed_cue), though the session's first "1st Latifa" is done
            # already: 4 December Tahajjud, Haleem9's second '1st latifa' was
            # left out here unseen - with the leader's microphone dead it is
            # all there is. Only as the newest cue of this read and of the
            # screen: a redraw's old "1st Latifa" has the 7th under it.
            returning = (stage == "latifa-1" and self.platform_stage in ("latifa-6", "latifa-7")
                         and (sender, text) == cues[-1] and self._last_cue_on_screen() in (None, "latifa-1"))
            if stage in self.cues_done and not returning:
                continue  # the same cue again (a redraw, or a repeat)
            self.cues_done.add(stage)
            self.typed_cue_at = time.time()
            log(f"cue from {sender}: {text[:60]!r} -> {stage}" + (" (the return)" if returning else ""))
            asyncio.ensure_future(self._typed_cue(stage, text, self.generation))
        for sender, text in fresh:
            if sender.lower() in self.cue_hosts and not (is_dua(text) or typed_stage(text)):
                log(f"host {sender}: {text[:60]!r} (not a cue)")
        senders = {s for _, s in self.ameens}
        # In the Bayan after the Zikr members answer its short prayers with an
        # "aameen" or two (13 November: 3 from 3 members showed the Dua five
        # minutes early); the dua itself brings many more.
        need, members = DUA_AMEENS.get(self.platform_stage, (3, 2))
        no_card = self._after_daily_bayan()
        if any(AMEEN.search(t) for _, t in fresh) and self.platform_stage in DUA_AFTER and not self.dua_shown:
            log(f"aameen: {len(self.ameens)} from {len(senders)} members in 2 min "
                + ("(no Dua card after a Daily's Bayan)" if no_card else f"(the dua at {need} from {members})"))
        if (not self.dua_shown and not no_card and self.platform_is_live and self.platform_stage in DUA_AFTER
                and len(self.ameens) >= need and len(senders) >= members):
            await self._show_dua(f"{len(self.ameens)} aameen from {len(senders)} members after {self.platform_stage}", "aameen")

    def _last_cue_on_screen(self) -> str | None:
        """The newest host's cue among the chat lines on screen at the last
        read, top to bottom (the follower's cache; Paltalk names only the
        first line of a sender's run). None when that is not known."""
        last, previous = None, ""
        for sender, text in list((getattr(self.chat, "read", None) or {}).values()):
            sender = (sender or "").strip() or previous
            previous = sender
            if sender.lower() in self.cue_hosts:
                stage = "dua" if is_dua(text) else typed_stage(text)
                last = stage or last
        return last

    def _chat_backlog(self, view) -> tuple[list, list]:  # noqa: ANN001
        """The join's first chat read, in its thread: every message on
        screen, read into the follower's own cache (its read just after
        opens none of them again), then the follower's read, which primes."""
        started = time.perf_counter()
        cache = getattr(self.chat, "read", None)
        backlog = pt.messages_in(view, cache if isinstance(cache, dict) else None)
        spent = time.perf_counter() - started
        raw = self.chat.new(view)
        try:
            self.chat.seconds += spent  # the health line's chat= is the whole read
        except Exception:  # noqa: BLE001
            pass
        return backlog, raw

    def _keep_backlog_cue(self, backlog: list, me: str) -> None:
        """Of what was on screen at the join, only the newest host's cue for
        a stage (a Latifa or a Muraqaba): never members' aameen, never a Dua
        - and a host's Dua after the cue means that cue's stage is over."""
        newest = None
        for _key, sender, text in backlog:
            who = sender.lower()
            if who == me or who not in self.cue_hosts:
                continue
            if is_dua(text):
                newest = None
                continue
            stage = typed_stage(text)
            if stage:
                newest = (stage, text, sender)
        # ...with when it was read, and whether a Zikr was live then (a
        # restart or a rejoin mid-session: the screen holds its old cues).
        self.backlog_cue = (*newest, time.time(), bool(self.platform_is_live or self.platform_live)) if newest else None
        if newest:
            log(f"[chat] on screen at the join: {newest[2]}'s {newest[1][:60]!r} -> {newest[0]}"
                f" (sent once the Zikr is live, if within {BACKLOG_FOR / 60:.0f} min)")

    def _post_backlog_cue(self) -> None:
        """The cue kept from the join's first read, sent once the platform's
        Zikr is live - not before: its start makes a new generation, and the
        cue would be dropped as stale - through _typed_cue, whose checks
        (already on the platform, heard lately, behind the stage) apply; and
        only where it cannot move the platform back (_backlog_behind)."""
        cue = self.backlog_cue
        if cue is None or not self.platform_is_live:
            return
        self.backlog_cue = None
        stage, text, sender, read_at = cue[:4]
        live_then = bool(cue[4]) if len(cue) > 4 else False
        age = time.time() - read_at
        if age >= BACKLOG_FOR:
            log(f"cue {stage} on screen at the join not sent: read {age:.0f} s ago")
            return
        behind = self._backlog_behind(stage, live_then)
        if behind:
            log(f"cue {stage} on screen at the join not sent: {behind}")
            return
        if stage in self.cues_done:
            return
        self.cues_done.add(stage)
        log(f"cue from {sender} (on screen at the join, read {age:.0f} s ago): {text[:60]!r} -> {stage}")
        asyncio.ensure_future(self._typed_cue(stage, text, self.generation))

    def _backlog_behind(self, stage: str, live_then: bool) -> str:
        """Why the cue kept from the join's screen could move the platform
        back ("" when it cannot). _typed_cue's order check takes any stage as
        ahead of a phase or the Dua (ahead()), and after a restart or a rejoin
        the screen still holds the session's old cues (15 November review:
        'Masjid Nabvee' over a Daily's Bayan after the Zikr, a Muraqaba over
        the Tahajjud's Dua card, the 7th over the return to the 1st Latifa).
        So it goes with no stage on the platform or a phase before the Zikr
        (the session's start, which it is for), or as the very stage after
        the platform's - and never after a 1st Latifa that may be the return
        when the screen was read in a live Zikr and the stage before it was
        not seen (a restart)."""
        current = self.platform_stage
        if current in (None, "", WAITING, BAYAN):
            return ""
        if current in OPENING_STAGES:
            after = "latifa-1"
        elif current in ORDER:
            here = current
            if current == "latifa-1":
                picked = getattr(self, "picked", None)
                if self.stage_before in ("latifa-6", "latifa-7") or (picked and picked[0] == RETURN and picked[2] == self.generation):
                    here = RETURN  # the return: the Muraqabat come next
                elif live_then and self.stage_before is None:
                    return "the platform's 1st Latifa may be the return (the stage before it was not seen)"
            at = ORDER.index(here)
            after = ORDER[at + 1] if at + 1 < len(ORDER) else None
        else:
            return f"the platform shows {current}"
        if after is None or stage not in (after, platform_id(after)):
            return f"it is not the stage after the platform's {current}"
        return ""

    def _after_daily_bayan(self) -> bool:
        """In the Bayan after a Daily Zikr: no Dua card comes from members'
        aameen or from silence there - the room closing (or a long silence)
        says "The Zikr has ended". A host's typed "Dua" still shows the card."""
        return self.platform_stage == BAYAN_AFTER and not self.session_tahajjud

    async def _show_dua(self, why: str, source: str = "") -> None:
        """The dua has begun: the stage shows it (a "dua" cue), and dua_shown
        says so only once the platform has the cue - not on the try (on
        6 November a flag set on the try hid the dua from the apps for good
        when the platform refused the cue). The session is not ended here -
        it ends five minutes after the room closes - so app listeners hear
        the whole dua."""
        if self.dua_shown or not self.platform_is_live:
            return
        if self.dua_task and not self.dua_task.done():
            return  # on its way already (more aameen while the platform is slow)
        log(f"dua begins ({why})")
        self.dua_task = asyncio.ensure_future(self._dua_cue(self.generation, source))

    async def _dua_cue(self, generation: int, source: str = "") -> None:
        if await self._send_cue("dua", "dua", generation):
            self.dua_shown = True
            self.dua_shown_at = time.time()
            self.dua_source = source
            self.ameens_after_card = 0

    async def watch_session(self) -> None:
        """The session's end, looked at every second rather than once a
        Paltalk round (15-76 s during the Zikr): the Tahajjud's Dua card is
        timed to the second from the Shajra's chant."""
        while True:
            await self._session_end(time.time())
            if self.joined and not (self.platform_is_live or self.platform_live):
                # The Zikr's start, looked at every second too: it waited for
                # the end of a round (14-96 s after the join on the Tahajjud
                # nights of 17 November - 3 December, while the opening is
                # recited 36-150 s after it; on 30 November the opening was
                # heard before the session was live, and no card of it shown).
                # The same rules decide (_track_on_air); only sooner.
                await self._track_on_air()
            await asyncio.sleep(1)

    async def _session_end(self, now: float) -> None:
        """How a session ends besides the room closing:
        - the Tahajjud's Dua card when the Shajra's chant stops (it has no
          Bayan after it and nobody types aameen: the card came only after
          the room closed, over silence);
        - a Dua card from aameen taken back when the Bayan goes on
          (13 November: the card five minutes early, and the stage frozen);
        - the Dua card after DUA_SILENCE of silence after the last Muraqaba,
          and the session ended SILENT_END later (12 November: 'Shajra' on
          every screen for 3 h 53 min, until the platform's 5-hour cap)."""
        if self.platform_stage != self.stage_seen:
            self.stage_before, self.stage_before_for = self.stage_seen, now - self.stage_seen_at
            self.stage_seen, self.stage_seen_at = self.platform_stage, now
        if not (self.joined and self.platform_is_live) or self.mode == "app":
            return
        # Silence counts from the join at the earliest: a relay restarted into
        # a quiet room has heard nothing yet, which is not ten minutes of it.
        quiet = now - max(self.room_audio.last_sound, self.joined_at)
        shajra = self.platform_stage in {"shajra", self.cfg.get("SHAJRA_STAGE_ID", "shajra")}
        armed = self.stage_before is None or (self.stage_before == CHANT_AFTER and self.stage_before_for >= CHANT_AFTER_FOR)
        if not self.dua_shown and self.session_tahajjud and shajra and self.stage_seen_at and armed:
            levels = getattr(self.room_audio, "levels", None)
            if levels is not None:
                why = chant_over(levels.since(now - CHANT_BACKGROUND), self.stage_seen_at, now)
                if why:
                    await self._show_dua(why, "chant")
        if self.dua_shown and self.dua_source == "aameen" and not self.session_tahajjud:
            await self._undo_dua(now)
        after_bayan = self._after_daily_bayan()
        if (after_bayan and not self.dua_shown and not self.silent_end_sent and quiet > DUA_SILENCE + SILENT_END
                and self.platform_cues and self.has_lease):
            # No Dua card after a Daily's Bayan: the same fifteen silent
            # minutes on, the session ends with "The Zikr has ended".
            self.silent_end_sent = True
            if not await self._dua(f"the room fell silent after the Bayan: no sound for {quiet / 60:.0f} min", "ended"):
                self.silent_end_sent = False
        if not self.dua_shown and not after_bayan and self.platform_stage in DUA_AFTER and quiet > DUA_SILENCE:
            # 12 November: after Masjid-e-Nabawi the room fell silent, the
            # admins left, and the room stayed open for over an hour while
            # every screen said "Shajra". The Dua card first...
            await self._show_dua(f"{DUA_SILENCE // 60:.0f} min without a sound after {self.platform_stage}", "silence")
        if (self.dua_shown and not self.silent_end_sent and quiet > SILENT_END and now - self.dua_shown_at > SILENT_END
                and self.platform_cues and self.has_lease):  # as _room_closed: a standby relay ends nothing
            # ...then, ten more silent minutes on, the end, as if the room had
            # closed: the platform ends the session five minutes later, and a
            # new Zikr in this open room needs 20 minutes and sound.
            self.silent_end_sent = True
            if not await self._dua(f"the room fell silent after the dua: no sound for {quiet / 60:.0f} min", "silent"):
                self.silent_end_sent = False  # the network or the platform failed: the next look tries again
        # Whatever the stage: an hour with no sound in the room and no new
        # stage (a host's typed cue moves it when the relay cannot hear) is
        # no Zikr (9 December: 1 h 41 min live and silent, no stage after the
        # opening). Ended as a closed room's session is; sound alone starts
        # the next one in this open room (_track_on_air).
        idle = now - max(self.room_audio.last_sound, self.joined_at, self.stage_seen_at)
        if (idle > QUIET_END and not self.silent_end_sent and not self.close_dua_sent
                and self.platform_cues and self.has_lease):
            self.silent_end_sent = True
            if await self._dua(f"no sound in the room for {idle / 60:.0f} min, the stage unchanged", "ended"):
                self.quiet_ended = True
            else:
                self.silent_end_sent = False

    async def _bounced_end(self, now: float) -> None:
        """Bounced from the room while its Zikr is live: the relay hears none
        of it, and every screen and YouTube would carry silence until
        QUIET_END - which, out of the room, never comes (10 December: live
        and silent from 18:55). Ended BOUNCED_END s into the bounce as an
        hour without sound is ("The Zikr has ended"); a session the app
        leads is not the room's to end, nor one a standby relay holds."""
        if (self.bounced_at is None or now - self.bounced_at < BOUNCED_END or self.mode == "app"
                or not (self.platform_is_live or self.platform_live)
                or self.silent_end_sent or self.close_dua_sent or not self.platform_cues or not self.has_lease):
            return
        self.silent_end_sent = True
        if await self._dua(f"bounced from the room at {_clock(self.bounced_at)}: the relay cannot hear the Zikr", "ended"):
            self.quiet_ended = True
        else:
            self.silent_end_sent = False  # the network or the platform failed: the next round tries again

    async def _undo_dua(self, now: float) -> None:
        """A Dua card shown from members' aameen while the Bayan after the
        Zikr goes on: UNDO_TALK seconds of steady sound after it, the picker
        hearing talk, and no burst of aameen meanwhile - the Bayan's short
        prayers, not the dua. Bayan-after goes back on the stage (which hides
        the card) and the aameen count starts again. Twice a session at most."""
        if now - self.dua_shown_at < UNDO_TALK or self.dua_undone >= 2 or (self.dua_task and not self.dua_task.done()):
            return
        if now - self.dua_shown_at > UNDO_WINDOW or self.ameens_after_card >= UNDO_AMEENS:
            # Past the first minutes, or answered by many aameen: a real dua,
            # which can go on for minutes and reads as talk just like a Bayan.
            return
        levels = getattr(self.room_audio, "levels", None)
        if levels is None:
            return
        heard = [db for s, db in levels.since(now - UNDO_TALK) if s < now]
        sounding = sum(1 for db in heard if db >= 35)  # the Daily room is digital silence when nobody is on the mic
        if sounding < 0.75 * UNDO_TALK:
            return
        if sum(1 for t, _ in self.ameens if now - t < UNDO_TALK) >= 3:
            return  # members still answering: a dua spoken at length
        talk = self._picker_hears_talk(now)
        if not talk:
            return
        log(f"the dua was not the end: {sounding} s of sound in the last {UNDO_TALK} s and {talk}; bayan-after again")
        self.dua_shown = False
        self.ameens.clear()
        self.dua_undone += 1
        if await self._send_cue(BAYAN_AFTER, "talk after the dua", self.generation):
            self.platform_stage, self.stage_set_at = BAYAN_AFTER, time.time()
        else:
            self.dua_shown = True  # the platform still shows the dua

    def _picker_hears_talk(self, now: float) -> str | None:
        """Whether the picker hears talk now: it gave bayan-after since the
        Dua card, or most of its readings in the last minute were talk."""
        if self.picker_phase_at.get(BAYAN_AFTER, 0) > self.dua_shown_at:
            return "the picker heard the Bayan after the Zikr"
        picker = self.picker
        if picker is None:
            return None
        try:
            clock = picker.clock
            recent = [talk for t, talk in list(picker.heard) if clock - t <= UNDO_TALK]
        except Exception:  # noqa: BLE001 - the picker's readings are its own; without them, no undo
            return None
        if len(recent) >= UNDO_READS and sum(recent) / len(recent) >= 0.6:
            return f"talk in {sum(recent)} of the picker's {len(recent)} readings"
        return None

    def _from_picker(self, stage: str | None, why: str) -> bool | None:
        """The picker's callback: phases are noted for _undo_dua (the picker
        may hear the Bayan go on while the Dua card is up, and _picked then
        ignores it), and everything goes on to _picked as before."""
        if stage in PHASES:
            self.picker_phase_at[stage] = time.time()
        # _picked's answer goes back: False (refused as behind) makes the
        # picker drop that stage and follow the platform.
        return self._picked(stage, why)

    async def _room_closed(self, now: float) -> None:
        """Paltalk says the room is not open. Seen twice, a join attempt
        apart, while a Zikr is live: the Zikr is over - send the dua (the
        platform ends the session five minutes later). close_dua_sent is set
        only when the platform has taken it: a try the network or the
        platform failed is made again CLOSE_DUA_EVERY seconds later, for
        CLOSE_DUA_FOR seconds at most (6 November: a failed try counted as
        sent, and the session was never ended)."""
        if self.first_closed_at is None:
            self.first_closed_at = now
            self.close_generation = self.generation
            return
        if now - self.first_closed_at < 45 or self.close_dua_sent or self.close_dua_given_up or now < self.close_dua_next:
            return
        if not (self.has_lease and self.platform_cues and self.mode != "app" and (self.platform_is_live or self.platform_live)):
            return
        if not self.was_in_session:
            # A Zikr this relay was never in the room for (an admin's Halqah
            # Zikr from the app, 6 November 23:41) is not the room's to end.
            return
        if self.generation != self.close_generation:
            # The lease or the session went since the closing was seen: a
            # dua now would end a session this relay does not know.
            log(f"close dua dropped (stale: generation {self.close_generation} is over ({self.generation} now))")
            self.first_closed_at = None
            self._forget_close()
            return
        self.close_dua_first = self.close_dua_first or now
        if await self._dua("the room closed", "closed"):
            self.close_dua_sent = True
            self.closed_dua_at = time.time()
            return
        self.close_dua_tries += 1
        self.close_dua_next = now + CLOSE_DUA_EVERY
        if self.dua_status in (401, 403, 404) or now - self.close_dua_first >= CLOSE_DUA_FOR:
            self.close_dua_given_up = True
            if self.dua_status not in (401, 403):  # those have said what is wrong: the token
                self.platform_problem = f"the room closed but the platform did not take the dua ({self.dua_status} after {self.close_dua_tries} tries)"
            log(f"close dua given up: {self.platform_problem}")

    def _forget_close(self) -> None:
        self.close_dua_tries = 0
        self.close_dua_next = self.close_dua_first = 0.0
        self.close_dua_given_up = False

    async def _track_on_air(self) -> None:
        """The platform's Zikr starts the moment the relay is in the open
        room (owner, 2026-11-06 evening: listeners, YouTube and the websites
        must open when Our Sheikh opens on Paltalk, not at the first sound).
        A host's cue also starts it (see _send_cue). After a dua in a room
        left open, a new Zikr still needs 20 minutes and some sound, so the
        dua's tail cannot start another. A room opened again less than an
        hour after the last Zikr ended starts one on sound only."""
        if not self.joined:
            self.ended_in_room_at = 0.0  # out of the room: the next opening is a new Zikr
        if not (self.joined and self.has_lease and self.platform_cues) or self.mode == "app":
            return
        if self.platform_is_live or self.platform_live:
            return
        if self.proof_leaving:
            return  # this room is being left to join it again (_prove_room): nothing starts in it meanwhile
        heard = time.time() - self.voice_since if self.voice_since else 0.0
        if self.ended_in_room_at:
            # 12 November: the platform ended the Daily Zikr's session (its
            # 5-hour cap) while the room sat open and silent, and the relay at
            # once started a "Tahajjud Zikr" at 01:50 in Pakistan, two hours
            # early, notifying every member. A session that ended under an
            # open room is like a dua: a new one needs 20 minutes and sound.
            if time.time() - self.ended_in_room_at < 1200 or heard < 10:
                return
            log("someone took the mic in the room left open: a new Zikr")
            self.ended_in_room_at = 0.0
            await self._start_now(f"{heard:.0f} s of sound in the room left open after the last Zikr ended")
            return
        if self.dua_given:
            # After a session ended for an hour without sound (_session_end),
            # sound alone starts the next: there is no dua's tail to wait out.
            if (time.time() - self.dua_at < 1200 and not self.quiet_ended) or heard < 10:
                return
            log("someone took the mic in the open room: a new Zikr")
            self._clear_dua()
            await self._start_now(f"{heard:.0f} s of sound in the open room after the dua")
            return
        if self._reopened_soon():
            # 9 December: a room opened again 8 minutes after the Daily ended
            # was started on the opening alone, and sat silent and live for
            # 1 h 41 min. Opened this soon after an end, it starts on sound.
            minutes = (self.joined_at - self._last_end()) / 60
            if heard < 10:
                if self.reopen_said != self.joined_at:
                    self.reopen_said = self.joined_at
                    log(f"[room] came in {max(minutes, 0):.0f} min after the last Zikr ended: "
                        "a new Zikr starts on 10 s of sound, not on the opening alone")
                return
            await self._start_now(f"{heard:.0f} s of sound in a room opened {max(minutes, 0):.0f} min after the last Zikr ended")
            return
        now = time.time()
        if self._unproven(now):
            # Not on the last rule alone in a room whose speaker reads off or
            # was pressed in vain: watch_room's round leaves it and joins
            # again first (_prove_room), or the press being made is waited for.
            if self.unproven_said != self.joined_at:
                self.unproven_said = self.joined_at
                log(f"[room] in for {now - self.joined_at:.0f} s, never heard, its speaker "
                    f"{'off' if self.speaker_state is False else 'pressed and not seen on'}: no Zikr is started in it on that alone"
                    f" (held for at most {2 * ROOM_OPEN_UNCONFIRMED - (now - self.joined_at):.0f} s more)")
            return
        why, _ = self._open_room(now)
        if why:
            await self._start_now(why)

    async def _start_now(self, why: str) -> None:
        """Starts the Halqah's Zikr on the platform (or finds it live)."""
        if not self.platform_cues or time.time() - self.last_start_try < 30:
            return
        self.last_start_try = time.time()
        title = "Tahajjud Zikr" if tahajjud_hours() else "Daily Zikr"
        status, body = await asyncio.to_thread(self.platform_cues.start, title)
        if status in (200, 201):
            self.platform_live = True
            try:
                self._set_session(json.loads(body).get("sessionID"))
            except (ValueError, AttributeError):
                pass  # an answer without it: follow_platform reads it from the live entry
            log(f"platform Zikr {'started' if status == 201 else 'already live'} ({why}): {title}"
                f"{' (test)' if self.platform_cues.test else ''}")
        else:
            log(f"platform Zikr not started ({status}): {body}")

    async def _dua(self, why: str, reason: str = "") -> bool:
        """Tells the platform the dua has begun (it ends the session five
        minutes later). True when the platform has it - or has no live Zikr
        to end (409), which for a closing is the same thing; False when the
        network or the platform failed, for the caller to try again."""
        if not self.platform_cues:
            return False
        # The reason (closed, silent) lets the platform end a closed room's
        # session sooner; a call without one is the dua as before.
        if reason:
            status, body = await asyncio.to_thread(self.platform_cues.dua, reason)
        else:
            status, body = await asyncio.to_thread(self.platform_cues.dua)
        log(f"{'the end' if reason in ('closed', 'ended') else 'dua'} on the platform ({why}): {status} {body}")
        self.dua_status = status
        if status in (200, 201, 409):
            self.platform_live = False
            self.dua_given = True
            self.dua_at = self.last_end_at = time.time()
            try:
                DUA_FILE.write_text(str(self.dua_at))
            except OSError:
                pass
            if status != 409:
                self._platform_answered()
            return True
        if status in (401, 403):
            self._token_refused("the dua")
        return False

    def _set_session(self, session_id) -> None:  # noqa: ANN001
        """The platform's live session, sent with every cue and dua so the
        platform can refuse what was meant for another session (its PR2
        check did nothing: the relay never sent it). None between sessions;
        the platform takes cues without it as before."""
        session_id = str(session_id) if session_id else None
        if session_id != self.session_id:
            self.session_id = session_id
            if session_id:
                log(f"[platform] session {session_id}")
        if self.platform_cues is not None:
            self.platform_cues.session_id = session_id

    def _clear_dua(self) -> None:
        self.dua_given = False
        self.dua_at = 0.0
        self.quiet_ended = False
        DUA_FILE.unlink(missing_ok=True)

    def _last_end(self) -> float:
        """When the last Zikr ended: the later of this relay's own sighting
        and the platform's lastEnded (which outlives a restart)."""
        return max(self.last_end_at, self.platform_last_ended)

    def _reopened_soon(self) -> bool:
        """This relay came into the room less than REOPEN_GATE after the last
        Zikr ended (a room the admins closed and opened again; or one it sat
        in as that Zikr ended, which other holds cover first)."""
        last = self._last_end()
        return bool(last and self.joined_at) and self.joined_at - last < REOPEN_GATE

    def _new_session(self, live: bool) -> None:
        """The platform's Zikr began or ended: forget the last one's cues,
        and let none of its queued work through (a new generation)."""
        self.generation += 1
        self.cues_done.clear()
        self.ameens.clear()
        self.dua_shown = False
        self.dua_shown_at = 0.0
        self.dua_source = ""
        self.dua_undone = 0
        self.ameens_after_card = 0
        self.silent_end_sent = False
        self.session_tahajjud = tahajjud_hours()
        self.picker_phase_at.clear()
        self.close_dua_sent = False
        self.first_closed_at = None
        self.was_in_session = bool(self.joined) and live
        self._forget_close()
        if live:
            self.closed_dua_at = 0.0
            self._lost_step()        # what was lost before the session is not the session's
            self.lost_session = 0.0
        if self.recorder:
            if live:
                self.recorder.start(session=True)  # or the recording from the join now holds this session
            else:
                self.recorder.stop()
        if not live:
            self.platform_live = False
        if self.picker:
            # The picker has listened since this join (_picker_join): what it
            # heard before the platform was live - the opening, the 1st
            # Latifa - is kept and given now, not wiped (it gives only stages
            # under 5 minutes old, and _picked checks them as any other). A
            # picker without announce() is started afresh, as before.
            announced = False
            if live and self.joined and self.picker_serial == self.join_serial and hasattr(self.picker, "announce"):
                try:
                    self.picker.tahajjud = tahajjud_hours()
                    self.picker.announce()
                    announced = True
                    log(f"[picker] the Zikr is live {time.time() - self.picker_join_at:.0f} s into this join:"
                        " what the picker heard since is kept, and announced")
                except Exception as error:  # noqa: BLE001 - then afresh, as before
                    log(f"[picker] announce failed ({error!r}): started afresh")
            if not announced:
                self.picker.reset()
                self.picker.tahajjud = tahajjud_hours()
                self.picker_serial = -1

    def _health(self, now: float) -> None:
        """One line a minute while in the room or while a Zikr is live: what
        a post-mortem needs. Counts are the change since the last line:
        round= the last watch_room round (and the longest), walk= its
        Paltalk walk, chat= its chat read, lost= sound the capture never
        delivered, listener-gaps / yt-gaps= silence the app listeners and
        YouTube were given, gc-slow= long garbage collections."""
        if now - self.health_at < 60 or not (self.joined or self.platform_is_live):
            return
        self.health_at = now
        sound = time.time() - self.room_audio.last_sound  # `now` is from before this round's slow UI walk
        speaker = {True: "on", False: "OFF", None: "unknown"}[self.speaker_state]
        cpu_now = psutil.cpu_times()
        busy = sum(cpu_now) - cpu_now.idle - (sum(self.cpu_prev) - self.cpu_prev.idle)
        cpu = 100 * busy / max(1e-6, sum(cpu_now) - sum(self.cpu_prev))
        self.cpu_prev = cpu_now
        capture = self.capture
        lost_now = self._lost_step()
        lost = self.lost_session
        counts = {
            "overflows": getattr(capture, "overflows", 0),
            "listener": getattr(self.room_audio, "gap_frames", 0) / 48_000,
            "listener-n": getattr(self.room_audio, "underruns", 0),
            "slowed": getattr(self.room_audio, "stretched_frames", 0) / 48_000,
            "slowed-voice": getattr(self.room_audio, "voice_slow", (0,))[0] * 0.015,
            "yt": getattr(getattr(self.programme, "buffer", None), "gap_frames", 0) / 48_000,
            "record": self.record_drops,
            "picker": self.picker_drops,
            "jobs-dropped": getattr(self.picker, "dropped", 0),
            "jobs-skipped": getattr(self.picker, "skipped", 0),
        }
        change = {}
        for key, value in counts.items():
            before = self.health_prev.get(key, 0)
            # A reopened capture (or buffer) starts its counts from zero.
            # These only ever count up, so a smaller value is a new counter
            # (lost= wobbles down too, and has its own mark: _lost_step).
            change[key] = value - before if value >= before else value
        change["lost"] = lost_now
        self.health_prev = counts
        slow = []
        while GC_SLOW:
            slow.append(GC_SLOW.popleft())
        gc_slow = (f"{len(slow)}/{max(ms for _, _, ms in slow):.0f}ms({','.join(sorted({name for name, _, _ in slow}))[:40]})"
                   if slow else "0")
        pub = getattr(self.pub_pc, "connectionState", None) if self.pub_pc is not None else None
        recorder = self.recorder
        recording = (f" rec={recorder.frames / 16000:.1f}s" if recorder is not None and getattr(recorder, "file", None)
                     and hasattr(recorder, "frames") else "")
        line = (f"[health] room={self.room_status} speaker={speaker} last-sound={'never' if sound > 1e8 else f'{sound:.0f}s'} "
                f"publishing={pub or 'no'} platform={'live' if self.platform_is_live else 'off'} "
                f"lease={'held' if self.has_lease else 'lapsed' if self.carrying else 'no'} gen={self.generation} pending={len(self.pending)} "
                f"stage={self.platform_stage} leader={self._leader_health()} dua={'shown' if self.dua_shown else 'no'} "
                f"youtube={self.programme.state if self.programme else '-'}/{self.youtube_life} cpu={cpu:.0f}% "
                f"round={self.round_seconds:.1f}s(max {self.round_max:.1f}s) walk={self.walk_seconds:.1f}s "
                f"elements={pt.looked[1]} walks={self._walks_health()} chat={getattr(self.chat, 'seconds', 0.0):.2f}s {self._chat_fast_health()}"
                f"lost={change['lost']:.1f}s(total {lost:.1f}s) overflows={change['overflows']} "
                f"listener-gaps={change['listener']:.1f}s/{change['listener-n']} yt-gaps={change['yt']:.1f}s "
                f"slowed={change['slowed']:.1f}s(voice {change['slowed-voice']:.1f}s) "
                f"record-drops={change['record']} picker-drops={change['picker']} "
                f"picker-jobs={change['jobs-dropped']}/{change['jobs-skipped']} gc-slow={gc_slow} "
                f"loop-lag={self.loop_lag_max:.2f}s{recording} "
                f"{self._picker_health()}"
                f"problem={self.problem or '-'}")
        self.round_max = 0.0
        self.loop_lag_max = 0.0
        # Reading every process costs ~50 ms: off the event loop, which
        # paces the listeners' sound.
        if self.loop is not None and self.loop.is_running():
            self.loop.run_in_executor(None, self._health_log, line)
        else:
            self._health_log(line)

    def _lost_step(self) -> float:
        """Seconds of sound the capture newly lost since the last call: the
        rise of lost_seconds() over its highest reading so far (the reading
        is wall time less samples, and wobbles by 0.1 s). A reopened capture
        counts from zero. Adds to the session's total."""
        capture = self.capture
        try:
            if not hasattr(capture, "lost_seconds"):
                return 0.0
            value = float(capture.lost_seconds())
        except Exception:  # noqa: BLE001 - a closing device: nothing to say this time
            return 0.0
        if capture is not self.lost_capture:
            self.lost_capture, self.lost_high = capture, 0.0
        rise = max(0.0, value - self.lost_high)
        self.lost_high = max(self.lost_high, value)
        self.lost_session += rise
        return rise

    def _walks_health(self) -> str:
        """walks=: how paltalk_ui read the window since the last line
        (whole, in parts, partly, by the slow walk, not at all); "-" when
        paltalk_ui does not count them."""
        try:
            walks = getattr(pt, "walks", None)
            if not isinstance(walks, dict):
                return "-"
            now = {key: int(walks.get(key, 0)) for key in ("whole", "parts", "partial", "slow", "none")}
            before, self.walks_prev = self.walks_prev, now
            return "/".join(f"{key}:{value - before.get(key, 0) if value >= before.get(key, 0) else value}"
                            for key, value in now.items())
        except Exception:  # noqa: BLE001 - the line matters more than this part of it
            return "-"

    def _log_audio_events(self) -> None:
        """Each loss of captured sound and each underrun, logged with the
        time it happened. The sound threads only note them (audio_io); this
        runs on the main loop, once a second."""
        events = getattr(getattr(self.capture, "losses", None), "events", None)
        for _ in range(20):  # a bound: never a flood of lines
            if not events:
                break
            at, seconds, frames = events.popleft()
            # `at` is the first callback after the hole: the sound that went is just before it.
            log(f"[audio] capture lost {seconds:.2f} s of sound just before {_clock(at)} ({frames / 48_000:.1f} s into the capture)")
        for who, buffer in (("listener", self.room_audio), ("youtube", getattr(self.programme, "buffer", None))):
            problem = getattr(buffer, "problem", None)
            if problem and buffer not in self.stretch_failed:
                self.stretch_failed.append(buffer)
                log(f"[audio] the {who} sound's stretch over the server's freezes failed ({problem}): the plain buffer from now on")
            times = getattr(buffer, "underrun_times", None)
            if not times:
                continue
            taken = [times.popleft() for _ in range(len(times))]
            more = f" and {len(taken) - 8} more" if len(taken) > 8 else ""
            log(f"[audio] {who} underrun at {', '.join(_clock(at) for at in taken[:8])}{more}")

    async def watch_health(self, every: float = 1.0) -> None:
        """The health line on its own clock, and the sound's losses and
        underruns as they happen. The line used to be written at the end of
        a watch_room round: on 14 November rounds of 60 s and more left
        lines up to 155 s apart. (watch_room still asks for it; one line a
        minute is written whoever asks first.)"""
        while True:
            await asyncio.sleep(every)
            try:
                self._log_audio_events()
                self._health(time.time())
            except Exception as error:  # noqa: BLE001 - watch_room's own call still writes the line
                if time.time() - self.health_failed_at > 600:
                    self.health_failed_at = time.time()
                    log(f"[health] not written from its own clock ({error!r})")

    def _health_log(self, line: str) -> None:
        try:
            procs = self._process_cpu()
        except Exception as error:  # noqa: BLE001 - the line matters more than this part of it
            procs = f"? ({type(error).__name__})"
        log(f"{line} procs={procs or '-'}")

    def _process_cpu(self) -> str:
        """Each watched program's share of the whole machine since the last
        line ("paltalk:12%"), from its processor time; a program started
        since then counts from its start."""
        now, wall = time.monotonic(), time.time()
        totals: dict[str, float] = {}
        seen: dict[int, tuple[float, float]] = {}
        # Names first (cheap); processor times only for the few watched.
        for proc in psutil.process_iter(["name"]):
            name = (proc.info.get("name") or "").lower()
            if name not in HEALTH_PROCESSES:
                continue
            try:
                times = proc.cpu_times()
                created = proc.create_time()
            except psutil.Error:
                continue
            used = times.user + times.system
            seen[proc.pid] = (used, now)
            before = self.proc_prev.get(proc.pid)
            if before is not None:
                totals[name] = totals.get(name, 0.0) + (used - before[0]) / max(1e-6, now - before[1])
            elif self.proc_read_at and created > self.proc_read_at:
                totals[name] = totals.get(name, 0.0) + used / max(1e-6, wall - created)
        self.proc_prev, self.proc_read_at = seen, wall
        cores = psutil.cpu_count() or 1
        return ",".join(f"{name.removesuffix('.exe')}:{100 * share / cores:.0f}%" for name, share in sorted(totals.items()))

    async def _send_cue(self, stage: str, text: str, generation: int | None = None,
                        cue_id: str | None = None, created_at: float | None = None) -> bool:
        """To the platform's cue list (the one source of truth); also to the
        staging test page's log. True only once the platform answered 200
        or 201 - the cue is on the platform - so a caller moves its own
        state (the stage, the dua) on that alone. One id across the tries
        (the platform dedups), CUE_BACKOFF between tries the network, a 429
        or a 5xx failed; 401/403 (the token) and 404 stop it; and it is
        dropped unposted once its generation, the lease or the room is gone.

        The cue is on its way (_being_sent) from before the staging call's
        await, not after it: a picker stage and a typed cue for the same
        stage arriving together (at a session's start, what the picker heard
        before it and the host's cue on screen at the join) were both posted
        (15 November review)."""
        if not self.platform_cues:
            await self._stage_log(text)
            return False
        if stage != "dua" and self.dua_shown and text.startswith("heard:"):
            await self._stage_log(text)
            log(f"[picker] {stage} ignored: the dua is on")
            return False
        generation = self.generation if generation is None else generation
        cue_id = cue_id or str(uuid.uuid4())
        self._remember_cue(cue_id, stage, text, created_at or time.time(), generation)
        self.sending.add(cue_id)
        try:
            await self._stage_log(text)
            if stage != "dua" and self.dua_shown:  # (shown while the staging call was out)
                if not text.startswith("heard:"):
                    # A host's typed cue after the dua was shown: the dua was not
                    # the end after all - the host's word wins.
                    log(f"cue {stage} after the dua was shown: the host's cue wins")
                    self.dua_shown = False
                else:
                    log(f"[picker] {stage} ignored: the dua is on")
                    self._forget_cue(cue_id)
                    return False
            return await self._post_cue(stage, cue_id, generation)
        finally:
            self.sending.discard(cue_id)

    async def _stage_log(self, text: str) -> None:
        try:
            await self.worker.call("POST", "/api/stage", {"stage": text[:80], "origin": "paltalk"})
        except Exception:  # noqa: BLE001 - the staging log is only for the test page
            pass

    async def _post_cue(self, stage: str, cue_id: str, generation: int) -> bool:
        self.last_cue_from_room = time.time()
        why = ""
        for attempt in range(len(CUE_BACKOFF) + 1):
            stale = self._stale(generation)
            if stale == "no lease" and self.carrying:
                stale = await self._wait_for_lease(stage, generation)
            if stale:
                log(f"cue {stage} dropped (stale: {stale})")
                self._forget_cue(cue_id)
                return False
            status, why = await asyncio.to_thread(self.platform_cues.post, stage, cue_id)
            if status in (200, 201):
                log(f"cue {stage} on the platform{f' (try {attempt + 1})' if attempt else ''}")
                self._forget_cue(cue_id)
                self._forget_stage(stage)
                self._platform_answered()
                return True
            if status == 409 and why in ("behind", "stale session"):
                # A Zikr is live and the platform would not take this cue:
                # never the "no Zikr: start one" path below.
                log(f"cue {stage} refused by the platform: {why}")
                self._forget_cue(cue_id)
                return False
            if status == 409 and stage == "dua":
                log("dua cue: no Zikr live on the platform")
                self._forget_cue(cue_id)
                return False
            if status == 409 and attempt == 0 and time.time() - self.dua_at > 600:
                # A host's cue means Zikr is on, though the platform has none
                # live (the room opened early, or stayed open after a dua).
                log(f"cue {stage} with no Zikr on the platform: starting one")
                self._clear_dua()
                self.platform_live = False
                self.last_start_try = 0.0
                await self._start_now(f"a cue ({stage})")
                if self.platform_live:
                    generation = self.generation  # this cue began the session: it is not stale to it
                continue
            if status in (401, 403):
                self._token_refused(f"cue {stage}")
                self._forget_cue(cue_id)
                return False
            if status in (404, 409):
                log(f"cue {stage} refused by the platform ({status}): {why}")
                self._forget_cue(cue_id)
                return False
            if attempt == len(CUE_BACKOFF):
                break
            # 0 (the network), 429, a 5xx: the platform may take it in a moment.
            log(f"cue {stage} not taken ({status} {why}): again in {CUE_BACKOFF[attempt]} s")
            await asyncio.sleep(CUE_BACKOFF[attempt])
        log(f"cue {stage} not delivered in {len(CUE_BACKOFF) + 1} tries ({why}); kept for a restart to send")
        return False

    async def _wait_for_lease(self, stage: str, generation: int) -> str | None:
        """The lease lapsed because the Worker did not answer: the cue waits
        for it (LEASE_GRACE at most) rather than being lost or sent by a
        relay that may no longer hold it. Why it is stale after, or None."""
        log(f"cue {stage} waits: the lease has not been renewed (no answer from the Worker)")
        for _ in range(int(LEASE_GRACE) + 5):
            await asyncio.sleep(1)
            stale = self._stale(generation)
            if stale != "no lease" or not self.carrying:
                return stale
        return self._stale(generation)

    # MARK: - Room audio -> SFU

    async def publish_room(self) -> None:
        """The room's sound to the SFU while a Zikr is live (or being
        started) on the platform. Before that the room can sit open for
        hours, and the websites would offer a Join that leads nowhere."""
        while True:
            # Without the platform (sound-only tests) the room is sent whenever the relay is in it.
            live = (self.platform_is_live or self.platform_live) if self.platform_cues else True
            # `carrying`, not has_lease: a lease the Worker has not answered for
            # a few seconds is no reason to cut the listeners off (12 Nov).
            want = self.publish_audio and self.carrying and bool(self.joined) and self.mode != "app" and live
            if want and self.pub_pc is None:
                try:
                    self.pub_pc, self.pub_session = await publish(self.worker, BufferTrack(self.room_audio), self.track_name)
                    log("publishing the room's audio")
                except Exception as error:  # noqa: BLE001
                    log(f"publish failed: {error}")
                    self.pub_pc = None
            if self.pub_pc is not None and (not want or self.pub_pc.connectionState in ("failed", "closed")):
                if self.pub_session:
                    try:
                        await self.worker.call("POST", "/api/source", {"source": "paltalk", "sessionId": self.pub_session, "relayId": self.id, "live": False})
                    except Exception:  # noqa: BLE001
                        pass
                await self.pub_pc.close()
                self.pub_pc, self.pub_session = None, None
                log("stopped publishing the room's audio")
            if self.pub_pc is not None:
                try:
                    await self.worker.call("POST", "/api/source", {"source": "paltalk", "sessionId": self.pub_session,
                                                                   "trackName": self.track_name, "relayId": self.id, "by": self.id})
                except ApiError as error:
                    log(f"source heartbeat refused: {error}")
                except Exception:  # noqa: BLE001
                    pass
            await asyncio.sleep(3)

    # MARK: - App broadcast -> Paltalk mic

    async def carry_app(self) -> None:
        while True:
            active = self.state.get("active") or {}
            on_air_app = self.has_lease and active.get("source") == "app"
            self.mode = "app" if on_air_app else ("paltalk" if self.joined else "idle")
            key = f"{active.get('sessionId')}/{active.get('trackName')}" if on_air_app else None
            if key != self.pull_key or (self.pull_pc is not None and self.pull_pc.connectionState == "failed"):
                await self._drop_pull()
                if key:
                    try:
                        self.pull_pc, track = await pull(self.worker, active["sessionId"], active["trackName"])
                        targets = [self.app_audio] + ([self.programme.buffer] if self.programme else [])
                        self.pull_task = asyncio.ensure_future(drain(track, *targets))
                        self.pull_key = key
                        log("carrying the app broadcast")
                    except Exception as error:  # noqa: BLE001
                        log(f"could not pull the app broadcast: {error}")
            if not self.listen_only and self.joined:
                if on_air_app and not self.mic_held:
                    self.mic_held = await asyncio.to_thread(pt.RoomWriter().press_mic)
                    log("mic taken" if self.mic_held else "mic button not found")
                elif not on_air_app and self.mic_held:
                    await asyncio.to_thread(pt.RoomWriter().press_mic)
                    self.mic_held = False
                    log("mic released")
            await asyncio.sleep(1)

    async def _drop_pull(self) -> None:
        if self.pull_task:
            self.pull_task.cancel()
            self.pull_task = None
        if self.pull_pc is not None:
            await self.pull_pc.close()
            self.pull_pc = None
        self.pull_key = None
        self.app_audio.clear()

    async def post_cues(self) -> None:
        """App-origin cues into the room's chat (test room only)."""
        while True:
            stages = self.state.get("stages") or []
            if stages and self.posted_seq == 0:
                self.posted_seq = stages[-1]["seq"]  # do not replay history at start
            for event in stages:
                if event["seq"] <= self.posted_seq:
                    continue
                self.posted_seq = event["seq"]
                if self.listen_only or not self.joined or not self.has_lease or event["origin"] == "paltalk":
                    continue
                ok = await asyncio.to_thread(pt.RoomWriter().send_chat, event["stage"])
                log(f"posted cue {event['stage']!r}" if ok else f"cue {event['stage']!r} not confirmed in chat")
            await asyncio.sleep(1)

    async def mirror_platform_stage(self) -> None:
        """Cues called in the app (the platform's one cue list) into the
        room's chat, so Paltalk follows the app as the app follows Paltalk.
        A cue the relay itself just carried from the room is not echoed."""
        url = f"{self.cfg.get('PLATFORM_URL', 'https://darul-irfan-platform.wajidmahmoodali1984-e23.workers.dev').rstrip('/')}/v1/public/sheikh-stage"
        seen_at: str | None = None
        while True:
            await asyncio.sleep(5)
            if self.listen_only or not self.joined or not self.has_lease or self.halqah != "our-sheikh":
                continue
            try:
                data = await asyncio.to_thread(_get_json, url)
            except Exception:  # noqa: BLE001 - the network; next round
                continue
            stage = data.get("stage") or {}
            at, title = stage.get("at"), stage.get("title")
            if seen_at is None:
                seen_at = at or ""  # do not replay what was there before
                continue
            if not at or at <= seen_at or not title:
                continue
            seen_at = at
            if time.time() - self.last_cue_from_room < 20:
                continue  # our own cue, back from the platform
            ok = await asyncio.to_thread(pt.RoomWriter().send_chat, title)
            log(f"app cue {title!r} posted in the room" if ok else f"app cue {title!r} not confirmed in chat")

    # MARK: - Who leads the Zikr
    #
    # The Sheikh, or a Khalifa-e-Majaz in his place (owner, 8 December): read
    # from the hosts' typed stage lines (leader.leader_of), told to the
    # platform, and laid as a heading on the stream's picture (_put_picture).
    # Never a wrong name: with none read, none is shown. Everything here
    # fails soft - said once, and the relay goes on as it did without a name.
    # The file leader-off.flag beside the relay turns it all off while running.

    def _leader_say(self, cause: str, message: str) -> None:
        """A line about the leader that would repeat: once for each cause."""
        if cause not in self.leader_said:
            self.leader_said.add(cause)
            log(message)

    def _leader_trouble(self, what: str, error: object) -> None:
        self._leader_say(what, f"[leader] {what} failed ({error!r}): the relay goes on without it")

    def _source_trouble(self, what: str, error: object) -> None:
        self._leader_say(f"source {what}", f"[source] {what} failed ({error!r}): the picture goes out without the box")

    def _last_cue_line(self) -> tuple[str, str] | None:
        """(sender, text) of the newest host's cue or Dua among the chat
        lines on screen at the last read, top to bottom (the follower's
        cache, as _last_cue_on_screen reads it). None when not known."""
        last, previous = None, ""
        for sender, text in list((getattr(self.chat, "read", None) or {}).values()):
            sender = (sender or "").strip() or previous
            previous = sender
            if sender.lower() in self.cue_hosts and (is_dua(text) or typed_stage(text)):
                last = (sender, text)
        return last

    def _read_leader(self, sender: str, text: str) -> None:
        """A host's stage line just read, the newest of its read: whose Zikr
        it says it is. A line that names no leader changes nothing - and so
        does an old line read as new (Paltalk rebuilt the chat: lines over
        ten minutes old come again), told by a newer stage line under it on
        screen: who led a quarter of an hour ago is not who leads now."""
        try:
            if leader_switch():
                return
            key = leader_of(sender, text, self.leader_accounts)
            if key is None:
                return
            newest = self._last_cue_line()
            if newest is not None and ((newest[0].lower(), " ".join(newest[1].lower().split()))
                                       != (sender.strip().lower(), " ".join(text.lower().split()))):
                if key != self.leader:
                    log(f"[leader] {sender}'s {text[:40]!r} names nobody: an old line read again"
                        f" ({newest[0]}'s {newest[1][:40]!r} is the newest on screen)")
                return
            self.leader_at = time.time()
            if key != self.leader:
                self.leader = key
                # Another name is not held back by the long wait after the
                # last one's refusal (still never two tries in LEADER_POST_EVERY).
                self.leader_retry_at = min(self.leader_retry_at, self.leader_at + LEADER_POST_EVERY)
                log(f"[leader] {key}: {sender}'s {text[:40]!r}")
        except Exception as error:  # noqa: BLE001 - the cue itself goes as ever
            self._leader_trouble("reading the leader from the chat", error)

    def _follow_leader(self, live: bool, entry) -> None:  # noqa: ANN001
        """follow_platform's look at the platform, for the leader's sake,
        before the relay takes the Zikr as live or not. A new session keeps
        a name only when a host's line said it under LEADER_FRESH ago (the
        line that started the session): an older one was the last session's.
        A relay with no name (started in mid-session) takes the one the
        platform has for the session. And a name the platform has not taken
        for this session is sent to it (_post_leader), one try at a time."""
        try:
            if leader_switch():
                # Switched off: no name is held, so none outlives the switch
                # (taken away, the relay goes on as after a restart).
                self.leader, self.leader_posted, self.leader_session = None, None, None
                return
            if not live:
                self.leader_session = None  # the next live look is a new session, whatever its name
                return
            entry = entry if isinstance(entry, dict) else {}
            session_id = str(entry["sessionID"]) if entry.get("sessionID") else None
            session = session_id or str(entry.get("startedAt") or "session")
            now = time.time()
            if session != self.leader_session:
                if self.leader is not None:
                    age = now - self.leader_at
                    if 0 <= age < LEADER_FRESH:  # (a clock set back makes no old name new)
                        log(f"[leader] {self.leader}: said {age:.0f} s before this session, kept for it")
                    else:
                        log(f"[leader] {self.leader} was said {age:.0f} s ago, before this session: no leader"
                            " until a host's line names one")
                        self.leader = None
                self.leader_posted = None
                self.leader_session = session
            if self.leader is None:
                theirs = entry.get("leader")
                theirs = theirs.get("key") if isinstance(theirs, dict) else None
                if theirs in LEADER_KEYS:
                    self.leader, self.leader_at = theirs, now
                    self.leader_posted = (theirs, session)
                    log(f"[leader] {theirs}: as the platform has it for this session")
                return
            if (self.platform_cues is None or not self.has_lease or self.leader_posting or now < self.leader_retry_at
                    or self.leader_posted == (self.leader, session)):
                return
            self.leader_retry_at = now + LEADER_POST_EVERY
            asyncio.ensure_future(self._post_leader(self.leader, session, session_id))
            self.leader_posting = True
        except Exception as error:  # noqa: BLE001 - no name rather than a wrong one
            self.leader, self.leader_posted = None, None
            self._leader_trouble("following the platform's session for the leader", error)

    async def _post_leader(self, key: str, session: str, session_id: str | None) -> None:
        """One try to tell the platform who leads `session`. It never
        raises; what was not taken, a later look of _follow_leader sends
        again - not before LEADER_ASK_AGAIN after an answer that will not
        change by itself."""
        try:
            status, why = await asyncio.to_thread(self.platform_cues.leader, key, session_id)
            if status in (200, 201):
                self.leader_posted = (key, session)
                self.leader_said = {cause for cause in self.leader_said if not cause.startswith("post")}
                self._platform_answered()
                log(f"[leader] {key} on the platform")
            elif status in (401, 403):
                self.leader_retry_at = time.time() + LEADER_ASK_AGAIN
                self._token_refused("the leader")
            elif status == 404:
                self.leader_retry_at = time.time() + LEADER_ASK_AGAIN
                self._leader_say("post 404", "[leader] the platform has no route for the leader yet (404):"
                                 f" asked again every {LEADER_ASK_AGAIN / 60:.0f} min")
            elif 400 <= status < 500 and status not in (408, 409, 429):
                self.leader_retry_at = time.time() + LEADER_ASK_AGAIN
                self._leader_say(f"post {status}", f"[leader] {key} refused by the platform ({status} {why}):"
                                 f" asked again every {LEADER_ASK_AGAIN / 60:.0f} min")
            else:
                # 409 (no Zikr live there yet, or another session), the network (0), a 5xx.
                self._leader_say(f"post {status} {why}", f"[leader] {key} not taken by the platform ({status} {why}):"
                                 f" tried again every few seconds")
        except Exception as error:  # noqa: BLE001 - only the name is missing
            self.leader_retry_at = time.time() + LEADER_ASK_AGAIN
            self._leader_say("post failed", f"[leader] telling the platform who leads failed ({error!r}):"
                             f" tried again every {LEADER_ASK_AGAIN / 60:.0f} min")
        finally:
            self.leader_posting = False

    def _picture_leader(self) -> str | None:
        """The leader whose heading the stream's picture carries now: the
        one named for the platform's live Zikr. None with no Zikr live, no
        name read, or leader-off.flag."""
        try:
            if not self.platform_is_live or leader_switch():
                return None
            return self.leader
        except Exception as error:  # noqa: BLE001 - a plain picture
            self._leader_trouble("the picture's heading", error)
            return None

    def _picture_source(self) -> str | None:
        """The "live from" box the stream's picture carries now: "app"
        while the app's broadcast is on air, "paltalk" while the relay is in
        the room; None otherwise, or under source-off.flag."""
        try:
            if source_switch():
                return None
            if self.mode == "app":
                return "app"
            return "paltalk" if self.joined else None
        except Exception as error:  # noqa: BLE001 - a picture without the box
            self._source_trouble("choosing the picture's box", error)
            return None

    def _picture_marks(self) -> tuple:
        """(the leader's heading, the "live from" box) a picture laid now is
        laid with (Strips.mark each)."""
        return (self.leader_strips.mark(self._picture_leader()),
                self.source_strips.mark(self._picture_source()))

    def _source_switch_line(self) -> str:
        """The start's line about the "live from" box: where the boxes and
        the switch are looked for, and what is missing of them now."""
        missing = [f"{key}.png" for key in SOURCE_KEYS if self.source_strips.mark(key) == (key, None)]
        return (f"[switches] where the Zikr comes from (the Paltalk room, or the app), in a box at the foot of the stream's "
                f"picture: {HERE / 'source-off.flag'} turns it off, looked at while running - {source_switch() or 'on'}; "
                f"boxes in {self.source_strips.folder}"
                + (f", not there: {', '.join(missing)} (those go out with no box)" if missing else ""))

    def _leader_switch_line(self) -> str:
        """The start's line about the leader, as the other switches have
        one: whose accounts name whom, where the headings and the switch
        are looked for, and what is missing of them now."""
        accounts = ", ".join(f"{name}={key}" for name, key in self.leader_accounts.items())
        unread = sorted(name for name in self.leader_accounts if name not in self.cue_hosts)
        missing = [f"{key}.png" for key in LEADER_KEYS if self.leader_strips.mark(key) == (key, None)]
        return (f"[switches] who leads the Zikr, from the hosts' stage lines ({accounts}), told to the platform and laid on the "
                f"stream's picture: {HERE / 'leader-off.flag'} turns it off, looked at while running - {leader_switch() or 'on'}; "
                f"headings in {self.leader_strips.folder}"
                + (f", not there: {', '.join(missing)} (those leaders go out with no heading)" if missing else "")
                + (f"; not among CUE_HOSTS, so their own lines name nobody: {', '.join(unread)}" if unread else ""))

    def _leader_health(self) -> str:
        """The health line's leader=: the name as the relay holds it ("-"
        for none), "(not on the platform)" until the platform has taken it
        for this session; "off" under leader-off.flag."""
        try:
            if leader_switch():
                return "off"
            if self.leader is None:
                return "-"
            taken = self.leader_posted == (self.leader, self.leader_session)
            return self.leader if taken else f"{self.leader}(not on the platform)"
        except Exception:  # noqa: BLE001 - only the health line
            return "?"

    # MARK: - Programme -> YouTube

    async def run_programme(self) -> None:
        """Keeps the YouTube/Facebook encoder up while the Halqah's Zikr is
        live on the platform (or the app is on air), with the stage picture
        re-captured whenever the stage changes."""
        if not self.programme:
            return
        url = f"{self.platform.rstrip('/')}/v1/public/live?ids={self.halqah}"
        platform_live = False
        session_key, title = "", ""
        # When the platform first said "not live" since it last said live:
        # YouTube's broadcast is completed only YOUTUBE_END_AFTER later
        # (12 Nov: a lease blip completed the broadcast and a new one was
        # made seconds later - 4 broadcasts in 7 minutes).
        off_since: float | None = None
        # Every stage's picture drawn ahead, between sessions, so the first
        # session after a start has them all.
        threading.Thread(target=self._prepare_pictures, daemon=True).start()
        while True:
            try:
                data = await asyncio.to_thread(_get_json, url)
                entry = next((h for h in data.get("halqahs", []) if h.get("id") == self.halqah), {})
                platform_live = bool(entry.get("live"))
                if platform_live:
                    live_entry = entry.get("live") or {}
                    session_key = str(live_entry.get("sessionID") or live_entry.get("startedAt") or "session")
                    title = str(live_entry.get("title") or "")
                    off_since = None
                elif off_since is None:
                    off_since = time.time()
            except Exception:  # noqa: BLE001 - a network blip keeps the stream as it is
                pass
            on_air_app = (self.state.get("active") or {}).get("source") == "app"
            # A lease the Worker has not answered keeps the stream through
            # LEASE_GRACE; lost to another relay or past it, the encoder stops
            # but the broadcast is kept (youtube_for), so the lease coming back
            # carries on in the same broadcast.
            live = self.carrying and (platform_live or on_air_app)
            if live and self.youtube and self.youtube_for not in (None, "app", session_key or "app"):
                # A new session while the last one's broadcast was never
                # completed (its end fell inside a lease outage): end it first.
                log("[youtube] a new session: completing the last session's broadcast")
                await self._youtube_done()
            if live and not self.programme_live:
                # A session begins: any stage picture missing or old is drawn now.
                threading.Thread(target=self._prepare_pictures, daemon=True).start()
            self.programme_live = live
            if live:
                if self.youtube:
                    # The broadcast first, so YouTube has somewhere to put the
                    # picture when the encoder connects; the encoder never waits
                    # on the API (a Studio-made broadcast would still take it).
                    await self._youtube_live(session_key or "app", title)
                await self._show_ready_picture()
                if self.picture_shown is None:
                    # No picture drawn ahead for this stage (a custom Muraqaba,
                    # or none drawn yet): capture the live page, as before.
                    try:
                        picture = await asyncio.to_thread(self.picture.refresh)
                    except Exception as error:  # noqa: BLE001 - the previous picture stays on
                        log(f"[stage] picture not refreshed: {error!r}")
                        picture = None
                    if picture:
                        await self._put_picture(picture)
                self.programme.start()
            else:
                self.programme.stop()
                off = not (platform_live or on_air_app) and off_since is not None
                ended = off and time.time() - off_since >= YOUTUBE_END_AFTER
                if self.youtube and self.youtube_for and off and not ended and self._closed_for_good(off_since):
                    # The room closed and the platform took its dua: this
                    # "not live" is the session's end, not a blip to wait out.
                    log("[youtube] the room closed with its dua: completing the broadcast at the session's end")
                    ended = True
                if self.youtube and self.youtube_for and ended:
                    await self._youtube_done()
                if self.camera:  # between sessions: the Silsila's resting frame, never an old stage
                    await asyncio.to_thread(self.camera.set_picture, (HERE / "daily_zikr_frame.png").read_bytes())
            # The stage's own picture within half a second of the stage
            # changing (the relay's own cue moves platform_stage at once).
            for _ in range(10):
                await asyncio.sleep(0.5)
                if live:
                    await self._show_ready_picture()

    def _closed_for_good(self, off_since: float) -> bool:
        """The platform's "not live" came after it took the closed room's
        dua, the relay has not been in the room since, and that was within
        YOUTUBE_CLOSED_FOR: the broadcast need not wait YOUTUBE_END_AFTER."""
        try:
            return bool(self.closed_dua_at and not self.joined and off_since >= self.closed_dua_at
                        and time.time() - self.closed_dua_at < YOUTUBE_CLOSED_FOR)
        except Exception:  # noqa: BLE001 - then the usual wait
            return False

    def _prepare_pictures(self) -> None:
        try:
            self.picture.prepare()
        except Exception as error:  # noqa: BLE001 - the live capture still works
            log(f"[stage] ready pictures failed: {error!r}")

    async def _show_ready_picture(self) -> None:
        """The current stage's picture drawn ahead of time, on the stream as
        soon as the stage changes; picture_shown is None when there is none
        for it (the live page is captured instead). The picture on the
        stream is laid again when the leader changed though the stage did
        not (_leader_on_picture)."""
        stage = self.platform_stage if self.platform_is_live else None
        if stage != self.picture_stage:
            self.picture_stage, self.picture_since = stage, time.time()
        try:
            png = self.picture.ready(stage, time.time() - self.picture_since)
        except Exception:  # noqa: BLE001 - a file being written; the next look finds it
            png = None
        if png is None:
            self.picture_shown = None
        elif png is not self.picture_shown:
            self.picture_shown = png
            await self._put_picture(png)
            log(f"[stage] picture: {stage or 'before the first stage'} (drawn ahead)")
            return
        await self._leader_on_picture()

    async def _put_picture(self, raw: bytes) -> None:
        """A stage picture to the stream (and Paltalk's camera), under the
        leader's heading while a leader is named (leader.Strips, in a thread:
        the event loop paces the listeners' sound). Whatever fails, the
        picture goes out as it came. The "live from" box goes on after it, at
        the foot (_picture_source). What was given, and the heading and box
        it went out under, are kept: _leader_on_picture lays it again when
        either changes."""
        picture, mark, box = raw, None, None
        try:
            key = self._picture_leader()
            mark = self.leader_strips.mark(key)
            if key is not None:
                picture = await asyncio.to_thread(self.leader_strips.apply, raw, key)
        except Exception as error:  # noqa: BLE001 - the picture as it came
            picture = raw
            self._leader_trouble("laying the leader's heading on the picture", error)
        try:
            # The "live from" box, at the foot: never over the heading (the
            # page keeps the rows under the leader's line for it).
            source = self._picture_source()
            box = self.source_strips.mark(source)
            if source is not None:
                picture = await asyncio.to_thread(self.source_strips.apply, picture, source)
        except Exception as error:  # noqa: BLE001 - the picture without the box
            self._source_trouble("laying the \"live from\" box on the picture", error)
        self.stream_raw, self.stream_mark = raw, (mark, box)
        self.programme.set_picture(picture)
        if self.camera:
            await asyncio.to_thread(self.camera.set_picture, picture)

    async def _leader_on_picture(self) -> None:
        """The picture on the stream again, when it went out under another
        heading than the leader's now: another host leads, a heading's file
        was replaced, or leader-off.flag came or went - or under another
        "live from" box (the app went on or off the air, the relay left or
        joined the room, source-off.flag). The stage is the same, so nothing
        else would lay it again."""
        raw = self.stream_raw
        if raw is None:
            return
        try:
            marks = self._picture_marks()
        except Exception as error:  # noqa: BLE001 - the picture stays as it is
            self._leader_trouble("looking at the leader's heading", error)
            return
        if marks != self.stream_mark:
            before = self.stream_mark if isinstance(self.stream_mark, tuple) and len(self.stream_mark) == 2 else (None, None)
            try:
                await self._put_picture(raw)
            except Exception as error:  # noqa: BLE001 - the picture stays as it is, and is not tried for this change again
                self.stream_mark = marks
                self._leader_trouble("laying the stream's picture again", error)
                return
            mark, box = marks
            if mark != before[0]:
                log(f"[leader] the stream's picture laid again: {mark[0] if mark else 'no leader'}")
            if box != before[1]:
                log(f"[source] the stream's picture laid again: {box[0] if box else 'no box'}")

    async def _youtube_live(self, session_key: str, title: str) -> None:
        """The session's broadcast made (or found again) and, every 30 s,
        looked at: ready -> live once the stream is active; the lifecycle
        goes to the health line. API trouble is logged once a minute and
        never stops the encoder."""
        now = time.time()
        try:
            if self.youtube_for != session_key:
                await asyncio.to_thread(self.youtube.ensure, session_key, title or None)
                self.youtube_for = session_key
                self.youtube_life = "created"
                log(f"[youtube] this session's broadcast: {self.youtube.watch_url()}")
            # Every 30 s until it is live, then every 5 minutes: one quota
            # unit a look, and a live broadcast needs no watching.
            if now - self.youtube_checked_at >= (60 if self.youtube_life == "live" else 30):
                self.youtube_checked_at = now
                life = await asyncio.to_thread(self.youtube.go_live_if_ready)
                if life != self.youtube_life:
                    log(f"[youtube] broadcast {life}")
                self.youtube_life = life
                if life in ("complete", "revoked", "gone") and self.youtube_remade < 3:
                    # Ended by YouTube during the session: carry on in a new one.
                    self.youtube_remade += 1
                    log(f"[youtube] the broadcast ended during the session: a new one ({self.youtube_remade})")
                    self.youtube_for = None
        except Exception as error:  # noqa: BLE001 - the API; the encoder runs regardless
            if now - self.youtube_warned_at > 60:
                self.youtube_warned_at = now
                log(f"[youtube] {error}")
            self.youtube_life = "error"

    async def _youtube_done(self) -> None:
        try:
            await asyncio.to_thread(self.youtube.complete)
        except Exception as error:  # noqa: BLE001
            log(f"[youtube] could not complete the broadcast: {error}")
        self.youtube_for, self.youtube_life = None, "-"
        self.youtube_remade = 0

    # MARK: - Start

    async def open_devices(self) -> None:
        """Opens the cables, retrying: at sign-in Windows' audio service can
        come up a few seconds after the relay."""
        warned = False
        while True:
            # A Remote Desktop connection hides the server's own devices
            # (only "Remote Audio" remains) and the open streams die; when
            # the session returns to the console the cable comes back under
            # new device numbers. Start PortAudio over and reopen.
            dead = [s for s in (self.capture, self.mic_out) if s is not None and not s.stream.active]
            if dead:
                import sounddevice as sd
                for device in (self.capture, self.mic_out):
                    if device is not None:
                        try:
                            device.close()
                        except Exception:  # noqa: BLE001
                            pass
                self.capture = self.mic_out = None
                sd._terminate()
                sd._initialize()
                warned = False
                self.devices_changed_at = time.time()
                log("audio devices changed; reopening the cables")
            if self.capture is None:
                try:
                    self.capture = DeviceInput(self.capture_name, self.room_audio, tap=self._tap)
                    log(f"capturing the room from {self.capture_name!r}")
                except Exception as error:  # noqa: BLE001
                    if not warned:
                        log(f"room capture unavailable (retrying): {error}")
                    self.problem = self.problem or "room audio cable not available"
            if not self.listen_only and self.mic_out is None:
                try:
                    self.mic_out = DeviceOutput(self.mic_name, self.app_audio)
                    log(f"app broadcast plays into {self.mic_name!r}")
                except Exception as error:  # noqa: BLE001
                    if not warned:
                        log(f"mic cable unavailable (retrying): {error}")
            warned = True
            await asyncio.sleep(10)

    # MARK: - Audio picker (the stage from the room's sound)

    def _feed_picker(self) -> None:
        """48 kHz stereo blocks from the room's cable -> 16 kHz mono."""
        while True:
            block = self.picker_audio.get()
            if self.picker_drops > self.picker_drops_logged and time.time() - self.picker_drops_logged_at > 60:
                log(f"[picker] {self.picker_drops - self.picker_drops_logged} blocks of sound dropped: the picker is behind")
                self.picker_drops_logged, self.picker_drops_logged_at = self.picker_drops, time.time()
            mono = block.astype(np.float32).mean(axis=1)
            mono = mono[: len(mono) // 3 * 3].reshape(-1, 3).mean(axis=1)
            samples16 = mono.astype(np.int16)
            try:
                self.picker.feed(samples16)
            except Exception as error:  # noqa: BLE001 - the typed cues still carry the stage
                log(f"[picker] {error}")

    def _record(self) -> None:
        """The session recording's own thread: 48 kHz stereo -> 16 kHz mono
        WAV, whatever the picker is doing. Every block goes to the recorder,
        which keeps the last PREROLL s while nothing is recorded (a recording
        from the join starts with what was heard before it)."""
        while True:
            block = self.record_audio.get()
            recorder = self.recorder
            feed = getattr(recorder, "feed", None)
            if feed is None and getattr(recorder, "file", None) is None:
                continue  # a recorder without a pre-roll, between sessions
            mono = block.astype(np.float32).mean(axis=1)
            mono = mono[: len(mono) // 3 * 3].reshape(-1, 3).mean(axis=1).astype(np.int16)
            if feed is not None:
                feed(mono, time.time())
            else:
                recorder.write(mono)

    def _chat_fast_health(self) -> str:
        """The chat's own read in the health line: its mode, how long the last
        read took over how many controls, and reads/misses since the last line."""
        mode = chat_fast_mode(self.cfg)
        if mode == "off":
            return "chat-fast=off "
        now = dict(pt.chat_fast)
        last = getattr(self, "chat_fast_last", {"reads": 0, "misses": 0})
        self.chat_fast_last = now
        return (f"chat-fast={mode}({now['seconds']:.2f}s/{now['controls']}, "
                f"{now['reads'] - last['reads']} reads, {now['misses'] - last['misses']} misses) ")

    def _picker_health(self) -> str:
        """The picker's part of the health line: its call model, and how long
        its last call checks took (the 15 s target holds while a check takes
        under about 8 s)."""
        picker = self.picker
        if not picker:
            return ""
        times = sorted(getattr(picker, "check_seconds", []) or [])
        checks = f"{times[len(times) // 2]:.1f}/{times[-1]:.1f}s" if times else "-"
        model = "ok" if getattr(picker, "scorer", None) is not None else ("MISSING" if getattr(picker, "load_problem", None) else "loading")
        own = ""
        if getattr(self, "follower_own", False):
            # Its own process: how much sound it has still to read, and how many times it was started.
            own = f" follower=own(behind {getattr(picker, 'behind', 0.0):.1f}s, starts {getattr(picker, 'starts', 0)})"
        return f"call-model={model} call-check={checks}{own}{' picker=shadow' if getattr(self, 'picker_shadow', False) else ''} "

    def _picked(self, stage: str | None, why: str) -> bool | None:
        """From the picker's thread: a stage it heard, or why it gave none.
        The cue goes to the platform on the event loop, fenced by this
        moment's generation; the stage is this relay's own once the
        platform has the cue (_heard), not before. Returns False when the
        stage is refused as behind (the picker then follows the platform).
        The picker's "raabta" is the return to the 1st Latifa: checked in
        the order as the return, posted as "latifa-1"."""
        if stage is None:
            log(f"[picker] {why}")
            return None
        # `carrying`: during a lease lapse the cue waits for the lease in
        # _send_cue, like a typed one, rather than being lost.
        if not (self.carrying and self.joined and self.platform_is_live) or self.mode == "app":
            if stage not in PHASES:  # the room's silence between sessions says nothing
                log(f"[picker] heard {stage} ({why}) but no Zikr is being relayed")
            return None
        if self.dua_shown:
            log(f"[picker] heard {stage} ({why}) during the dua: ignored")
            return None
        cue_stage = self.cfg.get("SHAJRA_STAGE_ID", "shajra") if stage == "shajra" else platform_id(stage)
        if self._being_sent(cue_stage):
            log(f"[picker] heard {stage} ({why}): its cue is on its way already")
            return None
        if stage == RETURN and self.platform_stage == cue_stage:
            log(f"[picker] heard the return ({why}): {cue_stage} is on the platform already")
            return None
        # Never a stage behind the last one: the platform's stage changes
        # only once the platform has the cue (about a second), so the stage
        # the picker gave is kept here at once and checked too (12 November
        # Tahajjud: Ahadiyat, then the 1st Latifa a second later from a
        # second reading, then Ahadiyat again 96 s on).
        last = getattr(self, "picked", None)  # (stage, when, generation)
        if last and (last[2] != self.generation or time.time() - last[1] > 60):
            last = None
        behind_of = last[0] if last else self.platform_stage
        if stage in ORDER and behind_of and not ahead(stage, behind_of):
            log(f"[picker] {stage} dropped: behind the stage ({behind_of}) ({why})")
            return False
        if getattr(self, "picker_shadow", False):
            log(f"[picker] shadow: would post {cue_stage} ({stage}): {why}")
            return None
        if stage in ORDER:
            self.picked = (stage, time.time(), self.generation)
        elif stage in (WAITING, BAYAN) and last:
            # The follower took back what it gave (a 1st Latifa from the room's
            # sound alone, then the real opening began: 21, 22 and 28 November,
            # when the Tasbih that followed was refused as "behind" that 1st
            # Latifa and the opening never shown). The order starts again from
            # this phase; the platform's own forward-only rule still holds.
            self.picked = (stage, time.time(), self.generation)
        log(f"[picker] {stage}{f' (posted as {cue_stage})' if cue_stage != stage else ''}: {why}")
        generation = self.generation
        if self.loop:
            self.loop.call_soon_threadsafe(lambda: asyncio.ensure_future(self._heard(stage, cue_stage, generation)))
        return None

    async def _heard(self, stage: str, cue_stage: str, generation: int) -> None:
        if await self._send_cue(cue_stage, f"heard: {stage}", generation):
            self.platform_stage, self.stage_set_at = platform_id(stage), time.time()
            self.heard_at[stage] = self.heard_at[cue_stage] = time.time()
        elif (getattr(self, "picked", None) or (None,))[0] == stage:
            self.picked = None  # never on the platform: the order is checked against the platform's stage again

    async def follow_platform(self) -> None:
        """The platform's live state and current stage: where the picker
        steps from, and what makes a typed cue unnecessary."""
        url = f"{self.platform.rstrip('/')}/v1/public/live?ids={self.halqah}"
        while True:
            try:
                data = await asyncio.to_thread(_get_json, url)
                entry = next((h for h in data.get("halqahs", []) if h.get("id") == self.halqah), {})
                live = bool(entry.get("live"))
                live_entry = entry.get("live")
                self._set_session(live_entry.get("sessionID") if live and isinstance(live_entry, dict) else None)
                # Before the Zikr is taken as live below: a name held from
                # the last session is never shown with this one.
                self._follow_leader(live, live_entry)
                self.platform_last_ended = ended_at(entry.get("lastEnded")) or self.platform_last_ended
                if live != self.platform_is_live:
                    log(f"[platform] Zikr {'live' if live else 'not live'}")
                    self._saw_live_change(live, time.time())
                    if not live and self.platform_is_live:
                        self.last_end_at = time.time()
                    if not live and self.platform_is_live and self.joined and not self.dua_given:
                        self.ended_in_room_at = time.time()
                    # Live first: the picker may give what it heard before
                    # the session the moment it is told (_new_session), and
                    # _picked posts only to a live Zikr.
                    self.platform_is_live = live
                    self._new_session(live)  # a session began or ended
                self.platform_is_live = live
                # Our own stage, just set, is newer than a read that may
                # predate it.
                if time.time() - self.stage_set_at > 8:
                    self.platform_stage = (entry.get("stage") or {}).get("stageID") if live else None
                if live and not self.pending_replayed and self.has_lease and self.joined:
                    self._replay_pending()  # once per run: cues this run is sending are skipped
            except Exception:  # noqa: BLE001 - the network; next round
                pass
            await asyncio.sleep(3)

    async def _typed_cue(self, stage: str, text: str, generation: int | None = None) -> None:
        """A host's typed cue is the backup: the picker leads. It is dropped
        when the stage is already on, was heard lately, is on its way, or
        lies behind the current one; otherwise it waits for the picker's
        reading first. The stage is this relay's own once the platform has
        the cue, not before."""
        generation = self.generation if generation is None else generation
        # A typed 1st Latifa after the 6th or the 7th is the return (the
        # picker may have missed the 7th's call; 11 November Daily).
        order_stage = RETURN if stage == "latifa-1" and self.platform_stage in ("latifa-6", "latifa-7") else stage
        # The picker gave this stage a moment ago (_picked) and its cue may
        # not be on its way yet (it goes through the event loop): that is
        # heard too (15 November review: both posted at a session's start).
        picked = getattr(self, "picked", None)
        just_picked = bool(picked and picked[2] == self.generation and time.time() - picked[1] < 60
                           and picked[0] in (order_stage, stage))
        # At once (10 November: the 15 s wait for the picker, on top of a
        # 10-19 s read of Paltalk's window, put every typed cue 30 s late).
        # Heard lately - unless the platform has since been put back behind
        # it by hand (12 December: a 7th Latifa given 39 s into the 6th was
        # taken back in the console, and the host's typed "7th" three
        # minutes later was dropped as "already heard", 223 s after it).
        heard_ago = time.time() - self.heard_at.get(stage, 0)
        taken_back = bool(heard_ago >= HEARD_SETTLED and self.platform_stage in ORDER and order_stage in ORDER
                          and self.platform_stage != platform_id(order_stage) and ahead(order_stage, self.platform_stage))
        if self.platform_stage == stage or (heard_ago < 300 and not taken_back) or self._being_sent(stage) or just_picked:
            log(f"typed cue {stage}: already heard")
            return
        if heard_ago < 300:
            log(f"typed cue {stage}: heard {heard_ago:.0f} s ago, but the platform was put back to {self.platform_stage} since: sent")
        if self.platform_stage and order_stage in ORDER and not ahead(order_stage, self.platform_stage):
            log(f"typed cue {stage}: behind the stage ({self.platform_stage})")
            return
        if await self._send_cue(stage, text, generation):
            self.platform_stage, self.stage_set_at = stage, time.time()
            if order_stage in ORDER:
                self.picked = (order_stage, time.time(), self.generation)  # the picker's next stage is checked against it

    async def run(self) -> None:
        log(f"relay {self.id} starting ({'listen-only' if self.listen_only else 'two-way'}; room {self.room!r})")
        try:
            # Where the switches are looked for, in full (a flag made in the
            # wrong place, or saved as .txt by Explorer, is seen from this line).
            log(f"[switches] {pt.switches()}")
        except Exception as error:  # noqa: BLE001 - only a log line
            log(f"[switches] not read ({error!r})")
        log(f"[switches] the listeners' sound played slower over the server's freezes, not with holes: "
            f"{HERE / 'elastic-off.flag'} (or ELASTIC=off) turns it off - {elastic_switch() or 'on'}")
        log(f"[switches] the chat read on its own every few seconds: {CHAT_FLAG} holding on, shadow or off "
            f"(or CHAT_FAST), looked at while running - {chat_fast_mode(self.cfg)}")
        log(f"[switches] the follower in a process of its own: {FOLLOWER_FLAG} (or FOLLOWER_PROCESS=0) keeps it "
            f"inside the relay's, read at the start - {follower_switch(self.cfg) or 'on'}")
        log(f"[switches] join tries only in the session windows, 2 h each (Tahajjud from Fajr less 1 h 30, Daily from Isha and"
            f" 1 h; Pakistan time at Munara) or with a Zikr live: {HERE / 'join-windows-off.flag'} (or JOIN_WINDOWS=off)"
            f" turns them off, looked at while running - {join_windows.switch() or 'on'}")
        try:
            log(self._leader_switch_line())
            log(self._source_switch_line())
        except Exception as error:  # noqa: BLE001 - only a log line
            log(f"[switches] the leader's not read ({error!r})")
        check_pywin32()
        self.loop = asyncio.get_running_loop()
        # Platform calls wait up to 10 s each; with the default six threads on
        # this two-core server an outage could queue the lease call behind them.
        self.loop.set_default_executor(concurrent.futures.ThreadPoolExecutor(max_workers=16))
        if self.camera:
            # Up for good: stopping it while Paltalk holds it hangs Paltalk.
            await asyncio.to_thread(self.camera.set_picture, (HERE / "daily_zikr_frame.png").read_bytes())
            await asyncio.to_thread(self.camera.start)
        await asyncio.gather(*(self._forever(job) for job in (
            self.follow_platform, self.open_devices, self.keep_lease, self.follow_state, self.report,
            self.watch_room, self.watch_session, self.publish_room, self.carry_app,
            self.post_cues, self.mirror_platform_stage, self.run_programme, self.watch_loop, self.watch_health,
            self.watch_joining_speaker, self.watch_chat)))

    async def watch_loop(self, every: float = 0.5) -> None:
        """How late the event loop wakes: it also paces the listeners' sound,
        so anything that blocks it (a UI walk, a picture) is heard as a gap.
        The health line's loop-lag= is the worst since its last line."""
        while True:
            started = time.perf_counter()
            await asyncio.sleep(every)
            self.loop_lag_max = max(self.loop_lag_max, time.perf_counter() - started - every)

    async def watch_joining_speaker(self, every: float = 1.0) -> None:
        """The speaker probe while joining, on its own: watch_room asks too,
        between its looks, but one look of a filling room took 100-136 s on
        16 November - the whole opening. This loop is never held up by a look
        (_speaker_while_joining says when a probe is due; `probing` keeps two
        from running at once)."""
        while True:
            await asyncio.sleep(every)
            try:
                await self._speaker_while_joining(time.time(), self.room_status)
            except Exception as error:  # noqa: BLE001 - the room loop's own probe and check remain
                log(f"[speaker] the probe while joining failed ({error!r})")
                await asyncio.sleep(10)

    async def _forever(self, job) -> None:
        """One of the relay's loops, started again if it fails: on 9 November
        one error in the stage picture ended the whole relay mid-Zikr."""
        while True:
            try:
                await job()
                return
            except Exception as error:  # noqa: BLE001 - the relay must outlive any one loop
                log(f"[relay] {job.__name__} failed ({error!r}); starting it again")
                await asyncio.sleep(5)

    def _tap(self, samples: np.ndarray) -> None:
        """While Paltalk is on air, the room is the programme's sound and
        what the audio picker listens to. The picker's queue is a second
        deep: when it falls behind, the oldest block goes (a stage read a
        minute late is no use; the sound itself goes on, untouched). The
        recording has its own queue: it never waits on the picker."""
        if self.recorder:
            try:
                self.record_audio.put_nowait(samples)
            except queue.Full:
                self.record_drops += 1
        if self.picker and self.mode != "app":
            block = samples.copy()
            try:
                self.picker_audio.put_nowait(block)
            except queue.Full:
                try:
                    self.picker_audio.get_nowait()
                except queue.Empty:
                    pass
                self.picker_drops += 1
                try:
                    self.picker_audio.put_nowait(block)
                except queue.Full:
                    pass
        if self.programme and self.mode != "app":
            self.programme.buffer.write(samples)


GC_SLOW: collections.deque = collections.deque(maxlen=1000)  # (thread, generation, ms) of long collections
_gc_started: dict[int, float] = {}


def _gc_watch(phase: str, info: dict) -> None:
    """Notes each garbage collection over GC_SLOW_MS and the thread that
    paid for it: a collection holds every thread, the sound callback's
    included (on 13 November up to 157 ms, in the callback itself too)."""
    thread = threading.get_ident()
    if phase == "start":
        _gc_started[thread] = time.perf_counter()
        return
    began = _gc_started.pop(thread, None)
    if began is None:
        return
    ms = (time.perf_counter() - began) * 1000
    if ms > GC_SLOW_MS:
        GC_SLOW.append((threading.current_thread().name, info.get("generation"), ms))


def main() -> int:
    # Started windowless (pythonw) by the scheduled task, so nothing covers
    # Paltalk on the screen: write the log ourselves, in UTF-8 for Urdu cues.
    if sys.stdout is None or "--log" in sys.argv:
        log_file = open(HERE / "relay.log", "a", encoding="utf-8", buffering=1)  # noqa: SIM115 - lives as long as the process
        sys.stdout = sys.stderr = log_file
    cfg = settings()
    export_switches(cfg)
    for name in ("WORKER_URL", "RELAY_KEY"):
        if not cfg.get(name):
            log(f"{name} is not set (relay.env)")
            return 2
    if len(sys.argv) > 1 and sys.argv[1] == "--dump-controls":
        pt.dump_controls(HERE / "paltalk_controls.txt")
        log("wrote paltalk_controls.txt")
        return 0
    # Everything loaded so far (aiortc, av, numpy, pywinauto) is never garbage:
    # keep it out of the full collections that stall the sound callback.
    gc.collect()
    gc.freeze()
    gc.callbacks.append(_gc_watch)
    asyncio.run(Relay(cfg).run())
    return 0


if __name__ == "__main__":
    sys.exit(main())
