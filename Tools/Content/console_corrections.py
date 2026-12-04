"""Fold the corrections the Markaz published into the bundled seed
(pw/CONTENT_CONSOLE_CONTRACT.md, 8). Run at every release, before the seed sync.

    console_corrections.py                 what the feed holds above the seed's own revision
    console_corrections.py --write         write it into the iOS seed and set manifest.corrections
    console_corrections.py --feed f.json   read the updates from a file instead (for a trial)

The apps already show these corrections (they read the same feed); folding
them in means a new install has them offline, and each app drops what its
bundled text now contains (manifest `corrections`).

All or nothing: if any update names a unit the seed does not have, nothing is
written. Files keep their exact JSON layout (seed_io). The other platforms get
the same bytes from Tools/Release/sync_seeds.py, which also bumps the version.

A corrected tafsir-volume page is carried into the per-ayah tafsir rows cut
from it only where the changed part is found there exactly once; the rest is
listed, to be carried by re-running the segmentation. Today's ayah cards
(daily_ayat.json) carry their own copy of the Akram-ut-Tarajum text: a card
whose copy is exactly the translations of its range joined by one space is
rebuilt from the corrected translations, as the apps do; any other is left.

After the release: Tools/Content/console_baseline.py --upload, so the console's
baseline is again what ships.
"""
from __future__ import annotations

import argparse
import json
import sys
import urllib.request
from collections import defaultdict
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import seed_io  # noqa: E402

FEED = "https://darul-irfan-platform.wajidmahmoodali1984-e23.workers.dev/v1/content/updates"
HADITH_FIELDS = {"text_ur", "urduSanad", "urduText", "chapterTitleUrdu"}
ARTICLE_FIELDS = {"title", "titleUrdu", "bodyPlainText", "bodyHtml", "excerpt"}
LAYOUT_LETTERS = set("hpvaftc")
DAILY_AYAT = {"urdu": "akram-ut-tarajum-ur", "english": "akram-ut-tarajum-en"}


def fetch(since: int) -> tuple[int, list[dict]]:
    updates, cursor, revision = [], None, since
    while True:
        url = f"{FEED}?since={since}" + (f"&after={cursor}" if cursor else "")
        request = urllib.request.Request(url, headers={"accept": "application/json", "user-agent": "darul-irfan-release"})
        with urllib.request.urlopen(request, timeout=60) as answer:
            body = json.loads(answer.read().decode("utf-8"))
        updates.extend(body["updates"])
        revision = body["revision"]
        cursor = body.get("next")
        if not cursor:
            return revision, updates


class Seed:
    """The seed files an update can touch, loaded once and written back in their own layout."""

    def __init__(self):
        self.files: dict[str, tuple[object, seed_io.Layout]] = {}
        self.changed: set[str] = set()

    def rows(self, name: str):
        if name not in self.files:
            if not (seed_io.SEED / name).exists():
                return None
            self.files[name] = seed_io.load(name)
        return self.files[name][0]

    def touch(self, name: str):
        self.changed.add(name)

    def write(self):
        for name in sorted(self.changed):
            data, layout = self.files[name]
            seed_io.dump(name, data, layout)


def apply(seed: Seed, updates: list[dict]) -> tuple[list[str], list[str], list[str]]:
    """Returns (done, problems, notes)."""
    done, problems, notes = [], [], []
    indexes: dict[str, dict] = {}

    def index(name, key_of):
        if name not in indexes:
            rows = seed.rows(name)
            indexes[name] = None if rows is None else {key_of(row): row for row in rows}
        return indexes[name]

    page_changes = []
    # The translations as bundled, before any update: Today's cards are compared with these.
    bundled = None
    if any(update["work"].startswith("translation:") for update in updates):
        bundled = {(row["editionID"], row["surahNumber"], row["ayahNumber"]): row["text"] for row in seed.rows("quran_translations.json") or []}
    for update in updates:
        work, key, field, text = update["work"], update["key"], update["field"], update["text"]
        kind, _, ident = work.partition(":")
        label = f"{work} {key} {field} (rev {update['rev']})"
        row = None
        if kind == "book" and field == "text":
            table = index("book_pages.json", lambda r: (r["bookID"], str(r["page"])))
            row = table.get((ident, key)) if table else None
            if row is not None:
                layout = update.get("layout")
                if layout is not None and (set(layout) - LAYOUT_LETTERS or (layout and len(text.split("\n\n")) != len(layout))):
                    problems.append(f"{label}: its layout does not fit its parts")
                    continue
                if row["text"] != text or (layout is not None and row.get("layout") != layout):
                    page_changes.append((row["text"], text))
                    row["text"] = text
                    if layout is not None:
                        row["layout"] = layout
                        if "blocks" in row:
                            row["blocks"] = len(layout)
                    seed.touch("book_pages.json")
                    done.append(label)
                continue
        elif kind == "translation" and field == "text":
            table = index("quran_translations.json", lambda r: (r["editionID"], f"{r['surahNumber']}:{r['ayahNumber']}"))
            row, name = (table.get((ident, key)) if table else None), "quran_translations.json"
        elif kind == "tafsir" and field == "text":
            table = index("quran_tafsir.json", lambda r: (r["editionID"], f"{r['surahNumber']}:{r['ayahStart']}-{r['ayahEnd']}"))
            row, name = (table.get((ident, key)) if table else None), "quran_tafsir.json"
        elif kind == "hadith" and field in HADITH_FIELDS:
            name = f"hadith_{ident}.json"
            table = index(name, lambda r: r["canonicalID"])
            row = table.get(key) if table else None
        elif kind == "article" and field in ARTICLE_FIELDS:
            name = "library_items.json"
            table = index(name, lambda r: r["id"])
            row = table.get(key) if table else None
        else:
            problems.append(f"{label}: a kind or field this tool does not know")
            continue
        if row is None:
            problems.append(f"{label}: the seed has no such unit")
            continue
        if row.get(field) != text:
            row[field] = text
            seed.touch(name)
            done.append(label)

    # Today's ayah cards follow the translations they were made from.
    if bundled is not None:
        now = {(row["editionID"], row["surahNumber"], row["ayahNumber"]): row["text"] for row in seed.rows("quran_translations.json") or []}
        rebuilt = 0
        for card in seed.rows("daily_ayat.json") or []:
            span = range(int(card["ayahStart"]), int(card["ayahEnd"]) + 1)
            for field, edition in DAILY_AYAT.items():
                keys = [(edition, int(card["surah"]), ayah) for ayah in span]
                if any(key not in bundled for key in keys):
                    continue
                before, after = " ".join(bundled[key] for key in keys), " ".join(now[key] for key in keys)
                if before != after and card.get(field) == before:
                    card[field] = after
                    seed.touch("daily_ayat.json")
                    rebuilt += 1
        if rebuilt:
            notes.append(f"Today's ayah cards: {rebuilt} text(s) rebuilt from the corrected translations")

    # A tafsir volume's page and the per-ayah rows cut from it say the same words.
    if page_changes:
        rows = seed.rows("quran_tafsir.json") or []
        carried = left = 0
        for before, after in page_changes:
            old_parts, new_parts = before.split("\n\n"), after.split("\n\n")
            if len(old_parts) != len(new_parts):
                continue
            for old, new in zip(old_parts, new_parts):
                if old == new or len(old) < 24:
                    continue
                holders = [row for row in rows if old in row["text"]]
                if not holders:
                    continue
                if len(holders) == 1 and holders[0]["text"].count(old) == 1:
                    holders[0]["text"] = holders[0]["text"].replace(old, new)
                    seed.touch("quran_tafsir.json")
                    carried += 1
                else:
                    left += 1
        if carried or left:
            notes.append(f"per-ayah tafsir: {carried} changed part(s) carried from their pages, {left} found more than once and left for the segmentation")
    return done, problems, notes


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--write", action="store_true")
    parser.add_argument("--feed", type=Path, help="a JSON file {revision, updates} to use instead of the platform's feed")
    args = parser.parse_args()

    manifest, manifest_layout = seed_io.load("manifest.json")
    held = int(manifest.get("corrections", 0))
    if args.feed:
        body = json.loads(args.feed.read_text(encoding="utf-8"))
        revision, updates = int(body["revision"]), [u for u in body["updates"] if u["rev"] > held]
    else:
        revision, updates = fetch(held)
    print(f"seed {manifest['version']} holds revision {held}; the feed is at {revision} with {len(updates)} update(s) above it")
    if not updates:
        return 0

    seed = Seed()
    done, problems, notes = apply(seed, updates)
    by_work = defaultdict(int)
    for line in done:
        by_work[line.split(" ")[0]] += 1
    for work, count in sorted(by_work.items()):
        print(f"  {work}: {count}")
    for note in notes:
        print(f"  {note}")
    unchanged = len(updates) - len(done) - len(problems)
    if unchanged:
        print(f"  {unchanged} already as the seed reads")
    if problems:
        print("NOT WRITTEN; these could not be placed:")
        for problem in problems:
            print(f"  {problem}")
        return 1
    if not args.write:
        print("report only; pass --write to change the seed")
        return 0
    seed.write()
    manifest["corrections"] = revision
    seed_io.dump("manifest.json", manifest, manifest_layout)
    print(f"written: {', '.join(sorted(seed.changed)) or 'no file'}; manifest.corrections = {revision}")
    print("next: Tools/Release/sync_seeds.py --write, the usual checks, and after the release Tools/Content/console_baseline.py --upload")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
