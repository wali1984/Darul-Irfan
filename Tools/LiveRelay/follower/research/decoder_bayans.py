"""The Bayan-only recordings as burst event streams for the decoder replay.

The live burst finder (audio_picker.Bursts, fed the 100 ms levels frame by
frame) over each Bayan recording (no Zikr in them: any stage given is a
false stage), the static gate, and the closed-set scores of every gated
burst with the picker's own call clip ([t - 0.3, t + 5.0]) and the short
early clip ([t - 0.3, t + 3.0]), Whisper small int8 exactly as Picker.score
(whisper_clip.ClipScorer).

    python decoder_bayans.py   -> follower-data/decoder/bayan_bursts.npz

Research only: the laptop, the recordings; nothing on the relay server.
"""
from __future__ import annotations

import os

os.environ.setdefault("HF_HUB_OFFLINE", "1")

import wave
from pathlib import Path

import numpy as np

import common as C
from bursts_build import live_bursts

AP = C.picker_module()
BAYANS = {"b10": C.REC_DIR / "daily-20261110-bayan.wav"}
SIBLING = C.REC_DIR.parent / "DarulIrfan-iOS-liverelay" / "Tools" / "LiveRelay" / "tests" / "recordings"
for _name in ("bayan-1", "bayan-2", "zikr-2"):
    BAYANS[_name] = SIBLING / f"{_name}.wav"
OUT = C.OUT_DIR / "decoder" / "bayan_bursts.npz"


def read(path: Path) -> np.ndarray:
    with wave.open(str(path), "rb") as wf:
        assert wf.getframerate() == C.RATE and wf.getnchannels() == 1 and wf.getsampwidth() == 2, path
        return np.frombuffer(wf.readframes(wf.getnframes()), dtype=np.int16)


def main() -> None:
    from whisper_clip import ClipScorer, clip_at
    scorer = ClipScorer(threads=2)
    rows = {k: [] for k in ("name", "t", "peak", "bg", "voiced", "dur", "gate", "scores5", "scores3", "duration")}
    for name, path in BAYANS.items():
        if not path.exists():
            print(f"{name}: {path} not found, skipped")
            continue
        x = read(path)
        db = C.frame_db(x)
        found = live_bursts(db)
        gated = 0
        for b in found:
            gate = b["peak"] >= AP.GATE_PEAK and b["peak"] - b["bg"] >= AP.GATE_OVER and b["voiced"] >= AP.GATE_VOICED
            s5 = s3 = np.full(len(AP.PHRASES), np.nan, dtype=np.float32)
            if gate:
                gated += 1
                s5 = scorer.score(clip_at(x, b["t"]))["scores"].astype(np.float32)
                s3 = scorer.score(clip_at(x, b["t"], after=3.0))["scores"].astype(np.float32)
            rows["name"].append(name); rows["t"].append(b["t"]); rows["peak"].append(b["peak"])
            rows["bg"].append(b["bg"]); rows["voiced"].append(b["voiced"]); rows["dur"].append(b["dur"])
            rows["gate"].append(gate); rows["scores5"].append(s5); rows["scores3"].append(s3)
            rows["duration"].append(len(x) / C.RATE)
        print(f"{name}: {len(x) / C.RATE:.0f} s, {len(found)} bursts, {gated} gated")
    OUT.parent.mkdir(parents=True, exist_ok=True)
    np.savez_compressed(OUT, **{k: np.array(v) for k, v in rows.items()})
    print("wrote", OUT)


if __name__ == "__main__":
    main()
