"""CallEvidence: what each of the leader's calls says, burst by burst (follower v3).

Every stage after the opening is called out loud by the leader ("pehla
latifa", "doosra latifa", "muraqaba ahadiyat"...). The calls are the only
evidence present every day (the room's own sound changes from day to day:
relay-recordings/follower-data/README.md). This module turns the room's
sound into one piece of evidence per call candidate; it never decides a
stage. The decoder (decoder.py) fuses it with the order, the stages' usual
lengths, typed cues and the platform.

  1. WHEN: v2's causal burst finder (Bursts, copied exactly from
     relay/audio_picker.py with its constants) and v2's static gate. On the
     11 recorded sessions every audible call after the opening has a burst
     that passes the gate (150 of 150, with bursts identical in time, peak
     and voiced seconds to v2's; for 3 of them - t9 sair-kaaba, t11 shajra,
     t12 maiyyat - only the call's louder second part, 1.8-2.1 s in).
  2. CLIPS: v2's call clip, CLIP_BEFORE (0.3 s) before the burst to
     CLIP_AFTER (5.0 s) after it, and an early clip that ends EARLY_AFTER
     (3.0 s) after it. Both come from a ring buffer of the last 30 s of
     100 ms frames; push() hands each gated burst out twice, at t + 3.0 and
     at t + 5.0 of the follower clock (whole frames: the exact clips every
     cached score in follower-data was made from).
  3. SCORES: v2's closed-set check (Picker.score: Whisper small, the
     encoder on the clip's own length, CTranslate2 align of each phrase's
     tokens), but only for the phrases of the stages the decoder asks about
     (its candidates) and the noise phrase(s) the fit says P(call) uses.
     A batch of short phrases is scored differently by CTranslate2's int8
     align (up to 0.17), so every batch carries the closed set's longest
     phrase as an anchor (WhisperScorer.anchor): then a subset gives
     bit-identical numbers to the full 17-phrase check. The params may leave
     phrases out ("skip_phrases": "لطیفہ قلب", never above "پہلا لطیفہ" on
     the 13 recorded 1st Latifa and return calls).
  4. IDENTITY: a per-stage affine calibration of the raw scores
     (z = a * score + b; a stage's score is the best of its scored phrases),
     then a softmax over the candidates. Fitted leave-one-session-out on the
     labelled calls (fit_evidence.py), separately for the 5 s and 3 s clips.
  5. P(CALL): a logistic regression on what is known live when the check is
     made - the burst's sound (peak, over the room, voiced seconds, its
     duration so far, digital zeros and level around it, the quiet before
     it) and the candidates' closed-set scores - and NOTHING about timing
     (the decoder adds timing through the stages' durations).

THE EVIDENCE (one dict per check, the EVENT CONTRACT):
  kind="burst", id (one per burst: its early and final checks share it),
  t (the burst's start, follower clock), at (the clock when computed),
  early (True: the 3 s clip), p_call, loglik, scores, peak, over, voiced, dur;
  and, optional, llr_call, prior, identity, candidates, bg, features,
  follows / after_id (this burst began `follows` s after gated burst
  `after_id` began, inside that burst's final clip: one utterance heard
  twice - a call split in two, said again, or its lead-in - not two calls),
  check_seconds, clip_seconds.

WHAT THE NUMBERS MEAN (what the decoder may multiply):
  p_call    P(the burst is a call | its sound, the candidates' scores), a
            calibrated posterior for the mix of gated bursts it was fitted on
            (all gated bursts of the labelled sessions; `prior` = the share of
            calls in that mix). No timing in it.
  llr_call  logit(p_call) - logit(prior) = log P(x | a call of one of the
            candidates) - log P(x | not a call): the training prior taken out,
            so the decoder can put its own (timing) prior in.
  identity  P(the call is stage s | it is a call, the scores), a softmax over
            the candidates with a uniform prior over them.
  loglik[s] log identity[s] + log len(candidates)
            = log P(x | the call of s) - log P(x | a call of a candidate drawn
            uniformly): 0 for every candidate when the words say nothing.
  So for a decoder hypothesis "this burst is the call of s":
      log P(x | call of s) - log P(x | no call) = llr_call + loglik[s]
  and 0 for "no call". The return ("raabta") is said with the 1st Latifa's
  words: when both are candidates their loglik are equal (timing tells them
  apart). The early and final checks of one burst are the same evidence
  twice: a decoder replaces the early one by the final one, never adds both.
  A call's own words heard again (a second burst of the same call: the
  candidates should include the stage the decoder is in, whose loglik then
  says "its call again") and a burst with `follows` set are not new calls
  by themselves: the stages' durations tell them apart (41 such bursts in
  the 11 sessions, P(call) median 0.73 on the final check; their own stage
  is the most likely candidate for 76%).
  Clipping: loglik >= LOGLIK_FLOOR and |llr_call| <= LLR_LIMIT, so that no
  single burst can rule a stage in or out beyond recovery.

Only numpy and faster-whisper/ctranslate2 run here (the server's rule); the
fitting is in fit_evidence.py, the replay in eval_evidence.py.
"""

from __future__ import annotations

import math
import threading
import time
from collections import deque

import numpy as np

from stages import CALLED, NOISE_PHRASES, PHRASES, RETURN, phrase_stage

# --- When: the burst finder (relay/audio_picker.py v2, copied exactly) ------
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
# A burst is a call candidate only if it is loud, well over the room and
# voiced for a while (v2's static gate; v2's GATE_UNDER_CALLS, which needs
# the calls already taken, is left to the decoder).
GATE_PEAK = 60.0
GATE_OVER = 10.0
GATE_VOICED = 0.3      # seconds above the room by 6 dB within FEATURE_SECONDS

# --- The clips ---------------------------------------------------------------
CLIP_BEFORE = 0.3   # seconds of the clip before the burst began (v2)
CLIP_AFTER = 5.0    # the final check: the call's words (a lead-in "اللہ اللہ" comes first) (v2)
EARLY_AFTER = 3.0   # the early check: 3 s gave no wrong stage in v2's judge() (clip_length.json)
RING_SECONDS = 30.0
PRE_SECONDS = 5.0   # "zeros around": this long before the burst
POST_FROM = 3.0     # the level after the burst's first seconds: from here to CLIP_AFTER (final check only)
QUIET_CAP = 30.0    # "quiet before": seconds since the last burst ended, at most this

# Everything below counts 100 ms frames as integers (deciseconds), so a
# check is due on the exact frame (t + 3.0, t + 5.0) and the clip is exactly
# [t - 0.3, t + after] - the clip every cached score was made from.
_BEFORE10 = int(round(CLIP_BEFORE * 10))
_FINAL10 = int(round(CLIP_AFTER * 10))
_EARLY10 = int(round(EARLY_AFTER * 10))
_RING10 = int(round(RING_SECONDS * 10))
_PRE10 = int(round(PRE_SECONDS * 10))
_POST10 = int(round(POST_FROM * 10))

# A floor on the identity log-likelihoods: no single burst may rule a stage
# out by more than this (the decoder must be able to recover from one bad
# reading).
LOGLIK_FLOOR = -9.0
LLR_LIMIT = 9.0


# MARK: - The burst finder (v2)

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


def passes_gate(burst: dict) -> bool:
    """v2's static gate (Picker._burst): loud, well over the room, voiced a while."""
    return not (burst["peak"] < GATE_PEAK or burst["peak"] - burst["bg"] < GATE_OVER or burst["voiced"] < GATE_VOICED)


# MARK: - Phrases and stages

def stage_class(stage: str) -> str:
    """The identity class of a called stage: the return is said with the 1st Latifa's words."""
    return "latifa-1" if stage == RETURN else stage


CLASS_PHRASES: dict[str, list[str]] = {}
for _pid, _ in PHRASES:
    _stage = phrase_stage(_pid)
    if _stage is not None:
        CLASS_PHRASES.setdefault(_stage, []).append(_pid)
CLASSES = list(CLASS_PHRASES)  # latifa-1 .. latifa-7, the six Muraqabat, the Shajra (14)


def stage_phrases(stage: str, skip=()) -> list[str]:
    """The phrase ids that name a called stage (the return: the 1st Latifa's),
    less those in `skip` (never all of a stage's)."""
    phrases = CLASS_PHRASES.get(stage_class(stage), [])
    kept = [pid for pid in phrases if pid not in skip]
    return kept or list(phrases)


def candidate_phrases(candidates, skip=(), noise=NOISE_PHRASES) -> list[str]:
    """The phrases a check of these candidate stages scores: theirs, then the noise phrases."""
    out: list[str] = []
    for stage in candidates:
        for pid in stage_phrases(stage, skip):
            if pid not in out:
                out.append(pid)
    return out + [pid for pid in noise if pid not in out]


def clean_candidates(candidates) -> list[str]:
    """The called stages among `candidates`, in order, once each (none: all of them)."""
    out = [stage for stage in dict.fromkeys(candidates or ()) if stage in CALLED]
    return out or list(CALLED)


def logmeanexp(values) -> float:
    values = np.asarray(list(values), dtype=np.float64)
    top = float(values.max())
    return top + math.log(float(np.mean(np.exp(values - top))))


# MARK: - The scorer (v2's Picker.score, for any subset of phrases)

class WhisperScorer:
    """scorer(clip, phrase_ids, language="ur") -> {phrase_id: raw score}: the
    mean log-probability of each phrase's tokens given the clip, exactly as
    v2's Picker.score computes it (Whisper int8 on the CPU; only the clip's
    own length is encoded; CTranslate2 align of the requested phrases only).
    The texts are stages.PHRASES; `texts` adds more (the opening's fixed
    texts, for opening.py), and `language` picks the prompt ("ur", "ar").
    encode() and align() are there to score one encoding twice (two prompts)."""

    def __init__(self, model_name: str = "small", threads: int = 4, model=None, texts: dict | None = None,
                 local_files_only: bool = False) -> None:
        self.model_name = model_name
        self.threads = threads
        self.model = model
        self.local_files_only = local_files_only
        self.texts = dict(PHRASES)
        if texts:
            self.texts.update(texts)
        self._tokens: dict[str, list[int]] = {}
        self._prompts: dict[str, list[int]] = {}
        self._anchor: str | None = None
        self.lock = threading.Lock()
        self.seconds: deque = deque(maxlen=50)  # (wall seconds, phrases, clip seconds) of the last checks
        self.downloaded = False  # the model was not on this machine and was fetched

    def load(self):
        """The model, from this machine's cache first; downloaded only when it
        is not there (unless local_files_only). Raises when it cannot be had."""
        with self.lock:
            if self.model is None:
                from faster_whisper import WhisperModel
                try:
                    self.model = WhisperModel(self.model_name, device="cpu", compute_type="int8",
                                              cpu_threads=self.threads, local_files_only=True)
                except Exception:  # noqa: BLE001 - not in the cache
                    if self.local_files_only:
                        raise
                    self.model = WhisperModel(self.model_name, device="cpu", compute_type="int8", cpu_threads=self.threads)
                    self.downloaded = True
            return self.model

    def add_texts(self, texts: dict) -> None:
        with self.lock:
            for pid, text in texts.items():
                if self.texts.get(pid) != text:
                    self.texts[pid] = text
                    self._tokens.pop(pid, None)

    def tokens(self, phrase_id: str) -> list[int]:
        if phrase_id not in self._tokens:
            model = self.load()
            self._tokens[phrase_id] = model.hf_tokenizer.encode(" " + self.texts[phrase_id], add_special_tokens=False).ids
        return self._tokens[phrase_id]

    def prompt(self, language: str = "ur") -> list[int]:
        if language not in self._prompts:
            model = self.load()
            self._prompts[language] = model.hf_tokenizer.encode(
                f"<|startoftranscript|><|{language}|><|transcribe|><|notimestamps|>", add_special_tokens=False).ids
        return self._prompts[language]

    def encode(self, clip: np.ndarray):
        """Picker.score's features and encoder call: (the encoder output as a numpy array, mel frames)."""
        import ctranslate2
        model = self.load()
        features = model.feature_extractor(clip.astype(np.float32) / 32768)
        frames = min(3000, len(clip) // 160 + 100)
        if features.shape[1] >= frames:
            features = features[:, :frames]
        else:
            features = np.pad(features, ((0, 0), (0, frames - features.shape[1])), constant_values=float(features.min()))
        encoded = model.model.encode(ctranslate2.StorageView.from_array(np.ascontiguousarray(features[None], dtype=np.float32)),
                                     to_cpu=True)
        return np.array(encoded), frames

    def anchor(self, ids: list[str]) -> list[str]:
        """The phrase added to a batch of short phrases (its score is not returned).

        CTranslate2's int8 align scores a phrase differently (by up to 0.17,
        about 1.7 nats once calibrated) when every phrase in its batch is
        short - on this laptop when none has 10 tokens or more - so a batch of
        candidates is not always scored as v2's 17-phrase check scores it, and
        every fitted number here comes from that check. Any batch whose longest
        phrase is as long as the closed set's longest ("مراقبہ روضہ اطہر", 13
        tokens) scores exactly as the 17-phrase check does (160 candidate
        batches of 5.3 s and 3.3 s clips: difference 0.0)."""
        if not ids:
            return []
        if self._anchor is None:
            self._anchor = max((pid for pid, _ in PHRASES), key=lambda pid: len(self.tokens(pid)))
        longest = len(self.tokens(self._anchor))
        return [] if max(len(self.tokens(pid)) for pid in ids) >= longest else [self._anchor]

    def align(self, encoded: np.ndarray, frames: int, phrase_ids, language: str = "ur") -> dict[str, float]:
        """Picker.score's align call, for these phrases only (plus the anchor, unreturned)."""
        import ctranslate2
        model = self.load()
        ids = list(dict.fromkeys(phrase_ids))
        if not ids:
            return {}
        batch_ids = ids + self.anchor(ids)
        phrases = [self.tokens(pid) for pid in batch_ids]
        batch = ctranslate2.StorageView.from_array(np.ascontiguousarray(np.repeat(encoded, len(phrases), 0)))
        results = model.model.align(batch, self.prompt(language), phrases, [frames] * len(phrases))
        out = {pid: float(np.mean(np.log(np.maximum(np.array(r.text_token_probs), 1e-9)))) for pid, r in zip(batch_ids, results)}
        return {pid: out[pid] for pid in ids}

    def __call__(self, clip: np.ndarray, phrase_ids, language: str = "ur") -> dict[str, float]:
        wall = time.perf_counter()
        encoded, frames = self.encode(clip)
        out = self.align(encoded, frames, phrase_ids, language)
        self.seconds.append((time.perf_counter() - wall, len(out), len(clip) / 16000))
        return out


# MARK: - The fitted models

class CheckModel:
    """One check's fitted parameters (the final 5 s check or the early 3 s
    check): the identity calibration and the P(call) regression."""

    def __init__(self, params: dict, skip=()) -> None:
        cal = params["calibration"]
        self.skip = tuple(skip)
        self.a = {cls: float(cal["a"].get(cls, 1.0)) for cls in CLASSES}
        self.b = {cls: float(cal["b"].get(cls, 0.0)) for cls in CLASSES}
        # each stage phrase's score on that stage's own calls (mean, sd): how
        # call-like a burst sounds, comparable across stages
        self.mu = {cls: float(cal.get("mu", {}).get(cls, -2.3)) for cls in CLASSES}
        self.sd = {cls: float(cal.get("sd", {}).get(cls, 0.6)) for cls in CLASSES}
        pc = params["p_call"]
        self.names = list(pc["features"])
        self.mean = np.array(pc["mean"], dtype=np.float64)
        self.scale = np.array(pc["scale"], dtype=np.float64)
        self.w = np.array(pc["w"], dtype=np.float64)
        self.w0 = float(pc["w0"])
        self.prior = float(pc["prior"])
        self.clip_after = float(params.get("clip_after", CLIP_AFTER))

    def raw_class(self, scores: dict, stage: str) -> float:
        """A stage's raw score: the best of its scored phrases."""
        return max(scores[pid] for pid in stage_phrases(stage, self.skip))

    def z(self, scores: dict, candidates) -> dict[str, float]:
        """The calibrated logit of each candidate stage."""
        out = {}
        for stage in candidates:
            cls = stage_class(stage)
            out[stage] = self.a[cls] * self.raw_class(scores, stage) + self.b[cls]
        return out

    def features(self, sound: dict, scores: dict, z: dict, candidates) -> dict[str, float]:
        """Every feature the P(call) regression may use (it uses `self.names`)."""
        raw = {stage: self.raw_class(scores, stage) for stage in candidates}
        best_raw = max(raw.values())
        u = {stage: (raw[stage] - self.mu[stage_class(stage)]) / self.sd[stage_class(stage)] for stage in candidates}
        lme = logmeanexp(z.values())
        top = max(z, key=z.get)
        out = dict(sound)
        music = scores.get("x-music", 0.0)
        out.update(music=music, best_raw=best_raw, best_raw_music=best_raw - music, best_u=max(u.values()),
                   top_u=u[top], top_p=math.exp(z[top] - lme) / len(z), over_c=min(sound["over"], 45.0),
                   best_z=max(z.values()), lme_z=lme)
        if "x-allah" in scores:
            out.update(allah=scores["x-allah"], best_raw_allah=best_raw - scores["x-allah"])
        return out

    def p_call(self, features: dict) -> float:
        x = np.array([float(features[name]) for name in self.names], dtype=np.float64)
        logit = self.w0 + float(((x - self.mean) / self.scale) @ self.w)
        return 1.0 / (1.0 + math.exp(-max(-40.0, min(40.0, logit))))


# MARK: - CallEvidence

class CallEvidence:
    """CallEvidence(params, scorer[, audio]).

    push(t, frame, db) once per 100 ms frame (t = the frame's start on the
    follower clock, a multiple of 0.1 as v2's Picker.clock; frame = its 1600
    int16 samples, or None for a replay without audio; db = stages.level_db
    (frame)) returns the gated bursts that are ready for a check, each a dict
    with its "clip" (None without audio): the early check at t + 3.0, the
    final at t + 5.0. evaluate(burst, clip, candidates, early) scores the clip
    against the candidates' phrases and returns the BurstEvidence (module
    docstring). `audio`: the caller's own ring buffer of 100 ms frames (a
    deque of at least 30 s) that it appends each frame to BEFORE push; when
    None, CallEvidence keeps its own from the frames pushed."""

    def __init__(self, params: dict, scorer=None, audio: deque | None = None) -> None:
        self.params = params
        self.scorer = scorer
        # the phrases left out of every check, and the noise phrases scored (fit_evidence.py says why)
        self.skip = tuple(params.get("skip_phrases", ()))
        self.noise = tuple(params.get("noise_phrases", NOISE_PHRASES))
        self.final = CheckModel(params["final"], self.skip)
        self.early = CheckModel(params["early"], self.skip)
        self.own_audio = audio is None
        self.audio: deque = deque(maxlen=_RING10) if audio is None else audio
        self.check_seconds: deque = deque(maxlen=20)  # wall seconds of the last evaluations
        self.reset()

    def reset(self) -> None:
        """A new session: no burst, no history (the caller's ring is the caller's)."""
        self.bursts = Bursts()
        self.levels: deque = deque(maxlen=_RING10)  # the last 30 s of frame levels
        self.last10: int | None = None  # the newest frame's start, in deciseconds
        self.pending: list[dict] = []   # gated bursts not yet handed out for their final check
        self.told: deque = deque(maxlen=200)  # every burst told (gated or not), for the log
        self.next_id = 0
        self.last_end: float | None = None  # when the last burst (told or not) ended
        self.last_gated: tuple[int, float] | None = None  # (id, start) of the last gated burst
        if self.own_audio:
            self.audio.clear()

    # --- frames in, bursts out ---

    def push(self, t: float, frame: np.ndarray | None, db: float) -> list[dict]:
        t = round(float(t), 1)
        t10 = int(round(t * 10))
        if self.own_audio and frame is not None:
            self.audio.append(frame)
        self.levels.append(float(db))
        self.last10 = t10
        before = self.bursts.burst
        burst = self.bursts.push(t, float(db))
        now = self.bursts.burst
        if before is not None and now is not before:
            # `before` ended at this frame (or a shout split it): when it ended
            self.last_end = before["t"] + float(before.get("dur", len(before["levels"]) / 10))
        if now is not None and now is not before:
            # a burst began: how long the room was without one before it
            now["quiet_before"] = (min(QUIET_CAP, max(0.0, round(now["t"] - self.last_end, 1)))
                                   if self.last_end is not None else QUIET_CAP)
        if burst is not None:
            self._told(burst)
        return self._due(t10 + 1)

    def _window(self, a10: int, b10: int) -> np.ndarray:
        """The levels of the frames starting at a10 .. b10 - 1 that are still in the ring."""
        if self.last10 is None or b10 <= a10:
            return np.zeros(0)
        n = len(self.levels)
        first10 = self.last10 - n + 1
        lo, hi = max(a10, first10), min(b10, self.last10 + 1)
        if hi <= lo:
            return np.zeros(0)
        return np.array([self.levels[i - first10] for i in range(lo, hi)])

    def _told(self, burst: dict) -> None:
        t10 = int(round(burst["t"] * 10))
        info = dict(id=self.next_id, t=burst["t"], t10=t10, bg=float(burst["bg"]), peak=float(burst["peak"]),
                    voiced=float(burst["voiced"]), gated=passes_gate(burst), burst=burst, early_sent=False,
                    quiet_before=float(burst.get("quiet_before", QUIET_CAP)), follows=None, after_id=None)
        self.next_id += 1
        if info["gated"]:
            # A gated burst that begins inside the previous gated burst's final
            # clip is heard by that check too (a call split in two, a call said
            # again): the two checks are not independent evidence.
            if self.last_gated is not None and burst["t"] - self.last_gated[1] < CLIP_AFTER:
                info["follows"] = round(burst["t"] - self.last_gated[1], 1)
                info["after_id"] = self.last_gated[0]
            self.last_gated = (info["id"], burst["t"])
        pre = self._window(t10 - _PRE10, t10)
        info["pre_zero"] = float(np.mean(pre == 0.0)) if len(pre) else 1.0
        info["pre_db"] = float(np.median(pre)) if len(pre) else 0.0
        self.told.append({k: v for k, v in info.items() if k != "burst"})
        if info["gated"]:
            self.pending.append(info)

    def _due(self, clock10: int) -> list[dict]:
        out = []
        for info in list(self.pending):
            if not info["early_sent"] and clock10 >= info["t10"] + _EARLY10:
                info["early_sent"] = True
                out.append(self._ready(info, True, clock10))
            if clock10 >= info["t10"] + _FINAL10:
                self.pending.remove(info)
                out.append(self._ready(info, False, clock10))
        return out

    def _ready(self, info: dict, early: bool, clock10: int) -> dict:
        """A burst handed out for a check: its sound features as known now, and its clip."""
        after10 = _EARLY10 if early else _FINAL10
        burst = info["burst"]
        dur = float(burst["dur"]) if burst.get("done") else len(burst["levels"]) / 10
        t10 = info["t10"]
        inside = self._window(t10, t10 + after10)
        post = self._window(t10 + _POST10, t10 + _FINAL10) if not early else np.zeros(0)
        sound = dict(peak=info["peak"], over=info["peak"] - info["bg"], voiced=info["voiced"], bg=info["bg"],
                     dur=min(dur, after10 / 10), pre_zero=info["pre_zero"], pre_db=info["pre_db"],
                     clip_zero=float(np.mean(inside == 0.0)) if len(inside) else 0.0,
                     post_db=float(np.median(post)) if len(post) else 0.0, quiet_before=info["quiet_before"])
        clip = None
        want = after10 + _BEFORE10
        if len(self.audio):
            frames = list(self.audio)[-want:]
            if frames and frames[-1] is not None:
                clip = np.concatenate([f for f in frames if f is not None])
        return dict(kind="ready", id=info["id"], t=info["t"], at=clock10 / 10, early=early, clip=clip,
                    clip_seconds=(want / 10), sound=sound, follows=info["follows"], after_id=info["after_id"])

    # --- the check ---

    def evaluate(self, burst: dict, clip: np.ndarray | None, candidates, early: bool, now: float | None = None,
                 scores: dict | None = None) -> dict:
        """The BurstEvidence of one check: `burst` as push() handed it out,
        `clip` its clip, `candidates` the stages the decoder wants scored
        (called stages; "raabta" for the return; none: all of them), `early`
        which check. `now`: the follower clock when the result is used
        (default: the clip's end). `scores`: raw phrase scores already made
        (a replay); otherwise the scorer makes them."""
        model = self.early if early else self.final
        cands = clean_candidates(candidates)
        wanted = candidate_phrases(cands, self.skip, self.noise)
        wall = time.perf_counter()
        if scores is None:
            if self.scorer is None:
                raise RuntimeError("no scorer")
            scores = self.scorer(clip, wanted, language="ur")
        else:
            scores = {pid: float(scores[pid]) for pid in wanted}
        took = time.perf_counter() - wall
        self.check_seconds.append(took)
        z = model.z(scores, cands)
        lme = logmeanexp(z.values())
        loglik = {stage: max(LOGLIK_FLOOR, value - lme) for stage, value in z.items()}
        total = sum(math.exp(value - lme) for value in z.values())
        identity = {stage: math.exp(value - lme) / total for stage, value in z.items()}
        sound = burst["sound"]
        features = model.features(sound, scores, z, cands)
        p = model.p_call(features)
        prior = model.prior
        llr = math.log(max(p, 1e-12) / max(1.0 - p, 1e-12)) - math.log(prior / (1.0 - prior))
        return dict(kind="burst", id=burst["id"], t=burst["t"], at=burst["at"] if now is None else now, early=early,
                    p_call=p, loglik=loglik, scores=scores, peak=sound["peak"], over=sound["over"],
                    voiced=sound["voiced"], dur=sound["dur"],
                    llr_call=max(-LLR_LIMIT, min(LLR_LIMIT, llr)), prior=prior, identity=identity,
                    candidates=cands, bg=sound["bg"], features={k: features[k] for k in model.names},
                    follows=burst.get("follows"), after_id=burst.get("after_id"),
                    check_seconds=took, clip_seconds=burst.get("clip_seconds"))


def describe(evidence: dict) -> str:
    """One line for the log: the burst, P(call) and the candidates' identity."""
    ranked = sorted(evidence["identity"].items(), key=lambda kv: -kv[1])
    who = ", ".join(f"{stage} {prob:.2f}" for stage, prob in ranked[:3])
    best = max(evidence["scores"].items(), key=lambda kv: kv[1])
    return (f"burst @{evidence['t']:.1f} ({'3 s' if evidence['early'] else '5 s'} check): p(call) {evidence['p_call']:.2f}; "
            f"{who}; {evidence['peak']:.0f} dB, {evidence['over']:.0f} over the room, {evidence['voiced']:.1f} s voiced; "
            f"best phrase {best[0]} {best[1]:.2f}")
