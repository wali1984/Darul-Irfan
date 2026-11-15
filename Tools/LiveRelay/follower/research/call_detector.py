"""Part (b): calls vs non-call bursts. Every burst the live finder reports
(follower-data/bursts/events.json) with its acoustic features and the
picker's Whisper-small closed-set scores (whisper_<key>.npz): how well does a
learned detector (leave-one-session-out logistic regression, numpy) separate
calls from non-calls; and how does the picker's own judge() do on the same
bursts when it is in the right stage (no cascade)?

    python call_detector.py   -> follower-data/results/call_detector.json
"""
from __future__ import annotations

import json

import numpy as np

import common as C
from seg_models import fit_lr, lr_logp, standardize

AP = C.picker_module()
PK = [k for k, _ in AP.PHRASES]
STAGE_PHRASES = [k for k in PK if not k.startswith("x-")]
ACOUSTIC = ["peak3", "over3", "voiced3", "dur", "pre_zero", "pre_db", "post_db", "voicing", "voiced_share",
            "centroid", "flatness", "zcr", "bg"]
CLOSED = ["best", "x_music", "x_allah", "best_minus_music", "best_minus_allah", "lead", "entropy"]


def load_rows(keys=C.KEYS) -> list[dict]:
    ev = json.load(open(C.OUT_DIR / "bursts" / "events.json", encoding="utf-8"))
    rows = []
    for key in keys:
        mine = [r for r in ev if r["key"] == key]
        w = np.load(C.OUT_DIR / "bursts" / f"whisper_{key}.npz")
        assert len(w["t"]) == len(mine) and np.allclose(w["t"], [r["t"] for r in mine], atol=0.01)
        for i, r in enumerate(mine):
            r = dict(r)
            r["scores"] = {k: float(v) for k, v in zip(PK, w["scores"][i])}
            r["opening_ur"] = w["opening_ur"][i].tolist()
            r["opening_ar"] = w["opening_ar"][i].tolist()
            r["t_encode"] = float(w["t_encode"][i]); r["t_align"] = float(w["t_align"][i])
            r["_emb"] = {k: w[k][i].astype(np.float32) for k in ("emb_mean", "emb_call", "emb_att", "emb_max")}
            rows.append(r)
    return rows


def closed_features(sc: dict) -> dict:
    st = np.array([sc[k] for k in STAGE_PHRASES])
    order = np.sort(st)[::-1]
    p = np.exp(st - st.max()); p /= p.sum()
    return dict(best=float(order[0]), x_music=sc["x-music"], x_allah=sc["x-allah"],
                best_minus_music=float(order[0] - sc["x-music"]), best_minus_allah=float(order[0] - sc["x-allah"]),
                lead=float(order[0] - order[1]), entropy=float(-(p * np.log(p + 1e-12)).sum()))


_GAPS = None


def since_ratio(r: dict) -> float:
    """Time since the stage under way began, over the median time that stage
    lasts in the OTHER sessions of the same kind (Daily / Tahajjud): a call is
    due near 1.0. 0 outside the Zikr."""
    global _GAPS
    if _GAPS is None:
        _GAPS = json.load(open(C.OUT_DIR / "stage_durations.json", encoding="utf-8"))["per_session"]
    if not r.get("next_stage") or r.get("since_stage") is None:
        return 0.0
    vals = [g["gap"] for k, s in _GAPS.items() if k != r["key"] and k[0] == r["key"][0]
            for g in s["gaps"] if g["to"] == r["next_stage"]]
    return float(r["since_stage"] / np.median(vals)) if vals else 0.0


TIMING = ["since_ratio"]


def matrix(rows: list[dict], names: list[str]) -> np.ndarray:
    out = []
    for r in rows:
        f = dict(r)
        f["since_ratio"] = since_ratio(r) if "since_ratio" in names else 0.0
        f["dur"] = r.get("live_dur", r.get("offline_dur") or 0.0) or 0.0
        f.update(closed_features(r["scores"]))
        f.update({"s:" + k: v for k, v in r["scores"].items()})
        out.append([float(f[n]) for n in names])
    return np.array(out)


def auc(y: np.ndarray, s: np.ndarray) -> float:
    pos, neg = s[y == 1], s[y == 0]
    if not len(pos) or not len(neg):
        return float("nan")
    ranks = np.argsort(np.argsort(np.concatenate([pos, neg]))) + 1
    return float((ranks[:len(pos)].sum() - len(pos) * (len(pos) + 1) / 2) / (len(pos) * len(neg)))


def pr_table(y, s, thresholds=(0.1, 0.3, 0.5, 0.7, 0.9, 0.95)):
    rows = []
    for th in thresholds:
        tp = int(((s >= th) & (y == 1)).sum()); fp = int(((s >= th) & (y == 0)).sum()); fn = int(((s < th) & (y == 1)).sum())
        rows.append(dict(threshold=th, tp=tp, fp=fp, fn=fn, precision=round(tp / max(tp + fp, 1), 3), recall=round(tp / max(tp + fn, 1), 3)))
    # best recall at precision >= 0.95 / 0.99 / 1.0
    order = np.argsort(-s)
    tp = np.cumsum(y[order] == 1); fp = np.cumsum(y[order] == 0)
    prec = tp / np.arange(1, len(s) + 1); rec = tp / max((y == 1).sum(), 1)
    extra = {}
    for p in (0.9, 0.95, 0.99, 1.0):
        ok = np.where(prec >= p)[0]
        extra[f"recall_at_precision_{p}"] = round(float(rec[ok].max()), 3) if len(ok) else 0.0
    return rows, extra


def picker_judge_baseline(rows: list[dict]) -> dict:
    """The picker's judge() with the stage the truth says is under way (as if
    every earlier call had been taken): on each live primary call burst, and
    on each non-call burst that passes the gates (static + min gap + under
    calls) - what would it have posted?"""
    res = {"calls": {"right": 0, "refused": 0, "wrong": 0, "detail": []}, "noncalls": {"refused": 0, "posted": 0, "detail": []}}
    for r in rows:
        if "live" not in r["sources"] or r["key"] == "t9" and r["t"] < 189:
            continue
        stage_now = r.get("stage_now", "")
        if r["call_stage"] and r["primary"]:
            # the stage under way just before the call
            prev = [(t, s) for t, s in C.stage_timeline(r["key"]) if t < r["call_t"] - 0.05]
            stage_now = prev[-1][1] if prev else ""
            if stage_now == r["call_stage"]:
                continue   # the stage's call said again (t14: the 1st Latifa's call repeated when the sound arrived)
        if stage_now in ("", "waiting", "bayan", "bayan-after", "silence", "dua") or stage_now in C.OPENING:
            at = 0 if stage_now in C.OPENING else -1
        else:
            at = AP.position(stage_now)
        if at < 0:
            continue
        if r["call_stage"] and r["primary"]:
            stage, why = AP.judge(r["scores"], at)
            want = "raabta" if r["call_stage"] == "raabta" else r["call_stage"]
            if stage is None:
                res["calls"]["refused"] += 1
                res["calls"]["detail"].append([r["key"], r["call_stage"], "refused", why[:90]])
            elif stage == want:
                res["calls"]["right"] += 1
            else:
                res["calls"]["wrong"] += 1
                res["calls"]["detail"].append([r["key"], r["call_stage"], f"gave {stage}", why[:90]])
        elif not r["call_stage"] and r["gate_static"] and r.get("min_gap_ok") and r["under_calls_ok"]:
            stage, why = AP.judge(r["scores"], at)
            if stage is None:
                res["noncalls"]["refused"] += 1
            else:
                res["noncalls"]["posted"] += 1
                res["noncalls"]["detail"].append([r["key"], r["t"], r["type"], f"would post {stage}", why[:90]])
    return res


def main() -> None:
    rows = [r for r in load_rows() if "live" in r["sources"]]
    for r in rows:
        r.pop("_emb", None)
    sess = np.array([C.KEYS.index(r["key"]) for r in rows])
    label = np.array([1 if r["primary"] else (0 if not r["call_stage"] else -1) for r in rows])
    keep = label >= 0
    out = {"n_live_bursts": len(rows), "n_primary_calls": int((label == 1).sum()), "n_noncalls": int((label == 0).sum()),
           "n_secondary_excluded": int((label == -1).sum()), "feature_sets": {}}
    print(out)
    sets = {"acoustic": ACOUSTIC, "closed_set": CLOSED, "closed_set+raw17": CLOSED + ["s:" + k for k in PK],
            "acoustic+closed": ACOUSTIC + CLOSED, "acoustic+closed+timing": ACOUSTIC + CLOSED + TIMING,
            "acoustic+timing": ACOUSTIC + TIMING}
    gated = np.array([r["gate_static"] for r in rows])
    saved = {}
    zikr = np.array([r.get("type") in ("latifa", "muraqaba", "shajra", "opening") for r in rows])
    for scope, mask in (("all_live_bursts", keep), ("static_gate_passed", keep & gated), ("zikr_time_gated", keep & gated & zikr)):
        for name, cols in sets.items():
            Xall = matrix(rows, cols)
            prob = np.full(len(rows), np.nan)
            for s in np.unique(sess):
                tr = mask & (sess != s); te = sess == s   # every burst of the held-out session gets a probability
                if not (mask & te).any():
                    continue
                Xtr, Xte = standardize(Xall[tr], Xall[te])
                model = fit_lr(Xtr, label[tr], 2, lam=1e-2, iters=800, balanced=True)
                prob[te] = np.exp(lr_logp(model, Xte))[:, 1]
            y, p = label[mask], prob[mask]
            if scope == "all_live_bursts":
                saved[name] = prob.copy()
            table, extra = pr_table(y, p)
            entry = dict(auc=round(auc(y, p), 4), n_pos=int((y == 1).sum()), n_neg=int((y == 0).sum()), table=table, **extra)
            # misses at 0.5 and false alarms at 0.5
            entry["missed_calls_at_0.5"] = [[rows[i]["key"], rows[i]["call_stage"], round(float(prob[i]), 2)]
                                            for i in np.where(mask & (label == 1) & (prob < 0.5))[0]]
            entry["false_alarms_at_0.5"] = [[rows[i]["key"], rows[i]["t"], rows[i]["type"], round(float(prob[i]), 2)]
                                            for i in np.where(mask & (label == 0) & (prob >= 0.5))[0]]
            out["feature_sets"][f"{scope}/{name}"] = entry
            print(f"{scope:20} {name:16} AUC {entry['auc']:.3f}  R@P.95 {extra['recall_at_precision_0.95']}  "
                  f"R@P.99 {extra['recall_at_precision_0.99']}  R@P1 {extra['recall_at_precision_1.0']}  "
                  f"@0.5 P {table[2]['precision']} R {table[2]['recall']}")
    # per-burst LOSO probabilities (trained on all live bursts minus secondary ones), for follower prototypes
    np.savez_compressed(C.OUT_DIR / "results" / "call_detector_loso.npz", key=np.array([r["key"] for r in rows]),
                        t=np.array([r["t"] for r in rows]), label=label, call_stage=np.array([r["call_stage"] for r in rows]),
                        gate_static=gated, **{"p_" + k.replace("+", "_"): v for k, v in saved.items()})
    # univariate separations
    uni = {}
    Xall = matrix(rows, ACOUSTIC + CLOSED + TIMING)
    for j, n in enumerate(ACOUSTIC + CLOSED + TIMING):
        uni[n] = dict(auc=round(auc(label[keep], Xall[keep, j]), 3),
                      call_median=round(float(np.median(Xall[label == 1, j])), 3),
                      noncall_median=round(float(np.median(Xall[label == 0, j])), 3))
    out["univariate"] = uni
    print("univariate AUC:", {k: v["auc"] for k, v in uni.items()})
    base = picker_judge_baseline(rows)
    out["picker_judge_right_state"] = base
    print("picker judge with the right stage: calls", {k: v for k, v in base["calls"].items() if k != "detail"},
          "non-calls past the gates", {k: v for k, v in base["noncalls"].items() if k != "detail"})
    for d in base["calls"]["detail"]:
        print("   call:", d)
    for d in base["noncalls"]["detail"]:
        print("   non-call:", d)
    C.jdump(out, C.OUT_DIR / "results" / "call_detector.json")


if __name__ == "__main__":
    main()
