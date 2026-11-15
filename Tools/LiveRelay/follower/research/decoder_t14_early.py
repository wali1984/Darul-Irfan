"""The early (3-s) clip scores of t14's gated live bursts, which
bursts/whisper_cliplen.npz (made before t14 was labelled) does not have:
the same clip ([t - 0.3, t + 3.0]) and the same scoring (whisper_clip.ClipScorer
= Picker.score), so the decoder replay can use t14's early checks too.

    python decoder_t14_early.py   -> follower-data/decoder/cliplen_t14.npz  (key, t, after, scores)
"""
from __future__ import annotations

import os

os.environ.setdefault("HF_HUB_OFFLINE", "1")

import json

import numpy as np

import common as C

OUT = C.OUT_DIR / "decoder" / "cliplen_t14.npz"


def main() -> None:
    from whisper_clip import ClipScorer, clip_at
    rows = [r for r in json.load(open(C.OUT_DIR / "bursts" / "events.json", encoding="utf-8"))
            if r["key"] == "t14" and "live" in r["sources"] and r["gate_static"]]
    x = C.load_wav("t14")
    scorer = ClipScorer(threads=2)
    ts, scores = [], []
    for r in rows:
        ts.append(float(r["t"]))
        scores.append(scorer.score(clip_at(x, float(r["t"]), after=3.0))["scores"].astype(np.float32))
    OUT.parent.mkdir(parents=True, exist_ok=True)
    np.savez_compressed(OUT, key=np.array(["t14"] * len(ts)), t=np.array(ts, np.float32),
                        after=np.full(len(ts), 3.0, np.float32), scores=np.array(scores))
    print(f"{len(ts)} t14 bursts scored on 3-s clips ->", OUT)


if __name__ == "__main__":
    main()
