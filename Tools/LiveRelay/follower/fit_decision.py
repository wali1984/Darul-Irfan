"""Fit the follower's decision thresholds - how sure the decoder must be before
a stage is shown - on recorded decoder traces (research/trace_runs.py),
leave-one-session-out, graded with the bench's own rules.

The decoder's belief never depends on its thresholds (they only decide when
the belief is shown), so every replay's decisions under any thresholds are
replayed here exactly from its trace: the stage the decoder would show, and
when. The thresholds (decoder.DEFAULTS: theta, theta_early, theta_tick,
theta_open, theta_join, theta_join1, theta_unanchored) are chosen by a
coordinate search on a lexicographic objective over the training replays
(plain, dropouts, joins, and the Bayans under both rules):
  1. fewest bad shows: a Zikr stage shown wrong, spurious or backward (any
     variant), a false stage in a Bayan, a stage shown more than 15 s early;
  2. most later stages within 15 s (plain and dropouts), joins right by the
     2nd call heard after the join, and 1st Latifas within 8 s;
  3. the smallest summed latency of the later stages (plain).
Writes params/decision-all.json (every session) and
params/decision-loso-<key>.json (every session and Bayan held out in turn);
audio_picker.py lays them over the decoder's parameters.

    python fit_decision.py --tag v3            # fit + the held-out report
    python fit_decision.py --tag v3 --report   # the report for the thresholds in params/ (no fit)
"""
from __future__ import annotations

import argparse
import itertools
import json
import pickle
import sys
import time
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
LIVE = HERE.parent
for _p in (str(LIVE / "tests"), str(HERE)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

import bench_follower as B  # noqa: E402
import decoder as D  # noqa: E402
import grade_truth as gt  # noqa: E402
import stages as ST  # noqa: E402

TRACES = B.DATA_DIR / "decision"
PARAMS = HERE / "params"
SESSIONS = ["d10", "d11", "d12", "d13", "d14", "t9", "t10", "t11", "t12", "t13", "t14"]
NAMES = ["theta", "theta_early", "theta_tick", "theta_open", "theta_join", "theta_join1", "theta_unanchored",
         "early_min_pcall", "final_min_pcall"]
GRID = {
    # never under 0.8 on one burst's evidence: a posterior threshold lower than that is not supported by
    # 11 sessions (one near-silent room, d11, alone made 0.6 look harmless on the other ten)
    "theta": [0.8, 0.85, 0.9, 0.93, 0.95],
    "theta_early": [0.8, 0.85, 0.9, 0.93, 0.95, 0.97],
    "theta_tick": [0.85, 0.9, 0.93, 0.95, 0.97, 0.99],
    "theta_open": [0.6, 0.7, 0.8, 0.85, 0.9],
    "theta_join": [0.6, 0.7, 0.75, 0.8, 0.85, 0.9, 0.95],
    "theta_join1": [0.9, 0.95, 0.97, 0.99, 1.01],
    "theta_unanchored": [0.8, 0.85, 0.9, 0.95, 0.97, 0.99, 1.01],
    # never under 0.5: a first reading that holds a burst more likely not a call shows no stage (the
    # final reading decides, 2 s later). 0.0 was the fit's choice on 11 sessions with no such burst; the
    # 12 December Daily had one (the 6th Latifa 37 s early). Its cost on those 11: one call 2 s later.
    "early_min_pcall": [0.5, 0.6],
    "final_min_pcall": [0.0, 0.2, 0.3, 0.4, 0.5],
}


# MARK: - the runs

def load_runs(tag: str) -> list[dict]:
    runs = []
    for path in sorted((TRACES / f"traces-{tag}").glob("*/*.pkl")):
        with open(path, "rb") as f:
            run = pickle.load(f)
        run["variant"] = path.parent.name
        run["entries"] = compile_trace(run["trace"])
        runs.append(run)
    return runs


def compile_trace(trace: list[dict]) -> list[tuple]:
    """Each decision as (now, kind, stage, s, p, s1, p1, p_open, unanchored, joined): the
    most likely level-3 stage and its probability (and with one named call counted)."""
    out = []
    for e in trace:
        probs = np.asarray(e["probs"], float)
        s = int(np.argmax(probs))
        one = e.get("one")
        s1 = int(np.argmax(one)) if one is not None else -1
        out.append((float(e["now"]), e["kind"], e.get("stage"), s, float(probs[s]), s1,
                    float(one[s1]) if one is not None else 0.0, float(probs[D.I_OPEN]), bool(e["unanchored"]),
                    bool(e["joined"]), e.get("p_call")))
    return out


def owner(run: dict) -> str:
    return run["job"]["key"]


# MARK: - the decision rule, replayed

def simulate(run: dict, th: dict) -> list[tuple]:
    """The stages the decoder would give under thresholds `th` (decoder._decide,
    _decide_opening): [(t, stage, why)]."""
    shown, open_pos, showed = D.I_BEFORE, -1, False
    events = []
    for now, kind, stage, s, p, s1, p1, p_open, unanchored, joined, p_call in run["entries"]:
        if p_call is not None and p_call < th["early_min_pcall" if kind == "early" else "final_min_pcall"]:
            continue
        if kind == "platform":
            index = D.I_OPEN if stage in ST.OPENING else D.IDX.get(stage)
            if index is not None and index > shown:
                shown = index
            continue
        unknown = unanchored and not showed
        if kind == "opening":
            if stage in ST.OPENING:
                pos = ST.OPENING.index(stage)
                if shown <= D.I_OPEN and pos > open_pos and p_open >= th["theta_open"]:
                    open_pos, shown = pos, D.I_OPEN
                    events.append((now, stage, "opening"))
                continue
            theta = th["theta_open"]
        else:
            theta = th["theta_early" if kind == "early" else "theta_tick" if kind == "tick" else "theta"]
        if unknown:
            theta = max(theta, th["theta_join"] if joined else th["theta_unanchored"])
        pick = s if (D.I_L1 <= s <= D.I_SHAJRA and s > shown and p >= theta) else None
        if pick is None and unknown and joined and s1 >= 0:
            if D.I_L1 <= s1 <= D.I_SHAJRA and s1 > shown and p1 >= max(theta, th["theta_join1"]):
                pick = s1
        if pick is not None:
            shown, showed = pick, True
            events.append((now, D.STATES[pick], kind))
    return events


_GRADES: dict = {}
_TRUTH: dict = {}


def truth(key: str) -> dict:
    if key not in _TRUTH:
        _TRUTH[key] = B.load_truth(key, B.RECORDINGS_DIR)
    return _TRUTH[key]


def grade(run: dict, events: list[tuple]) -> dict:
    """The bench's grade of a replay that gave `events` (memoised per run)."""
    key = (id(run), tuple((round(t, 2), s) for t, s, _ in events))
    if key in _GRADES:
        return _GRADES[key]
    job = run["job"]
    phases = [(t, s, w) for t, s, w in run["events"] if s in ST.PHASES]
    given = sorted(events + phases, key=lambda e: e[0])
    variant = run["variant"]
    if variant.startswith("bayan"):
        false = [(t, s) for t, s, _ in given if s in gt.SEQUENCE]
        out = dict(kind="bayan", false=len(false))
        _GRADES[key] = out
        return out
    raw = truth(job["key"])
    joined = variant == "join"
    start = None if joined else gt.START.get(job["key"])
    info = B.truth_info(raw, start if not joined else gt.START.get(job["key"]), run.get("full_duration"))
    since = float(job["join_at"]) if joined else None
    g = B.grade_events(job["key"], given, raw, since=since, start_stage=start, info=info)
    timeline = [(0.0, None)]
    if not joined and start and float(job.get("start_at") or 0) > 0:
        timeline.append((float(job["start_at"]), start))
    for t, s, _ in given:
        timeline.append((round(t, 2), ST.platform_id(s) if s in ST.ORDER else s))
    g["follow"], _ = B.follow(timeline, info, since)
    out = dict(kind=variant, rows=g["rows"], extra=g["extra"], first=g["first"], later=g["later"],
               bad=sum(1 for e in g["extra"] if e["verdict"] in ("wrong", "spurious", "backward")
                       and e["stage"] not in ST.OPENING),
               early=g["later"]["early"], follow=(g["follow"] or {}).get("right"))
    if joined:
        jm = B.join_metrics(timeline, info, since)
        calls = [t for t, s in info["seq"] if t >= since and (job["key"], s) not in gt.INAUDIBLE]
        second = calls[1] if len(calls) > 1 else None
        right = None if jm["to_right"] is None else since + jm["to_right"]
        out["right_by_second"] = right is not None and (second is None or right <= second + 15.0)
        out["to_right"] = jm["to_right"]
    _GRADES[key] = out
    return out


MARGIN = 0.05   # the thresholds chosen must show nothing bad even this much lower (slack against the
                # fold-to-fold wobble of a flat objective)


def score(runs: list[dict], th: dict) -> tuple:
    """The objective over these runs (lexicographic, smaller is better): the bad
    shows at the thresholds and at the thresholds less MARGIN, then the good, then
    the latency."""
    bad, good, lat = _score(runs, th)
    lower = {k: (v - MARGIN if k.startswith("theta") else v) for k, v in th.items()}
    return (bad + _score(runs, lower)[0], good, lat)


def _score(runs: list[dict], th: dict) -> tuple:
    bad = good = lat = 0.0
    for run in runs:
        g = grade(run, simulate(run, th))
        if g["kind"].startswith("bayan"):
            bad += g["false"]
            continue
        bad += g["bad"] + g["early"]
        if g["kind"] == "join":
            good += 1.0 if g["right_by_second"] else 0.0
            continue
        later = g["later"]
        good += later["ok<=5s"] + later["ok<=10s"] + later["ok<=15s"]
        firsts = [r for r in g["rows"] if r["stage"] == "latifa-1" and not r["inaudible"]]
        good += sum(1 for r in firsts if r["latency"] is not None and r["latency"] <= 8.0)
        if g["kind"] == "plain":
            lat += sum(min(abs(x), 15.0) for x in later["latencies"])
    return (bad, -good, lat)


def fit(runs: list[dict], start: dict, sweeps: int = 3) -> dict:
    th = dict(start)
    best = score(runs, th)
    for _ in range(sweeps):
        moved = False
        for name in NAMES:
            for value in GRID[name]:
                trial = dict(th, **{name: value})
                s = score(runs, trial)
                if s < best:
                    best, th, moved = s, trial, True
        if not moved:
            break
    return th


# MARK: - the report

def report(runs: list[dict], ths: dict, label: str) -> list[str]:
    """Held-out results: each session's runs with the thresholds fitted without it."""
    lines = [f"== {label}"]
    tot = dict(n=0, ok=0, bad=0, early=0, first_n=0, first_ok=0, joins=0, joins_right=0, bayan_false=0)
    lat = []
    for variant in ("plain", "shift-40", "shift-20", "shift30", "shift60", "shift100", "dropouts", "join", "bayan", "bayan-tahajjud"):
        vr = [r for r in runs if r["variant"] == variant]
        if not vr:
            continue
        n = ok = bad = early = 0
        jr = 0
        for run in vr:
            th = ths.get(owner(run), ths.get(None))
            g = grade(run, simulate(run, th))
            if variant.startswith("bayan"):
                bad += g["false"]
                tot["bayan_false"] += g["false"]
                continue
            bad += g["bad"]
            early += g["early"]
            if variant == "join":
                jr += g["right_by_second"]
                continue
            later = g["later"]
            n += later["n"]
            ok += later["ok<=5s"] + later["ok<=10s"] + later["ok<=15s"]
            if variant == "plain":
                lat += later["latencies"]
                firsts = [r for r in g["rows"] if r["stage"] == "latifa-1" and not r["inaudible"]]
                tot["first_n"] += len(firsts)
                tot["first_ok"] += sum(1 for r in firsts if r["latency"] is not None and r["latency"] <= 8.0)
        if variant == "join":
            lines.append(f"  join      {len(vr)} joins: right by the 2nd call {jr} ({100 * jr / len(vr):.0f}%), bad {bad}, early {early}")
            tot["joins"] += len(vr)
            tot["joins_right"] += jr
        elif variant.startswith("bayan"):
            lines.append(f"  {variant:<15} false stages {bad}")
        else:
            lines.append(f"  {variant:<9} later within 15 s {ok}/{n} ({100 * ok / max(n, 1):.1f}%), bad {bad}, early {early}")
    if lat:
        v = np.array(lat, float)
        lines.append(f"  plain latency p50 {np.percentile(v, 50):+.1f} p90 {np.percentile(v, 90):+.1f} (inline); "
                     f"1st Latifa within 8 s {tot['first_ok']}/{tot['first_n']}")
    return lines


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--tag", default="v3")
    ap.add_argument("--report", action="store_true", help="only the report, for the thresholds in params/")
    ap.add_argument("--write", action="store_true", help="write params/decision-*.json")
    args = ap.parse_args()
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    runs = load_runs(args.tag)
    print(f"{len(runs)} traced replays: " + ", ".join(f"{v} {sum(r['variant'] == v for r in runs)}"
                                                      for v in sorted({r['variant'] for r in runs})))
    base = D.load_params(None)
    start = {name: float(base[name]) for name in NAMES}
    if args.report:
        ths = {}
        for key in SESSIONS + list(B.BAYANS):
            path = PARAMS / f"decision-loso-{key}.json"
            p = dict(start)
            if path.exists():
                p.update({k: v for k, v in json.load(open(path, encoding="utf-8")).items() if k in NAMES})
            ths[key] = p
        print("\n".join(report(runs, ths, "held-out, params/decision-loso-*.json")))
        return
    print("\n".join(report(runs, {None: start}, f"current thresholds {start}")))
    began = time.time()
    keys = SESSIONS + [k for k in B.BAYANS if any(owner(r) == k for r in runs)]
    ths = {}
    for key in keys:
        train = [r for r in runs if owner(r) != key]
        ths[key] = fit(train, start)
        print(f"  fold {key:<8} {json.dumps({k: ths[key][k] for k in NAMES})}  ({time.time() - began:.0f} s)", flush=True)
    every = fit(runs, start)
    print(f"  all      {json.dumps(every)}")
    print("\n".join(report(runs, ths, "held-out (each session's runs with thresholds fitted without it)")))
    if args.write:
        made = time.strftime("%Y-%m-%d %H:%M:%S")
        for key, th in list(ths.items()) + [(None, every)]:
            name = f"decision-loso-{key}.json" if key else "decision-all.json"
            body = dict({k: th[k] for k in NAMES}, fit=dict(made=made, tag=args.tag, held_out=key,
                                                          trained_on=sorted({owner(r) for r in runs if owner(r) != key}),
                                                          objective="bad shows, then later-ok + joins-by-2nd + 1st-Latifa-8s, then latency"))
            with open(PARAMS / name, "w", encoding="utf-8") as f:
                json.dump(body, f, indent=1)
        print(f"wrote params/decision-all.json and {len(ths)} decision-loso files")


if __name__ == "__main__":
    main()
