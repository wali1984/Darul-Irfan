"""The decoder (follower/decoder.py) on the real event streams: every session's
live bursts (follower-data/bursts: events.json + whisper_<key>.npz 5-s scores
+ whisper_cliplen.npz 3-s scores), the Bayans' bursts (decoder_bayans.py),
the room's digital-zero spans (frames/<key>.npz), and an opening detector
simulated from the truth - graded with the bench's own rules
(tests/bench_follower.py: grade_events, follow, join_metrics, dropouts).

The per-burst evidence (--evidence):
  standin       made the simplest honest way from the raw scores, independent of
                the other modules (StandInEvidence): for the stages the decoder asks
                for (Decoder.candidates when the clip is ready), a per-class bias +
                temperature softmax (the identity log-likelihoods) and a logistic
                P(call) from the closed-set lead over the noise phrases and the
                burst's loudness - fitted on the OTHER sessions only (leave-one-
                session-out), separately for the 5-s (final) and 3-s (early) clips.
  callevidence  follower/evidence.py's CallEvidence: its own burst finder and gate
                over the 100 ms levels, its fitted LOSO params (params/evidence-
                loso-<key>.json), scoring replaced by the cached scores of the same
                clips (bursts/whisper_<key>.npz, whisper_cliplen.npz, and t14's
                3-s clips from decoder_t14_early.py).

    python replay_decoder.py                     # LOSO params, every session, all variants, the report
    python replay_decoder.py --keys t14,d14 --variants plain
    python replay_decoder.py --params all        # the params fitted on every session (not honest: a check)

Decision time of a burst's evidence: burst start + 3.0 s + --check-early
(early) and + 5.0 s + --check-final (final); the platform shows it --ack s
later (the bench's threaded mode: 1 s). Research only: laptop, recordings.
"""
from __future__ import annotations

import argparse
import heapq
import json
import math
import sys
import time
import zlib
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
FOLLOWER = HERE.parent
TESTS = FOLLOWER.parent / "tests"
for _p in (str(FOLLOWER), str(HERE), str(TESTS)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

import common as C                      # noqa: E402 - research paths and truth
import decoder as D                     # noqa: E402 - the decoder under test
import stages as ST                     # noqa: E402
import bench_follower as B              # noqa: E402 - the bench's grading rules
import grade_truth as GT                # noqa: E402

KEYS = ["d10", "d11", "d12", "d13", "d14", "t9", "t10", "t11", "t12", "t13", "t14"]
PK = [k for k, _ in ST.PHRASES]
CLASSES = ST.LATIFAS + ST.MURAQABAT + ["shajra"]          # 14 identities: the return is the 1st Latifa's words
CALLED = list(ST.CALLED)
OUT_DIR = C.OUT_DIR / "decoder"
BAYAN_FILE = OUT_DIR / "bayan_bursts.npz"
# The opening detector, simulated from the truth (opening.py does not exist yet):
# each recitation reported ~2 s after it began (8/8 found 1-4 s after, median 2 s);
# the 1st Latifa at the measured level-rule delay ("the room 15 dB under the
# opening's level for 2 s": +3.2..+8.2 s), and in t11 / t14 (no opening heard,
# the call the first sound) by the call phrase on a 5-s window + scoring.
OPEN_DELAY = 2.0
LEVEL_RULE = {"d10": 3.2, "d11": 3.5, "d12": 5.0, "d13": 3.5, "d14": 3.5, "t10": 6.0, "t12": 7.0, "t13": 8.2}
CALL_PHRASE_DELAY = 6.5


def cls_of(stage: str) -> str:
    return "latifa-1" if stage == ST.RETURN else stage


def class_scores(s17: np.ndarray) -> np.ndarray:
    """(…, 17) phrase scores -> (…, 14) identity scores (the 1st Latifa: its best phrase)."""
    col = {k: i for i, k in enumerate(PK)}
    out = [np.maximum(s17[..., col["latifa-1"]], s17[..., col["latifa-1q"]]) if c == "latifa-1" else s17[..., col[c]]
           for c in CLASSES]
    return np.stack(out, axis=-1)


# MARK: - the streams

_EVENTS = None


def events_json() -> list:
    global _EVENTS
    if _EVENTS is None:
        _EVENTS = json.load(open(C.OUT_DIR / "bursts" / "events.json", encoding="utf-8"))
    return _EVENTS


_EARLY = None


def early_files() -> list:
    """The 3-s clip scores: bursts/whisper_cliplen.npz (d10-t13) and
    decoder/cliplen_t14.npz (decoder_t14_early.py: t14, labelled later)."""
    global _EARLY
    if _EARLY is None:
        paths = [C.OUT_DIR / "bursts" / "whisper_cliplen.npz", OUT_DIR / "cliplen_t14.npz"]
        _EARLY = [dict(np.load(path)) for path in paths if path.exists()]
    return _EARLY


def previous_stage(stage: str) -> str:
    i = CALLED.index(stage)
    return CALLED[i - 1] if i > 0 else D.OPEN


def session_rows(key: str) -> list[dict]:
    """The live bursts of a session: gate, 5-s and 3-s scores, loudness, labels."""
    rows_all = [r for r in events_json() if r["key"] == key]
    w = np.load(C.OUT_DIR / "bursts" / f"whisper_{key}.npz")
    assert len(w["t"]) == len(rows_all)
    short = {}
    for cl in early_files():
        short.update({round(float(cl["t"][i]), 1): cl["scores"][i] for i in range(len(cl["t"]))
                      if cl["key"][i] == key and abs(float(cl["after"][i]) - 3.0) < 1e-6})
    rows = []
    for i, r in enumerate(rows_all):
        if "live" not in r["sources"]:
            continue
        label = 1 if r["primary"] else (-1 if r["call_stage"] else 0)
        if r["primary"] and r["call_stage"] in CALLED:
            context = previous_stage(r["call_stage"])
        elif r["stage_now"] in CALLED:
            context = r["stage_now"]
        elif r["stage_now"] in ST.OPENING:
            context = D.OPEN
        else:
            context = D.BEFORE
        rows.append(dict(key=key, t=float(r["t"]), gate=bool(r["gate_static"]), s5=w["scores"][i].astype(float),
                         s3=short.get(round(float(r["t"]), 1)), peak=float(r["peak3"]), over=float(r["over3"]),
                         voiced=float(r["voiced3"]), label=label, call_stage=r["call_stage"], context=context,
                         stage_now=r["stage_now"], type=r["type"]))
    return rows


def bayan_rows() -> dict[str, list[dict]]:
    if not BAYAN_FILE.exists():
        return {}
    z = np.load(BAYAN_FILE)
    out: dict = {}
    for i in range(len(z["t"])):
        name = str(z["name"][i])
        out.setdefault(name, {"duration": float(z["duration"][i]), "rows": []})
        if not bool(z["gate"][i]):
            continue
        out[name]["rows"].append(dict(key=name, t=float(z["t"][i]), gate=True, s5=z["scores5"][i].astype(float),
                                      s3=z["scores3"][i].astype(float), peak=float(z["peak"][i]),
                                      over=float(z["peak"][i] - z["bg"][i]), voiced=float(z["voiced"][i]), label=0,
                                      call_stage="", context=D.BEFORE, stage_now="bayan", type="bayan"))
    return out


def zero_spans(key: str, least: float = 1.0) -> list[tuple[float, float]]:
    """Runs of digital-zero 100 ms frames of at least `least` seconds."""
    path = C.OUT_DIR / "frames" / f"{key}.npz"
    if not path.exists():
        return []
    zero = np.load(path)["zero"].astype(bool)
    spans, start = [], None
    for i, z in enumerate(np.append(zero, False)):
        if z and start is None:
            start = i
        elif not z and start is not None:
            if (i - start) / 10 >= least:
                spans.append((start / 10, i / 10))
            start = None
    return spans


# MARK: - the stand-in evidence (until evidence.py)

def fit_logistic(X: np.ndarray, y: np.ndarray, lam: float = 1e-2, iters: int = 3000) -> tuple:
    mu, sd = X.mean(0), X.std(0) + 1e-6
    Z = np.hstack([(X - mu) / sd, np.ones((len(X), 1))])
    w = np.zeros(Z.shape[1])
    m = np.zeros_like(w); v = np.zeros_like(w)
    for it in range(1, iters + 1):
        p = 1 / (1 + np.exp(-Z @ w))
        g = Z.T @ (p - y) / len(y) + lam * np.append(w[:-1], 0)
        m = 0.9 * m + 0.1 * g; v = 0.999 * v + 0.001 * g * g
        w -= 0.05 * (m / (1 - 0.9 ** it)) / (np.sqrt(v / (1 - 0.999 ** it)) + 1e-8)
    return mu, sd, w


def logistic(model: tuple, X: np.ndarray) -> np.ndarray:
    mu, sd, w = model
    Z = np.hstack([(X - mu) / sd, np.ones((len(X), 1))])
    return 1 / (1 + np.exp(-Z @ w))


def context_classes(context: str) -> list[str]:
    """The identities the decoder typically scores for a burst in this context:
    the stage under way (a repeat), the next and the one after."""
    if context in (D.BEFORE, D.OPEN):
        return ["latifa-1", "latifa-2", "latifa-3"]
    i = CALLED.index(context)
    return sorted({cls_of(s) for s in CALLED[i:i + 3]}, key=CLASSES.index)


class StandInEvidence:
    """Per-class bias + temperature (identity) and logistic P(call) (call or
    not), from the raw closed-set scores, fitted on the given sessions."""

    def __init__(self, rows: list[dict], clip: str = "s5") -> None:
        self.clip = clip
        calls = [r for r in rows if r["label"] == 1 and r["gate"] and r[clip] is not None and r["call_stage"] in CALLED]
        self.bias, self.temp = self._fit_identity(calls)
        train = [r for r in rows if r["label"] >= 0 and r["gate"] and r[clip] is not None]
        X = np.array([self.features(r, context_classes(r["context"])) for r in train])
        y = np.array([float(r["label"]) for r in train])
        self.model = fit_logistic(X, y)
        self.prior = float(y.mean())

    def _fit_identity(self, calls: list[dict]) -> tuple[np.ndarray, float]:
        S = class_scores(np.array([r[self.clip] for r in calls]))            # (n, 14)
        y = np.array([CLASSES.index(cls_of(r["call_stage"])) for r in calls])
        # Calibrated over all 14 identities (the decoder compares whichever it
        # asked for): a softmax fitted on the 3 in context alone is far too sure.
        masks = np.ones_like(S, dtype=bool)
        bias = np.zeros(len(CLASSES)); logt = math.log(0.4)
        m = np.zeros(len(CLASSES) + 1); v = np.zeros_like(m)
        for it in range(1, 1501):
            T = math.exp(logt)
            Z = np.where(masks, (S + bias) / T, -np.inf)
            Z = Z - Z.max(1, keepdims=True)
            P = np.where(masks, np.exp(Z), 0.0)
            P /= P.sum(1, keepdims=True)
            Y = np.eye(len(CLASSES))[y]
            G = (P - Y) / T                                                # d(-loglik)/d(bias), per row
            gb = G.sum(0) / len(y) + 0.5 * bias / len(y)                   # ridge: bias ~ N(0, 1)
            # d/dlogT: -sum (P - Y) * (S + b) / T
            gt = float(-((P - Y) * np.where(masks, (S + bias) / T, 0.0)).sum() / len(y))
            g = np.append(gb, gt)
            m = 0.9 * m + 0.1 * g; v = 0.999 * v + 0.001 * g * g
            step = 0.03 * (m / (1 - 0.9 ** it)) / (np.sqrt(v / (1 - 0.999 ** it)) + 1e-8)
            bias -= step[:-1]; logt -= step[-1]
            logt = min(max(logt, math.log(0.05)), math.log(3.0))
        return bias, math.exp(logt)

    def calibrated(self, s17: np.ndarray) -> np.ndarray:
        return class_scores(np.asarray(s17, float)) + self.bias

    def features(self, r: dict, classes: list[str]) -> list[float]:
        s17 = np.asarray(r[self.clip], float)
        z = self.calibrated(s17)
        sel = sorted(z[[CLASSES.index(c) for c in classes]], reverse=True)
        best = sel[0]
        lead = best - sel[1] if len(sel) > 1 else 1.0
        xm, xa = s17[PK.index("x-music")], s17[PK.index("x-allah")]
        return [best, xm, xa, best - xm, best - xa, lead, r["peak"], r["over"], r["voiced"]]

    def evidence(self, r: dict, stages: list[str], early: bool, burst_id) -> dict:
        classes = sorted({cls_of(s) for s in stages}, key=CLASSES.index) or ["latifa-1"]
        z = self.calibrated(r[self.clip])
        p = float(logistic(self.model, np.array([self.features(r, classes)]))[0])
        loglik = {s: float(z[CLASSES.index(cls_of(s))] / self.temp) for s in stages}
        return dict(kind="burst", id=burst_id, t=r["t"], early=early, p_call=p, loglik=loglik, prior=self.prior,
                    peak=r["peak"], over=r["over"], voiced=r["voiced"])


# MARK: - the opening detector, simulated

def opening_events(key: str, mode: str) -> list[dict]:
    if mode == "none":
        return []
    raw = C.load_truth(key)
    out = []
    first_heard = any(ST.OPENING.count(c["stage"].split(" ")[0]) for c in raw["calls"])
    for call in raw["calls"]:
        stage = call["stage"].split(" ")[0]
        t = float(call["t"])
        if stage in ST.OPENING:
            out.append(dict(kind="opening", t=t, at=t + OPEN_DELAY, stage=stage, conf=0.97, why="simulated"))
        elif stage == "latifa-1":
            delay = LEVEL_RULE.get(key, CALL_PHRASE_DELAY) if first_heard else CALL_PHRASE_DELAY
            out.append(dict(kind="opening", t=t, at=t + delay, stage="latifa-1", conf=0.95,
                            why="the opening's voice ended (simulated)" if first_heard else "its call heard (simulated)"))
    return out


# MARK: - one replay

def replay(key: str, rows: list[dict], params: dict, ev5: StandInEvidence, ev3: StandInEvidence | None, *,
           tahajjud: bool, openings: list[dict], zeros: list[tuple] = (), dropouts: list[tuple] = (),
           join_at: float | None = None, start_stage: str | None = None, start_at: float = 0.0,
           check_early: float = 1.2, check_final: float = 1.6, score: str = "candidates", until: float | None = None,
           trace: bool = False, checks: list | None = None, callev=None) -> dict:
    """Feed one session's events to a Decoder in time order; returns what it gave
    ([(t, stage, why)]), the platform's stage over time, the decoder's log.
    `checks` (with `callev`, an evidence.CallEvidence): the burst checks made by
    the real evidence module instead of the stand-in - [(at, early, ready, scores)]."""
    given: list = []
    timeline: list = [(0.0, None)]
    state = {"stage": None, "picked": None, "now": 0.0}

    def on_change(stage, why):
        t = state["now"]
        if stage in ST.ORDER or stage == ST.RETURN:
            last = state["picked"] if state["picked"] and t - state["picked"][1] <= 60 else None
            behind_of = last[0] if last else state["stage"]
            if behind_of and not ST.ahead(stage, behind_of) and not (stage == ST.RETURN and behind_of == "latifa-7"):
                given.append((t, None, f"dropped by the relay: {stage} behind {behind_of} ({why})"))
                return False
            state["picked"] = (stage, t)
        given.append((round(t, 2), stage, why))
        shown = ST.platform_id(stage) if stage in ST.ORDER or stage == ST.RETURN else stage
        if shown != state["stage"]:
            timeline.append((round(t, 2), shown))
        state["stage"] = shown
        return None

    dec = D.Decoder(params, tahajjud, on_change, trace=trace)
    begin = 0.0 if join_at is None else float(join_at)
    end = until if until is not None else max([r["t"] for r in rows] + [o["t"] for o in openings] + [0.0]) + 60.0
    state["now"] = begin
    dec.start(begin, joined_late=join_at is not None)
    queue: list = []
    n = 0

    def push(at, kind, payload):
        nonlocal n
        n += 1
        heapq.heappush(queue, (float(at), n, kind, payload))

    hit = lambda t: any(a < t + 3.0 and b > t - 0.5 for a, b in dropouts)
    if checks is not None:
        for at, early, ready, scores in checks:
            if ready["t"] >= begin and not hit(ready["t"]):
                push(at, "check", (early, ready, scores))
    else:
        for i, r in enumerate(rows):
            if not r["gate"] or r["t"] < begin or hit(r["t"]):
                continue
            if ev3 is not None and r.get("s3") is not None:
                push(r["t"] + 3.0 + check_early, "early", (i, r))
            push(r["t"] + 5.0 + check_final, "final", (i, r))
    for o in openings:
        if o["t"] >= begin:
            push(o["at"], "opening", o)
    if start_stage and start_at > begin:
        push(start_at, "platform", start_stage)
    spans = [(max(a, begin), b, "zero") for a, b in zeros if b > begin]
    spans += [(max(a, begin), b, "loss") for a, b in dropouts if b > begin]
    for a, b, kind in spans:
        t = a + 5.0
        while t < b:
            push(t, "silence", (a, t, kind))
            t += 5.0
        push(b, "silence", (a, b, kind))
    t = begin + 2.0
    while t < end:
        push(t, "tick", None)
        t += 2.0
    seconds = time.perf_counter()
    while queue:
        at, _, kind, payload = heapq.heappop(queue)
        state["now"] = at
        if kind == "tick":
            dec.tick(at)
        elif kind == "silence":
            dec.silence(*payload)
        elif kind == "opening":
            dec.opening(payload)
        elif kind == "platform":
            dec.platform(at, payload)
            shown = ST.platform_id(payload)
            if shown != state["stage"]:
                timeline.append((round(at, 2), shown))
            state["stage"] = shown
        elif kind == "check":
            early, ready, scores = payload
            stages = dec.candidates(at) if score == "candidates" else CALLED
            dec.burst(callev.evaluate(ready, None, stages, early, now=at, scores=scores))
        else:
            i, r = payload
            model = ev3 if kind == "early" else ev5
            stages = dec.candidates(at) if score == "candidates" else CALLED
            ev = model.evidence(r, stages, kind == "early", burst_id=(key, i))
            ev["at"] = at
            dec.burst(ev)
    return dict(key=key, given=given, timeline=timeline, log=list(dec.log), trace=dec.trace,
                seconds=round(time.perf_counter() - seconds, 2), join_at=join_at)


# MARK: - the real evidence module (follower/evidence.py) on the cached scores

def evidence_params(held_out: str | None) -> dict | None:
    path = D.PARAMS_DIR / (f"evidence-loso-{held_out}.json" if held_out else "evidence-all.json")
    return json.load(open(path, encoding="utf-8")) if path.exists() else None


_SCORES: dict = {}


def cached_scores(key: str) -> dict:
    """(round(t, 1), early) -> {phrase id: score} for every live burst of a
    session (5-s clips) and every gated one (3-s clips), or of a Bayan."""
    if key in _SCORES:
        return _SCORES[key]
    out: dict = {}
    if key in KEYS:
        rows = [r for r in events_json() if r["key"] == key]
        w = np.load(C.OUT_DIR / "bursts" / f"whisper_{key}.npz")
        for i, r in enumerate(rows):
            if "live" in r["sources"]:
                out[(round(float(r["t"]), 1), False)] = dict(zip(PK, map(float, w["scores"][i])))
        for cl in early_files():
            for i in range(len(cl["t"])):
                if cl["key"][i] == key and abs(float(cl["after"][i]) - 3.0) < 1e-6:
                    out[(round(float(cl["t"][i]), 1), True)] = dict(zip(PK, map(float, cl["scores"][i])))
    elif BAYAN_FILE.exists():
        z = np.load(BAYAN_FILE)
        for i in range(len(z["t"])):
            if str(z["name"][i]) == key and bool(z["gate"][i]):
                out[(round(float(z["t"][i]), 1), False)] = dict(zip(PK, map(float, z["scores5"][i])))
                out[(round(float(z["t"][i]), 1), True)] = dict(zip(PK, map(float, z["scores3"][i])))
    _SCORES[key] = out
    return out


def frame_levels(key: str) -> np.ndarray:
    path = C.OUT_DIR / "frames" / f"{key}.npz"
    if path.exists():
        return np.load(path)["db"].astype(np.float64)
    import wave
    sibling = C.REC_DIR.parent / "DarulIrfan-iOS-liverelay" / "Tools" / "LiveRelay" / "tests" / "recordings"
    with wave.open(str(sibling / f"{key}.wav"), "rb") as wf:
        x = np.frombuffer(wf.readframes(wf.getnframes()), dtype=np.int16)
    return C.frame_db(x).astype(np.float64)


def callevidence_checks(key: str, ev_params: dict, *, begin: float = 0.0, dropouts=(), check_early: float = 1.2,
                        check_final: float = 1.6) -> tuple[list, object, dict]:
    """evidence.CallEvidence run over the session's 100 ms levels from `begin`
    (dropouts zeroed): every check it hands out, with its cached scores."""
    import evidence as E
    ce = E.CallEvidence(ev_params, scorer=None)
    db = frame_levels(key)
    for a, b in dropouts:
        db[int(a * 10):int(math.ceil(b * 10))] = 0.0
    bank = cached_scores(key)
    checks, missing = [], 0
    for i in range(int(round(begin * 10)), len(db)):
        for ready in ce.push(round(i * 0.1, 1), None, float(db[i])):
            scores = bank.get((round(float(ready["t"]), 1), bool(ready["early"])))
            if scores is None:
                missing += 1
                continue
            at = float(ready["at"]) + (check_early if ready["early"] else check_final)
            checks.append((at, bool(ready["early"]), ready, scores))
    return checks, ce, dict(checks=len(checks), without_scores=missing)


# MARK: - grading (the bench's rules)

def grade(key: str, result: dict, *, ack: float, kind: str, plain_timeline=None, dropouts=()) -> dict:
    raw = B.load_truth(key, C.REC_DIR)
    joined = kind == "join"
    start = None if joined else GT.START.get(key)
    info = B.truth_info(raw, start if not joined else GT.START.get(key))
    events = [(t, s, w) for t, s, w in result["given"]]
    since = result["join_at"] if joined else None
    g = B.grade_events(key, events, raw, ack=ack, since=since, start_stage=start, info=info)
    timeline = [(t + (ack if t > 0 else 0.0), s) for t, s in result["timeline"]]
    g["follow"], _ = B.follow(timeline, info, since)
    if joined:
        g["join"] = B.join_metrics(timeline, info, since)
        calls_after = [t for t, s in info["seq"] if t >= since and (key, s) not in GT.INAUDIBLE]
        g["join"]["second_call"] = calls_after[1] if len(calls_after) > 1 else None
    if kind == "dropouts":
        g["dropouts"] = B.dropout_metrics(g["rows"], list(dropouts), timeline, info, plain_timeline)
    return g


def opening_rows(g: dict) -> dict:
    return {r["stage"]: r for r in g["rows"] if r["table"] == "first"}


# MARK: - the whole run

def load_all(keys: list[str]) -> dict:
    return {k: session_rows(k) for k in keys}


def fit_evidence(rows_by_key: dict, train: list[str]) -> tuple[StandInEvidence, StandInEvidence]:
    rows = [r for k in train for r in rows_by_key[k]]
    return StandInEvidence(rows, "s5"), StandInEvidence(rows, "s3")


def run_session(key: str, rows_by_key: dict, params: dict, ev5, ev3, args, *, variant: str = "plain",
                join_at: float | None = None, trace: bool = False) -> dict:
    tah = key.startswith("t")
    zeros = zero_spans(key)
    drops = []
    if variant == "dropouts":
        duration = max(r["t"] for r in rows_by_key[key]) + 60
        drops = B.make_dropouts(duration, 0.5, 1, key, 1.0, 5.0)
    openings = opening_events(key, args.opening)
    checks = callev = info = None
    if getattr(args, "evidence", "standin") == "callevidence":
        ev_params = evidence_params(key if getattr(args, "params", "loso") == "loso" else None)
        checks, callev, info = callevidence_checks(key, ev_params, begin=join_at or 0.0, dropouts=drops,
                                                   check_early=args.check_early, check_final=args.check_final)
        if not args.early:
            checks = [c for c in checks if not c[1]]
    result = replay(key, rows_by_key[key], params, ev5, ev3 if args.early else None, tahajjud=tah, openings=openings,
                    zeros=zeros, dropouts=drops, join_at=join_at, start_stage=GT.START.get(key),
                    start_at=GT.START_AT.get(key, 0.0), check_early=args.check_early, check_final=args.check_final,
                    score=args.score, trace=trace, checks=checks, callev=callev)
    result["dropouts"] = drops
    if info is not None:
        result["evidence"] = info
    return result


def summary_lines(report: dict, ack: float) -> list[str]:
    """The acceptance numbers over every session and variant replayed."""
    out = []
    for variant in ("plain", "dropouts", "no-opening"):
        entries = [(k, e[variant]) for k, e in report["sessions"].items() if variant in e]
        if not entries:
            continue
        n = sum(e["later"]["n"] for _, e in entries)
        ok = sum(e["later"]["ok<=5s"] + e["later"]["ok<=10s"] + e["later"]["ok<=15s"] for _, e in entries)
        lat = np.array([x for _, e in entries for x in e["later"]["latencies"]], float)
        bad = sum(e["wrong"] + e["spurious"] + e["backward"] for _, e in entries)
        follow = [e["follow"]["right"] for _, e in entries if e.get("follow")]
        line = (f"{variant:<10} later stages within 15 s: {ok}/{n} ({100 * ok / max(n, 1):.1f}%); latency (decision + ack {ack:g} s) "
                f"p50 {np.percentile(lat, 50) if len(lat) else float('nan'):+.1f} p90 {np.percentile(lat, 90) if len(lat) else float('nan'):+.1f}; "
                f"wrong+spurious+backward {bad}; follow mean {np.mean(follow) if follow else float('nan'):.1f}%")
        if variant == "dropouts":
            right = sum((e.get("dropouts") or {}).get("right_30s_after", 0) for _, e in entries)
            checked = sum((e.get("dropouts") or {}).get("checked", 0) for _, e in entries)
            plain = dict((k, e["plain"]["follow"]["right"]) for k, e in report["sessions"].items()
                         if "plain" in e and e["plain"].get("follow"))
            drops = [(k, e["follow"]["right"] - plain[k]) for k, e in entries if e.get("follow") and k in plain]
            worst = min(drops, key=lambda kv: kv[1]) if drops else ("-", 0.0)
            line += (f"; right 30 s after a dropout {right}/{checked}; follow vs plain: worst {worst[0]} {worst[1]:+.1f}, "
                     f"within 3 points in {sum(d >= -3.0 for _, d in drops)}/{len(drops)}")
        if variant == "plain":
            firsts = [r for _, e in entries for r in e["rows"] if r["stage"] == "latifa-1" and not r["inaudible"]]
            ok8 = sum(r["latency"] is not None and 0 <= r["latency"] <= 8.0 for r in firsts)
            line += f"; 1st Latifa within 8 s {ok8}/{len(firsts)} (simulated opening events)"
        out.append(line)
    if report["join"]:
        joins = report["join"]
        out.append(f"joins      {len(joins)}: right by the 2nd call heard {sum(j['right_by_second'] for j in joins)} "
                   f"({100 * sum(j['right_by_second'] for j in joins) / len(joins):.0f}%); never right "
                   f"{sum(j['to_right'] is None for j in joins)}; wrong stages shown {sum(len(j['wrong']) for j in joins)}")
    if report["bayans"]:
        out.append("bayans     false stages: " + ", ".join(f"{k} {len(v['false'])}" for k, v in report["bayans"].items()))
    return out


def summarize_latencies(values: list) -> str:
    if not values:
        return "-"
    v = np.array(values, float)
    return f"p50 {np.percentile(v, 50):+.1f} / p90 {np.percentile(v, 90):+.1f} / max {v.max():+.1f}"


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--keys", default=",".join(KEYS))
    ap.add_argument("--variants", default="plain,dropouts,join,bayans,no-opening")
    ap.add_argument("--params", choices=("loso", "all"), default="loso")
    ap.add_argument("--params-dir", default=str(D.PARAMS_DIR))
    ap.add_argument("--opening", choices=("sim", "none"), default="sim")
    ap.add_argument("--score", choices=("candidates", "all"), default="candidates")
    ap.add_argument("--evidence", choices=("standin", "callevidence"), default="standin",
                    help="the per-burst evidence: the stand-in made here from the raw scores, or follower/evidence.py "
                         "(CallEvidence: its own burst finder and fitted params) on the cached scores")
    ap.add_argument("--no-early", dest="early", action="store_false")
    ap.add_argument("--check-early", type=float, default=1.2)
    ap.add_argument("--check-final", type=float, default=1.6)
    ap.add_argument("--ack", type=float, default=1.0)
    ap.add_argument("--out", default=str(OUT_DIR / "replay.json"))
    ap.add_argument("--set", action="append", default=[], metavar="NAME=JSON",
                    help="override a decoder parameter, e.g. --set identity_cap=5 --set theta=0.8")
    args = ap.parse_args()
    overrides = {}
    for item in args.set:
        name, _, value = item.partition("=")
        overrides[name] = json.loads(value)
    keys = [k for k in args.keys.split(",") if k]
    variants = [v for v in args.variants.split(",") if v]
    rows_by_key = load_all(KEYS)
    report: dict = {"args": vars(args), "sessions": {}, "join": [], "bayans": {}}
    lines: list[str] = []
    all_later, all_first, wrong_total = [], [], 0
    print(f"{'key':<5} {'variant':<11} {'later ok15/n':>12} {'miss':>4} {'wrong':>5} {'spur':>4} {'back':>4} "
          f"{'follow%':>7}  latency (decision+ack)   seconds")
    for key in keys:
        held = key if args.params == "loso" else None
        params = D.merged({**D.load_params(held, args.params_dir), **overrides})
        train = [k for k in KEYS if k != key] if args.params == "loso" else KEYS
        ev5, ev3 = fit_evidence(rows_by_key, train)
        entry = report["sessions"].setdefault(key, {})
        plain_tl = None
        for variant in [v for v in variants if v in ("plain", "dropouts", "no-opening")]:
            saved = args.opening
            if variant == "no-opening":
                args.opening = "none"
            result = run_session(key, rows_by_key, params, ev5, ev3, args, variant="dropouts" if variant == "dropouts" else "plain")
            args.opening = saved
            g = grade(key, result, ack=args.ack, kind="dropouts" if variant == "dropouts" else "plain",
                      plain_timeline=plain_tl, dropouts=result["dropouts"])
            if variant == "plain":
                plain_tl = [(t + (args.ack if t > 0 else 0.0), s) for t, s in result["timeline"]]
            later = g["later"]
            ok15 = later["ok<=5s"] + later["ok<=10s"] + later["ok<=15s"]
            fl = (g["follow"] or {}).get("right", 0.0)
            print(f"{key:<5} {variant:<11} {ok15:>5}/{later['n']:<6} {later['missed']:>4} {g['wrong']:>5} {g['spurious']:>4} "
                  f"{g['backward']:>4} {fl:>7.1f}  {summarize_latencies(later['latencies']):<24} {result['seconds']:.1f}",
                  flush=True)
            entry[variant] = dict(later={k: v for k, v in later.items()}, first={k: v for k, v in g["first"].items()},
                                  wrong=g["wrong"], spurious=g["spurious"], backward=g["backward"], follow=g["follow"],
                                  rows=g["rows"], extra=g["extra"], dropouts=g.get("dropouts"),
                                  given=[(t, s, w) for t, s, w in result["given"]])
            if variant == "plain":
                all_later += later["latencies"]
                all_first += g["first"]["latencies"]
            for e in g["extra"]:
                if e["verdict"] in ("wrong", "spurious", "backward"):
                    print(f"        {variant} {e['verdict']}: {e['stage']} @{e['shown_t']:.1f} during {e['during']}  ({e['why'][:90]})")
                    wrong_total += 1
        if "join" in variants:
            raw = B.load_truth(key, C.REC_DIR)
            for label, j in B.join_points(key, raw, 3, 1):
                result = run_session(key, rows_by_key, params, ev5, ev3, args, variant="join", join_at=j)
                g = grade(key, result, ack=args.ack, kind="join")
                jm = g["join"]
                second = jm.get("second_call")
                first_right = None if jm["to_right"] is None else jm["join_at"] + jm["to_right"]
                # right by the second call heard after the join (+15 s); with one call left: by the end
                by_second = first_right is not None and (second is None or first_right <= second + 15.0)
                wrong = [(t, s) for t, s, w in result["given"] if s and any(
                    e["stage"] == s and abs(e["shown_t"] - (t + args.ack)) < 0.6 and e["verdict"] in ("wrong", "spurious", "backward")
                    for e in g["extra"])]
                report["join"].append(dict(key=key, label=label, join_at=j, to_right=jm["to_right"], second_call=second,
                                           right_by_second=by_second, wrong=wrong, wrong_meanwhile=jm["wrong_meanwhile"],
                                           truth_at_join=jm["truth_at_join"], next_call=jm["next_call"],
                                           follow_after=(jm["follow_after"] or {}).get("right"),
                                           given=[(t, s) for t, s, _ in result["given"]]))
                print(f"{key:<5} join {label:<8} at {j:7.1f} ({jm['truth_at_join']}): right after "
                      f"{'never' if jm['to_right'] is None else str(jm['to_right']) + ' s'}"
                      f"{' (by the 2nd call)' if by_second else ''}; wrong {wrong}; given {[(round(t), s) for t, s, _ in result['given']][:3]}",
                      flush=True)
    if "bayans" in variants:
        bay = bayan_rows()
        params = D.merged({**D.load_params(None, args.params_dir), **overrides})
        ev5, ev3 = fit_evidence(rows_by_key, KEYS)
        for name, data in bay.items():
            for tah in (False, True):
                checks = callev = None
                if args.evidence == "callevidence":
                    checks, callev, _ = callevidence_checks(name, evidence_params(None), check_early=args.check_early,
                                                            check_final=args.check_final)
                result = replay(name, data["rows"], params, ev5, ev3 if args.early else None, tahajjud=tah, openings=[],
                                until=data["duration"], check_early=args.check_early, check_final=args.check_final,
                                score=args.score, checks=checks, callev=callev)
                false = [(t, s) for t, s, _ in result["given"] if s]
                report["bayans"][f"{name}-{'tahajjud' if tah else 'daily'}"] = dict(false=false, bursts=len(data["rows"]),
                                                                                     minutes=round(data["duration"] / 60, 1))
                print(f"bayan {name:<8} {'Tahajjud' if tah else 'Daily':<8} {data['duration'] / 60:5.1f} min, "
                      f"{len(data['rows'])} gated bursts: false stages {false}", flush=True)
    lines += summary_lines(report, args.ack)
    report["summary"] = lines
    Path(args.out).parent.mkdir(parents=True, exist_ok=True)
    with open(args.out, "w", encoding="utf-8") as f:
        json.dump(report, f, ensure_ascii=False, indent=1, default=str)
    for line in lines:
        print(line)
    print("wrote", args.out)


if __name__ == "__main__":
    main()
