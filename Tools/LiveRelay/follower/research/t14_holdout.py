"""Tonight's Tahajjud (t14, labelled after the other analyses were built) as a
pure held-out test: every model is trained on the ten earlier sessions
(d10-d14, t9-t13) and tested on t14 only.

    python t14_holdout.py   -> follower-data/results/t14_holdout.json
                               (and refreshes t14's rows in bursts/events.json + whisper_t14.npz)
"""
from __future__ import annotations

import os

os.environ.setdefault("HF_HUB_OFFLINE", "1")

import json

import numpy as np

import common as C

AP = C.picker_module()
PK = [k for k, _ in AP.PHRASES]


def refresh_t14_bursts() -> None:
    """t14's burst rows with its truth (new truth-call / offline rows get their Whisper outputs now)."""
    import bursts_build as B
    from whisper_bursts import pools
    from whisper_clip import ClipScorer, clip_at
    path = C.OUT_DIR / "bursts" / "events.json"
    ev = json.load(open(path, encoding="utf-8"))
    old = [r for r in ev if r["key"] == "t14"]
    w = dict(np.load(C.OUT_DIR / "bursts" / "whisper_t14.npz"))
    new = B.build("t14")
    keys = ("scores", "opening_ur", "opening_ar", "emb_mean", "emb_call", "emb_att", "emb_max", "t_encode", "t_align", "cpu")
    out = {k: [] for k in ("t",) + keys}
    sc, x = None, None
    for r in new:
        hit = [i for i, o in enumerate(old) if abs(o["t"] - r["t"]) < 0.05]
        if hit:
            i = hit[0]
            out["t"].append(r["t"])
            for k in keys:
                out[k].append(w[k][i])
            continue
        if sc is None:
            sc, x = ClipScorer(threads=2), C.load_wav("t14")
        clip = clip_at(x, r["t"])
        res = sc.score(clip, opening=True)
        out["t"].append(r["t"])
        for k in ("scores", "opening_ur", "opening_ar", "t_encode", "t_align"):
            out[k].append(res[k])
        for k, v in pools(res["enc"], clip).items():
            out[k].append(v)
        out["cpu"].append(np.nan)
        print("scored new t14 clip", r["t"], r.get("sources"), flush=True)
    arrays = {k: np.array(v, dtype=np.float16 if k.startswith("emb") else np.float32) for k, v in out.items()}
    np.savez_compressed(C.OUT_DIR / "bursts" / "whisper_t14.npz", **arrays)
    ev = [r for r in ev if r["key"] != "t14"] + new
    C.jdump(ev, path)
    print(f"t14: {len(old)} rows before, {len(new)} now", flush=True)


def main() -> None:
    import features
    print(features.compute("t14"), flush=True)
    refresh_t14_bursts()
    from call_detector import load_rows, matrix, ACOUSTIC, CLOSED, TIMING, auc, pr_table, picker_judge_baseline
    from call_identity import CLASSES, cls, ORDER_STAGES
    from seg_models import SUBSETS, fit_lr, lr_logp, standardize, load as seg_load, metrics
    res = {}
    train = [r for r in load_rows(C.KEYS) if "live" in r["sources"]]
    test_all = load_rows(["t14"])
    test = [r for r in test_all if "live" in r["sources"]]
    lab = lambda rows: np.array([1 if r["primary"] else (0 if not r["call_stage"] else -1) for r in rows])
    ytr, yte = lab(train), lab(test)
    res["bursts"] = dict(live=len(test), calls=int((yte == 1).sum()), noncalls=int((yte == 0).sum()), secondary=int((yte == -1).sum()),
                         calls_passing_static_gate=int(sum(r["gate_static"] for r in test if r["primary"])))
    # (b) call detector trained on the ten sessions
    res["detector"] = {}
    for name, cols in (("closed_set", CLOSED), ("acoustic+closed", ACOUSTIC + CLOSED), ("acoustic+closed+timing", ACOUSTIC + CLOSED + TIMING)):
        Xtr, Xte = matrix(train, cols), matrix(test, cols)
        m = ytr >= 0
        A, B = standardize(Xtr[m], Xte)
        model = fit_lr(A, ytr[m], 2, lam=1e-2, iters=800, balanced=True)
        p = np.exp(lr_logp(model, B))[:, 1]
        k = yte >= 0
        table, extra = pr_table(yte[k], p[k])
        res["detector"][name] = dict(auc=round(auc(yte[k], p[k]), 3), at_0_5=[t for t in table if t["threshold"] == 0.5][0], **extra,
                                     missed=[[r["call_stage"], round(float(q), 2)] for r, q, y in zip(test, p, yte) if y == 1 and q < 0.5],
                                     false_alarms=[[r["t"], r.get("type"), round(float(q), 2)] for r, q, y in zip(test, p, yte) if y == 0 and q >= 0.5])
    # the picker's judge given the right stage
    base = picker_judge_baseline(test)
    res["picker_judge_right_state"] = base
    # (c) identity, templates / calibration from the ten sessions
    calls_tr = [r for r in load_rows(C.KEYS) if r["primary"] and r["call_stage"] in C.CALL_STAGES]
    calls_te = [r for r in test_all if r["primary"] and r["call_stage"] in C.CALL_STAGES]
    y_tr = np.array([CLASSES.index(cls(r["call_stage"])) for r in calls_tr]); y_te = np.array([CLASSES.index(cls(r["call_stage"])) for r in calls_te])
    S_tr = np.array([[r["scores"][k] for k in PK] for r in calls_tr]); S_te = np.array([[r["scores"][k] for k in PK] for r in calls_te])
    col = {k: i for i, k in enumerate(PK)}
    closed = np.stack([np.maximum(S_te[:, col["latifa-1"]], S_te[:, col["latifa-1q"]]) if c == "latifa-1" else S_te[:, col[c]] for c in CLASSES], 1)
    A, B = standardize(S_tr, S_te)
    model = fit_lr(A, y_tr, len(CLASSES), lam=1e-2, iters=800, balanced=True)
    calib = lr_logp(model, B)
    E_tr = np.stack([r["_emb"]["emb_max"] for r in calls_tr]).astype(np.float64); E_te = np.stack([r["_emb"]["emb_max"] for r in calls_te]).astype(np.float64)
    mu = E_tr.mean(0)
    E_tr = (E_tr - mu) / (np.linalg.norm(E_tr - mu, axis=1, keepdims=True) + 1e-9); E_te = (E_te - mu) / (np.linalg.norm(E_te - mu, axis=1, keepdims=True) + 1e-9)
    sim = E_te @ E_tr.T
    emb = np.stack([sim[:, y_tr == k].max(1) for k in range(len(CLASSES))], 1)
    z = lambda m: (m - m.mean(1, keepdims=True)) / (m.std(1, keepdims=True) + 1e-9)
    res["identity"] = {}
    for name, M in (("closed_set_argmax", closed), ("closed_set_calibrated", calib), ("emb_max_1nn", emb), ("fusion_closed+emb", z(closed) + z(emb))):
        pred = M.argmax(1)
        ctx_ok = 0
        for i, r in enumerate(calls_te):
            si = ORDER_STAGES.index(r["call_stage"])
            cand = [c for c in (si, si + 1, si + 2) if c < len(ORDER_STAGES)]
            ctx_ok += cand[int(np.argmax([M[i, CLASSES.index(cls(ORDER_STAGES[c]))] for c in cand]))] == si
        res["identity"][name] = dict(top1=round(float((pred == y_te).mean()), 3), in_context_next=round(ctx_ok / len(calls_te), 3), n=len(calls_te),
                                     errors=[[calls_te[i]["call_stage"], CLASSES[pred[i]]] for i in np.where(pred != y_te)[0]])
    # (a) per-second types, trained on the ten sessions
    X, y, s, t, names = seg_load(C.KEYS)
    d = np.load(C.OUT_DIR / "seconds" / "t14.npz")
    cols = [names.index(n) for n in SUBSETS["all"]]
    A, B = standardize(X[:, cols], d["X"][:, cols])
    model = fit_lr(A, y, len(C.TYPES), lam=1e-3, iters=500, balanced=True)
    pred = lr_logp(model, B).argmax(1)
    yt = d["type"].astype(int)
    m = metrics(yt, pred, len(C.TYPES), C.TYPES, yt >= 0)
    sound = d["X"][:, names.index("zero_frac")] < 0.5
    res["segment_types"] = dict(all_seconds=dict(accuracy=m["accuracy"], recall=m["recall"]),
                                sound_only_accuracy=round(float((pred[sound] == yt[sound]).mean()), 3),
                                digital_zero_share=round(float((~sound).mean()), 3))
    dur = json.load(open(C.OUT_DIR / "stage_durations.json", encoding="utf-8"))
    res["next_call_window_misses_t14"] = {w: [m for m in v["same_kind"]["misses"] if m[0] == "t14"] for w, v in dur["next_call_window_loso"].items()}
    C.jdump(res, C.OUT_DIR / "results" / "t14_holdout.json")
    print(json.dumps({k: v for k, v in res.items() if k != "picker_judge_right_state"}, ensure_ascii=False, indent=1))
    print("judge right state:", {k: v for k, v in base["calls"].items() if k != "detail"}, base["calls"]["detail"],
          {k: v for k, v in base["noncalls"].items() if k != "detail"}, base["noncalls"]["detail"])


if __name__ == "__main__":
    main()
