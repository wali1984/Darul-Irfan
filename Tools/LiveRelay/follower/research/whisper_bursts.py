"""Whisper-small closed-set scores (the picker's exact path) and pooled encoder
embeddings for every clip in follower-data/bursts/events.json, plus the call
clips' audio as a reusable template set.

    python whisper_bursts.py [--procs 3] [--threads 2]
      -> follower-data/bursts/whisper_<key>.npz, follower-data/clips/calls_audio.npz
"""
from __future__ import annotations

import os

os.environ.setdefault("HF_HUB_OFFLINE", "1")

import argparse
import json
import time
from concurrent.futures import ProcessPoolExecutor

import numpy as np

import common as C


def pools(enc: np.ndarray, clip: np.ndarray) -> dict:
    """Pooled 768-d embeddings from the encoder output (20 ms per frame;
    frame 0 = the clip's start = the burst's time - CLIP_BEFORE)."""
    n_real = min(len(enc), len(clip) // 320)
    e = enc[:n_real].astype(np.float32)
    blocks = clip[:n_real * 320].astype(np.float64).reshape(n_real, 320)
    energy = 20 * np.log10(np.sqrt((blocks ** 2).mean(1)) + 1)
    w = np.exp((energy - energy.max()) / 3.0)
    w /= w.sum()
    return dict(emb_mean=e.mean(0), emb_call=enc[10:100].astype(np.float32).mean(0),
                emb_att=(w[:, None] * e).sum(0), emb_max=e.max(0))


def work(job: tuple) -> str:
    key, threads = job
    from whisper_clip import ClipScorer, clip_at
    rows = [r for r in json.load(open(C.OUT_DIR / "bursts" / "events.json", encoding="utf-8")) if r["key"] == key]
    x = C.load_wav(key)
    sc = ClipScorer(threads=threads)
    t0 = time.time()
    out = {k: [] for k in ("t", "scores", "opening_ur", "opening_ar", "emb_mean", "emb_call", "emb_att", "emb_max",
                           "t_encode", "t_align", "cpu")}
    for r in rows:
        clip = clip_at(x, r["t"])
        cpu = time.process_time()
        res = sc.score(clip, opening=True)
        out["cpu"].append(time.process_time() - cpu)
        out["t"].append(r["t"])
        for k in ("scores", "opening_ur", "opening_ar", "t_encode", "t_align"):
            out[k].append(res[k])
        for k, v in pools(res["enc"], clip).items():
            out[k].append(v)
    arrays = {k: np.array(v, dtype=np.float16 if k.startswith("emb") else np.float32) for k, v in out.items()}
    np.savez_compressed(C.OUT_DIR / "bursts" / f"whisper_{key}.npz", **arrays)
    return f"{key}: {len(rows)} clips in {time.time() - t0:.0f} s (median encode {np.median(out['t_encode']):.2f} s, align {np.median(out['t_align']):.2f} s)"


def save_call_audio() -> None:
    """The truth calls' clips [t - 0.3, t + 5.0] as int16, for template work."""
    from whisper_clip import clip_at
    keys, stages, times, clips = [], [], [], []
    for key in C.KEYS:
        x = C.load_wav(key)
        for t, s, conf in C.truth_calls(key):
            if s in C.CALL_STAGES:
                clip = clip_at(x, t)
                if len(clip) < 84800:
                    clip = np.pad(clip, (0, 84800 - len(clip)))
                keys.append(key); stages.append(s); times.append(t); clips.append(clip[:84800])
    (C.OUT_DIR / "clips").mkdir(parents=True, exist_ok=True)
    np.savez_compressed(C.OUT_DIR / "clips" / "calls_audio.npz", key=np.array(keys), stage=np.array(stages),
                        t=np.array(times), audio=np.stack(clips).astype(np.int16), rate=16000, clip_before=0.3)
    print("saved", len(clips), "call clips")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--procs", type=int, default=3)
    ap.add_argument("--threads", type=int, default=2)
    args = ap.parse_args()
    keys = sorted({r["key"] for r in json.load(open(C.OUT_DIR / "bursts" / "events.json", encoding="utf-8"))},
                  key=lambda k: -os.path.getsize(C.REC_DIR / C.RECORDINGS[k]))
    save_call_audio()
    with ProcessPoolExecutor(args.procs) as ex:
        for line in ex.map(work, [(k, args.threads) for k in keys]):
            print(line, flush=True)
