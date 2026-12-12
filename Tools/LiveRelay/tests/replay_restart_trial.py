"""The stage read back from the platform at a restart, on trial (audio_picker TRIAL_*).

A relay restarted mid-session starts a fresh follower with the platform's stage. An opening
recitation or the 1st Latifa read back that way is taken back when the room is in running talk
(a Bayan); it must stand when the room really is there. This replays both kinds:

  stands   every labelled Daily: restarted 3 s into the opening (the platform showing the Tasbih),
           20 s and 90 s into the 1st Latifa, and 10 s into the return (the platform shows
           "latifa-1" for it) - nothing may be taken back, and the next stage must still come;
  back     the Bayan recordings, the labelled Dailies' Bayans before the Zikr and 11 December's,
           the platform showing the 1st Latifa (or the Tasbih) - taken back, and the Bayan shown;
  long     a Daily restarted inside its Bayan with a wrong 1st Latifa: taken back, and the real
           1st and 2nd Latifa still shown at their times, 13 and 16 minutes later.

    python tests/replay_restart_trial.py [--follower relay] [--jobs 3] [--only back] [--out file.json]

Exit 0 when every case holds."""
from __future__ import annotations

import argparse
import json
import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import bench_follower as bf  # noqa: E402
import grade_truth as gt  # noqa: E402

RATE = bf.RATE
# The labelled Dailies with a Bayan before the Zikr (the truth files' "bayan" call), spoken for 4 minutes or more.
BAYAN_SPOKEN = {"d11", "d13", "d14"}
# The next stage missed after a restart, as it was before the trial too (8a57e12 misses the same two): a fresh
# follower started inside d10's 1st Latifa does not show its 2nd. Not the trial's doing; reported, not failed.
MISSED_BEFORE = {"stands/d10-lat1+20", "stands/d10-lat1+90"}


def cases() -> list[dict]:
    out = []
    for key in sorted(bf.KEYS, key=bf.key_order):
        if not key.startswith("d"):
            continue
        raw = bf.load_truth(key, bf.RECORDINGS_DIR)
        wav = bf.RECORDINGS_DIR / bf.KEYS[key]
        if not raw or not wav.exists():
            continue
        at = {}
        for call in raw["calls"]:
            at.setdefault(bf.stage_of(call), float(call["t"]))
        seq = sorted((t, s) for s, t in at.items() if s in gt.SEQUENCE)

        def nxt(t):
            return next(((u, s) for u, s in seq if u > t + 1), (None, None))

        def add(label, kind, begin, shows, seconds, **more):
            out.append(dict(id=f"{kind}/{key}-{label}", kind=kind, key=key, wav=str(wav), cache=key, begin=round(begin, 1),
                            shows=shows, seconds=seconds, next=nxt(begin), **more))

        if "tasbih" in at and "latifa-1" in at:
            add("open+3", "stands", at["tasbih"] + 3, "tasbih", at["latifa-1"] - at["tasbih"] + 250)
            out[-1]["next"] = (at["latifa-1"], "latifa-1")  # (not the recitations between: a fresh follower's own matter)
        if "latifa-1" in at:
            add("lat1+20", "stands", at["latifa-1"] + 20, "latifa-1", 255)
            add("lat1+90", "stands", at["latifa-1"] + 90, "latifa-1", 255)
        if "raabta" in at:
            add("return+10", "stands", at["raabta"] + 10, "latifa-1", 255)
        if key in BAYAN_SPOKEN and "bayan" in at:
            # (The Bayan ends minutes before the Zikr: the room is silent in between, and silence takes nothing back.)
            add("bayan+20", "back", at["bayan"] + 20, "latifa-1", 160)
            add("bayan+70-tasbih", "back", at["bayan"] + 70, "tasbih", 160)
        if key == "d13" and "latifa-2" in at:
            add("in-the-bayan", "long", at["bayan"] + 300, "latifa-1", at["latifa-2"] - at["bayan"] - 300 + 40,
                truth={s: at[s] for s in ("tasbih", "latifa-1", "latifa-2")})
    for name, file in bf.BAYANS.items():
        if name == "zikr-2":
            continue  # a Zikr, kept with the Bayans for another check
        path = bf.find_bayan(file)
        if path is None:
            continue
        out.append(dict(id=f"back/{name}-60", kind="back", key=name, wav=str(path), cache=f"bayan-{name}", begin=60.0,
                        shows="latifa-1", seconds=160, next=(None, None)))
    incident = bf.RECORDINGS_DIR / "2026-12-11" / "session-20261211-103555.wav"
    if incident.exists():
        for begin in (1850.0,):  # 11 December: the room's talk from 11:06 (silent before and after it)
            out.append(dict(id=f"back/dec11-{begin:.0f}", kind="back", key="dec11", wav=str(incident), cache=None,
                            begin=begin, shows="latifa-1", seconds=160, next=(None, None), session=True))
    return out


def load(case: dict):
    if case.get("session"):
        import struct
        import numpy as np
        data = open(case["wav"], "rb").read()
        i = data.find(b"data") + 8
        rate = struct.unpack("<I", data[24:28])[0]
        channels = struct.unpack("<H", data[22:24])[0]
        x = np.frombuffer(data[i:i + (len(data) - i) // 2 * 2], dtype=np.int16)[::channels]
        if rate != RATE:
            step = rate // RATE
            x = x[:len(x) // step * step].reshape(-1, step).astype(np.int32).mean(axis=1).astype(np.int16)
        return x
    return bf.read_wav(case["wav"])


def run(job: dict) -> dict:
    case, follower, tag, cache_dir = job["case"], job["follower"], job["tag"], job["cache_dir"]
    out = dict(case=case, error=None)
    try:
        module = bf.load_follower(follower, f"trial_{abs(hash(case['id'])) % 10**8}")
        rules = bf.relay_rules(module)
        x = load(case)
        a = int(round(case["begin"] * 10)) * (RATE // 10)
        x = x[a:a + int(case["seconds"] * RATE)]
        cache = bf.SharedCache(Path(cache_dir) / f"{tag}-{case['cache']}.pkl") if case.get("cache") else None
        result = bf.replay(module, rules, x, tahajjud=False, cache=cache, names=bf.reading_names(module),
                           start_stage=case["shows"], threads=job.get("threads"))
        out["events"] = [(round(t, 1), s, str(w)[:300]) for t, s, w in result["events"]
                         if s or "taken back" in str(w) or "dropped" in str(w)]
        out["timeline"] = result["timeline"]
        out["seconds"] = result["stats"].get("seconds")
    except Exception:  # noqa: BLE001
        import traceback
        out["error"] = traceback.format_exc()
    return out


def judge(result: dict) -> tuple[bool, str]:
    case = result["case"]
    if result.get("error"):
        return False, "error: " + result["error"].strip().splitlines()[-1]
    events = result["events"]
    back = next((t for t, s, w in events if "taken back" in w), None)
    bayan = next((t for t, s, w in events if s == "bayan"), None)
    given = [(t, s) for t, s, w in events if s and s not in gt.PHASES]
    told = f"taken back @{back}" if back is not None else "stands"
    if case["kind"] == "stands":
        ok = back is None and bayan is None
        t_next, s_next = case["next"]
        if ok and t_next is not None and t_next - case["begin"] < case["seconds"] - 20:
            got = next((t for t, s in given if s == s_next), None)
            ok = (got is not None and abs(got + case["begin"] - t_next) <= 20) or (got is None and case["id"] in MISSED_BEFORE)
            told += f"; {s_next} " + (f"{got + case['begin'] - t_next:+.0f} s" if got is not None else
                                      "missed, as before the trial" if case["id"] in MISSED_BEFORE else "MISSED")
        return ok, told + (f"; given {given}" if not ok else "")
    if case["kind"] == "back":
        ok = back is not None and back <= 110 and bayan is not None and not given
        return ok, told + (f", Bayan shown @{bayan}" if bayan is not None else ", no Bayan shown") + (f"; given {given}" if given else "")
    truth = case["truth"]
    rel = {s: t - case["begin"] for s, t in truth.items()}
    got = {s: next((t for t, g in given if g == s), None) for s in truth}
    ok = back is not None and back <= 110 and all(got[s] is not None and abs(got[s] - rel[s]) <= 20 for s in ("latifa-1", "latifa-2"))
    return ok, told + "; " + ", ".join(f"{s} " + (f"{got[s] - rel[s]:+.0f} s" if got[s] is not None else "MISSED") for s in truth)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--follower", default=str(bf.RELAY_DIR))
    parser.add_argument("--jobs", type=int, default=3)
    parser.add_argument("--threads", type=int, default=2)
    parser.add_argument("--only", default="")
    parser.add_argument("--out", default="")
    args = parser.parse_args()
    module = bf.load_follower(args.follower, "trial_fingerprint")
    tag = f"{Path(module.__bench_path__).stem}-{bf.fingerprint(module)}"
    todo = [c for c in cases() if not args.only or any(part in c["id"] for part in args.only.split(","))]
    jobs = [dict(case=c, follower=args.follower, tag=tag, cache_dir=str(bf.DATA_DIR / "cache"), threads=args.threads) for c in todo]
    print(f"{len(jobs)} replays, tag {tag}", flush=True)
    results, failed = [], 0
    with ProcessPoolExecutor(max_workers=args.jobs) as pool:
        for result in pool.map(run, jobs):
            ok, told = judge(result)
            failed += 0 if ok else 1
            result["ok"], result["told"] = ok, told
            results.append(result)
            c = result["case"]
            print(f"{'PASS' if ok else 'FAIL'}  {c['id']:<28} from {c['begin']:>7.1f} showing {c['shows']:<8} {told}", flush=True)
            if args.out:
                with open(args.out, "w", encoding="utf-8") as f:
                    json.dump(results, f, ensure_ascii=False)
    print(f"{failed} failure(s) of {len(results)}")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
