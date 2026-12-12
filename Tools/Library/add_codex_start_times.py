"""Give the bayan links with no start time the moment the Sheikh takes the ayah up.

The whole-transcript ayah index (bayan-ayah-index.json, 11 December 2026; on the
amd machine under ~/Darul Irfan/outputs/2026-12-11-bayan-index/) records, per
recording, where each ayah is quoted or explained. A link in ayah_bayan_links.json
with no start time (or 0) gets the earliest such moment for any ayah of its range
in that very recording (the quotation's source is the link's own mediaID, never
another edition), less 5 seconds; a moment in the first 30 seconds keeps the
beginning. Quotations the index marks as prayers, and formula ayat quoted alone,
are not used.

A recording that is the tafsir of the link's own passage (its catalogue passage
covers the link, or a link made from the catalogue titles) is about that passage
from its opening: there a moment is used only in the first 15% of the recording
(the recitation after the khutba); a later find is a recap, so it keeps the
beginning. Links that already have a time are left as they are.

found_ayah_links.json gets the same times, so merge_found_ayah_links.py gives the
same index again.

    python Tools/Library/add_codex_start_times.py INDEX DURATIONS           report only
    python Tools/Library/add_codex_start_times.py INDEX DURATIONS --write   update both files

DURATIONS is a JSON object of mediaID -> seconds (measured from the audio).
"""
from __future__ import annotations

import argparse
import collections
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SEED = ROOT / "DarulIrfanApp" / "Resources" / "SeedData" / "ayah_bayan_links.json"
FOUND = Path(__file__).with_name("found_ayah_links.json")
PRAYERS = {"Opening prayer", "Quranic supplication", "Quranic wording in supplication"}
FORMULA = {(1, 1), (16, 98), (27, 30), (2, 32), (10, 10)}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("index")
    parser.add_argument("durations")
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args()
    index = json.loads(Path(args.index).read_text(encoding="utf-8"))
    durations = json.loads(Path(args.durations).read_text(encoding="utf-8"))

    moments: dict[tuple, float] = {}
    passages = collections.defaultdict(list)
    for rec in index["recordings"]:
        for mid in [rec["id"]] + [s["id"] for s in rec.get("sources", [])]:
            passages[mid] += [tuple(p) for p in rec.get("passages") or []]
        for link in rec.get("ayahLinks", []):
            s, a = link["surah"], link["ayah"]
            for q in link.get("quotations") or []:
                if q.get("kind") in PRAYERS or q.get("startSeconds") is None:
                    continue
                if (s, a) in FORMULA and not link.get("passageSources"):
                    continue
                key = (q.get("sourceID"), s, a)
                moments[key] = min(float(q["startSeconds"]), moments.get(key, float("inf")))

    seed = json.loads(SEED.read_text(encoding="utf-8"))
    counts = collections.Counter()
    given = {}
    for link in seed["links"]:
        if (link.get("startSeconds") or 0) > 0:
            continue
        found = [moments[k] for a in range(link["ayahStart"], link["ayahEnd"] + 1)
                 if (k := (link["mediaID"], link["surah"], a)) in moments]
        if not found:
            counts["no moment in the index"] += 1
            continue
        t = min(found)
        own = "sheikh" not in link or any(
            ps == link["surah"] and pa <= link["ayahEnd"] and link["ayahStart"] <= pb
            for ps, pa, pb in passages[link["mediaID"]])
        if own and (not durations.get(link["mediaID"]) or t > 0.15 * durations[link["mediaID"]]):
            counts["own passage, found only later: beginning kept"] += 1
            continue
        if t < 30:
            counts["in the first 30 seconds: beginning kept"] += 1
            continue
        link["startSeconds"] = round(t - 5, 1)
        given[(link["mediaID"], link["surah"], link["ayahStart"], link["ayahEnd"])] = link["startSeconds"]
        counts["start time given"] += 1
    for name, n in sorted(counts.items()):
        print(f"{n:5d}  {name}")
    print(f"links with a start time: {sum(1 for l in seed['links'] if (l.get('startSeconds') or 0) > 0)} of {len(seed['links'])}")
    if not args.write:
        print("report only; pass --write to update the index and found_ayah_links.json")
        return 0
    SEED.write_text(json.dumps(seed, ensure_ascii=False, separators=(",", ":")), encoding="utf-8", newline="")
    found_file = json.loads(FOUND.read_text(encoding="utf-8"))
    for link in found_file["links"]:
        key = (link["mediaID"], link["surah"], link["ayahStart"], link["ayahEnd"])
        if key in given:
            link["startSeconds"] = given[key]
    FOUND.write_text(json.dumps(found_file, ensure_ascii=False, indent=1), encoding="utf-8", newline="\n")
    print(f"wrote {SEED} and {FOUND.name}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
