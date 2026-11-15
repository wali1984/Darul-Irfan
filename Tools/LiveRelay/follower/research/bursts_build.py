"""Part (b) data: every burst the live picker's own burst finder (audio_picker.Bursts)
finds in each recording, the bursts in ground-truth/<key>-bursts.json, the truth's
listed non-call bursts and the truth calls themselves, labelled against the truth,
with cheap acoustic features. Whisper scores/embeddings are added by
whisper_bursts.py.

    python bursts_build.py      -> follower-data/bursts/events.json (+ events.npz)
"""
from __future__ import annotations

import numpy as np

import common as C

AP = C.picker_module()
REL_BEFORE, REL_AFTER = -3.5, 3.0   # a burst at tb is about call tc if tb - tc is in this range
SAME = 0.15                          # clips this close are the same clip


def live_bursts(db: np.ndarray) -> list[dict]:
    """The live finder over the 100 ms levels, frame by frame as Picker._one_frame feeds it."""
    finder = AP.Bursts()
    told = []
    for i, v in enumerate(db):
        out = finder.push(round(i * 0.1, 1), float(v))
        if out is not None:
            out["told_at"] = round(i * 0.1 + 0.1, 1)
            told.append(out)
    rows = []
    for b in told:
        dur = b.get("dur", len(b["levels"]) / 10)
        rows.append(dict(t=float(b["t"]), bg=round(float(b["bg"]), 2), peak=round(float(b["peak"]), 2),
                         voiced=round(float(b["voiced"]), 2), dur=round(float(dur), 1), told_at=b["told_at"],
                         done=bool(b["done"])))
    return rows


def truth_noncalls(key: str) -> list[float]:
    """The truth's listed non-call bursts, where they are given as numbers (the
    free-text lists of d13/d14/t11-t13 are covered by the burst lists instead)."""
    nc = C.load_truth(key).get("non_call_bursts")
    out = []
    if isinstance(nc, list):
        for e in nc:
            t = e.get("t")
            if isinstance(t, (int, float)):
                out.append(float(t))
            elif isinstance(t, list):
                out.extend(float(v) for v in t)
    return out


def feature_row(fr: dict, tb: float, bg: float | None) -> dict:
    db, zero = fr["db"], fr["zero"]
    i = int(round(tb * 10))
    first = db[i:i + 30]
    if bg is None:
        past = db[max(0, i - 200):i]
        bg = float(np.percentile(past, 90)) if len(past) >= 20 else 0.0
    loud = first > bg + 6
    sel = slice(i, i + len(first))
    def mean_on(name: str) -> float:
        v = fr[name][sel]
        return float(v[loud].mean()) if loud.any() else 0.0
    pre = db[max(0, i - 50):i]
    post = db[i + 30:i + 50]
    return dict(
        peak3=round(float(first.max()) if len(first) else 0.0, 2), bg=round(float(bg), 2),
        over3=round(float(first.max() - bg) if len(first) else 0.0, 2),
        voiced3=round(float(loud.sum()) / 10, 2),
        pre_zero=round(float(zero[max(0, i - 50):i].mean()) if i > 0 else 1.0, 2),
        pre_db=round(float(np.median(pre)) if len(pre) else 0.0, 2),
        post_db=round(float(np.median(post)) if len(post) else 0.0, 2),
        voicing=round(mean_on("voicing"), 3), voiced_share=round(mean_on("voiced"), 3),
        centroid=round(mean_on("centroid"), 1), flatness=round(mean_on("flatness"), 4), zcr=round(mean_on("zcr"), 4),
    )


def build(key: str) -> list[dict]:
    fr = dict(np.load(C.OUT_DIR / "frames" / f"{key}.npz"))
    db = fr["db"]
    labelled = (C.GT_DIR / f"{key}.json").exists() and key in C.TIMELINES
    calls = [(t, s) for t, s, _ in C.truth_calls(key) if s in C.CALL_STAGES] if labelled else []
    stage_rows = C.stage_timeline(key) if labelled else []
    peaks = {}
    rows = []

    def add(tb: float, source: str, extra: dict) -> None:
        for r in rows:
            if abs(r["t"] - tb) < SAME:
                r["sources"] = sorted(set(r["sources"]) | {source})
                for k, v in extra.items():
                    r.setdefault(k, v)
                return
        rows.append(dict(key=key, t=round(tb, 1), sources=[source], **extra))

    for b in live_bursts(db):
        add(b["t"], "live", {f"live_{k}": v for k, v in b.items() if k != "t"})
    for b in C.load_bursts_file(key):
        add(float(b["t"]), "offline", dict(offline_dur=b.get("dur"), offline_peak=b.get("peak"), offline_bg=b.get("bg"),
                                           turbo=b.get("turbo", ""), base=b.get("base", "")))
    for t in (truth_noncalls(key) if labelled else []):
        add(t, "truth-noncall", {})
    for t, s in calls:
        add(t, "truth-call", {"truth_stage": s})
    rows.sort(key=lambda r: r["t"])
    # labels against the truth
    for r in rows:
        tb = r["t"]
        rel = [(tb - tc, s, tc) for tc, s in calls if REL_BEFORE <= tb - tc <= REL_AFTER]
        rel.sort(key=lambda v: (abs(v[0]) if -0.6 <= v[0] <= 1.5 else 10 + abs(v[0])))
        r["call_stage"] = rel[0][1] if rel else ""
        r["call_rel"] = round(rel[0][0], 2) if rel else None
        r["call_t"] = rel[0][2] if rel else None
        if labelled:
            r["type"] = C.TYPES[int(C.type_at(key, np.array([tb + 0.05]))[0])]
            r["stage_now"] = str(C.stage_at(key, np.array([tb + 0.05]))[0])
            # the stage under way just before the burst (for a burst on a call: just before the call)
            ref = min(tb, r["call_t"]) if r["call_t"] is not None else tb
            before = [(t0, s0) for t0, s0 in stage_rows if t0 <= ref - 0.05]
            r["since_stage"] = round(tb - before[-1][0], 1) if before else None
            nxt = AP.next_stage(before[-1][1] if before and before[-1][1] in AP.ORDER + list(AP.OPENING) else None)
            r["next_stage"] = nxt or ""
            r["min_gap_ok"] = bool(before and nxt and r["since_stage"] >= AP.min_gap(nxt))
        bg = r.get("live_bg", r.get("offline_bg"))
        r.update(feature_row(fr, tb, bg))
        r["gate_static"] = bool(r["peak3"] >= AP.GATE_PEAK and r["over3"] >= AP.GATE_OVER and r["voiced3"] >= AP.GATE_VOICED)
    # primary: the one burst per call nearest its time (as live: the first burst whose clip holds the words)
    for tc, s in calls:
        cands = [r for r in rows if r["call_t"] == tc and r["call_stage"] == s]
        # the live finder's own burst on the call when there is one within -2.0..+1.5 s of the
        # truth time (t13's call times sit up to 1.3 s off its bursts); else the truth row
        live = [r for r in cands if "live" in r["sources"] and -2.0 <= r["call_rel"] <= 1.5]
        if live:
            cands = live
        if cands:
            best = min(cands, key=lambda r: abs(r["call_rel"]) if -0.6 <= r["call_rel"] <= 1.5 else 10 + abs(r["call_rel"]))
            best["primary"] = True
            peaks[tc] = best["peak3"]
    for r in rows:
        r.setdefault("primary", False)
        prior = [p for tc, p in sorted(peaks.items()) if tc < r["t"] - 1][-3:]
        r["under_calls_ok"] = bool(not prior or r["peak3"] >= float(np.median(prior)) - AP.GATE_UNDER_CALLS)
    return rows


def main() -> None:
    keys = C.KEYS + (["t14"] if (C.OUT_DIR / "frames" / "t14.npz").exists() else [])
    allrows = []
    for key in keys:
        rows = build(key)
        allrows.extend(rows)
        live = [r for r in rows if "live" in r["sources"]]
        calls = [r for r in rows if r["call_stage"]]
        print(f"{key}: {len(rows)} clips ({len(live)} live bursts, {sum(r['gate_static'] for r in live)} pass the static gate); "
              f"{len({r['call_t'] for r in calls})} truth calls with a clip; "
              f"live bursts on a call: {len({r['call_t'] for r in live if r['call_stage']})}")
    C.jdump(allrows, C.OUT_DIR / "bursts" / "events.json")
    print(len(allrows), "rows")


if __name__ == "__main__":
    main()
