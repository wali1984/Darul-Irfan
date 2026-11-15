"""Two bench results side by side (tests/bench_follower.py summary.json), per
variant: table (i) the opening and the 1st Latifa, table (ii) the later
stages, wrong/spurious/backward, follow; the joins and the Bayans.

    python compare_bench.py <baseline out dir> <new out dir>
"""
from __future__ import annotations

import json
import sys
from pathlib import Path


def load(path: Path) -> dict:
    with open(path / "summary.json", encoding="utf-8") as f:
        return json.load(f)["variants"]


def cell(t: dict) -> str:
    ok = t["ok<=5s"] + t["ok<=10s"] + t["ok<=15s"]
    p50 = "-" if t.get("p50") is None else f"{t['p50']:+.1f}"
    p90 = "-" if t.get("p90") is None else f"{t['p90']:+.1f}"
    early = f" early {t['early']}" if t.get("early") else ""
    return f"{ok:>3}/{t['n']:<3} miss {t['missed']:>2} late {t['late']:>2}{early} p50 {p50:>5} p90 {p90:>5}"


def main() -> None:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    a, b = load(Path(sys.argv[1])), load(Path(sys.argv[2]))
    order = ["plain", "threaded", "shift-40", "shift-20", "shift+30", "shift+60", "shift+100", "dropouts"]
    print(f"{'variant':<10} {'':<4} | {'(i) opening + 1st Latifa within 15 s':<46} | {'(ii) later stages within 15 s':<46} | wr sp bk | follow")
    for v in order:
        for name, s in (("v2", a), ("v3", b)):
            e = s.get(v)
            if not e:
                continue
            print(f"{v:<10} {name:<4} | {cell(e['first']):<46} | {cell(e['later']):<46} | "
                  f"{e['wrong']:>2} {e['spurious']:>2} {e['backward']:>2} | {e['follow_right_mean']}")
    for v in ("join",):
        for name, s in (("v2", a), ("v3", b)):
            e = s.get(v)
            if e:
                print(f"{v:<10} {name:<4} | {len(e['joins'])} joins: never right {e['never']}, something shown before right "
                      f"{e['wrong_first']}, right after p50 {e['to_right_p50']} s / p90 {e['to_right_p90']} s")
    for v in ("bayan", "bayan-tahajjud"):
        for name, s in (("v2", a), ("v3", b)):
            e = s.get(v)
            if e:
                print(f"{v:<10} {name:<4} | false Zikr stages {e['false_stages']}")


if __name__ == "__main__":
    main()
