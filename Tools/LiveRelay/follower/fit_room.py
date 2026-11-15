"""Fit P(a talk reading is talk | the kind of stage) for the decoder's room
evidence (decoder._apply_room), leave-one-session-out.

The picker's talk reading (Whisper base on the last 5 s, every 5 s while
there is sound and no stage is shown; v2's is_talk: three or more different
words) is logged in every bench replay ("talk reading @t: talk|no talk").
Each is placed in the truth's segment at its time - before the Zikr, the
opening, the Lataif (the 1st Latifa to the return), the Muraqabat, the
Shajra, after it - and counted; the Bayan recordings count as "before".
Smoothed with a Beta(2, 2) prior. The decoder tempers each reading by
alpha (consecutive readings of one sound are far from independent).

    python fit_room.py --tag v3 --write
Writes params/room-all.json and room-loso-<key>.json (sessions and Bayans).
"""
from __future__ import annotations

import argparse
import json
import pickle
import sys
import time
from collections import Counter
from pathlib import Path

HERE = Path(__file__).resolve().parent
LIVE = HERE.parent
for _p in (str(LIVE / "tests"), str(HERE)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

import bench_follower as B  # noqa: E402
import grade_truth as gt  # noqa: E402
import stages as ST  # noqa: E402

TRACES = B.DATA_DIR / "decision"
PARAMS = HERE / "params"
KINDS = ["before", "opening", "lataif", "muraqaba", "shajra", "after"]
ALPHA = 0.3   # each reading's weight (consecutive readings of one sound are far from independent)
BOUND = 2.3   # the room's talk is worth at most exp(2.3) = 10 : 1 either way, however long it goes on


def segment(info: dict, t: float) -> str:
    cur = B.at(info["seq"], t, info["start"])
    if cur is None:
        return "before"
    if cur in ST.OPENING:
        return "opening"
    if cur in ST.LATIFAS or cur == ST.RETURN:
        return "lataif"
    if cur == "shajra":
        return "shajra" if t < info["end"] else "after"
    return "muraqaba"


def readings(tag: str) -> list[tuple[str, str, str, bool]]:
    """(owner key, session type, segment kind, talk?) for every talk reading of the plain and join
    replays and the Bayans (a Bayan is the Daily's: the Tahajjud has none)."""
    out = []
    for path in sorted((TRACES / f"traces-{tag}").glob("*/*.pkl")):
        variant = path.parent.name
        if variant not in ("plain", "join", "bayan"):
            continue
        with open(path, "rb") as f:
            run = pickle.load(f)
        key = run["job"]["key"]
        info = None
        kind_of_session = "daily"
        if variant != "bayan":
            raw = B.load_truth(key, B.RECORDINGS_DIR)
            info = B.truth_info(raw, None if variant == "join" else gt.START.get(key))
            kind_of_session = "tahajjud" if key.startswith("t") else "daily"
        for _, _, why in run["events"]:
            if not why.startswith("talk reading @"):
                continue
            t = float(why.split("@")[1].split(":")[0])
            talk = ": talk" in why
            out.append((key, kind_of_session, "before" if info is None else segment(info, t), talk))
    return out


def fit(rows) -> dict:
    out = dict(p_talk={}, alpha=ALPHA, bound=BOUND, counts={})
    for session in ("daily", "tahajjud"):
        count = Counter()
        for _, s, kind, talk in rows:
            if s == session:
                count[(kind, talk)] += 1
        p = {}
        for kind in KINDS:
            t, n = count[(kind, True)], count[(kind, False)]
            p[kind] = round((t + 2.0) / (t + n + 4.0), 3)
        out["p_talk"][session] = p
        out["counts"][session] = {k: [count[(k, True)], count[(k, False)]] for k in KINDS}
    return out


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--tag", default="v3")
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()
    rows = readings(args.tag)
    keys = sorted({k for k, _, _, _ in rows})
    every = fit(rows)
    print("all:", json.dumps(every))
    made = time.strftime("%Y-%m-%d %H:%M:%S")
    files = {None: every}
    for key in keys:
        files[key] = fit([r for r in rows if r[0] != key])
        print(f"  without {key:<8} " + "  ".join(f"{s}: before {p['before']:.2f} lataif {p['lataif']:.2f}"
                                               for s, p in files[key]["p_talk"].items()))
    if args.write:
        for key, f in files.items():
            name = f"room-loso-{key}.json" if key else "room-all.json"
            body = dict(room=dict(p_talk=f["p_talk"], alpha=f["alpha"], bound=f["bound"]),
                        fit=dict(made=made, tag=args.tag, held_out=key, counts=f["counts"],
                                 trained_on=sorted(k for k in keys if k != key)))
            with open(PARAMS / name, "w", encoding="utf-8") as fh:
                json.dump(body, fh, indent=1)
        print(f"wrote params/room-all.json and {len(files) - 1} room-loso files")


if __name__ == "__main__":
    main()
