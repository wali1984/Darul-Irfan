"""The picker's closed-set call scoring (relay/audio_picker.py Picker.score),
reproduced step for step, plus the encoder output it computes on the way
(for embeddings). Whisper small, int8, CPU, the same phrase list.

    python whisper_clip.py --verify     checks the scores equal Picker.score on a few clips
"""
from __future__ import annotations

import os

os.environ.setdefault("HF_HUB_OFFLINE", "1")   # the models are cached; never reach the network

import sys
import time

import numpy as np

import common as C

AP = C.picker_module()
PHRASE_KEYS = [k for k, _ in AP.PHRASES]

# Extra closed-set phrases for the opening recitations (research only: the
# opening's fixed texts, scored the same way; no spellings are matched).
OPENING_PHRASES = [
    ("o-tasbih", "سبحان اللہ والحمد للہ ولا الہ الا اللہ واللہ اکبر"),
    ("o-istighfar", "استغفر اللہ ربی من کل ذنب و اتوب الیہ"),
    ("o-shahadah", "اشہد ان لا الہ الا اللہ و اشہد ان محمدا عبدہ و رسولہ"),
    ("o-taawwudh", "اعوذ باللہ من الشیطان الرجیم"),
    ("o-basmalah", "بسم اللہ الرحمن الرحیم"),
]


class ClipScorer:
    def __init__(self, threads: int = 2, name: str = "small") -> None:
        from faster_whisper import WhisperModel
        self.model = WhisperModel(name, device="cpu", compute_type="int8", cpu_threads=threads, local_files_only=True)
        tok = self.model.hf_tokenizer
        self.start = tok.encode("<|startoftranscript|><|ur|><|transcribe|><|notimestamps|>", add_special_tokens=False).ids
        self.start_ar = tok.encode("<|startoftranscript|><|ar|><|transcribe|><|notimestamps|>", add_special_tokens=False).ids
        self.phrases = [tok.encode(" " + text, add_special_tokens=False).ids for _, text in AP.PHRASES]
        self.opening = [tok.encode(" " + text, add_special_tokens=False).ids for _, text in OPENING_PHRASES]

    def encode(self, clip: np.ndarray):
        """Exactly Picker.score's features and encoder call."""
        import ctranslate2
        model = self.model
        features = model.feature_extractor(clip.astype(np.float32) / 32768)
        frames = min(3000, len(clip) // 160 + 100)
        if features.shape[1] >= frames:
            features = features[:, :frames]
        else:
            features = np.pad(features, ((0, 0), (0, frames - features.shape[1])), constant_values=float(features.min()))
        encoded = model.model.encode(ctranslate2.StorageView.from_array(np.ascontiguousarray(features[None], dtype=np.float32)),
                                     to_cpu=True)
        return encoded, frames

    def align(self, encoded, frames: int, phrases: list, start=None) -> np.ndarray:
        """Exactly Picker.score's align call: mean token log-probability per phrase."""
        import ctranslate2
        batch = ctranslate2.StorageView.from_array(np.ascontiguousarray(np.repeat(np.array(encoded), len(phrases), 0)))
        results = self.model.model.align(batch, start or self.start, phrases, [frames] * len(phrases))
        return np.array([float(np.mean(np.log(np.maximum(np.array(r.text_token_probs), 1e-9)))) for r in results])

    def score(self, clip: np.ndarray, opening: bool = False) -> dict:
        """Scores (17, PHRASES order), the encoder output (T x 768, float32),
        and the seconds each step took."""
        t0 = time.perf_counter()
        encoded, frames = self.encode(clip)
        t1 = time.perf_counter()
        scores = self.align(encoded, frames, self.phrases)
        t2 = time.perf_counter()
        out = dict(scores=scores, enc=np.array(encoded)[0], frames=frames, t_encode=t1 - t0, t_align=t2 - t1)
        if opening:
            out["opening_ur"] = self.align(encoded, frames, self.opening, self.start)
            out["opening_ar"] = self.align(encoded, frames, self.opening, self.start_ar)
        return out


def clip_at(x: np.ndarray, t: float, before: float = None, after: float = None) -> np.ndarray:
    """The picker's call clip for a burst at t: [t - CLIP_BEFORE, t + CLIP_AFTER]
    (Picker._check takes whole 100 ms frames from the burst's frame)."""
    before = AP.CLIP_BEFORE if before is None else before
    after = AP.CLIP_AFTER if after is None else after
    a = int(round((t - before) * 10)) * C.FRAME
    b = int(round((t + after) * 10)) * C.FRAME
    return x[max(0, a):max(0, b)].copy()


def verify() -> None:
    """Our path equals Picker.score (same model, same threads) on clips from d14."""
    x = C.load_wav("d14")
    picker = AP.Picker(lambda *a: None, lambda: None, inline=True, threads=2)
    picker._load_call()
    ours = ClipScorer(threads=2)
    worst = 0.0
    for t in (3298.3, 3787.1, 3932.1, 4653.2, 4589.7):
        clip = clip_at(x, t)
        a = picker.score(clip)
        b = ours.score(clip)["scores"]
        diff = max(abs(a[k] - b[i]) for i, k in enumerate(PHRASE_KEYS))
        worst = max(worst, diff)
        best = max((k for k in PHRASE_KEYS if not k.startswith("x-")), key=lambda k: a[k])
        print(f"t={t}: max |diff| {diff:.6f}; best stage phrase {best} {a[best]:.2f}; x-music {a['x-music']:.2f}")
    print("VERIFIED identical" if worst < 1e-5 else f"DIFFERENT (max {worst})")


if __name__ == "__main__":
    if "--verify" in sys.argv:
        verify()
