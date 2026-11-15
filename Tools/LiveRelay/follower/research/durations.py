"""Stage durations, inter-call gaps and start times from the hand-labelled truth (part d).

    python durations.py            -> follower-data/stage_durations.json

A stage's duration is the time from its call to the next stage's call (the
truth's call times); the Shajra's runs to its end (the truth timelines in
common.py); the opening's is from the Tasbih to the 1st Latifa. Daily and
Tahajjud are kept apart. Wall-clock times (New York) come from the truth
files' session notes (WALL_START below, seconds of the day at offset 0).
"""
from __future__ import annotations

import numpy as np

import common as C

# Offset 0 of each recording in New York wall time, from the truth files' notes.
WALL_START = {
    "d10": "11:15:12",   # "offset 0 ~ 11:15:12 NY wall, +-20 s"
    "d11": "10:06:58", "d12": "10:49:25",   # "file offset ~= NY wall time - 10:49:25 (+-10 s)"
    "d13": "10:40:21", "d14": "10:30:19.7",
    "t9": "18:53:32", "t10": "18:43:39", "t11": "18:45:38", "t12": "17:54:31", "t13": "18:44:48",
    "t14": "18:50:06.0",
}


def hms(s: str) -> float:
    h, m, sec = s.split(":")
    return int(h) * 3600 + int(m) * 60 + float(sec)


def clock(x: float) -> str:
    x = x % 86400
    return f"{int(x // 3600):02d}:{int(x % 3600 // 60):02d}:{x % 60:04.1f}"


def stats(values: list[float]) -> dict:
    if not values:
        return {}
    v = np.array(values, float)
    return dict(n=len(v), min=round(float(v.min()), 1), p10=round(float(np.percentile(v, 10)), 1),
                median=round(float(np.median(v)), 1), mean=round(float(v.mean()), 1),
                p90=round(float(np.percentile(v, 90)), 1), max=round(float(v.max()), 1),
                std=round(float(v.std()), 1))


def session_rows(key: str) -> dict:
    calls = [(t, s) for t, s, _ in C.truth_calls(key) if s in C.SEQUENCE]
    calls.sort()
    times = {s: t for t, s in calls}
    out = {"durations": {}, "gaps": [], "offsets_from_tasbih": {}, "offsets_from_latifa1": {}}
    for i, (t, s) in enumerate(calls):
        nxt = calls[i + 1][0] if i + 1 < len(calls) else None
        if s == "shajra":
            ends = [b for b, ty in C.TIMELINES[key] if b > t]
            nxt = ends[0] if ends else None
        if nxt is not None:
            out["durations"][s] = round(nxt - t, 1)
    stage_calls = [(t, s) for t, s in calls if s in C.CALL_STAGES]
    out["gaps"] = [dict(frm=a[1], to=b[1], gap=round(b[0] - a[0], 1)) for a, b in zip(stage_calls, stage_calls[1:])]
    if "tasbih" in times and "latifa-1" in times:
        out["durations"]["opening"] = round(times["latifa-1"] - times["tasbih"], 1)
    for s, t in times.items():
        if "tasbih" in times:
            out["offsets_from_tasbih"][s] = round(t - times["tasbih"], 1)
        if "latifa-1" in times:
            out["offsets_from_latifa1"][s] = round(t - times["latifa-1"], 1)
    wall = hms(WALL_START[key])
    out["wall"] = {s: clock(wall + t) for s, t in times.items()}
    if "shajra" in times and "shajra" in out["durations"]:
        out["wall"]["shajra_end"] = clock(wall + times["shajra"] + out["durations"]["shajra"])
    if "tasbih" in times and "shajra" in out["durations"]:
        out["zikr_length"] = round(times["shajra"] + out["durations"]["shajra"] - times["tasbih"], 1)
    return out


def next_call_windows(per: dict, keys: list[str], widen: float = 0.15) -> dict:
    """Leave-one-session-out: from the other sessions (same kind, and any kind),
    the window [min*(1-widen), max*(1+widen)] for the time from one call to the
    next; does the held-out session's gap fall inside? (stage -> the gap that
    ENDS with that stage's call)."""
    out = {}
    for scope in ("same_kind", "any_kind"):
        inside = total = 0
        widths, misses = [], []
        for k in keys:
            others = [o for o in keys if o != k and (scope == "any_kind" or o[0] == k[0])]
            for g in per[k]["gaps"]:
                if (k, g["frm"]) in C.CUT_STAGES:
                    continue
                train = [h["gap"] for o in others for h in per[o]["gaps"] if h["frm"] == g["frm"] and h["to"] == g["to"]
                         and (o, h["frm"]) not in C.CUT_STAGES]
                if len(train) < 2:
                    continue
                lo, hi = min(train) * (1 - widen), max(train) * (1 + widen)
                total += 1
                widths.append(hi - lo)
                if lo <= g["gap"] <= hi:
                    inside += 1
                else:
                    misses.append([k, g["frm"], g["to"], g["gap"], round(lo, 1), round(hi, 1)])
        out[scope] = dict(widen=widen, calls=total, inside=inside, coverage=round(inside / max(total, 1), 3),
                          median_window_s=round(float(np.median(widths)), 1) if widths else None, misses=misses)
    return out


def main() -> None:
    keys = [k for k in C.KEYS] + (["t14"] if (C.GT_DIR / "t14.json").exists() else [])
    per = {k: session_rows(k) for k in keys}
    result = {"per_session": per, "summary": {}}
    result["next_call_window_loso"] = {f"widen_{w}": next_call_windows(per, keys, w) for w in (0.0, 0.15, 0.3)}
    for w, v in result["next_call_window_loso"].items():
        print("next-call window", w, {s: {k: x for k, x in v[s].items() if k != "misses"} for s in v})
    stages = C.SEQUENCE + ["opening"]
    for kind, prefix in (("daily", "d"), ("tahajjud", "t"), ("all", "")):
        ks = [k for k in keys if k.startswith(prefix)]
        summary = {}
        for s in stages:
            vals = [per[k]["durations"][s] for k in ks if s in per[k]["durations"]]
            vals = [per[k]["durations"][s] for k in ks if s in per[k]["durations"] and (k, s) not in C.CUT_STAGES]
            summary[s] = stats(vals)
        for group, names in (("any_latifa_1_to_7", C.LATIFAS[:7]), ("latifa_2_to_7", C.LATIFAS[1:7]),
                             ("any_muraqaba_ahadiyat_to_rauza", C.MURAQABAT[:5]), ("muraqabat_all", C.MURAQABAT)):
            vals = [per[k]["durations"][s] for k in ks for s in names if s in per[k]["durations"]
                    and (k, s) not in C.CUT_STAGES]
            summary[group] = stats(vals)
        summary["offset_from_latifa1"] = {s: stats([per[k]["offsets_from_latifa1"][s] for k in ks
                                                    if s in per[k]["offsets_from_latifa1"] and (k, "latifa-1") not in C.CUT_STAGES])
                                          for s in C.CALL_STAGES}
        summary["zikr_length"] = stats([per[k]["zikr_length"] for k in ks if "zikr_length" in per[k]])
        summary["opening_wall_clock"] = {k: per[k]["wall"].get("tasbih") for k in ks}
        summary["latifa1_wall_clock"] = {k: per[k]["wall"].get("latifa-1") for k in ks}
        result["summary"][kind] = summary
    C.jdump(result, C.OUT_DIR / "stage_durations.json")
    # a readable table
    print(f"{'stage':<16}{'daily n min med max':>28}   {'tahajjud n min med max':>30}")
    for s in stages + ["latifa_2_to_7", "muraqabat_all"]:
        d, t = result["summary"]["daily"].get(s, {}), result["summary"]["tahajjud"].get(s, {})
        fmt = lambda x: f"{x.get('n', 0):3d} {x.get('min', 0):6.1f} {x.get('median', 0):6.1f} {x.get('max', 0):6.1f}" if x else "   -"
        print(f"{s:<16}{fmt(d):>28}   {fmt(t):>30}")
    for kind in ("daily", "tahajjud"):
        print(kind, "opening wall clock:", result["summary"][kind]["opening_wall_clock"])
        print(kind, "zikr length:", result["summary"][kind]["zikr_length"])


if __name__ == "__main__":
    main()
