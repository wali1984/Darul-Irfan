"""The follower v3's reading load at the server's speed, from the plain replays
(inline, the bench's readings cache): every model reading's clip length and
phrase count, priced with the bench's calibration (tests/bench_follower.py
--calibrate --call-reading score_all: v2's 17-phrase check pinned to the
server's measured 3.2 s; this follower's readings timed interleaved with it).

  call check  server seconds = encoder(clip) + aligned phrases x per-phrase,
              the encoder and per-phrase costs solved from the calibrated
              17-phrase check and the 6-phrase default check at each clip length
  opening     the opening detector's readings (recite) and the talk readings
              (transcribe) before the Tasbih (the scan over a Bayan), as cores:
              server reading seconds x CPU/wall (the calibration's) / seconds

    python cost_v3.py <calibration.json> [--keys d11,d13,d14]
"""
from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
FOLLOWER = HERE.parent
LIVE = FOLLOWER.parent
for _p in (str(LIVE / "tests"), str(FOLLOWER)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

import bench_follower as B  # noqa: E402
import grade_truth as gt  # noqa: E402


def line(cal: dict, name: str, seconds: float) -> float:
    a, b = cal["fits"][name]
    return cal["slow"] * max(0.05, a + b * seconds)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("calibration")
    ap.add_argument("--keys", default="d10,d11,d12,d13,d14,t9,t10,t11,t12,t13,t14")
    ap.add_argument("--tag", default="v3")
    args = ap.parse_args()
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    cal = json.load(open(args.calibration, encoding="utf-8"))
    cpu_ratio = {n: cal["detail"][n]["cpu_median"] / max(1e-6, np.median(list(cal["detail"][n]["median_by_length"].values())))
                 for n in cal["fits"]}
    checks, loads = [], []
    for key in [k for k in args.keys.split(",") if k]:
        os.environ["FOLLOWER_HOLDOUT"] = key
        module = B.load_follower(FOLLOWER / "audio_picker.py", f"cost_{key}")
        rec: list = []
        bench_wrap = B.wrap_readings

        def wrap(picker, names, cache, **kw):
            # the bench's cached readings first, then a recorder in front of them (every call, hit or not)
            bench_wrap(picker, names, cache, **kw)
            for name in ("score", "recite", "transcribe"):
                inner = getattr(picker, name)

                def recorded(clip, *args, _name=name, _inner=inner, **kwargs):
                    phrases = args[0] if args else kwargs.get("phrases", ())
                    rec.append((_name, picker.clock, len(clip) / 16000, len(phrases) if _name != "transcribe" else 0))
                    return _inner(clip, *args, **kwargs)

                setattr(picker, name, recorded)

        B.wrap_readings = wrap
        rules = B.relay_rules(module)
        x = B.read_wav(B.RECORDINGS_DIR / B.KEYS[key])
        cache = B.SharedCache(B.DATA_DIR / "cache" / f"{args.tag}-{key}.pkl")
        B.replay(module, rules, x, tahajjud=key.startswith("t"), cache=cache, names=B.reading_names(module),
                 start_stage=gt.START.get(key), start_at=gt.START_AT.get(key, 0.0), threads=1)
        B.wrap_readings = bench_wrap
        raw = B.load_truth(key, B.RECORDINGS_DIR)
        tasbih = min((float(c["t"]) for c in raw["calls"] if B.stage_of(c) == "tasbih"), default=None)
        for name, t, seconds, n in rec:
            if name == "score":
                # encoder + n aligned phrases (+ the anchor when every phrase is short: the Latifas')
                full, part = line(cal, "score_all", seconds), line(cal, "score", seconds)
                per = (full - part) / 11.0
                enc = part - 6 * per
                aligned = n + (1 if n < 8 else 0)
                checks.append((key, seconds, n, enc + aligned * per))
        if tasbih and tasbih > 300:
            spent = {"recite": 0.0, "transcribe": 0.0, "score": 0.0}
            for name, t, seconds, n in rec:
                if t < tasbih:
                    spent[name] += line(cal, name, seconds) * cpu_ratio.get(name, 4.0)
            loads.append((key, tasbih, {k: v / tasbih for k, v in spent.items()}))
    final = np.array([c[3] for c in checks if c[1] > 4.5])
    early = np.array([c[3] for c in checks if c[1] <= 4.5])
    n_final = np.array([c[2] for c in checks if c[1] > 4.5])
    print(f"call checks (plain replays, server seconds): final 5.3 s clip n={len(final)} median {np.median(final):.2f} "
          f"p90 {np.percentile(final, 90):.2f} max {final.max():.2f} (phrases median {np.median(n_final):.0f}, max {n_final.max():.0f}); "
          f"early 3.3 s clip n={len(early)} median {np.median(early):.2f} p90 {np.percentile(early, 90):.2f} max {early.max():.2f}")
    print(f"  share of final checks within 1.6 s: {np.mean(final <= 1.6):.3f}; of early checks within 1.6 s: {np.mean(early <= 1.6):.3f}")
    for key, tasbih, load in loads:
        print(f"  before the Tasbih ({tasbih / 60:.0f} min) {key}: opening readings {load['recite']:.2f} cores, "
              f"talk readings {load['transcribe']:.2f} cores, call checks {load['score']:.2f} cores")


if __name__ == "__main__":
    main()
