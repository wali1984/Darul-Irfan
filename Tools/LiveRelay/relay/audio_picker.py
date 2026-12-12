"""The relay's audio picker, follower v3: the Zikr's stage from the room's sound,
by following the Zikr's fixed script ("score following").

The Zikr runs in one fixed order (owner, 2026-11-06 and 11-11): the opening
recitations (Tasbih, Istighfar, Shahadah, Ta'awwudh, Basmalah), the seven
Latifas, the return to the 1st Latifa, the six Muraqabat, then the Shajra;
the Daily then has a Bayan, the Tahajjud a Dua (decided by the relay). Every
stage after the opening is called out loud by the leader; the 1st Latifa is
called inside the opening's continuous voice.

Three modules hear the room and one decides (each its own file, imported by
plain name: on the server they sit in relay/ beside this one):

  opening.py   OpeningDetector: the opening recitations and the 1st Latifa,
               from closed-set scores of their five fixed Arabic texts on
               short windows, followed in their fixed order, and the room
               falling quiet at the opening's end.
  evidence.py  CallEvidence: v2's burst finder and gate; each gated burst is
               checked twice (its first 3 s, then 5 s) against the closed-set
               phrases of the stages the decoder asks about: P(call) and how
               likely each of those stages' calls it is.
  decoder.py   Decoder: an online explicit-duration model of the whole script
               (stage, when it began), fusing the opening's events, the
               bursts' evidence, the stages' usual lengths, calls not heard,
               digital silence and the platform's stage (a host's cue). It
               shows a stage only forward and only when it is sure.

This file wires them to the relay (v2's contract, unchanged for the relay):
one worker thread makes every model reading - call checks first (never
dropped), then the opening's newest window, then the newest talk reading -
and the feeding thread never waits for it; every decision (the decoder, the
phases) is made on the feeding thread, so no two readings can race. The
phases outside the stages are v2's: "waiting" (no sound before the Zikr),
"bayan" (talk before the Zikr, the Daily only) and "bayan-after" (talk after
the Shajra, the Daily only), from Whisper-base talk readings - and only
while the decoder believes the Zikr is not under way.

15 November review: the opening is believed only once confirmed and is
retracted (the room's phase given again) when it was not the Zikr's; the
opening detector stands down only on a later stage's call or a host's cue;
call checks wait behind the opening's readings only while its recitations
are followed (or an onset's first 4.5 s) and never once calls named a Zikr
stage; a burst's two checks score the same candidates; no phase before the
Zikr once heard calls named its stages (PHASE_BEFORE_P 0.95); the Tahajjud's
"Zikr began" rule needs the leader's voice; the early check of a burst whose
final check is queued is not made; the platform's own stage is no news.

Parameters: params/<name>-all.json (opening, evidence, durations), or with
FOLLOWER_HOLDOUT=<key> the ones fitted without that session
(params/<name>-loso-<key>.json, for an honest replay); FOLLOWER_PARAMS=<dir>
names another folder. No regular expressions and no spelling lists anywhere:
calls and recitations are recognised only by closed-set scores of their fixed
canonical texts and by the sound's level.
"""

from __future__ import annotations

import json
import math
import os
import threading
import time
from collections import deque
from pathlib import Path

import numpy as np

import decoder as decoder_module
import evidence as evidence_module
import opening as opening_module
from stages import (BAYAN, BAYAN_AFTER, CALLED, FRAME, LATIFAS, OPENING, ORDER, PHASES, PHRASES, RATE,  # noqa: F401
                    RETURN, WAITING, ahead, level_db, next_stage, platform_id, position)

# The model readings (tests/bench_follower.py caches them by the clip's bytes
# and times them as the server would): the talk reading (Whisper base), the
# call check of a burst's candidate phrases (Whisper small), the opening's
# closed-set reading, and v2's whole 17-phrase check (only the bench's speed
# calibration uses it: the server's call check was measured with it).
READINGS = ("transcribe", "score", "recite", "score_all")
CLIP_BEFORE = evidence_module.CLIP_BEFORE  # the call clip starts this long before its burst (v2)
PARAMS_DIR = Path(__file__).resolve().parent / "params"
PARAM_NAMES = ("opening", "evidence", "durations")
# The call check a calibration times (a typical check: four candidate stages
# and the room-noise phrase, as the decoder asks for them in the Lataif).
DEFAULT_CHECK = ("latifa-2", "latifa-3", "latifa-4", "latifa-5", "x-music")
ALL_PHRASES = tuple(key for key, _ in PHRASES)

# --- The phases (v2, unchanged) -----------------------------------------------
SOUND_PEAK = 200      # the relay's own rule for "there is sound" (audio_io.PcmBuffer.last_sound)
WAITING_QUIET = 20.0  # before the Zikr, this long without a sound: nothing is playing
BAYAN_QUIET = 60.0    # a Bayan's pause is not its end
LISTEN_EVERY = 5.0    # a talk reading every 5 s while there is sound, before the Zikr and after the Shajra
LISTEN_SECONDS = 5.0
LISTEN_STALE = 10.0   # a talk reading this old when its turn comes is skipped
BAYAN_SPAN = 35.0     # a Bayan: talk for 35 s, in 85% of at least 7 readings
BAYAN_READS = 7
BAYAN_JUST = 3        # this many talk readings in the minute before an opening: a Bayan may be quoting it
BAYAN_TALK = 0.85
RECITED_RECENTLY = 60.0  # ...and no opening recitation heard in the last minute
PHASE_GAP = 20.0      # a phase changes at most this often
AFTER_SHAJRA = 60.0   # the Bayan after the Zikr: never in the Shajra's first minute
AFTER_PAUSE = 8.0     # ...it comes after the mic changes hands (a pause this long)...
AFTER_TALK = 2        # ...and this many readings in a row of talk
AFTER_LONG = 150.0    # with no pause: 4 of the last 5 readings talk, this long after the Shajra
# A phase before the Zikr only while the decoder holds the Zikr unlikely to be
# under way (a relay that joins mid-Zikr must not post "waiting" over a
# silent Muraqaba): 15 Nov review - 0.7 let "waiting" stand for up to 6 min
# of a Zikr - so 0.95, and never once heard calls named a Zikr stage.
PHASE_BEFORE_P = 0.95
PHASE_NAMED = 0.2         # ...the share of the belief on Zikr stages named by heard calls that stops them
# --- A stage read back from the platform at the start (a relay restarted) -----
# 11 December: the relay was restarted while the platform showed a 1st Latifa from
# a false opening. The room was in a Bayan; the stage read back was believed, and
# stood until the real Zikr. An opening recitation or the 1st Latifa read back at
# the start is now on trial: running talk with that stage still the one shown (no
# call or cue moved it) is a Bayan, not the Zikr - the stage is taken back and the
# Bayan shown, as the opening detector's own retraction (lost with the restart)
# would have. The opening's recitations are over in under a minute and the 1st
# Latifa is not spoken through, so a minute of talk is neither. Daily only.
TRIAL_FOR = 240.0     # the trial lasts this long from the start
TRIAL_SPAN = 60.0     # talk readings over this long...
TRIAL_READS = 9       # ...at least this many (one every 5 s while there is sound)...
TRIAL_TALK = 0.8      # ...and this share of them talk
# --- The Zikr joined after its opening (v2's Tahajjud rule, as evidence) ------
# The session began in silence (5 s with no sound after the room could be
# heard) and the Zikr's own sound - steady, no talk - came within 2 minutes:
# the 1st Latifa (11 November: the speaker came on as the Zikr began; the
# opening was not in the feed). An event for the decoder, with ZIKR_ALONE_CONF.
# 15 Nov review: 10 s of a mic's hum fired it. The Tahajjud's Lataif reach the
# relay AS that hum (t10/t12/t13's 1st Latifa: 89 Hz, 88-94% of the power under
# 300 Hz, as t13's Muraqaba hum), and the closed-set "Allah Allah" scores no
# higher on it than on the hum (fit_confirm.py's chant clips), so the sound
# alone cannot tell them apart: the rule now also needs the leader's voice - a
# gated burst since the sound came back (t11's and t14's 1st Latifa calls) that
# named no other stage - and its talk readings by majority, not all, no talk.
BEGAN_QUIET = 5.0
ZIKR_ALONE = 10.0
ZIKR_ALONE_WITHIN = 120.0
ZIKR_ALONE_CONF = 0.85
ZIKR_ALONE_NAMED = 0.3    # ...not when the calls heard put this much of the belief on another stage
ZIKR_ALONE_TALK = 1 / 3   # ...the share of its readings that may be talk (a majority vote, not "none")
ONSET_DEFER_S = 4.5       # call checks wait behind an onset's readings this long at most (every opening found by 3.5 s)
# --- Digital zero -------------------------------------------------------------
ZERO_LEAST = 1.0      # a run of all-zero frames this long is told to the decoder ...
ZERO_REPORT = 2.0     # ... and again this often while it grows
ZERO_LOSS_S = 10.0    # ... its first seconds as sound maybe lost (dropouts are 1-5 s), the rest as the room's silence
TALK_WITHIN = 30.0    # the room's talk share: the talk readings of the last 30 s
# --- The relay ----------------------------------------------------------------
ANNOUNCE_WITHIN = 300.0  # announce() gives again what was heard this recently
LOAD_RETRY = 300.0       # a call model that failed to load is tried again this much later
ECHO_SECONDS = 60.0      # the platform showing a stage this picker gave this recently: its own echo
STALE_READ = 20.0        # a platform stage behind ours this soon after ours was given: read late


def is_talk(text: str) -> bool:
    """Whether a talk reading is speech (a Bayan) rather than the Zikr's own
    sound, which reads as nothing or one or two words over and over (v2)."""
    words = text.split()
    return len(words) >= 3 and len(set(words)) >= 3


def params_file(name: str) -> Path:
    """params/<name>-all.json, or params/<name>-loso-<key>.json when
    FOLLOWER_HOLDOUT=<key> (the parameters fitted without that session); a
    held-out key with no file of its own (a recording no fit ever saw, as the
    Bayans for the call evidence) uses the -all file."""
    folder = Path(os.environ.get("FOLLOWER_PARAMS") or PARAMS_DIR)
    held = (os.environ.get("FOLLOWER_HOLDOUT") or "").strip()
    if held:
        path = folder / f"{name}-loso-{held}.json"
        if path.exists():
            return path
    return folder / f"{name}-all.json"


def load_params() -> tuple[dict, dict]:
    """Each module's parameters, and which file each came from. The decoder's
    are its durations file with the decision thresholds (fit_decision.py) laid
    over it, when there is one."""
    out, used = {}, {}
    for name in PARAM_NAMES:
        path = params_file(name)
        used[name] = path.name if path.exists() else f"{path.name} (missing: defaults)"
        if name == "opening":
            out[name] = opening_module.load_params(path) if path.exists() else opening_module.merged(None)
            over = params_file("confirm")  # fit_confirm.py: the recitations' absolute floors, the chant floor
            if over.exists():
                used["confirm"] = over.name
                body = json.loads(over.read_text(encoding="utf-8")).get("confirm", {})
                out[name]["confirm"] = {**out[name].get("confirm", {}), **body}
        elif name == "durations":
            raw = json.loads(path.read_text(encoding="utf-8")) if path.exists() else {}
            for extra in ("room", "decision"):  # fit_room.py, fit_decision.py: laid over the decoder's own
                over = params_file(extra)
                if over.exists():
                    used[extra] = over.name
                    raw.update({k: v for k, v in json.loads(over.read_text(encoding="utf-8")).items() if k != "fit"})
            out[name] = decoder_module.merged(raw)
        else:
            if not path.exists():
                raise FileNotFoundError(f"the call evidence needs its fitted parameters: {path}")
            out[name] = json.loads(path.read_text(encoding="utf-8"))
    return out, used


class _OpeningRunner:
    """opening.py's runner interface over the picker's one worker thread: one
    opening reading at a time (the detector submits only when this is idle),
    its result handed back at the detector's next frame."""

    def __init__(self, picker: "Picker") -> None:
        self.picker = picker
        self.lock = threading.Lock()
        self.job = None
        self.done: deque = deque()

    def reset(self) -> None:
        with self.lock:
            self.job = None
            self.done.clear()

    def idle(self) -> bool:
        with self.lock:
            return self.job is None

    def submit(self, job, now: float) -> None:
        with self.lock:
            self.job = job
        self.picker._queue(self._run, job, kind="opening")

    def _run(self, job) -> None:
        try:
            job.run(self.picker._recite_scorer)
        finally:
            with self.lock:
                if self.job is job:
                    self.job = None
                self.done.append(job)

    def poll(self, now: float) -> list:
        with self.lock:
            out = list(self.done)
            self.done.clear()
        for job in out:
            job.finished = now
        return out


class Picker:
    """Feed 16 kHz mono int16 audio; `on_stage(stage, why)` is called with a
    stage to post, or None and a line for the log, from the feeding thread
    (every decision is made there; the worker thread only reads)."""

    trace_decoder = False  # research: the decoder keeps its belief at every decision (fit_decision.py)

    def __init__(self, on_stage, current_stage, model_name: str = "base", call_model: str = "small",
                 read_calls: bool = True, inline: bool = False, threads: int = 2) -> None:
        self.on_stage = on_stage
        self.current_stage = current_stage  # () -> the platform's stage id or None
        self.model_name = model_name        # the talk reading (the phases)
        self.call_model = call_model        # the closed-set readings (calls and the opening)
        self.read_calls = read_calls
        self.inline = inline                # tests and replays: every reading at once, on the feeding thread
        self.threads = threads
        self.params, self.params_used = load_params()
        # models: Whisper base (talk), Whisper small (calls and the opening, one model shared)
        self.model = None
        self.prompts: dict = {}
        self.end_token = None
        self.scorer = None                  # the call check's scorer once the call model is loaded (health line)
        self.recite_scorer_model = None
        self.load_lock = threading.Lock()
        self.score_lock = threading.Lock()
        self.load_problem: str | None = None
        self.load_failed_at = -1e9
        self.loading: threading.Thread | None = None
        self.check_seconds: deque = deque(maxlen=20)  # wall seconds of the last call checks (health line)
        # The worker: call checks wait in their own queue and are never pushed
        # out; the opening's reading and the talk reading are one each (a newer
        # one supersedes the one waiting).
        self.jobs_ready = threading.Condition()
        self.calls: deque = deque()
        self.opening_job = None
        self.listen_job = None
        self.worker: threading.Thread | None = None
        self.dropped = 0   # readings superseded by a newer one before their turn
        self.skipped = 0   # readings skipped when their turn came (a new session, or too old)
        self.results: deque = deque()  # (generation, evidence) from the worker, for the feeding thread
        self.generation = 0
        self.clock = 0.0
        self.pending = np.zeros(0, dtype=np.int16)
        self.audio: deque = deque(maxlen=int(30 * 10))  # 100 ms frames, the last 30 s (the call clips)
        self.lock = threading.RLock()  # the feeding thread's frame
        # The relay's calls (reset, announce, speaker_on, tahajjud) only set
        # these; the feeding thread serves them at its next frame.
        self.reset_due = False
        self.announce_due = False
        self.speaker_due = False
        self._tahajjud = False
        self.last_sound = 0.0
        self.opening_runner = _OpeningRunner(self)
        self.evidence = evidence_module.CallEvidence(self.params["evidence"], scorer=None, audio=self.audio)
        self.opening = opening_module.OpeningDetector(self.params["opening"], self._recite_scorer,
                                                      runner=self.opening_runner, log=self._opening_log)
        self.opening.talk_before = self._talk_before
        self.decoder = None
        self._fresh()

    # MARK: - The relay's side (flags only: the feeding thread serves them)

    @property
    def tahajjud(self) -> bool:
        return self._tahajjud

    @tahajjud.setter
    def tahajjud(self, value) -> None:
        self._tahajjud = bool(value)  # the decoder's lengths change at the next frame

    def reset(self) -> None:
        """A new session: forget the last one; its readings are skipped. Served
        at the next frame (the relay calls this on its event loop). The models
        load now, off the feeding thread."""
        self.generation += 1
        with self.jobs_ready:
            self.calls.clear()
            self.opening_job = None
            self.listen_job = None
        self.reset_due = True
        self.warm_in_background()

    def announce(self) -> None:
        """The platform's session has begun and the relay kept what this picker
        heard since the room's join: the stage (else the phase) it believes now
        is given again at the next frame, if its evidence is under
        ANNOUNCE_WITHIN old. Only a flag here (the relay's event loop)."""
        self.announce_due = True

    def speaker_on(self) -> None:
        """The room can be heard from now (Paltalk's speaker confirmed on): the
        digital zero before was the room muted - unheard, not the room's
        silence. Only a flag here."""
        self.speaker_due = True

    # MARK: - A session's state

    def _fresh(self) -> None:
        """A session's state (the feeding thread, or the constructor)."""
        self.evidence.reset()
        self.opening.reset()
        self.opening_runner.reset()
        self.results.clear()
        self.decoder = decoder_module.Decoder(self.params["durations"], self._tahajjud, self._on_change,
                                              trace=self.trace_decoder)
        self.decoder_due = True       # started at the next frame (the clock and the platform known then)
        self.session_start = self.clock
        self.audible_from = self.clock  # speaker_on() moves it
        self.first_sound: float | None = None
        self.began_quiet = False
        self.phase: str | None = None
        self.phase_at = -1e9
        self.platform_seen: object = object()
        self.given: dict[str, float] = {}   # stage -> when given (its echo from the platform is ours)
        self.last_given_at = -1e9
        self.heard: deque = deque(maxlen=40)  # talk readings: (clip end, talk?)
        self.last_listen = -1e9
        self.shajra_pause: float | None = None
        self.shajra_seen: float | None = None  # the platform's Shajra, followed at this moment
        self.trial: str | None = None   # the stage read back from the platform at the start, on trial
        self.trial_from = 0.0
        self.zikr_from: float | None = None
        self.zikr_alone_said = False
        self.named_l1: float | None = None    # a burst whose words named the 1st Latifa (P(call) high), at
        self.named_other: float | None = None # ... named another stage
        self.resumed_at: float | None = None  # the sound came back after BEGAN_QUIET with none (the "Zikr began" rule)
        self.opening_events: list[tuple[float, str, float]] = []  # (clock, stage, t) of the opening events
        self.zero_from: float | None = None
        self.zero_told = -1e9
        self.zero_kind = "zero"
        self.held = False
        self.defer_calls = False      # the worker holds call checks back (the opening being read): the feeding thread's
        self.burst_candidates: dict = {}  # burst id -> the stages its early check was asked about (its final asks the same)
        self.second_due = math.floor(self.clock) + 1.0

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
        """The call model (Whisper small), from this machine's cache first;
        downloaded only when it is not there, and said so. A failure is
        remembered, said, and tried again only after LOAD_RETRY. One model
        serves the call checks and the opening's readings."""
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
            self.recite_scorer_model = opening_module.PhraseScorer(model=model, threads=self.threads)
            self.scorer = evidence_module.WhisperScorer(model=model, threads=self.threads)
            self.load_problem = None
            return True

    def _small(self) -> None:
        """The call model, here and now (a replay loads it on its own thread)."""
        if not self._load_call():
            raise RuntimeError(self.load_problem or "the call model is not loaded")

    # MARK: - The model readings (the bench caches each by its clip)

    def score(self, clip: np.ndarray, phrases: tuple = DEFAULT_CHECK, language: str = "ur") -> dict[str, float]:
        """A call check: the clip's score against these phrases (v2's
        Picker.score path - the clip's own length encoded, CTranslate2 align;
        a batch of short phrases carries an anchor so a subset scores exactly
        as the whole set does: evidence.WhisperScorer)."""
        if self.scorer is None:
            self._small()
        return self.scorer(clip, list(phrases), language=language)

    def score_all(self, clip: np.ndarray) -> dict[str, float]:
        """v2's whole 17-phrase check (the server's measured call check)."""
        if self.scorer is None:
            self._small()
        return self.scorer(clip, list(ALL_PHRASES), language="ur")

    def recite(self, clip: np.ndarray, phrases: tuple = ("tasbih", "istighfar"), language: str = "ar") -> dict[str, float]:
        """The opening's reading: the clip's score against fixed texts (the
        opening's Arabic ones, or the call phrases), with that language's prompt."""
        if self.recite_scorer_model is None:
            self._small()
        return self.recite_scorer_model(clip, list(phrases), language)

    def _recite_scorer(self, clip: np.ndarray, phrase_ids, language: str = "ar") -> dict[str, float]:
        return self.recite(clip, tuple(phrase_ids), language)

    def transcribe(self, clip: np.ndarray, padded: bool = False, language: str = "ur") -> str:
        """The words in a clip (the talk reading, v2's: Whisper base, the
        clip's own length encoded, greedy)."""
        if self.model is None:
            self._load_talk()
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

    # MARK: - The worker

    def _queue(self, fn, *args, call: bool = False, kind: str = "talk") -> None:  # noqa: ANN001
        if call:
            kind = "call"  # a call check is never skipped as stale (only a talk reading is)
        job = (self.generation, self.clock, fn, args, call, kind)
        if self.inline:
            self._run(job)
            return
        with self.jobs_ready:
            if call:
                # A burst's final check replaces its early one (the decoder keeps only the final):
                # an early check still waiting when the final comes is not made (15 Nov review).
                burst = args[1] if len(args) > 1 and isinstance(args[1], dict) else None
                if burst is not None and not burst.get("early", True):
                    kept = deque(j for j in self.calls if not self._early_of(j, burst.get("id")))
                    self.skipped += len(self.calls) - len(kept)
                    self.calls = kept
                self.calls.append(job)
            elif kind == "opening":
                if self.opening_job is not None:
                    self.dropped += 1
                self.opening_job = job
            else:
                if self.listen_job is not None:
                    self.dropped += 1  # superseded by this newer window
                self.listen_job = job
            self.jobs_ready.notify()
        if self.worker is None or not self.worker.is_alive():
            # A worker that died takes every later reading with it: start another.
            self.worker = threading.Thread(target=self._work, daemon=True, name="picker")
            self.worker.start()

    @staticmethod
    def _early_of(job: tuple, burst_id) -> bool:
        args = job[3]
        burst = args[1] if len(args) > 1 and isinstance(args[1], dict) else None
        return burst is not None and burst.get("id") == burst_id and bool(burst.get("early"))

    def _work(self) -> None:
        while True:
            with self.jobs_ready:
                while True:
                    # While the opening is being read (the recitations followed, or an onset's
                    # first ONSET_DEFER_S) its short readings alone run: the opening's own loud
                    # bursts queue call checks of 1-1.6 s that would hold up the Tasbih and the
                    # 2-5 s recitations. The checks wait - never dropped - and run once the
                    # opening is read; never once a call has named a Zikr stage (15 Nov review:
                    # a join's calls waited 8-14 s behind every onset's readings). The feeding
                    # thread decides (defer_calls). Talk readings - 0.5 s, and what the "Zikr
                    # began" rule needs - wait only while the recitations are followed.
                    deferring = self.defer_calls
                    talk_waits = self.opening.mode == "follow"
                    if self.opening_job is not None:
                        job, self.opening_job = self.opening_job, None
                        break
                    if self.calls and not deferring:
                        job = self.calls.popleft()
                        break
                    if self.listen_job is not None and not talk_waits:
                        job, self.listen_job = self.listen_job, None
                        break
                    self.jobs_ready.wait(0.05 if (deferring and self.calls) or (talk_waits and self.listen_job) else None)
            self._run(job)

    def _run(self, job: tuple) -> None:
        generation, at, fn, args, call, kind = job
        if generation != self.generation or (kind == "talk" and self.clock - at > LISTEN_STALE):
            self.skipped += 1  # a new session, or a talk reading overtaken by the room
            if kind == "opening":
                self.opening_runner.reset()
            return
        try:
            fn(*args)
        except Exception as error:  # noqa: BLE001 - one bad reading must not end all readings
            try:
                self.on_stage(None, f"reading failed: {error!r}")
            except Exception:  # noqa: BLE001
                pass

    # MARK: - Feeding

    def feed(self, samples: np.ndarray) -> None:
        self.pending = np.concatenate([self.pending, samples])
        while len(self.pending) >= FRAME:
            frame, self.pending = self.pending[:FRAME], self.pending[FRAME:]
            self._frame(frame)

    def _frame(self, frame: np.ndarray) -> None:
        with self.lock:
            if self.reset_due:
                self.reset_due = False
                self._fresh()
            if self._tahajjud != self.decoder.tahajjud:
                self.decoder.set_tahajjud(self._tahajjud)
            if self.decoder_due:
                self._start_decoder()
            if self.speaker_due:
                self.speaker_due = False
                self._speaker_on()
            if self.announce_due:
                self.announce_due = False
                self._announce()
            self._one_frame(frame)

    def _start_decoder(self) -> None:
        self.decoder_due = False
        known = None
        try:
            raw = self.current_stage()
        except Exception:  # noqa: BLE001
            raw = None
        if raw in ORDER or raw in OPENING:
            known = raw
            self.platform_seen = raw
        # With nothing on the platform the picker cannot know whether the Zikr is
        # already under way (a relay restarted mid-Zikr, a Tahajjud joined after its
        # opening): an uninformative start, settled by what it hears.
        self.decoder.start(self.clock, known_stage=known, joined_late=known is None,
                           share=None if known is not None else float(self.decoder.params["pool"]["unknown"]))
        if known is not None and position(known) >= position("latifa-1"):
            self._hold_opening(True)
        self.trial = known if known is not None and position(known) <= position("latifa-1") else None
        self.trial_from = self.clock
        self.on_stage(None, f"follower v3 listening from {self.clock:.1f} ({'Tahajjud' if self._tahajjud else 'Daily'}"
                            f"{f', the platform showing {known}' if known else ''}); params "
                            + ", ".join(f"{k} {v}" for k, v in self.params_used.items()))

    def _one_frame(self, frame: np.ndarray) -> None:
        start = self.clock
        self.clock = round(self.clock + 0.1, 1)
        db = level_db(frame)
        self.audio.append(frame)
        peak = int(np.abs(frame).max()) if len(frame) else 0
        if peak >= SOUND_PEAK:
            if self.first_sound is None and self.clock > self.audible_from:
                self.first_sound = self.clock
                self.began_quiet = self.clock - self.audible_from >= BEGAN_QUIET
            if self.clock > self.audible_from and self.clock - max(self.last_sound, self.audible_from) >= BEGAN_QUIET:
                self.resumed_at = self.clock   # the sound back after a quiet (the room's, or before the join)
            self.last_sound = self.clock
        self._zero(frame, start)
        self._follow_platform()
        if self.read_calls:
            for event in self.opening.feed(start, frame, db):
                self._opening_event(event)
            self._set_deferral()
            for ready in self.evidence.push(start, frame, db):
                # A burst's two checks score the same candidates: the final check replaces the early
                # one's evidence, and asking it about stages the early evidence itself moved the
                # belief to made the burst vouch for itself (15 Nov: d11's Ahadiyat call, checked
                # early against Ahadiyat, was checked late only against the Lataif).
                asked = self.burst_candidates.pop(ready["id"], None) if not ready["early"] else None
                ready["candidates"] = asked or self.decoder.candidates(self.clock)
                if ready["early"]:
                    self.burst_candidates[ready["id"]] = list(ready["candidates"])
                    while len(self.burst_candidates) > 50:
                        self.burst_candidates.pop(next(iter(self.burst_candidates)))
                self._check(ready)
        self._apply_results()
        if round(self.clock * 10) % 5 == 0:
            self._listen_due()
        if self.clock + 1e-6 >= self.second_due:
            self.second_due = math.floor(self.clock + 1e-6) + 1.0
            self._each_second()

    def _set_deferral(self) -> None:
        """Whether the worker holds call checks back now (the feeding thread decides, the
        worker reads): while the opening's recitations are followed, or for an onset's first
        ONSET_DEFER_S - and only before the Zikr is known under way past its 1st Latifa, and
        never once heard calls named a Zikr stage (a join's or a restart's calls)."""
        mode = self.opening.mode
        defer = False
        if mode == "follow" or (mode == "onset" and self.opening.onset_t is not None
                                and self.clock - self.opening.onset_t < ONSET_DEFER_S):
            defer = (position(self.decoder.shown()) < position("latifa-2")
                     and (mode == "follow" or self.decoder.named() < 0.5))
        if defer != self.defer_calls:
            with self.jobs_ready:
                self.defer_calls = defer
                self.jobs_ready.notify()

    def _zero(self, frame: np.ndarray, start: float) -> None:
        """Digital zero (Paltalk sends nothing: no mic open, or the room muted,
        or the capture lost): told to the decoder as it grows, so a call it
        may have hidden is weighed as such."""
        if not frame.any():
            if self.zero_from is None:
                self.zero_from = start
            if self.clock - self.zero_from >= ZERO_LEAST and self.clock - self.zero_told >= ZERO_REPORT:
                self.zero_told = self.clock
                self._tell_zero(self.zero_from, self.clock)
        elif self.zero_from is not None:
            if self.clock - self.zero_from >= ZERO_LEAST + 0.1:
                self._tell_zero(self.zero_from, start)
            self.zero_from = None
            self.zero_kind = "zero"

    def _tell_zero(self, a: float, b: float) -> None:
        """A digital-zero span to the decoder: sound lost ("loss": a call may
        be hidden) while the room was muted, and for its first ZERO_LOSS_S (a
        capture dropout is as short); the room's own silence ("zero": no mic
        open, so no call) after that."""
        if self.zero_kind == "loss":
            self.decoder.silence(a, b, "loss")
            return
        cut = a + ZERO_LOSS_S
        self.decoder.silence(a, min(b, cut), "loss")
        if b > cut:
            self.decoder.silence(cut, b, "zero")

    def _speaker_on(self) -> None:
        """The room can be heard from now: "began in silence" counts from here,
        and the digital zero up to now was the room muted (unheard)."""
        self.audible_from = self.clock
        if self.first_sound is None:
            self.began_quiet = False
        if self.zero_from is not None:
            self.zero_kind = "loss"
            self.decoder.silence(self.zero_from, self.clock, "loss")
            self.zero_told = self.clock
        self.on_stage(None, f"the speaker is on @{self.clock:.1f}: the room is heard from now")

    # MARK: - The one place a stage is given

    def _on_change(self, stage: str, why: str):
        """The decoder's decision: posted through the relay (on_stage); False
        when the relay refused it (behind the platform's stage)."""
        self.given[stage] = self.clock
        self.last_given_at = self.clock
        took = self.on_stage(stage, f"{why} @{self.clock:.1f}")
        if took is False:
            self.given.pop(stage, None)
            self.platform_seen = object()  # looked at again next frame
        elif stage in ORDER and self._zikr_sure(stage):
            self._hold_opening(True)  # the Zikr is under way: nothing more for the opening detector to find
        return took

    def _zikr_sure(self, stage: str) -> bool:
        """Whether a stage this picker gave puts the Zikr surely past its opening: a later
        stage's call. A 1st Latifa leaves the opening detector watching (15 Nov review: a
        false opening's 1st Latifa held it for the rest of the session): after the
        opening's own it checks that the Zikr followed (opening.py's revocation), after
        the "Zikr began" rule a real opening is still heard."""
        return position(stage) >= position("latifa-2")

    def _give_phase(self, phase: str, why: str) -> None:
        self.phase, self.phase_at = phase, self.clock
        self.on_stage(phase, f"{why} @{self.clock:.1f}")

    def _hold_opening(self, on: bool) -> None:
        if on != self.held:
            self.held = on
            self.opening.hold(on)

    def _follow_platform(self) -> None:
        """The platform's stage, when it changes and is not this picker's own
        coming back: a host's typed cue or a tap in the app - evidence for the
        decoder, and where it steps from."""
        try:
            raw = self.current_stage()
        except Exception:  # noqa: BLE001
            return
        if raw == self.platform_seen:
            return
        self.platform_seen = raw
        if raw is None or raw == "dua" or raw in PHASES:
            return
        stage = raw
        shown = self.decoder.shown()
        if raw == "latifa-1" and position(shown) >= position("latifa-6"):
            stage = RETURN
        if stage not in ORDER and stage not in OPENING:
            return  # a stage of its own (the Shajra's own id, a custom stage)
        if self.clock - self.given.get(stage, -1e9) < ECHO_SECONDS:
            return  # this picker's own stage, shown
        if shown is not None and platform_id(stage) == platform_id(shown):
            return  # the stage this picker's decoder shows already: nothing new (15 Nov review)
        if (shown is not None and position(stage) < position(shown)
                and self.clock - self.last_given_at < STALE_READ):
            return  # the platform's last stage, read late, moments after this picker gave its own
        self.on_stage(None, f"following the platform: {stage} (was {shown}) @{self.clock:.1f}")
        if stage == "shajra":
            self.shajra_seen = self.clock
        self.decoder.platform(self.clock, stage)
        if position(stage) >= position("latifa-1"):
            self._hold_opening(True)

    # MARK: - The opening

    def _opening_log(self, text: str) -> None:
        pass  # the detector's own lines: the events carry what matters

    def _opening_event(self, event: dict) -> None:
        event = dict(event)
        if event.get("retract"):
            self._retract_opening(event)
            return
        if (event.get("found") and self.zikr_alone_said and self.decoder.shown() == "latifa-1"
                and self.decoder.named_upto <= decoder_module.I_L1):
            # A real opening after a 1st Latifa from the room's sound alone (a mic opened early
            # in the Tahajjud, 15 Nov review): that 1st Latifa was not the Zikr's - taken back
            # (the opening is followed from here; the platform is given the phase first).
            self._retract_opening(dict(kind="opening", t=float(self.zikr_from or event["t"]), at=self.clock,
                                       stage="latifa-1", conf=0.0, retract=True,
                                       why="the opening began after a 1st Latifa from the room's sound alone"))
            self.zikr_alone_said = False
        # The recitations come in order, so their starts do too: the detector's
        # estimates (a middle recitation's about 1.3 s late, the 1st Latifa's
        # about 1.4 s early) never put a later stage before an earlier one.
        if self.opening_events:
            event["t"] = max(float(event["t"]), self.opening_events[-1][2] + 0.1)
        # The opening found (its first event, from the Tasbih's or the Istighfar's
        # text over the fitted box) is shown at once on the detector's decision
        # ("found"), but believed with its own margin as conf and tentatively
        # (confirmed=False) until the next recitation's own words confirm it
        # (15 Nov review: the old 0.95 floor let one quoted Kalimah carry a Bayan
        # into the 1st Latifa).
        self.opening_events.append((self.clock, event["stage"], float(event["t"])))
        flags = "".join([" found" if event.get("found") else "",
                         " unconfirmed" if event.get("confirmed") is False else ""])
        self.on_stage(None, f"opening event {event['stage']} t={event['t']:.1f} conf {event['conf']:.2f}{flags}: "
                            f"{event['why'][:160]} @{self.clock:.1f}")
        self.decoder.opening(event)

    def _retract_opening(self, event: dict) -> None:
        """The opening detector found an opening its own words never confirmed (a
        Bayan quoting the 3rd Kalimah): the decoder forgets it, and the room's phase
        is given again in place of the recitation shown."""
        shown = [stage for stage in list(OPENING) + ["latifa-1"]
                 if self.given.get(stage, -1e9) >= float(event["t"]) - 1.0]
        self.opening_events = []
        self.on_stage(None, f"opening retracted (t={event['t']:.1f}): {event['why'][:160]} @{self.clock:.1f}")
        self.decoder.opening(event)
        for stage in shown:
            self.given.pop(stage, None)
        if shown and self.decoder.shown() is None:
            recent = [talk for t, talk in list(self.heard) if self.clock - t <= 180.0]
            talky = len(recent) >= 2 and sum(recent) >= 0.5 * len(recent)
            phase = BAYAN if (talky and not self._tahajjud) else (self.phase or WAITING)
            if phase == BAYAN_AFTER:
                phase = WAITING
            self._give_phase(phase, f"the {', '.join(shown)} shown was not the Zikr's opening "
                                    f"(nothing after it confirmed): {phase} again")

    def _talk_before(self, t: float) -> bool:
        """Whether the room was being spoken in (a Bayan) up to `t`: BAYAN_JUST talk readings in
        the minute before it. Every real opening of 1 month (29) had at most one."""
        return sum(1 for at, talk in list(self.heard) if talk and 0.0 <= t - at <= 60.0) >= BAYAN_JUST

    # MARK: - Calls

    def _check(self, burst: dict) -> None:
        """A gated burst's clip is in (its first 3 s, or 5 s): checked on the
        worker against its candidates' phrases."""
        clip = burst.pop("clip", None)
        if clip is None:
            frames = int((self.clock - burst["t"] + CLIP_BEFORE) * 10 + 0.5)
            clip = np.concatenate(list(self.audio)[-frames:])
        self._queue(self._judge, clip, burst, self.generation, call=True)

    def _judge(self, clip: np.ndarray, burst: dict, generation: int) -> None:
        """The call check (the worker): the burst's evidence, handed to the
        feeding thread."""
        if generation != self.generation:
            return
        if self.scorer is None and not self.inline and "score" not in vars(self):
            # Never loaded on this thread: a download here would hold up every
            # reading behind it. The loading thread tries again.
            self.warm_in_background()
            self.results.append((generation, "note", f"call not checked: {self.load_problem or 'the call model is still loading'} "
                                                     f"@{burst['t']:.1f}"))
            return
        candidates = evidence_module.clean_candidates(burst.get("candidates"))
        phrases = tuple(evidence_module.candidate_phrases(candidates, self.evidence.skip, self.evidence.noise))
        wall = time.perf_counter()
        scores = self.score(clip, phrases)
        self.check_seconds.append(time.perf_counter() - wall)
        ev = self.evidence.evaluate(burst, clip, candidates, bool(burst["early"]), scores=scores)
        self.results.append((generation, "burst", ev))
        if self.inline:
            self._apply_results()

    def _apply_results(self) -> None:
        """The worker's readings, into the decoder (the feeding thread): call
        checks' evidence, and the talk readings (talk, or the Zikr's own sound)."""
        while self.results:
            generation, kind, payload = self.results.popleft()
            if generation != self.generation:
                continue
            if kind == "note":
                self.on_stage(None, payload)
                continue
            if kind == "room":
                at, talk, words = payload
                self.on_stage(None, f"talk reading @{at:.1f}: {'talk' if talk else 'no talk'} ({words} words)")
                self.decoder.room(at, talk)
                continue
            ev = payload
            ev["at"] = self.clock
            ev["talk"] = self._talk_share()
            identity = (ev.get("identity") or {}) if not ev.get("early") else {}   # the final check only
            first = identity.get("latifa-1", 0.0) + identity.get(RETURN, 0.0)   # the same words
            others = max([v for s, v in identity.items() if s not in ("latifa-1", RETURN)], default=0.0)
            if float(ev.get("p_call", 0.0)) >= 0.5 and first >= 0.5 and first > others:
                self.named_l1 = float(ev["t"])   # a burst whose words named the 1st Latifa (or the return)
            elif float(ev.get("p_call", 0.0)) >= 0.5 and others >= 0.5:
                self.named_other = float(ev["t"])
            belief = ", ".join(f"{s} {p:.2f}" for s, p in self.decoder.belief()[:3])
            talk = "" if ev["talk"] is None else f"; talk {ev['talk']:.2f}"
            self.on_stage(None, f"{evidence_module.describe(ev)}; belief before: {belief}{talk} @{self.clock:.1f}")
            self.decoder.burst(ev)

    def _talk_share(self) -> float | None:
        """The share of the room's talk readings of the last TALK_WITHIN s that
        were talk; 0 when the room was silent then (nothing to read); None when
        the talk readings are not running (a stage under way)."""
        if not self._talk_time():
            return None
        recent = [talk for t, talk in list(self.heard) if self.clock - t <= TALK_WITHIN]
        if recent:
            return sum(recent) / len(recent)
        if self.clock - self.session_start >= TALK_WITHIN and self.clock - self.last_listen >= TALK_WITHIN:
            return 0.0  # no reading for 30 s: there was no sound to read
        return None

    # MARK: - Once a second: the decoder's clock, the phases, the Tahajjud's start

    def _each_second(self) -> None:
        self.decoder.tick(self.clock)
        if self._tahajjud and self.decoder.shown() is None and not self.zikr_alone_said:
            self._zikr_alone()
        self._phase()

    def _before_p(self) -> float:
        """P(the Zikr is not under way): before it, or over."""
        belief = dict(self.decoder.belief())
        return belief.get(decoder_module.BEFORE, 0.0) + belief.get(decoder_module.AFTER, 0.0)

    def _zikr_alone(self) -> None:
        """The Tahajjud joined after its opening (v2's rule): the sound came
        back after a quiet (BEGAN_QUIET with no sound: the room before the
        Zikr, or the relay's join) and, within
        ZIKR_ALONE_WITHIN of that, ZIKR_ALONE s of the Zikr's own sound followed
        with no opening heard - the 1st Latifa, told to the decoder as an
        opening event. The Zikr's own sound (15 Nov review: a mic's hum passed
        "no talk"): its talk readings, by majority, no talk; and the leader's
        voice over it - a gated burst (or one whose words named the 1st
        Latifa) - and no call since that named another stage."""
        if self.resumed_at is None or self.clock - self.resumed_at > ZIKR_ALONE_WITHIN:
            return
        if self.opening_events or self.opening.mode == "follow":
            return  # the opening is heard: its own events say where it is
        if self.decoder.named(exclude=("latifa-1", RETURN)) >= ZIKR_ALONE_NAMED:
            return  # a call heard named another stage: joined further into the Zikr (a Muraqaba's silence)
        if self.clock - self.last_sound > 2.0:
            self.zikr_from = None
            return
        if self.zikr_from is None:
            self.zikr_from = self.resumed_at
        reads = [talk for t, talk in list(self.heard) if t > self.zikr_from]
        if self.clock - self.zikr_from < ZIKR_ALONE or len(reads) < 2 or sum(reads) > ZIKR_ALONE_TALK * len(reads):
            return
        # the Zikr's own sound under the leader's voice level (the Tahajjud's Lataif: ~50 dB), not a voice
        # reciting (15 Nov: t12's opening, its Tasbih lost to a dropout, read as no talk at ~73 dB)
        levels = [db for _, db in list(self.opening.levels)[-int(ZIKR_ALONE * 10):] if db > 0.0]  # sound, not zero
        if levels and float(np.median(levels)) >= float(self.params["opening"]["arm"]["voice_db"]):
            return
        named = self.named_l1 is not None and self.named_l1 >= self.zikr_from - 1.0
        if self.named_other is not None and self.named_other >= self.zikr_from - 1.0:
            return  # a call since named another stage: joined further into the Zikr
        voice = [b["t"] for b in list(self.evidence.told) if b.get("gated") and b["t"] >= self.zikr_from - 1.0]
        if not named and not voice:
            return  # no voice over the sound (a mic's hum): nothing says the Zikr began
        self.zikr_alone_said = True
        sign = f"its call heard @{self.named_l1:.1f}" if named else f"the leader's voice @{voice[0]:.1f}"
        event = dict(kind="opening", t=round(self.zikr_from, 1), at=round(self.clock, 1), stage="latifa-1",
                     conf=ZIKR_ALONE_CONF,
                     why=f"the Zikr's own sound for {self.clock - self.zikr_from:.0f} s after a quiet, no opening heard "
                         f"({len(reads)} readings, {sum(reads)} talk; {sign})")
        self._opening_event(event)

    def _talk_time(self) -> bool:
        """Whether the talk readings run: before the Zikr (no stage shown) and
        after the Shajra in the Daily."""
        shown = self.decoder.shown()
        return (shown is None or self.trial is not None
                or (shown == "shajra" and self.phase != BAYAN_AFTER and not self._tahajjud))

    def _listen_due(self) -> None:
        """The talk reading, every LISTEN_EVERY while there is sound, before the
        Zikr (no stage shown) and after the Shajra in the Daily."""
        if not (self.read_calls and self._talk_time()):
            return
        if (self.clock - self.last_listen >= LISTEN_EVERY - 1e-6 and len(self.audio) >= LISTEN_SECONDS * 10
                and self.clock - self.last_sound < LISTEN_SECONDS):
            self.last_listen = self.clock
            clip = np.concatenate(list(self.audio)[-int(LISTEN_SECONDS * 10):])
            self._queue(self._listen, clip, self.clock, self.generation, kind="talk")

    def _listen(self, clip: np.ndarray, at: float, generation: int) -> None:
        text = self.transcribe(clip)
        if generation == self.generation:
            talk = is_talk(text)
            self.heard.append((at, talk))
            self.results.append((generation, "room", (at, talk, len(text.split()))))
            if self.inline:
                self._apply_results()

    def _phase(self) -> None:
        """The room's phase outside the stages (v2's rules): silence, a Bayan
        before the Zikr, a Bayan after it - never a Bayan in the Tahajjud,
        never while the decoder holds the Zikr likely under way."""
        if self.clock - self.phase_at < PHASE_GAP:
            return
        shown = self.decoder.shown()
        heard = list(self.heard)
        quiet = self.clock - self.last_sound
        if self.trial is not None and self._on_trial(shown, heard):
            return
        if shown is None:
            if self._before_p() < PHASE_BEFORE_P or self.decoder.named() >= PHASE_NAMED:
                return  # maybe joined inside the Zikr (calls heard named its stages): no phase over it
            within = [(t, talk) for t, talk in heard if self.clock - t <= BAYAN_SPAN + LISTEN_EVERY]
            recent = [talk for _, talk in within] if within and self.clock - within[0][0] >= BAYAN_SPAN else []
            recited = (self.opening.mode == "follow"
                       or any(self.clock - at <= RECITED_RECENTLY for at, _, _ in self.opening_events))
            # A Bayan after the Zikr (joined late, its last calls heard) is the Bayan after, not before.
            belief = dict(self.decoder.belief())
            after = belief.get(decoder_module.AFTER, 0.0) > belief.get(decoder_module.BEFORE, 0.0)
            talk_phase = BAYAN_AFTER if after else BAYAN
            if (self.phase != talk_phase and not self._tahajjud and len(recent) >= BAYAN_READS
                    and sum(recent) >= BAYAN_TALK * len(recent) and not recited):
                self._give_phase(talk_phase, f"talk in {sum(recent)} of {len(recent)} readings over {BAYAN_SPAN:.0f} s "
                                             f"{'after' if after else 'before'} the Zikr")
            elif (self.phase != WAITING and quiet >= (BAYAN_QUIET if self.phase in (BAYAN, BAYAN_AFTER) else WAITING_QUIET)):
                self._give_phase(WAITING, f"no sound for {quiet:.0f} s {'after' if after else 'before'} the Zikr")
            return
        if shown != "shajra" or self.phase == BAYAN_AFTER or self._tahajjud:
            return
        # Given by this picker, or taken from the platform (11 Dec: a Shajra set by hand, never
        # "given" here, had begun "now" at every look, and the Bayan after it was never told).
        began = self.given.get("shajra", self.shajra_seen if self.shajra_seen is not None else self.clock)
        since = self.clock - began
        if quiet >= AFTER_PAUSE and since > 0:
            self.shajra_pause = self.clock  # the latest pause: only talk after it counts
        talk = [talk for t, talk in heard if t > began + AFTER_SHAJRA]
        if since < AFTER_SHAJRA or not talk:
            return
        after_pause = [talk for t, talk in heard if self.shajra_pause and t > self.shajra_pause and t > began + AFTER_SHAJRA]
        if len(after_pause) >= AFTER_TALK and all(after_pause[-AFTER_TALK:]):
            self._give_phase(BAYAN_AFTER, f"talk after a pause, {since:.0f} s after the Shajra was shown")
        elif since >= AFTER_LONG and len(talk) >= 5 and sum(talk[-5:]) >= 4:
            self._give_phase(BAYAN_AFTER, f"talk in {sum(talk[-5:])} of the last 5 readings after the Shajra")

    def _on_trial(self, shown: str | None, heard: list) -> bool:
        """The stage read back from the platform at the start (TRIAL_*): True while
        it is on trial (no phase is given over it), and when it was just taken back."""
        stage = self.trial
        if (shown != stage or self._tahajjud or self.clock - self.trial_from > TRIAL_FOR
                or self.opening_events or self.opening.mode == "follow"):
            # Moved by a call or a cue, or stood its time, or the opening is being
            # recited now: the trial is over, and the readings stop with it.
            self.trial = None
            return False
        within = [(t, talk) for t, talk in heard if t > self.trial_from and self.clock - t <= TRIAL_SPAN + LISTEN_EVERY]
        if not within or self.clock - within[0][0] < TRIAL_SPAN or len(within) < TRIAL_READS:
            return True
        talk = sum(1 for _, said in within if said)
        if talk < TRIAL_TALK * len(within):
            return True
        self.trial = None
        self.on_stage(None, f"the {stage} read back from the platform at the start is taken back: talk in {talk} of "
                            f"{len(within)} readings over {TRIAL_SPAN:.0f} s and nothing heard that moved it "
                            f"(a Bayan, not the Zikr) @{self.clock:.1f}")
        self.given.pop(stage, None)
        self.opening_events = []
        self.decoder.start(self.clock, known_stage=None, joined_late=False)
        self._hold_opening(False)
        self._give_phase(BAYAN, f"talk in {talk} of {len(within)} readings over {TRIAL_SPAN:.0f} s before the Zikr "
                                f"(the {stage} on the platform at the start was not the room's)")
        return True

    # MARK: - announce()

    def _announce(self) -> None:
        """announce(), served at a frame: the stage the decoder shows (else the
        phase), given again if it was given in the last ANNOUNCE_WITHIN s."""
        stage = self.decoder.shown()
        options = []
        at = self.given.get(stage) if stage is not None else None
        if at is not None and self.clock - at <= ANNOUNCE_WITHIN:
            options.append((at, stage))
        if (self.phase is not None and self.clock - self.phase_at <= ANNOUNCE_WITHIN
                and (stage is None or self.phase == BAYAN_AFTER)):
            options.append((self.phase_at, self.phase))
        if not options:
            return
        at, what = max(options, key=lambda option: option[0])
        why = f"heard {self.clock - at:.0f} s before the session went live @{self.clock:.1f}"
        if what != stage:
            self.on_stage(what, why)
            return
        self.given[stage] = self.clock
        if self.on_stage(stage, why) is False:
            self.given.pop(stage, None)
            self.platform_seen = object()
