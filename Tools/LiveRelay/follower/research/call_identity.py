"""Part (c): which call is it? Query-by-example against the other sessions' calls
(leave-one-session-out), compared with the picker's closed-set scores alone and
combined:
  1. closed-set: the picker's Whisper-small phrase scores (argmax; and a LOSO
     logistic regression / kNN on the 17 scores = learned calibration);
  2. MFCC + DTW kNN (numpy): whole-call DTW on the call's loud region, and
     subsequence DTW of each template inside the query's first 3 s;
  3. Whisper-small encoder embeddings (the same encoder pass as the scoring),
     mean / call-window / energy-attention / max pooled, cosine kNN;
  4. late fusion (per-query z-scored class scores summed).
Compute time per call is measured for each.

    python call_identity.py   -> follower-data/results/call_identity.json,
                                 follower-data/clips/calls_features.npz
"""
from __future__ import annotations

import os

os.environ.setdefault("HF_HUB_OFFLINE", "1")

import time

import numpy as np

import common as C
from seg_models import fit_lr, lr_logp, standardize

AP = C.picker_module()
PK = [k for k, _ in AP.PHRASES]
CLASSES = C.LATIFAS + C.MURAQABAT + ["shajra"]           # raabta is the 1st Latifa's call again
INAUDIBLE = {("t12", "rauza-athar"), ("t13", "ahadiyat"), ("t13", "maiyyat")}
SR = 16000


def cls(stage: str) -> str:
    return "latifa-1" if stage == "raabta" else stage


ORDER_STAGES = C.LATIFAS + ["raabta"] + C.MURAQABAT + ["shajra"]
STAGES_NOW = None   # set in main(): each evaluated call's stage (for the in-context measures)


# --- MFCC (numpy) -------------------------------------------------------------

def mel_filterbank(n_mels=40, n_fft=512, lo=60.0, hi=7600.0) -> np.ndarray:
    mel = lambda f: 2595 * np.log10(1 + f / 700)
    imel = lambda m: 700 * (10 ** (m / 2595) - 1)
    pts = imel(np.linspace(mel(lo), mel(hi), n_mels + 2))
    bins = np.floor((n_fft + 1) * pts / SR).astype(int)
    fb = np.zeros((n_mels, n_fft // 2 + 1))
    for i in range(n_mels):
        a, b, c = bins[i], bins[i + 1], bins[i + 2]
        fb[i, a:b] = (np.arange(a, b) - a) / max(b - a, 1)
        fb[i, b:c] = (c - np.arange(b, c)) / max(c - b, 1)
    return fb


FB = mel_filterbank()
DCT = np.array([[np.cos(np.pi * k * (2 * n + 1) / (2 * 40)) for n in range(40)] for k in range(13)]) * np.sqrt(2 / 40)


def mfcc(x: np.ndarray) -> np.ndarray:
    """13 MFCC + 13 deltas per 10 ms (25 ms Hamming, pre-emphasis 0.97), CMVN over the segment."""
    x = x.astype(np.float64) / 32768
    x = np.append(x[0], x[1:] - 0.97 * x[:-1])
    if len(x) < 400:
        x = np.pad(x, (0, 400 - len(x)))
    frames = np.lib.stride_tricks.sliding_window_view(x, 400)[::160] * np.hamming(400)
    p = np.abs(np.fft.rfft(frames, 512)) ** 2
    ceps = np.log(p @ FB.T + 1e-10) @ DCT.T
    pad = np.pad(ceps, ((2, 2), (0, 0)), mode="edge")
    delta = (2 * (pad[4:] - pad[:-4]) + (pad[3:-1] - pad[1:-3])) / 10
    f = np.hstack([ceps, delta])
    return (f - f.mean(0)) / (f.std(0) + 1e-6)


def loud_region(clip: np.ndarray, start=0.0, end=2.5, drop=18.0) -> tuple[int, int]:
    """Sample range of the call's loud part in [start, end] s of the clip: frames
    (10 ms) within `drop` dB of the window's loudest, from the first to the last."""
    a, b = int(start * SR), int(end * SR)
    seg = clip[a:b].astype(np.float64)
    n = len(seg) // 160
    env = 20 * np.log10(np.sqrt((seg[:n * 160].reshape(n, 160) ** 2).mean(1)) + 1)
    on = np.where(env >= env.max() - drop)[0]
    i0, i1 = on[0], on[-1] + 1
    if i1 - i0 < 30:
        i1 = min(n, i0 + 30)
    return a + i0 * 160, a + i1 * 160


def dtw_batch(Q: np.ndarray, Ts: list[np.ndarray], subsequence: bool) -> np.ndarray:
    """DTW distance of query Q (m x d) to every template (n_k x d), vectorised
    over the templates; steps (1,0), (0,1), (1,1); Euclidean frame cost.
    Whole: D[n-1, m-1] / (n + m). Subsequence (template inside the query, free
    start and end in the query): min_j D[n-1, j] / n."""
    K, m, d = len(Ts), len(Q), Q.shape[1]
    lens = np.array([len(t) for t in Ts]); nmax = lens.max()
    T = np.zeros((K, nmax, d))
    for k, t in enumerate(Ts):
        T[k, :len(t)] = t
    qq = (Q ** 2).sum(1)
    out = np.zeros(K)
    prev = None
    for i in range(nmax):
        c = np.sqrt(np.maximum((T[:, i, :] ** 2).sum(1)[:, None] + qq[None, :] - 2 * T[:, i, :] @ Q.T, 0))
        if i == 0:
            D = c.copy() if subsequence else np.cumsum(c, axis=1)
        else:
            tmp = np.empty_like(c)
            tmp[:, 0] = c[:, 0] + prev[:, 0]
            tmp[:, 1:] = c[:, 1:] + np.minimum(prev[:, :-1], prev[:, 1:])
            S = np.cumsum(c, axis=1)
            D = np.minimum.accumulate(tmp - S, axis=1) + S
        done = np.where(lens == i + 1)[0]
        for k in done:
            out[k] = D[k].min() / lens[k] if subsequence else D[k, -1] / (lens[k] + m)
        prev = D
    return out


# --- Whisper on the call clips -------------------------------------------------

def whisper_features(audio: np.ndarray) -> dict:
    from whisper_bursts import pools
    from whisper_clip import ClipScorer
    path = C.OUT_DIR / "clips" / "calls_whisper.npz"
    if path.exists():
        d = np.load(path)
        if len(d["scores"]) == len(audio):
            return {k: d[k] for k in d.files}
    sc = ClipScorer(threads=2)
    acc = {k: [] for k in ("scores", "emb_mean", "emb_call", "emb_att", "emb_max", "t_encode", "t_align", "cpu")}
    for clip in audio:
        cpu = time.process_time()
        res = sc.score(clip)
        acc["cpu"].append(time.process_time() - cpu)
        acc["scores"].append(res["scores"]); acc["t_encode"].append(res["t_encode"]); acc["t_align"].append(res["t_align"])
        for k, v in pools(res["enc"], clip).items():
            acc[k].append(v)
    out = {k: np.array(v, dtype=np.float32) for k, v in acc.items()}
    np.savez_compressed(path, **out)
    return out


# --- Evaluation ----------------------------------------------------------------

def zrow(v: np.ndarray) -> np.ndarray:
    return (v - v.mean()) / (v.std() + 1e-9)


def evaluate(scores: np.ndarray, y: np.ndarray, sess: np.ndarray, keys: np.ndarray) -> dict:
    """scores: (n, n_classes) per-query class scores (higher = more like that class)."""
    pred = scores.argmax(1)
    lat = np.isin(y, [CLASSES.index(c) for c in C.LATIFAS])
    lat_idx = [CLASSES.index(c) for c in C.LATIFAS]
    pred_lat = np.array(lat_idx)[scores[:, lat_idx].argmax(1)]
    ranks = np.array([int((scores[i] > scores[i, y[i]]).sum()) for i in range(len(y))])
    margin = np.array([scores[i, y[i]] - np.max(np.delete(scores[i], y[i])) for i in range(len(y))])
    per_class = {c: round(float((pred[y == k] == k).mean()), 3) for k, c in enumerate(CLASSES) if (y == k).any()}
    conf_lat = np.zeros((7, 7), int)
    for a, b in zip(y[lat], pred_lat[lat]):
        conf_lat[lat_idx.index(a), lat_idx.index(b)] += 1
    daily = np.array([k.startswith("d") for k in keys])
    # In context: the follower knows roughly where it is. "next": the call's own
    # stage against the two stages after it (state right); "skip1": the stage
    # before it was missed, so the candidates are that missed stage, this one
    # and the next (the call must still be read as itself, not as the missed one).
    ctx = {}
    if STAGES_NOW is not None:
        st_idx = np.array([ORDER_STAGES.index(s) for s in STAGES_NOW])
        for name, offsets in (("next", (0, 1, 2)), ("skip1", (-1, 0, 1))):
            ok, total = 0, 0
            for i in range(len(y)):
                cand = [st_idx[i] + o for o in offsets if 0 <= st_idx[i] + o < len(ORDER_STAGES)]
                if name == "skip1" and st_idx[i] == 0:
                    continue
                cls_c = [CLASSES.index(cls(ORDER_STAGES[c])) for c in cand]
                best = cand[int(np.argmax(scores[i, cls_c]))]
                ok += best == st_idx[i]
                total += 1
            ctx[f"in_context_{name}"] = round(ok / max(total, 1), 3)
    return dict(top1=round(float((pred == y).mean()), 3), top2=round(float((ranks <= 1).mean()), 3), **ctx,
                top1_daily=round(float((pred[daily] == y[daily]).mean()), 3),
                top1_tahajjud=round(float((pred[~daily] == y[~daily]).mean()), 3),
                latifa_7way=round(float((pred_lat[lat] == y[lat]).mean()), 3),
                latifa_top1_14way=round(float((pred[lat] == y[lat]).mean()), 3),
                muraqaba_top1=round(float((pred[~lat] == y[~lat]).mean()), 3),
                per_class=per_class, latifa_confusion=conf_lat.tolist(),
                median_margin=round(float(np.median(margin)), 3),
                errors=[[str(keys[i]), CLASSES[y[i]], CLASSES[pred[i]]] for i in np.where(pred != y)[0]])


def call_rows() -> list[dict]:
    """One row per audible truth call: the clip the live picker would score
    (the live burst on the call; the truth time where there is no burst, i.e.
    the 1st Latifa inside the opening), with its Whisper outputs."""
    from call_detector import load_rows
    rows = [r for r in load_rows() if r["primary"] and r["call_stage"] in C.CALL_STAGES
            and (r["key"], r["call_stage"]) not in INAUDIBLE]
    return sorted(rows, key=lambda r: (C.KEYS.index(r["key"]), r["t"]))


def main() -> None:
    from whisper_clip import clip_at
    rows = call_rows()
    keys = np.array([r["key"] for r in rows]); stages = np.array([r["call_stage"] for r in rows])
    times = np.array([r["t"] for r in rows])
    wavs = {k: C.load_wav(k) for k in C.KEYS}
    audio = [clip_at(wavs[r["key"]], r["t"]) for r in rows]
    del wavs
    y = np.array([CLASSES.index(cls(s)) for s in stages])
    sess = np.array([C.KEYS.index(k) for k in keys])
    n = len(y)
    global STAGES_NOW
    STAGES_NOW = list(stages)
    print(n, "calls;", {c: int((y == k).sum()) for k, c in enumerate(CLASSES)})
    results = {"n_calls": n, "classes": CLASSES, "excluded_inaudible": sorted(map(list, INAUDIBLE)), "methods": {}, "timing": {},
               "clip_note": "each call's clip is the live burst's [t-0.3, t+5.0] (the 1st Latifa: the truth time)"}

    # 1. closed set
    W = {k: np.stack([r["_emb"][k] for r in rows]) for k in ("emb_mean", "emb_call", "emb_att", "emb_max")}
    W["scores"] = np.array([[r["scores"][k] for k in PK] for r in rows])
    W["t_encode"] = np.array([r["t_encode"] for r in rows]); W["t_align"] = np.array([r["t_align"] for r in rows])
    W["cpu"] = np.full(n, np.nan)
    S = W["scores"]                                  # (n, 17) in PHRASES order
    col = {k: i for i, k in enumerate(PK)}
    closed = np.stack([np.maximum(S[:, col["latifa-1"]], S[:, col["latifa-1q"]]) if c == "latifa-1" else S[:, col[c]]
                       for c in CLASSES], axis=1)
    results["methods"]["closed_set_argmax"] = evaluate(closed, y, sess, keys)
    # learned calibration on the 17 scores (LOSO LR) and kNN on score vectors
    lr_scores = np.zeros((n, len(CLASSES)))
    knn17 = np.zeros((n, len(CLASSES)))
    for s in np.unique(sess):
        tr, te = sess != s, sess == s
        Xtr, Xte = standardize(S[tr], S[te])
        model = fit_lr(Xtr, y[tr], len(CLASSES), lam=1e-2, iters=800, balanced=True)
        lr_scores[te] = lr_logp(model, Xte)
        dist = np.sqrt(((Xte[:, None, :] - Xtr[None, :, :]) ** 2).sum(-1))
        for k in range(len(CLASSES)):
            m = y[tr] == k
            knn17[te, k] = -dist[:, m].min(1) if m.any() else -1e9
    results["methods"]["closed_set_lr_calibrated"] = evaluate(lr_scores, y, sess, keys)
    results["methods"]["closed_set_knn"] = evaluate(knn17, y, sess, keys)

    # 2. MFCC + DTW
    t0 = time.perf_counter()
    regions = [loud_region(a) for a in audio]
    seg_feats = [mfcc(a[r0:r1]) for a, (r0, r1) in zip(audio, regions)]
    # subsequence: query = the clip's first 3 s, template = the call's loud part cut
    # from ITS first 3 s - both normalised (CMVN) over the same 3 s span
    query_feats = [mfcc(a[:int(3.0 * SR)]) for a in audio]
    sub_templates = [q[r0 // 160:max(r0 // 160 + 30, (r1 - 400) // 160 + 1)] for q, (r0, r1) in zip(query_feats, regions)]
    t_mfcc = (time.perf_counter() - t0) / n
    dtw_whole = np.full((n, n), np.inf); dtw_sub = np.full((n, n), np.inf)
    t0 = time.perf_counter()
    for i in range(n):
        others = np.where(sess != sess[i])[0]
        dtw_whole[i, others] = dtw_batch(seg_feats[i], [seg_feats[j] for j in others], subsequence=False)
    t_whole = (time.perf_counter() - t0) / n
    t0 = time.perf_counter()
    for i in range(n):
        others = np.where(sess != sess[i])[0]
        dtw_sub[i, others] = dtw_batch(query_feats[i], [sub_templates[j] for j in others], subsequence=True)
    t_sub = (time.perf_counter() - t0) / n
    n_templates = float(np.mean([(sess != sess[i]).sum() for i in range(n)]))
    for name, D in (("mfcc_dtw_whole", dtw_whole), ("mfcc_dtw_subsequence", dtw_sub)):
        cs = np.stack([-D[:, y == k].min(1) for k in range(len(CLASSES))], axis=1)
        results["methods"][name + "_1nn"] = evaluate(cs, y, sess, keys)
        # mean of the 2 nearest per class
        cs2 = np.stack([-np.sort(D[:, y == k], axis=1)[:, :2].mean(1) for k in range(len(CLASSES))], axis=1)
        results["methods"][name + "_2nn_mean"] = evaluate(cs2, y, sess, keys)
    # same-kind templates only (Daily vs Tahajjud)
    kind = np.array([k[0] for k in keys])
    D = dtw_whole.copy(); D[kind[:, None] != kind[None, :]] = np.inf
    cs = np.stack([np.where(np.isfinite(D[:, y == k].min(1)), -D[:, y == k].min(1), -1e9) for k in range(len(CLASSES))], axis=1)
    results["methods"]["mfcc_dtw_whole_1nn_same_kind"] = evaluate(cs, y, sess, keys)

    # 3. Whisper embeddings
    t0 = time.perf_counter()
    emb_scores = {}
    for name in ("emb_mean", "emb_call", "emb_att", "emb_max"):
        E = W[name].astype(np.float64)
        E = E - E.mean(0)          # centre (the mean of all calls), then cosine
        E /= np.linalg.norm(E, axis=1, keepdims=True) + 1e-9
        sim = E @ E.T
        sim[sess[:, None] == sess[None, :]] = -np.inf
        cs = np.stack([sim[:, y == k].max(1) for k in range(len(CLASSES))], axis=1)
        emb_scores[name] = cs
        results["methods"][name + "_1nn"] = evaluate(cs, y, sess, keys)
        same = sim.copy(); same[kind[:, None] != kind[None, :]] = -np.inf
        cs = np.stack([np.where(np.isfinite(same[:, y == k].max(1)), same[:, y == k].max(1), -1.0) for k in range(len(CLASSES))], axis=1)
        results["methods"][name + "_1nn_same_kind"] = evaluate(cs, y, sess, keys)
        if name == "emb_mean":
            # how alike calls are: same session / same kind / other kind (speaker + channel)
            raw = W[name].astype(np.float64); raw = raw - raw.mean(0); raw /= np.linalg.norm(raw, axis=1, keepdims=True) + 1e-9
            s2 = raw @ raw.T
            off = ~np.eye(n, dtype=bool)
            same_stage = y[:, None] == y[None, :]
            results["embedding_similarity"] = {
                "same_stage_other_session_same_kind": round(float(s2[off & same_stage & (sess[:, None] != sess[None, :]) & (kind[:, None] == kind[None, :])].mean()), 3),
                "same_stage_other_kind": round(float(s2[off & same_stage & (kind[:, None] != kind[None, :])].mean()), 3),
                "other_stage_same_session": round(float(s2[off & ~same_stage & (sess[:, None] == sess[None, :])].mean()), 3),
                "other_stage_other_session_same_kind": round(float(s2[off & ~same_stage & (sess[:, None] != sess[None, :]) & (kind[:, None] == kind[None, :])].mean()), 3),
            }
    t_emb = (time.perf_counter() - t0) / n / 4

    # 4. fusion (per-query z-scores summed)
    def fuse(*mats):
        return sum(np.apply_along_axis(zrow, 1, np.where(np.isfinite(m), m, np.nanmin(m[np.isfinite(m)]))) for m in mats)
    dtw_cs = np.stack([-dtw_whole[:, y == k].min(1) for k in range(len(CLASSES))], axis=1)
    best_emb = max(emb_scores, key=lambda k: results["methods"][k + "_1nn"]["top1"])
    results["fusion_embedding_used"] = best_emb
    results["methods"]["fusion_closed+dtw"] = evaluate(fuse(closed, dtw_cs), y, sess, keys)
    results["methods"]["fusion_closed+emb"] = evaluate(fuse(closed, emb_scores[best_emb]), y, sess, keys)
    results["methods"]["fusion_closed+dtw+emb"] = evaluate(fuse(closed, dtw_cs, emb_scores[best_emb]), y, sess, keys)
    results["methods"]["fusion_calibrated+dtw+emb"] = evaluate(fuse(lr_scores, dtw_cs, emb_scores[best_emb]), y, sess, keys)

    results["timing"] = dict(
        note="seconds per call on this laptop (shared with other jobs, so upper bounds); the closed set on 2 threads as the server",
        closed_set_encode_median=round(float(np.median(W["t_encode"])), 3), closed_set_align17_median=round(float(np.median(W["t_align"])), 3),
        mfcc_per_call=round(t_mfcc, 4), dtw_whole_vs_all_templates=round(t_whole, 3), dtw_subsequence_vs_all_templates=round(t_sub, 3),
        templates_per_query=n_templates,
        embedding_knn_extra=round(t_emb, 5), embedding_note="the embedding comes from the same encoder pass as the closed set: no extra model time")
    np.savez_compressed(C.OUT_DIR / "clips" / "calls_features.npz", key=keys, stage=stages, t=times, cls=np.array([CLASSES[v] for v in y]),
                        closed=closed, scores17=S, dtw_whole=dtw_whole, dtw_sub=dtw_sub,
                        region=np.array(regions), **{k: W[k] for k in ("emb_mean", "emb_call", "emb_att", "emb_max")})
    for name, r in results["methods"].items():
        print(f"{name:34} top1 {r['top1']:.3f} (daily {r['top1_daily']:.3f}, tahajjud {r['top1_tahajjud']:.3f})  "
              f"top2 {r['top2']:.3f}  latifa 7-way {r['latifa_7way']:.3f}  muraqaba/shajra {r['muraqaba_top1']:.3f}  "
              f"ctx next {r.get('in_context_next')} skip1 {r.get('in_context_skip1')}")
    print("timing", results["timing"])
    C.jdump(results, C.OUT_DIR / "results" / "call_identity.json")


if __name__ == "__main__":
    main()
