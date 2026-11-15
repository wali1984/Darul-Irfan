"""The relay's audio picker: names the Zikr's stage from the room's sound.

The Zikr runs in one fixed order (owner, 2026-11-06 and 11-11): the opening
recitations (Tasbih, Istighfar, Shahadah, Ta'awwudh, Basmalah), the seven
Latifas, the return to the 1st Latifa, the six Muraqabat, then the Shajra.
Each stage after the opening is called out loud by the leader.

Until 13 November the picker read 5 s of the room every second with Whisper
base and matched the text against spellings: every session brought new
garbled spellings, the readings piled up behind each other on the server,
and two reading paths raced each other (12 November: Ahadiyat, then the 1st
Latifa, then Ahadiyat again). The audit of the 8 recorded Zikrs (9-13
November) showed a better way, and this is it:

  1. WHEN: the room's loudness finds a call. A call is a shout 15-50 dB over
     the room (the Zikr's sound in the Lataif, near-silence in the
     Muraqabat), so a causal burst finder hears it at once; only the first
     3 s of a burst are looked at, as that is all there is live.
  2. WHICH: the order says which stage comes next, and no stage comes
     sooner after the last than the shortest one measured.
  3. CHECK: Whisper scores the burst against the 16 fixed call phrases (a
     closed set - nothing is transcribed, no spellings). The next stage is
     taken when its phrase is about as likely as the best; two or three
     stages ahead only on a clear lead (a call was missed); never back.
  4. The 1st Latifa is called inside the opening recitation, so it has no
     burst of its own: the room's level drops by 15 dB once the opening ends
     and the Zikr starts, and that drop is the 1st Latifa.
  5. Before the Zikr and after the Shajra a cheap reading every 5 s (2.5 s
     when voice starts after a silence: maybe the opening) tells talk (a
     Bayan) from silence and finds the opening recitations. Never during
     the Lataif and Muraqabat.

Every stage, from whichever reading, goes through one place (_give) that
checks it against the stage the picker last gave: two readings can never
post a stage behind another. The return to the 1st Latifa is the picker's
own "raabta" step (Raabta's place in the order). The picker hands the relay
"raabta" so the relay's own order check knows it is the return (a 1st Latifa
after the 6th is otherwise behind); the relay posts it as "latifa-1"
(platform_id): the apps show the 1st Latifa, never "Raabta".
"""

from __future__ import annotations

import re
import threading
import time
from collections import deque

import numpy as np

RATE = 16_000
FRAME = RATE // 10  # 100 ms

ORDER = ["tasbih", "latifa-1", "latifa-2", "latifa-3", "latifa-4", "latifa-5", "latifa-6", "latifa-7",
         "raabta", "ahadiyat", "maiyyat", "aqrabiyyat", "sair-kaaba", "rauza-athar", "masjid-nabawi", "shajra"]
OPENING = ("tasbih", "istighfar", "shahadah", "taawwudh", "basmalah")
RETURN = "raabta"  # the return to the 1st Latifa after the 7th holds Raabta's place; posted as "latifa-1"

# What the room is doing outside the stages (owner, 11 November): nothing
# playing, a Bayan before the Zikr, a Bayan after it. Stages on the platform
# like any other; to the picker the first two are "no stage yet" and the
# last is "after the Shajra".
WAITING, BAYAN, BAYAN_AFTER = "waiting", "bayan", "bayan-after"

# --- When: the burst finder ---------------------------------------------------
# The room's background is the 90th percentile of the last 20 s of levels;
# a burst starts BURST_OVER dB above it (and never below BURST_FLOOR, so
# breaths over a digitally silent room are not bursts). Measured on the 8
# recordings: calls peak at a median 80 dB, 54 dB over the room (13.5 dB at
# the least), and 106 of 110 calls after the 1st make a burst.
BACKGROUND_SECONDS = 20.0
BURST_OVER = 8.0
BURST_FLOOR = 45.0
BURST_LONGEST = 12.0   # a burst is cut here (a call and its ayah)
BURST_REST = 1.5       # seconds after a burst before the next can start
BURST_RISE = 12.0      # inside a burst, this far over its last 2 s starts a new one
FEATURE_SECONDS = 3.0  # live, only a burst's first seconds are there to judge
# A burst is a call candidate only if it is loud, well over the room, voiced
# for a while, and not much quieter than the calls already heard this
# session (the leader's own voice through the same mic). Measured: calls
# 64-88 dB; in the 11 November Daily the Muraqaba calls came 10 dB under its
# Latifa calls, so the last check is loose. The leader's short words between
# calls are as loud as calls, which is why the words are checked too.
GATE_PEAK = 60.0
GATE_OVER = 10.0
GATE_VOICED = 0.3      # seconds above the room by 6 dB within FEATURE_SECONDS
GATE_UNDER_CALLS = 15.0  # dB under the median of the last 3 calls' peaks

# --- Which: the shortest stages -----------------------------------------------
# Measured on the 8 recordings (ground truth, 9-13 November), the shortest
# of each: a Latifa 116 s (13 Nov, 6th to 7th), the 7th to the return 146 s,
# the return to Ahadiyat 28 s, a Muraqaba 88 s (12 Nov), the last Muraqaba
# to the Shajra 110 s. The gaps sit 15-45% under those, so a short stage on
# another day still gets through, while the leader's words a minute into a
# stage cannot be taken for the next call.
GAP_LATIFA = 100.0
GAP_AHADIYAT = 20.0
GAP_MURAQABA = 75.0
GAP_SHAJRA = 60.0
# A stage a host typed (or tapped in the app) is late: counted from this
# long before it was seen (hosts type 30-120 s after the call).
TYPED_LATE = 60.0
# A platform stage behind the picker's, this soon after the picker gave
# its own, is the platform's old stage read late, not a host's correction.
STALE_READ = 20.0

# --- Check: the closed set ----------------------------------------------------
# Each call is one of these phrases. A burst is scored against all of them
# (mean token log-probability given the clip); "x-allah" and "x-music" are
# what the Zikr's own sound and the room's noise score best as.
PHRASES = [
    ("latifa-1", "پہلا لطیفہ"), ("latifa-1q", "لطیفہ قلب"), ("latifa-2", "دوسرا لطیفہ"), ("latifa-3", "تیسرا لطیفہ"),
    ("latifa-4", "چوتھا لطیفہ"), ("latifa-5", "پانچواں لطیفہ"), ("latifa-6", "چھٹا لطیفہ"), ("latifa-7", "ساتواں لطیفہ"),
    ("ahadiyat", "مراقبہ احدیت"), ("maiyyat", "مراقبہ معیت"), ("aqrabiyyat", "مراقبہ اقربیت"),
    ("sair-kaaba", "مراقبہ سیر کعبہ"), ("rauza-athar", "مراقبہ روضہ اطہر"), ("masjid-nabawi", "مراقبہ مسجد نبوی"),
    ("shajra", "الحمد للہ رب العالمین"), ("x-allah", "اللہ اللہ"), ("x-music", "موسیقی"),
]
CLIP_BEFORE = 0.3   # seconds of the clip before the burst began
CLIP_AFTER = 5.0    # ...and after: the call's words (a lead-in "اللہ اللہ" comes first)
# Measured on the 8 recordings (every gated burst scored with Whisper small):
# a real call's phrase is the best stage phrase, or loses only to a stage
# just behind it that sounds alike (by up to 0.28); the room's noise and
# the leader's other words score their best as "x-music" by 1.07 or more
# over the expected phrase. The margins sit in the middle of the ranges
# that gave no wrong stage on any recording (tests/grade_truth.py).
NEXT_MARGIN = 0.35  # the next stage: its phrase within this of the best other stage's still to come...
NOISE_MARGIN = 0.8  # ...and within this of "x-music" (not the room's noise) and of any stage behind
NOISE_MARGIN_BEST = 1.5  # the best stage phrase of all still needs to be within this of "x-music"
JUMP_MARGIN = 0.2   # two or three ahead: that stage's phrase leads all others by this
JUMP_MARGIN_LATIFA = 0.5  # ...a Latifa's by this (the numbers sound alike)
JUMP_AHEAD = 3
UNREAD_AHEAD = 1  # calls heard and not understood let the next call be at most this many stages further
JUMP_GUESSED = 6  # after a 1st Latifa only guessed from the Zikr's sound: any later Latifa, on a clear lead

# --- Before the Zikr and after the Shajra: the talk reading -----------------
LISTEN_EVERY = 5.0    # seconds between readings (only before the Zikr's 1st Latifa and after the Shajra)
LISTEN_SECONDS = 5.0
LISTEN_CLOSE = 2.5    # ...this often in the first CLOSE_SECONDS of voice after a silence, before the Zikr
CLOSE_SECONDS = 45.0
LISTEN_STALE = 10.0   # a talk reading this old when its turn comes is skipped
SOUND_PEAK = 200      # the relay's own rule for "there is sound" (audio_io.PcmBuffer.last_sound)
WAITING_QUIET = 20.0  # before the Zikr, this long without a sound: nothing is playing
BAYAN_QUIET = 60.0    # a Bayan's pause is not its end
# A Bayan: talk for BAYAN_SPAN, in BAYAN_TALK of the readings (at least
# BAYAN_READS of them). Longer than any opening recitation measured (22-33 s
# from the Tasbih to the 1st Latifa), so an opening read as talk is never a
# Bayan even when its words were not recognised (12 November).
BAYAN_SPAN = 35.0
BAYAN_READS = 7
BAYAN_TALK = 0.85
RECITED_RECENTLY = 60.0  # ...and no Tasbih, Istighfar or Shahadah was read in the last minute
PHASE_GAP = 20.0      # a phase changes at most this often
AFTER_SHAJRA = 60.0   # the Bayan after the Zikr: never in the Shajra's first minute
AFTER_PAUSE = 8.0     # ...it comes after the mic changes hands (a pause this long)...
AFTER_TALK = 2        # ...and this many readings in a row of talk
AFTER_LONG = 150.0    # with no pause: 4 of the last 5 readings talk, this long after the Shajra

# --- The 1st Latifa: the end of the opening ----------------------------------
# The opening recitation runs at 64-76 dB (per-second loudest frame); when
# the Zikr starts the room drops more than 15 dB. Measured on the 6
# recordings with an opening: within 1.5 s of the 1st Latifa's call.
OPENING_LEVEL = 10.0  # seconds of the opening that set its level
OPENING_DROP = 15.0
OPENING_DROP_SECONDS = (4, 5)  # 4 of 5 seconds that far under it
OPENING_LATEST = 60.0  # no drop seen this long after the opening began: the 1st Latifa anyway

# The opening recitations always come first, in this order (owner
# 2026-11-06: "tasbih always goes in order when the Zikr starts, before the
# 1st Latifa"). They are Arabic, so they are read as Arabic too.
RECITATION_WORDS = [
    # 2026-11-10: "سوحان الله و الحمد لله و لا ..." (و for ب); 12 November:
    # "اوان اللہ والحندر اللہ" - the shape "…وان اللہ والح…" is the Tasbih's.
    ("tasbih", r"س[بو]?ح[اـ]?ن|سبحن|سوان ال|[اجس]?وان ال\S* ?و ?ال?ح"),
    ("istighfar", r"ستغفر|استغفار|استغف|اسقاف ال|صفلار|سفلار|استفن|[اأ]سف ل?ن?رب|رب[يی] من ك|رب[یي]م ا?ن ?کول"),
    ("shahadah", r"[أا]شهد|شهد [أا]ن|[أا]?شاد[رن]? |اوشاد|شادن"),
    ("taawwudh", r"[أا]عوذ|عوذ ب|[أا]وز بال|عوز بال"),
    ("basmalah", r"بسم|مسم ال|ر[حخ]مان"),
]
# The Tasbih before any stage needs more than "سبحان اللہ" (a Bayan says it):
# its next words too ("والحمد لله", "الله اكبر", the third Kalima).
TASBIH_MORE = r"حمد|حند|حنل|[اأ]كبر|اکبر|لا ?[إا]له|ایلہ|لا ?حول|حول ب|قوات|قوة|عظيم|عظیم|مكب|مکب"
OPENING_RUN = 3        # three different recitations in OPENING_WINDOW (one of the first three) are the opening
OPENING_WINDOW = 45.0
# The Tahajjud has no Bayan; when the room is joined after its opening
# (11 November) the first sound is the Zikr itself: this much of it, read
# as no talk, is the 1st Latifa. Only when the session began in silence and
# the Zikr's sound came after it (11 November: 20 s of nothing, then the
# Zikr): a relay that joins with the Zikr already sounding has come in at
# some unknown Latifa (9 November: the 4th), and waits for a call it can
# read or a host's typed stage instead of guessing the 1st.
ZIKR_ALONE = 10.0
ZIKR_ALONE_WITHIN = 120.0  # ...and only this long after the session's first sound
BEGAN_QUIET = 5.0  # "began in silence": this long with no sound from the session's start
# The call model is 480 MB: if it cannot be loaded (not downloaded, no
# network) the picker tries again this often, off the worker thread, and
# meanwhile checks no calls (the base model, measured as the call model,
# gave 12 wrong stages over the 8 recordings: no stage is better than a
# wrong one, and the hosts' typed cues still carry the stages).
LOAD_RETRY = 300.0
# The relay starts the picker afresh at the room's join (15 November) and,
# when the platform's session begins, calls announce() instead of reset():
# the stage (else the phase) the picker gave since the join is given again
# for the platform - it was given before any session was live, and the
# relay posts only to a live one - if it was given this recently. A start
# 8 s into the opening used to wipe the opening and the 1st Latifa.
ANNOUNCE_WITHIN = 300.0


def level_db(frame: np.ndarray) -> float:
    return float(20 * np.log10(np.sqrt(np.mean(frame.astype(np.float32) ** 2)) + 1))


def is_talk(text: str) -> bool:
    """Whether a reading is speech (a Bayan, a recitation) rather than the
    Zikr's sound, which reads as nothing or one or two words over and over."""
    words = text.split()
    return len(words) >= 3 and len(set(words)) >= 3


def recitation(text: str) -> int | None:
    """The first opening recitation a reading names, as its index in OPENING."""
    for index, (_, pattern) in enumerate(RECITATION_WORDS):
        if re.search(pattern, text):
            return index
    return None


def platform_id(stage: str) -> str:
    """The stage id the platform is given: the return to the 1st Latifa is
    posted as the 1st Latifa (owner, 9 and 11 November)."""
    return "latifa-1" if stage == RETURN else stage


def ahead(stage: str, current: str | None) -> bool:
    """Whether `stage` comes after `current` in the order. One step goes
    back: after the 7th Latifa the Zikr returns to the 1st, then the
    Muraqabat (owner, 9 and 11 November: "7th Latifa, 1st Latifa, Muraqabat")."""
    if current not in ORDER:
        return True
    if current == "latifa-7" and stage == "latifa-1":
        return True
    return stage in ORDER and ORDER.index(stage) > ORDER.index(current)


def next_stage(current: str | None) -> str | None:
    """The stage after `current` in the picker's order (the return is "raabta")."""
    if current is None or current in OPENING:
        return "latifa-1"
    if current not in ORDER:
        return None  # a custom stage or the dua: no step from there
    index = ORDER.index(current)
    return ORDER[index + 1] if index + 1 < len(ORDER) else None


def position(stage: str | None) -> int:
    """Where a stage sits in ORDER: -1 before the Zikr, 0 for any opening recitation."""
    if stage in OPENING:
        return 0
    return ORDER.index(stage) if stage in ORDER else -1


def min_gap(stage: str) -> float:
    if stage.startswith("latifa-") or stage == RETURN:
        return GAP_LATIFA
    if stage == "ahadiyat":
        return GAP_AHADIYAT
    if stage == "shajra":
        return GAP_SHAJRA
    return GAP_MURAQABA


def stage_scores(scores: dict[str, float], at: int) -> dict[str, float]:
    """The phrase scores by stage, from position `at`: the 1st Latifa's two
    phrases as one, and that one as the return once the Lataif are nearly done."""
    out = {key: value for key, value in scores.items() if not key.startswith("x-") and key != "latifa-1q"}
    first = max(scores["latifa-1"], scores.get("latifa-1q", -99.0))
    del out["latifa-1"]
    out[RETURN if at >= ORDER.index("latifa-6") else "latifa-1"] = first
    return out


def judge(scores: dict[str, float], at: int, reach: int = JUMP_AHEAD, unread: int = 0) -> tuple[str | None, str]:
    """From position `at`, the stage a scored call moves to (or None), and why.
    The next stage when its phrase is the best stage phrase, or near the
    best of the stages still to come and clearly not the room's noise; two
    or three ahead only when that stage's phrase leads every other by a
    margin (a call was missed), or - once the next stage's own phrase has
    failed - one further when it is the best stage phrase and a call was
    heard since the last stage and not understood (`unread`; it may have
    been a stage), though never the return that way; never back, never
    further."""
    expected = next_stage(ORDER[at] if at >= 0 else None)
    if expected is None:
        return None, "no stage after this one"
    by_stage = stage_scores(scores, at)
    ranked = sorted(by_stage.items(), key=lambda kv: -kv[1])
    (top, best), second = ranked[0], ranked[1][1]
    own = by_stage[expected]
    # A stage behind can never be given, so it is not a rival of the next
    # stage's phrase: like the room's noise it is only something the call
    # is not, and is held to the noise's margin (14 November: the 4th
    # Latifa's call scored the 1st and 2nd 0.6 over the 4th, the 6th 0.3
    # over it and the noise 0.7, and was refused as 0.6 under "the best").
    # The stage the picker is in stays a rival as before: its own call
    # heard again must not move the picker on.
    other = max((value for key, value in by_stage.items() if key != expected and not 0 <= position(key) < at), default=-99.0)
    behind = max((value for key, value in by_stage.items() if 0 <= position(key) < at), default=-99.0)
    noise = scores["x-music"]
    words = f"{top} {best:.2f}, {expected} {own:.2f}, noise {noise:.2f}"
    jump_to = position(top)
    margin = JUMP_MARGIN_LATIFA if top.startswith("latifa-") else JUMP_MARGIN
    if (position(expected) < jump_to <= at + reach and best - second >= margin
            and best >= noise - NOISE_MARGIN_BEST):
        return top, f"its words, {jump_to - at} ahead ({words}; lead {best - second:.2f})"
    if top == expected and own >= noise - NOISE_MARGIN_BEST:
        return expected, f"a call, its words the best ({words})"
    if own >= other - NEXT_MARGIN and own >= max(noise, behind) - NOISE_MARGIN:
        return expected, f"a call, next in the order ({words})"
    # The safety net, only once the next stage's own phrase has failed (14
    # November: the 4th's call was refused, and the 5th's - its phrase the
    # best of all - was then refused as "not the 4th", and so on down the
    # Lataif): one stage further after a call heard and not understood -
    # never more than UNREAD_AHEAD, and never the return (its phrase is the
    # 1st Latifa's, the best stage phrase of many a call that is not it:
    # 9 November, the 7th's call would have been given as the return).
    if (top != RETURN and position(expected) < jump_to <= min(position(expected) + min(unread, UNREAD_AHEAD), at + reach)
            and best >= noise - NOISE_MARGIN):
        return top, (f"its words the best, {jump_to - at} ahead: {jump_to - at - 1} call(s) before it "
                     f"heard and not understood ({words})")
    return None, f"not the next call ({words})"


class Bursts:
    """The causal burst finder: frame levels in, one burst at a time out. A
    burst ends when the level stays within 6 dB of the background for half a
    second (so its end is known half a second late), or at BURST_LONGEST."""

    def __init__(self) -> None:
        self.levels: deque = deque(maxlen=int(BACKGROUND_SECONDS * 10))
        self.burst: dict | None = None
        self.rest_until = -1.0

    def push(self, t: float, db: float) -> dict | None:
        """The level of the frame starting at `t`; returns a burst once its
        first FEATURE_SECONDS are in (or it ended sooner)."""
        out = None
        burst = self.burst
        if burst is None:
            if t >= self.rest_until and len(self.levels) >= 20:
                background = float(np.percentile(self.levels, 90))
                if db > max(background + BURST_OVER, BURST_FLOOR):
                    burst = self.burst = dict(t=round(t, 1), bg=background, levels=[db], told=False, done=False)
        else:
            levels = burst["levels"]
            under = float(np.median(levels[-20:])) if len(levels) >= 20 else None
            if under is not None and db > under + BURST_RISE:
                # A shout over a burst already going (11 November Tahajjud: the
                # Zikr's sound came back out of silence 8 s before the Rauza-e-
                # Athar call, and the call was inside that burst): a burst of
                # its own, over what the room was doing just before it.
                burst["done"], burst["dur"] = True, len(levels) / 10
                out = self._tell(burst)
                burst = self.burst = dict(t=round(t, 1), bg=max(burst["bg"], under), levels=[db], told=False, done=False)
            else:
                levels.append(db)
                background = burst["bg"]
                tail = levels[-5:]
                ended = len(levels) > 5 and tail[0] <= background + 3 and max(tail) <= background + 6
                if ended or len(levels) >= BURST_LONGEST * 10:
                    burst["done"] = True
                    burst["dur"] = (len(levels) - (5 if ended else 0)) / 10
                    self.burst = None
                    self.rest_until = t + BURST_REST - (0.4 if ended else 0)
        if out is None and burst is not None and (len(burst["levels"]) >= FEATURE_SECONDS * 10 or burst["done"]):
            out = self._tell(burst)
        self.levels.append(db)
        return out

    @staticmethod
    def _tell(burst: dict) -> dict | None:
        """A burst's features from its first seconds, once (None: told already, or a click)."""
        if burst["told"]:
            return None
        burst["told"] = True
        if burst["done"] and burst["dur"] < 0.3:
            return None  # a click, not a burst
        first = np.array(burst["levels"][:int(FEATURE_SECONDS * 10)])
        burst["peak"] = float(first.max())
        burst["voiced"] = float((first > burst["bg"] + 6).sum()) / 10
        return burst


class Picker:
    """Feed 16 kHz mono int16 audio; `on_stage(stage, why)` is called with a
    stage to post, or None and a line for the log, from the feeding thread
    or the one worker thread."""

    def __init__(self, on_stage, current_stage, model_name: str = "base", call_model: str = "small",
                 read_calls: bool = True, inline: bool = False, threads: int = 2) -> None:
        self.on_stage = on_stage
        self.current_stage = current_stage  # () -> the platform's stage id or None
        self.model_name = model_name  # the talk reading (before the Zikr, after the Shajra)
        self.call_model = call_model  # the closed-set check of a call
        self.read_calls = read_calls
        self.inline = inline  # tests and replays: every reading on the feeding thread, at once
        self.threads = threads
        self.model = None
        self.scorer = None
        self.load_lock = threading.Lock()  # the talk model
        self.score_lock = threading.Lock()  # the call model (its download must not hold up the talk readings)
        self.load_problem: str | None = None  # why the call model is not loaded, for the relay's health line
        self.load_failed_at = -1e9  # time.monotonic() of the last failed load
        self.loading: threading.Thread | None = None
        self.check_seconds: deque = deque(maxlen=20)  # wall seconds of the last call checks, for the health line
        self.tahajjud = False  # set by the relay per session: no Bayan, and the Zikr may be joined after its opening
        # Readings run on one worker thread (the server has two cores). Call
        # checks wait in their own queue and are never pushed out; of the
        # talk readings only the newest waits (an older one is superseded).
        self.lock = threading.RLock()  # the picker's stage: one decision at a time
        self.jobs_ready = threading.Condition()
        self.calls: deque = deque()
        self.listen_job = None
        self.worker: threading.Thread | None = None
        self.dropped = 0  # talk readings superseded by a newer one before their turn
        self.skipped = 0  # readings skipped when their turn came (a new session, or too old)
        self.generation = 0
        self.clock = 0.0
        self.pending = np.zeros(0, dtype=np.int16)
        self.audio: deque = deque(maxlen=int(30 * 10))  # 100 ms frames, the last 30 s
        self.reset_due = False
        self.announce_due = False  # announce() asked: served by the feeding thread at its next frame
        self.seconds: deque = deque(maxlen=120)  # (second's start, its loudest frame), the last 2 minutes
        self.second_max = 0.0
        self.last_sound = 0.0  # the relay's rule: a sample of at least SOUND_PEAK (none yet: as if just before the start)
        self._fresh()

    def _fresh(self) -> None:
        """A session's state."""
        self.bursts = Bursts()
        self.stage: str | None = None  # the picker's own stage (the return is "raabta")
        self.stage_at = -1e9           # when it began (a call's burst, or a typed cue less TYPED_LATE)
        self.lataif_done = False
        self.phase: str | None = None
        self.phase_at = -1e9
        self.platform_seen: object = object()  # the platform's stage as last seen (nothing seen yet)
        self.given: dict[str, float] = {}  # stage -> when the picker gave it (its own echoes come back from the platform)
        self.call_peaks: list[float] = []
        self.heard: deque = deque(maxlen=40)  # talk readings: (clip end, talk?, recitation index or None)
        self.recited: list[tuple[float, int]] = []
        self.opening_at: float | None = None  # when the opening began (from the reading that found it)
        self.shajra_pause: float | None = None  # the last pause after the Shajra began (the mic changing hands)
        self.zikr_from: float | None = None  # the Tahajjud's Zikr sound with no opening: since when
        self.session_start = getattr(self, "clock", 0.0)
        self.first_sound: float | None = None  # the session's first sound (None: none yet)
        self.began_quiet = False  # the session began in silence (ZIKR_ALONE may start the Zikr)
        self.guessed = False  # the stage came from ZIKR_ALONE, not a call: the next call may be further on
        self.began: dict[str, float] = {}  # stage -> when it began, as given (to restore it from its echo)
        self.last_listen = -1e9
        self.close_until = -1e9  # reading closely until then (voice after a silence, before the Zikr)
        self.waiting: deque = deque()  # call candidates waiting for CLIP_AFTER of their sound: (due, burst)
        # Calls checked and not understood in the picker's present stage that
        # may each have been a stage of their own: (burst, the stage then).
        self.unread: list[tuple[float, str | None]] = []

    def reset(self) -> None:
        """A new session: forget the last one, and skip its readings. The
        state is renewed by the feeding thread at its next frame (this runs
        on the relay's event loop, maybe while a frame is half done). The
        models load now, off the feeding thread, not at the first call (the
        call model is 480 MB: the 2nd Latifa would be late by its loading)."""
        with self.lock:
            self.generation += 1
            with self.jobs_ready:
                self.calls.clear()
                self.listen_job = None
            self.reset_due = True
        self.warm_in_background()

    def announce(self) -> None:
        """The platform's session has begun, and the relay keeps what the
        picker heard since the room's join (it calls this instead of
        reset()): the stage, else the phase, given since then is given again
        at the next frame - from the feeding thread, under the lock, as every
        stage is - if it was given in the last ANNOUNCE_WITHIN s. Only a
        flag here: the relay calls this on its event loop, which also paces
        the listeners' sound, so it never waits on a reading or a lock."""
        self.announce_due = True

    def _announce(self) -> None:
        """announce(), served at a frame (under the lock, after a reset that
        was due: a picker reset since has nothing to give). The newer of the
        stage the picker gave and the phase it gave (a phase only before any
        stage, or the Bayan after the Zikr), each only if recent."""
        stage, phase = self.stage, self.phase
        options = []
        at = self.given.get(stage) if stage is not None else None
        if at is not None and self.clock - at <= ANNOUNCE_WITHIN:
            options.append((at, stage))
        if phase is not None and self.clock - self.phase_at <= ANNOUNCE_WITHIN and (stage is None or phase == BAYAN_AFTER):
            options.append((self.phase_at, phase))
        if not options:
            return
        at, what = max(options, key=lambda option: option[0])
        why = f"heard {self.clock - at:.0f} s before the session went live @{self.clock:.1f}"
        if what != stage:
            self.on_stage(what, why)
            return
        self.given[stage] = self.clock  # its echo from the platform is the picker's own
        if self.on_stage(stage, why) is False:
            # Refused (behind the platform's stage): not the picker's own when
            # the platform's comes back; looked at again next frame.
            self.given.pop(stage, None)
            self.platform_seen = object()

    def warm_in_background(self) -> None:
        """Loads the models on a thread of their own (the relay calls this at
        start-up too, so a missing model shows in its log before a session)."""
        if self.inline or not self.read_calls or "score" in vars(self):
            return  # a replay or a test: its readings are its own
        if self.model is not None and self.scorer is not None:
            return
        if self.loading is not None and self.loading.is_alive():
            return
        self.loading = threading.Thread(target=self.warm, daemon=True, name="picker-load")
        self.loading.start()

    def warm(self) -> None:
        try:
            self._load_talk()
        except Exception as error:  # noqa: BLE001 - the next session tries again and says why
            self.on_stage(None, f"could not load the talk model ({self.model_name}): {error!r}")
        self._load_call()

    def _load_talk(self) -> None:
        with self.load_lock:
            if self.model is None:
                from faster_whisper import WhisperModel
                model = WhisperModel(self.model_name, device="cpu", compute_type="int8", cpu_threads=self.threads)
                tokenizer = model.hf_tokenizer
                self.prompts = {code: tokenizer.encode(f"<|startoftranscript|><|{code}|><|transcribe|><|notimestamps|>",
                                                       add_special_tokens=False).ids for code in ("ur", "ar")}
                self.end_token = tokenizer.token_to_id("<|endoftext|>")
                self.model = model

    def _load_call(self) -> bool:
        """The call model, from this machine's cache first (it should have
        been put there before the session); downloaded only when it is not
        there, and said so. A failure is remembered, said, and tried again
        only after LOAD_RETRY."""
        with self.score_lock:
            if self.scorer is not None:
                return True
            if time.monotonic() - self.load_failed_at < LOAD_RETRY:
                return False
            try:
                from faster_whisper import WhisperModel
                try:
                    model = WhisperModel(self.call_model, device="cpu", compute_type="int8", cpu_threads=self.threads,
                                         local_files_only=True)
                except Exception:  # noqa: BLE001 - not in the cache: fetch it, and say so
                    self.on_stage(None, f"the call model ({self.call_model}) is not on this machine: downloading it now")
                    model = WhisperModel(self.call_model, device="cpu", compute_type="int8", cpu_threads=self.threads)
            except Exception as error:  # noqa: BLE001
                self.load_failed_at = time.monotonic()
                self.load_problem = f"call model {self.call_model} not loaded: {error!r}"[:200]
                self.on_stage(None, f"{self.load_problem}; no calls are checked (typed cues only); "
                                    f"trying again in {LOAD_RETRY / 60:.0f} min")
                return False
            tokenizer = model.hf_tokenizer
            start = tokenizer.encode("<|startoftranscript|><|ur|><|transcribe|><|notimestamps|>", add_special_tokens=False).ids
            phrases = [tokenizer.encode(" " + text, add_special_tokens=False).ids for _, text in PHRASES]
            self.scorer = (model, start, phrases)
            self.load_problem = None
            return True

    def _models(self) -> None:
        """Both models, here and now (a replay loads them on its own thread)."""
        self._load_talk()
        if not self._load_call():
            raise RuntimeError(self.load_problem or "the call model is not loaded")

    # MARK: - The worker

    def _queue(self, fn, *args, call: bool = False) -> None:  # noqa: ANN001
        job = (self.generation, self.clock, fn, args, call)
        if self.inline:
            self._run(job)
            return
        with self.jobs_ready:
            if call:
                self.calls.append(job)
            else:
                if self.listen_job is not None:
                    self.dropped += 1  # superseded by this newer window
                self.listen_job = job
            self.jobs_ready.notify()
        if self.worker is None or not self.worker.is_alive():
            # A worker that died takes every later reading with it: start another.
            self.worker = threading.Thread(target=self._work, daemon=True, name="picker")
            self.worker.start()

    def _work(self) -> None:
        while True:
            with self.jobs_ready:
                while not self.calls and self.listen_job is None:
                    self.jobs_ready.wait()
                if self.calls:
                    job = self.calls.popleft()
                else:
                    job, self.listen_job = self.listen_job, None
            self._run(job)

    def _run(self, job: tuple) -> None:
        generation, at, fn, args, call = job
        if generation != self.generation or (not call and self.clock - at > LISTEN_STALE):
            self.skipped += 1  # a new session, or a talk reading overtaken by the room
            return
        try:
            fn(*args)
        except Exception as error:  # noqa: BLE001 - one bad reading must not end all readings
            try:
                self.on_stage(None, f"reading failed: {error!r}")
            except Exception:  # noqa: BLE001
                pass

    # MARK: - The one place a stage is given

    def _give(self, stage: str, why: str, began: float | None = None, generation: int | None = None) -> bool:
        """Every stage the picker posts comes through here, under one lock:
        a Zikr stage only if it is ahead of the picker's own (two readings
        can never post one behind the other)."""
        with self.lock:
            if generation is not None and generation != self.generation:
                return False  # read for a session that has ended
            if stage in (WAITING, BAYAN, BAYAN_AFTER):
                self.phase, self.phase_at = stage, self.clock
            else:
                if position(stage) <= position(self.stage) and not (stage in OPENING and self.stage in OPENING
                                                                    and OPENING.index(stage) > OPENING.index(self.stage)):
                    self.on_stage(None, f"not given: {stage} is not ahead of {self.stage} ({why})")
                    return False
                self.stage = stage
                self.stage_at = self.clock if began is None else began
                self.given[stage] = self.clock
                self.began[stage] = self.stage_at
                self.guessed = False
                if position(stage) >= position("latifa-7"):
                    self.lataif_done = True  # the 7th, or the return reached over a missed 7th
            took = self.on_stage(stage, f"{why} @{self.clock:.1f}")
            if took is False and stage not in (WAITING, BAYAN, BAYAN_AFTER):
                # The relay refused it (behind what the platform shows): it is
                # not the picker's own stage when the platform's comes back,
                # and the platform's stage is looked at again next frame.
                self.given.pop(stage, None)
                self.platform_seen = object()
            return True

    def _follow(self) -> None:
        """The platform's stage, when it changes and is not the picker's own
        stage coming back: a host's typed cue or a tap in the app. The picker
        steps on from it, forwards or back."""
        raw = self.current_stage()
        if raw == self.platform_seen:
            return
        self.platform_seen = raw
        if raw is None or raw == "dua":
            return
        with self.lock:
            if raw in (WAITING, BAYAN):
                if self.stage is None:
                    self.phase = raw
                return
            if raw == BAYAN_AFTER:
                self.phase = raw
                if position(self.stage) < position("shajra"):
                    self.stage, self.stage_at = "shajra", self.clock - TYPED_LATE
                return
            if raw == "latifa-1" and (self.lataif_done or position(self.stage) >= position("latifa-6")):
                raw = RETURN  # after the 6th the 1st Latifa can only be the return
            if raw not in ORDER and raw not in OPENING:
                return  # a stage of its own (the Shajra's own id, a custom stage): keep stepping from ours
            if self.clock - self.given.get(raw, -1e9) < 60:
                # The picker's own stage, shown. If the picker went back to an
                # older stage meanwhile (a stale read of the platform), this
                # is the platform right again: the picker's own stage again.
                if position(raw) > position(self.stage):
                    self.stage, self.stage_at = raw, self.began.get(raw, self.clock - TYPED_LATE)
                return
            if raw == self.stage:
                return
            if position(raw) < position(self.stage) and self.clock - max(self.given.values(), default=-1e9) < STALE_READ:
                # Moments after the picker gave its stage: the platform's last
                # stage, read late (the relay's read of the platform can take
                # 10 s, and is trusted 8 s after its own cue).
                return
            self.on_stage(None, f"following the platform: {raw} (was {self.stage}) @{self.clock:.1f}")
            self.stage, self.stage_at = raw, self.clock - TYPED_LATE
            self.guessed = False
            if raw in OPENING and self.opening_at is None:
                self.opening_at = self.clock
            if position(raw) >= position("latifa-7"):
                self.lataif_done = True

    # MARK: - Feeding

    def feed(self, samples: np.ndarray) -> None:
        self.pending = np.concatenate([self.pending, samples])
        while len(self.pending) >= FRAME:
            frame, self.pending = self.pending[:FRAME], self.pending[FRAME:]
            self._frame(frame)

    def _frame(self, frame: np.ndarray) -> None:
        # One frame at a time under the picker's lock: reset() and the
        # worker's decisions never see a frame half done.
        with self.lock:
            if self.reset_due:
                self.reset_due = False
                self._fresh()
            if self.announce_due:
                self.announce_due = False
                self._announce()
            self._one_frame(frame)

    def _one_frame(self, frame: np.ndarray) -> None:
        start = self.clock
        self.clock = round(self.clock + 0.1, 1)
        db = level_db(frame)
        self.audio.append(frame)
        if int(np.abs(frame).max()) >= SOUND_PEAK:
            if self.first_sound is None:
                self.first_sound = self.clock
                self.began_quiet = self.clock - self.session_start >= BEGAN_QUIET
            if self.clock - self.last_sound >= WAITING_QUIET:
                # Voice after a silence, before the Zikr: maybe its opening
                # (every recorded opening followed one); read it closely.
                self.close_until = self.clock + CLOSE_SECONDS
            self.last_sound = self.clock
        self.second_max = max(self.second_max, db)
        self._follow()
        burst = self.bursts.push(start, db)
        if burst is not None:
            self._burst(burst)
        if round(self.clock * 10) % 5 == 0:
            self._listen_due()
        if round(self.clock * 10) % 10 == 0:
            self.seconds.append((self.clock - 1.0, self.second_max))
            self.second_max = 0.0
            self._each_second()
        while self.waiting and self.clock >= self.waiting[0][0]:
            self._check(self.waiting.popleft()[1])

    # MARK: - Calls

    def _burst(self, burst: dict) -> None:
        """A burst's first seconds: a call candidate if it passes the gate,
        checked once CLIP_AFTER of it is in."""
        with self.lock:
            at = position(self.stage)
            expected = next_stage(self.stage)
        if not self.read_calls or expected is None:
            return
        if at == 0:
            return  # in the opening the 1st Latifa comes from the opening's end, not a burst
        if at < 0 and not self._joined_in_zikr() and (
                self.clock < self.close_until or (not self.tahajjud and (self.phase == BAYAN or self._talking()))):
            return  # the opening is being read, or a Bayan's loud words: not calls
        reference = float(np.median(self.call_peaks[-3:])) - GATE_UNDER_CALLS if self.call_peaks else 0.0
        why = f"burst {burst['peak']:.0f} dB, {burst['peak'] - burst['bg']:.0f} over the room, {burst['voiced']:.1f} s voiced"
        if (burst["peak"] < GATE_PEAK or burst["peak"] - burst["bg"] < GATE_OVER or burst["voiced"] < GATE_VOICED
                or burst["peak"] < reference):
            return
        if burst["t"] - self.stage_at < min_gap(expected):
            return  # too soon after the last stage: the call's own ayah, or the leader's words
        self.waiting.append((burst["t"] + CLIP_AFTER, dict(burst, why=why)))

    def _check(self, burst: dict) -> None:
        frames = int((self.clock - burst["t"] + CLIP_BEFORE) * 10 + 0.5)
        clip = np.concatenate(list(self.audio)[-frames:])
        self._queue(self._judge, clip, burst, self.generation, call=True)

    def _still_due(self, burst: dict, generation: int) -> bool:
        """Whether a call check still matters: the same session, and the
        stage has not moved on meanwhile (a call and the Muraqaba's name a
        few seconds later both queue; once the first is taken the second is
        not worth a reading)."""
        expected = next_stage(self.stage)
        return generation == self.generation and expected is not None and burst["t"] - self.stage_at >= min_gap(expected)

    def _note_unread(self, t: float) -> None:
        """A call checked and not understood, at `t`. Kept only if it may
        have been a stage of its own: in the picker's present stage, and no
        sooner after the unread call before it than the stage it would have
        started can be short (so the list is never longer than the order)."""
        kept = [(when, stage) for when, stage in self.unread if stage == self.stage and when >= self.stage_at]
        at = position(self.stage)
        if at + 2 + len(kept) < len(ORDER) and (not kept or t - kept[-1][0] >= min_gap(ORDER[at + 1 + len(kept)])):
            kept.append((t, self.stage))
        self.unread = kept

    def _unread(self, t: float) -> int:
        """How many stages a burst at `t` may be beyond the next one: the
        unread calls of the picker's present stage, less those the burst
        follows sooner than the stage they would have started can be short."""
        at = position(self.stage)
        times = [when for when, stage in self.unread if stage == self.stage and self.stage_at <= when < t]
        times = times[:max(0, len(ORDER) - at - 2)]
        while times and t - times[-1] < min_gap(ORDER[at + 1 + len(times)]):
            times.pop()
        return len(times)

    def _judge(self, clip: np.ndarray, burst: dict, generation: int) -> None:
        with self.lock:
            if not self._still_due(burst, generation):
                return
        if self.scorer is None and not self.inline and "score" not in vars(self):
            # Never loaded on this thread: a download here would hold up
            # every reading behind it. The loading thread tries again.
            self.warm_in_background()
            self.on_stage(None, f"call not checked: {self.load_problem or 'the call model is still loading'} @{burst['t']:.1f}")
            return
        wall = time.perf_counter()
        scores = self.score(clip)
        self.check_seconds.append(time.perf_counter() - wall)
        with self.lock:
            if not self._still_due(burst, generation):
                return  # another reading moved the stage meanwhile
            at = position(self.stage)
            if at < 0:
                # The opening never found (12 November: garbled): a Latifa's
                # call heard clearly enough, at most the 3rd, outside talk.
                # The Tahajjud joined with its Zikr already sounding (9
                # November, in the 4th Latifa): any Latifa's call that clear.
                by_stage = stage_scores(scores, 0)
                top = max(by_stage, key=by_stage.get)
                lead = by_stage[top] - sorted(by_stage.values())[-2]
                first = ("latifa-1", "latifa-2", "latifa-3") if not self.tahajjud else tuple(f"latifa-{n}" for n in range(1, 8))
                stage, why = (top, f"its words, before any stage ({top} lead {lead:.2f})") \
                    if top in first and lead >= JUMP_MARGIN_LATIFA else (None, f"not a call ({top} lead {lead:.2f})")
            else:
                reach = JUMP_GUESSED if self.guessed else JUMP_AHEAD
                try:
                    unread = self._unread(burst["t"])
                except Exception:  # noqa: BLE001 - the safety net must never cost the call its own check
                    unread = 0
                stage, why = judge(scores, at, reach=reach, unread=unread)
                if stage is None:
                    try:
                        self._note_unread(burst["t"])
                    except Exception:  # noqa: BLE001
                        self.unread = []
            if stage is None:
                # Every phrase's score, so a refused call can be judged from the log alone.
                try:
                    every = "; all: " + " ".join(f"{key} {value:.2f}" for key, value in sorted(scores.items(), key=lambda kv: -kv[1]))
                except Exception:  # noqa: BLE001
                    every = ""
                self.on_stage(None, f"{why}; {burst['why']} @{burst['t']:.1f}{every}")
                return
            if self._give(stage, f"{why}; {burst['why']}", began=burst["t"], generation=generation):
                self.call_peaks.append(burst["peak"])

    def score(self, clip: np.ndarray) -> dict[str, float]:
        """The clip's score against every phrase: the mean log-probability of
        the phrase's tokens given the clip (CTranslate2 Whisper.align). Only
        the clip's own length is encoded (a call is a few seconds; Whisper's
        30 s window would cost 5 times as much)."""
        import ctranslate2
        if self.scorer is None:
            self._models()
        model, start, phrases = self.scorer
        features = model.feature_extractor(clip.astype(np.float32) / 32768)
        frames = min(3000, len(clip) // 160 + 100)
        if features.shape[1] >= frames:
            features = features[:, :frames]
        else:
            features = np.pad(features, ((0, 0), (0, frames - features.shape[1])), constant_values=float(features.min()))
        encoded = model.model.encode(ctranslate2.StorageView.from_array(np.ascontiguousarray(features[None], dtype=np.float32)),
                                     to_cpu=True)
        batch = ctranslate2.StorageView.from_array(np.ascontiguousarray(np.repeat(np.array(encoded), len(phrases), 0)))
        results = model.model.align(batch, start, phrases, [frames] * len(phrases))
        return {PHRASES[i][0]: float(np.mean(np.log(np.maximum(np.array(r.text_token_probs), 1e-9))))
                for i, r in enumerate(results)}

    # MARK: - Once a second: the opening's end, the talk reading, the phases

    def _each_second(self) -> None:
        with self.lock:
            stage = self.stage
        if stage in OPENING and self.opening_at is not None:
            self._opening_end()
        self._phase()
        if (self.tahajjud and stage is None and self.began_quiet
                and self.clock - self.first_sound <= ZIKR_ALONE_WITHIN):
            self._zikr_alone()

    def _listen_due(self) -> None:
        """The talk reading, every LISTEN_EVERY while there is sound before
        the 1st Latifa and after the Shajra; every LISTEN_CLOSE in the first
        CLOSE_SECONDS of voice after a silence before the Zikr (12 November:
        readings 5 s apart caught one garbled recitation of the opening and
        no Tasbih)."""
        stage = self.stage
        opening = stage is None or stage in OPENING
        talk_time = opening or (stage == "shajra" and self.phase != BAYAN_AFTER and not self.tahajjud)
        every = LISTEN_CLOSE if opening and self.clock < self.close_until else LISTEN_EVERY
        if (self.read_calls and talk_time and self.clock - self.last_listen >= every - 1e-6
                and len(self.audio) >= LISTEN_SECONDS * 10 and self.clock - self.last_sound < LISTEN_SECONDS):
            self.last_listen = self.clock
            clip = np.concatenate(list(self.audio)[-int(LISTEN_SECONDS * 10):])
            self._queue(self._listen, clip, self.clock, opening, self.generation)

    def _opening_end(self) -> None:
        """The 1st Latifa: the room's level OPENING_DROP under the opening's
        own for most of OPENING_DROP_SECONDS, or OPENING_LATEST after it began."""
        began = self.opening_at
        level = [m for t, m in self.seconds if began <= t < began + OPENING_LEVEL]
        if self.clock < began + OPENING_LEVEL or not level:
            return
        line = float(np.median(level)) - OPENING_DROP
        need, window = OPENING_DROP_SECONDS
        recent = [(t, m) for t, m in self.seconds if t >= began + OPENING_LEVEL][-window:]
        if len(recent) == window and sum(m < line for _, m in recent) >= need:
            self._give("latifa-1", f"the opening ended (the room {OPENING_DROP:.0f} dB under its {line + OPENING_DROP:.0f} dB)",
                       began=recent[0][0])
        elif self.clock - began >= OPENING_LATEST:
            self._give("latifa-1", f"{OPENING_LATEST:.0f} s after the opening began")

    def _joined_in_zikr(self) -> bool:
        """The Tahajjud joined with its Zikr already sounding (9 November: the
        relay restarted in the 4th Latifa). It has no Bayan and its opening
        is over: there is no opening to read, and a silence is Paltalk
        sending nothing between calls, not the room waiting. The Zikr's
        sound reads as no talk; a room that talks is something else."""
        if not (self.tahajjud and self.first_sound is not None and not self.began_quiet):
            return False
        talk = [talk for _, talk, _ in list(self.heard)]  # a copy: the worker adds to it
        return len(talk) < 3 or sum(talk) < 0.4 * len(talk)

    def _talking(self) -> bool:
        """Whether the talk readings of the last 30 s were talk (a Bayan), or
        too few to say it was not (the readings may be behind)."""
        recent = [talk for t, talk, _ in list(self.heard) if self.clock - t <= 30.0]  # a copy: the worker adds to it
        return len(recent) < 3 or sum(recent) >= 0.4 * len(recent)

    def _zikr_alone(self) -> None:
        """The Tahajjud joined after its opening: the Zikr's own sound, no talk,
        for ZIKR_ALONE seconds is the 1st Latifa."""
        if self.clock - self.last_sound > 2.0:
            self.zikr_from = None
            return
        if self.zikr_from is None:
            self.zikr_from = self.clock
        reads = [talk or index is not None for t, talk, index in list(self.heard) if t > self.zikr_from]
        if self.clock - self.zikr_from >= ZIKR_ALONE and len(reads) >= 2 and not any(reads):
            if self._give("latifa-1", f"the Zikr's sound for {self.clock - self.zikr_from:.0f} s with no opening",
                          began=self.zikr_from):
                self.guessed = True

    def _listen(self, clip: np.ndarray, at: float, opening: bool, generation: int) -> None:
        """The talk reading: talk or not (the phases), and before the Zikr
        the opening recitations (read as Urdu and as Arabic)."""
        urdu = self.transcribe(clip)
        arabic = self.transcribe(clip, language="ar") if opening else ""
        both = f"{urdu} {arabic}"
        index = recitation(both) if opening else None
        with self.lock:
            if generation != self.generation:
                return
            self.heard.append((at, is_talk(urdu), index))
            if index is not None:
                self._recited(index, both, at)

    def _recited(self, index: int, text: str, at: float) -> None:
        """An opening recitation read: before any stage only the Zikr's own
        opening starts it (the Tasbih with its next words, or a run of three
        recitations); then each in turn, forwards only."""
        stage = self.stage
        self.recited = [(t, i) for t, i in self.recited if at - t <= 60.0] + [(at, index)]
        name = OPENING[index]
        if stage is None:
            seen = {i for t, i in self.recited if at - t <= OPENING_WINDOW}
            run = len(seen) >= OPENING_RUN and min(seen) <= 2
            if not (self.tahajjud or run or (index == 0 and re.search(TASBIH_MORE, text))):
                return
        elif stage not in OPENING or OPENING.index(name) <= OPENING.index(stage):
            return
        if self.opening_at is None:
            # The opening's own level is measured from its first reading's
            # clip (13 November: found from a run of three readings, the
            # last one in the Zikr already).
            run_from = min((t for t, i in self.recited if at - t <= OPENING_WINDOW), default=at)
            self.opening_at = max(0.0, run_from - LISTEN_SECONDS)
        self._give(name, f"the opening recitation ({text[:40]})")

    def _phase(self) -> None:
        """The room's phase outside the stages: silence (the relay's own
        sound rule), a Bayan before the Zikr, a Bayan after it. Never a Bayan
        in the Tahajjud, which has none, and never in the Zikr."""
        if self.clock - self.phase_at < PHASE_GAP:
            return
        with self.lock:
            stage, phase = self.stage, self.phase
            heard = list(self.heard)
        quiet = self.clock - self.last_sound
        if stage is None:
            within = [(t, talk) for t, talk, _ in heard if self.clock - t <= BAYAN_SPAN + LISTEN_EVERY]
            recent = [talk for _, talk in within] if within and self.clock - within[0][0] >= BAYAN_SPAN else []
            # The Zikr's opening starts with the Tasbih, Istighfar or
            # Shahadah; a Bayan's khutba quotes the Ta'awwudh and Basmalah
            # (13 November), which must not hold the Bayan back.
            recited = any(index is not None and index <= 2 for t, _, index in heard if self.clock - t <= RECITED_RECENTLY)
            if (phase != BAYAN and not self.tahajjud and len(recent) >= BAYAN_READS
                    and sum(recent) >= BAYAN_TALK * len(recent) and not recited):
                self._give(BAYAN, f"talk in {sum(recent)} of {len(recent)} readings over {BAYAN_SPAN:.0f} s before the Zikr")
            elif self._joined_in_zikr():
                return  # the Tahajjud joined with its Zikr sounding (9 November): a silence is Paltalk's, not the room waiting
            elif phase != WAITING and quiet >= (BAYAN_QUIET if phase == BAYAN else WAITING_QUIET):
                self._give(WAITING, f"no sound for {quiet:.0f} s before the Zikr")
            return
        if stage != "shajra" or phase == BAYAN_AFTER or self.tahajjud:
            return
        since = self.clock - self.stage_at
        if quiet >= AFTER_PAUSE and since > 0:
            self.shajra_pause = self.clock  # the latest pause: only talk after it counts
        talk = [talk for t, talk, _ in heard if t > self.stage_at + AFTER_SHAJRA]
        if since < AFTER_SHAJRA or not talk:
            return
        after_pause = [talk for t, talk, _ in heard if self.shajra_pause and t > self.shajra_pause and t > self.stage_at + AFTER_SHAJRA]
        if len(after_pause) >= AFTER_TALK and all(after_pause[-AFTER_TALK:]):
            self._give(BAYAN_AFTER, f"talk after a pause, {since:.0f} s after the Shajra began")
        elif since >= AFTER_LONG and len(talk) >= 5 and sum(talk[-5:]) >= 4:
            self._give(BAYAN_AFTER, f"talk in {sum(talk[-5:])} of the last 5 readings after the Shajra")

    def transcribe(self, clip: np.ndarray, padded: bool = False, language: str = "ur") -> str:
        """The words in a clip (the talk reading). Only the clip's own length
        (and a second more) is encoded; greedy at temperature 0."""
        if self.model is None:
            self._models()
        import ctranslate2
        features = self.model.feature_extractor(clip.astype(np.float32) / 32768)
        frames = min(3000, len(clip) // 160 + 100)
        if features.shape[1] >= frames:
            features = features[:, :frames]
        else:
            features = np.pad(features, ((0, 0), (0, frames - features.shape[1])), constant_values=float(features.min()))
        encoded = self.model.model.encode(ctranslate2.StorageView.from_array(np.ascontiguousarray(features[None], dtype=np.float32)),
                                          to_cpu=False)
        result = self.model.model.generate(encoded, [self.prompts[language]], beam_size=1, max_length=48, suppress_blank=True)
        tokens = [token for token in result[0].sequences_ids[0] if token < self.end_token]
        return self.model.hf_tokenizer.decode(tokens).strip()
