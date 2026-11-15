"""Fits the sequence decoder's parameters (decoder.py) from the hand-labelled
sessions and writes them where the decoder, the replay and the bench read
them:

    params/durations-all.json          fitted on every labelled session
    params/durations-loso-<key>.json   fitted on every session but <key>: what <key>
                                       is tested with, so no session grades itself

What is fitted, for a set of training sessions:

  durations     per session type (daily / tahajjud) and family (opening, latifa-1,
                latifa = the 2nd-7th, raabta, muraqaba, shajra): the log-normal's
                median and sigma of the stage lengths (follower-data/
                stage_durations.json: a stage's call to the next call; t9's 4th and
                t14's 1st Latifa, cut by the recording, left out). Small samples, so
                sigma is broadened (sqrt(s^2 + add^2) x inflate), a uniform floor is
                mixed in, and the 2nd-7th Latifas and the Muraqabat get medians of
                their own shrunk to the family's (n0 pseudo-sessions) - add, inflate,
                floor and n0 chosen by the held-out log-likelihood of each training
                session's lengths given the other training sessions.
  p_miss        calls of a called stage (the 1st Latifa aside: it has no burst of its
                own) with no gated live burst on them (bursts/events.json):
                (missed + 1) / (calls + 2), never under P_MISS_LEAST.
  noncall_rate  gated live bursts that are no call, per second of the Lataif,
                Muraqabat and Shajra.
  thetas        theta (a burst's final 5-s evidence), theta_early (its early 3-s
                evidence), theta_tick (time alone), theta_join (until the first stage
                after a join) and theta_join1 (one named call after a join, alone):
                the decoder is replayed on each training session's recorded event
                stream (research/replay_decoder.py: its live bursts with their
                closed-set scores, its digital-zero spans, the bench's dropouts and
                join points), each replay with every parameter and the stand-in
                evidence fitted WITHOUT that session too (nested), and the thresholds
                are chosen on a grid by coordinate descent, lexicographically: no
                wrong, spurious, backward or early (>15 s before its call) stage in
                the plain and dropout replays; at most JOIN_BAD_ALLOWED wrong stages
                over the joins; the fewest stages missed or late plus joins not right
                by their second call; the lowest median latency; ties go to the
                stricter threshold. (theta_open and theta_unanchored - the first
                stage of a session nothing anchored, i.e. no opening heard: a Bayan's
                words - stay the decoder's design values: the replays hold no
                negative evidence for them; theta_unanchored was set by the
                synthetic Bayan stress test in tests/test_decoder.py.)
                The traces of the nested replays are kept (--traces, 160 MB) so
                --reuse-traces can choose thresholds again in a few minutes.

    python fit_durations.py                 # everything (4 processes)
    python fit_durations.py --no-thetas     # durations, p_miss and rates only (a few seconds)
    python fit_durations.py --keys t14      # only these held-out files (and -all)

Research tooling for the laptop; the decoder itself reads only the JSON.
"""
from __future__ import annotations

import argparse
import concurrent.futures
import json
import math
import os
import pickle
import sys
import time
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
RESEARCH = HERE / "research"
for _p in (str(HERE), str(RESEARCH)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

import decoder as D  # noqa: E402

PARAMS_DIR = HERE / "params"
TRACES = HERE.parents[3] / "relay-recordings" / "follower-data" / "decoder" / "fit_traces.pkl"
KEYS = ["d10", "d11", "d12", "d13", "d14", "t9", "t10", "t11", "t12", "t13", "t14"]
FAMILIES = ["opening", "latifa-1", "latifa", "raabta", "muraqaba", "shajra"]
CUT = {("t9", "latifa-4"), ("t14", "latifa-1")}      # lengths cut by the recording's start
OWN_MEDIANS = ("latifa", "muraqaba")                  # families whose stages get medians of their own
HYPER = dict(inflate=(1.0, 1.25, 1.5, 1.75, 2.0), add=(0.0, 0.05, 0.1, 0.15),
             floor=(0.01, 0.02, 0.03, 0.05), n0=(2.0, 5.0, 10.0, 1e9))   # the floor never under 1%: by design
P_MISS_LEAST = 0.05   # the data shows 1 call in 151 with no burst at all; live, the burst finder, the gate, the
                      # picker's queue and unreported losses lose more - and after a missed call the next one must be taken
THETAS = (0.6, 0.7, 0.8, 0.85, 0.9, 0.93, 0.95, 0.97, 0.98, 0.99, 0.995)
NEVER = 1.01                                          # a threshold nothing reaches
LOOSE_RANGE = (5.0, 900.0)


def kind_of(key: str) -> str:
    return "tahajjud" if key.startswith("t") else "daily"


def family_of(stage: str) -> str | None:
    return "opening" if stage == "opening" else D.family(stage)


# MARK: - durations

_DURATIONS = None


def lengths() -> dict:
    """key -> [(stage, family, seconds)] from stage_durations.json (cut stages left out)."""
    global _DURATIONS
    if _DURATIONS is None:
        import common as C
        raw = json.load(open(C.OUT_DIR / "stage_durations.json", encoding="utf-8"))["per_session"]
        _DURATIONS = {}
        for key, entry in raw.items():
            rows = []
            for stage, seconds in entry["durations"].items():
                fam = family_of(stage)
                if fam is None or (key, stage) in CUT or not seconds or seconds <= 0:
                    continue
                rows.append((stage, fam, float(seconds)))
            _DURATIONS[key] = rows
    return _DURATIONS


def fit_lengths(train: list[str], hyper: dict) -> dict:
    """The duration part of a params file, from the training sessions' lengths."""
    data = lengths()
    out = {"durations": {}, "stage_medians": {}, "floor": hyper["floor"], "floor_range": list(LOOSE_RANGE)}
    for kind in ("daily", "tahajjud"):
        keys = [k for k in train if kind_of(k) == kind and k in data]
        out["durations"][kind] = {}
        out["stage_medians"][kind] = {}
        for fam in FAMILIES:
            values = np.array([v for k in keys for s, f, v in data[k] if f == fam])
            default = D.DEFAULTS["durations"][kind][fam]
            if len(values) == 0:
                out["durations"][kind][fam] = dict(default, n=0)
                continue
            logs = np.log(values)
            mu = float(logs.mean())
            s = float(logs.std(ddof=1)) if len(values) >= 3 else max(float(logs.std(ddof=0)), default["sigma"])
            sigma = math.sqrt(s * s + hyper["add"] ** 2) * hyper["inflate"]
            out["durations"][kind][fam] = dict(median=round(math.exp(mu), 2), sigma=round(sigma, 4), n=int(len(values)),
                                              lo=round(float(values.min()), 1), hi=round(float(values.max()), 1))
            if fam in OWN_MEDIANS and hyper["n0"] < 1e8:
                stages = sorted({s_ for k in keys for s_, f, _ in data[k] if f == fam})
                for stage in stages:
                    own = np.log([v for k in keys for s_, f, v in data[k] if s_ == stage])
                    shrunk = (own.sum() + hyper["n0"] * mu) / (len(own) + hyper["n0"])
                    out["stage_medians"][kind][stage] = round(math.exp(shrunk), 2)
    return out


def length_loglik(fit: dict, key: str) -> float:
    """log P(session `key`'s stage lengths | a duration fit), at one-second resolution."""
    total = 0.0
    kind = kind_of(key)
    lo, hi = fit["floor_range"]
    for stage, fam, v in lengths().get(key, []):
        spec = fit["durations"][kind][fam]
        median = fit["stage_medians"][kind].get(stage, spec["median"])
        n = int(v) + 2
        pmf = D.duration_pmf(median, spec["sigma"], fit["floor"], lo, hi, max(n, 3))
        total += math.log(max(pmf[int(v)], 1e-300))
    return total


def choose_hyper(train: list[str]) -> tuple[dict, float]:
    """The broadening, floor and shrinkage that best predict each training
    session's lengths from the other training sessions."""
    best, best_ll = None, -math.inf
    for inflate in HYPER["inflate"]:
        for add in HYPER["add"]:
            for floor in HYPER["floor"]:
                for n0 in HYPER["n0"]:
                    hyper = dict(inflate=inflate, add=add, floor=floor, n0=n0)
                    ll = sum(length_loglik(fit_lengths([k for k in train if k != j], hyper), j) for j in train)
                    if ll > best_ll + 1e-9:
                        best, best_ll = hyper, ll
    return best, best_ll


# MARK: - p_miss and the non-call rate

def call_counts(train: list[str]) -> tuple[int, int, list]:
    """(calls, calls with no gated live burst, which) over the training sessions."""
    import common as C
    from replay_decoder import events_json
    rows = events_json()
    n = missed = 0
    which = []
    for key in train:
        mine = [r for r in rows if r["key"] == key and "live" in r["sources"] and r["gate_static"]]
        for t, stage, _ in C.truth_calls(key):
            if stage not in D.CALLED or stage == "latifa-1":
                continue
            n += 1
            if not any(r["call_stage"] == stage and r["call_t"] is not None and abs(r["call_t"] - t) < 0.5 for r in mine):
                missed += 1
                which.append([key, stage, t])
    return n, missed, which


def noncall_rate(train: list[str]) -> float:
    import common as C
    from replay_decoder import events_json
    rows = events_json()
    count, seconds = 0, 0.0
    for key in train:
        frames = np.load(C.OUT_DIR / "frames" / f"{key}.npz")["db"]
        end = len(frames) / 10
        line = C.TIMELINES[key]
        for (a, kind), nxt in zip(line, line[1:] + [(end, None)]):
            if kind in ("latifa", "muraqaba", "shajra"):
                seconds += max(0.0, nxt[0] - a)
        count += sum(1 for r in rows if r["key"] == key and "live" in r["sources"] and r["gate_static"]
                     and not r["call_stage"] and r["type"] in ("latifa", "muraqaba", "shajra"))
    return count / max(seconds, 1.0)


def fit_base(train: list[str]) -> dict:
    """Every parameter but the thresholds, from the training sessions."""
    hyper, ll = choose_hyper(train)
    out = fit_lengths(train, hyper)
    n, missed, which = call_counts(train)
    out["p_miss"] = round(max(P_MISS_LEAST, (missed + 1) / (n + 2)), 4)
    out["noncall_rate"] = round(noncall_rate(train), 5)
    out["fit"] = dict(on=list(train), length_hyper=hyper, length_loglik=round(ll, 2),
                      calls=n, calls_missed=missed, missed=which)
    return out


# MARK: - the thresholds (nested replays)

def replay_job(job: dict) -> dict:
    """One training session replayed (plain, dropouts, joins) with everything
    fitted without it and without the held-out session: the decoder's traces."""
    import replay_decoder as R
    import bench_follower as B
    import common as C
    key, others = job["key"], job["others"]
    params = D.merged(fit_base(others))
    rows_by_key = R.load_all([k for k in KEYS])
    ev5, ev3 = R.fit_evidence(rows_by_key, others)

    class Args:
        opening, early, check_early, check_final, score = "sim", True, job["check_early"], job["check_final"], "candidates"

    out = {"key": key, "fold": job["fold"], "runs": []}
    variants = [("plain", None), ("dropouts", None)]
    raw = B.load_truth(key, C.REC_DIR)
    variants += [("join", j) for _, j in B.join_points(key, raw, 3, 1)]
    for variant, join_at in variants:
        result = R.run_session(key, rows_by_key, params, ev5, ev3, Args, variant=variant if variant != "join" else "plain",
                               join_at=join_at, trace=True)
        trace = [dict(now=p["now"], kind=p["kind"], probs=np.asarray(p["probs"], np.float32), unanchored=p["unanchored"],
                      joined=p.get("joined", False), stage=p.get("stage"),
                      one=None if p.get("one") is None else np.asarray(p["one"], np.float32))
                 for p in result["trace"]]
        out["runs"].append(dict(variant=variant, join_at=join_at, trace=trace, dropouts=result.get("dropouts") or [],
                                given=result["given"]))
    return out


def simulate(trace: list, th: dict) -> list:
    """The decoder's display rule replayed on a trace with other thresholds:
    [(t, stage, why)] as on_change would have been told."""
    shown, open_pos, shown_called, given = D.I_BEFORE, -1, False, []
    for p in trace:
        kind, probs = p["kind"], p["probs"]
        unknown = bool(p["unanchored"]) and not shown_called      # as the decoder's unknown_start
        if kind == "platform":
            shown = max(shown, D.IDX.get(p["stage"], shown))
            continue
        if kind == "opening" and p.get("stage") in D.OPENING:
            pos = D.OPENING.index(p["stage"])
            if shown <= D.I_OPEN and pos > open_pos and probs[D.I_OPEN] >= th["theta_open"]:
                open_pos, shown = pos, D.I_OPEN
                given.append((p["now"], p["stage"], "opening"))
            continue
        theta = th[{"early": "theta_early", "tick": "theta_tick", "opening": "theta_open"}.get(kind, "theta")]
        if unknown:
            theta = max(theta, th["theta_join"] if p.get("joined") else th["theta_unanchored"])
        s = D.decide(probs, shown, theta)
        if s is None and unknown and p.get("joined") and p.get("one") is not None:
            s = D.decide(p["one"], shown, max(theta, th["theta_join1"]))
        if s is not None:
            given.append((p["now"], D.STATES[s], kind))
            shown, shown_called = s, True
    return given


def score_runs(runs: list, th: dict, ack: float = 1.0) -> dict:
    """Grade the simulated display of every run (the bench's rules)."""
    import replay_decoder as R
    bad = join_bad = slow = joins_late = 0
    latencies = []
    for run in runs:
        given = simulate(run["trace"], th)
        timeline = [(0.0, None)] + [(t, D.platform_id(s) if s in D.CALLED else s) for t, s, _ in given]
        result = dict(given=given, timeline=timeline, join_at=run["join_at"])
        kind = "join" if run["variant"] == "join" else run["variant"]
        g = R.grade(run["key"], result, ack=ack, kind=kind, dropouts=run["dropouts"])
        if kind == "join":
            join_bad += g["wrong"] + g["spurious"] + g["backward"]
        else:   # wrong, spurious, backward, or shown well before its call (a stage that had not begun)
            bad += g["wrong"] + g["spurious"] + g["backward"] + g["later"]["early"]
        if kind == "join":
            jm = g["join"]
            second = jm.get("second_call")
            right = None if jm["to_right"] is None else jm["join_at"] + jm["to_right"]
            # right by the second call heard after the join (+15 s); with one call left, by the end
            joins_late += 0 if (right is not None and (second is None or right <= second + 15.0)) else 1
        else:
            later = g["later"]
            slow += later["missed"] + later["late"]
            if kind == "plain":
                latencies += later["latencies"]
    return dict(bad=bad, join_bad=join_bad, slow=slow, joins_late=joins_late,
                p50=float(np.median(latencies)) if latencies else 99.0)


JOIN_BAD_ALLOWED = 1   # wrong stages tolerated over a fold's ~40 training joins (the target: at most 2 in 43)


def objective(s: dict) -> tuple:
    """Lexicographic: no wrong/spurious/backward/early stage in the plain and
    dropout replays; then at most JOIN_BAD_ALLOWED in the joins; then the
    fewest stages missed or late plus joins not right by their second call;
    then the median latency."""
    return (s["bad"], max(0, s["join_bad"] - JOIN_BAD_ALLOWED), s["slow"] + s["joins_late"], round(s["p50"], 1))


def choose_thetas(runs: list, start: dict) -> tuple[dict, dict]:
    """Coordinate descent over the threshold grid (ties: the stricter)."""
    th = dict(start)
    grids = {"theta": THETAS, "theta_early": THETAS + (NEVER,), "theta_tick": THETAS + (NEVER,),
             "theta_join": THETAS, "theta_join1": THETAS + (NEVER,)}
    cache: dict = {}

    def value(t: dict) -> tuple:
        key = tuple(round(t[k], 4) for k in sorted(grids))
        if key not in cache:
            cache[key] = objective(score_runs(runs, t))
        return cache[key]

    best = value(th)
    for _ in range(3):
        changed = False
        for name in ("theta", "theta_early", "theta_tick", "theta_join", "theta_join1"):
            for v in sorted(grids[name], reverse=True):     # strict first: ties keep the stricter
                trial = dict(th, **{name: v})
                score = value(trial)
                if score < best:
                    best, th, changed = score, trial, True
        if not changed:
            break
    return th, dict(bad=best[0], join_bad_over_allowed=best[1], slow_plus_joins=best[2], p50=best[3])


# MARK: - main

def write(name: str, params: dict) -> Path:
    PARAMS_DIR.mkdir(parents=True, exist_ok=True)
    path = PARAMS_DIR / name
    with open(path, "w", encoding="utf-8") as f:
        json.dump(params, f, indent=1)
    return path


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--keys", default=",".join(KEYS), help="held-out files to write (and always -all)")
    ap.add_argument("--no-thetas", action="store_true", help="keep the decoder's default thresholds")
    ap.add_argument("--jobs", type=int, default=4)
    ap.add_argument("--check-early", type=float, default=1.2, help="seconds the early check takes (server speed)")
    ap.add_argument("--check-final", type=float, default=1.6, help="seconds the final check takes (server speed)")
    ap.add_argument("--traces", default=str(TRACES), help="where the nested replays' traces are kept")
    ap.add_argument("--reuse-traces", action="store_true", help="choose the thresholds again on the saved traces")
    args = ap.parse_args()
    folds = [None] + [k for k in args.keys.split(",") if k]
    began = time.time()
    base = {}
    for fold in folds:
        train = [k for k in KEYS if k != fold]
        base[fold] = fit_base(train)
        b = base[fold]
        print(f"{'all' if fold is None else 'without ' + fold:<12} p_miss {b['p_miss']:.3f} ({b['fit']['calls_missed']}/{b['fit']['calls']})"
              f"  non-call rate {b['noncall_rate']:.4f}/s  lengths {b['fit']['length_hyper']}", flush=True)
    thetas = {fold: {k: D.DEFAULTS[k] for k in ("theta", "theta_early", "theta_tick", "theta_join", "theta_join1",
                                                 "theta_open", "theta_unanchored")}
              for fold in folds}
    notes = {fold: None for fold in folds}
    if not args.no_thetas:
        jobs = [dict(fold=fold, key=j, others=[k for k in KEYS if k not in (fold, j)],
                     check_early=args.check_early, check_final=args.check_final)
                for fold in folds for j in KEYS if j != fold]
        runs: dict = {fold: [] for fold in folds}
        if args.reuse_traces and Path(args.traces).exists():
            with open(args.traces, "rb") as f:
                saved = pickle.load(f)
            runs = {fold: saved[fold] for fold in folds}
            print(f"thresholds from the saved traces {args.traces}", flush=True)
        else:
            print(f"{len(jobs)} nested replays on {args.jobs} processes ...", flush=True)
            with concurrent.futures.ProcessPoolExecutor(max_workers=args.jobs) as pool:
                for done, out in enumerate(pool.map(replay_job, jobs, chunksize=1), 1):
                    for run in out["runs"]:
                        run["key"] = out["key"]
                    runs[out["fold"]].extend(out["runs"])
                    if done % 10 == 0:
                        print(f"  {done}/{len(jobs)} ({time.time() - began:.0f} s)", flush=True)
            Path(args.traces).parent.mkdir(parents=True, exist_ok=True)
            with open(args.traces, "wb") as f:
                pickle.dump(runs, f)
        for fold in folds:
            th, note = choose_thetas(runs[fold], thetas[fold])
            thetas[fold], notes[fold] = th, note
            print(f"{'all' if fold is None else 'without ' + fold:<12} thetas {th}  -> training {note}", flush=True)
    for fold in folds:
        params = dict(base[fold])
        params.update({k: v for k, v in thetas[fold].items()})
        params["fit"] = dict(params["fit"], held_out=fold, thetas_on_training=notes[fold],
                             check_seconds=dict(early=args.check_early, final=args.check_final),
                             written=time.strftime("%Y-%m-%d %H:%M:%S"))
        path = write("durations-all.json" if fold is None else f"durations-loso-{fold}.json", params)
        print("wrote", path)
    print(f"done in {time.time() - began:.0f} s")


if __name__ == "__main__":
    main()
