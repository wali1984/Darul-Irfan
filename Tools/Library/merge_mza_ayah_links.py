"""Merge Hazrat Ameer Abdul Qadeer Awan (MZA)'s ayah links into ayah_bayan_links.json.

`mza_ayah_links.json` (beside this file) holds the links found from the bayans'
own words (see its "about"). This puts them into the bundled index, after the
verse-addressed links build_ayah_bayan_links.py makes from the catalogue titles:
links already marked "sheikh": "abdulQadeerAwan" are replaced, so it can run
again. Each link must name an audio lecture in media_items.json and a range
inside its surah; a link the title-built index already has is not repeated.

    python Tools/Library/merge_mza_ayah_links.py           report only
    python Tools/Library/merge_mza_ayah_links.py --write   update SeedData
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SEED = ROOT / "DarulIrfanApp" / "Resources" / "SeedData"
SOURCE = Path(__file__).with_name("mza_ayah_links.json")
FIELDS = ("surah", "ayahStart", "ayahEnd", "mediaID", "title", "sheikh", "startSeconds")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args()
    index = json.loads((SEED / "ayah_bayan_links.json").read_text(encoding="utf-8"))
    media = {item["id"]: item for item in json.loads((SEED / "media_items.json").read_text(encoding="utf-8"))}
    counts = {s["id"]: s["ayahCount"] for s in json.loads((SEED / "quran_surahs.json").read_text(encoding="utf-8"))}
    kept = [link for link in index["links"] if link.get("sheikh") != "abdulQadeerAwan"]
    seen = {(l["mediaID"], l["surah"], l["ayahStart"], l["ayahEnd"]) for l in kept}
    problems, added = [], []
    for link in json.loads(SOURCE.read_text(encoding="utf-8"))["links"]:
        item = media.get(link["mediaID"])
        if item is None or item.get("mediaType") != "audio":
            problems.append(f"{link['mediaID']}: not an audio lecture in the catalogue")
            continue
        if not 1 <= link["ayahStart"] <= link["ayahEnd"] <= counts.get(link["surah"], 0):
            problems.append(f"{link['mediaID']}: {link['surah']}:{link['ayahStart']}-{link['ayahEnd']} outside the surah")
            continue
        if link["sheikh"] != "abdulQadeerAwan" or "Abdul Qadeer" not in (item.get("speaker") or ""):
            problems.append(f"{link['mediaID']}: not Hazrat Ameer Abdul Qadeer Awan (MZA)'s")
            continue
        key = (link["mediaID"], link["surah"], link["ayahStart"], link["ayahEnd"])
        if key in seen:
            continue
        seen.add(key)
        added.append({field: link[field] for field in FIELDS if field in link and not (field == "startSeconds" and not link[field])})
    if problems:
        print("problems:", *problems[:20], sep="\n  ")
        return 1
    links = sorted(kept + added, key=lambda l: (l["surah"], l["ayahStart"], l["ayahEnd"], l["mediaID"]))
    print(f"title-built links kept: {len(kept)}; MZA links added: {len(added)}; total {len(links)}")
    if not args.write:
        print("report only; pass --write to update SeedData")
        return 0
    payload = json.dumps({"generatedAt": index.get("generatedAt"), "links": links}, ensure_ascii=False, separators=(",", ":"))
    (SEED / "ayah_bayan_links.json").write_text(payload, encoding="utf-8", newline="")
    print(f"wrote {SEED / 'ayah_bayan_links.json'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
