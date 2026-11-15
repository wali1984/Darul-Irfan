"""The follower v3 acceptance numbers the bench does not print, from a bench
results folder (tests/bench_follower.py --out ...), graded with the bench's
own functions:

  opening   the Tasbih's latency (shown - truth); each middle recitation
            shown while it is still being recited (before the next
            recitation's truth start, the platform's ack included); the 1st
            Latifa within 8 s; anything out of order
  later     within 15 s, p50/p90 latency, wrong/spurious/backward
  dropouts  follow within 3 points of the plain run per session; right 30 s
            after a dropout
  joins     right by the 2nd call heard after the join (+15 s); wrong stages
            (Zikr stages wrong/spurious/backward) shown in all joins
  bayans    false stages

    python bench_extras.py <bench out dir> [--ack 1.0]
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
LIVE = HERE.parent.parent
sys.path.insert(0, str(LIVE / "tests"))
import bench_follower as B  # noqa: E402
import grade_truth as gt  # noqa: E402

OPENING = ["tasbih", "istighfar", "shahadah", "taawwudh", "basmalah"]
MIDDLE = OPENING[1:]


def load(out: Path, variant: str) -> list[dict]:
    rows = []
    for path in sorted((out / "jobs" / variant).glob("*.json")):
        with open(path, encoding="utf-8") as f:
            r = json.load(f)
        if not r.get("error"):
            rows.append(r)
    return rows


def opening_metrics(results: list[dict], ack: float) -> list[str]:
    lines = []
    tasbih, middle_ok, middle_n, lat1_ok, lat1_n, disorder = [], 0, 0, 0, 0, 0
    detail = []
    for r in results:
        key = r["job"]["key"]
        raw = B.load_truth(key, B.RECORDINGS_DIR)
        calls = sorted((float(c["t"]), B.stage_of(c)) for c in raw["calls"] if B.stage_of(c) in OPENING + ["latifa-1"])
        given = [(float(t) + ack, s) for t, s, _ in r["events"] if s in OPENING or s == "latifa-1"]
        order = [s for _, s in given if s in OPENING]
        if order != sorted(order, key=OPENING.index):
            disorder += 1
        cells = []
        for i, (t, stage) in enumerate(calls):
            shown = next((g for g, s in given if s == stage), None)
            if stage == "tasbih":
                tasbih.append(None if shown is None else shown - t)
                cells.append(f"tasbih {'M' if shown is None else f'{shown - t:+.1f}'}")
            elif stage in MIDDLE:
                nxt = calls[i + 1][0] if i + 1 < len(calls) else t + 5.0
                ok = shown is not None and shown < nxt
                middle_n += 1
                middle_ok += ok
                cells.append(f"{stage[:6]} {'M' if shown is None else f'{shown - t:+.1f}'}{'' if ok else '!'}")
            elif stage == "latifa-1" and (key, stage) not in gt.INAUDIBLE:
                lat1_n += 1
                ok = shown is not None and shown - t <= 8.0
                lat1_ok += ok
                cells.append(f"lat1 {'M' if shown is None else f'{shown - t:+.1f}'}{'' if ok else '!'}")
        detail.append(f"    {key:<4} " + "  ".join(cells))
    found = [x for x in tasbih if x is not None]
    lines.append(f"  opening: Tasbih within 5 s {sum(x <= 5.0 for x in found)}/{len(tasbih)} "
                 f"({', '.join('M' if x is None else f'{x:+.1f}' for x in tasbih)}); middle recitations shown while "
                 f"recited {middle_ok}/{middle_n}; 1st Latifa within 8 s {lat1_ok}/{lat1_n}; out of order {disorder}")
    lines.extend(detail)
    return lines


def later_metrics(results: list[dict], ack: float, label: str) -> list[str]:
    n = ok = bad = 0
    lat = []
    misses = []
    for r in results:
        key = r["job"]["key"]
        raw = B.load_truth(key, B.RECORDINGS_DIR)
        start = gt.START.get(key)
        info = B.truth_info(raw, start, r.get("full_duration"))
        g = B.grade_events(key, r["events"], raw, ack=ack, start_stage=start, info=info)
        later = g["later"]
        n += later["n"]
        ok += later["ok<=5s"] + later["ok<=10s"] + later["ok<=15s"]
        lat += later["latencies"]
        bad += g["wrong"] + g["spurious"] + g["backward"]
        for row in g["rows"]:
            if row["table"] == "later" and not row["inaudible"] and not row["verdict"].startswith("ok"):
                misses.append(f"{key} {row['stage']} {row['verdict']}"
                              + ("" if row["latency"] is None else f" {row['latency']:+.1f}"))
        for e in g["extra"]:
            if e["verdict"] in ("wrong", "spurious", "backward"):
                misses.append(f"{key} {e['verdict']} {e['stage']} @{e['shown_t']:.1f}")
    v = np.array([x for x in lat], float)
    return [f"  {label}: later within 15 s {ok}/{n} ({100 * ok / max(n, 1):.1f}%), latency p50 "
            f"{np.percentile(v, 50):+.1f} p90 {np.percentile(v, 90):+.1f}; wrong+spurious+backward {bad}",
            "    not ok: " + ("; ".join(misses) or "none")]


def dropout_metrics(drops: list[dict], plain: list[dict]) -> list[str]:
    plain_tl = {r["job"]["key"]: r["timeline"] for r in plain}
    lines = []
    within = right = checked = 0
    worst = []
    for r in drops:
        key = r["job"]["key"]
        raw = B.load_truth(key, B.RECORDINGS_DIR)
        start = gt.START.get(key)
        info = B.truth_info(raw, start, r.get("full_duration"))
        g = B.grade_events(key, r["events"], raw, start_stage=start, info=info)
        f_drop, _ = B.follow(r["timeline"], info)
        f_plain, _ = B.follow(plain_tl.get(key, []), info)
        d = B.dropout_metrics(g["rows"], r.get("dropouts") or [], r["timeline"], info, plain_tl.get(key))
        delta = (f_drop or {}).get("right", 0) - (f_plain or {}).get("right", 0)
        within += delta >= -3.0
        right += d["right_30s_after"]
        checked += d["checked"]
        worst.append(f"{key} {delta:+.1f}")
    lines.append(f"  dropouts: follow within 3 points of plain {within}/{len(drops)} ({', '.join(worst)}); "
                 f"right 30 s after a dropout {right}/{checked} ({100 * right / max(checked, 1):.1f}%)")
    return lines


def join_metrics(joins: list[dict]) -> list[str]:
    right = 0
    wrong = []
    lines = []
    for r in joins:
        key = r["job"]["key"]
        raw = B.load_truth(key, B.RECORDINGS_DIR)
        info = B.truth_info(raw, gt.START.get(key), r.get("full_duration"))
        since = float(r["job"]["join_at"])
        g = B.grade_events(key, r["events"], raw, since=since, info=info)
        jm = B.join_metrics(r["timeline"], info, since)
        calls = [t for t, s in info["seq"] if t >= since and (key, s) not in gt.INAUDIBLE]
        second = calls[1] if len(calls) > 1 else None
        first_right = None if jm["to_right"] is None else since + jm["to_right"]
        ok = first_right is not None and (second is None or first_right <= second + 15.0)
        right += ok
        bad = [f"{e['verdict']} {e['stage']}@{e['shown_t'] - since:+.0f}" for e in g["extra"]
               if e["verdict"] in ("wrong", "spurious", "backward")]
        phases = [f"{s}@{t - since:+.0f}" for t, s in jm["wrong_meanwhile"] if s in gt.PHASES]
        wrong += bad
        if not ok or bad:
            after = "never" if jm["to_right"] is None else f"{jm['to_right']:.0f} s"
            lines.append(f"    {r['job']['id']:<22} in {jm['truth_at_join']:<13} right after {after}"
                         f" (2nd call +{(second - since) if second else 0:.0f} s) {'; '.join(bad)} {' '.join(phases)}")
    return [f"  joins: right by the 2nd call {right}/{len(joins)} ({100 * right / max(len(joins), 1):.0f}%); "
            f"wrong stages shown {len(wrong)}"] + lines


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("out")
    ap.add_argument("--ack", type=float, default=1.0, help="added to the threaded run's given times")
    args = ap.parse_args()
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    out = Path(args.out)
    plain = load(out, "plain")
    lines = []
    if plain:
        lines += ["== plain (inline)"] + opening_metrics(plain, 0.0) + later_metrics(plain, 0.0, "plain")
    threaded = load(out, "threaded")
    if threaded:
        lines += ["== threaded (server speed, ack included)"] + opening_metrics(threaded, args.ack) \
                 + later_metrics(threaded, args.ack, "threaded")
    for variant in sorted(p.name for p in (out / "jobs").glob("shift*")):
        lines += later_metrics(load(out, variant), 0.0, variant)
    drops = load(out, "dropouts")
    if drops and plain:
        lines += ["== dropouts"] + dropout_metrics(drops, plain) + later_metrics(drops, 0.0, "dropouts")
    joins = load(out, "join")
    if joins:
        lines += ["== joins"] + join_metrics(joins)
    for variant in ("bayan", "bayan-tahajjud"):
        rs = load(out, variant)
        if rs:
            false = [(r["job"]["key"], round(t, 1), s) for r in rs for t, s, _ in r["events"] if s in gt.SEQUENCE]
            lines.append(f"== {variant}: false stages {len(false)} {false[:8]}")
    print("\n".join(lines))


if __name__ == "__main__":
    main()
