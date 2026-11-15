"""Replays every burst of every recorded session through CallEvidence
(evidence.py) and grades the evidence it gives, with the true candidate
context and each session's held-out parameters (params/evidence-loso-<key>.json:
fitted without that session; the four Bayan recordings, held out of every
fit, use params/evidence-all.json).

    python follower/eval_evidence.py                 # every session + the Bayans
    python follower/eval_evidence.py --keys d14,t14
    python follower/eval_evidence.py --verify 40     # + ~40 checks the live way (the real scorer)
    python follower/eval_evidence.py --cost          # the check's cost at 4 threads, candidates vs all 17

Laptop only. The replay is the live path: the WAV's 100 ms frames are pushed
one at a time (level = stages.level_db), CallEvidence finds the bursts, cuts
their clips from its own ring buffer and hands each gated burst out at
t + 3.0 and t + 5.0. Every clip it cuts is checked against the clip the
cached Whisper-small scores were made from (identical samples), and
--verify evaluates some of them again the live way - evaluate() calling
evidence.WhisperScorer on the clip, candidate phrases only - which must give
the same scores, P(call) and log-likelihoods as the cached full check.

Graded (follower-data/results/evidence_eval.json):
  identity   on every call's evidence burst: the share whose own stage is the
             most likely candidate, in the contexts a decoder can be in:
             right (the stage before it, it, the next two), missed1 / missed2
             (one or two calls missed before it: the decoder further back),
             own+2, all (15 stages);
  p_call     AUC, precision/recall, calibration (by session too);
  the floor  a deliberately simple rule on the evidence alone - "show the
             next stage when p_call > 0.5 and it is the most likely
             candidate" - with the true context: what it would show right,
             early (a non-call burst up to 15 s before that call), wrong;
             and on the Bayans (no stage yet: the 1st to 4th Latifa; and all
             15 stages) every burst it would take for a stage.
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
sys.path.insert(0, str(HERE))
sys.path.insert(1, str(HERE / "research"))

import evidence as E  # noqa: E402
import fit_evidence as F  # noqa: E402
from stages import CALLED, PHRASES, level_db  # noqa: E402

PK = [k for k, _ in PHRASES]
OUT = F.DATA / "results" / "evidence_eval.json"
EARLY_WINDOW = 15.0  # a burst that shows the next stage at most this long before its call is "early", not wrong


def load_params(name: str) -> dict:
    with open(F.PARAMS_DIR / name, encoding="utf-8") as f:
        return json.load(f)


def next_stage(cur: str | None) -> str | None:
    if cur is None:
        return CALLED[0]
    i = CALLED.index(cur)
    return CALLED[i + 1] if i + 1 < len(CALLED) else None


def replay(name: str, params: dict, rows: list[dict], bank: F.ScoreBank, frames_db: np.ndarray | None,
           contexts, live: dict | None = None) -> tuple[list[dict], dict]:
    """The recording through CallEvidence frame by frame; every check
    evaluated in every context contexts(row) gives. Returns the evidence
    (one dict per check and context) and the replay's own checks. `live`
    (--verify): every live["stride"]-th check is evaluated again the live way
    - evaluate() calling the real scorer on CallEvidence's own clip - and
    compared with the cached-score evidence."""
    x = F.load_wav(F.wav_path(name))
    by_t = {r["t"]: r for r in rows}
    ce = E.CallEvidence(params, scorer=live["scorer"] if live else None)
    out = []
    stats = dict(frames=0, checks=0, clip_mismatch=0, level_max_diff_db=0.0, unknown_bursts=0, no_scores=0)
    n = len(x) // 1600
    for i in range(n):
        frame = x[i * 1600:(i + 1) * 1600]
        db = level_db(frame)
        if frames_db is not None and i < len(frames_db):
            stats["level_max_diff_db"] = max(stats["level_max_diff_db"], abs(db - float(frames_db[i])))
        stats["frames"] += 1
        for item in ce.push(round(i * 0.1, 1), frame, db):
            t = round(item["t"], 1)
            after = E.EARLY_AFTER if item["early"] else E.CLIP_AFTER
            stats["checks"] += 1
            if not np.array_equal(item["clip"], F.clip_at(x, t, after)) or len(item["clip"]) != int(round((after + E.CLIP_BEFORE) * 10)) * 1600:
                stats["clip_mismatch"] += 1
            row = by_t.get(t)
            if row is None:
                stats["unknown_bursts"] += 1
                continue
            scores = bank.get(name, t, after)
            if scores is None:
                stats["no_scores"] += 1
                continue
            label = row["labels"]["early" if item["early"] else "final"]
            for ctx_name, cands in contexts(row, label).items():
                ev = ce.evaluate(item, item["clip"], cands, item["early"], scores=scores)
                ev.update(context=ctx_name, key=name, label=label, call_stage=row["call_stage"], cur=row["cur"],
                          kind=row["kind"], after_zikr=row["after_zikr"], inaudible=row["inaudible"],
                          call_t=row["call_t"])
                out.append(ev)
                if live is not None and ctx_name in ("right", "start") and stats["checks"] % live["stride"] == 0:
                    fresh = ce.evaluate(item, item["clip"], cands, item["early"])  # the live way: the real scorer
                    live["checks"] += 1
                    live["max_score_diff"] = max(live["max_score_diff"], max(abs(fresh["scores"][k] - ev["scores"][k]) for k in ev["scores"]))
                    live["max_p_call_diff"] = max(live["max_p_call_diff"], abs(fresh["p_call"] - ev["p_call"]))
                    live["max_loglik_diff"] = max(live["max_loglik_diff"], max(abs(fresh["loglik"][s] - ev["loglik"][s]) for s in ev["loglik"]))
                    live["phrases_scored"].add(len(fresh["scores"]))
    return out, stats


def session_contexts(row: dict, label: int) -> dict[str, list[str]]:
    out = {"right": F.context(row["cur"])}
    if label == 1 and row["call_stage"] in CALLED:
        out.update({k: v for k, v in F.call_contexts(row["call_stage"]).items() if k != "right"})
    return out


def bayan_contexts(row: dict, label: int) -> dict[str, list[str]]:
    return {"start": F.context(None), "all": list(CALLED)}


# MARK: - Grading

def best_of(ev: dict) -> str:
    return max(ev["identity"], key=ev["identity"].get)


def identity_table(evs: list[dict]) -> dict:
    out = {}
    for check in ("final", "early"):
        early = check == "early"
        res = {}
        for ctx in ("right", "missed1", "missed2", "own+2", "all"):
            sel = [e for e in evs if e["early"] == early and e["context"] == ctx and e["label"] == 1]
            right = []
            per: dict[str, list[int]] = {}
            errors = []
            for e in sel:
                truth = {s for s in e["candidates"] if E.stage_class(s) == E.stage_class(e["call_stage"])} if ctx == "all" else {e["call_stage"]}
                best = best_of(e)
                ok = best in truth
                right.append(ok)
                per.setdefault(e["call_stage"], [0, 0])
                per[e["call_stage"]][0] += ok
                per[e["call_stage"]][1] += 1
                if not ok:
                    errors.append([e["key"], e["call_stage"], best, round(e["identity"][best], 2)])
            res[ctx] = dict(accuracy=round(float(np.mean(right)), 4) if right else None, right=int(sum(right)), n=len(right),
                            wrong_with_confidence_over_0_9=sum(1 for e in errors if e[3] >= 0.9),
                            per_stage={s: f"{v[0]}/{v[1]}" for s, v in per.items()}, errors=errors)
        out[check] = res
    return out


def pcall_table(evs: list[dict]) -> dict:
    out = {}
    for check in ("final", "early"):
        sel = [e for e in evs if e["early"] == (check == "early") and e["context"] == "right" and e["label"] in (0, 1)
               and not e["after_zikr"]]
        y = np.array([e["label"] for e in sel], dtype=float)
        p = np.array([e["p_call"] for e in sel])
        rep = F.pcall_report(y, p)
        per = {}
        for key in dict.fromkeys(e["key"] for e in sel):
            m = np.array([e["key"] == key for e in sel])
            r = F.pcall_report(y[m], p[m])
            per[key] = dict(calls=r["n_calls"], noncalls=r["n_noncalls"], auc=r["auc"],
                            missed_at_0_5=[[e["call_stage"], e["t"], round(e["p_call"], 2)] for e in np.array(sel)[m] if e["label"] == 1 and e["p_call"] < 0.5],
                            false_at_0_5=[[e["t"], e["kind"], e["cur"], round(e["p_call"], 2)] for e in np.array(sel)[m] if e["label"] == 0 and e["p_call"] >= 0.5])
        rep["per_session"] = per
        llr = np.array([e["llr_call"] for e in sel])
        rep["llr_call"] = dict(calls_median=round(float(np.median(llr[y == 1])), 2), noncalls_median=round(float(np.median(llr[y == 0])), 2),
                               calls_p10=round(float(np.percentile(llr[y == 1], 10)), 2),
                               noncalls_p90=round(float(np.percentile(llr[y == 0], 90)), 2))
        sec = [e for e in evs if e["early"] == (check == "early") and e["context"] == "right" and e["label"] == -1]
        rep["secondary_and_inaudible"] = dict(n=len(sec), share_p_over_0_5=round(float(np.mean([e["p_call"] > 0.5 for e in sec])), 3) if sec else None,
                                              its_own_stage_best=round(float(np.mean([best_of(e) == e["call_stage"] for e in sec if e["call_stage"] in e["candidates"]])), 3) if sec else None)
        out[check] = rep
    return out


def floor_rule(evs: list[dict], truth_calls: dict) -> dict:
    """"Show the next stage when p_call > 0.5 and it is the most likely
    candidate", on the evidence alone, in the true context."""
    out = {}
    for mode in ("final", "early", "early-or-final"):
        counts = dict(right=0, early=0, too_early=0, wrong=0, missed=0, calls=0)
        wrong, early_list, missed = [], [], []
        by_burst: dict[tuple, dict] = {}
        for e in evs:
            if e["context"] != "right" or e["after_zikr"]:
                continue
            by_burst.setdefault((e["key"], e["t"]), {})["early" if e["early"] else "final"] = e
        for (key, t), both in sorted(by_burst.items()):
            use = [both.get("final")] if mode == "final" else [both.get("early")] if mode == "early" else [both.get("early"), both.get("final")]
            use = [e for e in use if e is not None]
            if not use:
                continue
            e0 = use[0]
            n1 = next_stage(e0["cur"])
            if n1 is None:
                continue
            posted = next((e for e in use if e["p_call"] > 0.5 and best_of(e) == n1), None)
            is_call = e0["label"] == 1 and e0["call_stage"] == n1
            counts["calls"] += is_call
            if posted is None:
                if is_call:
                    counts["missed"] += 1
                    missed.append([key, n1, t, round(max(e["p_call"] for e in use), 2), best_of(use[-1])])
                continue
            if e0["call_stage"] == n1:
                counts["right"] += 1  # the call of the next stage (its evidence burst, a lead-in or a burst the truth calls inaudible)
                continue
            later = [tc for tc, s in truth_calls[key] if s == n1 and tc > t]
            follows = f"{posted['follows']:.1f} s after a gated burst" if posted.get("follows") is not None else "on its own"
            if e0["label"] == 0 and later and later[0] - t <= EARLY_WINDOW:
                counts["early"] += 1
                early_list.append([key, n1, t, round(later[0] - t, 1), round(posted["p_call"], 2)])
            else:
                # "too early": a non-call burst would show the next stage more than
                # 15 s before its call (the bench's "early"); "wrong": a burst about
                # another stage's call would show this one (the bench's "wrong")
                kind = "too_early" if e0["label"] == 0 and later else "wrong"
                counts[kind] += 1
                wrong.append([key, t, kind, e0["kind"], f"cur {e0['cur']}", f"would show {n1}"
                              + (f" {later[0] - t:.0f} s before its call" if kind == "too_early" else ""),
                              f"burst about {e0['call_stage'] or 'no call'}", follows,
                              round(posted["p_call"], 2), round(posted["identity"][n1], 2), "early" if posted["early"] else "final"])
        out[mode] = dict(counts, errors=wrong, early_list=early_list, missed_list=missed)
    return out


def confident_table(evs: list[dict], truth_calls: dict) -> dict:
    """How often the evidence alone is decisive, at stricter levels than the
    floor rule: the next stage with p_call >= P and identity >= Q, in the true
    context - the calls it settles, and every other burst it would take."""
    out = {}
    for p_min, q_min in ((0.5, 0.0), (0.7, 0.8), (0.8, 0.9), (0.9, 0.95)):
        row = {}
        for check in ("early", "final"):
            calls = settled = wrong = 0
            errors = []
            for e in evs:
                if e["context"] != "right" or e["after_zikr"] or e["early"] != (check == "early"):
                    continue
                n1 = next_stage(e["cur"])
                if n1 is None:
                    continue
                is_call = e["label"] == 1 and e["call_stage"] == n1
                calls += is_call
                takes = e["p_call"] >= p_min and best_of(e) == n1 and e["identity"][n1] >= q_min
                if takes and e["call_stage"] == n1:
                    settled += is_call
                elif takes:
                    later = [tc for tc, s in truth_calls[e["key"]] if s == n1 and tc > e["t"]]
                    if not (e["label"] == 0 and later and later[0] - e["t"] <= EARLY_WINDOW):
                        wrong += 1
                        errors.append([e["key"], e["t"], n1, round(e["p_call"], 2), round(e["identity"][n1], 2),
                                       e.get("follows")])
            row[check] = dict(calls=calls, settled=settled, share=round(settled / max(calls, 1), 3), errors=wrong, error_list=errors)
        out[f"p_call>={p_min} identity>={q_min}"] = row
    return out


def bayan_table(evs: list[dict]) -> dict:
    out = {}
    for ctx in ("start", "all"):
        res = {}
        for check in ("final", "early"):
            sel = [e for e in evs if e["context"] == ctx and e["early"] == (check == "early")]
            p = np.array([e["p_call"] for e in sel])
            taken = [e for e in sel if e["p_call"] > 0.5 and (ctx == "all" or best_of(e) == "latifa-1")]
            confident = [e for e in sel if e["p_call"] > 0.5 and max(e["identity"].values()) > 0.5]
            res[check] = dict(bursts=len(sel), p_call_median=round(float(np.median(p)), 3) if len(p) else None,
                              p_call_p95=round(float(np.percentile(p, 95)), 3) if len(p) else None,
                              over_0_5=int((p > 0.5).sum()), over_0_9=int((p > 0.9).sum()),
                              floor_rule_takes=len(taken), p_over_0_5_and_identity_over_0_5=len(confident),
                              which=[[e["key"], e["t"], best_of(e), round(e["p_call"], 2), round(e["identity"][best_of(e)], 2)] for e in confident][:20])
        out[ctx] = res
    return out


# MARK: - Cost

def measure_cost(threads: int, reps: int = 2) -> dict:
    """The check's cost on this laptop at `threads` threads, interleaved, and
    scaled to the server by the full check's time there (3.2 s on 4 threads,
    the relay log 9-14 November): server = 3.2 x (this / full 17 @ 5.3 s here)."""
    x = F.load_wav(F.wav_path("d14"))
    w = np.load(F.DATA / "bursts" / "whisper_d14.npz")
    ts = [float(t) for t in w["t"][::2][:20]]
    scorer = E.WhisperScorer("small", threads=threads, local_files_only=True)
    scorer.load()
    params = load_params("evidence-all.json")
    skip, noise = params.get("skip_phrases", ()), params.get("noise_phrases", E.NOISE_PHRASES)
    sets = {"all 17 phrases (v2's check)": PK}
    for cands in (["latifa-4", "latifa-5", "latifa-6"], ["latifa-3", "latifa-4", "latifa-5", "latifa-6"],
                  ["latifa-7", "raabta", "ahadiyat", "maiyyat"], ["latifa-3", "latifa-4", "latifa-5", "latifa-6", "latifa-7"],
                  list(CALLED)):
        ids = E.candidate_phrases(cands, skip, noise)
        sets[f"{len(cands)} candidates ({cands[0]}..{cands[-1]}): {len(ids)} phrases"] = ids
    times: dict[tuple, list] = {(name, after): [] for name in sets for after in (E.CLIP_AFTER, E.EARLY_AFTER)}
    cpu: dict[tuple, list] = {key: [] for key in times}
    for after in (E.CLIP_AFTER, E.EARLY_AFTER):
        times[("encoder only", after)] = []
        cpu[("encoder only", after)] = []
    warm = F.clip_at(x, ts[0], E.CLIP_AFTER)
    scorer(warm, PK)
    scorer(warm, PK)
    for _ in range(reps):
        for t in ts:
            for after in (E.CLIP_AFTER, E.EARLY_AFTER):
                clip = F.clip_at(x, t, after)
                a, c = time.perf_counter(), time.process_time()
                scorer.encode(clip)
                times[("encoder only", after)].append(time.perf_counter() - a)
                cpu[("encoder only", after)].append(time.process_time() - c)
                for name, ids in sets.items():
                    a, c = time.perf_counter(), time.process_time()
                    scorer(clip, ids)
                    times[(name, after)].append(time.perf_counter() - a)
                    cpu[(name, after)].append(time.process_time() - c)
    ref = ("all 17 phrases (v2's check)", E.CLIP_AFTER)
    full, full_cpu = float(np.median(times[ref])), float(np.median(cpu[ref]))
    out = dict(threads=threads, clips=len(ts) * reps, laptop_full17_5s=round(full, 3), laptop_full17_5s_cpu=round(full_cpu, 3),
               server_full17_5s=3.2,
               note=("server = 3.2 s (v2's 17-phrase check on the server, 4 threads) x this check's share of the "
                     "17-phrase check on this laptop: by wall time (interleaved medians) and by CPU time (less "
                     "disturbed by other jobs on the laptop); the anchor phrase is included where the scorer adds it"),
               rows=[])
    for (name, after), v in times.items():
        m, mc = float(np.median(v)), float(np.median(cpu[(name, after)]))
        out["rows"].append(dict(phrases=name, clip_seconds=round(after + E.CLIP_BEFORE, 1), laptop_s=round(m, 3),
                                ratio=round(m / full, 3), ratio_cpu=round(mc / full_cpu, 3),
                                server_s=round(3.2 * m / full, 2), server_s_cpu=round(3.2 * mc / full_cpu, 2)))
    return out


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--keys", default=",".join(F.SESSIONS))
    ap.add_argument("--no-bayans", action="store_true")
    ap.add_argument("--verify", type=int, default=0)
    ap.add_argument("--cost", action="store_true")
    ap.add_argument("--cost-only", action="store_true", help="only the cost (-> results/evidence_cost.json)")
    ap.add_argument("--threads", type=int, default=4)
    args = ap.parse_args()
    keys = [k for k in args.keys.split(",") if k]
    results: dict = dict(made=time.strftime("%Y-%m-%d %H:%M:%S"), keys=keys)
    if args.cost or args.cost_only:
        results["cost"] = measure_cost(args.threads)
        for row in results["cost"]["rows"]:
            print(f"  {row['phrases']:55} {row['clip_seconds']:.1f} s clip: laptop {row['laptop_s']:.3f} s "
                  f"(x{row['ratio']:.3f}; cpu x{row['ratio_cpu']:.3f}) -> server {row['server_s']:.2f} s (cpu {row['server_s_cpu']:.2f} s)")
        if args.cost_only:
            F.C.jdump(results, OUT.with_name("evidence_cost.json"))
            print(f"-> {OUT.with_name('evidence_cost.json')}")
            return
    bank = F.ScoreBank()
    ev = json.load(open(F.DATA / "bursts" / "events.json", encoding="utf-8"))
    evs, replays = [], {}
    truth_calls = {}
    live = None
    if args.verify:
        # about args.verify live checks spread over all the sessions' ~670 checks
        live = dict(scorer=E.WhisperScorer("small", threads=args.threads, local_files_only=True),
                    stride=max(1, 670 // args.verify), checks=0, max_score_diff=0.0, max_p_call_diff=0.0,
                    max_loglik_diff=0.0, phrases_scored=set())
    for key in keys:
        rows = F.session_rows(key, ev, bank)
        params = load_params(f"evidence-loso-{key}.json")
        frames_db = np.load(F.DATA / "frames" / f"{key}.npz")["db"]
        out, stats = replay(key, params, rows, bank, frames_db, session_contexts, live)
        evs += out
        replays[key] = stats
        truth_calls[key] = [(t, s) for t, s in F.called_timeline(key)]
        print(f"{key}: {stats}", flush=True)
    results["replay"] = replays
    results["identity"] = identity_table(evs)
    results["p_call"] = pcall_table(evs)
    results["floor_rule"] = floor_rule(evs, truth_calls)
    results["confident"] = confident_table(evs, truth_calls)
    for level, v in results["confident"].items():
        print(f"decisive at {level}: " + "; ".join(f"{check} settles {r['settled']}/{r['calls']} ({r['share']:.0%}), "
                                                   f"errors {r['errors']} {r['error_list']}" for check, r in v.items()))
    for check in ("final", "early"):
        idt = results["identity"][check]
        print(f"\nidentity, {check} check: " + "  ".join(f"{ctx} {v['right']}/{v['n']} ({v['wrong_with_confidence_over_0_9']} wrong at >= 0.9)"
                                                          for ctx, v in idt.items()))
        for stage in ("latifa-4", "latifa-7", "raabta"):
            print(f"   {stage}: " + "  ".join(f"{ctx} {v['per_stage'].get(stage, '-')}" for ctx, v in idt.items()))
        pc = results["p_call"][check]
        print(f"p_call, {check} check: AUC {pc['auc']}, log loss {pc['log_loss']}, ECE {pc['ece']}, "
              f"at 0.5 P {pc['table'][2]['precision']} R {pc['table'][2]['recall']}, R@P.95 {pc['recall_at_precision_0.95']}")
    for mode, v in results["floor_rule"].items():
        print(f"floor rule ({mode}): right {v['right']} of {v['calls']} calls, early (<= 15 s) {v['early']}, "
              f"TOO EARLY {v['too_early']}, WRONG {v['wrong']}, missed {v['missed']}")
        for w in v["errors"]:
            print("    wrong:", w)
    if not args.no_bayans:
        bevs = []
        params = load_params("evidence-all.json")
        for name in F.BAYANS:
            try:
                rows = F.bayan_rows(name, bank)
            except FileNotFoundError:
                print(f"{name}: not found, skipped")
                continue
            out, stats = replay(name, params, rows, bank, None, bayan_contexts, live)
            bevs += out
            replays[name] = stats
            print(f"{name}: {stats}", flush=True)
        results["bayans"] = bayan_table(bevs)
        for ctx, v in results["bayans"].items():
            for check, r in v.items():
                print(f"Bayans, {ctx} context, {check}: {r['bursts']} bursts, p_call median {r['p_call_median']} p95 {r['p_call_p95']}, "
                      f">0.5 {r['over_0_5']}, floor rule takes {r['floor_rule_takes']}, p>0.5 and identity>0.5: "
                      f"{r['p_over_0_5_and_identity_over_0_5']} {r['which']}")
    if live is not None:
        results["verify"] = dict({k: v for k, v in live.items() if k not in ("scorer", "phrases_scored")},
                                 phrases_scored=sorted(live["phrases_scored"]), threads=args.threads,
                                 note="evaluate() with the real scorer on CallEvidence's own clip vs the cached-score replay")
        print("verify (the live path):", results["verify"])
    F.C.jdump(results, OUT)
    print(f"-> {OUT}")


if __name__ == "__main__":
    main()
