"""Fit the opening's confirmation (opening.py, params "confirm") and the "Zikr
began" rule's chant floor (audio_picker.py), leave-one-recording-out.

THE OPENING'S CONFIRMATION (15 Nov review, the blocker: one match of the
Tasbih's text - the 3rd Kalimah quoted in a Bayan - set off the whole opening
and the 1st Latifa from the Bayan's own words). The detector follows the
recitations with RELATIVE evidence (each phrase over its own background among
the opening's other recitations), which Bayan speech can meet. A recitation
is CONFIRMED when one of its own texts reaches an ABSOLUTE closed-set score in
a follow reading (1.5 s, the detector's own batches): for each phrase, the
highest score any Bayan window of the TRAINING recordings reached, plus
MARGIN (no Bayan came within MARGIN of confirming anything). The readings:
research/opening_absolute_scan.py (follower-data/opening/absolute/):
  negatives  every Bayan: b10, bayan-1, bayan-2, zikr-2 (whole files) and the
             Bayans before and after the Zikr in d10, d11, d13, d14 - 1.5 s
             windows every 1.5 s, every batch the detector can make;
  positives  every recorded opening, windows ending every 0.5 s.

WHY NOT A CHANT FLOOR (measured here, 15 Nov): the "Zikr began" rule's chant
was to be the closed-set "Allah Allah" over "music"; on 1.5 s windows the
Tahajjud's Lataif (t11 from 20.6 s, t14 from 63 s, t10/t12/t13 after their
1st Latifa) score -0.5 to -1.2 and t13's Muraqaba hum -0.4 to -0.9 (median
-0.71): no floor separates them, and the Tahajjud's Lataif reach the relay as
that same 89 Hz hum. The rule needs the leader's voice instead (audio_picker).

    python fit_confirm.py            # fit, report, write params/confirm-*.json

Writes params/confirm-all.json and params/confirm-loso-<key>.json (every
session and Bayan recording held out in turn); audio_picker.py lays "confirm"
over the opening's parameters. Laptop only (numpy + faster-whisper).
"""
from __future__ import annotations

import os

os.environ.setdefault("HF_HUB_OFFLINE", "1")

import argparse
import json
import sys
import time
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
LIVE = HERE.parent
for _p in (str(LIVE / "tests"), str(HERE)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

import bench_follower as B  # noqa: E402
import eval_opening as EO  # noqa: E402
import opening  # noqa: E402

PARAMS = HERE / "params"
ABS = B.DATA_DIR / "opening" / "absolute"
SESSIONS = ["d10", "d11", "d12", "d13", "d14", "t9", "t10", "t11", "t12", "t13", "t14"]
BAYAN_KEYS = ["b10", "bayan-1", "bayan-2", "zikr-2"]
MARGIN = 0.15          # as fit_opening's box: no training negative within this of passing
LEN = 1.5
# the phrases that can confirm a recitation after the first, and the batch columns that score them
PHRASE_COLUMNS = {
    "istighfar": ["A:istighfar", "B:istighfar"],
    "shahadah": ["B:shahadah", "C:shahadah"],
    "shahadah-b": ["B:shahadah-b", "C:shahadah-b"],
    "taawwudh": ["C:taawwudh", "D:taawwudh"],
    "basmalah": ["D:basmalah", "E:basmalah"],
    "latifa-1": ["F:latifa-1"],
    "latifa-1q": ["F:latifa-1q"],
}
DEFAULT_CONFIRM = {"need_show": 2, "need_latifa": 2, "within_s": 25.0}


# MARK: - the opening's readings

def load_abs(name: str) -> dict | None:
    path = ABS / f"{name}.npz"
    if not path.exists():
        return None
    d = np.load(path)
    cols = [str(c) for c in d["columns"]]
    return dict(ends=d["ends"], S=d["scores"], cols=cols)


def phrase_scores(d: dict, phrase: str) -> np.ndarray:
    """Each window's best score of the phrase over the batches that score it."""
    idx = [d["cols"].index(c) for c in PHRASE_COLUMNS[phrase]]
    return np.nanmax(d["S"][:, idx], axis=1)


def negatives() -> dict[str, dict]:
    """owner key -> the phrase scores of its Bayan windows."""
    out = {}
    for key in ["d10", "d11", "d13", "d14"] + BAYAN_KEYS:
        d = load_abs(f"bayan-{key}")
        if d is None:
            continue
        out[key] = {p: phrase_scores(d, p) for p in PHRASE_COLUMNS}
    return out


def opening_rows(key: str) -> list[dict]:
    """The opening's recitations after the first, with their windows' scores."""
    d = load_abs(f"open-{key}")
    if d is None:
        return []
    truth = EO.truth_opening(key, refined=False)
    out = []
    for i, (t, stage) in enumerate(truth):
        end = truth[i + 1][0] if i + 1 < len(truth) else t + 4.0
        inside = (d["ends"] - LEN >= t - 0.5) & (d["ends"] <= end + 1.0)
        groups = opening.DEFAULTS["follow"]["groups"].get(stage, [])
        scores = {p: phrase_scores(d, p)[inside] for p in groups if p in PHRASE_COLUMNS}
        out.append(dict(stage=stage, t=t, end=end, ends=d["ends"][inside], scores=scores))
    return out


def fit_floor(neg: dict, train: list[str]) -> dict:
    floor = {}
    for phrase in PHRASE_COLUMNS:
        values = np.concatenate([neg[k][phrase] for k in train if k in neg]) if train else np.zeros(0)
        values = values[np.isfinite(values)]
        if len(values):
            floor[phrase] = round(float(values.max()) + MARGIN, 3)
    return floor


def confirmed_in(rows: list[dict], floor: dict) -> list[tuple[str, float | None]]:
    """Each recitation (after the first): when its words first reached the floor (None: never)."""
    out = []
    for r in rows[1:]:
        first = None
        for phrase, scores in r["scores"].items():
            if phrase not in floor or not len(scores):
                continue
            hit = np.where(scores >= floor[phrase])[0]
            if len(hit):
                at = float(r["ends"][hit[0]])
                first = at if first is None else min(first, at)
        out.append((r["stage"], first))
    return out


# MARK: - main

def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--no-write", action="store_true")
    args = ap.parse_args()
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    neg = negatives()
    print("Bayan windows (negatives): " + ", ".join(f"{k} {len(next(iter(v.values())))}" for k, v in neg.items()))
    openings = {k: opening_rows(k) for k in SESSIONS}
    openings = {k: v for k, v in openings.items() if v}
    print(f"openings (positives): {', '.join(openings)}")
    owners = SESSIONS + BAYAN_KEYS
    made = time.strftime("%Y-%m-%d %H:%M:%S")
    lines = []
    folds = {}
    for held in [None] + owners:
        train = [k for k in owners if k != held]
        folds[held] = fit_floor(neg, train)
    # the held-out report: each opening confirmed with the floors fitted without it
    lines.append("held-out confirmation (the first time each recitation's words reached its floor; - never):")
    total = {"n": 0, "ok": 0, "openings": 0, "show_ok": 0, "latifa_ok": 0}
    for key, rows in openings.items():
        floor = folds[key]
        got = confirmed_in(rows, floor)
        t0 = rows[0]["t"]
        cells = [f"{s} {'-' if at is None else f'+{at - t0:.1f}'}" for s, at in got]
        n_conf = 1 + sum(at is not None for _, at in got)
        second = sorted(at for _, at in got if at is not None)
        total["openings"] += 1
        total["n"] += len(got)
        total["ok"] += sum(at is not None for _, at in got)
        total["show_ok"] += bool(second and second[0] - t0 <= DEFAULT_CONFIRM["within_s"])
        total["latifa_ok"] += n_conf >= DEFAULT_CONFIRM["need_latifa"]
        lines.append(f"  {key}: {', '.join(cells)}  (confirmed {n_conf} with the first; the 2nd at "
                     f"{'-' if not second else f'+{second[0] - t0:.1f}'} s)")
    lines.append(f"  {total['ok']}/{total['n']} recitations after the first confirmed; the opening confirmed within "
                 f"{DEFAULT_CONFIRM['within_s']:.0f} s in {total['show_ok']}/{total['openings']}; "
                 f"{DEFAULT_CONFIRM['need_latifa']}+ confirmed (the 1st Latifa allowed) in {total['latifa_ok']}/{total['openings']}")
    lines.append(f"floors (all): {json.dumps(folds[None])}")
    for key in owners:
        lines.append(f"  fold {key}: {json.dumps(folds[key])}")
    print("\n".join(lines))
    if args.no_write:
        return
    for held, floor in folds.items():
        name = f"confirm-loso-{held}.json" if held else "confirm-all.json"
        body = dict(confirm=dict(DEFAULT_CONFIRM, min=floor),
                    fit=dict(made=made, held_out=held, trained_on=[k for k in owners if k != held], margin=MARGIN,
                             method="floor = the training Bayans' highest score of the phrase (1.5 s follow windows, "
                                    "the detector's own batches) + margin"))
        with open(PARAMS / name, "w", encoding="utf-8") as f:
            json.dump(body, f, indent=1)
    print(f"wrote params/confirm-all.json and {len(owners)} confirm-loso files")


if __name__ == "__main__":
    main()
