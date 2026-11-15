"""Shared paths, recordings, truth timelines and helpers for the follower research.

Research only: runs on the laptop, never on the relay server. Everything here
reads the recordings and the hand-labelled truth in relay-recordings/ and
writes to relay-recordings/follower-data/.
"""
from __future__ import annotations

import importlib.util
import json
import sys
import wave
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
LIVE_RELAY = HERE.parents[1]                      # .../Tools/LiveRelay
RELAY_DIR = LIVE_RELAY / "relay"
REC_DIR = LIVE_RELAY.parents[2] / "relay-recordings"   # .../Darul Irfan/relay-recordings
GT_DIR = REC_DIR / "ground-truth"
OUT_DIR = REC_DIR / "follower-data"

RATE = 16_000
FRAME = RATE // 10   # 100 ms, as the picker

RECORDINGS = {
    "d10": "daily-20261110-zikr.wav", "d11": "daily-20261111-full.wav", "d12": "daily-20261112-full.wav",
    "d13": "daily-20261113.wav", "d14": "daily-20261114.wav",
    "t9": "tahajjud-20261109.wav", "t10": "tahajjud-20261110.wav", "t11": "tahajjud-20261111.wav",
    "t12": "tahajjud-20261112.wav", "t13": "tahajjud-20261113.wav",
    "t14": "tahajjud-20261114.wav",
    "b10": "daily-20261110-bayan.wav",   # a Bayan only (10 Nov), no Zikr: pure negatives
}
KEYS = ["d10", "d11", "d12", "d13", "d14", "t9", "t10", "t11", "t12", "t13"]

LATIFAS = [f"latifa-{n}" for n in range(1, 8)]
MURAQABAT = ["ahadiyat", "maiyyat", "aqrabiyyat", "sair-kaaba", "rauza-athar", "masjid-nabawi"]
OPENING = ["tasbih", "istighfar", "shahadah", "taawwudh", "basmalah"]
SEQUENCE = OPENING + LATIFAS + ["raabta"] + MURAQABAT + ["shajra"]
CALL_STAGES = LATIFAS + ["raabta"] + MURAQABAT + ["shajra"]   # stages with a spoken call
PHASES = ["waiting", "bayan", "bayan-after", "dua"]

# Segment types (what the room is doing), per second.
TYPES = ["silence", "waiting", "bayan", "opening", "latifa", "muraqaba", "shajra", "bayan-after", "dua"]

# Type timelines: (start second, type) break points, derived by hand from the
# truth files (calls[], spans / zikr_span / silent_spans / audio_note text) -
# see README.md. "silence" = no room / nobody on the mic outside the programme
# (the gap after the Shajra while the mic changes hands, the room closed).
# "waiting" = before the Zikr with nothing happening (often digital zeros).
# Digital silence INSIDE a stage (Paltalk sending nothing in a Muraqaba, d11's
# Zikr not in the feed) keeps the stage's type: the per-second zero_frac
# feature says whether there was sound.
TIMELINES = {
    "d10": [(0.0, "waiting"), (14.5, "opening"), (37.8, "latifa"), (1412.3, "muraqaba"), (2410.9, "shajra"),
            (2470.4, "silence"), (2510.7, "bayan-after"), (3384.9, "silence")],
    "d11": [(0.0, "waiting"), (3216.8, "bayan"), (3474.0, "waiting"), (4076.1, "opening"), (4104.5, "latifa"),
            (5873.0, "muraqaba"), (6536.1, "shajra"), (6570.0, "silence"), (6611.0, "bayan-after"),
            (6837.4, "silence"), (6935.8, "bayan-after"), (6945.4, "silence")],
    "d12": [(0.0, "waiting"), (1628.5, "opening"), (1655.0, "latifa"), (3339.6, "muraqaba"), (4008.8, "shajra"),
            (4040.6, "dua"), (4055.0, "silence")],
    "d13": [(0.0, "waiting"), (1199.2, "bayan"), (1773.0, "waiting"), (2319.1, "opening"), (2341.5, "latifa"),
            (3859.3, "muraqaba"), (4914.2, "shajra"), (4967.0, "silence"), (4998.4, "bayan-after"), (5555.0, "silence")],
    "d14": [(0.0, "waiting"), (1808.5, "bayan"), (2293.0, "waiting"), (3051.1, "opening"), (3070.5, "latifa"),
            (4479.9, "muraqaba"), (5451.7, "shajra"), (5503.5, "silence"), (5553.9, "bayan-after"), (6435.9, "silence")],
    "t9": [(0.0, "latifa"), (1133.6, "muraqaba"), (1998.1, "shajra"), (2057.0, "silence")],
    "t10": [(0.0, "waiting"), (24.5, "opening"), (57.0, "latifa"), (1461.5, "muraqaba"), (2420.6, "shajra"),
            (2478.0, "dua"), (2510.3, "silence")],
    "t11": [(0.0, "waiting"), (20.6, "latifa"), (1476.9, "muraqaba"), (2401.5, "shajra"), (2498.0, "silence")],
    "t12": [(0.0, "waiting"), (3042.3, "opening"), (3075.0, "latifa"), (4418.5, "muraqaba"), (5337.3, "shajra"),
            (5398.0, "dua"), (5430.0, "silence")],
    "t13": [(0.0, "waiting"), (126.5, "opening"), (152.8, "latifa"), (1527.3, "muraqaba"), (2580.3, "shajra"),
            (2626.8, "dua"), (2640.1, "silence")],
    # t14 (labelled 15 Nov 01:32): joined inside the 1st Latifa (0-63 s digital zero), no opening
    "t14": [(0.0, "latifa"), (1579.5, "muraqaba"), (2313.2, "shajra"), (2365.5, "dua"), (2377.8, "silence")],
}
# The stage before the first call of a recording that starts mid-Zikr.
START_STAGE = {"t9": "latifa-4", "t14": "latifa-1"}
# Stages whose duration the recording cuts (it starts inside them): left out of duration statistics.
CUT_STAGES = {("t9", "latifa-4"), ("t14", "latifa-1")}


def load_wav(key: str) -> np.ndarray:
    with wave.open(str(REC_DIR / RECORDINGS[key]), "rb") as wf:
        assert wf.getframerate() == RATE and wf.getnchannels() == 1 and wf.getsampwidth() == 2
        return np.frombuffer(wf.readframes(wf.getnframes()), dtype=np.int16)


def load_truth(key: str) -> dict:
    return json.load(open(GT_DIR / f"{key}.json", encoding="utf-8"))


def truth_calls(key: str) -> list[tuple[float, str, str]]:
    """(t, stage, confidence) of every truth entry whose stage is a Zikr stage or a phase."""
    out = []
    for call in load_truth(key)["calls"]:
        stage = call["stage"].split(" ")[0]
        if stage == "zikr-start":
            continue
        if stage in SEQUENCE or stage in PHASES:
            out.append((float(call["t"]), stage, call.get("confidence", "")))
    return out


def load_bursts_file(key: str) -> list[dict]:
    path = GT_DIR / f"{key}-bursts.json"
    return json.load(open(path, encoding="utf-8")) if path.exists() else []


def picker_module():
    """relay/audio_picker.py, imported read-only (its constants, Bursts and score path)."""
    if "audio_picker" in sys.modules:
        return sys.modules["audio_picker"]
    sys.path.insert(0, str(RELAY_DIR))
    spec = importlib.util.spec_from_file_location("audio_picker", RELAY_DIR / "audio_picker.py")
    module = importlib.util.module_from_spec(spec)
    sys.modules["audio_picker"] = module
    spec.loader.exec_module(module)
    return module


def frame_db(x: np.ndarray) -> np.ndarray:
    """The picker's level_db for every 100 ms frame (int16 scale, 20*log10(rms+1))."""
    n = len(x) // FRAME
    frames = x[:n * FRAME].reshape(n, FRAME).astype(np.float64)
    return (20 * np.log10(np.sqrt(np.mean(frames ** 2, axis=1)) + 1)).astype(np.float32)


def type_at(key: str, t: np.ndarray) -> np.ndarray:
    """The segment type (index into TYPES) at each time t (seconds)."""
    starts = np.array([s for s, _ in TIMELINES[key]])
    names = [TYPES.index(n) for _, n in TIMELINES[key]]
    idx = np.searchsorted(starts, t, side="right") - 1
    return np.array(names)[np.clip(idx, 0, None)]


def stage_timeline(key: str) -> list[tuple[float, str]]:
    """(start, stage) for the stage under way, from the truth calls; phases and
    opening sub-stages included; 'raabta' kept as its own stage."""
    rows = [(t, s) for t, s, _ in truth_calls(key)]
    if key in START_STAGE:
        rows = [(0.0, START_STAGE[key])] + rows
    rows.sort()
    return rows


def stage_at(key: str, t: np.ndarray, end_types: bool = True) -> np.ndarray:
    """The truth stage name under way at each time t ('' before the first entry).
    With end_types, seconds whose type is silence/bayan-after/waiting/bayan override."""
    rows = stage_timeline(key)
    starts = np.array([s for s, _ in rows])
    names = np.array([n for _, n in rows] + [""], dtype=object)
    idx = np.searchsorted(starts, t, side="right") - 1
    out = np.where(idx >= 0, names[np.clip(idx, 0, None)], "")
    if end_types:
        ty = type_at(key, t)
        for name in ("silence", "waiting", "bayan", "bayan-after", "dua"):
            out = np.where(ty == TYPES.index(name), name, out)
    return out


def jdump(obj, path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(obj, f, ensure_ascii=False, indent=1)
