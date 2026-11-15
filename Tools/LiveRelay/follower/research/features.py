"""Cheap causal sound features for every recording, per 100 ms frame and per second.

    python features.py [keys...]          (default: all truth keys, plus t14 if present)

Writes follower-data/frames/<key>.npz and follower-data/seconds/<key>.npz
(fields documented in follower-data/README.md). Only numpy: every feature
here could run on the relay server.

Per second s (the audio [s, s+1)), every feature uses only sound up to s+1:
level (dB on the picker's scale: 20*log10(rms of int16 + 1)), digital
zeros, level against the last 20 s, the rhythm of the 100 Hz loudness
envelope (autocorrelation over the last 3 and 6 s, lags 0.25-1.6 s), its
modulation spectrum (last 6 s), spectral centroid / flatness / roll-off /
band shares / flux, voiced fraction and pitch (normalised autocorrelation
of 64 ms frames, 62.5-400 Hz), zero-crossing rate, and 5 s trailing means.
"""
from __future__ import annotations

import sys
import time
from concurrent.futures import ProcessPoolExecutor

import numpy as np

import common as C

HOP = 160          # 10 ms
WIN = 1024         # 64 ms analysis frame for spectrum and pitch (FFT 2048 for the autocorrelation)
FREQS = np.fft.rfftfreq(2048, 1 / C.RATE)
BANDS = [(0, 300), (300, 1000), (1000, 3000), (3000, 8001)]
LAG_LO, LAG_HI = 40, 256   # pitch 400 .. 62.5 Hz
VOICING = 0.5
VOICED_DB = 35.0
SILENT_DB = 20.0
RHYTHM_LAGS = (25, 160)    # 0.25 .. 1.6 s at 100 Hz

SECOND_NAMES = [
    "db_mean", "db_max", "db_min", "db_std", "zero_frac",
    "rel20_mean", "rel20_max",
    "env_std", "env_peaks",
    "rhythm3", "rhythm6", "rhythm6_lag", "rhythm6_peak",
    "mod_05_1", "mod_1_2", "mod_2_4", "mod_4_8", "mod_8_16", "mod_peak",
    "centroid", "flatness", "rolloff", "band0", "band1", "band2", "band3", "flux",
    "voiced", "pitch", "zcr",
    "db_mean_5s", "voiced_5s", "centroid_5s", "rhythm6_5s",
]


def hann_autocorr() -> np.ndarray:
    w = np.hanning(WIN)
    r = np.fft.irfft(np.abs(np.fft.rfft(w, 2048)) ** 2)[:WIN]
    return r / r[0]


def spectral_frames(x: np.ndarray) -> dict[str, np.ndarray]:
    """Per 10 ms hop (frame k = samples [k*160, k*160+1024)): spectral shape, voicing, pitch."""
    m = (len(x) - WIN) // HOP + 1
    win = np.hanning(WIN).astype(np.float32)
    rw = hann_autocorr()
    out = {name: np.zeros(m, np.float32) for name in
           ("centroid", "flatness", "rolloff", "band0", "band1", "band2", "band3", "flux", "voicing", "pitch")}
    view = np.lib.stride_tricks.sliding_window_view(x, WIN)[::HOP]
    band_masks = [(FREQS >= lo) & (FREQS < hi) for lo, hi in BANDS]
    sel = (FREQS >= 50) & (FREQS <= 8000)
    prev_log = None
    chunk = 8000
    for a in range(0, m, chunk):
        b = min(m, a + chunk)
        frames = view[a:b].astype(np.float32) / 32768.0
        frames = frames - frames.mean(axis=1, keepdims=True)
        spec = np.fft.rfft(frames * win, 2048, axis=1)
        power = (spec.real ** 2 + spec.imag ** 2).astype(np.float64)
        total = power[:, sel].sum(axis=1) + 1e-12
        out["centroid"][a:b] = (power[:, sel] * FREQS[sel]).sum(axis=1) / total
        logp = np.log(power[:, sel] + 1e-12)
        out["flatness"][a:b] = np.exp(logp.mean(axis=1)) / (power[:, sel].mean(axis=1) + 1e-12)
        cum = np.cumsum(power[:, sel], axis=1)
        out["rolloff"][a:b] = FREQS[sel][np.argmax(cum >= 0.85 * cum[:, -1:], axis=1)]
        for i, mask in enumerate(band_masks):
            out[f"band{i}"][a:b] = power[:, mask].sum(axis=1) / (power.sum(axis=1) + 1e-12)
        lp = np.log10(power[:, 1:257] + 1e-10)   # 0-2 kHz shape change
        flux = np.zeros(b - a, np.float32)
        flux[1:] = np.mean(np.abs(np.diff(lp, axis=0)), axis=1)
        if prev_log is not None:
            flux[0] = np.mean(np.abs(lp[0] - prev_log))
        prev_log = lp[-1]
        out["flux"][a:b] = flux
        r = np.fft.irfft(power, axis=1)[:, :WIN]
        r = r / (r[:, :1] + 1e-12) / np.maximum(rw, 1e-3)[None, :]
        seg = r[:, LAG_LO:LAG_HI + 1]
        lag = np.argmax(seg, axis=1)
        out["voicing"][a:b] = np.clip(seg[np.arange(len(seg)), lag], 0, 1.5)
        out["pitch"][a:b] = C.RATE / (lag + LAG_LO)
    return out


def trailing(values: np.ndarray, n: int, fn) -> np.ndarray:
    out = np.zeros_like(values)
    for i in range(len(values)):
        out[i] = fn(values[max(0, i - n + 1):i + 1])
    return out


def rhythm_and_modulation(env: np.ndarray, nsec: int) -> dict[str, np.ndarray]:
    """For each second s: the 100 Hz envelope (dB, 50 ms smoothed) over the
    last 3 and 6 s ending at s+1: the autocorrelation peak at lags
    0.25-1.6 s, and the modulation spectrum's band shares."""
    smooth = np.convolve(env, np.ones(5) / 5, mode="same").astype(np.float64)
    out = {k: np.zeros(nsec, np.float32) for k in
           ("rhythm3", "rhythm6", "rhythm6_lag", "rhythm6_peak", "mod_05_1", "mod_1_2", "mod_2_4", "mod_4_8",
            "mod_8_16", "mod_peak")}
    for seconds, name in ((3, "rhythm3"), (6, "rhythm6")):
        n = seconds * 100
        ends = (np.arange(nsec) + 1) * 100
        idx = ends[:, None] - n + np.arange(n)[None, :]
        valid = idx >= 0
        w = np.where(valid, smooth[np.clip(idx, 0, len(smooth) - 1)], np.nan)
        mean = np.nanmean(w, axis=1, keepdims=True)
        w = np.where(valid, w - mean, 0.0)
        spec = np.fft.rfft(w, 2 * n, axis=1)
        p = spec.real ** 2 + spec.imag ** 2
        r = np.fft.irfft(p, axis=1)[:, :n]
        r = r / (r[:, :1] + 1e-9)
        # unbiased by the overlap length so long lags are not punished
        r = r * (n / (n - np.arange(n)))[None, :]
        lo, hi = RHYTHM_LAGS
        # the highest LOCAL maximum of the autocorrelation at lags 0.25-1.6 s
        # (a slowly varying envelope has its largest value at the shortest
        # lag without any periodicity: that is not a rhythm)
        seg = r[:, lo - 1:hi + 2]
        peak = (seg[:, 1:-1] > seg[:, :-2]) & (seg[:, 1:-1] >= seg[:, 2:])
        vals = np.where(peak, seg[:, 1:-1], -np.inf)
        k = np.argmax(vals, axis=1)
        best = vals[np.arange(nsec), k]
        has = np.isfinite(best)
        # prominence: the peak over the deepest dip before it (a beat has a trough between beats)
        dips = np.array([seg[i, 1:k[i] + 2].min() for i in range(nsec)])
        out[name] = np.where(has, np.clip(best - np.minimum(dips, best), 0, 2.5), 0.0)
        if seconds == 6:
            out["rhythm6_lag"] = np.where(has, (k + lo) / 100.0, 0.0)
            out["rhythm6_peak"] = np.where(has, np.clip(best, -1, 1.5), 0.0)
            han = np.hanning(n)
            spec = np.fft.rfft(w * han[None, :], axis=1)
            p = spec.real ** 2 + spec.imag ** 2
            f = np.fft.rfftfreq(n, 0.01)
            tot = p[:, (f >= 0.5) & (f < 16)].sum(axis=1) + 1e-9
            for (lo_f, hi_f), nm in (((0.5, 1), "mod_05_1"), ((1, 2), "mod_1_2"), ((2, 4), "mod_2_4"),
                                     ((4, 8), "mod_4_8"), ((8, 16), "mod_8_16")):
                out[nm] = p[:, (f >= lo_f) & (f < hi_f)].sum(axis=1) / tot
            band = (f >= 0.5) & (f < 3)
            out["mod_peak"] = p[:, band].max(axis=1) / (p[:, (f >= 0.5) & (f < 8)].mean(axis=1) + 1e-9)
    return out


def compute(key: str) -> str:
    t0 = time.time()
    x = C.load_wav(key)
    # 100 ms frames (the picker's levels)
    n = len(x) // C.FRAME
    fr = x[:n * C.FRAME].reshape(n, C.FRAME)
    db = C.frame_db(x)
    zero = np.abs(fr).max(axis=1) == 0
    # 10 ms envelope
    m = len(x) // HOP
    e = x[:m * HOP].reshape(m, HOP).astype(np.float64)
    env = (20 * np.log10(np.sqrt(np.mean(e ** 2, axis=1)) + 1)).astype(np.float32)
    signs = np.signbit(e)
    zcr = (np.abs(np.diff(signs.astype(np.int8), axis=1)).sum(axis=1) / HOP).astype(np.float32)
    sp = spectral_frames(x)
    ms = len(sp["voicing"])
    # align spectral frames to the 10 ms grid: frame k ends at k*10 ms + 64 ms, so it belongs to block k+6 (causal)
    def to_grid(v: np.ndarray) -> np.ndarray:
        g = np.zeros(m, np.float32)
        g[6:6 + min(ms, m - 6)] = v[:min(ms, m - 6)]
        return g
    grid = {k: to_grid(v) for k, v in sp.items()}
    loud = env > SILENT_DB
    voiced10 = (grid["voicing"] > VOICING) & (env > VOICED_DB)
    nsec = n // 10
    S = {name: np.zeros(nsec, np.float32) for name in SECOND_NAMES}
    d = db[:nsec * 10].reshape(nsec, 10)
    S["db_mean"], S["db_max"], S["db_min"], S["db_std"] = d.mean(1), d.max(1), d.min(1), d.std(1)
    S["zero_frac"] = zero[:nsec * 10].reshape(nsec, 10).mean(1)
    for s in range(nsec):
        past = S["db_mean"][max(0, s - 20):s]
        S["rel20_mean"][s] = S["db_mean"][s] - (np.median(past) if len(past) else S["db_mean"][s])
        frames = db[max(0, (s - 20) * 10):s * 10]
        S["rel20_max"][s] = S["db_max"][s] - (np.percentile(frames, 90) if len(frames) >= 20 else S["db_max"][s])
    ev = env[:nsec * 100].reshape(nsec, 100)
    S["env_std"] = ev.std(1)
    med = np.median(ev, axis=1, keepdims=True)
    pk = (ev[:, 1:-1] > ev[:, :-2]) & (ev[:, 1:-1] >= ev[:, 2:]) & (ev[:, 1:-1] > med + 6)
    S["env_peaks"] = pk.sum(1)
    S.update(rhythm_and_modulation(env, nsec))
    L = loud[:nsec * 100].reshape(nsec, 100)
    cnt = L.sum(1)
    for name in ("centroid", "flatness", "rolloff", "band0", "band1", "band2", "band3", "flux"):
        g = grid[name][:nsec * 100].reshape(nsec, 100)
        S[name] = np.where(cnt > 0, (g * L).sum(1) / np.maximum(cnt, 1), 0.0)
    V = voiced10[:nsec * 100].reshape(nsec, 100)
    S["voiced"] = V.mean(1)
    P = grid["pitch"][:nsec * 100].reshape(nsec, 100)
    S["pitch"] = np.array([np.median(P[i][V[i]]) if V[i].sum() >= 5 else 0.0 for i in range(nsec)], np.float32)
    S["zcr"] = np.where(cnt > 0, (zcr[:nsec * 100].reshape(nsec, 100) * L).sum(1) / np.maximum(cnt, 1), 0.0)
    for src, dst in (("db_mean", "db_mean_5s"), ("voiced", "voiced_5s"), ("centroid", "centroid_5s"), ("rhythm6", "rhythm6_5s")):
        S[dst] = trailing(S[src], 5, np.mean)
    X = np.stack([S[nm] for nm in SECOND_NAMES], axis=1).astype(np.float32)
    t = np.arange(nsec, dtype=np.float32)
    mid = t + 0.5
    has_truth = (C.GT_DIR / f"{key}.json").exists() and key in C.TIMELINES
    seg_type = C.type_at(key, mid) if has_truth else np.full(nsec, -1)
    stage = C.stage_at(key, mid).astype(str) if has_truth else np.array([""] * nsec)
    (C.OUT_DIR / "seconds").mkdir(parents=True, exist_ok=True)
    (C.OUT_DIR / "frames").mkdir(parents=True, exist_ok=True)
    np.savez_compressed(C.OUT_DIR / "seconds" / f"{key}.npz", t=t, X=X, names=np.array(SECOND_NAMES),
                        type=seg_type.astype(np.int8), type_names=np.array(C.TYPES), stage=stage)
    # per 100 ms: the picker's level, digital zeros, and the spectral/voicing means
    m10 = n * 10
    def per100(v: np.ndarray) -> np.ndarray:
        vv = v[:min(len(v), m10)]
        vv = np.pad(vv, (0, m10 - len(vv)))
        return vv.reshape(n, 10).mean(1).astype(np.float32)
    np.savez_compressed(C.OUT_DIR / "frames" / f"{key}.npz", db=db, zero=zero, env10ms=env.astype(np.float16),
                        voiced=per100(voiced10.astype(np.float32)), voicing=per100(grid["voicing"]),
                        centroid=per100(grid["centroid"]), flatness=per100(grid["flatness"]),
                        zcr=per100(zcr), flux=per100(grid["flux"]))
    return f"{key}: {nsec} s, {time.time() - t0:.0f} s"


if __name__ == "__main__":
    keys = sys.argv[1:] or (C.KEYS + (["t14"] if (C.REC_DIR / C.RECORDINGS["t14"]).exists() else []))
    with ProcessPoolExecutor(6) as ex:
        for line in ex.map(compute, keys):
            print(line, flush=True)
