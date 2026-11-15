"""Evaluates the opening scan (opening_scan.py): how soon after the Tasbih
begins, and with how many false alarms elsewhere, each kind of evidence
recognises the opening:
  closed set   the opening's fixed texts scored by Whisper small (Urdu and Arabic prompts) against "موسیقی";
  embedding    cosine similarity of the window's mean-pooled encoder output to other days' opening starts (LOSO);
  mfcc-dtw     the other days' first 4 s of the Tasbih found inside the window (subsequence DTW, LOSO);
  voice-run    sound only: a run of loud voice after a silence that ends 15-40 s later in a drop (the opening's
               length) - known only at its end, i.e. it places the 1st Latifa and the opening together.

    python opening_eval.py   -> follower-data/results/opening_eval.json
"""
from __future__ import annotations

import numpy as np

import common as C
from call_identity import dtw_batch, mfcc

OPEN = C.OUT_DIR / "opening"


def load():
    """The scanned windows of the 10 labelled recordings, plus b10 (a Bayan-only
    recording, all negatives) when it has been scanned."""
    data = {}
    for key in C.KEYS + ["b10"]:
        if not (OPEN / f"windows_{key}.npz").exists():
            continue
        d = np.load(OPEN / f"windows_{key}.npz")
        labelled = key in C.TIMELINES
        calls = {s: t for t, s, _ in C.truth_calls(key)} if labelled else {}
        st = d["start"]
        ty = C.type_at(key, st + 2.5) if labelled else np.full(len(st), C.TYPES.index("bayan"))
        data[key] = dict(start=st, ur=d["ur"], ar=d["ar"], ref=d["ref"], emb=d["emb_mean"].astype(np.float32),
                         t_encode=d["t_encode"], type=ty, tasbih=calls.get("tasbih"), latifa1=calls.get("latifa-1"))
    return data


def labels(w: dict) -> tuple[np.ndarray, np.ndarray]:
    st = w["start"]
    if w["tasbih"] is None:
        return np.zeros(len(st), bool), np.zeros(len(st), bool)
    # windows that hold the Tasbih's first words (it lasts 6.5-12.7 s)
    pos = (st >= w["tasbih"] - 1.5) & (st <= w["tasbih"] + 1.5)
    inside = (st >= w["tasbih"] - 4.5) & (st <= (w["latifa1"] or w["tasbih"] + 30) + 1.0)
    return pos, inside


def sweep(data: dict, scores: dict, name: str) -> dict:
    allpos, allneg = [], []
    for key, w in data.items():
        pos, inside = labels(w)
        allpos.append(scores[key][pos]); allneg.append(scores[key][~inside])
    pos = np.concatenate(allpos); neg = np.concatenate(allneg)
    ranks = np.argsort(np.argsort(np.concatenate([pos, neg]))) + 1
    auc = (ranks[:len(pos)].sum() - len(pos) * (len(pos) + 1) / 2) / (len(pos) * len(neg))
    rows = []
    for th in np.quantile(np.concatenate([pos, neg]), [0.9, 0.95, 0.98, 0.99, 0.995, 0.998, 0.999]).tolist() + [float(neg.max()) + 1e-6]:
        found, lat, fa_events, fa_windows = 0, [], 0, 0
        for key, w in data.items():
            s, st = scores[key], w["start"]
            _, inside = labels(w)
            hits = st[(s >= th) & ~inside]
            fa_windows += len(hits)
            last = -1e9
            for h in hits:
                if h - last > 20:
                    fa_events += 1
                last = h
            if w["tasbih"] is not None:
                ok = np.where((s >= th) & (st >= w["tasbih"] - 4.5) & (st <= w["tasbih"] + 20))[0]
                if len(ok):
                    found += 1
                    lat.append(float(st[ok[0]] + 5.0 - w["tasbih"]))
        rows.append(dict(threshold=round(th, 3), openings_found=found, median_latency=round(float(np.median(lat)), 1) if lat else None,
                         latencies=[round(v, 1) for v in lat], false_alarm_events=fa_events, false_alarm_windows=fa_windows))
    return dict(method=name, auc=round(float(auc), 4), n_pos=len(pos), n_neg=len(neg),
                pos_median=round(float(np.median(pos)), 3), neg_p99=round(float(np.percentile(neg, 99)), 3),
                neg_max=round(float(neg.max()), 3), sweep=rows)


def voice_runs(key: str) -> list[dict]:
    """Runs of loud voice (per-second loudest frame >= 55 dB, >= 50% voiced 10 ms
    frames or the opening's level) after >= 8 s with no such second; a run ends at
    the first 2 s in a row under (the median of its first 10 s - 15 dB)."""
    sec = np.load(C.OUT_DIR / "seconds" / f"{key}.npz")
    X, names = sec["X"], list(sec["names"])
    dbmax, voiced = X[:, names.index("db_max")], X[:, names.index("voiced")]
    loud = (dbmax >= 55) & (voiced >= 0.3)
    runs, s, n = [], 0, len(loud)
    while s < n:
        if loud[s] and (s < 8 or not loud[max(0, s - 8):s].any()):
            level = []
            e = s
            while e < n:
                level.append(dbmax[e])
                med = float(np.median(level[:10]))
                if e - s >= 5 and dbmax[e] < med - 15 and e + 1 < n and dbmax[e + 1] < med - 15:
                    break
                if e - s > 600:
                    break
                e += 1
            runs.append(dict(start=s, end=e, length=e - s))
            s = e + 1
        else:
            s += 1
    return runs


def burst_level() -> dict:
    """On the burst clips (events.json + whisper_<key>.npz, the live finder's
    bursts): the opening texts' scores of the burst that starts each opening
    vs every other burst."""
    from call_detector import load_rows
    rows = load_rows()
    out = {"opening_bursts": [], "others": {}}
    for prompt in ("ur", "ar"):
        col = f"opening_{prompt}"
        op, other = [], []
        for r in rows:
            calls = {s: t for t, s, _ in C.truth_calls(r["key"])}
            sc = r[col][0] - r["scores"]["x-music"]
            if "tasbih" in calls and -4.0 <= r["t"] - calls["tasbih"] <= 3.0 and "live" in r["sources"]:
                op.append([r["key"], r["t"], round(float(sc), 3), round(float(r[col][0]), 3)])
            elif "live" in r["sources"]:
                other.append((round(float(sc), 3), r["key"], r["t"], r.get("type")))
        other.sort(reverse=True)
        out["opening_bursts"].append({prompt: op})
        out["others"][prompt] = dict(n=len(other), top5=other[:5],
                                     n_above_min_opening=sum(o[0] >= min(v[2] for v in op) for o in other) if op else None)
    return out


def main() -> None:
    data = load()
    out = {"windows": {k: int(len(w["start"])) for k, w in data.items()}, "methods": {}}
    # closed set
    for prompt in ("ur", "ar"):
        out["methods"][f"closed_tasbih_{prompt}"] = sweep(data, {k: w[prompt][:, 0] - w["ref"][:, 0] for k, w in data.items()}, f"o-tasbih ({prompt}) - x-music")
    out["methods"]["closed_tasbih_raw_ar"] = sweep(data, {k: w["ar"][:, 0] for k, w in data.items()}, "o-tasbih (ar) raw")
    # embedding kNN (LOSO): similarity to other sessions' opening-start windows
    emb = {}
    for key, w in data.items():
        e = w["emb"] / (np.linalg.norm(w["emb"], axis=1, keepdims=True) + 1e-9)
        refs = []
        for k2, w2 in data.items():
            if k2 == key or w2["tasbih"] is None:
                continue
            pos, _ = labels(w2)
            e2 = w2["emb"][pos]
            refs.append(e2 / (np.linalg.norm(e2, axis=1, keepdims=True) + 1e-9))
        R = np.vstack(refs)
        emb[key] = (e @ R.T).max(1)
    out["methods"]["embedding_knn"] = sweep(data, emb, "max cosine to other days' opening starts")
    # MFCC subsequence DTW (LOSO): other days' first 4 s of the Tasbih inside the window
    templates = {}
    for key, w in data.items():
        if w["tasbih"] is not None:
            x = C.load_wav(key)
            templates[key] = mfcc(x[int(w["tasbih"] * C.RATE):int((w["tasbih"] + 4.0) * C.RATE)])
    dtw = {}
    for key, w in data.items():
        x = C.load_wav(key)
        others = [templates[k] for k in templates if k != key]
        vals = np.zeros(len(w["start"]))
        for i, s in enumerate(w["start"]):
            q = mfcc(x[int(s * C.RATE):int((s + 5.0) * C.RATE)])
            vals[i] = -dtw_batch(q, others, subsequence=True).min()
        dtw[key] = vals
        print("dtw", key, flush=True)
    out["methods"]["mfcc_dtw"] = sweep(data, dtw, "- min subsequence DTW distance to other days' Tasbih (4 s)")
    # fusion of the three (z-scored over all windows)
    def z(d):
        allv = np.concatenate(list(d.values()))
        return {k: (v - allv.mean()) / (allv.std() + 1e-9) for k, v in d.items()}
    zc = z({k: w["ar"][:, 0] - w["ref"][:, 0] for k, w in data.items()}); ze = z(emb); zd = z(dtw)
    out["methods"]["fusion"] = sweep(data, {k: zc[k] + ze[k] + zd[k] for k in data}, "z(closed ar) + z(embedding) + z(dtw)")
    # voice runs (sound only)
    vr = {}
    for key in C.KEYS:
        calls = {s: t for t, s, _ in C.truth_calls(key)}
        runs = voice_runs(key)
        cands = [r for r in runs if 15 <= r["length"] <= 40]
        rows = []
        for r in cands:
            ty = C.TYPES[int(C.type_at(key, np.array([r["start"] + 1.0]))[0])]
            rows.append(dict(start=r["start"], end=r["end"], length=r["length"], type_at_start=ty,
                             is_opening=bool("tasbih" in calls and abs(r["start"] - calls["tasbih"]) <= 6),
                             known_minus_latifa1=round(r["end"] + 2 - calls["latifa-1"], 1) if "latifa-1" in calls and abs(r["start"] - calls.get("tasbih", -99)) <= 6 else None))
        vr[key] = dict(runs_total=len(runs), candidates_15_40s=rows,
                       opening=[dict(start=r["start"], length=r["length"]) for r in runs if "tasbih" in calls and abs(r["start"] - calls["tasbih"]) <= 6])
    out["voice_runs"] = vr
    out["encode_seconds_median"] = round(float(np.median(np.concatenate([w["t_encode"] for w in data.values()]))), 3)
    out["burst_level"] = burst_level()
    print("burst level:", out["burst_level"])
    C.jdump(out, C.OUT_DIR / "results" / "opening_eval.json")
    for name, m in out["methods"].items():
        best = max(m["sweep"], key=lambda r: (r["openings_found"] - r["false_alarm_events"], -r["false_alarm_events"]))
        zero = [r for r in m["sweep"] if r["false_alarm_events"] == 0]
        z0 = zero[0] if zero else None
        print(f"{name:22} AUC {m['auc']:.3f}  pos med {m['pos_median']:.2f} neg p99 {m['neg_p99']:.2f} max {m['neg_max']:.2f} | "
              f"best: found {best['openings_found']}/8 lat {best['median_latency']} FA {best['false_alarm_events']} | "
              f"zero-FA: found {z0['openings_found'] if z0 else '-'} lat {z0['median_latency'] if z0 else '-'} {z0['latencies'] if z0 else ''}")
    for key, v in vr.items():
        print(key, "voice runs", v["runs_total"], "15-40 s:", [(r["start"], r["length"], r["type_at_start"], r["is_opening"], r["known_minus_latifa1"]) for r in v["candidates_15_40s"]],
              "opening run:", v["opening"])


if __name__ == "__main__":
    main()
