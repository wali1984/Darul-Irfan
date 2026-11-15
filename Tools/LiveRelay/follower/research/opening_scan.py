"""The opening's start from the sound: can the first seconds of the opening
recitation (Tasbih) be told from a Bayan's talk, a Bayan's start out of
silence, the Shajra and the Zikr's own sound - by closed-set scoring of the
opening's fixed texts (no spellings), by Whisper-embedding similarity to
other days' openings, or by MFCC+DTW against other days' Tasbih?

Windows of 5 s (the picker's talk-reading length) every 10 s over all talk
and sound outside the Lataif/Muraqabat, every 1 s through each opening,
and every 60 s through the Lataif and Muraqabat (negatives).

    python opening_scan.py [--procs 3]   -> follower-data/opening/windows_<key>.npz,
                                            follower-data/results/opening_scan.json
"""
from __future__ import annotations

import os

os.environ.setdefault("HF_HUB_OFFLINE", "1")

import argparse
import time
from concurrent.futures import ProcessPoolExecutor

import numpy as np

import common as C

WIN = 5.0
OUT = C.OUT_DIR / "opening"


def windows(key: str) -> np.ndarray:
    sec = np.load(C.OUT_DIR / "seconds" / f"{key}.npz")
    zero = sec["X"][:, list(sec["names"]).index("zero_frac")]
    ty = sec["type"]
    n = len(zero)
    starts = set()
    if key not in C.TIMELINES:   # an unlabelled negative-only recording (b10: a Bayan): every 5 s with sound
        return np.array([round(float(s), 1) for s in np.arange(0, n - WIN, 5.0) if zero[int(s):int(s) + int(WIN)].mean() < 0.6])
    talk = [C.TYPES.index(x) for x in ("waiting", "bayan", "opening", "bayan-after", "silence", "shajra", "dua")]
    for s in np.arange(0, n - WIN, 10.0):
        i = int(s)
        if ty[i] in talk and zero[i:i + int(WIN)].mean() < 0.6:
            starts.add(round(float(s), 1))
    for s in np.arange(0, n - WIN, 60.0):
        i = int(s)
        if ty[i] in (C.TYPES.index("latifa"), C.TYPES.index("muraqaba")) and zero[i:i + int(WIN)].mean() < 0.6:
            starts.add(round(float(s), 1))
    calls = {s: t for t, s, _ in C.truth_calls(key)} if (C.GT_DIR / f"{key}.json").exists() else {}
    if "tasbih" in calls:
        t0 = calls["tasbih"]
        for s in np.arange(t0 - 4.0, calls.get("latifa-1", t0 + 25), 1.0):
            starts.add(round(float(s), 1))
    return np.array(sorted(starts))


def work(job) -> str:
    key, threads = job
    from whisper_clip import ClipScorer, AP
    from whisper_bursts import pools
    sc = ClipScorer(threads=threads)
    x = C.load_wav(key)
    st = windows(key)
    tok = sc.model.hf_tokenizer
    refs = [tok.encode(" " + text, add_special_tokens=False).ids for k, text in AP.PHRASES if k in ("x-music", "x-allah")]
    tasbih = sc.opening[:1]   # only the Tasbih's text (the opening's first 5 s), to keep the scan affordable
    acc = {k: [] for k in ("ur", "ar", "ref", "emb_mean", "t_encode", "t_align")}
    t0 = time.time()
    for s in st:
        clip = x[int(s * C.RATE):int((s + WIN) * C.RATE)]
        a = time.perf_counter()
        enc, frames = sc.encode(clip)
        acc["t_encode"].append(time.perf_counter() - a)
        b = time.perf_counter()
        both = sc.align(enc, frames, tasbih + refs, sc.start)
        acc["ur"].append(both[:1])
        acc["ref"].append(both[1:])
        acc["ar"].append(sc.align(enc, frames, tasbih, sc.start_ar))
        acc["t_align"].append(time.perf_counter() - b)
        acc["emb_mean"].append(pools(np.array(enc)[0], clip)["emb_mean"])
    OUT.mkdir(parents=True, exist_ok=True)
    np.savez_compressed(OUT / f"windows_{key}.npz", start=st, ur=np.array(acc["ur"], np.float32), ar=np.array(acc["ar"], np.float32),
                        ref=np.array(acc["ref"], np.float32), emb_mean=np.array(acc["emb_mean"], np.float16),
                        t_encode=np.array(acc["t_encode"], np.float32), t_align=np.array(acc["t_align"], np.float32))
    return f"{key}: {len(st)} windows in {time.time() - t0:.0f} s"


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--procs", type=int, default=3)
    ap.add_argument("--threads", type=int, default=2)
    ap.add_argument("--keys", default=",".join(C.KEYS))
    args = ap.parse_args()
    keys = [k for k in args.keys.split(",") if not (OUT / f"windows_{k}.npz").exists()]
    keys.sort(key=lambda k: -len(windows(k)))
    print({k: len(windows(k)) for k in keys}, flush=True)
    with ProcessPoolExecutor(args.procs) as ex:
        for line in ex.map(work, [(k, args.threads) for k in keys]):
            print(line, flush=True)
