"""The opening recitations and the 1st Latifa, from the sound (follower v3).

The Zikr opens with five fixed Arabic recitations in a fixed order - the
Tasbih, the Istighfar (sometimes left out), the Shahadah, the Ta'awwudh and
the Basmalah, 2-12 s each, 19-37 s in all - and the leader then calls the
1st Latifa inside the same run of voice ("Allah Allah Allah, pehla latifa").
This module follows them from the sound alone, with no spellings: every
reading is a closed-set score (the mean log-probability Whisper gives a
fixed canonical text on a short clip, exactly the call check's path).

  1. ARM: voice after quiet (5 s with no frame of 55 dB) - every recorded
     opening began so - starts readings anchored at that onset: [onset - 1 s,
     now], from 1 s after it every 0.5 s (every 1 s after 4 s) for 8 s, the
     Tasbih's and the Istighfar's texts. While voice goes on with no quiet (a Bayan that runs
     into the opening), a cheap reading of the last 5 s every 5 s, the
     Tasbih's text only; a score near the threshold turns it into a search
     (every 1 s for 8 s). Before any stage, whatever the room is doing.
  2. TASBIH: its text's score AND its lead over "Allah Allah" (the Zikr's own
     words, which open every Muraqaba call and come near the Tasbih's score)
     over a box fitted leave-one-session-out: no Bayan, Shajra, call or room
     sound of the other recordings comes within 0.15 of passing. "Allah
     Allah" is read only when the Tasbih passes (same clip, same encoding).
     The Istighfar's text alone, over its own threshold, starts an opening
     heard from its 2nd recitation on (joined late, or a dropout over the Tasbih).
  3. FOLLOW: an explicit-duration hidden Markov model over the fixed order
     (tasbih, istighfar, shahadah, taawwudh, basmalah, latifa-1; the Istighfar
     may be left out, any other lost with a small chance), each recitation's
     usual length (log-normal, from the truth) its duration prior. A 1.5 s
     window (measured best of 1.0-3.0 s) every 0.5 s of the clock, or as soon
     as the reader is free, scores the phrases of the stage it is probably in
     and of the next one; each score is calibrated against the phrase's own
     background (the Basmalah's text is Whisper's favourite for any Arabic
     sound, so raw scores cannot be compared). A stage is shown once the
     posterior is at least SHOW_P that it has been reached, it is the
     likeliest of the stages from there on, and its own words stood SHOW_Z
     over their background in one of the last two readings (never a stage the
     durations alone moved to): forward only, no fixed margin between two raw
     scores, no minimum gap.
  4. 1ST LATIFA: from the model (its call's own words, LATIFA_Z), or the
     opening's end - the room 15 dB under the opening's level (the median of
     the loudest frames of its first 10 s) for 2 s - once the model is at the
     Ta'awwudh or later (a pause between earlier recitations is not the end),
     or after the longest opening seen: whichever comes first.
  5. GIVE UP: no Tasbih or Istighfar by 8 s after an onset, or none in a
     search: back to watching; an opening that stops moving for 45 s
     before its 1st Latifa: retracted (below).
  6. CONFIRM AND REVOKE (15 November review: one quoted 3rd Kalimah in a
     Bayan set off the opening and the 1st Latifa from the Bayan's words).
     The first recitation is shown at once only when found after a quiet
     (the onset; every recorded opening began so), and believed tentatively
     until one later recitation's own text reaches an ABSOLUTE score no
     training Bayan reached (fit_confirm.py: 18 of 39 recitations, every
     opening confirmed 9-17 s after its Tasbih); unconfirmed after 25 s it
     is retracted. After its 1st Latifa the Zikr must follow: the leader's
     voice gone (never more than 9% of 10 s within 15 dB of the opening's
     level in the 8 recorded openings; Bayans 30% within 4 s); otherwise the
     opening and its 1st Latifa are retracted and the detector watches again.

Events (the follower's contract): dict(kind="opening", t=<when the
recitation began, best estimate, follower clock>, at=<clock when decided>,
stage=<one of stages.OPENING or "latifa-1">, conf=<0..1>, why=<text>).

Wiring (the follower's audio_picker.py):
  scorer = PhraseScorer(model=<the relay's loaded Whisper small>, threads=4)
  detector = OpeningDetector(load_params("params/opening-all.json"), scorer)
  for every 100 ms frame:  events = detector.feed(t, frame, level_db(frame))
  detector.hold(True) once the Zikr is known to be under way from anything
  else (a call, a host's cue): it then reads nothing; reset() for a new room
  session. feed/hold/reset from the feeding thread (or under the picker's
  frame lock). Readings run on the detector's own worker thread (feed()
  never waits for the model); pass runner= to share one reader with the
  call checks (any object with idle(), submit(job, now), poll(now)), or
  inline=True in replays. eval_opening.SimRunner replays them with the
  server's reading times. Only numpy, the standard library and
  faster-whisper/ctranslate2 are used.
"""

from __future__ import annotations

import hashlib
import math
import threading
from collections import deque

import numpy as np

import stages

RATE, FRAME = stages.RATE, stages.FRAME

# The opening's fixed texts, in Arabic script (the canonical words - nothing
# here is a spelling of what Whisper hears), read with the Arabic prompt.
# The Tasbih and the Shahadah are long: their second halves are phrases of
# their own, so a short window holding only the end of one still names it.
OPENING_TEXTS = [
    ("tasbih", "سبحان الله والحمد لله ولا إله إلا الله والله أكبر"),
    ("tasbih-b", "ولا حول ولا قوة إلا بالله العلي العظيم"),
    ("istighfar", "أستغفر الله ربي من كل ذنب وأتوب إليه"),
    ("shahadah", "أشهد أن لا إله إلا الله وأشهد أن محمدا عبده ورسوله"),
    ("shahadah-b", "وأشهد أن محمدا عبده ورسوله"),
    ("taawwudh", "أعوذ بالله من الشيطان الرجيم"),
    ("basmalah", "بسم الله الرحمن الرحيم"),
]
TEXTS = dict(OPENING_TEXTS) | dict(stages.PHRASES)
LANGUAGE = {key: "ar" for key, _ in OPENING_TEXTS} | {key: "ur" for key, _ in stages.PHRASES}
# The model's states, in order: the five recitations, then the 1st Latifa's call.
STATES = list(stages.OPENING) + ["latifa-1"]
PHRASE_STAGE = {"tasbih": "tasbih", "tasbih-b": "tasbih", "istighfar": "istighfar", "shahadah": "shahadah",
                "shahadah-b": "shahadah", "taawwudh": "taawwudh", "basmalah": "basmalah",
                "latifa-1": "latifa-1", "latifa-1q": "latifa-1"}

# Defaults: the shapes of things. Every number that decides is fitted by
# fit_opening.py and read from params/opening-all.json (see load_params).
DEFAULTS: dict = {
    "arm": {"voice_db": 55.0, "quiet_s": 5.0},
    "onset": {"pre_s": 1.0, "first_s": 1.0, "every_s": 0.5, "last_s": 8.0, "threshold": -2.9, "contrast": -0.3,
              "istighfar": -3.0, "max_len_s": None, "late_after_s": 4.0, "late_every_s": 1.0,
              # sound back after digital zero during an onset's readings as an onset again: off
              # (None). Measured: restarting the window after a 1.75 s dropout early in the Tasbih
              # threw away the Tasbih's start it held (11 of 62 missed against 3)
              "rearm_zero_s": None,
              # an early stop for onsets plainly not the opening: off (None). Measured: it saved
              # 28% of onset readings but cut openings the relay joined inside the Tasbih (the
              # Tasbih's second half fails the contrast, the Istighfar not yet begun) at the
              # server's speed; with the late readings every 1 s the Bayans before a Zikr cost
              # 0.36-0.76 server cores without it (eval_opening.py, server timing)
              "stop_after_s": None, "stop_below": 0.6, "stop_below_istighfar": 0.3,
              # digital zero inside an onset's readings extends them by as much, up to this (follower
              # v3 bench: a 4.8 s dropout 0.7 s into t12's Tasbih ended the readings before the
              # Istighfar, and the whole opening was lost)
              "zero_extend_s": 6.0},
    "scan": {"len_s": 5.0, "every_s": 5.0, "voice_s": 5.0, "voice_share": 0.3, "threshold": -2.4, "contrast": -0.3,
             "watch": -2.8, "search_every_s": 1.0, "search_for_s": 8.0, "lag_s": 3.0},
    "follow": {"len_s": 1.5, "every_s": 0.5, "beta": 1.0, "show_p": 0.8, "reach": 1, "step_s": 0.1,
               "groups": {"tasbih": ["tasbih", "tasbih-b"], "istighfar": ["istighfar"],
                          "shahadah": ["shahadah", "shahadah-b"], "taawwudh": ["taawwudh"], "basmalah": ["basmalah"],
                          "latifa-1": ["latifa-1", "latifa-1q"]},
               "calib": {},  # phrase -> [background mean, background sd] of its score at len_s
               "dur": {"tasbih": [9.0, 0.25], "istighfar": [4.5, 0.25], "shahadah": [6.0, 0.25],
                       "taawwudh": [3.3, 0.4], "basmalah": [4.0, 0.45]},
               "skip": {"istighfar": 0.15, "other": 0.02},
               "max_s": 25.0, "show_z": 1.0, "latifa_z": 2.0, "evidence_reads": 2},
    "level": {"level_s": 10.0, "drop_db": 15.0, "drop_s": 2.0, "after_s": 12.0, "lag_s": 3.0,
              "from_state": "taawwudh", "fallback_s": 40.0,
              # a 1st Latifa from its words under this posterior leaves the level rule armed (the
              # decoder shows an opening event from conf 0.8), for at most words_wait_s more
              "words_sure": 0.8, "words_wait_s": 20.0},
    "give_up_s": 45.0,
    # CONFIRMATION (15 Nov review: one match of the Tasbih's text - the 3rd Kalimah quoted in a
    # Bayan - set off the whole opening and the 1st Latifa from the Bayan's own words). The
    # follow model's evidence is relative (each phrase over its background among the opening's
    # other recitations), which Bayan speech can meet; a recitation is CONFIRMED only when one of
    # its own texts reaches an ABSOLUTE closed-set score in a reading ("min": phrase -> the lowest
    # score no Bayan of the training recordings reached, fitted by fit_confirm.py). Nothing after
    # the first recitation is shown until `need_show` recitations (the first counted) are
    # confirmed; no 1st Latifa comes from the opening (its words or its end) until `need_latifa`
    # are; an opening not confirmed within `within_s` of its start is RETRACTED (an event with
    # retract=True: the decoder puts its belief back on "before", the picker gives the room's phase
    # again) and the detector watches again. "min": {} turns confirmation off (v3 as assembled).
    "confirm": {"min": {}, "need_show": 2, "need_latifa": 2, "within_s": 25.0},
    # REVOCATION (15 Nov review, the blocker): the opening is the Zikr's only if the Zikr follows it.
    # After the leader's 1st Latifa call the room never carries his voice for long (all 8 recorded
    # openings: at most 9% of any 10 s window within 15 dB of the opening's own level, from 4 s to
    # 64 s after the call), while a Bayan's speaker goes on talking (97-100% of 1,181 Bayan starts
    # reach 30% within 4 s). So for `for_s` after a 1st Latifa from the opening (its words or its
    # end), from `after_s` on: `share` of the last `window_s` within `db` dB of the opening's level
    # retracts the whole opening and its 1st Latifa (an event with retract=True), and the detector
    # watches again. An opening that never reached its 1st Latifa (no progress for give_up_s) is
    # retracted too.
    # 16 Nov: 3 s of the Tahajjud leader's own voice after his 1st Latifa call (10 s window, share
    # 0.3) took back the real opening of 15 Nov. Only a Bayan's continuous talk retracts now: most of
    # a 20 s window near the opening's level.
    "revoke": {"after_s": 4.0, "for_s": 60.0, "window_s": 20.0, "db": 15.0, "share": 0.6},
}


def merged(params: dict | None) -> dict:
    """DEFAULTS overlaid with `params` (one level of nesting)."""
    out = {key: (dict(value) if isinstance(value, dict) else value) for key, value in DEFAULTS.items()}
    for key, value in (params or {}).items():
        if isinstance(value, dict) and isinstance(out.get(key), dict):
            out[key] = out[key] | value
        else:
            out[key] = value
    return out


def load_params(path) -> dict:
    import json
    with open(path, encoding="utf-8") as f:
        return merged(json.load(f))


# MARK: - The closed-set scorer

class PhraseScorer:
    """scorer(clip, phrase_ids, language) -> {phrase_id: score}: the mean
    log-probability of each fixed phrase's tokens given the clip, exactly
    Picker.score's path (only the clip's own length encoded, CTranslate2
    Whisper.align). The same clip scored again in another language reuses
    its encoding. Thread-safe: one reading at a time. Pass the relay's
    loaded Whisper-small model to share it with the call checks."""

    def __init__(self, model=None, model_name: str = "small", threads: int = 4, local_only: bool = True) -> None:
        self.model = model
        self.model_name = model_name
        self.threads = threads
        self.local_only = local_only
        self.lock = threading.Lock()
        self.prompts: dict[str, list[int]] = {}
        self.tokens: dict[str, list[int]] = {}
        self.last: tuple | None = None  # (clip digest, encoded, frames)

    def load(self) -> None:
        if self.model is None:
            from faster_whisper import WhisperModel
            self.model = WhisperModel(self.model_name, device="cpu", compute_type="int8", cpu_threads=self.threads,
                                      local_files_only=self.local_only)

    def _prompt(self, language: str) -> list[int]:
        if language not in self.prompts:
            self.prompts[language] = self.model.hf_tokenizer.encode(
                f"<|startoftranscript|><|{language}|><|transcribe|><|notimestamps|>", add_special_tokens=False).ids
        return self.prompts[language]

    def _phrase(self, phrase_id: str) -> list[int]:
        if phrase_id not in self.tokens:
            self.tokens[phrase_id] = self.model.hf_tokenizer.encode(" " + TEXTS[phrase_id], add_special_tokens=False).ids
        return self.tokens[phrase_id]

    def __call__(self, clip: np.ndarray, phrase_ids, language: str = "ar") -> dict[str, float]:
        import ctranslate2
        phrase_ids = list(phrase_ids)
        with self.lock:
            self.load()
            digest = hashlib.blake2b(np.ascontiguousarray(clip).tobytes(), digest_size=16).digest()
            if self.last is not None and self.last[0] == digest:
                encoded, frames = self.last[1], self.last[2]
            else:
                model = self.model
                features = model.feature_extractor(clip.astype(np.float32) / 32768)
                frames = min(3000, len(clip) // 160 + 100)
                if features.shape[1] >= frames:
                    features = features[:, :frames]
                else:
                    features = np.pad(features, ((0, 0), (0, frames - features.shape[1])),
                                      constant_values=float(features.min()))
                encoded = np.array(model.model.encode(
                    ctranslate2.StorageView.from_array(np.ascontiguousarray(features[None], dtype=np.float32)), to_cpu=True))
                self.last = (digest, encoded, frames)
            if not phrase_ids:
                return {}
            batch = ctranslate2.StorageView.from_array(np.ascontiguousarray(np.repeat(encoded, len(phrase_ids), 0)))
            results = self.model.model.align(batch, self._prompt(language), [self._phrase(p) for p in phrase_ids],
                                             [frames] * len(phrase_ids))
            return {p: float(np.mean(np.log(np.maximum(np.array(r.text_token_probs), 1e-9))))
                    for p, r in zip(phrase_ids, results)}


# MARK: - Readings: at once, on a worker thread

class Job:
    """One reading: a clip and the phrases to score it against, by prompt."""

    __slots__ = ("kind", "clip", "groups", "then", "start", "end", "generation", "meta", "result", "error", "finished")

    def __init__(self, kind: str, clip: np.ndarray, groups: list, start: float, end: float, generation: int,
                 meta: dict | None = None, then=None) -> None:
        self.kind, self.clip, self.groups = kind, clip, groups
        self.then = then  # result -> more groups to score on the same clip (its encoding is reused), or None
        self.start, self.end, self.generation = start, end, generation
        self.meta = meta or {}
        self.result: dict | None = None
        self.error: str | None = None
        self.finished: float | None = None

    def phrases(self) -> int:
        return sum(len(ids) for _, ids in self.groups)

    def run(self, scorer) -> None:
        try:
            out: dict = {}
            for language, ids in self.groups:
                if ids:
                    out.update(scorer(self.clip, ids, language))
            more = self.then(out) if self.then is not None else None
            for language, ids in more or []:
                if ids:
                    out.update(scorer(self.clip, ids, language))
                    self.groups = self.groups + [(language, ids)]
            self.result = out
        except Exception as error:  # noqa: BLE001 - one bad reading must not stop the detector
            self.error = repr(error)
            self.result = None


class InlineRunner:
    """Every reading at once, on the feeding thread (replays and tests)."""

    def __init__(self, scorer) -> None:
        self.scorer = scorer
        self.done: deque = deque()

    def idle(self) -> bool:
        return True

    def submit(self, job: Job, now: float) -> None:
        job.run(self.scorer)
        job.finished = now
        self.done.append(job)

    def poll(self, now: float) -> list:
        out = list(self.done)
        self.done.clear()
        return out


class ThreadRunner:
    """One worker thread, one reading at a time (the detector never queues a
    second: when it is free it reads the newest sound). Results wait for the
    feeding thread, which alone changes the detector's state."""

    def __init__(self, scorer, name: str = "opening") -> None:
        self.scorer = scorer
        self.name = name
        self.ready = threading.Condition()
        self.job: Job | None = None
        self.running = False
        self.done: deque = deque()
        self.clock = 0.0  # the feeding thread's clock, for the finish time
        self.thread: threading.Thread | None = None

    def idle(self) -> bool:
        with self.ready:
            return self.job is None and not self.running

    def submit(self, job: Job, now: float) -> None:
        with self.ready:
            self.job = job
            self.clock = now
            self.ready.notify()
        if self.thread is None or not self.thread.is_alive():
            self.thread = threading.Thread(target=self._work, daemon=True, name=self.name)
            self.thread.start()

    def _work(self) -> None:
        while True:
            with self.ready:
                while self.job is None:
                    self.ready.wait()
                job, self.job, self.running = self.job, None, True
            job.run(self.scorer)
            with self.ready:
                self.running = False
                self.done.append(job)

    def poll(self, now: float) -> list:
        with self.ready:
            self.clock = now
            out = list(self.done)
            self.done.clear()
        for job in out:
            job.finished = now
        return out


# MARK: - The order model (explicit-duration HMM)

class OrderModel:
    """The posterior over the opening's states given the readings so far:
    alpha[s, d] = P(in state s for d steps, readings). Steps of STEP_S
    seconds; durations from each recitation's usual length (a discretised
    log-normal); the 1st Latifa is the last state and never left."""

    def __init__(self, follow: dict, start_t: float, first: int = 0) -> None:
        self.step = float(follow["step_s"])
        self.k = len(STATES)
        self.max_steps = int(round(float(follow["max_s"]) / self.step))
        self.hazard = np.ones((self.k, self.max_steps))
        d = (np.arange(self.max_steps) + 1) * self.step
        for s, name in enumerate(STATES[:-1]):
            mean, cv = follow["dur"][name]
            sigma = math.sqrt(math.log(1 + cv * cv))
            mu = math.log(mean) - sigma * sigma / 2
            # P(D in step d) for a log-normal duration, as a hazard per step
            cdf = 0.5 * (1 + np.vectorize(math.erf)((np.log(d) - mu) / (sigma * math.sqrt(2))))
            pdf = np.diff(np.concatenate([[0.0], cdf]))
            survive = 1.0 - np.concatenate([[0.0], cdf[:-1]])
            self.hazard[s] = np.where(survive > 1e-12, np.clip(pdf / np.maximum(survive, 1e-12), 0, 1), 1.0)
        self.hazard[-1] = 0.0
        # where a state is left for: the next, or (skipped) the one after
        self.next = np.zeros((self.k, self.k))
        for s in range(self.k - 1):
            p_skip = follow["skip"].get(STATES[s + 1], follow["skip"]["other"]) if s + 2 < self.k else 0.0
            self.next[s, s + 1] = 1 - p_skip
            if s + 2 < self.k:
                self.next[s, s + 2] = p_skip
        self.alpha = np.zeros((self.k, self.max_steps))
        self.alpha[first, 0] = 1.0
        self.t = start_t  # the time alpha is for

    def advance(self, t: float) -> None:
        """Moves the posterior on to time t with no reading (the prior's steps)."""
        steps = int(round((t - self.t) / self.step))
        for _ in range(max(0, steps)):
            leave = self.alpha * self.hazard
            stay = self.alpha - leave
            alpha = np.zeros_like(self.alpha)
            alpha[:, 1:] = stay[:, :-1]
            alpha[:, -1] += stay[:, -1]          # the longest duration holds its mass
            alpha[:, 0] = leave.sum(axis=1) @ self.next
            self.alpha = alpha
        self.t += steps * self.step

    def observe(self, loglik: np.ndarray) -> None:
        """A reading at self.t: loglik[s] = log P(reading | state s) up to a constant."""
        w = np.exp(loglik - loglik.max())
        self.alpha *= w[:, None]
        total = self.alpha.sum()
        self.alpha = self.alpha / total if total > 0 else self.alpha

    def posterior(self) -> np.ndarray:
        return self.alpha.sum(axis=1)

    def entered(self, s: int) -> float:
        """The expected time state s began, given the posterior is in it."""
        mass = self.alpha[s]
        if mass.sum() <= 0:
            return self.t
        d = np.arange(self.max_steps) * self.step
        return float(self.t - (mass * d).sum() / mass.sum())


# MARK: - The detector

class OpeningDetector:
    """feed(t, frame, db) for every 100 ms frame (t = the frame's start on the
    follower clock; its 1600 int16 samples; level_db of it) returns the
    opening events decided at that frame (also queued: pop_events()).
    active() tells whether it is reading; hold(True) stands it down (the
    Zikr is known to be under way), hold(False) lets it watch again; reset()
    is a new room session."""

    talk_before = None  # (t) -> whether the room was being spoken in up to t (the picker sets it)

    def __init__(self, params: dict | None, scorer, inline: bool = False, runner=None, log=None) -> None:
        self.p = merged(params)
        self.scorer = scorer
        self.runner = runner or (InlineRunner(scorer) if inline else ThreadRunner(scorer))
        self.log = log or (lambda text: None)
        self.queue: deque = deque()
        self.generation = 0
        self.held = False
        self.readings = 0          # readings made (for the cost line)
        self.reading_phrases = 0
        self._fresh()

    # --- the relay's side ---------------------------------------------------

    def _fresh(self) -> None:
        self.mode = "idle"
        self.now = 0.0
        self.frames: deque = deque(maxlen=int(40 * 10))   # the last 40 s of sound
        self.levels: deque = deque(maxlen=int(40 * 10))   # (frame start, dB)
        self.voiced: deque = deque(maxlen=max(1, int(round(self.p["scan"]["voice_s"] * 10))))
        self.voice_count = 0
        self.last_voice = -1e9
        self.onset_t: float | None = None
        self.onset_low = 0
        self.zero_extended = 0.0
        self.zero_run = 0
        self.zero_in_onset = False
        self.next_due = 0.0
        self.mode_until = 0.0
        self.tasbih_t: float | None = None
        self.model: OrderModel | None = None
        self.shown = -1             # index in STATES of the furthest stage given
        self.progress_t = 0.0       # when the opening last moved on
        self.level: float | None = None
        self.recent_evidence: deque = deque(maxlen=1)
        self.first = 0              # the state the opening was found at (the Tasbih, or the Istighfar)
        self.from_onset = False     # found from the voice after a quiet (every real opening): never unconfirmed
        self.check_from = 0.0       # the revocation check after the opening's 1st Latifa: from ...
        self.check_until = 0.0      # ... until
        self.confirmed: dict = {}   # state index -> (phrase, score) that confirmed it (absolute); the first: the box
        self.held_back: int = -1    # the furthest state the model reached while the opening was unconfirmed

    def reset(self) -> None:
        """A new room session: everything heard before is forgotten."""
        self.generation += 1
        self.queue.clear()
        self.held = False
        self._fresh()

    def hold(self, on: bool = True) -> None:
        """Stand down (the Zikr is under way: nothing to look for) or watch again."""
        if on and not self.held:
            self.generation += 1
            self.mode = "held"
        elif not on and self.held:
            self.mode = "idle"
        self.held = on

    def active(self) -> bool:
        return self.mode in ("onset", "scan", "search", "follow")

    def pop_events(self) -> list:
        out = list(self.queue)
        self.queue.clear()
        return out

    # --- feeding ------------------------------------------------------------

    def feed(self, t: float, frame: np.ndarray, db: float) -> list:
        out: list = []
        self.now = round(t + 0.1, 1)
        self.frames.append(frame)
        self.levels.append((t, db))
        voice = db >= self.p["arm"]["voice_db"]
        if len(self.voiced) == self.voiced.maxlen:
            self.voice_count -= self.voiced[0]
        self.voiced.append(voice)
        self.voice_count += voice
        onset = voice and t - self.last_voice >= self.p["arm"]["quiet_s"]
        # digital zero (capture lost, the room muted) is not the room going quiet: sound
        # back after REARM_ZERO_S of it, while an onset was being read, is an onset again
        zero = not frame.any()
        if zero:
            if self.zero_run == 0:
                self.zero_in_onset = self.mode == "onset"
            self.zero_run += 1
            if self.mode == "onset" and self.zero_extended < self.p["onset"].get("zero_extend_s", 0.0):
                # sound lost inside an onset's readings (a dropout over the Tasbih) does not use up
                # its time: the readings go on that much longer, into the Istighfar if need be
                self.mode_until += 0.1
                self.zero_extended += 0.1
        else:
            rearm = self.p["onset"].get("rearm_zero_s")
            if voice and rearm and self.zero_in_onset and self.zero_run >= rearm * 10:
                onset = True
            self.zero_run = 0
            self.zero_in_onset = False
        if voice:
            self.last_voice = t
        for job in self.runner.poll(self.now):
            out += self._result(job)
        if self.mode == "held" or self.mode == "done":
            self._emit(out)
            return out
        if self.mode in ("level", "check"):
            out += self._revoke_check()
        if self.mode == "check":
            if self.now >= self.check_until:
                self.mode = "done"   # the Zikr followed its opening: nothing more to find
            self._emit(out)
            return out
        if onset and self.mode in ("idle", "onset", "scan", "search"):
            self._arm(t)
        if self.mode == "level":
            out += self._level_rule(again=True)
            if self.mode == "level" and self.now - self.progress_t > self.p["level"].get("words_wait_s", 20.0):
                self.mode = "check"
        if self.mode == "follow":
            out += self._level_rule()
            out += self._retract_unconfirmed()
            if self.mode == "follow" and self.now - self.progress_t > self.p["give_up_s"]:
                out += self._retract(STATES[self.first], f"no progress for {self.p['give_up_s']:.0f} s after "
                                                         f"{STATES[max(self.shown, 0)]}, and no 1st Latifa: not the "
                                                         f"Zikr's opening")
        elif self.mode == "onset" and self.now >= self.mode_until and self.runner.idle():
            self.mode = "idle"
        elif self.mode == "search" and self.now >= self.mode_until and self.runner.idle():
            self.mode = "scan"
        if self.mode in ("idle", "scan") and self._long_voice():
            self.mode = "scan"
        elif self.mode == "scan" and not self._long_voice():
            self.mode = "idle"
        self._schedule()
        self._emit(out)
        return out

    def _emit(self, events: list) -> None:
        for event in events:
            self.queue.append(event)

    def _long_voice(self) -> bool:
        """Voice for VOICE_SHARE of the last VOICE_S seconds (a Bayan, the room talking)."""
        n = self.voiced.maxlen
        return len(self.voiced) == n and self.voice_count >= self.p["scan"]["voice_share"] * n

    def _arm(self, t: float) -> None:
        p = self.p["onset"]
        self.mode, self.onset_t = "onset", t
        self.onset_low = 0
        self.zero_extended = 0.0
        self.next_due = t + p["first_s"]
        self.mode_until = t + p["last_s"] + 1e-6
        self.generation += 1  # readings for an older search no longer matter

    @staticmethod
    def _contrast(threshold: float):
        """The second stage of a Tasbih reading: "Allah Allah" (the Zikr's own
        words, which open every Muraqaba call) scored on the same clip, only
        when the Tasbih's text passed: a call's lead-in scores the Tasbih near
        its threshold, and far under "Allah Allah"."""
        return lambda result: [("ur", ["x-allah"])] if result.get("tasbih", -99.0) >= threshold else None

    def _clip(self, seconds: float) -> np.ndarray:
        n = min(len(self.frames), int(round(seconds * 10)))
        return np.concatenate(list(self.frames)[-n:]) if n > 0 else np.zeros(0, np.int16)

    def _schedule(self) -> None:
        """Submits the reading that is due, if the reader is free."""
        if not self.runner.idle() or self.now + 1e-6 < self.next_due:
            return
        mode = self.mode
        if mode == "onset":
            if self.now > self.mode_until:
                return
            p = self.p["onset"]
            # anchored at the onset (MAX_LEN_S, if set, keeps only the newest seconds: measured
            # worse - sliding windows deep in a Bayan come near the Tasbih, so the box must
            # tighten and the Tahajjud's slow Tasbih is found 1.5 s later; left off)
            start = self.onset_t - p["pre_s"]
            if p.get("max_len_s"):
                start = max(start, self.now - p["max_len_s"])
            texts = ["tasbih", "istighfar"] if p.get("istighfar") is not None else ["tasbih"]
            job = Job("onset", self._clip(self.now - start), [("ar", texts)], start, self.now, self.generation,
                      then=self._contrast(p["threshold"]))
            # every EVERY_S at first; after LATE_AFTER_S (every opening was found by then)
            # every LATE_EVERY_S: the long late readings cost the most
            late = self.now - self.onset_t >= p.get("late_after_s", 99.0)
            self.next_due = self.now + (p.get("late_every_s", p["every_s"]) if late else p["every_s"])
        elif mode in ("scan", "search"):
            p = self.p["scan"]
            every = p["every_s"] if mode == "scan" else p["search_every_s"]
            if mode == "scan" and round(self.now * 10) % max(1, int(round(every * 10))) != 0:
                return  # the cheap scan keeps to its own grid (the clock's multiples of SCAN_EVERY)
            job = Job(mode, self._clip(p["len_s"]), [("ar", ["tasbih"])], self.now - p["len_s"], self.now,
                      self.generation, then=self._contrast(p["threshold"]))
            self.next_due = self.now + every
        elif mode == "follow":
            f = self.p["follow"]
            job = Job("follow", self._clip(f["len_s"]), self._candidates(), self.now - f["len_s"], self.now,
                      self.generation)
            # the next on the clock's grid of EVERY (a free reader reads the newest sound at once)
            every = f["every_s"]
            self.next_due = (math.floor(self.now / every + 1e-6) + 1) * every
        else:
            return
        self.readings += 1
        self.reading_phrases += job.phrases()
        self.runner.submit(job, self.now)

    # --- results ------------------------------------------------------------

    def _result(self, job: Job) -> list:
        if job.generation != self.generation or job.result is None:
            if job.error:
                self.log(f"opening: reading failed: {job.error}")
            return []
        if job.kind in ("onset", "scan", "search"):
            return self._tasbih_reading(job)
        if job.kind == "follow" and self.mode == "follow":
            return self._follow_reading(job)
        return []

    def _tasbih_reading(self, job: Job) -> list:
        score = job.result["tasbih"]
        p = self.p["onset"] if job.kind == "onset" else self.p["scan"]
        threshold, contrast = p["threshold"], p["contrast"]
        if self.mode not in ("onset", "scan", "search"):
            return []
        lead = score - job.result.get("x-allah", 99.0)
        if score >= threshold and lead >= contrast:
            began = self.onset_t if job.kind == "onset" else max(job.start, job.end - self.p["scan"]["lag_s"])
            where = "from the voice after quiet" if job.kind == "onset" else "of voice"
            why = (f"the Tasbih's text {score:.2f} (over {threshold:.2f}), {lead:.2f} over 'Allah Allah' "
                   f"(over {contrast:.2f}), on {job.end - job.start:.1f} s {where}")
            return self._start_opening(began, job.end, min(score - threshold, lead - contrast), why, first=0,
                                       onset=job.kind == "onset")
        istighfar = job.result.get("istighfar")
        if job.kind == "onset" and istighfar is not None and istighfar >= p["istighfar"]:
            # heard from its 2nd recitation on (joined late, or the Tasbih lost to a dropout)
            why = (f"the Istighfar's text {istighfar:.2f} (over {p['istighfar']:.2f}) on {job.end - job.start:.1f} s "
                   f"from the voice after quiet (the Tasbih not heard)")
            return self._start_opening(self.onset_t, job.end, istighfar - p["istighfar"], why, first=1)
        if job.kind == "scan" and score >= self.p["scan"]["watch"]:
            self.mode = "search"
            self.mode_until = self.now + self.p["scan"]["search_for_s"]
            self.next_due = self.now
        if job.kind == "onset" and self.mode == "onset":
            # an onset that is plainly not the opening (a Bayan's start, a call):
            # stop reading it once both texts sit far under their thresholds twice
            # running, 3 s or more in (no recorded opening comes within 0.29 of it)
            far = (p["stop_after_s"] is not None and job.end - self.onset_t >= p["stop_after_s"]
                   and score < threshold - p["stop_below"]
                   and (istighfar is None or istighfar < p["istighfar"] - p["stop_below_istighfar"]))
            self.onset_low = self.onset_low + 1 if far else 0
            if self.onset_low >= 2:
                self.log(f"opening: the voice after quiet at {self.onset_t:.1f} is not the opening (Tasbih {score:.2f})")
                self.mode = "idle"
        return []

    def _start_opening(self, began: float, end: float, lead: float, why: str, first: int = 0,
                       onset: bool = True) -> list:
        """The opening found at state `first` (the Tasbih, or the Istighfar when the
        Tasbih was not heard), begun at `began`: follow it from here."""
        if onset and self.talk_before is not None and self.talk_before(began):
            # A Bayan's pause is a quiet too (11 December: a Bayan teaching the Tasbih, after 5 s of
            # quiet, was shown as the opening and the 1st Latifa): the mic was speaking in the last
            # minute, so it counts as found in running voice - shown once its words confirm it.
            onset = False
            why += "; a Bayan just before it"
        self.mode = "follow"
        self.generation += 1
        self.tasbih_t = began
        self.model = OrderModel(self.p["follow"], start_t=round(end, 1), first=first)
        self.model.alpha[first, :] = 0.0
        steps = int(round(max(0.0, end - began) / self.model.step))
        self.model.alpha[first, min(steps, self.model.max_steps - 1)] = 1.0
        self.shown = first
        self.first = first
        self.from_onset = bool(onset)
        self.confirmed = {first: ("box", round(float(lead), 3))}
        self.held_back = first
        self.progress_t = self.now
        self.recent_evidence = deque(maxlen=max(1, int(self.p["follow"]["evidence_reads"])))
        every = self.p["follow"]["every_s"]
        self.next_due = math.ceil(self.now / every - 1e-6) * every
        conf = 1.0 / (1.0 + math.exp(-8.0 * lead))
        # The detector's own decision (found): shown at once. Believed tentatively (confirmed=False)
        # until the next recitation's own words confirm it.
        event = self._event(began, STATES[first], 0.5 + conf / 2, why)
        # Shown at once only from the voice after a quiet (every recorded opening began so); found in
        # running voice (the cheap scan: a Bayan running on, where the review's quoted Kalimah was) it
        # is shown only once the next recitation confirms it.
        event["found"] = bool(onset)
        event["confirmed"] = self._confirmed_enough("need_show")
        return [event]

    # --- confirmation ---------------------------------------------------------

    def _confirm_on(self) -> bool:
        """Confirmation applies only to an opening found in running voice (the scan: a Bayan
        running on, where a quoted Kalimah could be). An opening found from the voice after a
        quiet - every real opening of 16 recorded and live sessions - is never held back or
        retracted for want of a confirmation: live on 15 and 16 November the confirming readings
        came late on the loaded server and the 25 s timer took back both real openings."""
        if self.from_onset:
            return False
        return bool(self.p.get("confirm", {}).get("min"))

    def _confirmed_enough(self, need: str) -> bool:
        """Whether enough recitations are confirmed by their own words (the first counted)."""
        if not self._confirm_on():
            return True
        return len(self.confirmed) >= int(self.p["confirm"].get(need, 1))

    def _confirm(self, result: dict) -> None:
        """A follow reading: every recitation after the first whose own text reached its
        absolute score is confirmed (the phrases scored are the state's and the next one's)."""
        if not self._confirm_on():
            return
        floor = self.p["confirm"]["min"]
        groups = self.p["follow"]["groups"]
        for s in range(self.first + 1, len(STATES)):
            if s in self.confirmed:
                continue
            for phrase in groups.get(STATES[s], []):
                score = result.get(phrase)
                if score is not None and phrase in floor and score >= float(floor[phrase]):
                    self.confirmed[s] = (phrase, round(float(score), 3))
                    break

    def _retract_unconfirmed(self) -> list:
        """An opening not confirmed within WITHIN_S of its start was not the Zikr's (a Bayan
        quoting the 3rd Kalimah): retracted, and the detector watches again."""
        if not self._confirm_on() or self.tasbih_t is None or self._confirmed_enough("need_show"):
            return []
        if self.now - self.tasbih_t < float(self.p["confirm"].get("within_s", 25.0)):
            return []
        why = (f"no recitation after {STATES[self.first]} confirmed by its own words within "
               f"{self.now - self.tasbih_t:.0f} s (an opening has 4-5): not the Zikr's opening")
        return self._retract(STATES[self.first], why)

    def _retract(self, stage: str, why: str) -> list:
        """The opening followed (and its 1st Latifa, when stage is "latifa-1") was not the
        Zikr's: a retract event, and the detector watches again."""
        if self.tasbih_t is None:
            return []
        event = self._event(self.tasbih_t, stage, 0.0, why)
        event["retract"] = True
        self.log(f"opening: retracted ({why})")
        self.generation += 1
        self.mode = "idle"
        self.tasbih_t = None
        self.model = None
        self.shown = -1
        self.confirmed = {}
        self.level = None
        return [event]

    def _latifa_given(self) -> None:
        """A 1st Latifa came from the opening: the room is checked for the Zikr that should follow."""
        r = self.p.get("revoke", {})
        self.check_from = self.now + float(r.get("after_s", 4.0))
        self.check_until = self.now + float(r.get("for_s", 60.0))

    def _revoke_check(self) -> list:
        """The Zikr after the opening's 1st Latifa never carries the leader's voice for long; a
        Bayan's speaker goes on: `share` of the last `window_s` near the opening's level retracts."""
        r = self.p.get("revoke", {})
        if not r or self.level is None or self.now < self.check_from or self.now > self.check_until:
            return []
        if self.from_onset:
            # As with confirmation (_confirm_on): only an opening found in running voice (a Bayan
            # going on, where a quoted Kalimah could be) is taken back. One found from the voice
            # after a quiet is the Zikr's - and the Zikr after it can be loud in the leader's open
            # microphone: on 30 November 12 s of the Zikr's own sound within 15 dB of a 74 dB
            # opening took back the real opening and its 1st Latifa, live and in the replay.
            return []
        line = self.level - float(r.get("db", 15.0))
        since = max(self.check_from, self.now - float(r.get("window_s", 10.0)))
        loud = sum(1 for t, db in self.levels if t >= since and db >= line)
        need = float(r.get("share", 0.3)) * float(r.get("window_s", 10.0)) * 10
        if loud < need:
            return []
        return self._retract("latifa-1", f"the room went on near the opening's level ({loud / 10:.1f} s within "
                                         f"{float(r.get('db', 15.0)):.0f} dB of its {self.level:.0f} dB since "
                                         f"{since:.1f}) after its 1st Latifa: no Zikr followed, not the Zikr's opening")

    def _event(self, t: float, stage: str, conf: float, why: str) -> dict:
        event = dict(kind="opening", t=round(float(t), 2), at=round(self.now, 2), stage=stage,
                     conf=round(float(min(1.0, max(0.0, conf))), 3), why=why)
        self.log(f"opening: {stage} ({why}) @{self.now:.1f}")
        return event

    def _candidates(self) -> list:
        """The phrases worth a reading now: the probable state's and the next REACH states'."""
        f = self.p["follow"]
        post = self.model.posterior() if self.model is not None else np.eye(len(STATES))[0]
        here = int(np.argmax(post))
        lo = max(here, self.shown if self.shown >= 0 else 0)
        names = STATES[lo:lo + 1 + int(f["reach"])]
        ar, ur = [], []
        for name in names:
            for phrase in f["groups"].get(name, []):
                (ar if LANGUAGE[phrase] == "ar" else ur).append(phrase)
        return [("ar", ar), ("ur", ur)]

    def _follow_reading(self, job: Job) -> list:
        f = self.p["follow"]
        model = self.model
        model.advance(round(job.end, 1))
        calib = f["calib"]
        scale = f.get("scale", "own")   # "own": each phrase's background sd; a number: one sd for all
        evidence = np.zeros(len(STATES))
        for s, name in enumerate(STATES):
            values = []
            for phrase in f["groups"].get(name, []):
                if phrase in job.result:
                    mean, sd = calib.get(phrase, (-3.0, 0.5))
                    sd = sd if scale == "own" else float(scale)
                    values.append((job.result[phrase] - mean) / max(sd, 1e-3))
            evidence[s] = max(values) if values else 0.0
        model.observe(f["beta"] * evidence)
        self.recent_evidence.append(evidence)
        self._confirm(job.result)
        post = model.posterior()
        beyond = np.cumsum(post[::-1])[::-1]       # P(state >= s)
        out = []
        target = -1
        # the furthest stage the posterior is sure has been reached, and the
        # likeliest of the stages from it on (a skipped Istighfar is never shown);
        # and its own words heard in one of the last readings (never a stage
        # the durations alone moved to)
        heard = np.max(np.array(self.recent_evidence), axis=0)
        for s in range(len(STATES) - 1, self.shown, -1):
            need = f["latifa_z"] if STATES[s] == "latifa-1" else f["show_z"]
            if beyond[s] >= f["show_p"] and post[s] >= post[s:].max() - 1e-12 and heard[s] >= need:
                target = s
                break
        # Unconfirmed (only the first recitation's words heard): nothing more is shown yet, and no
        # 1st Latifa comes from the opening until enough recitations are confirmed.
        if target > self.shown and not self._confirmed_enough("need_show"):
            self.held_back = max(self.held_back, target)
            target = -1
        if target == len(STATES) - 1 and not self._confirmed_enough("need_latifa"):
            target = max((s for s in range(self.shown + 1, len(STATES) - 1)
                          if beyond[s] >= f["show_p"] and heard[s] >= f["show_z"]), default=-1)
        if target > self.shown:
            name = STATES[target]
            began = model.entered(target)
            why = (f"its words ({' '.join(f'{k} {v:.2f}' for k, v in sorted(job.result.items(), key=lambda kv: -kv[1]))};"
                   f" P {beyond[target]:.2f}; confirmed "
                   f"{', '.join(STATES[s] for s in sorted(self.confirmed)) if self._confirm_on() else 'n/a'})")
            self.shown = target
            self.progress_t = self.now
            event = self._event(began, name, float(beyond[target]), why)
            event["confirmed"] = True
            out.append(event)
            if name == "latifa-1":
                # a 1st Latifa from its words that the model is not sure of (the decoder will not
                # show it on that alone): the opening's end - the room falling quiet - may still
                # say it, so only the level rule stays armed (follower v3 bench: d12, P 0.57)
                sure = float(beyond[target]) >= float(self.p["level"].get("words_sure", 0.0))
                self.mode = "check" if sure else "level"
                self._latifa_given()
        return out

    def _level_rule(self, again: bool = False) -> list:
        """The 1st Latifa at the opening's end: the room DROP_DB under the
        opening's level for DROP_S running (the voice stopped: the Zikr began).
        `again`: its words were heard already, unsure; the drop says it surely."""
        p = self.p["level"]
        if self.tasbih_t is None:
            return []
        if self.level is None:
            if self.now < self.tasbih_t + p["level_s"]:
                return []
            seconds = {}
            for t, db in self.levels:
                if self.tasbih_t <= t < self.tasbih_t + p["level_s"]:
                    key = int((t - self.tasbih_t) // 1.0)
                    seconds[key] = max(seconds.get(key, 0.0), db)
            if not seconds:
                return []
            self.level = float(np.median(list(seconds.values())))
        if self.now < self.tasbih_t + p["after_s"]:
            return []
        if not self._confirmed_enough("need_latifa"):
            return []   # an opening its own words have not confirmed has no end to find
        # only once the opening is at its last recitations (a pause between two
        # earlier ones is not its end), or when it has run longer than any opening
        # (or its 1st Latifa's words were heard already)
        late = again or (self.model is not None
                         and float(self.model.posterior()[STATES.index(p["from_state"]):].sum()) >= 0.5)
        if not late and self.now < self.tasbih_t + p["fallback_s"]:
            return []
        n = int(round(p["drop_s"] * 10))
        recent = list(self.levels)[-n:]
        line = self.level - p["drop_db"]
        if len(recent) == n and max(db for _, db in recent) < line:
            began = recent[0][0] - p["lag_s"]
            self.shown = len(STATES) - 1
            self.mode = "check"
            self._latifa_given()
            event = self._event(began, "latifa-1", 0.9,
                                f"the opening ended: the room {p['drop_db']:.0f} dB under its {self.level:.0f} dB "
                                f"for {p['drop_s']:.1f} s")
            event["confirmed"] = True
            return [event]
        return []

    def confirmed_count(self) -> int:
        """How many of the opening's recitations its own words confirmed (the first counted;
        0 when no opening is being followed or was followed)."""
        return len(self.confirmed)
