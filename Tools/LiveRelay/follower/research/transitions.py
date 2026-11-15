"""How visible each stage boundary is in the sound, session by session: the
room's level, digital zeros, chant rhythm and 90 Hz hum share in a window
before and after the opening's start, the 1st Latifa, Ahadiyat (Lataif ->
Muraqabat), the Shajra and the Shajra's end; plus each session's sound
"regime" per segment type (what the feed carries).

    python transitions.py   -> follower-data/results/transitions.json
"""
from __future__ import annotations

import numpy as np

import common as C

FEATS = ["db_mean", "zero_frac", "rhythm6", "band0", "voiced", "db_max"]
BOUNDARIES = [("opening_start", "tasbih", 20, 10), ("latifa1", "latifa-1", 10, 30), ("ahadiyat", "ahadiyat", 60, 60),
              ("shajra", "shajra", 60, 20)]


def window_stats(X, names, a, b):
    a, b = max(0, int(a)), min(len(X), int(b))
    if b <= a:
        return None
    return {f: round(float(np.median(X[a:b, names.index(f)])), 2) for f in FEATS}


def onsets(key: str, quiet_s: int = 30) -> list[dict]:
    """Every start of sound (a second whose loudest frame is >= 50 dB) after at
    least `quiet_s` seconds with no frame over 30 dB, with its New York time and
    what the truth says it was."""
    from durations import WALL_START, clock, hms
    d = np.load(C.OUT_DIR / "seconds" / f"{key}.npz")
    X, names = d["X"], list(d["names"])
    mx = X[:, names.index("db_max")]
    out = []
    for s in range(quiet_s, len(mx)):
        if mx[s] >= 50 and (mx[s - quiet_s:s] < 30).all():
            ty = C.TYPES[int(C.type_at(key, np.array([s + 2.0]))[0])]
            out.append(dict(t=s, wall=clock(hms(WALL_START[key]) + s), type=ty))
    return out


def main() -> None:
    out = {"boundaries": {}, "regimes": {}, "onsets_after_30s_quiet": {}}
    for key in C.KEYS:
        out["onsets_after_30s_quiet"][key] = onsets(key)
    for key in C.KEYS:
        d = np.load(C.OUT_DIR / "seconds" / f"{key}.npz")
        X, names, ty = d["X"], list(d["names"]), d["type"]
        calls = {s: t for t, s, _ in C.truth_calls(key)}
        rows = {}
        for name, stage, before, after in BOUNDARIES:
            if stage not in calls:
                continue
            t = calls[stage]
            pre = window_stats(X, names, t - before, t - 1)
            # after the call: skip the call's own words (5 s) for Ahadiyat/Shajra
            skip = 5 if name in ("ahadiyat", "shajra") else (3 if name == "latifa1" else 0)
            post = window_stats(X, names, t + skip, t + skip + after)
            rows[name] = dict(t=t, before=pre, after=post,
                              level_change=None if not pre or not post else round(post["db_mean"] - pre["db_mean"], 1))
        # the Shajra's end: the type changes after the Shajra
        sh = [b for b, n in C.TIMELINES[key] if n != "shajra" and "shajra" in calls and b > calls["shajra"]]
        if sh:
            t = sh[0]
            rows["shajra_end"] = dict(t=t, before=window_stats(X, names, t - 20, t - 1), after=window_stats(X, names, t + 1, t + 30))
        out["boundaries"][key] = rows
        reg = {}
        for k, tn in enumerate(C.TYPES):
            m = ty == k
            if m.sum() < 5:
                continue
            reg[tn] = dict(seconds=int(m.sum()), zero_share=round(float((X[m, names.index("zero_frac")] > 0.5).mean()), 3),
                           **{f: round(float(np.median(X[m, names.index(f)])), 2) for f in FEATS})
        out["regimes"][key] = reg
    C.jdump(out, C.OUT_DIR / "results" / "transitions.json")
    print(f"{'key':4} {'boundary':14} {'level before -> after (dB)':28} {'zeros':12} {'rhythm':12} {'hum(band0)':12}")
    for key, rows in out["boundaries"].items():
        for name, r in rows.items():
            b, a = r["before"], r["after"]
            if not b or not a:
                continue
            print(f"{key:4} {name:14} {b['db_mean']:6.1f} -> {a['db_mean']:6.1f} ({a['db_mean'] - b['db_mean']:+6.1f})      "
                  f"{b['zero_frac']:.2f}->{a['zero_frac']:.2f}   {b['rhythm6']:.2f}->{a['rhythm6']:.2f}   {b['band0']:.2f}->{a['band0']:.2f}")


if __name__ == "__main__":
    main()
