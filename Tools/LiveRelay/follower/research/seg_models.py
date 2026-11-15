"""Part (a): how separable are the room's segment types from cheap causal sound
features, per second, leave-one-session-out (numpy Gaussian naive Bayes and
multinomial logistic regression); the opening -> Latifa transition; Latifa
vs Muraqaba vs Shajra; and a causal forward filter over the Zikr's order.

    python seg_models.py      -> follower-data/results/segment_models.json (+ printed tables)
"""
from __future__ import annotations

import json

import numpy as np

import common as C

SUBSETS = {
    "level": ["db_mean", "db_max", "db_min", "db_std", "zero_frac", "rel20_mean", "rel20_max", "db_mean_5s"],
    "rhythm": ["rhythm3", "rhythm6", "rhythm6_lag", "rhythm6_peak", "env_std", "env_peaks",
               "mod_05_1", "mod_1_2", "mod_2_4", "mod_4_8", "mod_8_16", "mod_peak", "rhythm6_5s"],
    "spectral": ["centroid", "flatness", "rolloff", "band0", "band1", "band2", "band3", "flux", "zcr", "centroid_5s"],
    "voice": ["voiced", "pitch", "voiced_5s"],
}
SUBSETS["all"] = sum(SUBSETS.values(), [])
SUBSETS["level+rhythm"] = SUBSETS["level"] + SUBSETS["rhythm"]


def load(keys=C.KEYS):
    Xs, ys, ss, ts, names = [], [], [], [], None
    for i, key in enumerate(keys):
        d = np.load(C.OUT_DIR / "seconds" / f"{key}.npz")
        names = list(d["names"])
        Xs.append(d["X"]); ys.append(d["type"].astype(int)); ss.append(np.full(len(d["t"]), i)); ts.append(d["t"])
    return np.vstack(Xs), np.concatenate(ys), np.concatenate(ss), np.concatenate(ts), names


def standardize(train: np.ndarray, test: np.ndarray):
    mu, sd = train.mean(0), train.std(0) + 1e-6
    return (train - mu) / sd, (test - mu) / sd


def fit_gnb(X, y, K):
    gv = X.var(0) + 1e-6
    mu = np.zeros((K, X.shape[1])); var = np.ones((K, X.shape[1]))
    present = np.zeros(K, bool)
    for k in range(K):
        m = y == k
        if m.sum() < 2:
            continue
        present[k] = True
        mu[k] = X[m].mean(0)
        var[k] = X[m].var(0) + 0.05 * gv
    return mu, var, present


def gnb_loglik(model, X):
    mu, var, present = model
    ll = -0.5 * (np.log(2 * np.pi * var)[None] + (X[:, None, :] - mu[None]) ** 2 / var[None]).sum(-1)
    ll[:, ~present] = -1e9
    return ll


def fit_lr(X, y, K, lam=1e-3, iters=500, step=0.05, balanced=True):
    n, d = X.shape
    Xb = np.hstack([X, np.ones((n, 1))])
    Y = np.eye(K)[y]
    counts = np.bincount(y, minlength=K).astype(float)
    w = 1.0 / np.maximum(counts[y], 1) if balanced else np.ones(n)
    w = w / w.sum()
    W = np.zeros((d + 1, K))
    m = np.zeros_like(W); v = np.zeros_like(W)
    reg = np.ones((d + 1, 1)); reg[-1] = 0
    for it in range(1, iters + 1):
        Z = Xb @ W
        Z -= Z.max(1, keepdims=True)
        P = np.exp(Z); P /= P.sum(1, keepdims=True)
        G = Xb.T @ ((P - Y) * w[:, None]) + lam * W * reg
        m = 0.9 * m + 0.1 * G; v = 0.999 * v + 0.001 * G * G
        W -= step * (m / (1 - 0.9 ** it)) / (np.sqrt(v / (1 - 0.999 ** it)) + 1e-8)
    absent = counts == 0
    return W, absent


def lr_logp(model, X):
    W, absent = model
    Z = np.hstack([X, np.ones((len(X), 1))]) @ W
    Z[:, absent] = -1e9
    Z -= Z.max(1, keepdims=True)
    return Z - np.log(np.exp(Z).sum(1, keepdims=True))


def loso(X, y, s, K, method="lr", mask=None):
    """Leave-one-session-out predictions (log-scores per class) for every row in mask."""
    mask = np.ones(len(y), bool) if mask is None else mask
    out = np.full((len(y), K), np.nan)
    for sess in np.unique(s):
        tr = mask & (s != sess)
        te = mask & (s == sess)
        if te.sum() == 0:
            continue
        Xtr, Xte = standardize(X[tr], X[te])
        if method == "gnb":
            model = fit_gnb(Xtr, y[tr], K)
            out[te] = gnb_loglik(model, Xte)
        else:
            model = fit_lr(Xtr, y[tr], K)
            out[te] = lr_logp(model, Xte)
    return out


def metrics(y, pred, K, names, mask):
    yy, pp = y[mask], pred[mask]
    conf = np.zeros((K, K), int)
    for a, b in zip(yy, pp):
        conf[a, b] += 1
    rec = {names[k]: (round(conf[k, k] / conf[k].sum(), 3) if conf[k].sum() else None) for k in range(K)}
    prec = {names[k]: (round(conf[k, k] / conf[:, k].sum(), 3) if conf[:, k].sum() else None) for k in range(K)}
    present = [k for k in range(K) if conf[k].sum()]
    bal = float(np.mean([conf[k, k] / conf[k].sum() for k in present]))
    return dict(n=int(mask.sum()), accuracy=round(float((yy == pp).mean()), 3), balanced_accuracy=round(bal, 3),
                recall=rec, precision=prec, confusion=conf.tolist())


# --- The opening -> Latifa transition --------------------------------------

OPENING_KEYS = ["d10", "d11", "d12", "d13", "d14", "t10", "t12", "t13"]


def opening_end_rules(key: str) -> dict:
    """Causal rules on the 100 ms levels, given the opening's start (truth
    tasbih time, i.e. assuming the opening itself was found): the first time
    the room is DROP dB under the opening's own median level (its first
    LEVEL_S seconds) for `need` of the last `window` seconds (the picker's
    rule is 15 dB, 4 of 5 s, level from the first 10 s), and a variant on
    the 1-second voice share."""
    calls = {s: t for t, s, _ in C.truth_calls(key)}
    t0, t1 = calls["tasbih"], calls["latifa-1"]
    fr = np.load(C.OUT_DIR / "frames" / f"{key}.npz")
    db = fr["db"]
    sec_max = db[:len(db) // 10 * 10].reshape(-1, 10).max(1)   # the picker's per-second loudest frame
    out = {"truth_tasbih": t0, "truth_latifa1": t1, "rules": {}}
    for drop, need, window, level_s in ((15, 4, 5, 10), (15, 2, 2, 10), (12, 2, 3, 8), (20, 2, 2, 8), (10, 3, 3, 8)):
        start = int(t0)
        level = float(np.median(sec_max[start:start + level_s]))
        hit = None
        for s in range(start + level_s, min(len(sec_max), start + 120)):
            recent = sec_max[s - window + 1:s + 1]
            if (recent < level - drop).sum() >= need:
                hit = s + 1   # known at the end of this second
                break
        out["rules"][f"drop{drop}_{need}of{window}_lvl{level_s}"] = None if hit is None else round(hit - t1, 1)
    return out


# --- A causal forward filter over the order --------------------------------

def forward_filter(logp: np.ndarray, start_state: int, durations: dict, names: list[str]) -> np.ndarray:
    """P(type_t | sound up to t) with the programme's order as a left-to-right
    model: waiting <-> bayan -> opening -> latifa -> muraqaba -> shajra -> {silence,
    bayan-after, dua}; self-loop probabilities from typical durations."""
    K = len(names)
    T = np.full((K, K), 0.0)
    idx = {n: i for i, n in enumerate(names)}
    # the opening may turn out to have been a Bayan's start (a false start): it can go back
    allowed = {
        "waiting": {"bayan": 0.45, "opening": 0.45, "latifa": 0.1}, "bayan": {"waiting": 0.7, "opening": 0.3},
        "opening": {"latifa": 0.7, "waiting": 0.15, "bayan": 0.15},
        "latifa": {"muraqaba": 1.0}, "muraqaba": {"shajra": 1.0}, "shajra": {"silence": 0.5, "bayan-after": 0.3, "dua": 0.2},
        "silence": {"bayan-after": 0.7, "dua": 0.3}, "bayan-after": {"silence": 0.7, "dua": 0.3}, "dua": {"silence": 1.0},
    }
    for a, nxt in allowed.items():
        stay = 1.0 - 1.0 / durations[a]
        T[idx[a], idx[a]] = stay
        for b, share in nxt.items():
            T[idx[a], idx[b]] = (1 - stay) * share
    alpha = np.full(K, 1e-6)
    alpha[start_state] = 1.0
    alpha /= alpha.sum()
    post = np.zeros((len(logp), K))
    lik = np.exp(np.clip(logp - logp.max(1, keepdims=True), -50, 0))
    for t in range(len(logp)):
        alpha = (alpha @ T) * (lik[t] ** 0.5 + 1e-12)   # tempered: seconds are not independent
        alpha /= alpha.sum()
        post[t] = alpha
    return post


def main() -> None:
    X, y, s, t, names = load()
    K = len(C.TYPES)
    results = {"feature_names": names, "types": C.TYPES, "sessions": C.KEYS, "subsets": SUBSETS}
    sound = X[:, names.index("zero_frac")] < 0.5
    print(f"{len(y)} seconds; with sound {sound.sum()}")
    counts = {C.TYPES[k]: [int(((y == k) & (s == i)).sum()) for i in range(len(C.KEYS))] for k in range(K)}
    results["seconds_per_type_per_session"] = counts
    results["digital_silence_share_per_type"] = {C.TYPES[k]: round(float((~sound[y == k]).mean()), 3) for k in range(K) if (y == k).any()}
    print("digital-zero share per type:", results["digital_silence_share_per_type"])
    results["models"] = {}
    best_logp = None
    for subset in ("level", "level+rhythm", "all"):
        cols = [names.index(n) for n in SUBSETS[subset]]
        for method in ("gnb", "lr"):
            for scope, mask in (("all_seconds", np.ones(len(y), bool)), ("sound_only", sound)):
                logp = loso(X[:, cols], y, s, K, method, mask)
                pred = np.where(mask, np.nanargmax(np.nan_to_num(logp, nan=-1e18), 1), -1)
                m = metrics(y, pred, K, C.TYPES, mask)
                m["per_session_accuracy"] = {C.KEYS[i]: round(float((pred[mask & (s == i)] == y[mask & (s == i)]).mean()), 3)
                                             for i in range(len(C.KEYS)) if (mask & (s == i)).any()}
                results["models"][f"{subset}/{method}/{scope}"] = m
                print(f"{subset:13} {method:4} {scope:12} acc {m['accuracy']:.3f} bal {m['balanced_accuracy']:.3f}  recall "
                      + " ".join(f"{k[:5]}={v if v is not None else '-'}" for k, v in m["recall"].items()))
                if subset == "all" and method == "lr" and scope == "all_seconds":
                    best_logp = logp
    # Latifa vs Muraqaba vs Shajra only (3-way), LR on all features
    cols = [names.index(n) for n in SUBSETS["all"]]
    three = [C.TYPES.index(n) for n in ("latifa", "muraqaba", "shajra")]
    for scope, extra in (("all_seconds", np.ones(len(y), bool)), ("sound_only", sound)):
        mask = np.isin(y, three) & extra
        yy = np.array([three.index(v) if v in three else 0 for v in y])
        logp = loso(X[:, cols], yy, s, 3, "lr", mask)
        pred = np.where(mask, np.nanargmax(np.nan_to_num(logp, nan=-1e18), 1), -1)
        m = metrics(yy, pred, 3, ["latifa", "muraqaba", "shajra"], mask)
        m["per_session_accuracy"] = {C.KEYS[i]: round(float((pred[mask & (s == i)] == yy[mask & (s == i)]).mean()), 3)
                                     for i in range(len(C.KEYS)) if (mask & (s == i)).any()}
        results["models"][f"latifa_muraqaba_shajra/lr/{scope}"] = m
        print(f"L/M/S 3-way {scope}: acc {m['accuracy']} bal {m['balanced_accuracy']} recall {m['recall']} per-session {m['per_session_accuracy']}")
    # Feature ranking: univariate LOSO separability (Fisher ratio) latifa vs muraqaba on sound seconds
    fis = {}
    for j, n in enumerate(names):
        a = X[(y == C.TYPES.index("latifa")) & sound, j]; b = X[(y == C.TYPES.index("muraqaba")) & sound, j]
        fis[n] = round(float((a.mean() - b.mean()) ** 2 / (a.var() + b.var() + 1e-9)), 3)
    results["fisher_latifa_vs_muraqaba_sound"] = dict(sorted(fis.items(), key=lambda kv: -kv[1]))
    # Opening -> Latifa transition
    trans = {}
    for key in OPENING_KEYS:
        trans[key] = opening_end_rules(key)
    # ...from the LOSO classifier's posterior: first second after the opening's start where
    # P(latifa) is the best class for k seconds running (no knowledge of the opening needed beyond its start)
    for key in OPENING_KEYS:
        i = C.KEYS.index(key)
        rows = np.where(s == i)[0]
        lp = best_logp[rows]
        t0 = trans[key]["truth_tasbih"]; t1 = trans[key]["truth_latifa1"]
        best = np.argmax(lp, 1)
        lat = C.TYPES.index("latifa")
        for k in (1, 3, 5):
            hit = None
            for j in range(int(t0) + k, min(len(best), int(t0) + 150)):
                if (best[j - k + 1:j + 1] == lat).all():
                    hit = j + 1
                    break
            trans[key][f"classifier_latifa_best_{k}s"] = None if hit is None else round(hit - t1, 1)
    results["opening_to_latifa"] = trans
    print("opening -> 1st Latifa (detected - truth, s):")
    for key, v in trans.items():
        print(f"  {key}: rules {v['rules']} | classifier " + " ".join(f"{k[-2:]}={v[k]}" for k in v if k.startswith("classifier")))
    np.savez_compressed(C.OUT_DIR / "results" / "segment_lr_loso.npz", session=s.astype(np.int8), t=t, type=y.astype(np.int8),
                        logp=best_logp.astype(np.float32), sessions=np.array(C.KEYS), types=np.array(C.TYPES))
    run_filter(results, best_logp, y, s)
    C.jdump(results, C.OUT_DIR / "results" / "segment_models.json")


def run_filter(results: dict, best_logp: np.ndarray, y: np.ndarray, s: np.ndarray) -> None:
    """Forward filter over the order (causal), from the LOSO LR log-posteriors."""
    K = len(C.TYPES)
    dur = {"waiting": 600, "bayan": 500, "opening": 25, "latifa": 1500, "muraqaba": 950, "shajra": 55,
           "silence": 200, "bayan-after": 700, "dua": 25}
    ff = {}
    filt_pred = np.full(len(y), -1)
    for i, key in enumerate(C.KEYS):
        rows = np.where(s == i)[0]
        start = C.TYPES.index("latifa") if key == "t9" else C.TYPES.index("waiting")
        post = forward_filter(best_logp[rows], start, dur, C.TYPES)
        pred = post.argmax(1)
        filt_pred[rows] = pred
        acc = float((pred == y[rows]).mean())
        raw = float((np.argmax(best_logp[rows], 1) == y[rows]).mean())
        entry = dict(raw_accuracy=round(raw, 3), filtered_accuracy=round(acc, 3))
        calls = {st: tt for tt, st, _ in C.truth_calls(key)}
        # stage boundaries found by the filter: first second the filtered argmax enters each type
        for ty, truth_key in (("opening", "tasbih"), ("latifa", "latifa-1"), ("muraqaba", "ahadiyat"), ("shajra", "shajra")):
            if truth_key not in calls:
                continue
            k = C.TYPES.index(ty)
            hits = np.where(pred == k)[0]
            entry[f"{ty}_first_entry_delta"] = None if not len(hits) else round(float(hits[0] + 1 - calls[truth_key]), 1)
            # the first entry that then holds for 10 s (what a follower would post)
            held = [h for h in hits if h + 10 <= len(pred) and (pred[h:h + 10] == k).all()]
            entry[f"{ty}_held10_delta"] = None if not held else round(float(held[0] + 10 - calls[truth_key]), 1)
        ff[key] = entry
    m = metrics(y, filt_pred, K, C.TYPES, np.ones(len(y), bool))
    results["forward_filter"] = dict(durations=dur, per_session=ff, overall=m)
    print("forward filter (causal, order-constrained):")
    for key, e in ff.items():
        print("  ", key, json.dumps(e))
    print(f"  overall acc {m['accuracy']} bal {m['balanced_accuracy']} recall {m['recall']}")


if __name__ == "__main__":
    import sys
    if "--filter-only" in sys.argv:
        res = json.load(open(C.OUT_DIR / "results" / "segment_models.json", encoding="utf-8"))
        d = np.load(C.OUT_DIR / "results" / "segment_lr_loso.npz")
        run_filter(res, d["logp"].astype(np.float64), d["type"].astype(int), d["session"].astype(int))
        C.jdump(res, C.OUT_DIR / "results" / "segment_models.json")
    else:
        main()
