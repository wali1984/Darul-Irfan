"""Per-second segment types within one family of sessions: Daily-only and
Tahajjud-only leave-one-session-out logistic regression (all features), on
all seconds and on seconds with sound - how much of the cross-session
weakness is the Daily/Tahajjud difference in what the feed carries.

    python seg_family.py   -> follower-data/results/segment_family.json
"""
from __future__ import annotations

import numpy as np

import common as C
from seg_models import SUBSETS, load, loso, metrics


def main() -> None:
    X, y, s, t, names = load()
    K = len(C.TYPES)
    cols = [names.index(n) for n in SUBSETS["all"]]
    sound = X[:, names.index("zero_frac")] < 0.5
    out = {}
    for family, prefix in (("daily", "d"), ("tahajjud", "t")):
        fam = np.array([C.KEYS[i].startswith(prefix) for i in s])
        for scope, extra in (("all_seconds", np.ones(len(y), bool)), ("sound_only", sound)):
            mask = fam & extra
            logp = loso(X[:, cols], y, s, K, "lr", mask)
            pred = np.where(mask, np.nanargmax(np.nan_to_num(logp, nan=-1e18), 1), -1)
            m = metrics(y, pred, K, C.TYPES, mask)
            m["per_session_accuracy"] = {C.KEYS[i]: round(float((pred[mask & (s == i)] == y[mask & (s == i)]).mean()), 3)
                                         for i in range(len(C.KEYS)) if (mask & (s == i)).any()}
            out[f"{family}/{scope}"] = m
            print(f"{family:9} {scope:12} acc {m['accuracy']:.3f} bal {m['balanced_accuracy']:.3f} recall "
                  + " ".join(f"{k[:6]}={v}" for k, v in m["recall"].items() if v is not None) + f"  per-session {m['per_session_accuracy']}")
    C.jdump(out, C.OUT_DIR / "results" / "segment_family.json")


if __name__ == "__main__":
    main()
