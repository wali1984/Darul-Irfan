"""Fits CallEvidence's parameters (evidence.py) from the labelled sessions,
leave-one-session-out, and writes them to follower/params/.

    python follower/fit_evidence.py                # score what is missing, fit, write params + results
    python follower/fit_evidence.py --score-only   # only the Whisper scores not made yet
    python follower/fit_evidence.py --threads 4    # Whisper threads for the scoring (default 4)

Laptop only (numpy + faster-whisper); never run on the relay server.

THE DATA (relay-recordings/follower-data, see its README.md):
  * Every burst is found the live way: the 100 ms levels of frames/<key>.npz
    are pushed through evidence.CallEvidence itself (no audio), so the bursts,
    the gate and every sound feature are exactly what the live check sees
    (the bursts equal bursts/events.json's live rows: times, peaks, voiced).
  * Labels from bursts/events.json (which call each burst is about) and the
    truth: a call's evidence is its FIRST burst that passes v2's exact static
    gate - its primary burst, or (t9 sair-kaaba, t11 shajra, t12 maiyyat: the
    first part of the call under the gate's 60 dB / 0.3 s) the louder second
    part 1.8-2.1 s later. Other bursts about a call are "secondary" and the
    three calls the truth marks inaudible are left out of the fits.
  * Scores: the 5 s clips from bursts/whisper_<key>.npz, the 3 s clips from
    bursts/whisper_cliplen.npz; the clips not scored before (t14's 3 s clips,
    the four Bayan recordings) are scored here with evidence.WhisperScorer
    (the v2 Picker.score path, all 17 phrases) into follower-data/evidence/.
  * The candidates a decoder in the right state would pass: the stage under
    way and the next three (before the Zikr: the 1st to 4th Latifa).

THE FITS (one for the final 5 s check, one for the early 3 s check):
  * identity: z = a * score + b per stage (the 1st Latifa: the max of its two
    phrases; the return: the 1st Latifa's), a softmax over the candidates;
    a = alpha + delta_stage; L2 on delta and b; maximum conditional likelihood
    (Newton) over several candidate contexts per call (right, one or two
    calls missed, own + next two, all stages), so it holds for any subset.
  * P(call): logistic regression (Newton, L2) on standardised features, no
    class weighting (so the probability is calibrated for the mix of gated
    bursts it is fitted on: every gated burst from the session's start to the
    Shajra's end; after the Shajra no stage is left to give). Its closed-set
    features use the identity calibration fitted on the same sessions.
  * The penalties and the feature set are picked from a small grid by the
    mean leave-one-session-out log loss (results say which, and the spread).

WRITES:
  follower/params/evidence-all.json          fitted on all 11 sessions
  follower/params/evidence-loso-<key>.json   fitted on the other 10 (for an honest bench of <key>)
  follower-data/evidence/scores_<name>.npz   Whisper-small scores made here (t, after, scores (n, 17))
  follower-data/results/evidence_fit.json    the leave-one-session-out results
"""
from __future__ import annotations

import os

os.environ.setdefault("HF_HUB_OFFLINE", "1")

import argparse
import json
import math
import sys
import time
import wave
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(1, str(HERE / "research"))

import evidence as E  # noqa: E402
import common as C  # noqa: E402  (research/common.py: paths, recordings, truth timelines)
from stages import CALLED, PHRASES, level_db  # noqa: E402

PK = [k for k, _ in PHRASES]
SESSIONS = C.KEYS + ["t14"]
DATA = C.OUT_DIR
EV_DIR = DATA / "evidence"
PARAMS_DIR = HERE / "params"
RESULTS = DATA / "results" / "evidence_fit.json"
INAUDIBLE = {("t12", "rauza-athar"), ("t13", "ahadiyat"), ("t13", "maiyyat")}
BAYAN_DIRS = [C.REC_DIR, C.LIVE_RELAY / "tests" / "recordings", DATA / "bayans",
              C.REC_DIR.parent / "DarulIrfan-iOS-liverelay" / "Tools" / "LiveRelay" / "tests" / "recordings"]
BAYANS = {"b10": "daily-20261110-bayan.wav", "bayan-1": "bayan-1.wav", "bayan-2": "bayan-2.wav", "zikr-2": "zikr-2.wav"}
CHECKS = {"final": E.CLIP_AFTER, "early": E.EARLY_AFTER}
CALL_WORDS = 1.5  # a clip holds a call when it covers the call's first 1.5 s (the calls' words take 1-1.7 s)

# The 1st Latifa's second phrasing ("لطیفہ قلب") is not scored: on all 13
# recorded 1st Latifa and return calls "پہلا لطیفہ" scores higher (it wins on
# 2 of 63 other Latifa calls), so it only costs a phrase per check
# (measured again by every fit: results "skip_check").
SKIP = ("latifa-1q",)

# The P(call) feature sets tried (the early check has no post_db: the sound
# 3-5 s after the burst is not there yet). "best_u": the candidates' best
# score in units of that stage's own calls' scores (mean, sd); "top_u",
# "top_p": the most likely candidate's; "best_z", "lme_z": the identity
# logits (their per-stage biases are made for identity, not for call-ness).
SOUND = ["peak", "over", "voiced", "dur", "bg", "pre_zero", "pre_db", "clip_zero", "post_db"]
FEATURE_SETS = {
    "sound": SOUND,
    "sound+z": SOUND + ["music", "best_raw", "best_raw_music", "best_z", "lme_z"],
    "sound+z+allah": SOUND + ["music", "allah", "best_raw", "best_raw_music", "best_z", "lme_z"],
    "sound+u": SOUND + ["music", "best_raw", "best_raw_music", "best_u"],
    "sound+u+top": SOUND + ["music", "best_raw", "best_raw_music", "best_u", "top_u", "top_p"],
    "sound+u+quiet": SOUND + ["quiet_before", "music", "best_raw", "best_raw_music", "best_u"],
    "sound+u+top+quiet": SOUND + ["quiet_before", "music", "best_raw", "best_raw_music", "best_u", "top_u", "top_p"],
    "sound-overc+u+top": [f if f != "over" else "over_c" for f in SOUND] + ["music", "best_raw", "best_raw_music", "best_u", "top_u", "top_p"],
    "sound+u+allah": SOUND + ["music", "allah", "best_raw", "best_raw_music", "best_u"],
}
IDENTITY_GRID = [("Tb", 0.0, lb) for lb in (0.3, 1.0, 3.0)] + [("full", la, lb) for la in (3.0, 10.0) for lb in (0.3, 1.0, 3.0)] \
    + [("T", 0.0, 0.0), ("raw", 0.0, 0.0)]
PCALL_LAMBDAS = (0.3, 1.0, 3.0, 10.0)
LOG_LOSS_TOL = 0.005  # held-out log losses this close are a tie (the cheaper check wins)
SD_FLOOR = 0.25  # the spread of a stage's own call scores, at least this


def needs_allah(features: list[str]) -> bool:
    """Whether a P(call) feature set needs "اللہ اللہ" scored."""
    return any(f in ("allah", "best_raw_allah") for f in features)


# MARK: - Truth

def called_timeline(key: str) -> list[tuple[float, str]]:
    """(time, stage) of every called stage of the truth (the 1st Latifa's
    call inside the opening included), plus the stage a recording starts in."""
    rows = [(t, s) for t, s, _ in C.truth_calls(key) if s in CALLED]
    if key in C.START_STAGE:
        rows.append((0.0, C.START_STAGE[key]))
    return sorted(rows)


def stage_at(timeline: list, t: float) -> str | None:
    """The called stage under way at t (None before the 1st Latifa)."""
    cur = None
    for t0, stage in timeline:
        if t0 <= t:
            cur = stage
        else:
            break
    return cur


def shajra_end(key: str) -> float:
    """When the Shajra ends (research/common.TIMELINES): after it no stage is left to give."""
    timeline = C.TIMELINES.get(key, [])
    for i, (t0, kind) in enumerate(timeline):
        if kind == "shajra":
            return timeline[i + 1][0] if i + 1 < len(timeline) else 1e9
    return 1e9


def context(cur: str | None, behind: int = 0, width: int = 4) -> list[str]:
    """The candidates of a decoder that believes `cur` is under way (`behind`:
    it missed that many calls, so it believes a stage that far back): that
    stage and the next ones, `width` in all; before the Zikr the first four."""
    i = CALLED.index(cur) if cur in CALLED else 0
    i = max(0, i - behind)
    return CALLED[i:i + width]


def call_contexts(stage: str) -> dict[str, list[str]]:
    """The candidate sets a call of `stage` is judged in."""
    j = CALLED.index(stage)
    before = CALLED[j - 1] if j >= 1 else None
    return {
        "right": context(before),                                  # the stage before it, it and the next two
        "missed1": context(CALLED[j - 2] if j >= 2 else None),     # one call missed: the decoder two back
        "missed2": context(CALLED[j - 3] if j >= 3 else None),     # two missed: three back (it is the last candidate)
        "own+2": CALLED[j:j + 3],                                  # own + next two (Phase A's "in context")
        "all": list(CALLED),                                       # all 15 (a join with no idea where it is)
    }


# MARK: - Scores

class ScoreBank:
    """Every Whisper-small closed-set score made so far (17 phrases, PHRASES
    order), by (recording, burst time, seconds after the burst)."""

    def __init__(self) -> None:
        self.table: dict[tuple[str, float, float], np.ndarray] = {}
        ev = json.load(open(DATA / "bursts" / "events.json", encoding="utf-8"))
        for key in SESSIONS:
            rows = [r for r in ev if r["key"] == key]
            w = np.load(DATA / "bursts" / f"whisper_{key}.npz")
            assert len(rows) == len(w["t"])
            for r, t, s in zip(rows, w["t"], w["scores"]):
                assert abs(float(t) - r["t"]) < 0.01
                self.table[(key, round(r["t"], 1), E.CLIP_AFTER)] = s.astype(np.float64)
        c = np.load(DATA / "bursts" / "whisper_cliplen.npz")
        for key, t, after, s in zip(c["key"], c["t"], c["after"], c["scores"]):
            self.table[(str(key), round(float(t), 1), float(after))] = s.astype(np.float64)
        for path in sorted(EV_DIR.glob("scores_*.npz")):
            name = path.stem[len("scores_"):]
            d = np.load(path)
            for t, after, s in zip(d["t"], d["after"], d["scores"]):
                self.table.setdefault((name, round(float(t), 1), float(after)), s.astype(np.float64))

    def get(self, name: str, t: float, after: float) -> dict | None:
        s = self.table.get((name, round(t, 1), float(after)))
        return None if s is None else {k: float(v) for k, v in zip(PK, s)}


def load_wav(path: Path) -> np.ndarray:
    with wave.open(str(path), "rb") as w:
        assert w.getframerate() == 16000 and w.getnchannels() == 1 and w.getsampwidth() == 2
        return np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16)


def wav_path(name: str) -> Path:
    if name in C.RECORDINGS and name in SESSIONS:
        return C.REC_DIR / C.RECORDINGS[name]
    for folder in BAYAN_DIRS:
        if (folder / BAYANS[name]).exists():
            return folder / BAYANS[name]
    raise FileNotFoundError(BAYANS[name])


def clip_at(x: np.ndarray, t: float, after: float) -> np.ndarray:
    """The clip [t - CLIP_BEFORE, t + after] in whole 100 ms frames (CallEvidence's own clip)."""
    a = int(round(t * 10)) - int(round(E.CLIP_BEFORE * 10))
    b = int(round(t * 10)) + int(round(after * 10))
    return x[max(0, a) * 1600:max(0, b) * 1600]


def frame_levels(x: np.ndarray) -> np.ndarray:
    """stages.level_db of every 100 ms frame, one frame at a time (the live arithmetic)."""
    n = len(x) // 1600
    return np.array([level_db(x[i * 1600:(i + 1) * 1600]) for i in range(n)], dtype=np.float64)


def score_clips(name: str, x: np.ndarray, jobs: list[tuple[float, float]], threads: int, scorer=None) -> None:
    """Scores (all 17 phrases) of the clips (t, after) of recording `name`, added to evidence/scores_<name>.npz."""
    if not jobs:
        return
    EV_DIR.mkdir(parents=True, exist_ok=True)
    path = EV_DIR / f"scores_{name}.npz"
    old = dict(np.load(path)) if path.exists() else dict(t=np.zeros(0), after=np.zeros(0), scores=np.zeros((0, 17)))
    scorer = scorer or E.WhisperScorer("small", threads=threads, local_files_only=True)
    ts, afters, rows = list(old["t"]), list(old["after"]), list(old["scores"])
    wall = time.time()
    for i, (t, after) in enumerate(jobs):
        s = scorer(clip_at(x, t, after), PK)
        ts.append(t); afters.append(after); rows.append([s[k] for k in PK])
        if (i + 1) % 50 == 0:
            print(f"  {name}: {i + 1}/{len(jobs)} clips scored ({time.time() - wall:.0f} s)", flush=True)
            np.savez_compressed(path, t=np.array(ts), after=np.array(afters), scores=np.array(rows, dtype=np.float32))
    np.savez_compressed(path, t=np.array(ts), after=np.array(afters), scores=np.array(rows, dtype=np.float32))
    print(f"  {name}: {len(jobs)} clips scored in {time.time() - wall:.0f} s -> {path.name}", flush=True)


# MARK: - The burst table

NO_PARAMS = {"calibration": {"a": {}, "b": {}},
             "p_call": {"features": [], "mean": [], "scale": [], "w": [], "w0": 0.0, "prior": 0.5}}


def replay_levels(db: np.ndarray) -> tuple[list[dict], list[dict]]:
    """Every check CallEvidence hands out for these levels (no audio), and every burst it told."""
    ce = E.CallEvidence({"final": NO_PARAMS, "early": NO_PARAMS})
    ce.told = []  # keep them all (a list, not the live 200)
    ready = []
    for i, v in enumerate(db):
        ready += ce.push(round(i * 0.1, 1), None, float(v))
    return ready, ce.told


def session_rows(key: str, ev: list[dict], bank: ScoreBank | None) -> list[dict]:
    """One row per gated burst of a labelled session: its checks' sound features,
    scores, label and the truth's stage under way."""
    db = np.load(DATA / "frames" / f"{key}.npz")["db"].astype(np.float64)
    ready, told = replay_levels(db)
    live = [r for r in ev if r["key"] == key and "live" in r["sources"]]
    by_t = {round(r["t"], 1): r for r in live}
    assert [round(b["t"], 1) for b in told] == [round(r["t"], 1) for r in live], f"{key}: bursts differ from events.json"
    gated = {round(b["t"], 1) for b in told if b["gated"]}
    # Each truth call's evidence, per check: the first burst through the gate
    # whose clip covers the call's start (the live check sees it first);
    # failing that, the first burst through the gate about the call.
    about: dict[tuple, list[dict]] = {}
    for r in live:
        if r["call_stage"]:
            about.setdefault((r["call_t"], r["call_stage"]), []).append(r)
    positive: dict[str, dict[float, tuple]] = {"final": {}, "early": {}}
    for call, rows in about.items():
        through = sorted((r for r in rows if round(r["t"], 1) in gated), key=lambda r: r["t"])
        if not through:
            print(f"  WARNING {key}: the call {call} has no gated burst")
            continue
        for check, after in CHECKS.items():
            covers = [r for r in through if r["t"] - E.CLIP_BEFORE <= call[0] + 0.5 and r["t"] + after >= call[0] + CALL_WORDS]
            pick = covers[0] if covers else through[0]
            positive[check][round(pick["t"], 1)] = call
    timeline = called_timeline(key)
    end = shajra_end(key)
    rows = []
    checks: dict[float, dict] = {}
    for item in ready:
        checks.setdefault(round(item["t"], 1), {})["early" if item["early"] else "final"] = item
    for t, both in sorted(checks.items()):
        r = by_t[t]
        labels = {}
        for check in CHECKS:
            call = positive[check].get(t)
            labels[check] = (-1 if (key, call[1]) in INAUDIBLE else 1) if call is not None else (-1 if r["call_stage"] else 0)
        call_t = r["call_t"] if r["call_stage"] else None
        call_stage = r["call_stage"]
        # the stage under way: for a call's evidence (and a burst just before
        # it), the one before the call; after the call, the call's own
        evidence_of_call = any(t in positive[check] for check in CHECKS)
        ref = call_t - 0.05 if call_t is not None and (evidence_of_call or t <= call_t + 0.8) else t + 0.05
        row = dict(key=key, t=t, label=labels["final"], labels=labels, call_stage=call_stage, call_t=call_t,
                   inaudible=(key, call_stage) in INAUDIBLE, kind=r.get("type", ""), stage_now=r.get("stage_now", ""),
                   cur=stage_at(timeline, ref), after_zikr=t >= end, primary_v2=bool(r["primary"]),
                   sound={name: both[name]["sound"] for name in both}, at={name: both[name]["at"] for name in both})
        if bank is not None:
            row["scores"] = {name: bank.get(key, t, after) for name, after in CHECKS.items()}
        rows.append(row)
    return rows


def bayan_rows(name: str, bank: ScoreBank | None, x: np.ndarray | None = None) -> list[dict]:
    """One row per gated burst of a Bayan-only recording (every one a non-call)."""
    x = load_wav(wav_path(name)) if x is None else x
    ready, told = replay_levels(frame_levels(x))
    checks: dict[float, dict] = {}
    for item in ready:
        checks.setdefault(round(item["t"], 1), {})["early" if item["early"] else "final"] = item
    rows = []
    for t, both in sorted(checks.items()):
        row = dict(key=name, t=t, label=0, labels={"final": 0, "early": 0}, call_stage="", call_t=None, inaudible=False, kind="bayan", stage_now="bayan",
                   cur=None, after_zikr=False, primary_v2=False, sound={k: both[k]["sound"] for k in both},
                   at={k: both[k]["at"] for k in both})
        if bank is not None:
            row["scores"] = {k: bank.get(name, t, after) for k, after in CHECKS.items()}
        rows.append(row)
    return rows


def missing_scores(threads: int) -> None:
    """Scores every clip a fit or a replay needs and no file holds yet."""
    bank = ScoreBank()
    ev = json.load(open(DATA / "bursts" / "events.json", encoding="utf-8"))
    scorer = None
    for key in SESSIONS:
        rows = session_rows(key, ev, None)
        jobs = [(r["t"], after) for r in rows for name, after in CHECKS.items() if bank.get(key, r["t"], after) is None]
        if jobs:
            print(f"{key}: {len(jobs)} clips to score", flush=True)
            scorer = scorer or E.WhisperScorer("small", threads=threads, local_files_only=True)
            score_clips(key, load_wav(wav_path(key)), jobs, threads, scorer)
    for name in BAYANS:
        try:
            x = load_wav(wav_path(name))
        except FileNotFoundError:
            print(f"{name}: recording not found, skipped")
            continue
        rows = bayan_rows(name, None, x)
        jobs = [(r["t"], after) for r in rows for k, after in CHECKS.items() if bank.get(name, r["t"], after) is None]
        print(f"{name}: {len(rows)} gated bursts, {len(jobs)} clips to score", flush=True)
        if jobs:
            scorer = scorer or E.WhisperScorer("small", threads=threads, local_files_only=True)
            score_clips(name, x, jobs, threads, scorer)


def all_rows(bank: ScoreBank) -> list[dict]:
    ev = json.load(open(DATA / "bursts" / "events.json", encoding="utf-8"))
    rows = []
    for key in SESSIONS:
        rows += session_rows(key, ev, bank)
    return rows


# MARK: - Identity: per-stage affine calibration, softmax over the candidates

CLS = E.CLASSES
NC = len(CLS)


def class_raw(scores: dict, skip=SKIP) -> np.ndarray:
    """The raw score of each identity class: the best of its scored phrases."""
    return np.array([max(scores[pid] for pid in E.stage_phrases(c, skip)) for c in CLS])


def design(raw: np.ndarray, classes: list[int], variant: str) -> np.ndarray:
    """Rows = the context's classes, columns = parameters: alpha (shared slope),
    delta_c (the class's own slope, "full" only), b_c (the class's bias)."""
    k = len(classes)
    cols = 1 + (NC if variant == "full" else 0) + (NC if variant in ("full", "Tb") else 0)
    X = np.zeros((k, cols))
    for row, c in enumerate(classes):
        X[row, 0] = raw[c]
        if variant == "full":
            X[row, 1 + c] = raw[c]
            X[row, 1 + NC + c] = 1.0
        elif variant == "Tb":
            X[row, 1 + c] = 1.0
    return X


def unpack(theta: np.ndarray, variant: str) -> tuple[dict, dict]:
    a = {c: float(theta[0]) for c in CLS}
    b = {c: 0.0 for c in CLS}
    if variant == "full":
        for i, c in enumerate(CLS):
            a[c] = float(theta[0] + theta[1 + i])
            b[c] = float(theta[1 + NC + i])
    elif variant == "Tb":
        for i, c in enumerate(CLS):
            b[c] = float(theta[1 + i])
    return a, b


def context_classes(cands: list[str]) -> list[int]:
    return list(dict.fromkeys(CLS.index(E.stage_class(s)) for s in cands))


def fit_identity(samples: list[tuple[np.ndarray, str]], variant: str, lam_a: float, lam_b: float) -> tuple[dict, dict]:
    """samples: (class raw scores, the call's stage). Maximum conditional
    likelihood over every training context of every call; Newton."""
    if variant == "raw":
        return {c: 1.0 for c in CLS}, {c: 0.0 for c in CLS}
    items = []
    for raw, stage in samples:
        y = CLS.index(E.stage_class(stage))
        for cands in call_contexts(stage).values():
            classes = context_classes(cands)
            if len(classes) < 2:
                continue
            items.append((design(raw, classes, variant), classes.index(y)))
    P = items[0][0].shape[1]
    pen = np.zeros(P)
    if variant == "full":
        pen[1:1 + NC] = lam_a
        pen[1 + NC:] = lam_b
    elif variant == "Tb":
        pen[1:] = lam_b
    theta = np.zeros(P)
    theta[0] = 1.0
    n = len(samples)
    for _ in range(100):
        g = pen * theta * n / 100.0
        H = np.diag(pen * n / 100.0 + 1e-9)
        for X, yi in items:
            z = X @ theta
            z -= z.max()
            p = np.exp(z)
            p /= p.sum()
            p_y = p.copy()
            p_y[yi] -= 1.0
            g += X.T @ p_y
            H += X.T @ (np.diag(p) - np.outer(p, p)) @ X
        step = np.linalg.solve(H, g)
        theta -= step
        if np.max(np.abs(step)) < 1e-7:
            break
    return unpack(theta, variant)


def identity_probs(raw: np.ndarray, cands: list[str], cal: dict) -> dict[str, float]:
    a, b = cal["a"], cal["b"]
    z = {s: a[E.stage_class(s)] * raw[CLS.index(E.stage_class(s))] + b[E.stage_class(s)] for s in cands}
    top = max(z.values())
    e = {s: math.exp(v - top) for s, v in z.items()}
    total = sum(e.values())
    return {s: v / total for s, v in e.items()}


def identity_report(samples: list[tuple[np.ndarray, str, str]], cal: dict[str, dict]) -> dict:
    """Accuracy and log loss per context, per stage; `cal`: held-out session -> its calibration."""
    out = {}
    for ctx_name in ("right", "missed1", "missed2", "own+2", "all"):
        ok = total = 0
        loss = 0.0
        per_stage: dict[str, list[int]] = {}
        errors = []
        conf = []
        for raw, stage, key in samples:
            cands = call_contexts(stage)[ctx_name]
            probs = identity_probs(raw, cands, cal[key])
            # the return and the 1st Latifa share their words: in the full set they are one class
            truth = [s for s in cands if E.stage_class(s) == E.stage_class(stage)]
            p_true = sum(probs[s] for s in truth) if ctx_name == "all" else probs.get(stage, 0.0)
            best = max(probs, key=probs.get)
            right = best in truth if ctx_name == "all" else best == stage
            ok += right
            total += 1
            loss -= math.log(max(p_true, 1e-12))
            per_stage.setdefault(stage, [0, 0])
            per_stage[stage][0] += right
            per_stage[stage][1] += 1
            conf.append((probs[best], right))
            if not right:
                errors.append([key, stage, best, round(probs[best], 2), round(p_true, 2)])
        conf = np.array(conf)
        bins = []
        for lo, hi in ((0.0, 0.5), (0.5, 0.7), (0.7, 0.9), (0.9, 0.99), (0.99, 1.01)):
            m = (conf[:, 0] >= lo) & (conf[:, 0] < hi)
            if m.any():
                bins.append(dict(conf=f"{lo:.2f}-{min(hi, 1):.2f}", n=int(m.sum()), mean_conf=round(float(conf[m, 0].mean()), 3),
                                 accuracy=round(float(conf[m, 1].mean()), 3)))
        out[ctx_name] = dict(accuracy=round(ok / total, 4), right=ok, n=total, log_loss=round(loss / total, 4),
                             per_stage={s: f"{v[0]}/{v[1]}" for s, v in per_stage.items()}, reliability=bins, errors=errors)
    return out


# MARK: - P(call): logistic regression

def fit_logistic(X: np.ndarray, y: np.ndarray, lam: float) -> tuple[np.ndarray, float]:
    """L2-penalised logistic regression by Newton (X standardised; no penalty on the intercept)."""
    n, d = X.shape
    Xb = np.hstack([X, np.ones((n, 1))])
    theta = np.zeros(d + 1)
    R = np.eye(d + 1) * lam
    R[-1, -1] = 0.0
    for _ in range(100):
        z = Xb @ theta
        p = 1.0 / (1.0 + np.exp(-np.clip(z, -40, 40)))
        g = Xb.T @ (p - y) + R @ theta
        H = Xb.T @ (Xb * (p * (1 - p))[:, None]) + R + np.eye(d + 1) * 1e-9
        step = np.linalg.solve(H, g)
        theta -= step
        if np.max(np.abs(step)) < 1e-8:
            break
    return theta[:-1], float(theta[-1])


def check_features(row: dict, check: str, cands: list[str], cal: dict) -> dict:
    """Every P(call) feature of one check, computed by evidence.CheckModel itself."""
    model = E.CheckModel({"calibration": cal, "p_call": NO_PARAMS["p_call"]}, SKIP)
    scores = row["scores"][check]
    z = model.z(scores, cands)
    return model.features(row["sound"][check], scores, z, cands)


def auc(y: np.ndarray, s: np.ndarray) -> float:
    pos, neg = s[y == 1], s[y == 0]
    if not len(pos) or not len(neg):
        return float("nan")
    ranks = np.argsort(np.argsort(np.concatenate([pos, neg]), kind="mergesort"), kind="mergesort") + 1
    return float((ranks[:len(pos)].sum() - len(pos) * (len(pos) + 1) / 2) / (len(pos) * len(neg)))


def pcall_report(y: np.ndarray, p: np.ndarray) -> dict:
    eps = 1e-12
    out = dict(n_calls=int((y == 1).sum()), n_noncalls=int((y == 0).sum()), auc=round(auc(y, p), 4),
               log_loss=round(float(-np.mean(y * np.log(p + eps) + (1 - y) * np.log(1 - p + eps))), 4),
               brier=round(float(np.mean((p - y) ** 2)), 4))
    table = []
    for th in (0.1, 0.3, 0.5, 0.7, 0.9, 0.95):
        tp = int(((p >= th) & (y == 1)).sum()); fp = int(((p >= th) & (y == 0)).sum()); fn = int(((p < th) & (y == 1)).sum())
        table.append(dict(threshold=th, tp=tp, fp=fp, fn=fn, precision=round(tp / max(tp + fp, 1), 3), recall=round(tp / max(tp + fn, 1), 3)))
    out["table"] = table
    order = np.argsort(-p)
    tp = np.cumsum(y[order] == 1); fp = np.cumsum(y[order] == 0)
    prec = tp / np.arange(1, len(p) + 1); rec = tp / max((y == 1).sum(), 1)
    for level in (0.9, 0.95, 0.99, 1.0):
        ok = np.where(prec >= level)[0]
        out[f"recall_at_precision_{level}"] = round(float(rec[ok].max()), 3) if len(ok) else 0.0
    bins, ece = [], 0.0
    edges = np.linspace(0, 1, 11)
    for lo, hi in zip(edges[:-1], edges[1:]):
        m = (p >= lo) & (p < hi if hi < 1 else p <= hi)
        if m.any():
            bins.append(dict(p=f"{lo:.1f}-{hi:.1f}", n=int(m.sum()), mean_p=round(float(p[m].mean()), 3), observed=round(float(y[m].mean()), 3)))
            ece += m.sum() / len(p) * abs(float(p[m].mean()) - float(y[m].mean()))
    out["reliability"] = bins
    out["ece"] = round(ece, 4)
    return out


# MARK: - Fitting a parameter set

def train_rows(rows: list[dict], check: str) -> list[dict]:
    """The rows P(call) is fitted on: calls and non-calls up to the Shajra's end."""
    return [r for r in rows if r["labels"][check] in (0, 1) and not r["after_zikr"] and r["key"] in SESSIONS]


def identity_samples(rows: list[dict], check: str) -> list[tuple[np.ndarray, str, str]]:
    return [(class_raw(r["scores"][check]), r["call_stage"], r["key"]) for r in rows
            if r["labels"][check] == 1 and r["call_stage"] in CALLED and r["scores"][check] is not None]


def fit_calibration(samples: list[tuple[np.ndarray, str]], choice: tuple) -> dict:
    """The identity calibration (a, b) and each stage phrase's score on its own calls (mu, sd)."""
    a, b = fit_identity(samples, *choice)
    mu, sd = {}, {}
    for i, c in enumerate(CLS):
        own = [raw[i] for raw, stage in samples if E.stage_class(stage) == c]
        mu[c] = float(np.mean(own)) if own else -2.3
        sd[c] = max(SD_FLOOR, float(np.std(own))) if len(own) >= 3 else 0.6
    return dict(a=a, b=b, mu=mu, sd=sd)


def fit_check(rows: list[dict], check: str, identity_choice: tuple, features: list[str], lam: float) -> dict:
    """One check's parameters fitted on `rows` (the training sessions)."""
    samples = [(raw, stage) for raw, stage, _ in identity_samples(rows, check)]
    cal = fit_calibration(samples, identity_choice)
    data = train_rows(rows, check)
    names = [f for f in features if not (check == "early" and f == "post_db")]
    X = np.array([[check_features(r, check, context(r["cur"]), cal)[f] for f in names] for r in data])
    y = np.array([r["labels"][check] for r in data], dtype=np.float64)
    mean, scale = X.mean(0), X.std(0) + 1e-6
    w, w0 = fit_logistic((X - mean) / scale, y, lam)
    variant, lam_a, lam_b = identity_choice
    return dict(clip_after=CHECKS[check],
                calibration=dict(a={c: round(cal["a"][c], 6) for c in CLS}, b={c: round(cal["b"][c], 6) for c in CLS},
                                 mu={c: round(cal["mu"][c], 6) for c in CLS}, sd={c: round(cal["sd"][c], 6) for c in CLS},
                                 variant=variant, lambda_a=lam_a, lambda_b=lam_b, n_calls=len(samples)),
                p_call=dict(features=names, mean=[round(float(v), 6) for v in mean], scale=[round(float(v), 6) for v in scale],
                            w=[round(float(v), 6) for v in w], w0=round(w0, 6), prior=round(float(y.mean()), 6), **{"lambda": lam},
                            n_calls=int(y.sum()), n_noncalls=int((y == 0).sum())))


def loso_calibration(rows: list[dict], check: str, choice: tuple) -> dict[str, dict]:
    cal = {}
    for key in SESSIONS:
        train = [(raw, stage) for raw, stage, k in identity_samples(rows, check) if k != key]
        cal[key] = fit_calibration(train, choice)
    return cal


def loso_features(rows: list[dict], check: str, cal: dict) -> dict[str, list[dict]]:
    """For each held-out session, every row's P(call) features computed with
    the calibration fitted without that session."""
    out = {}
    for key in SESSIONS:
        out[key] = [check_features(r, check, context(r["cur"]), cal[key]) if r["scores"][check] is not None else None
                    for r in rows]
    return out


def loso_pcall(rows: list[dict], check: str, feats: dict, features: list[str], lam: float) -> np.ndarray:
    """Held-out P(call) of every row (each session's from a model fitted on the others)."""
    names = [f for f in features if not (check == "early" and f == "post_db")]
    fit = np.array([r["labels"][check] in (0, 1) and not r["after_zikr"] for r in rows])
    y = np.array([r["labels"][check] for r in rows], dtype=np.float64)
    keys = np.array([r["key"] for r in rows])
    out = np.full(len(rows), np.nan)
    for key in SESSIONS:
        X = np.array([[f[name] for name in names] if f is not None else [np.nan] * len(names) for f in feats[key]])
        train = fit & (keys != key)
        assert not np.isnan(X[train]).any(), "a training burst has no scores"
        mean, scale = X[train].mean(0), X[train].std(0) + 1e-6
        w, w0 = fit_logistic((X[train] - mean) / scale, y[train], lam)
        test = (keys == key) & ~np.isnan(X).any(1)
        out[test] = 1.0 / (1.0 + np.exp(-np.clip(w0 + ((X[test] - mean) / scale) @ w, -40, 40)))
    return out


def skip_check(rows: list[dict]) -> dict:
    """Why the 1st Latifa's second phrasing is not scored: which of its two
    phrases is higher on the 1st Latifa's and the return's own calls, and on
    the other Latifas' calls (5 s clips)."""
    calls = [r for r in rows if r["labels"]["final"] == 1]
    own = [r for r in calls if r["call_stage"] in ("latifa-1", "raabta")]
    other = [r for r in calls if r["call_stage"] in [f"latifa-{n}" for n in range(2, 8)]]

    def higher(rs: list[dict]) -> int:
        return int(sum(r["scores"]["final"]["latifa-1q"] > r["scores"]["final"]["latifa-1"] for r in rs))

    return dict(first_latifa_and_return_calls=len(own), latifa_1q_higher_on_them=higher(own),
                other_latifa_calls=len(other), latifa_1q_higher_on_them_too=higher(other))


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--threads", type=int, default=4)
    ap.add_argument("--score-only", action="store_true")
    args = ap.parse_args()
    missing_scores(args.threads)
    if args.score_only:
        return
    bank = ScoreBank()
    rows = all_rows(bank)
    results = dict(made=time.strftime("%Y-%m-%d %H:%M:%S"), sessions=SESSIONS, checks={}, skip=list(SKIP),
                   skip_check=skip_check(rows))
    print("skip check:", results["skip_check"])
    results["bursts"] = {}
    for check in CHECKS:
        counts = {lab: sum(r["labels"][check] == lab for r in rows) for lab in (1, 0, -1)}
        results["bursts"][check] = dict(gated=len(rows), calls=counts[1], noncalls=counts[0], secondary_or_inaudible=counts[-1],
                                        fitted_on=len(train_rows(rows, check)), after_the_shajra=sum(r["after_zikr"] for r in rows))
    print(results["bursts"], flush=True)
    chosen = {}
    for check in CHECKS:
        print(f"\n=== {check} check ({CHECKS[check]:.0f} s clip) ===", flush=True)
        res = results["checks"][check] = {}
        # 1. identity: the variant and penalties by held-out log loss over the contexts
        grid = {}
        for choice in IDENTITY_GRID:
            cal = loso_calibration(rows, check, choice)
            rep = identity_report(identity_samples(rows, check), cal)
            score = float(np.mean([rep[c]["log_loss"] for c in ("right", "missed1", "own+2", "all")]))
            grid[choice] = (score, rep, cal)
            print(f"  identity {choice}: mean log loss {score:.4f}; right {rep['right']['accuracy']:.3f} missed1 "
                  f"{rep['missed1']['accuracy']:.3f} missed2 {rep['missed2']['accuracy']:.3f} own+2 {rep['own+2']['accuracy']:.3f} "
                  f"all {rep['all']['accuracy']:.3f}", flush=True)
        best_choice = min((c for c in grid if c[0] != "raw"), key=lambda c: grid[c][0])
        res["identity_grid"] = {f"{c[0]} la={c[1]} lb={c[2]}": dict(mean_log_loss=round(grid[c][0], 4),
                                                                    **{k: v["accuracy"] for k, v in grid[c][1].items()})
                                for c in grid}
        res["identity_choice"] = dict(variant=best_choice[0], lambda_a=best_choice[1], lambda_b=best_choice[2])
        res["identity_loso"] = grid[best_choice][1]
        res["identity_raw"] = grid[("raw", 0.0, 0.0)][1]
        cal = grid[best_choice][2]
        # 2. P(call): the feature set and penalty by held-out log loss
        y_all = np.array([r["labels"][check] for r in rows])
        fit_mask = np.array([r["labels"][check] in (0, 1) and not r["after_zikr"] for r in rows])
        pc_grid = {}
        feats = loso_features(rows, check, cal)
        for set_name, features in FEATURE_SETS.items():
            for lam in PCALL_LAMBDAS:
                p = loso_pcall(rows, check, feats, features, lam)
                m = fit_mask & ~np.isnan(p)
                rep = pcall_report(y_all[m], p[m])
                pc_grid[(set_name, lam)] = (rep["log_loss"], rep, p)
                print(f"  p_call {set_name:24} lam {lam:5}: AUC {rep['auc']:.4f} log loss {rep['log_loss']:.4f} "
                      f"ECE {rep['ece']:.3f} R@P.95 {rep['recall_at_precision_0.95']}", flush=True)
        # The lowest held-out log loss, except that a set needing "اللہ اللہ"
        # scored (one more phrase per check, ~0.15 s at server speed) is
        # taken only when nothing without it comes within LOG_LOSS_TOL.
        best_ll = min(v[0] for v in pc_grid.values())
        cheap = [c for c in pc_grid if pc_grid[c][0] <= best_ll + LOG_LOSS_TOL and not needs_allah(FEATURE_SETS[c[0]])]
        best_pc = min(cheap or pc_grid, key=lambda c: pc_grid[c][0])
        res["p_call_grid"] = {f"{c[0]} lam={c[1]}": dict(log_loss=pc_grid[c][0], auc=pc_grid[c][1]["auc"], ece=pc_grid[c][1]["ece"])
                              for c in pc_grid}
        res["p_call_choice"] = dict(features=best_pc[0], **{"lambda": best_pc[1]})
        p = pc_grid[best_pc][2]
        m = fit_mask & ~np.isnan(p)
        res["p_call_loso"] = pc_grid[best_pc][1]
        per = {}
        for key in SESSIONS:
            mk = m & np.array([r["key"] == key for r in rows])
            rep = pcall_report(y_all[mk], p[mk])
            per[key] = dict(calls=rep["n_calls"], noncalls=rep["n_noncalls"], auc=rep["auc"], log_loss=rep["log_loss"],
                            missed_at_0_5=[[rows[i]["call_stage"], rows[i]["t"], round(float(p[i]), 2)] for i in np.where(mk & (y_all == 1) & (p < 0.5))[0]],
                            false_at_0_5=[[rows[i]["t"], rows[i]["kind"], rows[i]["cur"], round(float(p[i]), 2)] for i in np.where(mk & (y_all == 0) & (p >= 0.5))[0]])
        res["p_call_per_session"] = per
        sec = [i for i, r in enumerate(rows) if r["labels"][check] == -1 and not np.isnan(p[i])]
        res["secondary_bursts"] = dict(n=len(sec), p_call_median=round(float(np.median(p[sec])), 3) if sec else None,
                                       share_over_0_5=round(float(np.mean(p[sec] >= 0.5)), 3) if sec else None)
        chosen[check] = (best_choice, FEATURE_SETS[best_pc[0]], best_pc[1])
        np.save(EV_DIR / f"loso_p_call_{check}.npy", p)
    # 3. write the parameters: all sessions, and one per held-out session
    noise = ["x-allah", "x-music"] if any(needs_allah(chosen[check][1]) for check in CHECKS) else ["x-music"]
    results["noise_phrases"] = noise
    PARAMS_DIR.mkdir(parents=True, exist_ok=True)
    made = time.strftime("%Y-%m-%d %H:%M:%S")
    for held in [None] + SESSIONS:
        train = [r for r in rows if r["key"] != held]
        params = dict(kind="evidence", version=1, made=made, fitted_on=[k for k in SESSIONS if k != held], held_out=held,
                      skip_phrases=list(SKIP), noise_phrases=noise,
                      note=("CallEvidence parameters (follower/evidence.py), fitted by follower/fit_evidence.py; "
                            "'final' = the 5 s check, 'early' = the 3 s check. z = a[stage] * score + b[stage] "
                            "(the return uses latifa-1's; score = the best of the stage's phrases not in skip_phrases); "
                            "p_call = logistic(w0 + ((x - mean) / scale) . w); mu/sd = each stage phrase's score on "
                            "that stage's own calls (the 'best_u' feature)."),
                      final=fit_check(train, "final", *chosen["final"]), early=fit_check(train, "early", *chosen["early"]))
        name = "evidence-all.json" if held is None else f"evidence-loso-{held}.json"
        with open(PARAMS_DIR / name, "w", encoding="utf-8") as f:
            json.dump(params, f, indent=1)
    print(f"\nparams written to {PARAMS_DIR}")
    C.jdump(results, RESULTS)
    print(f"results -> {RESULTS}")


if __name__ == "__main__":
    main()
