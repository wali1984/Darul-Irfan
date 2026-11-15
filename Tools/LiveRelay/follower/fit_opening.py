"""Fits the opening detector's numbers (follower/opening.py) from the
recordings and their truth - once on every recording (params/opening-all.json)
and once per held-out recording (params/opening-loso-<key>.json), so the
evaluation (eval_opening.py) never grades a recording with numbers fitted on it.

    python fit_opening.py                 # collect any reading still missing, fit, write params/
    python fit_opening.py --collect-only  # only the readings (cached: a rerun costs nothing)
    python fit_opening.py --procs 2       # readings in 2 processes (2 threads each)

Readings (follower-data/opening/v3/<key>.npz, through eval_opening's cache):
  onset    every voice-after-quiet onset of all 16 recordings (55 dB after 5 s with none, as the
           detector arms): windows [onset - 1 s, onset + e], e = 1.0 .. 8.0 s every 0.5 s, the Tasbih's
           and the Istighfar's texts; "Allah Allah" on those where the Tasbih comes near its threshold.
  scan     the cheap scan's 5 s windows (every 5 s of the clock while voice lasts), the Tasbih's text.
  follow   through each opening, 1.5, 2 and 3 s windows every 0.5 s; dense: 1.5 s windows every 0.1 s
           (so the server-speed replays never miss the cache), every follow phrase.

What is fitted, per fold (every recording but the held-out one):
  onset.threshold, onset.contrast   the Tasbih text's score and its lead over "Allah Allah" on the
           anchored windows: the box that detects every training opening soonest while no
           non-opening onset of the training recordings (Bayan and Shajra starts, calls out of
           silence, room noise) comes within MARGIN of passing.
  onset.istighfar   the Istighfar's text alone (an opening heard from its 2nd recitation on: the
           relay joined or a dropout hid the Tasbih): MARGIN above every non-opening onset.
  scan.threshold, scan.contrast, scan.watch   the same box on the cheap 5 s windows (an opening
           that follows a Bayan with no quiet); watch = threshold - WATCH_BELOW.
  follow.calib  each phrase's background (mean, sd) on 1.5 s windows, from the training openings'
           windows that do not touch its own recitation.
  follow.dur, follow.skip   each recitation's length (log-normal) and how often the Istighfar
           is left out, from the truth.
  follow.beta, show_p, show_z, latifa_z   the evidence's weight, the posterior needed to show a
           stage, and the evidence a stage's own words must have had: the setting that shows the
           most recitations while they are recited (and the 1st Latifa within 8 s) on the training
           openings at the server's speed, with nothing early or out of order.
  level.lag_s, level.fallback_s   the 1st Latifa's call before the opening's end (the event's t);
           the longest training opening + 5 s (the level rule's fallback).
Fixed by design, from the research and the first measurements (README of the follower): arming
(voice 55 dB after 5 s with none), anchored readings from 1 s before the onset, 1.5 s follow
windows read every 0.5 s on the clock's grid (1.5 s measured best of 1.0-3.0: inline, 30 of 31
middle recitations decided while recited, against 26 at 2 s and 2 s more early stages at 1.2 s),
the stage and the next one scored (reach 1), the
level rule's 15 dB for 2 s (follower/research/seg_models.py: never early, 8 of 8).
"""
from __future__ import annotations

import os

os.environ.setdefault("HF_HUB_OFFLINE", "1")

import argparse
import copy
import itertools
import json
import math
import sys
import time
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))
import eval_opening as E  # noqa: E402
import opening  # noqa: E402

PARAMS_DIR = HERE / "params"
COLLECT_DIR = E.DATA_DIR / "opening" / "v3"
ONSET_E = [round(v, 1) for v in np.arange(1.0, 8.01, 0.5)]   # anchored readings: seconds after the onset
SCAN_LEN, SCAN_EVERY = 5.0, 5.0
FOLLOW_LENS = (1.5, 2.0, 3.0)
FOLLOW_LEN = 1.5
FOLLOW_AR = [k for k, _ in opening.OPENING_TEXTS]
FOLLOW_UR = ["latifa-1", "latifa-1q", "x-allah", "x-music"]
MARGIN = 0.15        # no training negative within this of passing (about one background sd of the Tasbih's score)
GRID_LOW = -3.1      # the lowest Tasbih threshold tried (its background in the openings: mean -3.33, sd 0.19)
CONTRAST_FLOOR = 0.6  # "Allah Allah" is read on windows whose Tasbih score is within this of the lowest threshold tried
WATCH_BELOW = 0.4
OPENING_TOLERANCE = (-1.0, 3.0)   # an onset this close to the truth's Tasbih is the opening's own


# MARK: - Collecting the readings

def onsets(levels: np.ndarray, voice_db: float, quiet_s: float) -> list[float]:
    """Frame starts of voice after quiet, as OpeningDetector arms (a frame of
    voice_db with none in the quiet_s before it)."""
    out, last = [], -1e9
    for i, db in enumerate(levels):
        if db >= voice_db:
            t = i / 10
            if t - last >= quiet_s:
                out.append(round(t, 1))
            last = t
    return out


def scan_points(levels: np.ndarray, p: dict) -> list[float]:
    """The cheap scan's reading times: multiples of SCAN_EVERY where voice lasts."""
    voice = levels >= p["arm"]["voice_db"]
    n = int(p["scan"]["voice_s"] * 10)
    c = np.concatenate([[0], np.cumsum(voice)])
    out = []
    step = int(round(SCAN_EVERY * 10))
    for i in range(step, len(levels) + 1, step):   # i = frames fed so far: now = i / 10
        if i >= n and c[i] - c[i - n] >= p["scan"]["voice_share"] * n and i >= SCAN_LEN * 10:
            out.append(round(i / 10, 1))
    return out


def window(x: np.ndarray, a: float, b: float) -> np.ndarray:
    """The samples of whole 100 ms frames from a to b (as the detector's clips)."""
    return x[int(round(a * 10)) * E.FRAME:int(round(b * 10)) * E.FRAME]


def collect_key(job) -> str:
    key, threads = job
    p = opening.merged({})
    x = E.load_wav(key)
    levels = E.frame_levels(x)
    cache = E.ScoreCache(key)
    sc = E.CachedScorer(cache, threads=threads)
    began = time.time()
    out = {}
    pre, longest = p["onset"]["pre_s"], p["onset"]["max_len_s"] or 99.0
    rows = []
    for on in onsets(levels, p["arm"]["voice_db"], p["arm"]["quiet_s"]):
        for e in ONSET_E:
            if on - pre < 0 or (on + e) * 10 > len(levels):
                continue
            s = sc(window(x, max(on - pre, on + e - longest), on + e), ["tasbih", "istighfar"], "ar")
            rows.append((on, e, s["tasbih"], s["istighfar"]))
    out["onset"] = np.array(rows, np.float32).reshape(-1, 4)
    rows = []
    for now in scan_points(levels, p):
        s = sc(window(x, now - SCAN_LEN, now), ["tasbih"], "ar")
        rows.append((now, s["tasbih"]))
    out["scan"] = np.array(rows, np.float32).reshape(-1, 2)
    truth = E.truth_opening(key)
    if truth and truth[0][1] == "tasbih":
        t0, t1 = truth[0][0], truth[-1][0]
        ends = np.round(np.arange(np.floor((t0 - 3) * 2) / 2, t1 + 10.01, 0.5), 1)
        rows = []
        for L in FOLLOW_LENS:
            for e in ends:
                clip = window(x, e - L, e)
                s = sc(clip, FOLLOW_AR, "ar") | sc(clip, FOLLOW_UR, "ur")
                rows.append([L, e] + [s[k] for k in FOLLOW_AR + FOLLOW_UR])
        out["follow"] = np.array(rows, np.float32)
        out["follow_names"] = np.array(["L", "end"] + FOLLOW_AR + FOLLOW_UR)
    cache.save()
    COLLECT_DIR.mkdir(parents=True, exist_ok=True)
    np.savez(COLLECT_DIR / f"{key}.npz", **out)
    return f"{key}: {len(out['onset'])} onset windows, {len(out['scan'])} scan windows, " \
           f"{len(out.get('follow', []))} follow windows; {sc.misses} new readings in {time.time() - began:.0f} s"


def collect_dense(job) -> str:
    """Every follow phrase on 1.5 s windows ending at every frame through the opening
    (the server-speed replays read whenever the reader is free)."""
    key, threads = job
    truth = E.truth_opening(key)
    if not truth or truth[0][1] != "tasbih":
        return f"{key}: no opening"
    x = E.load_wav(key)
    cache = E.ScoreCache(key)
    sc = E.CachedScorer(cache, threads=threads)
    began = time.time()
    t0, t1 = truth[0][0], truth[-1][0]
    n = 0
    for e in np.round(np.arange(math.floor(t0 * 10) / 10 - 1.0, t1 + 14.0, 0.1), 1):
        clip = window(x, e - FOLLOW_LEN, e)
        sc(clip, FOLLOW_AR, "ar")
        sc(clip, FOLLOW_UR, "ur")
        n += 1
    cache.save()
    return f"{key}: {n} dense follow windows; {sc.misses} new readings in {time.time() - began:.0f} s"


def run_pool(fn, keys: list, procs: int, threads: int) -> None:
    todo = sorted(keys, key=lambda k: -len(E.load_wav(k))) if procs > 1 else keys
    if procs <= 1:
        for k in todo:
            print(fn((k, threads)), flush=True)
        return
    with ProcessPoolExecutor(procs) as ex:
        for line in ex.map(fn, [(k, threads) for k in todo]):
            print(line, flush=True)


def load_collected(keys: list) -> dict:
    return {k: dict(np.load(COLLECT_DIR / f"{k}.npz")) for k in keys if (COLLECT_DIR / f"{k}.npz").exists()}


# MARK: - The windows, labelled

def onset_rows(data: dict) -> list[dict]:
    """Every anchored window: the opening's own onset or not."""
    out = []
    for key, d in data.items():
        truth = dict((s, t) for t, s in E.truth_opening(key))
        t0 = truth.get("tasbih")
        for on, e, tasbih, istighfar in d["onset"]:
            own = t0 is not None and OPENING_TOLERANCE[0] <= on - t0 <= OPENING_TOLERANCE[1]
            # an onset inside an opening (after its Tasbih) is neither: the Tasbih is not there to find
            inside = t0 is not None and not own and t0 < on <= truth.get("latifa-1", t0 + 40) + 2
            out.append(dict(key=key, onset=round(float(on), 1), e=float(e), tasbih=float(tasbih),
                            istighfar=float(istighfar), own=own, inside=inside))
    return out


def scan_rows(data: dict) -> list[dict]:
    out = []
    for key, d in data.items():
        truth = dict((s, t) for t, s in E.truth_opening(key))
        t0, t1 = truth.get("tasbih"), truth.get("latifa-1")
        for now, tasbih in d["scan"]:
            pos = t0 is not None and t0 + 2.0 <= now <= t0 + 14.0          # 5 s windows holding the Tasbih
            inside = t0 is not None and t0 - 1.0 <= now <= (t1 or t0 + 40) + 3.0
            out.append(dict(key=key, now=round(float(now), 1), tasbih=float(tasbih), pos=pos, inside=inside))
    return out


def add_contrast(rows: list[dict], floor: float, kind: str, threads: int = 2) -> None:
    """ "Allah Allah" on the windows whose Tasbih score is at least `floor` (cached)."""
    by_key: dict = {}
    for r in rows:
        if r["tasbih"] >= floor and "xallah" not in r:
            by_key.setdefault(r["key"], []).append(r)
    for key, todo in by_key.items():
        x = E.load_wav(key)
        cache = E.ScoreCache(key)
        sc = E.CachedScorer(cache, threads=threads)
        for r in todo:
            if kind == "onset":
                a = max(r["onset"] - 1.0, r["onset"] + r["e"] - (opening.DEFAULTS["onset"]["max_len_s"] or 99.0))
                clip = window(x, a, r["onset"] + r["e"])
            else:
                clip = window(x, r["now"] - SCAN_LEN, r["now"])
            r["xallah"] = sc(clip, ["x-allah"], "ur")["x-allah"]
        cache.save()


# MARK: - Fitting the thresholds

def passes(r: dict, t1: float, t2: float, slack: float = 0.0) -> bool:
    if r["tasbih"] < t1 - slack:
        return False
    return r["tasbih"] - r.get("xallah", 99.0) >= t2 - slack


def fit_box(pos: dict, neg: list[dict], grid1, grid2, order_key: str) -> dict:
    """The (threshold, contrast) box: no negative within MARGIN of passing; every
    training opening found; the soonest in all (the earliest passing window of
    each opening, by `order_key`); ties to the strictest Tasbih threshold with the
    loosest contrast (the contrast only vetoes the Zikr's "Allah Allah"; it is not
    there to turn openings away: holding out d12, whose opening leads "Allah Allah"
    by only -0.3..0.1 at first, a stricter-contrast tie cost it 2 s)."""
    best = None
    for t1 in grid1:
        for t2 in grid2:
            if any(passes(r, t1, t2, MARGIN) for r in neg):
                continue
            first = {}
            for key, rows in pos.items():
                hit = [r[order_key] for r in rows if passes(r, t1, t2)]
                first[key] = min(hit) if hit else None
            found = sum(v is not None for v in first.values())
            total = sum(v for v in first.values() if v is not None)
            score = (found, -total, t1, -t2)
            if best is None or score > best[0]:
                best = (score, t1, t2, first)
    if best is None:
        return dict(threshold=float(max(grid1)), contrast=float(max(grid2)), found=0, first={})
    (found, *_), t1, t2, first = best
    # how far the nearest negative is from passing (the margin actually kept)
    near = max((min(r["tasbih"] - t1, r["tasbih"] - r.get("xallah", 99.0) - t2) for r in neg), default=-9.0)
    return dict(threshold=round(float(t1), 3), contrast=round(float(t2), 3), found=found, n=len(pos),
                first={k: v for k, v in first.items()}, nearest_negative=round(float(near), 3))


def fit_thresholds(rows_on: list[dict], rows_scan: list[dict], train: list) -> dict:
    tr = set(train)
    on = [r for r in rows_on if r["key"] in tr]
    pos_on: dict = {}
    for r in on:
        if r["own"]:
            pos_on.setdefault(r["key"], []).append(r)
    neg_on = [r for r in on if not r["own"] and not r["inside"]]
    grid1 = [round(v, 2) for v in np.arange(GRID_LOW, -1.79, 0.05)]
    grid2 = [round(v, 2) for v in np.arange(-1.0, 1.01, 0.05)]
    onset = fit_box(pos_on, neg_on, grid1, grid2, "e")
    # the Istighfar alone (an opening joined after its Tasbih): above every non-opening onset
    ist_neg = max((r["istighfar"] for r in neg_on), default=-4.0)
    onset["istighfar"] = round(float(ist_neg + MARGIN + 0.1), 3)
    onset["istighfar_nearest_negative"] = round(float(ist_neg), 3)
    sc = [r for r in rows_scan if r["key"] in tr]
    pos_sc: dict = {}
    for r in sc:
        if r["pos"]:
            pos_sc.setdefault(r["key"], []).append(r)
    neg_sc = [r for r in sc if not r["inside"]]
    scan = fit_box(pos_sc, neg_sc, grid1, grid2, "now")
    scan["watch"] = round(scan["threshold"] - WATCH_BELOW, 3)
    return dict(onset=onset, scan=scan)


# MARK: - Fitting the follow model

def opening_spans(key: str) -> dict:
    """stage -> (truth start, next stage's start); the 1st Latifa's call taken as 4 s long."""
    truth = E.truth_opening(key)
    out = {}
    for i, (t, s) in enumerate(truth):
        out[s] = (t, truth[i + 1][0] if i + 1 < len(truth) else t + 4.0)
    return out


def fit_calib(data: dict, train: list, length: float = FOLLOW_LEN) -> dict:
    """Each follow phrase's background (mean, sd) at window length `length`: the
    training openings' windows that do not touch the phrase's own recitation."""
    out = {}
    names = None
    for key in train:
        if "follow" in data.get(key, {}):
            names = [str(n) for n in data[key]["follow_names"]]
            break
    if names is None:
        return out
    for phrase in names[2:]:
        stage = opening.PHRASE_STAGE.get(phrase)
        values = []
        for key in train:
            d = data.get(key, {})
            if "follow" not in d:
                continue
            rows = d["follow"][d["follow"][:, 0] == length]
            col = names.index(phrase)
            sp = opening_spans(key)
            end = rows[:, 1]
            if stage is not None and stage in sp:
                a, b = sp[stage]
                far = (end < a - 0.5) | (end - length > b + 0.5)
            else:
                far = np.ones(len(rows), bool)
            values.append(rows[far, col])
        v = np.concatenate(values) if values else np.zeros(0)
        if len(v) >= 10:
            out[phrase] = [round(float(v.mean()), 4), round(float(max(v.std(), 0.05)), 4)]
    return out


def fit_durations(train: list) -> dict:
    """Each recitation's usual length (log-normal: mean, coefficient of variation) from the truth."""
    lengths: dict = {}
    for key in train:
        for stage, (a, b) in opening_spans(key).items():
            if stage != "latifa-1":
                lengths.setdefault(stage, []).append(b - a)
    out = {}
    for stage in opening.STATES[:-1]:
        v = np.array(lengths.get(stage, [opening.DEFAULTS["follow"]["dur"][stage][0]]))
        sigma = max(float(np.log(v).std(ddof=1)) if len(v) > 2 else 0.3, 0.25)   # never narrower than +-25%
        out[stage] = [round(float(v.mean()), 3), round(math.sqrt(math.exp(sigma ** 2) - 1), 3)]
    return out


def fit_skip(train: list) -> dict:
    """How often the Istighfar is left out (+1 smoothing); any other recitation: lost by a dropout only."""
    with_opening = [k for k in train if any(s == "tasbih" for _, s in E.truth_opening(k))]
    skipped = sum(1 for k in with_opening if not any(s == "istighfar" for _, s in E.truth_opening(k)))
    return {"istighfar": round((skipped + 1) / (len(with_opening) + 2), 3), "other": 0.02}


def fit_level(train: list) -> dict:
    """The 1st Latifa's call before the opening's end (the drop's start), and the longest opening."""
    lags, lengths = [], []
    for key in train:
        truth = dict((s, t) for t, s in E.truth_opening(key))
        if "tasbih" not in truth or "latifa-1" not in truth:
            continue
        levels = E.frame_levels(E.load_wav(key))
        t0, t1 = truth["tasbih"], truth["latifa-1"]
        lengths.append(t1 - t0)
        i0 = int(round(t0 * 10))
        level = float(np.median([levels[i0 + 10 * k:i0 + 10 * (k + 1)].max() for k in range(10)]))
        quiet = levels < level - opening.DEFAULTS["level"]["drop_db"]
        n = int(round(opening.DEFAULTS["level"]["drop_s"] * 10))
        for i in range(int(round((t1 - 1.0) * 10)), len(levels) - n):
            if quiet[i:i + n].all():
                lags.append(i / 10 - t1)
                break
    return dict(lag_s=round(float(np.median(lags)), 2) if lags else 3.0,
                fallback_s=round(float(max(lengths) + 5.0), 1) if lengths else 40.0,
                lags=[round(v, 1) for v in lags])


def follow_score(grades: list) -> tuple:
    """How good a follow setting is on training openings: recitations ON THE
    PLATFORM (given + its 1 s) while still recited, plus the 1st Latifa there
    within 8 s of its call, minus heavy penalties for anything early, spurious
    or out of order; then the summed latency (less is better)."""
    good = bad = 0
    lat = 0.0
    for g in grades:
        bad += 5 * (len(g["false"]) + g["out_of_order"])
        for r in g["rows"]:
            if r["stage"] in E.MIDDLE or r["stage"] == "latifa-1":
                good += bool(r["during_ack"])
                if r["latency"] is not None:
                    lat += max(0.0, r["latency"])
                else:
                    lat += 15.0
    return (good - bad, -round(lat, 1))


_RUNS: dict = {}


def run_opening(key: str, params: dict, mode: str, cost: dict, threads: int = 2) -> dict:
    """The detector over the opening only (15 s before its Tasbih to 20 s after the 1st
    Latifa); the same run (same parameters, truth and timing) is made once per process."""
    memo = json.dumps([key, mode, E.TRUTH_MODE["mode"], {k: v for k, v in params.items() if k != "fit"}],
                      sort_keys=True, default=str)
    if memo not in _RUNS:
        truth = E.truth_opening(key)
        t0, t1 = truth[0][0], truth[-1][0]
        res = E.replay(key, params, mode, start=max(0.0, t0 - 15.0), end=t1 + 20.0, cost=cost, threads=threads)
        _RUNS[memo] = E.grade(key, res)
    return _RUNS[memo]


def fit_follow(base: dict, train: list, cost: dict, mode: str = "server") -> dict:
    """beta/show_p, then show_z/latifa_z, by the training openings at the server's speed."""
    openings = [k for k in train if k in E.WITH_OPENING]
    if not openings:
        return {}
    tried = []

    def evaluate(follow: dict) -> tuple:
        params = copy.deepcopy(base)
        params["follow"] = params["follow"] | follow
        grades = [run_opening(k, params, mode, cost) for k in openings]
        sc = follow_score(grades)
        tried.append(dict(follow, score=list(sc)))
        return sc

    # ties go to the more cautious setting (higher show_p, show_z, latifa_z; lower beta)
    best = None
    # design floors: never a stage the model holds less likely than not (show_p >= 0.5), nor
    # one whose own words were not at least half a background sd up (show_z), nor the 1st
    # Latifa without its call's words a background sd up (latifa_z)
    # the evidence's scale: each phrase's own background sd, or one sd for all (the phrases'
    # pooled background sd): per-phrase offsets and one slope
    pooled = round(float(np.sqrt(np.mean([sd ** 2 for _, sd in base["follow"]["calib"].values()]))), 3)
    for scale, beta, show_p in itertools.product(("own", pooled), (0.3, 0.5, 0.8, 1.2), (0.5, 0.6, 0.7, 0.8)):
        sc = evaluate({"scale": scale, "beta": beta, "show_p": show_p})
        key = (sc, show_p, -beta)
        if best is None or key > best[0]:
            best = (key, {"scale": scale, "beta": beta, "show_p": show_p})
    chosen = dict(best[1])
    best2 = None
    for show_z, latifa_z in itertools.product((0.5, 1.0, 2.0), (1.0, 2.0, 3.0)):
        sc = evaluate(chosen | {"show_z": show_z, "latifa_z": latifa_z})
        key = (sc, show_z, latifa_z)
        if best2 is None or key > best2[0]:
            best2 = (key, {"show_z": show_z, "latifa_z": latifa_z})
    chosen |= best2[1]
    return dict(chosen=chosen, score=list(best2[0][0]), tried=tried)


# MARK: - One fold

def fit_fold(data: dict, rows_on: list, rows_scan: list, train: list, cost: dict, follow_mode: str) -> dict:
    th = fit_thresholds(rows_on, rows_scan, train)
    openings = [k for k in train if k in E.WITH_OPENING]
    level = fit_level(openings)
    params = opening.merged({})
    params["onset"] |= {"threshold": th["onset"]["threshold"], "contrast": th["onset"]["contrast"],
                        "istighfar": th["onset"]["istighfar"]}
    params["scan"] |= {"threshold": th["scan"]["threshold"], "contrast": th["scan"]["contrast"],
                       "watch": th["scan"]["watch"]}
    params["follow"] |= {"len_s": FOLLOW_LEN, "every_s": 0.5, "reach": 1, "calib": fit_calib(data, openings),
                         "dur": fit_durations(openings), "skip": fit_skip(openings)}
    params["level"] |= {"lag_s": level["lag_s"], "fallback_s": level["fallback_s"]}
    follow = fit_follow(params, train, cost, follow_mode)
    if follow:
        params["follow"] |= follow["chosen"]
    params["fit"] = dict(train=sorted(train), made=time.strftime("%Y-%m-%d %H:%M:%S"), margin=MARGIN,
                         truth=E.TRUTH_MODE["mode"],
                         onset=th["onset"], scan=th["scan"], level=level, follow=follow, follow_mode=follow_mode)
    return params


def write(params: dict, path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(params, indent=1, ensure_ascii=False), encoding="utf-8")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--keys", default=",".join(E.ALL_KEYS))
    ap.add_argument("--procs", type=int, default=2)
    ap.add_argument("--threads", type=int, default=2)
    ap.add_argument("--collect-only", action="store_true")
    ap.add_argument("--no-collect", action="store_true", help="fit from what is collected")
    ap.add_argument("--follow-mode", default="server", choices=("server", "inline"))
    ap.add_argument("--folds", default="all," + ",".join(E.ALL_KEYS), help="'all' and/or held-out keys")
    ap.add_argument("--out-dir", default=str(PARAMS_DIR), help="where the parameter files go")
    ap.add_argument("--truth", default="given", choices=("given", "refined"),
                    help="fit on the truth files, or with eval_opening.REFINED's word-timed starts")
    args = ap.parse_args()
    E.TRUTH_MODE["mode"] = args.truth
    keys = [k for k in args.keys.split(",") if k]
    if not args.no_collect:
        missing = [k for k in keys if not (COLLECT_DIR / f"{k}.npz").exists()]
        if missing:
            run_pool(collect_key, missing, args.procs, args.threads)
        run_pool(collect_dense, [k for k in keys if k in E.WITH_OPENING], args.procs, args.threads)
    if args.collect_only:
        return
    data = load_collected(keys)
    rows_on, rows_scan = onset_rows(data), scan_rows(data)
    floor = GRID_LOW - MARGIN - 0.05
    print("reading 'Allah Allah' on the windows near the thresholds ...", flush=True)
    add_contrast(rows_on, floor, "onset", args.threads)
    add_contrast(rows_scan, floor, "scan", args.threads)
    cost = E.load_cost()
    for fold in [f for f in args.folds.split(",") if f]:
        train = [k for k in keys if k != fold] if fold != "all" else list(keys)
        began = time.time()
        params = fit_fold(data, rows_on, rows_scan, train, cost, args.follow_mode)
        name = "opening-all.json" if fold == "all" else f"opening-loso-{fold}.json"
        write(params, Path(args.out_dir) / name)
        f = params["fit"]
        print(f"{name}: onset {f['onset']['threshold']}/{f['onset']['contrast']} (found {f['onset']['found']}/"
              f"{f['onset']['n']}, nearest negative {f['onset']['nearest_negative']}), istighfar {f['onset']['istighfar']}; "
              f"scan {f['scan']['threshold']}/{f['scan']['contrast']}; follow {f['follow'].get('chosen')} "
              f"{f['follow'].get('score')}; level lag {f['level']['lag_s']} ({time.time() - began:.0f} s)", flush=True)


if __name__ == "__main__":
    main()
