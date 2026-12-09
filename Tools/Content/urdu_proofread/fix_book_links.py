"""Put right the verse links that opened another ayah than the one the page quotes (9 December 2026).

    python Tools/Content/urdu_proofread/fix_book_links.py            report only
    python Tools/Content/urdu_proofread/fix_book_links.py --write    write book_links.json
    python Tools/Content/urdu_proofread/fix_book_links.py --record range_link_splits.json [--write]

`--record` names another list of the same shape. `range_link_splits.json` cuts a link over a range of
ayat into one link per ayah wherever every cut could be checked against the mushaf (built by
`outputs/darul-urdu-recheck-2026-12-09/work/build_range_splits.py`); it runs after fix_page_text.py,
whose pins hold each page's links as that step found them.

A page's words open an ayah when tapped (`book_links.json`). Where the same words stand in more than one
ayah, the link had been given the first place found, and the mushaf's own spelling hid some places
altogether: it writes 'ذٰ لِكَ' in two pieces and 'بَعْدَمَا' in one, and a quotation that begins after a
joined 'وَ' was not found at all. So a volume quoting its own ayah could open its twin in another surah.

`book_link_fixes.json` lists every link that was read again on its page and found wrong, with the target it
had ("was"), the ayah it opens now ("now") and why. A row with "parts" replaces one link by several (the
same words for two ayat on one page, each with the number printed after it; or a link that ran a word too
far). A row with neither removes the link: the words are not an ayah (the shahada, a hadith, a sermon).

Nothing here touches a page's text. A row is applied only where the link stands on its page exactly as it
was read ("was"); if one does not, nothing is written. Run after remove_outside_translations.py, so that a
rebuild from the register keeps the corrections. The list itself was gathered with the tools kept in
`outputs/darul-urdu-recheck-2026-12-09/work` (links_propose2.py, build_link_fixes.py).
"""

from __future__ import annotations

import json
import sys
from collections import Counter
from pathlib import Path

HERE = Path(__file__).resolve().parent
SEED = HERE.parents[2] / "DarulIrfanApp" / "Resources" / "SeedData"
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parents[1] / "Library" / "book_links"))
from apply_proofread import seed_layout  # noqa: E402
from build_book_links import client_pieces  # noqa: E402


def state(entries: list[dict], fix: dict) -> str:
    """'to do', 'done' or what is wrong with the link as it stands."""
    mine = [entry for entry in entries if entry["m"] == fix["m"]]
    parts = fix.get("parts") or []
    if len(mine) == 1 and mine[0]["t"] == fix["was"]:
        return "to do"
    if fix.get("now"):
        if len(mine) == 1 and mine[0]["t"] == fix["now"]:
            return "done"
    elif not mine and all(any(entry == part for entry in entries) for part in parts):
        return "done"
    return f"{len(mine)} link(s) with these words, target {[entry['t'] for entry in mine]}"


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    record = sys.argv[sys.argv.index("--record") + 1] if "--record" in sys.argv else "book_link_fixes.json"
    print("record:", record)
    fixes = json.loads((HERE / record).read_text(encoding="utf-8"))["fixes"]
    links, layout = seed_layout((SEED / "book_links.json").read_bytes())
    text = {(row["bookID"], row["page"]): row["text"] for row in json.loads((SEED / "book_pages.json").read_text(encoding="utf-8"))}
    books = links["books"]

    states = Counter()
    wrong = []
    for fix in fixes:
        entries = books.get(fix["book"], {}).get(str(fix["page"]), [])
        found = state(entries, fix)
        states[found if found in ("to do", "done") else "wrong"] += 1
        if found not in ("to do", "done"):
            wrong.append(f"{fix['book']} p{fix['page']} «{fix['m'][:60]}»: {found}")
    for line in wrong[:20]:
        print("  not as it was read:", line)
    if wrong or (states["to do"] and states["done"]):
        raise SystemExit(f"{dict(states)}: the links are not as they were read (or only partly corrected); nothing written")
    if not states["to do"]:
        print(f"all {states['done']} corrections are already in book_links.json")
        return 0

    before = {}
    for fix in fixes:
        key = (fix["book"], str(fix["page"]))
        if key not in before:
            before[key] = [dict(entry) for entry in books[key[0]][key[1]]]
    done = Counter()
    for fix in fixes:
        entries = books[fix["book"]][str(fix["page"])]
        at = next(i for i, entry in enumerate(entries) if entry["m"] == fix["m"])
        if fix.get("now"):
            entries[at]["t"] = fix["now"]
            done["another ayah"] += 1
        elif fix.get("parts"):
            entries[at:at + 1] = [dict(part) for part in fix["parts"]]
            done["replaced by parts"] += 1
        else:
            del entries[at]
            done["removed"] += 1

    # What the apps would now make tappable on each page that changed, against what they did before.
    exposed = 0
    for (book, page), old in before.items():
        new = books[book][page]
        page_text = text[(book, int(page))]
        was = {(a, b): old[i] for a, b, i in client_pieces(page_text, old)}
        now = {(a, b): new[i] for a, b, i in client_pieces(page_text, new)}
        mine = [fix for fix in fixes if (fix["book"], str(fix["page"])) == (book, page)]
        changed = {fix["m"]: fix for fix in mine}
        for entry in new:
            if not any(piece is entry for piece in now.values()):
                raise SystemExit(f"{book} p{page}: «{entry['m'][:60]}» would no longer be found on the page; nothing written")
        for span, entry in was.items():
            fix = changed.get(entry["m"])
            if fix is None:
                if now.get(span) != entry:
                    raise SystemExit(f"{book} p{page}: «{entry['m'][:60]}» would lose a place it had; nothing written")
            elif fix.get("now"):
                if span not in now or now[span]["m"] != entry["m"] or now[span]["t"] != fix["now"]:
                    raise SystemExit(f"{book} p{page}: «{entry['m'][:60]}» is not where it was; nothing written")
            elif fix.get("parts"):
                cover = [(s, piece) for s, piece in now.items() if s[0] == span[0] and any(piece == part for part in fix["parts"])]
                if len(cover) != 1:
                    raise SystemExit(f"{book} p{page}: a part of «{entry['m'][:60]}» does not stand where the link stood; nothing written")
        for span, entry in now.items():
            if span not in was and entry["m"] not in changed and not any(entry == part for fix in mine for part in fix.get("parts") or []):
                exposed += 1
                print(f"  {book} p{page}: «{entry['m']}» ({entry['t']}) now also reaches words a removed link held")
    for book in [b for b in books]:
        for page in [p for p in books[book] if not books[book][p]]:
            del books[book][page]
        if not books[book]:
            del books[book]

    total = sum(len(entries) for pages in books.values() for entries in pages.values())
    print(dict(done), "| pages:", len(before), "| links in the file now:", total,
          "| other links that now reach words a removed link held:", exposed)
    if "--write" in sys.argv:
        (SEED / "book_links.json").write_text(layout.render(links), encoding="utf-8", newline="")
        print(f"wrote book_links.json in {SEED}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
