"""Does the closed-set check need 5 s of sound after the burst? The picker
waits CLIP_AFTER = 5.0 s before it can even start the check (then ~3 s of
compute on the server), so a call is posted ~8 s after it is said and a
host's typed cue often gets there first. Here every gated live burst (and the
1st Latifa's truth clip) is scored again with CLIP_AFTER = 3.0 and 2.0 s, and
the identity / call-vs-noise numbers are compared with the 5.0 s ones.

    python clip_length.py [--procs 3]   -> follower-data/bursts/whisper_cliplen.npz,
                                           follower-data/results/clip_length.json
"""
from __future__ import annotations

import os

os.environ.setdefault("HF_HUB_OFFLINE", "1")

import argparse
import json
import time
from concurrent.futures import ProcessPoolExecutor

import numpy as np

import common as C

AFTERS = (3.0, 2.0)
OUT = C.OUT_DIR / "bursts" / "whisper_cliplen.npz"


def targets() -> list[tuple[str, float]]:
    ev = json.load(open(C.OUT_DIR / "bursts" / "events.json", encoding="utf-8"))
    out = []
    for r in ev:
        if r["key"] not in C.KEYS:
            continue
        if ("live" in r["sources"] and r["gate_static"]) or (r["primary"] and r["call_stage"] == "latifa-1"):
            out.append((r["key"], r["t"]))
    return out


def work(job) -> list:
    key, times, threads = job
    from whisper_clip import ClipScorer, clip_at
    sc = ClipScorer(threads=threads)
    x = C.load_wav(key)
    rows = []
    for t in times:
        for after in AFTERS:
            clip = clip_at(x, t, after=after)
            a = time.perf_counter()
            enc, frames = sc.encode(clip)
            b = time.perf_counter()
            s = sc.align(enc, frames, sc.phrases)
            rows.append((key, t, after, s, b - a, time.perf_counter() - b))
    return rows


def evaluate() -> dict:
    from call_detector import load_rows, closed_features, auc, PK
    from call_identity import CLASSES, cls, INAUDIBLE
    AP = C.picker_module()
    d = np.load(OUT, allow_pickle=True)
    lookup = {(k, round(float(t), 1), float(a)): s for k, t, a, s in zip(d["key"], d["t"], d["after"], d["scores"])}
    rows = [r for r in load_rows() if (("live" in r["sources"] and r["gate_static"]) or (r["primary"] and r["call_stage"] == "latifa-1"))]
    out = {}
    for after in (5.0,) + AFTERS:
        def scores(r):
            if after == 5.0:
                return r["scores"]
            return {k: float(v) for k, v in zip(PK, lookup[(r["key"], round(r["t"], 1), after)])}
        calls = [r for r in rows if r["primary"] and r["call_stage"] in C.CALL_STAGES and (r["key"], r["call_stage"]) not in INAUDIBLE]
        ok = 0
        for r in calls:
            sc = scores(r)
            cs = {c: (max(sc["latifa-1"], sc["latifa-1q"]) if c == "latifa-1" else sc[c]) for c in CLASSES}
            ok += max(cs, key=cs.get) == cls(r["call_stage"])
        # call vs non-call (live gated bursts; secondary left out)
        lab = np.array([1 if r["primary"] else 0 for r in rows if "live" in r["sources"] and (r["primary"] or not r["call_stage"])])
        val = np.array([closed_features(scores(r))["best_minus_music"] for r in rows if "live" in r["sources"] and (r["primary"] or not r["call_stage"])])
        # the picker's judge given the right stage
        right = refused = wrong = 0
        for r in calls:
            if "live" not in r["sources"]:
                continue
            prev = [(t, s) for t, s in C.stage_timeline(r["key"]) if t < r["call_t"] - 0.05]
            stage_now = prev[-1][1] if prev else ""
            at = 0 if stage_now in C.OPENING else (AP.position(stage_now) if stage_now in AP.ORDER else -1)
            if at < 0:
                continue
            st, _ = AP.judge(scores(r), at)
            want = r["call_stage"]
            right += st == want; refused += st is None; wrong += st not in (None, want)
        out[f"after_{after}"] = dict(identity_top1=round(ok / len(calls), 3), n_calls=len(calls),
                                     call_vs_noncall_auc_best_minus_music=round(auc(lab, val), 3),
                                     judge_right_state=dict(right=right, refused=refused, wrong=wrong))
    if "t_encode" in d.files:
        for after in AFTERS:
            m = d["after"] == after
            out[f"after_{after}"]["encode_s_median"] = round(float(np.median(d["t_encode"][m])), 3)
            out[f"after_{after}"]["align17_s_median"] = round(float(np.median(d["t_align"][m])), 3)
    return out


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--procs", type=int, default=3)
    ap.add_argument("--threads", type=int, default=2)
    ap.add_argument("--eval-only", action="store_true")
    args = ap.parse_args()
    if not args.eval_only:
        by_key = {}
        for k, t in targets():
            by_key.setdefault(k, []).append(t)
        jobs = [(k, ts, args.threads) for k, ts in sorted(by_key.items(), key=lambda kv: -len(kv[1]))]
        print({k: len(v) for k, v in by_key.items()}, flush=True)
        allrows = []
        with ProcessPoolExecutor(args.procs) as ex:
            for rows in ex.map(work, jobs):
                allrows.extend(rows)
                print(rows[0][0], len(rows), flush=True)
        np.savez_compressed(OUT, key=np.array([r[0] for r in allrows]), t=np.array([r[1] for r in allrows]),
                            after=np.array([r[2] for r in allrows]), scores=np.array([r[3] for r in allrows], np.float32),
                            t_encode=np.array([r[4] for r in allrows], np.float32), t_align=np.array([r[5] for r in allrows], np.float32))
    res = evaluate()
    C.jdump(res, C.OUT_DIR / "results" / "clip_length.json")
    for k, v in res.items():
        print(k, v)
