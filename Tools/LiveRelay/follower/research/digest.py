"""Prints the key numbers of every analysis in follower-data/results/ in one place.

    python digest.py
"""
from __future__ import annotations

import json

import common as C

R = C.OUT_DIR / "results"


def load(name: str):
    path = R / name
    return json.load(open(path, encoding="utf-8")) if path.exists() else None


def main() -> None:
    seg = load("segment_models.json")
    if seg:
        print("== (a) segment types, per second, leave-one-session-out")
        print("digital-zero share per type:", seg["digital_silence_share_per_type"])
        for name, m in seg["models"].items():
            print(f"  {name:38} acc {m['accuracy']:.3f}  balanced {m['balanced_accuracy']:.3f}")
        m = seg["models"]["all/lr/all_seconds"]
        print("  all/lr/all_seconds recall:", m["recall"])
        print("  all/lr/all_seconds per session:", m["per_session_accuracy"])
        for scope in ("all_seconds", "sound_only"):
            m = seg["models"][f"latifa_muraqaba_shajra/lr/{scope}"]
            print(f"  L/M/S {scope}: recall {m['recall']} per session {m['per_session_accuracy']}")
        print("  opening -> 1st Latifa (detected - truth call, s):")
        for key, v in seg["opening_to_latifa"].items():
            print(f"    {key}: {v['rules']}  classifier 3s: {v.get('classifier_latifa_best_3s')}")
        ff = seg.get("forward_filter")
        if ff:
            print("  forward filter overall:", ff["overall"]["accuracy"], ff["overall"]["balanced_accuracy"])
            for key, e in ff["per_session"].items():
                print("    ", key, e)
    tr = load("transitions.json")
    if tr:
        print("== boundaries (level change, dB)")
        for key, rows in tr["boundaries"].items():
            print("  ", key, {k: v.get("level_change") for k, v in rows.items() if "level_change" in v})
    det = load("call_detector.json")
    if det:
        print("== (b) calls vs non-calls:", {k: det[k] for k in ("n_live_bursts", "n_primary_calls", "n_noncalls", "n_secondary_excluded")})
        for name, e in det["feature_sets"].items():
            t5 = [r for r in e["table"] if r["threshold"] == 0.5][0]
            print(f"  {name:40} AUC {e['auc']:.3f}  R@P.95 {e['recall_at_precision_0.95']}  R@P.99 {e['recall_at_precision_0.99']}  "
                  f"R@P1 {e['recall_at_precision_1.0']}  @0.5: P {t5['precision']} R {t5['recall']} (fp {t5['fp']}, fn {t5['fn']})")
        print("  univariate AUC:", {k: v["auc"] for k, v in det["univariate"].items()})
        b = det["picker_judge_right_state"]
        print("  picker judge, right state: calls", {k: v for k, v in b["calls"].items() if k != "detail"},
              "non-calls past the gates", {k: v for k, v in b["noncalls"].items() if k != "detail"})
        for d in b["calls"]["detail"]:
            print("     ", d)
    ident = load("call_identity.json")
    if ident:
        print("== (c) call identity,", ident["n_calls"], "calls")
        for name, r in ident["methods"].items():
            print(f"  {name:34} top1 {r['top1']:.3f} (daily {r['top1_daily']:.3f}, tahajjud {r['top1_tahajjud']:.3f}) top2 {r['top2']:.3f} "
                  f"latifa7 {r['latifa_7way']:.3f} mur/shajra {r['muraqaba_top1']:.3f} ctx-next {r.get('in_context_next')} ctx-skip1 {r.get('in_context_skip1')}")
        print("  timing:", ident["timing"])
        print("  embedding similarity:", ident.get("embedding_similarity"))
    op = load("opening_eval.json")
    if op:
        print("== opening recognition")
        for name, m in op["methods"].items():
            zero = [r for r in m["sweep"] if r["false_alarm_events"] == 0]
            z = max(zero, key=lambda r: (r["openings_found"], -(r["median_latency"] or 99))) if zero else None
            print(f"  {name:22} AUC {m['auc']:.3f}  best threshold with no false alarm ({z['threshold'] if z else '-'}): "
                  f"found {z['openings_found'] if z else '-'} / 8, latencies {z['latencies'] if z else '-'}")
    dur = load("../stage_durations.json")
    if dur:
        print("== (d) durations: next-call window coverage", {w: {s: v[s]["coverage"] for s in v} for w, v in dur["next_call_window_loso"].items()})


if __name__ == "__main__":
    main()
