"""The evaluation bench for a stage follower: it replays every recorded
session through a follower the way the relay runs it live, and grades every
stage the platform would have shown - the opening recitations and the 1st
Latifa as well as the later stages - against the hand-labelled truth
(relay-recordings/ground-truth/<key>.json), with the robustness variants a
live room brings.

    python tests/bench_follower.py                         # the current picker, inline, every labelled session
    python tests/bench_follower.py --all-variants          # + call-clip shifts, threaded at the server's speed,
                                                           #   dropouts, joining late, and the Bayans
    python tests/bench_follower.py --follower path/to/follower.py --all-variants
    python tests/bench_follower.py --calibrate             # this laptop's reading times -> the server's --slow
    python tests/bench_follower.py --grade-only            # grade the saved replays again (a truth file changed)
    python tests/bench_follower.py --selftest t13,d14      # this bench's replay against grade_truth.replay
    python tests/bench_follower.py --follower follower --holdout   # each session with FOLLOWER_HOLDOUT=<key>

Results: <out>/jobs/<variant>/<key>.json (every stage given, the platform's
stage over time, the grade), <out>/summary.json and <out>/summary.txt (the
printed tables). Default <out>: relay-recordings/follower-data/bench-<tag>.
A replay whose saved result was made by the same follower file with the same
settings is not run again (--fresh runs everything). A session whose truth
file is missing is skipped, and picked up by the next run once it is there.
Readings are cached by the clip's bytes in grade_truth's format, one file
per tag and recording (relay-recordings/follower-data/cache/<tag>-<key>.pkl),
safe for several processes at once; the default tag fingerprints the
follower's reading methods and PHRASES, so a changed reading never meets an
old cache - pass --tag yourself (a new one) whenever anything else that
changes a reading's value changes.

THE FOLLOWER INTERFACE
----------------------
A follower is a Python file (or a folder holding audio_picker.py, as the
relay's own) that defines what the relay imports from audio_picker:

  class Picker:
      Picker(on_stage, current_stage, inline=False, **optional)
          on_stage(stage: str | None, why: str) -> None | False
              The follower calls this with a stage to show, or with None and
              a line for the log, from the feeding thread or from its own
              threads. It returns False when the relay REFUSES the stage
              (relay_agent._picked: a stage in ORDER that is not ahead() of
              the stage last given - for 60 s - or else of the platform's):
              the stage is then not on the platform, and the follower should
              go by current_stage() again. It returns None otherwise: posted,
              or ignored (the return while the platform already shows the
              1st Latifa).
          current_stage() -> str | None
              The platform's stage as the relay last read it: the follower's
              own once posted (--ack seconds later in the threaded mode), a
              host's typed cue or a tap in the app; None before any stage.
          inline: True in replays and tests (every model reading runs at
              once, on the thread that feeds); False live (readings run on
              the follower's own worker thread or threads).
          The bench also passes threads=N when the constructor takes it.
      feed(samples)  16 kHz mono int16, any block size (live: 320 samples per
                     20 ms; this bench: 4800 inline, 8000 threaded).
      clock          seconds of sound fed so far: the bench times every stage by it.
      tahajjud       set by the relay per session (True: the Tahajjud, no Bayan).
      reset()        a new session (the bench makes a new Picker per replay).
      announce()     (optional; the relay calls it when present) the
                     platform's session has begun - INSTEAD of reset() when
                     the follower has listened since this join's reset():
                     give again, through on_stage, the stage (else the phase)
                     heard since then, only from evidence under 5 minutes old,
                     never a default phase.
      speaker_on()   (optional) the room's speaker is confirmed on, once per
                     join: Paltalk sends digital zero while a room is muted,
                     which is not the room beginning in silence. It may come
                     in the same loop turn as reset(), and mid-Zikr after a
                     rejoin, where it only marks the dropout as unheard.

  The relay's calling contract (relay_agent.py, 15 November review): it
  calls reset(), announce() and speaker_on() and sets tahajjud on its EVENT
  LOOP, which also paces the listeners' sound. Each must only set flags for
  the feeding thread to serve at its next frame (as the current picker's
  reset_due and announce_due) and return at once - never wait on a model
  lock or a reading (a call check takes 3-5 s on the server). A reset
  served later must keep the tahajjud value and the speaker_on() that the
  relay gave after it. announce() can also come seconds after a reset()
  (a restart into a live Zikr), and may call on_stage at once or from the
  feeding thread. (Not checked by this bench yet: a follower's own unit
  test should time announce() while a call check runs: under 50 ms.)

  Module level: ORDER, RETURN, ahead(stage, current), platform_id(stage)
  (the relay's order check imports them; a follower without them is checked
  with the current relay/audio_picker.py's), RATE = 16000, and optionally
  READINGS = ("transcribe", "score"): the Picker methods that are model
  readings - first argument the clip (np.ndarray), the value depending only
  on the clip and the other arguments. They are cached by the clip's bytes,
  and in the threaded mode each one takes the simulated server's time.

  Stage ids: the opening "tasbih", "istighfar", "shahadah", "taawwudh",
  "basmalah"; "latifa-1" .. "latifa-7"; the return to the 1st Latifa GIVEN
  AS "raabta" (the relay checks it as the return and posts "latifa-1"; a
  "latifa-1" given after a missed 7th is refused as behind the 6th);
  "ahadiyat", "maiyyat", "aqrabiyyat", "sair-kaaba", "rauza-athar",
  "masjid-nabawi", "shajra"; the phases "waiting", "bayan", "bayan-after".
  The relay checks only the stages in ORDER (the Tasbih, the Lataif, the
  return, the Muraqabat, the Shajra); the other opening stages and the
  phases are posted as given.

  Optional, for grade_truth's call-clip shift: Picker._check(burst),
  _queue, _judge, generation, and module CLIP_BEFORE and FRAME (the current
  picker has them). A follower without them gets the signal shift instead
  (--shift-mode signal: the whole recording N ms later or earlier, which
  moves the 100 ms frame grid against the sound); run the baseline the same
  way to compare like with like.

WHAT IS MEASURED
----------------
Per stage of the truth: the truth call time, the time the platform showed
the stage (inline: when the follower gave it; threaded: that plus --ack),
and the latency (shown - truth call). Verdicts: ok<=5s, ok<=10s, ok<=15s
(by the latency's size, either way), late (more than 15 s after), early
(more than 15 s before), missed (never shown, or shown only during another
stage's call: grade_truth's rule). Every other stage shown: wrong (during
another stage's call), spurious (no such call), backward (behind one shown
already), repeat, phase, catch-up (joined late: the stage in force when it
was shown); and the stages the relay dropped. Two tables: (i) the opening
and the 1st Latifa, (ii) the later stages (the 2nd Latifa to the Shajra, the
return graded as "raabta"); the phases (waiting, bayan, bayan-after) apart.
Calls grade_truth marks inaudible (INAUDIBLE, or "audible": false on a truth
call) are listed but not counted. The platform's stage is also compared with
the truth's over the Zikr (its first call to the end of the Shajra), second
by second: the share of the time it was right ("follow"), behind, ahead, a
phase, or nothing at all.

Variants (each a flag; --all-variants runs them all):
  plain         inline, as grade_truth (always, unless --no-plain)
  --shift-ms    0,-40,-20,30,60,100 as grade_truth: the call clips N ms later
  --threaded    the follower's own threads, the sound in real time x --speed,
                every reading taking the simulated server's time (--slow x
                this laptop's, from --calibrate: the server's call check is
                3.2 s on 4 threads), the platform showing a stage --ack s later
  --dropouts R  random 1-5 s of the sound zeroed, R per minute (seeded)
  --join-late   the replay starts at the 1st Latifa + 60 s and at
                --join-points seeded points in the Zikr with the platform
                showing nothing: the time until the platform is right, and
                whatever wrong it showed meanwhile
  --bayans      the Bayans alone (daily-20261110-bayan.wav, bayan-1, bayan-2,
                zikr-2): any Zikr stage given there is a false stage
  (15 Nov review)
  --join-threaded  the joins also at the server's speed (threaded, as --threaded)
  --restart     the relay restarted mid-Zikr: a fresh follower with the platform
                showing the stage posted last (30 s into the 4th Latifa; 10 s into
                the return, shown as "latifa-1"; 10 s into Maiyyat; 30 s into the
                5th Latifa with the platform still on the 4th)
  --noopen      the opening not heard: zeroed up to 0.4 s before the 1st Latifa's
                call (the Daily from 2 s before the Tasbih, the Tahajjud from the start)
  --kalimah     the 3rd Kalimah quoted in a Bayan: a session's own Tasbih pasted
                into its Bayan before the Zikr (graded as plain), and d13's into
                the Bayan recordings (graded as the Bayans)
  A stage shown more than 15 s early, and a phase shown inside the Zikr
  (waiting or bayan from its first call to the Shajra's end, bayan-after
  before the Shajra's call), are counted as wrong cards ("early", "phase").
  Signatures cover every module and parameter file of a follower folder.
"""
from __future__ import annotations

import argparse
import concurrent.futures
import hashlib
import importlib.util
import inspect
import json
import os
import pickle
import sys
import threading
import time
import traceback
import wave
import zlib
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))
import grade_truth as gt  # noqa: E402 - the truth, the replay's rules, the readings cache

RATE = 16_000
RELAY_DIR = HERE.parent / "relay"
RECORDINGS_DIR = gt.RECORDINGS_DIR
DATA_DIR = RECORDINGS_DIR / "follower-data"
KEYS = dict(gt.RECORDINGS)
KEYS.setdefault("t14", "tahajjud-20261114.wav")  # 14 November Tahajjud, session-20261114-185006 (18:50:06.034 NY)
BAYANS = {"b10": "daily-20261110-bayan.wav", "bayan-1": "bayan-1.wav", "bayan-2": "bayan-2.wav", "zikr-2": "zikr-2.wav"}
# The repo's test recordings are not in git (tests/recordings/.gitignore):
# looked for in this worktree, then in the iOS live-relay worktree beside it.
BAYAN_DIRS = [RECORDINGS_DIR, HERE / "recordings", DATA_DIR / "bayans",
              RECORDINGS_DIR.parent / "DarulIrfan-iOS-liverelay" / "Tools" / "LiveRelay" / "tests" / "recordings"]

OPENING = ["tasbih", "istighfar", "shahadah", "taawwudh", "basmalah"]
FIRST = OPENING + ["latifa-1"]                               # table (i)
LATER = [stage for stage in gt.SEQUENCE if stage not in FIRST]  # table (ii): latifa-2 .. shajra
PHASES = list(gt.PHASES)
BANDS = ((5.0, "ok<=5s"), (10.0, "ok<=10s"), (15.0, "ok<=15s"))
VERDICTS = ["ok<=5s", "ok<=10s", "ok<=15s", "late", "early", "missed"]
SHIFTS = [0, -40, -20, 30, 60, 100]  # grade_truth's: a change holds only if it holds at all of these
# The server's call check: 3.1-3.5 s median (3.2 most often), 4.3-5.0 s at
# most, on 4 threads (relay log 9-14 November, the health line's call-check=).
SERVER_CALL_SECONDS = 3.2
CALL_CLIP_SECONDS = 5.4  # the current picker's call clip: CLIP_BEFORE 0.3 + CLIP_AFTER 5.0 (+ under 0.1)
CALIBRATE_AS = {"score": "call", "transcribe": "talk"}  # which clips each reading is timed on
ABBR = {"tasbih": "tasbih", "istighfar": "istghf", "shahadah": "shahad", "taawwudh": "taawwd", "basmalah": "basmla",
        "latifa-1": "lat1", "latifa-2": "lat2", "latifa-3": "lat3", "latifa-4": "lat4", "latifa-5": "lat5",
        "latifa-6": "lat6", "latifa-7": "lat7", "raabta": "return", "ahadiyat": "ahad", "maiyyat": "maiy",
        "aqrabiyyat": "aqrab", "sair-kaaba": "sair", "rauza-athar": "rauza", "masjid-nabawi": "masjid",
        "shajra": "shajra", "waiting": "wait", "bayan": "bayan", "bayan-after": "after"}


def key_order(key: str) -> tuple:
    return (key[0] != "d", int(key[1:]) if key[1:].isdigit() else 99, key)


# MARK: - The follower

def load_follower(path: str | Path, name: str | None = None):
    """A follower module from a .py file, or a folder holding audio_picker.py
    (its folder goes on sys.path, so its own imports resolve, as in the relay)."""
    path = Path(path).resolve()
    if path.is_dir():
        path = path / "audio_picker.py"
    if str(path.parent) not in sys.path:
        sys.path.insert(0, str(path.parent))
    name = name or f"bench_follower_{path.stem}_{os.getpid()}"
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    module.__bench_path__ = str(path)
    return module


_RELAY_RULES: dict = {}


def relay_rules(module) -> dict:
    """The relay's order check takes ORDER, RETURN, ahead and platform_id from
    audio_picker: the follower's own, or the current relay's where it has none."""
    names = ("ORDER", "RETURN", "ahead", "platform_id")
    if not all(hasattr(module, name) for name in names) and "relay" not in _RELAY_RULES:
        _RELAY_RULES["relay"] = load_follower(RELAY_DIR / "audio_picker.py", "bench_relay_rules")
    rules = {name: getattr(module, name) if hasattr(module, name) else getattr(_RELAY_RULES["relay"], name)
             for name in names}
    rules["ORDER"] = list(rules["ORDER"])
    rules["own"] = [name for name in names if hasattr(module, name)]
    return rules


def reading_names(module) -> tuple:
    return tuple(getattr(module, "READINGS", ("transcribe", "score")))


def can_shift_clips(module) -> bool:
    picker = getattr(module, "Picker", None)
    return all(hasattr(picker, name) for name in ("_check", "_queue", "_judge")) and hasattr(module, "CLIP_BEFORE")


def fingerprint(module) -> str:
    """What a reading's value depends on, as far as can be seen: the reading
    methods' source, PHRASES and the Picker's defaults (its model names)."""
    parts = [repr(getattr(module, "PHRASES", None))]
    for name in reading_names(module):
        method = getattr(getattr(module, "Picker", None), name, None)
        if method is not None:
            try:
                parts.append(inspect.getsource(method))
            except (OSError, TypeError):
                parts.append(name)
    try:
        parts.append(str(inspect.signature(module.Picker)))
    except (TypeError, ValueError, AttributeError):
        pass
    return hashlib.sha1("\n".join(parts).encode("utf-8")).hexdigest()[:8]


def make_picker(module, on_stage, current_stage, inline: bool, threads: int | None = None):
    kwargs = {"inline": inline}
    if threads:
        try:
            if "threads" in inspect.signature(module.Picker).parameters:
                kwargs["threads"] = int(threads)
        except (TypeError, ValueError):
            pass
    return module.Picker(on_stage, current_stage, **kwargs)


def read_wav(path: str | Path) -> np.ndarray:
    with wave.open(str(path), "rb") as wf:
        if wf.getframerate() != RATE or wf.getnchannels() != 1 or wf.getsampwidth() != 2:
            raise ValueError(f"{path}: not 16 kHz mono 16-bit")
        return np.frombuffer(wf.readframes(wf.getnframes()), dtype=np.int16)


def file_sha1(path: str | Path) -> str:
    return hashlib.sha1(Path(path).read_bytes()).hexdigest()


def follower_digest(path: str | Path) -> str:
    """The follower's file and, for a follower that is a folder of modules (follower v3), every
    sibling module and parameter file it reads: a saved replay is reused only when none changed."""
    path = Path(path)
    parts = [file_sha1(path)]
    siblings = sorted(p for p in path.parent.glob("*.py") if p != path)
    if any(p.stem in ("decoder", "evidence", "opening", "stages") for p in siblings):
        for p in siblings + sorted((path.parent / "params").glob("*.json")):
            parts.append(f"{p.name}:{file_sha1(p)}")
    return hashlib.sha1("|".join(parts).encode()).hexdigest()


def find_bayan(name: str) -> Path | None:
    for folder in BAYAN_DIRS:
        if (folder / name).exists():
            return folder / name
    return None


# MARK: - The readings cache and the server's time

class SharedCache(gt.Cache):
    """grade_truth's readings cache (the same file format and keys), safe when
    several processes fill the same file: a save merges what is on disk with
    this process's new readings under a lock file, and writes through a file
    of its own."""

    def __init__(self, path: Path | None) -> None:
        super().__init__(None)
        self.path = Path(path) if path else None
        self.added: dict = {}
        if self.path and self.path.exists():
            self.data = self._load(self.path)

    @staticmethod
    def _load(path: Path) -> dict:
        for attempt in range(20):
            try:
                with open(path, "rb") as f:
                    return pickle.load(f)
            except (EOFError, pickle.UnpicklingError, OSError):
                time.sleep(0.2 * (attempt + 1))  # being replaced by another process
        return {}

    def get(self, key):
        with self.lock:
            return self.data.get(key)

    def put(self, key, hit) -> None:
        with self.lock:
            self.data[key] = hit
            self.added[key] = hit
            self.new += 1

    @staticmethod
    def _acquire(lock: Path, wait: float = 180.0) -> bool:
        deadline = time.time() + wait
        while True:
            try:
                fd = os.open(str(lock), os.O_CREAT | os.O_EXCL | os.O_WRONLY)
                os.write(fd, str(os.getpid()).encode())
                os.close(fd)
                return True
            except FileExistsError:
                try:
                    if time.time() - lock.stat().st_mtime > 300:
                        os.remove(lock)  # left by a process that died
                        continue
                except OSError:
                    pass
                if time.time() > deadline:
                    return False
                time.sleep(0.1)

    def save(self) -> None:
        if not self.path:
            self.new = 0
            return
        with self.lock:
            added, self.added, self.new = self.added, {}, 0
        if not added:
            return
        self.path.parent.mkdir(parents=True, exist_ok=True)
        lock = self.path.with_name(self.path.name + ".lock")
        locked = self._acquire(lock)
        try:
            data = self._load(self.path) if self.path.exists() else {}
            data.update(added)
            tmp = self.path.with_name(f"{self.path.name}.{os.getpid()}-{threading.get_ident()}.tmp")
            with open(tmp, "wb") as f:
                pickle.dump(data, f)
            for attempt in range(60):
                try:
                    os.replace(tmp, self.path)
                    break
                except PermissionError:
                    time.sleep(0.25)  # a reader has it open (Windows)
            else:
                os.remove(tmp)
                with self.lock:
                    self.added.update(added)  # kept for the next save
                return
            with self.lock:
                for key, value in data.items():
                    self.data.setdefault(key, value)
        finally:
            if locked:
                try:
                    os.remove(lock)
                except OSError:
                    pass


class Timing:
    """How long a reading takes on the simulated server, in seconds:
    "calibrated" - this laptop's time for a clip of that length (fitted by
    --calibrate, 4 threads, a quiet machine) times `slow`; a reading with no
    fit, or "measured" (grade_truth's own) - the time the reading took when
    it was made and cached, times `slow` (that one also carries whatever else
    the machine was doing then).

    A candidate call check ("score" with its phrases, while "score_all" - the
    17-phrase check - was calibrated too) is charged by its phrase count (15
    Nov review: a 14-stage check was charged as a 4-stage one): the encoder's
    share and the per-phrase align from the two fits, e(L) + n x p(L), n the
    phrases aligned (the batch's anchor counted, as evidence.WhisperScorer adds
    it to a batch of short phrases)."""

    SCORE_DEFAULT_N = 6   # the calibrated "score": DEFAULT_CHECK's 5 phrases + the anchor
    SCORE_ALL_N = 17      # "score_all": the closed set (its longest phrase in it: no anchor)
    LONGEST = "rauza-athar"

    def __init__(self, mode: str = "measured", slow: float = 1.0, fits: dict | None = None) -> None:
        self.mode, self.slow, self.fits = mode, float(slow), dict(fits or {})

    def __call__(self, name: str, clip: np.ndarray, hit: tuple, args: tuple = ()) -> float:
        if self.mode == "calibrated" and name in self.fits:
            seconds = len(clip) / RATE
            if name == "score" and "score_all" in self.fits and args and isinstance(args[0], (tuple, list)):
                (a6, b6), (a17, b17) = self.fits["score"], self.fits["score_all"]
                one = ((a17 - a6) + (b17 - b6) * seconds) / (self.SCORE_ALL_N - self.SCORE_DEFAULT_N)
                encoder = (a6 + b6 * seconds) - self.SCORE_DEFAULT_N * one
                phrases = list(args[0])
                n = len(phrases) + (0 if self.LONGEST in phrases else 1)
                return self.slow * max(0.05, encoder + n * one)
            a, b = self.fits[name]
            return self.slow * max(0.05, a + b * seconds)
        return self.slow * float(hit[1])


def same_reading(a, b) -> bool:
    if isinstance(a, dict) and isinstance(b, dict):
        return a.keys() == b.keys() and all(abs(float(a[k]) - float(b[k])) < 0.02 for k in a)
    return a == b


def wrap_readings(picker, names, cache: SharedCache, *, threaded: bool, speed: float, timing: Timing, stats: dict,
                  computing: threading.Event | None = None, verify: int = 0) -> None:
    """grade_truth.wrap_readings with the same cache keys (what was read, the
    clip's bytes, how): a reading not in the cache is made with the sound held
    (threaded: the feed waits), then every reading takes its simulated server
    time over `speed`. `verify`: that many cache hits per reading are made
    again and compared (a stale cache shows as verify_mismatch)."""
    for name in names:
        original = getattr(picker, name, None)
        if not callable(original):
            continue

        def reading(clip, *args, _name=name, _original=original, **kwargs):
            key = (_name, hashlib.sha1(np.ascontiguousarray(clip).tobytes()).hexdigest(), args,
                   tuple(sorted(kwargs.items())))
            hit = cache.get(key)
            fresh = hit is None
            if fresh:
                if computing is not None:
                    computing.set()
                wall, cpu = time.perf_counter(), time.process_time()
                try:
                    value = _original(clip, *args, **kwargs)
                finally:
                    if computing is not None:
                        computing.clear()
                hit = (value, time.perf_counter() - wall, time.process_time() - cpu)
                cache.put(key, hit)
                if cache.new >= 50:
                    cache.save()
            elif verify and stats.setdefault("verified", {}).get(_name, 0) < verify:
                stats["verified"][_name] = stats["verified"].get(_name, 0) + 1
                again = _original(clip, *args, **kwargs)
                if not same_reading(again, hit[0]):
                    stats["verify_mismatch"] = stats.get("verify_mismatch", 0) + 1
                    stats.setdefault("verify_examples", []).append([_name, repr(hit[0])[:200], repr(again)[:200]])
            seconds = timing(_name, clip, hit, args)
            if threaded:
                time.sleep(seconds / speed)
            stats.setdefault(_name, []).append((float(hit[1]), float(hit[2]), float(seconds), fresh))
            return hit[0]

        setattr(picker, name, reading)


# MARK: - The replay

def install_clip_shift(module, picker, x: np.ndarray, shift_ms: int, rate: int) -> None:
    """grade_truth's --shift-ms: the same call clip (CLIP_BEFORE before the
    burst to this moment), cut from the sound `shift_ms` later."""
    if not can_shift_clips(module):
        raise ValueError("this follower has no call clip to shift: use --shift-mode signal")
    shift = int(shift_ms * rate / 1000)
    frame = getattr(module, "FRAME", rate // 10)

    def _check(burst):
        frames = int((picker.clock - burst["t"] + module.CLIP_BEFORE) * 10 + 0.5)
        end = int(round(picker.clock * rate))
        clip = x[max(0, end - frames * frame + shift):max(0, end + shift)].copy()
        picker._queue(picker._judge, clip, burst, picker.generation, call=True)

    picker._check = _check


def replay(module, rules: dict, x: np.ndarray, *, tahajjud: bool, mode: str = "inline", speed: float = 8.0,
           ack: float = 1.0, timing: Timing | None = None, cache: SharedCache | None = None, names=(),
           start_stage: str | None = None, start_at: float = 0.0, clip_shift_ms: int = 0,
           threads: int | None = None, verify: int = 0) -> dict:
    """grade_truth.replay for any follower and any sound: the relay's order
    check on every stage given (relay_agent._picked), the platform's stage as
    the follower reads it back, inline or on the follower's own threads in
    real time. Returns the events [(t, stage | None, why)], the platform's
    stage over time [(t, stage)] and the readings' stats; t on the
    follower's clock (seconds of `x` fed)."""
    rate = int(getattr(module, "RATE", RATE))
    order, ahead, shown, back = rules["ORDER"], rules["ahead"], rules["platform_id"], rules["RETURN"]
    threaded = mode == "threaded"
    cache = cache or SharedCache(None)
    state = {"stage": start_stage if start_at <= 0 else None, "picked": None}
    events: list = []
    timeline: list = [(0.0, state["stage"])]
    acks: list = []
    lock = threading.Lock()
    holder: dict = {}

    def show(t: float, stage) -> None:  # under the lock
        if stage != state["stage"]:
            timeline.append((round(float(t), 2), stage))
        state["stage"] = stage

    def on_stage(stage, why):
        picker = holder.get("p")
        t = round(picker.clock if picker is not None else 0.0, 1)
        with lock:
            if stage and stage in order:
                # relay_agent._picked: the stage last given (for 60 s), else the platform's.
                last = state["picked"] if state["picked"] and t - state["picked"][1] <= 60 else None
                behind_of = last[0] if last else state["stage"]
                if behind_of and not ahead(stage, behind_of):
                    events.append((t, None, f"dropped by the relay: {stage} behind {behind_of} ({why})"))
                    return False
                if stage == back and state["stage"] == shown(stage):
                    events.append((t, None, f"the return already shown ({why})"))
                    return None
                state["picked"] = (stage, t)
            events.append((t, stage, why))
            if stage:
                if threaded and ack > 0:
                    acks.append((t + ack, shown(stage)))
                else:
                    show(t, shown(stage))
        return None

    picker = make_picker(module, on_stage, lambda: state["stage"], inline=not threaded, threads=threads)
    holder["p"] = picker
    picker.tahajjud = tahajjud
    if clip_shift_ms:
        install_clip_shift(module, picker, x, clip_shift_ms, rate)
    stats: dict = {}
    computing = threading.Event() if threaded else None
    wrap_readings(picker, names, cache, threaded=threaded, speed=speed, timing=timing or Timing(), stats=stats,
                  computing=computing, verify=0 if threaded else verify)
    block = 8000 if threaded else 4800
    began = start = time.perf_counter()
    for i in range(0, len(x), block):
        if threaded:
            held = time.perf_counter()
            while computing.is_set():
                time.sleep(0.005)
            start += time.perf_counter() - held  # the sound held while a reading was made
            pause = start + (i / rate) / speed - time.perf_counter()
            if pause > 0:
                time.sleep(pause)
            with lock:
                for due in [a for a in acks if a[0] <= picker.clock]:
                    acks.remove(due)
                    show(due[0], due[1])
        if start_at > 0 and picker.clock >= start_at:
            with lock:
                show(picker.clock, start_stage)  # the host's typed cue reaches the platform (grade_truth START_AT)
            start_at = 0.0
        picker.feed(x[i:i + block])
    if threaded:
        time.sleep(10 / speed + 2)  # the last readings finish
        with lock:
            for due in sorted(acks):
                show(due[0], due[1])
            acks.clear()
    cache.save()
    stats["dropped"] = getattr(picker, "dropped", 0)
    stats["skipped"] = getattr(picker, "skipped", 0)
    stats["seconds"] = round(time.perf_counter() - began, 1)
    with lock:
        return dict(events=list(events), timeline=sorted(timeline, key=lambda c: c[0]), stats=stats)


def signal_shift(x: np.ndarray, shift_ms: int) -> tuple[np.ndarray, float]:
    """The whole recording `shift_ms` later (silence first) or earlier (its
    start cut); returns the sound and the offset from the follower's clock
    to the recording's."""
    n = int(abs(shift_ms) * RATE / 1000)
    if shift_ms > 0:
        return np.concatenate([np.zeros(n, dtype=np.int16), x]), -shift_ms / 1000
    return x[n:], abs(shift_ms) / 1000


def make_dropouts(duration: float, rate: float, seed: int, key: str, shortest: float = 1.0,
                  longest: float = 5.0) -> list[tuple[float, float]]:
    """Seeded random spans of zeroed sound: about `rate` per minute, each
    `shortest`-`longest` seconds (the same for the same key and seed)."""
    rng = np.random.default_rng([int(seed), zlib.crc32(key.encode())])
    n = int(rng.poisson(rate * duration / 60))
    starts = np.sort(rng.uniform(0, max(0.0, duration - longest), n))
    lengths = rng.uniform(shortest, longest, n)
    return [(round(float(a), 2), round(float(a + d), 2)) for a, d in zip(starts, lengths)]


# MARK: - The truth

def load_truth(key: str, recordings: Path) -> dict | None:
    path = Path(recordings) / "ground-truth" / f"{key}.json"
    if not path.exists():
        return None
    try:
        with open(path, encoding="utf-8") as f:
            raw = json.load(f)
    except (OSError, ValueError):
        return None  # being written
    return raw if isinstance(raw, dict) and raw.get("calls") else None


def stage_of(call: dict) -> str:
    return str(call.get("stage", "")).split(" ")[0]


def truth_calls(raw: dict) -> list[tuple[str, float]]:
    """grade_truth.truth: the calls whose stage is a Zikr stage or a phase, in the file's order."""
    return [(stage_of(c), float(c["t"])) for c in raw["calls"] if stage_of(c) in gt.SEQUENCE or stage_of(c) in gt.PHASES]


def inaudible(key: str, raw: dict) -> set:
    deaf = {stage for k, stage in gt.INAUDIBLE if k == key}
    for call in raw.get("calls", []):
        if call.get("audible") is False or call.get("inaudible") is True:
            deaf.add(stage_of(call))
    return deaf


def truth_info(raw: dict, start_stage: str | None, duration: float | None = None) -> dict:
    """The truth's Zikr stages in time, and the span the platform is judged
    over: the first call (the recording's start when it starts in a stage)
    to the end of the Shajra (the next call that is not a Zikr stage - the
    Bayan after, the Dua, the room's end - or 90 s after the Shajra's call)."""
    seq = sorted((float(c["t"]), stage_of(c)) for c in raw["calls"] if stage_of(c) in gt.SEQUENCE)
    begin = 0.0 if start_stage else (seq[0][0] if seq else 0.0)
    shajra = max((t for t, s in seq if s == "shajra"), default=seq[-1][0] if seq else 0.0)
    after = [float(c["t"]) for c in raw["calls"] if float(c["t"]) > shajra and stage_of(c) not in gt.SEQUENCE]
    end = min(after) if after else shajra + 90.0
    if duration:
        end = min(end, duration)
    return dict(seq=seq, begin=round(begin, 1), end=round(end, 1), start=start_stage)


def at(changes, tau: float, default=None):
    """A step function's value at `tau`: the last change at or before it."""
    value = default
    for t, v in changes:
        if t <= tau + 1e-9:
            value = v
        else:
            break
    return value


def platform(stage):
    return "latifa-1" if stage == "raabta" else stage


def moment(shown, truth) -> str:
    """The platform's stage against the truth's at one moment."""
    if shown is None:
        return "nothing"
    if truth is not None and shown == platform(truth):
        return "right"
    if shown not in gt.SEQUENCE or truth not in gt.SEQUENCE:
        return "phase"
    position = gt.SEQUENCE.index(truth)
    if shown == "latifa-1" and position >= gt.SEQUENCE.index("latifa-6"):
        shown = "raabta"
    return "behind" if gt.SEQUENCE.index(shown) < position else "ahead"


def follow(timeline, info: dict, begin: float | None = None, end: float | None = None):
    """The platform's stage against the truth's over [begin, end): the share
    of the time right, behind, ahead, a phase, nothing; and the segments."""
    begin = info["begin"] if begin is None else begin
    end = info["end"] if end is None else end
    if end - begin < 1:
        return None, []
    shown_changes = sorted(((float(t), s) for t, s in timeline), key=lambda c: c[0])
    truth_changes = info["seq"]
    points = sorted({begin, end} | {t for t, _ in shown_changes if begin < t < end}
                    | {t for t, _ in truth_changes if begin < t < end})
    tally = dict(right=0.0, behind=0.0, ahead=0.0, phase=0.0, nothing=0.0)
    segments = []
    for a, b in zip(points, points[1:]):
        shown, truth = at(shown_changes, a), at(truth_changes, a, info["start"])
        kind = moment(shown, truth)
        tally[kind] += b - a
        segments.append((a, b, shown, truth, kind))
    total = end - begin
    return dict(begin=round(begin, 1), end=round(end, 1), seconds=round(total, 1),
                **{k: round(100 * v / total, 1) for k, v in tally.items()}), segments


# MARK: - Grading

def band(delta: float) -> str:
    for limit, name in BANDS:
        if abs(delta) <= limit:
            return name
    return "late" if delta > 0 else "early"


def given_stages(events, start_stage: str | None) -> list[tuple[float, str, str]]:
    """grade_truth.picked: the stages given, the return to the 1st Latifa named "raabta"."""
    out = []
    furthest = gt.SEQUENCE.index(start_stage) if start_stage in gt.SEQUENCE else -1
    for t, stage, why in events:
        if not stage:
            continue
        if stage == "latifa-1" and furthest >= gt.SEQUENCE.index("latifa-6"):
            stage = "raabta"
        if stage in gt.SEQUENCE:
            furthest = max(furthest, gt.SEQUENCE.index(stage))
        out.append((float(t), stage, why))
    return out


def tally(rows: list, table: str) -> dict:
    graded = [r for r in rows if r["table"] == table and not r["inaudible"]]
    return dict(n=len(graded), inaudible=sum(r["table"] == table and r["inaudible"] for r in rows),
                **{v: sum(r["verdict"] == v for r in graded) for v in VERDICTS},
                latencies=[r["latency"] for r in graded if r["latency"] is not None])


def grade_events(key: str, events, raw: dict, *, ack: float = 0.0, since: float | None = None,
                 start_stage: str | None = None, info: dict | None = None) -> dict:
    """grade_truth.grade, by the time the platform showed each stage (the
    given time plus `ack`), with latency bands; `since`: joined late at that
    moment (only the calls after it are graded; a stage shown that is the one
    in force then is a catch-up)."""
    calls = truth_calls(raw)
    if since is not None:
        calls = [(s, t) for s, t in calls if t >= since]
    deaf = inaudible(key, raw)
    furthest_from = start_stage
    if since is not None and info is not None:
        furthest_from = at(info["seq"], since, info["start"])  # the stage in force when it joined
    given = [(round(t + ack, 2), s, w) for t, s, w in given_stages(events, furthest_from)]
    rows, used = [], set()
    for stage, t in calls:
        row = dict(stage=stage, table="first" if stage in FIRST else "later" if stage in LATER else "phase",
                   truth_t=t, shown_t=None, latency=None, verdict="missed", inaudible=stage in deaf)
        same = [(abs(p - t), i, p) for i, (p, s, _) in enumerate(given) if s == stage and i not in used]
        if same:
            _, i, p = min(same)
            delta = round(p - t, 1)
            # Off its own time and during another stage's call: that call
            # taken for this stage (graded below as wrong), this one missed.
            if not (abs(delta) > gt.TOLERANCE and any(s != stage and t2 - 2 <= p <= t2 + gt.TOLERANCE for s, t2 in calls)):
                used.add(i)
                row.update(shown_t=p, latency=delta, verdict=band(delta))
        rows.append(row)
    extra = []
    position = gt.SEQUENCE.index(start_stage) if start_stage in gt.SEQUENCE else -1
    # 15 Nov review: a phase shown while the Zikr is under way is a wrong card. The Zikr: its
    # first call (the recording's start when it starts inside it) to the Shajra's end; "bayan-after"
    # only before the Shajra's call.
    zikr_from = zikr_to = shajra_t = None
    if info is not None and info.get("seq"):
        zikr_from, zikr_to = info["begin"], info["end"]
        shajra_t = max((t for t, s in info["seq"] if s == "shajra"), default=zikr_to)
    for i, (p, stage, why) in enumerate(given):
        index = gt.SEQUENCE.index(stage) if stage in gt.SEQUENCE else None
        verdict = during = None
        if i > 0 and given[i - 1][1] == stage and i not in used:
            verdict = "repeat"  # the stage just given, again
        elif index is not None and index < position:
            verdict = "backward"
        elif i not in used and stage in gt.PHASES:
            verdict = "phase"  # a phase the truth does not list: shown, not counted
            if zikr_from is not None and zikr_from <= p < (shajra_t if stage == "bayan-after" else zikr_to):
                verdict = "phase-in-zikr"
        elif i not in used:
            if since is not None and info is not None and platform(stage) == platform(at(info["seq"], p, info["start"])):
                verdict = "catch-up"
            else:
                near = [s for s, t in calls if s != stage and t - 2 <= p <= t + gt.TOLERANCE]
                verdict, during = ("wrong", near[0]) if near else ("spurious", None)
        if verdict:
            extra.append(dict(stage=stage, shown_t=p, verdict=verdict, during=during, why=str(why)[:120]))
        if index is not None:
            position = max(position, index)
    run = longest = 0
    wrong_stages = {e["stage"] for e in extra if e["verdict"] == "wrong"}
    for _, stage, _ in given:
        run = run + 1 if stage in wrong_stages else 0
        longest = max(longest, run)
    dropped = [dict(stage=str(w).split(": ")[1].split(" ")[0], shown_t=round(float(t), 1), verdict="dropped by the relay",
                    why=str(w)[:120]) for t, s, w in events if s is None and str(w).startswith("dropped by the relay")]
    early = sum(1 for r in rows if r["verdict"] == "early" and not r["inaudible"] and r["table"] != "phase")
    phase_wrong = sum(e["verdict"] == "phase-in-zikr" for e in extra)
    wrong = sum(e["verdict"] == "wrong" for e in extra)
    spurious = sum(e["verdict"] == "spurious" for e in extra)
    backward = sum(e["verdict"] == "backward" for e in extra)
    return dict(rows=rows, extra=extra, dropped=dropped, cascade=longest >= 2,
                first=tally(rows, "first"), later=tally(rows, "later"), phases=tally(rows, "phase"),
                wrong=wrong, spurious=spurious, backward=backward, catch_up=sum(e["verdict"] == "catch-up" for e in extra),
                # 15 Nov review: a stage shown more than 15 s early, or a phase inside the Zikr, is a wrong card too
                early=early, phase_wrong=phase_wrong, bad=wrong + spurious + backward + early + phase_wrong)


def grade_result(result: dict, recordings: Path, plain: dict | None = None) -> dict | None:
    """A saved replay graded against its truth as it is now (None: no truth
    yet); `plain`: the plain replays' platform timelines by key."""
    job = result["job"]
    if result.get("error"):
        return None
    if job["kind"] == "bayan" or job.get("bayan"):
        given = given_stages(result["events"], None)
        false = [(round(t, 1), s, str(w)[:120]) for t, s, w in given if s in gt.SEQUENCE]
        phases = [(round(t, 1), s) for t, s, _ in given if s in gt.PHASES]
        return dict(false_stages=len(false), false=false, phases=phases, minutes=round(result["duration"] / 60, 1),
                    false_beyond_tasbih=sum(1 for _, s, _ in false if s != "tasbih"))
    raw = load_truth(job["key"], recordings)
    if raw is None:
        return None
    ack = float(job["ack"]) if job["mode"] == "threaded" else 0.0
    joined = job["kind"] in ("join", "restart")
    start = job.get("platform") if job["kind"] == "restart" else (None if joined else job.get("start_stage"))
    info = truth_info(raw, gt.START.get(job["key"]) if joined else start, result.get("full_duration"))
    since = float(job["join_at"]) if joined else None
    grade = grade_events(job["key"], result["events"], raw, ack=ack, since=since, start_stage=start, info=info)
    timeline = [(t, s) for t, s in result["timeline"]]  # threaded: already as the platform showed it (+ ack)
    grade["follow"], _ = follow(timeline, info, since)  # joined late: from the moment it joined
    if joined:
        grade["join"] = join_metrics(timeline, info, since, job["key"])
    if job["kind"] == "dropouts":
        grade["dropouts"] = dropout_metrics(grade["rows"], result.get("dropouts") or [], timeline, info,
                                            (plain or {}).get(job["key"]))
    grade["span"] = [info["begin"], info["end"]]
    return grade


def join_metrics(timeline, info: dict, since: float, key: str | None = None) -> dict:
    after, segments = follow(timeline, info, since, info["end"])
    first_right = next((a for a, _, _, _, kind in segments if kind == "right"), None)
    until = first_right if first_right is not None else info["end"]
    wrong = [(round(t, 1), s) for t, s in timeline if since <= t < until and s is not None]
    upcoming = next(((s, round(t - since, 1)) for t, s in info["seq"] if t > since), None)
    # the acceptance target: right by the 2nd call heard after the join (+15 s), as fit_decision grades it
    calls = [t for t, s in info["seq"] if t >= since and (key, s) not in gt.INAUDIBLE]
    second = calls[1] if len(calls) > 1 else None
    right = None if first_right is None else first_right
    by_second = right is not None and (second is None or right <= second + 15.0)
    return dict(join_at=since, truth_at_join=at(info["seq"], since, info["start"]),
                next_call=upcoming, to_right=None if first_right is None else round(first_right - since, 1),
                wrong_meanwhile=wrong, follow_after=after, right_by_second=by_second)


def dropout_metrics(rows: list, drops: list, timeline, info: dict, reference=None) -> dict:
    """Which calls a dropout hit (it covered the call's first 3 s), and
    whether the platform was right 30 s after each dropout in the Zikr that
    no call came near - counted where the same replay without dropouts
    (`reference`, the plain one's platform) was right then, so a stage the
    follower gets wrong anyway (an inaudible call) is not put on the dropout."""
    for row in rows:
        row["hit"] = any(a < row["truth_t"] + 3.0 and b > row["truth_t"] - 0.5 for a, b in drops)
    inside = [(a, b) for a, b in drops if info["begin"] <= a < info["end"]]
    calls = [t for t, _ in info["seq"]]
    checks = []
    for a, b in inside:
        tau = b + 30.0
        if tau >= info["end"] or any(a - 2 <= t <= tau for t in calls):
            continue
        truth = at(info["seq"], tau, info["start"])
        if reference is not None and moment(at(reference, tau), truth) != "right":
            continue
        checks.append(moment(at(timeline, tau), truth) == "right")
    graded = [r for r in rows if not r["inaudible"] and r["table"] != "phase"]
    return dict(dropouts=len(drops), in_zikr=len(inside), seconds_zeroed=round(sum(b - a for a, b in drops), 1),
                calls_hit=sum(r["hit"] for r in graded),
                missed_not_hit=sum(r["verdict"] == "missed" and not r["hit"] for r in graded),
                missed_hit=sum(r["verdict"] == "missed" and r["hit"] for r in graded),
                right_30s_after=sum(checks), checked=len(checks), against_plain=reference is not None)


# MARK: - The jobs (one replay each, in parallel processes)

def run_job(job: dict) -> dict:
    began = time.time()
    out: dict = dict(job=job, error=None)
    if job.get("holdout"):
        # --holdout: the follower's parameters fitted without this session (FOLLOWER_HOLDOUT)
        os.environ["FOLLOWER_HOLDOUT"] = str(job["key"])
    try:
        module = load_follower(job["follower"], f"bench_follower_{os.getpid()}_{zlib.crc32(job['id'].encode()):08x}")
        rules = relay_rules(module)
        x = read_wav(job["wav"])
        out["full_duration"] = round(len(x) / RATE, 1)
        offset = 0.0
        start_stage, start_at = job.get("start_stage"), float(job.get("start_at") or 0.0)
        clip_shift, drops = 0, []
        if job["kind"] == "shift":
            if job["shift_mode"] == "clip":
                clip_shift = int(job["shift_ms"])
            else:
                x, offset = signal_shift(x, int(job["shift_ms"]))
                if start_at > 0:
                    start_at -= offset
        elif job["kind"] == "dropouts":
            d = job["dropouts"]
            drops = make_dropouts(len(x) / RATE, d["rate"], d["seed"], job["key"], d["shortest"], d["longest"])
            x = np.array(x)
            for a, b in drops:
                x[int(a * RATE):int(b * RATE)] = 0
        elif job["kind"] == "join":
            offset = float(job["join_at"])
            x = x[int(offset * RATE):]
            start_stage, start_at = None, 0.0
        elif job["kind"] == "restart":
            # the relay restarted mid-Zikr: a fresh follower, the platform showing the stage last posted
            offset = float(job["join_at"])
            x = x[int(round(offset * 10)) * (RATE // 10):]
            start_stage, start_at = job["platform"], 0.0
        elif job["kind"] == "kalimah":
            # the opening's first recitation (the 3rd Kalimah) quoted inside a Bayan: a session's own
            # Tasbih pasted over its Bayan (or a Bayan recording's sound), the same length
            k = job["kalimah"]
            piece = read_wav(k["src_wav"])[int(k["src_t"] * RATE):int((k["src_t"] + k["seconds"]) * RATE)]
            x = np.array(x)
            i = int(round(k["at"] * 10)) * (RATE // 10)
            x[i:i + len(piece)] = piece[:max(0, len(x) - i)]
        elif job["kind"] == "noopen":
            # the opening not heard (joined at the 1st Latifa, or the opening lost): zeroed up to just
            # before the 1st Latifa's call
            x = np.array(x)
            a, b = job["zero"]
            x[int(a * RATE):int(b * RATE)] = 0
        if job.get("until"):
            x = x[:max(0, int((float(job["until"]) - offset) * RATE))]
        cache = SharedCache(Path(job["cache_dir"]) / f"{job['tag']}-{job['cache_key']}.pkl")
        timing = Timing(**job["timing"]) if job["mode"] == "threaded" else Timing()
        result = replay(module, rules, x, tahajjud=bool(job["tahajjud"]), mode=job["mode"], speed=float(job["speed"]),
                        ack=float(job["ack"]), timing=timing, cache=cache, names=reading_names(module),
                        start_stage=start_stage, start_at=start_at, clip_shift_ms=clip_shift,
                        threads=job.get("threads"), verify=int(job.get("verify") or 0))
        out["events"] = [(round(t + offset, 2), s, str(w)[:400]) for t, s, w in result["events"]]
        out["timeline"] = [(round(t + offset, 2), s) for t, s in result["timeline"]]
        out["dropouts"] = drops
        out["duration"] = round(len(x) / RATE, 1)
        out["offset"] = offset
        out["stats"] = stats_summary(result["stats"])
    except Exception:  # noqa: BLE001 - one failed replay must not end the bench
        out["error"] = traceback.format_exc()
    out["seconds"] = round(time.time() - began, 1)
    path = Path(job["path"])
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(f".{os.getpid()}.tmp")
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False)
    os.replace(tmp, path)
    return dict(id=job["id"], error=out["error"], seconds=out["seconds"])


def stats_summary(stats: dict) -> dict:
    out = {}
    for name, value in stats.items():
        if isinstance(value, list) and value and isinstance(value[0], tuple):
            sim = sorted(v[2] for v in value)
            out[name] = dict(n=len(value), fresh=sum(v[3] for v in value), laptop_wall=round(sum(v[0] for v in value), 1),
                             sim_median=round(sim[len(sim) // 2], 2), sim_max=round(sim[-1], 2))
        else:
            out[name] = value
    return out


def signature(job: dict) -> str:
    keep = {k: v for k, v in job.items() if k not in ("path", "id")}
    return hashlib.sha1(json.dumps(keep, sort_keys=True, default=str).encode()).hexdigest()


def saved(job: dict) -> dict | None:
    path = Path(job["path"])
    if not path.exists():
        return None
    try:
        with open(path, encoding="utf-8") as f:
            result = json.load(f)
    except (OSError, ValueError):
        return None
    return result if not result.get("error") and signature(result.get("job", {})) == signature(job) else None


def join_points(key: str, raw: dict, count: int, seed: int) -> list[tuple[str, float]]:
    """The 1st Latifa + 60 s, and `count` seeded points from a minute into
    the Zikr to half a minute before the Shajra."""
    seq = sorted((float(c["t"]), stage_of(c)) for c in raw["calls"] if stage_of(c) in gt.SEQUENCE)
    if not seq:
        return []
    points = []
    first = [t for t, s in seq if s == "latifa-1"]
    if first:
        points.append(("lat1+60", round(first[0] + 60, 1)))
    begin = (first[0] if first else seq[0][0]) + 60
    shajra = [t for t, s in seq if s == "shajra"]
    end = (shajra[-1] if shajra else seq[-1][0]) - 30
    rng = np.random.default_rng([int(seed), zlib.crc32(key.encode())])
    for j in sorted(rng.uniform(begin, end, count)) if end > begin else []:
        points.append((f"at{int(j)}", round(float(j), 1)))
    return points


def build_jobs(args, keys: list, follower: Path, follower_sha1: str, tag: str, cache_dir: Path, out_dir: Path,
               recordings: Path, timing: dict | None, shift_mode: str) -> list[list[dict]]:
    """Three phases, run one after another: the plain replays (they fill the
    cache the variants read); the variants and the Bayans; the threaded
    replays (mostly asleep: up to 8 at once)."""
    base = dict(follower=str(follower), follower_sha1=follower_sha1, tag=tag, cache_dir=str(cache_dir),
                threads=args.threads, speed=args.speed, ack=args.ack, verify=args.verify)
    if getattr(args, "holdout", False):
        base["holdout"] = True  # (only then: a run without it keeps its saved replays' signatures)
    phases: list[list[dict]] = [[], [], []]

    def add(phase, variant, kind, key, wav, cache_key, tahajjud, mode="inline", suffix=None, **extra):
        name = key if suffix is None else f"{key}-{suffix}"
        job = dict(base, id=f"{variant}/{name}", variant=variant, kind=kind, key=key, wav=str(wav), cache_key=cache_key,
                   tahajjud=tahajjud, mode=mode, path=str(out_dir / "jobs" / variant / f"{name}.json"), **extra)
        phases[phase].append(job)

    shifts = [int(s) for s in str(args.shift_ms).split(",") if s.strip()] if args.shift_ms else []
    for key in keys:
        wav = recordings / KEYS[key]
        raw = load_truth(key, recordings)
        tah = key.startswith("t")
        start_at = gt.START_AT.get(key, 0.0)
        if args.cold and key in gt.START:
            start_at = 1e9  # no host's typed cue at all
        common = dict(start_stage=gt.START.get(key), start_at=start_at)
        if not args.no_plain:
            add(0, "plain", "plain", key, wav, key, tah, **common)
        for ms in shifts:
            if ms:
                add(1, f"shift{ms:+d}", "shift", key, wav, key, tah, shift_ms=ms, shift_mode=shift_mode, **common)
        if args.dropouts:
            add(1, "dropouts", "dropouts", key, wav, key, tah,
                dropouts=dict(rate=args.dropouts, seed=args.dropout_seed, shortest=args.dropout_len[0],
                              longest=args.dropout_len[1]), **common)
        if args.join_late and raw:
            info = truth_info(raw, gt.START.get(key))
            for label, j in join_points(key, raw, args.join_points, args.join_seed):
                add(1, "join", "join", key, wav, key, tah, suffix=label, join_at=j, until=round(info["end"] + 30, 1))
                if args.join_threaded:
                    # 15 Nov review: joins at the server's speed (call checks queued behind the opening's readings)
                    add(2, "join-threaded", "join", key, wav, key, tah, mode="threaded", timing=timing, suffix=label,
                        join_at=j, until=round(info["end"] + 30, 1))
        if args.restart and raw:
            info = truth_info(raw, gt.START.get(key))
            for label, j, shows in restart_points(raw):
                add(1, "restart", "restart", key, wav, key, tah, suffix=label, join_at=j, platform=shows,
                    until=round(info["end"] + 30, 1))
        if args.noopen and raw:
            zero = noopen_span(key, raw)
            if zero:
                add(1, "noopen", "noopen", key, wav, key, tah, zero=zero, **common)
        if args.kalimah and raw and key in KALIMAH_AT:
            t_tasbih = next((float(c["t"]) for c in raw["calls"] if stage_of(c) == "tasbih"), None)
            if t_tasbih is not None:
                add(1, "kalimah", "kalimah", key, wav, key, tah, **common,
                    kalimah=dict(src_wav=str(wav), src_t=t_tasbih, seconds=7.0, at=KALIMAH_AT[key]))
        if args.threaded:
            add(2, "threaded", "threaded", key, wav, key, tah, mode="threaded", timing=timing, **common)
    if args.bayans:
        for name, file in BAYANS.items():
            path = find_bayan(file)
            if path is None:
                print(f"  (Bayan {file} not found in {', '.join(str(d) for d in BAYAN_DIRS)})")
                continue
            add(1, "bayan", "bayan", name, path, f"bayan-{name}", False)
            if args.bayan_tahajjud:
                add(1, "bayan-tahajjud", "bayan", name, path, f"bayan-{name}", True)
            if args.kalimah and name in KALIMAH_AT and (recordings / KEYS["d13"]).exists():
                raw13 = load_truth("d13", recordings)
                t13 = next((float(c["t"]) for c in (raw13 or {}).get("calls", []) if stage_of(c) == "tasbih"), None)
                if t13 is not None:
                    add(1, "kalimah-bayan", "kalimah", name, path, f"bayan-{name}", False, bayan=True,
                        kalimah=dict(src_wav=str(recordings / KEYS["d13"]), src_t=t13, seconds=7.0, at=KALIMAH_AT[name]))
    return phases


# The 3rd Kalimah (the Tasbih's text) quoted inside a Bayan (15 Nov review): where the bench pastes a
# real Tasbih - a Daily session's own over the middle of its Bayan before the Zikr, d13's over the
# Bayan recordings.
KALIMAH_AT = {"d11": 3340.0, "d13": 1500.0, "d14": 2050.0, "b10": 300.0, "bayan-1": 120.0, "bayan-2": 300.0,
              "zikr-2": 600.0}


def restart_points(raw: dict) -> list[tuple[str, float, str]]:
    """Where the relay restarts mid-Zikr (a fresh follower; the platform showing the stage posted
    last): 30 s into the 4th Latifa; 10 s into the return (the platform shows "latifa-1"); 10 s into
    Maiyyat; and 30 s into the 5th Latifa with the platform still on the 4th (its card missed)."""
    seq = sorted((float(c["t"]), stage_of(c)) for c in raw["calls"] if stage_of(c) in gt.SEQUENCE)
    at_ = {s: t for t, s in seq}
    out = []
    for label, stage, after, shows in (("lat4", "latifa-4", 30.0, "latifa-4"), ("return", "raabta", 10.0, "latifa-1"),
                                       ("maiy", "maiyyat", 10.0, "maiyyat"), ("lat5-stale", "latifa-5", 30.0, "latifa-4")):
        if stage in at_:
            out.append((label, round(at_[stage] + after, 1), shows))
    return out


def noopen_span(key: str, raw: dict) -> list[float] | None:
    """The opening not heard: zeroed from 2 s before the Tasbih (a Tahajjud: from the start) to 0.4 s
    before the 1st Latifa's call (15 Nov review: p3 noopen / noopen_t)."""
    calls = {stage_of(c): float(c["t"]) for c in reversed(raw["calls"])}
    if "tasbih" not in calls or "latifa-1" not in calls:
        return None
    a = 0.0 if key.startswith("t") else max(0.0, calls["tasbih"] - 2.0)
    return [round(a, 1), round(calls["latifa-1"] - 0.4, 1)]


def run_phases(phases: list[list[dict]], jobs: int, fresh: bool, threaded_jobs: int = 8) -> None:
    for number, phase in enumerate(phases):
        todo = [job for job in phase if fresh or saved(job) is None]
        if not todo:
            continue
        todo.sort(key=lambda job: -os.path.getsize(job["wav"]))  # the longest first: the processes finish together
        workers = min(8, len(todo), threaded_jobs if number == 2 else jobs)
        print(f"phase {number + 1}: {len(todo)} replays ({len(phase) - len(todo)} saved), {workers} processes", flush=True)
        began = time.time()
        with concurrent.futures.ProcessPoolExecutor(max_workers=workers) as pool:
            running = {pool.submit(run_job, job): job for job in todo}
            for done, future in enumerate(concurrent.futures.as_completed(running), 1):
                job = running[future]
                try:
                    reply = future.result()
                    note = "FAILED: " + reply["error"].strip().splitlines()[-1] if reply["error"] else f"{reply['seconds']:.0f} s"
                except Exception as error:  # noqa: BLE001
                    note = f"FAILED: {error!r}"
                print(f"  [{done}/{len(todo)}] {job['id']:<28} {note}   ({time.time() - began:.0f} s)", flush=True)


# MARK: - Summary

def pct(values: list, q: float):
    return round(float(np.percentile(values, q)), 1) if values else None


def combine(grades: list, table: str) -> dict:
    lat = [x for g in grades for x in g[table]["latencies"]]
    return dict(n=sum(g[table]["n"] for g in grades), inaudible=sum(g[table]["inaudible"] for g in grades),
                **{v: sum(g[table][v] for g in grades) for v in VERDICTS},
                p50=pct(lat, 50), p90=pct(lat, 90), max=max(lat) if lat else None, min=min(lat) if lat else None)


def describe(variant: str, job: dict) -> str:
    if job["kind"] == "plain":
        return "inline, as grade_truth"
    if job["kind"] == "shift":
        return f"inline, {'call clips' if job['shift_mode'] == 'clip' else 'whole sound'} {job['shift_ms']:+d} ms"
    if job["kind"] == "threaded":
        t = job["timing"]
        return f"threaded x{job['speed']:g}, readings {t['mode']} x{t['slow']:.2f} (server call check ~{SERVER_CALL_SECONDS} s), ack {job['ack']:g} s"
    if job["kind"] == "dropouts":
        d = job["dropouts"]
        return f"inline, {d['rate']:g}/min of {d['shortest']:g}-{d['longest']:g} s zeroed (seed {d['seed']})"
    if job["kind"] == "join":
        if job["mode"] == "threaded":
            t = job["timing"]
            return (f"threaded x{job['speed']:g} at the server's speed (readings {t['mode']} x{t['slow']:.2f}, ack "
                    f"{job['ack']:g} s), joined late with the platform showing nothing")
        return "inline, joined late with the platform showing nothing"
    if job["kind"] == "restart":
        return "inline, the relay restarted mid-Zikr: a fresh follower, the platform showing the stage posted last"
    if job["kind"] == "noopen":
        return "inline, the opening not heard (zeroed up to 0.4 s before the 1st Latifa's call)"
    if job["kind"] == "kalimah":
        if job.get("bayan"):
            return "the Bayans alone with a real Tasbih (d13's) pasted in (Daily rules)"
        return "inline, the session's own Tasbih pasted into its Bayan before the Zikr (the 3rd Kalimah quoted)"
    return "the Bayans alone" + (" (Tahajjud rules)" if job.get("tahajjud") else " (Daily rules)")


def summarize(results: list, recordings: Path) -> tuple[dict, list[str]]:
    lines: list[str] = []
    summary: dict = {}
    by_variant: dict = {}
    plain = {r["job"]["key"]: r["timeline"] for r in results if r["job"]["variant"] == "plain" and not r.get("error")}
    for result in results:
        result["grade"] = grade_result(result, recordings, plain)
        by_variant.setdefault(result["job"]["variant"], []).append(result)
    order = (["plain", "threaded"] + [f"shift{s:+d}" for s in SHIFTS if s]
             + ["dropouts", "join", "join-threaded", "restart", "noopen", "kalimah", "kalimah-bayan", "bayan", "bayan-tahajjud"])
    for variant in sorted(by_variant, key=lambda v: order.index(v) if v in order else 99):
        rs = sorted(by_variant[variant], key=lambda r: (key_order(r["job"]["key"]), float(r["job"].get("join_at") or 0),
                                                        r["job"]["id"]))
        job = rs[0]["job"]
        failed = [r["job"]["id"] for r in rs if r.get("error")]
        ungraded = [r["job"]["id"] for r in rs if not r.get("error") and r["grade"] is None]
        graded = [r for r in rs if r["grade"] is not None]
        lines.append("")
        lines.append(f"=== {variant}: {describe(variant, job)} ===")
        if failed:
            lines.append(f"  FAILED: {', '.join(failed)}")
        if ungraded:
            lines.append(f"  not graded (no truth yet): {', '.join(ungraded)}")
        if job["kind"] == "bayan" or job.get("bayan"):
            entry = {}
            for r in graded:
                g = r["grade"]
                entry[r["job"]["key"]] = g
                false = "; ".join(f"{s} @{t:.1f}" for t, s, _ in g["false"][:6]) or "none"
                phases = ", ".join(f"{s} @{t:.0f}" for t, s in g["phases"][:6]) or "none"
                lines.append(f"  {r['job']['key']:<8} {g['minutes']:5.1f} min  false stages {g['false_stages']}: {false}   phases: {phases}")
            summary[variant] = dict(kind="bayan", files=entry, false_stages=sum(g["false_stages"] for g in entry.values()),
                                    false_beyond_tasbih=sum(g.get("false_beyond_tasbih", 0) for g in entry.values()))
            continue
        if job["kind"] == "join":
            entry = []
            lines.append(f"  {'key':<5} {'joined':>8} {'in force':<13} {'next call (+s)':<22} {'right after':>11}  "
                         f"{'follow after':>12}  {'by 2nd call':>11}  shown meanwhile (stages | phases)")
            for r in graded:
                j = r["grade"]["join"]
                nxt = f"{j['next_call'][0]} +{j['next_call'][1]:.0f}" if j["next_call"] else "-"
                right = "never" if j["to_right"] is None else f"{j['to_right']:.0f} s"
                after = j["follow_after"]["right"] if j["follow_after"] else None
                stages_w = [(t, s) for t, s in j["wrong_meanwhile"] if s not in gt.PHASES]
                phases_w = [(t, s) for t, s in j["wrong_meanwhile"] if s in gt.PHASES]
                wrong = (", ".join(f"{s}@+{t - j['join_at']:.0f}" for t, s in stages_w[:3]) or "-") + " | " + \
                        (", ".join(f"{s}@+{t - j['join_at']:.0f}" for t, s in phases_w[:3]) or "-")
                by2 = "yes" if j.get("right_by_second") else "no"
                lines.append(f"  {r['job']['key']:<5} {j['join_at']:8.1f} {str(j['truth_at_join']):<13} {nxt:<22} {right:>11}  "
                             f"{'' if after is None else f'{after:.0f}%':>12}  {by2:>11}  {wrong}")
                entry.append(dict(key=r["job"]["key"], id=r["job"]["id"], **j, wrong_stages=len(stages_w),
                                  phases_meanwhile=len(phases_w), bad=r["grade"]["bad"]))
            ttc = [e["to_right"] for e in entry if e["to_right"] is not None]
            never = sum(e["to_right"] is None for e in entry)
            wrong_any = sum(bool(e["wrong_meanwhile"]) for e in entry)
            wrong_stage_any = sum(e["wrong_stages"] > 0 for e in entry)
            by2 = sum(bool(e.get("right_by_second")) for e in entry)
            lines.append(f"  {len(entry)} joins: right by the 2nd call heard {by2} ({100 * by2 / max(len(entry), 1):.0f}%); right after "
                         f"p50 {pct(ttc, 50)} s, p90 {pct(ttc, 90)} s, max {max(ttc) if ttc else None} s; never right {never}; "
                         f"a wrong STAGE shown first in {wrong_stage_any}, a phase in {wrong_any - wrong_stage_any}; "
                         f"bad cards after the join (wrong/spurious/backward/early/phase in the Zikr) {sum(e['bad'] for e in entry)}")
            summary[variant] = dict(kind="join", joins=entry, never=never, wrong_first=wrong_any, wrong_stage_first=wrong_stage_any,
                                    right_by_second=by2, to_right_p50=pct(ttc, 50), to_right_p90=pct(ttc, 90),
                                    bad=sum(e["bad"] for e in entry))
            continue
        if job["kind"] == "restart":
            entry = []
            lines.append(f"  {'key':<5} {'restart':>8} {'platform':<10} {'in force':<13} later calls after it: ok15/late/missed  "
                         f"wrong spur back early phase  follow after")
            for r in graded:
                g = r["grade"]
                j = g["join"]
                later = g["later"]
                ok = later["ok<=5s"] + later["ok<=10s"] + later["ok<=15s"]
                after = j["follow_after"]["right"] if j["follow_after"] else None
                lines.append(f"  {r['job']['key']:<5} {j['join_at']:8.1f} {r['job']['platform']:<10} {str(j['truth_at_join']):<13} "
                             f"{ok:>3}/{later['late']}/{later['missed']:<26} {g['wrong']:>5} {g['spurious']:>4} {g['backward']:>4} "
                             f"{g['early']:>5} {g['phase_wrong']:>5}  {'' if after is None else f'{after:.0f}%'}")
                for e in g["extra"]:
                    if e["verdict"] in ("wrong", "spurious", "backward", "phase-in-zikr"):
                        lines.append(f"        {e['verdict']}: {e['stage']} @{e['shown_t']:.1f}  ({e['why'][:70]})")
                entry.append(dict(key=r["job"]["key"], id=r["job"]["id"], ok=ok, n=later["n"], missed=later["missed"],
                                  bad=g["bad"], follow_after=after))
            n = sum(e["n"] for e in entry)
            ok = sum(e["ok"] for e in entry)
            lines.append(f"  {len(entry)} restarts: later calls after the restart within 15 s {ok}/{n}; bad cards {sum(e['bad'] for e in entry)}")
            summary[variant] = dict(kind="restart", restarts=entry, ok=ok, n=n, bad=sum(e["bad"] for e in entry))
            continue
        grades = [r["grade"] for r in graded]
        first, later, phases = combine(grades, "first"), combine(grades, "later"), combine(grades, "phases")
        lines.append("(i) the opening and the 1st Latifa: latency, s (shown - truth call); M missed, . no such call "
                     "in the recording, ~ inaudible (not counted)")
        lines.extend(matrix(graded, FIRST))
        lines.append(f"  {counts_line(first)}")
        lines.append("(ii) the later stages (the return as 'return'):")
        lines.extend(matrix(graded, LATER))
        lines.append(f"  {counts_line(later)}")
        if phases["n"]:
            lines.append(f"(phases, not stages: waiting, bayan, bayan-after) {counts_line(phases)}")
        lines.append("  per session: (i) ok15/late/missed  (ii) ok15/late/missed  wrong spurious backward early phase-in-Zikr  "
                     "follow: right% behind% ahead% phase% nothing%")
        per = {}
        for r in graded:
            g = r["grade"]
            f_ok = g["first"]["ok<=5s"] + g["first"]["ok<=10s"] + g["first"]["ok<=15s"]
            l_ok = g["later"]["ok<=5s"] + g["later"]["ok<=10s"] + g["later"]["ok<=15s"]
            fl = g["follow"] or {}
            extra = ""
            if job["kind"] == "dropouts":
                d = g["dropouts"]
                extra = (f"  dropouts {d['dropouts']} ({d['seconds_zeroed']:.0f} s), calls hit {d['calls_hit']}, "
                         f"missed not hit {d['missed_not_hit']}, right 30 s after {d['right_30s_after']}/{d['checked']}"
                         f"{' (where plain was right)' if d.get('against_plain') else ''}")
            lines.append(f"  {r['job']['key']:<5} ({f_ok}/{g['first']['late']}/{g['first']['missed']})  "
                         f"({l_ok}/{g['later']['late']}/{g['later']['missed']})  {g['wrong']} {g['spurious']} {g['backward']} "
                         f"{g.get('early', 0)} {g.get('phase_wrong', 0)}"
                         f"{'  CASCADE' if g['cascade'] else ''}   {fl.get('right', 0):5.1f} {fl.get('behind', 0):5.1f} "
                         f"{fl.get('ahead', 0):5.1f} {fl.get('phase', 0):5.1f} {fl.get('nothing', 0):5.1f}{extra}")
            for e in g["extra"]:
                if e["verdict"] in ("wrong", "spurious", "backward", "phase-in-zikr"):
                    lines.append(f"        {e['verdict']}: {e['stage']} @{e['shown_t']:.1f}"
                                 f"{' during ' + e['during'] + chr(39) + 's call' if e['during'] else ''}  ({e['why'][:70]})")
            for row in g["rows"]:
                if row["verdict"] == "early" and not row["inaudible"] and row["table"] != "phase":
                    lines.append(f"        early: {row['stage']} shown @{row['shown_t']:.1f}, called @{row['truth_t']:.1f}")
            per[r["job"]["key"]] = dict(first=strip(g["first"]), later=strip(g["later"]), wrong=g["wrong"],
                                        spurious=g["spurious"], backward=g["backward"], cascade=g["cascade"],
                                        early=g.get("early", 0), phase_wrong=g.get("phase_wrong", 0), bad=g.get("bad", 0),
                                        follow=g["follow"], dropouts=g.get("dropouts"))
        follows = [r["grade"]["follow"]["right"] for r in graded if r["grade"]["follow"]]
        summary[variant] = dict(kind=job["kind"], description=describe(variant, job), first=first, later=later,
                                phases=phases, wrong=sum(g["wrong"] for g in grades),
                                spurious=sum(g["spurious"] for g in grades), backward=sum(g["backward"] for g in grades),
                                early=sum(g.get("early", 0) for g in grades), phase_wrong=sum(g.get("phase_wrong", 0) for g in grades),
                                bad=sum(g.get("bad", 0) for g in grades),
                                cascades=sum(g["cascade"] for g in grades),
                                dropped_by_relay=sum(len(g["dropped"]) for g in grades),
                                follow_right_mean=round(float(np.mean(follows)), 1) if follows else None, sessions=per)
        if job["kind"] == "threaded":
            checks = [r["stats"].get("score", {}) for r in graded if r.get("stats")]
            summary[variant]["readings"] = {r["job"]["key"]: r.get("stats") for r in graded}
            if checks:
                lines.append("  simulated server call check per session (median/max s): " + ", ".join(
                    f"{r['job']['key']} {r['stats']['score']['sim_median']}/{r['stats']['score']['sim_max']}"
                    for r in graded if r.get("stats", {}).get("score")))
                lines.append("  talk readings superseded/skipped: " + ", ".join(
                    f"{r['job']['key']} {r['stats'].get('dropped', 0)}/{r['stats'].get('skipped', 0)}" for r in graded))
    lines.append("")
    lines.append("=== variants compared ===")
    lines.append(f"{'variant':<15} | {'(i) opening + 1st Latifa':<52} | {'(ii) later stages':<52} | "
                 f"{'wrng spur back erly phas':<24} | follow")
    lines.append(f"{'':<15} | {'n  ok5 ok10 ok15 late miss    p50    p90    max':<52} | "
                 f"{'n  ok5 ok10 ok15 late miss    p50    p90    max':<52} | {'':<24} | right%")
    for variant, entry in summary.items():
        if entry["kind"] in ("bayan", "join", "restart"):
            continue
        lines.append(f"{variant:<15} | {short(entry['first']):<52} | {short(entry['later']):<52} | "
                     f"{entry['wrong']:>4} {entry['spurious']:>4} {entry['backward']:>4} {entry.get('early', 0):>4} "
                     f"{entry.get('phase_wrong', 0):>4} | {entry['follow_right_mean']}")
    for variant, entry in summary.items():
        if entry["kind"] == "join":
            lines.append(f"{variant:<15} | {len(entry['joins'])} joins: right by the 2nd call {entry['right_by_second']}, never right "
                         f"{entry['never']}, a wrong stage first {entry['wrong_stage_first']}, bad cards {entry['bad']}, "
                         f"right after p50 {entry['to_right_p50']} s / p90 {entry['to_right_p90']} s")
        if entry["kind"] == "restart":
            lines.append(f"{variant:<15} | {len(entry['restarts'])} restarts: later calls within 15 s {entry['ok']}/{entry['n']}, "
                         f"bad cards {entry['bad']}")
        if entry["kind"] == "bayan":
            lines.append(f"{variant:<15} | false Zikr stages in the Bayans: {entry['false_stages']}"
                         f" (beyond a Tasbih: {entry.get('false_beyond_tasbih', 0)})")
    return summary, lines


def strip(t: dict) -> dict:
    return {k: v for k, v in t.items() if k != "latencies"}


def short(t: dict) -> str:
    def f(v):
        return f"{v:+6.1f}" if v is not None else "     -"
    return (f"{t['n']:>2} {t['ok<=5s']:>4} {t['ok<=10s']:>4} {t['ok<=15s']:>4} {t['late']:>4} {t['missed']:>4} "
            f"{f(t['p50'])} {f(t['p90'])} {f(t['max'])}" + (f" early {t['early']}" if t["early"] else ""))


def counts_line(t: dict) -> str:
    counts = ", ".join(f"{v} {t[v]}" for v in VERDICTS if t[v])
    return (f"n={t['n']}: {counts or 'none'}; latency p50 {t['p50']} s, p90 {t['p90']} s, max {t['max']} s"
            + (f"; {t['inaudible']} inaudible not counted" if t["inaudible"] else ""))


def matrix(results: list, stages: list, width: int = 7) -> list[str]:
    lines = [f"  {'key':<5}" + "".join(f"{ABBR.get(s, s)[:width - 1]:>{width}}" for s in stages)]
    for r in results:
        rows = {row["stage"]: row for row in r["grade"]["rows"]}
        cells = []
        for stage in stages:
            row = rows.get(stage)
            if row is None:
                cell = "."
            else:
                cell = "M" if row["latency"] is None else f"{row['latency']:+.1f}"
                if row["inaudible"]:
                    cell += "~"
            cells.append(f"{cell:>{width}}")
        lines.append(f"  {r['job']['key']:<5}" + "".join(cells))
    return lines


# MARK: - Calibration and the self-test

def cpu_load() -> float | None:
    try:
        import psutil
        return float(psutil.cpu_percent(interval=1.0))
    except Exception:  # noqa: BLE001
        return None


def calibrate(module, recordings: Path, threads: int, out_path: Path, call_reading: str = "score",
              rounds: int = 2) -> dict:
    """This laptop's time per reading, on `threads` threads, for clips of
    several lengths (the call clips at the truth's calls, the talk clips from
    the 10 November Bayan): a line seconds = a + b x clip seconds per reading
    through the median at each length, and slow = the server's call check
    (3.2 s) over this laptop's at the call clip's length. The readings are
    timed in turn, clip by clip, so that they share whatever else the
    machine is doing: the calibrated timing uses only each reading's time
    against the call check's (the call check itself is the server's 3.2 s),
    which a steady load on the laptop leaves as it is."""
    before = cpu_load()
    picker = make_picker(module, lambda *a: None, lambda: None, inline=True, threads=threads)
    names = [n for n in reading_names(module) if callable(getattr(picker, n, None))]
    clips: dict = {"call": [], "talk": []}
    for key in ("d13", "d14", "t12", "t13", "d11"):
        raw = load_truth(key, recordings)
        if raw is None or not (recordings / KEYS[key]).exists():
            continue
        x = read_wav(recordings / KEYS[key])
        for t in [float(c["t"]) for c in raw["calls"] if stage_of(c) in LATER][:4]:
            for length in (3.0, CALL_CLIP_SECONDS, 8.0):
                a = int((t - 0.3) * RATE)
                clips["call"].append((length, x[a:a + int(length * RATE)].copy()))
    bayan = find_bayan(BAYANS["b10"])
    if bayan is not None:
        x = read_wav(bayan)
        for t in range(45, 900, 75):
            for length in (2.5, 5.0, 8.0):
                clips["talk"].append((length, x[int(t * RATE):int((t + length) * RATE)].copy()))
    pools = {}
    for name in names:
        kind = CALIBRATE_AS.get(name)
        pools[name] = clips[kind] if kind else clips["call"] + clips["talk"]
        getattr(picker, name)(pools[name][0][1])  # the models load
        getattr(picker, name)(pools[name][1][1])
    samples: dict = {name: [] for name in names}
    longest = max(len(pool) for pool in pools.values())
    for _ in range(rounds):
        for i in range(longest):
            for name in names:  # in turn: the readings share the machine's load
                if i < len(pools[name]):
                    length, clip = pools[name][i]
                    wall, cpu = time.perf_counter(), time.process_time()
                    getattr(picker, name)(clip)
                    samples[name].append((length, time.perf_counter() - wall, time.process_time() - cpu))
    fits, detail = {}, {}
    for name in names:
        lengths = np.array([s[0] for s in samples[name]])
        seconds = np.array([s[1] for s in samples[name]])
        unique = sorted(set(lengths.tolist()))
        medians = [float(np.median(seconds[lengths == L])) for L in unique]
        b, a = np.polyfit(unique, medians, 1) if len(unique) > 1 else (0.0, medians[0])
        fits[name] = [round(float(a), 4), round(float(b), 4)]
        detail[name] = dict(clips=CALIBRATE_AS.get(name, "both"), n=len(samples[name]),
                            median_by_length={f"{L:g}": round(m, 3) for L, m in zip(unique, medians)},
                            cpu_median=round(float(np.median([s[2] for s in samples[name]])), 3))
    if call_reading not in fits:
        raise SystemExit(f"no reading '{call_reading}' to set the server's speed by: pass --call-reading "
                         f"(this follower's readings: {', '.join(fits) or 'none'})")
    a, b = fits[call_reading]
    laptop_call = a + b * CALL_CLIP_SECONDS
    slow = SERVER_CALL_SECONDS / laptop_call
    out = dict(threads=threads, fits=fits, detail=detail, laptop_call_seconds=round(laptop_call, 3),
               server_call_seconds=SERVER_CALL_SECONDS, slow=round(slow, 3), call_reading=call_reading,
               server_seconds_at={name: {k: round(slow * (fits[name][0] + fits[name][1] * float(k)), 2)
                                         for k in detail[name]["median_by_length"]} for name in names},
               cpu_load_before=before, cpu_load_after=cpu_load(), made=time.strftime("%Y-%m-%d %H:%M:%S"),
               follower=getattr(module, "__bench_path__", None))
    out_path.parent.mkdir(parents=True, exist_ok=True)
    with open(out_path, "w", encoding="utf-8") as f:
        json.dump(out, f, indent=1)
    return out


def selftest(module, tag: str, keys: list, cache_dir: Path, recordings: Path) -> bool:
    """This bench's replay and grade against grade_truth's, inline, on the
    same readings: the same events, and the same verdicts (ok = any ok band)."""
    good = True
    rules = relay_rules(module)
    for key in keys:
        gt.RECORDINGS.setdefault(key, KEYS[key])  # in memory only: grade_truth's table has no t14
        mine_cache = SharedCache(cache_dir / f"{tag}-{key}.pkl")
        x = read_wav(recordings / KEYS[key])
        mine = replay(module, rules, x, tahajjud=key.startswith("t"), cache=mine_cache, names=reading_names(module),
                      start_stage=gt.START.get(key), start_at=gt.START_AT.get(key, 0.0))
        theirs_cache = gt.Cache(None)
        theirs_cache.data = dict(mine_cache.data)
        theirs, _ = gt.replay(module, key, "inline", 8.0, 1.0, 1.0, theirs_cache, recordings, quiet=True)
        same_events = [(round(t, 1), s, w) for t, s, w in mine["events"]] == [(round(t, 1), s, w) for t, s, w in theirs]
        raw = load_truth(key, recordings)
        g_mine = grade_events(key, mine["events"], raw, start_stage=gt.START.get(key),
                              info=truth_info(raw, gt.START.get(key)))
        g_theirs = gt.grade(key, theirs, recordings)

        def collapse(v):
            return "ok" if v.startswith("ok") else v

        a = [(r["stage"], r["truth_t"], collapse(r["verdict"]), r["shown_t"]) for r in g_mine["rows"]]
        b = [(r["stage"], r["truth_t"], r["verdict"], r["picker_t"]) for r in g_theirs["rows"]]
        same_rows = a == b
        ea = sorted((e["stage"], round(e["shown_t"], 1), "phase" if e["verdict"] == "phase-in-zikr" else e["verdict"])
                    for e in g_mine["extra"])
        eb = sorted((e["stage"], round(e["picker_t"], 1), e["verdict"].split(" ")[0]) for e in g_theirs["extra"])
        same_extra = ea == eb
        print(f"selftest {key}: events {'same' if same_events else 'DIFFERENT'} ({len(mine['events'])} vs {len(theirs)}), "
              f"rows {'same' if same_rows else 'DIFFERENT'}, extras {'same' if same_extra else 'DIFFERENT'}", flush=True)
        if not same_rows:
            for p, q in zip(a, b):
                if p != q:
                    print(f"    mine {p}  grade_truth {q}")
        if not same_extra:
            print(f"    mine {ea}\n    grade_truth {eb}")
        good = good and same_events and same_rows and same_extra
    return good


# MARK: - Main

def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0], formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--follower", default=str(RELAY_DIR / "audio_picker.py"),
                        help="the follower: a .py file, or a folder holding audio_picker.py (default: the current picker)")
    parser.add_argument("--tag", default=None, help="names its readings cache and results (default: <file stem>-<fingerprint>)")
    parser.add_argument("--keys", default="all", help="comma-separated session keys (default: every one with a truth file)")
    parser.add_argument("--recordings", default=str(RECORDINGS_DIR))
    parser.add_argument("--cache", default=str(DATA_DIR / "cache"), help="the readings cache folder")
    parser.add_argument("--out", default=None, help="the results folder (default: follower-data/bench-<tag>)")
    parser.add_argument("--jobs", type=int, default=6, help="parallel processes (at most 8; the threaded phase uses up to 8)")
    parser.add_argument("--threads", type=int, default=2, help="model threads per process for readings not in the cache")
    parser.add_argument("--no-plain", action="store_true", help="skip the plain inline replays")
    parser.add_argument("--shift-ms", default=None, help="e.g. 0,-40,-20,30,60,100: the call clips this many ms later")
    parser.add_argument("--shift-mode", choices=("auto", "clip", "signal"), default="auto",
                        help="clip: grade_truth's call-clip shift (needs the follower's _check); signal: the whole sound")
    parser.add_argument("--threaded", action="store_true", help="the threaded live-timing replay at the server's speed")
    parser.add_argument("--speed", type=float, default=8.0, help="threaded: the sound fed at this many times real time")
    parser.add_argument("--slow", default="auto", help="threaded: the server over this laptop (auto: from the calibration)")
    parser.add_argument("--timing", choices=("calibrated", "measured"), default="calibrated")
    parser.add_argument("--calibration", default=None, help="the calibration file (default: <out>/calibration.json)")
    parser.add_argument("--ack", type=float, default=1.0, help="threaded: seconds until the platform shows a stage given")
    parser.add_argument("--dropouts", type=float, nargs="?", const=0.5, default=None, help="zeroed spans per minute (0.5)")
    parser.add_argument("--dropout-seed", type=int, default=1)
    parser.add_argument("--dropout-len", default="1,5", help="the shortest and longest zeroed span, s")
    parser.add_argument("--join-late", action="store_true")
    parser.add_argument("--join-points", type=int, default=3, help="seeded points in the Zikr, besides the 1st Latifa + 60 s")
    parser.add_argument("--join-seed", type=int, default=1)
    parser.add_argument("--bayans", action="store_true")
    parser.add_argument("--bayan-tahajjud", action="store_true", help="the Bayans under the Tahajjud's rules too")
    parser.add_argument("--join-threaded", action="store_true", help="the joins also threaded at the server's speed")
    parser.add_argument("--restart", action="store_true", help="the relay restarted mid-Zikr, the platform showing a stage")
    parser.add_argument("--noopen", action="store_true", help="the opening not heard (zeroed up to the 1st Latifa's call)")
    parser.add_argument("--kalimah", action="store_true", help="a real Tasbih pasted into the Bayans (the 3rd Kalimah quoted)")
    parser.add_argument("--threaded-jobs", type=int, default=8, help="processes for the threaded phase (mostly asleep)")
    parser.add_argument("--all-variants", action="store_true")
    parser.add_argument("--cold", action="store_true", help="no host's typed cue at all (9 November)")
    parser.add_argument("--fresh", action="store_true", help="run every replay again, even those saved")
    parser.add_argument("--grade-only", action="store_true", help="grade the saved replays, run nothing")
    parser.add_argument("--verify", type=int, default=0, help="make this many cached readings again per reading and compare")
    parser.add_argument("--calibrate", action="store_true", help="time this laptop's readings and write the calibration")
    parser.add_argument("--calibrate-threads", type=int, default=4)
    parser.add_argument("--call-reading", default="score",
                        help="the reading that is the call check (its time is pinned to the server's 3.2 s)")
    parser.add_argument("--selftest", default=None, help="keys: this bench's replay against grade_truth.replay")
    parser.add_argument("--holdout", action="store_true",
                        help="every replay of session <key> runs with FOLLOWER_HOLDOUT=<key>: a follower that reads it "
                             "uses its parameters fitted without that session (an honest replay)")
    args = parser.parse_args()
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    args.dropout_len = [float(v) for v in args.dropout_len.split(",")]
    args.jobs = max(1, min(8, args.jobs))
    if args.all_variants:
        args.shift_ms = args.shift_ms or ",".join(str(s) for s in SHIFTS)
        args.threaded = args.join_late = args.bayans = args.bayan_tahajjud = True
        args.join_threaded = args.restart = args.noopen = args.kalimah = True
        args.dropouts = args.dropouts or 0.5
    recordings = Path(args.recordings)
    follower = Path(args.follower).resolve()
    if follower.is_dir():
        follower = follower / "audio_picker.py"
    module = load_follower(follower, "bench_follower_main")
    tag = args.tag or f"{follower.stem}-{fingerprint(module)}"
    out_dir = Path(args.out) if args.out else DATA_DIR / f"bench-{tag}"
    cache_dir = Path(args.cache)
    calibration_path = Path(args.calibration) if args.calibration else out_dir / "calibration.json"
    print(f"follower {follower} (sha1 {file_sha1(follower)[:10]}), tag {tag}; results {out_dir}; cache {cache_dir}")

    if args.calibrate:
        result = calibrate(module, recordings, args.calibrate_threads, calibration_path, args.call_reading)
        print(json.dumps(result, indent=1))
        return
    keys = list(KEYS) if args.keys == "all" else [k.strip() for k in args.keys.split(",") if k.strip()]
    keys = sorted(keys, key=key_order)
    if args.selftest:
        ok = selftest(module, tag, [k for k in args.selftest.split(",") if k], cache_dir, recordings)
        print("selftest", "PASSED" if ok else "FAILED")
        return
    missing = [k for k in keys if load_truth(k, recordings) is None or not (recordings / KEYS[k]).exists()]
    if missing:
        print(f"skipped (no truth file or recording yet): {', '.join(missing)}")
    keys = [k for k in keys if k not in missing]
    timing = None
    if args.threaded:
        if args.slow == "auto":
            if not calibration_path.exists():
                print("no calibration yet: calibrating this laptop first")
                calibrate(module, recordings, args.calibrate_threads, calibration_path, args.call_reading)
            with open(calibration_path, encoding="utf-8") as f:
                cal = json.load(f)
            timing = dict(mode=args.timing, slow=cal["slow"], fits=cal["fits"])
        else:
            timing = dict(mode="measured" if args.timing == "measured" else args.timing, slow=float(args.slow), fits={})
            if args.timing == "calibrated" and calibration_path.exists():
                with open(calibration_path, encoding="utf-8") as f:
                    timing["fits"] = json.load(f)["fits"]
    shift_mode = args.shift_mode if args.shift_mode != "auto" else ("clip" if can_shift_clips(module) else "signal")
    phases = build_jobs(args, keys, follower, follower_digest(follower), tag, cache_dir, out_dir, recordings, timing, shift_mode)
    if not args.grade_only:
        run_phases(phases, args.jobs, args.fresh, max(1, min(8, args.threaded_jobs)))
    results = []
    for job in [job for phase in phases for job in phase]:
        path = Path(job["path"])
        if path.exists():
            with open(path, encoding="utf-8") as f:
                results.append(json.load(f))
    summary, lines = summarize(results, recordings)
    head = [f"bench {time.strftime('%Y-%m-%d %H:%M')}: follower {follower} (sha1 {file_sha1(follower)[:10]}), tag {tag}",
            f"sessions: {', '.join(keys)}" + (f"; skipped (no truth yet): {', '.join(missing)}" if missing else "")]
    text = "\n".join(head + lines)
    print(text)
    out_dir.mkdir(parents=True, exist_ok=True)
    with open(out_dir / "summary.txt", "w", encoding="utf-8") as f:
        f.write(text + "\n")
    with open(out_dir / "summary.json", "w", encoding="utf-8") as f:
        json.dump(dict(follower=str(follower), follower_sha1=file_sha1(follower), tag=tag, keys=keys, skipped=missing,
                       made=time.strftime("%Y-%m-%d %H:%M:%S"), timing=timing, variants=summary), f, ensure_ascii=False, indent=1)


if __name__ == "__main__":
    main()
