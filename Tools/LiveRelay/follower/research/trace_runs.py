"""Record the follower's decoder belief at every decision, on the bench's own
replays (tests/bench_follower.py: the same replay code, inputs and readings
cache), for fit_decision.py.

The decoder's belief never depends on what it showed (its thresholds only
decide when a belief is shown), so one recorded trace per replay lets any
decision rule be replayed offline, exactly, in milliseconds.

    python trace_runs.py                        # plain, dropouts, joins, Bayans (both rules), LOSO params
    python trace_runs.py --variants plain --keys d14,t14
    python trace_runs.py --tag v3 --jobs 4

Output: relay-recordings/follower-data/decision/traces-<tag>/<variant>/<name>.pkl
(job, events, timeline, trace, offset, duration, dropouts). Research only.
"""
from __future__ import annotations

import argparse
import concurrent.futures
import os
import pickle
import sys
import time
import zlib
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

OUT = B.DATA_DIR / "decision"
SESSIONS = ["d10", "d11", "d12", "d13", "d14", "t9", "t10", "t11", "t12", "t13", "t14"]


def jobs_for(keys: list[str], variants: list[str], tag: str) -> list[dict]:
    out = []
    for key in keys:
        raw = B.load_truth(key, B.RECORDINGS_DIR)
        common = dict(key=key, tag=tag, holdout=key, wav=str(B.RECORDINGS_DIR / B.KEYS[key]), cache_key=key,
                      tahajjud=key.startswith("t"), start_stage=gt.START.get(key), start_at=gt.START_AT.get(key, 0.0))
        if "plain" in variants:
            out.append(dict(common, variant="plain", name=key))
        if "dropouts" in variants:
            out.append(dict(common, variant="dropouts", name=key))
        if "join" in variants and raw:
            info = B.truth_info(raw, gt.START.get(key))
            for label, j in B.join_points(key, raw, 3, 1):
                out.append(dict(common, variant="join", name=f"{key}-{label}", join_at=j, until=round(info["end"] + 30, 1),
                                start_stage=None, start_at=0.0))
        for shift in [v for v in variants if v.startswith("shift")]:
            out.append(dict(common, variant=shift, name=key, shift_ms=int(shift[5:])))
    if "bayan" in variants:
        for name, file in B.BAYANS.items():
            path = B.find_bayan(file)
            if path is None:
                continue
            for tah in (False, True):
                out.append(dict(key=name, tag=tag, holdout=name, wav=str(path), cache_key=f"bayan-{name}", tahajjud=tah,
                                start_stage=None, start_at=0.0, variant="bayan-tahajjud" if tah else "bayan", name=name))
    return out


def run(job: dict) -> dict:
    began = time.time()
    os.environ["FOLLOWER_HOLDOUT"] = job["holdout"]
    module = B.load_follower(FOLLOWER / "audio_picker.py",
                             f"trace_{os.getpid()}_{zlib.crc32((job['variant'] + job['name']).encode()):08x}")
    module.Picker.trace_decoder = True
    pickers = []
    init = module.Picker.__init__

    def capture(self, *args, **kwargs):
        init(self, *args, **kwargs)
        pickers.append(self)

    module.Picker.__init__ = capture
    rules = B.relay_rules(module)
    x = B.read_wav(job["wav"])
    full = len(x) / B.RATE
    offset, drops, clip_shift = 0.0, [], 0
    if job["variant"] == "dropouts":
        drops = B.make_dropouts(full, 0.5, 1, job["key"], 1.0, 5.0)
        x = np.array(x)
        for a, b in drops:
            x[int(a * B.RATE):int(b * B.RATE)] = 0
    elif job["variant"] == "join":
        offset = float(job["join_at"])
        x = x[int(offset * B.RATE):]
    elif job["variant"].startswith("shift"):
        clip_shift = int(job["shift_ms"])
    if job.get("until"):
        x = x[:max(0, int((float(job["until"]) - offset) * B.RATE))]
    cache = B.SharedCache(B.DATA_DIR / "cache" / f"{job['tag']}-{job['cache_key']}.pkl")
    res = B.replay(module, rules, x, tahajjud=bool(job["tahajjud"]), cache=cache, names=B.reading_names(module),
                   start_stage=job.get("start_stage"), start_at=float(job.get("start_at") or 0.0),
                   clip_shift_ms=clip_shift, threads=1)
    picker = pickers[-1]
    trace = []
    for e in picker.decoder.trace or []:
        item = dict(now=float(e["now"]) + offset, kind=e["kind"], probs=np.asarray(e["probs"], np.float32),
                    unanchored=bool(e.get("unanchored")), joined=bool(e.get("joined")),
                    t=None if e.get("t") is None else float(e["t"]) + offset, stage=e.get("stage"),
                    p_call=e.get("p_call"))
        if "one" in e:
            item["one"] = np.asarray(e["one"], np.float32)
        trace.append(item)
    out = dict(job=job, events=[(round(t + offset, 2), s, str(w)[:400]) for t, s, w in res["events"]],
               timeline=[(round(t + offset, 2), s) for t, s in res["timeline"]], trace=trace, offset=offset,
               duration=round(len(x) / B.RATE, 1), full_duration=round(full, 1), dropouts=drops,
               seconds=round(time.time() - began, 1))
    path = OUT / f"traces-{job['tag']}" / job["variant"] / f"{job['name']}.pkl"
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "wb") as f:
        pickle.dump(out, f)
    return dict(name=f"{job['variant']}/{job['name']}", seconds=out["seconds"], trace=len(trace))


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--keys", default=",".join(SESSIONS))
    ap.add_argument("--variants", default="plain,dropouts,join,bayan")
    ap.add_argument("--tag", default="v3")
    ap.add_argument("--jobs", type=int, default=4)
    args = ap.parse_args()
    keys = [k for k in args.keys.split(",") if k]
    variants = [v for v in args.variants.split(",") if v]
    jobs = jobs_for(keys, variants, args.tag)
    jobs.sort(key=lambda j: -os.path.getsize(j["wav"]))
    print(f"{len(jobs)} replays, {args.jobs} processes", flush=True)
    began = time.time()
    with concurrent.futures.ProcessPoolExecutor(max_workers=args.jobs) as pool:
        for n, done in enumerate(concurrent.futures.as_completed([pool.submit(run, j) for j in jobs]), 1):
            try:
                r = done.result()
                print(f"  [{n}/{len(jobs)}] {r['name']:<28} {r['seconds']:.0f} s, {r['trace']} decisions "
                      f"({time.time() - began:.0f} s)", flush=True)
            except Exception as error:  # noqa: BLE001
                print(f"  [{n}/{len(jobs)}] FAILED {error!r}", flush=True)


if __name__ == "__main__":
    main()
