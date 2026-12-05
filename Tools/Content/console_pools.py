"""Bundle the pools the Markaz keeps (pw/CONTENT_POOLS_CONTRACT.md, 6). Run at every release.

    console_pools.py            what the platform's pools hold, beside the seed's copy
    console_pools.py --write    put the feed's answer into the iOS seed as pools.json

The apps follow the pools from the platform; the bundled copy is what a new
install has before it has ever been online. It is the feed's own answer, so an
app that holds nothing newer asks with this copy's revision and is told
`unchanged`. The other platforms get the same bytes from the seed sync.

Every reference is looked for in the seed first: an ayah or a narration the
seed does not hold would be skipped by the apps, so it is listed here and the
file is not written until the pool or the seed is put right.
"""
from __future__ import annotations

import argparse
import json
import sys
import urllib.request
from collections import Counter
from pathlib import Path

SEEDS = Path(__file__).resolve().parents[2] / "DarulIrfanApp/Resources/SeedData"
FEED = "https://darul-irfan-platform.wajidmahmoodali1984-e23.workers.dev/v1/content/pools"
TARAJUM = ("akram-ut-tarajum-ur", "akram-ut-tarajum-en")
NAME = "pools.json"


def fetch() -> dict:
    request = urllib.request.Request(FEED, headers={"accept": "application/json", "user-agent": "darul-irfan-release"})
    with urllib.request.urlopen(request, timeout=60) as answer:
        return json.loads(answer.read().decode("utf-8"))


def check(body: dict) -> list[str]:
    problems = []
    if not isinstance(body.get("revision"), int) or body["revision"] < 1 or not isinstance(body.get("pools"), list):
        return ["the feed's answer has no revision or no pools"]
    translations = json.loads((SEEDS / "quran_translations.json").read_text(encoding="utf-8"))
    have = {(row["editionID"], row["surahNumber"], row["ayahNumber"]) for row in translations if row["editionID"] in TARAJUM}
    books: dict[str, set] = {}
    for pool in body["pools"]:
        for item in pool.get("items", []):
            label = f"{pool.get('id')} {item.get('id')}"
            kind = item.get("kind")
            if kind == "ayah":
                surah, start, end = item.get("surah"), item.get("from"), item.get("to")
                if not all(isinstance(value, int) for value in (surah, start, end)) or not (1 <= surah <= 114 and 1 <= start <= end < start + 10):
                    problems.append(f"{label}: not an ayah or a run of at most ten")
                    continue
                missing = [f"{edition} {surah}:{ayah}" for edition in TARAJUM for ayah in range(start, end + 1) if (edition, surah, ayah) not in have]
                if missing:
                    problems.append(f"{label}: the seed has no {', '.join(missing)}")
            elif kind == "hadith":
                ref = item.get("ref") or ""
                book = ref.split("|")[0]
                if book not in books:
                    path = SEEDS / f"hadith_{book}.json"
                    books[book] = {row["canonicalID"] for row in json.loads(path.read_text(encoding="utf-8"))} if book and path.exists() else set()
                if ref not in books[book]:
                    problems.append(f"{label}: the seed has no narration {ref}")
            elif kind == "saying":
                if not (item.get("urdu") or item.get("english")):
                    problems.append(f"{label}: a saying without words")
            else:
                problems.append(f"{label}: a kind this tool does not know ({kind})")
    return problems


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--write", action="store_true")
    parser.add_argument("--feed", type=Path, help="a JSON file holding the feed's answer, to use instead of the platform's")
    args = parser.parse_args()

    body = json.loads(args.feed.read_text(encoding="utf-8")) if args.feed else fetch()
    path = SEEDS / NAME
    held = json.loads(path.read_text(encoding="utf-8")).get("revision", 0) if path.exists() else 0
    print(f"the platform's pools are at revision {body.get('revision')}; the seed's copy is at {held or 'none'}")
    for pool in body.get("pools", []):
        counts = Counter(item.get("kind") for item in pool.get("items", []))
        print(f"  {pool.get('id')}: {counts.get('ayah', 0)} ayat items, {counts.get('hadith', 0)} narrations, {counts.get('saying', 0)} sayings")
    problems = check(body)
    if problems:
        print("NOT WRITTEN:")
        for problem in problems:
            print(f"  {problem}")
        return 1
    if not args.write:
        print("report only; pass --write to put it into the seed")
        return 0
    text = json.dumps({"revision": body["revision"], "pools": body["pools"]}, ensure_ascii=False, separators=(",", ":")) + "\n"
    if path.exists() and path.read_text(encoding="utf-8") == text:
        print(f"{NAME} is already this")
        return 0
    path.write_text(text, encoding="utf-8", newline="\n")
    print(f"written: {path}")
    print("next: Tools/Release/sync_seeds.py --write, so every platform bundles the same file")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
