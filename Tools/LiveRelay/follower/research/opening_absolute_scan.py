"""Absolute closed-set scores of the opening's texts: on the real openings
(positives) and on Bayan speech (negatives), for fit_confirm.py.

A follow reading (opening.py) is a 1.5 s window scored against the phrases of
the recitation the detector believes is under way and of the next one, with
the Arabic prompt (and the 1st Latifa's call phrases with the Urdu prompt).
This script makes those readings with the detector's own batches (CTranslate2
int8 align scores a batch of only short phrases differently, so every batch
the live detector can make is made as it is), on:
  * every recorded opening: windows ending every 0.5 s from 3 s before the
    Tasbih to 8 s after the 1st Latifa's call;
  * every recorded Bayan: b10, bayan-1, bayan-2, zikr-2 (whole files) and the
    Bayans before and after the Zikr inside the Daily recordings (truth
    timelines): windows ending every 1.5 s;
  * the Tahajjud's start and room sounds for the 'Zikr began' rule: the first
    40 s of sound in t10-t14 and t13's mic hum, with "Allah Allah"/"music".

    python opening_absolute_scan.py --procs 4          # every recording, 1 thread each
Writes follower-data/opening/absolute/<name>.npz (end, batch scores). Research only.
"""
from __future__ import annotations

import os

os.environ.setdefault("HF_HUB_OFFLINE", "1")

import argparse
import sys
import time
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
FOLLOWER = HERE.parent
LIVE = FOLLOWER.parent
for _p in (str(LIVE / "tests"), str(FOLLOWER)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

RATE = 16000
LEN = 1.5
# The detector's batches: the state and the next one (reach 1), as opening._candidates groups them.
BATCHES = {
    "A": ("ar", ["tasbih", "tasbih-b", "istighfar"]),           # tasbih + istighfar
    "B": ("ar", ["istighfar", "shahadah", "shahadah-b"]),       # istighfar + shahadah
    "C": ("ar", ["shahadah", "shahadah-b", "taawwudh"]),        # shahadah + taawwudh
    "D": ("ar", ["taawwudh", "basmalah"]),                      # taawwudh + basmalah
    "E": ("ar", ["basmalah"]),                                  # basmalah + latifa-1 (Arabic part)
    "F": ("ur", ["latifa-1", "latifa-1q"]),                     # the 1st Latifa's call (Urdu part)
    "G": ("ur", ["x-allah", "x-music"]),                        # the Zikr's own words, the room's noise
}
OUT = None


def columns() -> list[str]:
    return [f"{b}:{p}" for b, (_, ids) in BATCHES.items() for p in ids]


def jobs() -> list[dict]:
    import bench_follower as B
    import eval_opening as EO
    out = []
    openings = ["d10", "d11", "d12", "d13", "d14", "t10", "t12", "t13"]
    for key in openings:
        truth = EO.truth_opening(key, refined=False)
        t0 = min(t for t, s in truth)
        l1 = max(t for t, s in truth if s == "latifa-1")
        ends = np.round(np.arange(t0 - 3.0, l1 + 8.0 + 1e-6, 0.5), 2)
        out.append(dict(name=f"open-{key}", wav=str(B.RECORDINGS_DIR / B.KEYS[key]), ends=ends.tolist()))
    spans = {"d11": [(3216.8, 3474.0), (6611.0, 6837.4)], "d13": [(1199.2, 1773.0), (4998.4, 5555.0)],
             "d14": [(1808.5, 2293.0), (5553.9, 6435.9)], "d10": [(2510.7, 3384.9)]}
    for key, ss in spans.items():
        ends = np.concatenate([np.arange(a + LEN, b, 1.5) for a, b in ss])
        out.append(dict(name=f"bayan-{key}", wav=str(B.RECORDINGS_DIR / B.KEYS[key]), ends=np.round(ends, 2).tolist()))
    for name, file in B.BAYANS.items():
        path = B.find_bayan(file)
        if path is None:
            continue
        x = B.read_wav(path)
        ends = np.arange(LEN, len(x) / RATE, 1.5)
        out.append(dict(name=f"bayan-{name}", wav=str(path), ends=np.round(ends, 2).tolist()))
    # the Tahajjud's start: every 0.5 s through the first 60 s of sound; t13's mic hum
    for key in ("t10", "t11", "t12", "t13", "t14"):
        x = B.read_wav(B.RECORDINGS_DIR / B.KEYS[key])
        n = len(x) // 1600
        peak = np.abs(x[:n * 1600].reshape(n, 1600).astype(np.int32)).max(1)
        first = int(np.argmax(peak >= 200)) / 10
        ends = np.arange(first + LEN, first + 60.0, 0.5)
        out.append(dict(name=f"start-{key}", wav=str(B.RECORDINGS_DIR / B.KEYS[key]), ends=np.round(ends, 2).tolist()))
    out.append(dict(name="hum-t13", wav=str(B.RECORDINGS_DIR / B.KEYS["t13"]),
                    ends=np.round(np.arange(2134.4 + LEN, 2134.4 + 40.0, 0.5), 2).tolist()))
    return out


def run(job: dict) -> str:
    import bench_follower as B
    import opening
    path = OUT / f"{job['name']}.npz"
    if path.exists():
        return f"{job['name']}: saved"
    began = time.time()
    x = B.read_wav(job["wav"])
    scorer = opening.PhraseScorer(threads=1)
    cols = columns()
    ends = np.array(job["ends"], float)
    S = np.full((len(ends), len(cols)), np.nan, np.float32)
    for i, end in enumerate(ends):
        b = int(round(end * 10)) * 1600
        a = b - int(round(LEN * 10)) * 1600
        if a < 0 or b > len(x):
            continue
        clip = x[a:b].copy()
        j = 0
        for _, (language, ids) in BATCHES.items():
            res = scorer(clip, ids, language)
            for p in ids:
                S[i, j] = res[p]
                j += 1
    np.savez_compressed(path, ends=ends, scores=S, columns=np.array(cols))
    return f"{job['name']}: {len(ends)} windows in {time.time() - began:.0f} s"


def main() -> None:
    global OUT
    ap = argparse.ArgumentParser()
    ap.add_argument("--procs", type=int, default=4)
    ap.add_argument("--only", default="")
    args = ap.parse_args()
    import bench_follower as B
    OUT = B.DATA_DIR / "opening" / "absolute"
    OUT.mkdir(parents=True, exist_ok=True)
    todo = [j for j in jobs() if not args.only or j["name"] in args.only.split(",")]
    todo.sort(key=lambda j: -len(j["ends"]))
    print(f"{len(todo)} jobs, {sum(len(j['ends']) for j in todo)} windows", flush=True)
    with ProcessPoolExecutor(max_workers=args.procs, initializer=_init, initargs=(str(OUT),)) as pool:
        for line in pool.map(run, todo):
            print(line, flush=True)


def _init(out: str) -> None:
    global OUT
    OUT = Path(out)


if __name__ == "__main__":
    main()
