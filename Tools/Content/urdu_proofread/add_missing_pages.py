"""Add the pages that stood in the printed books but had no record in the text (9 December 2026).

    python Tools/Content/urdu_proofread/add_missing_pages.py            report only
    python Tools/Content/urdu_proofread/add_missing_pages.py --write    write book_pages.json, book_pages_index.json, book_links.json

Twenty-one page numbers inside nine books had no record at all: the text went from one page to the page
after next, and the reader showed "This page has no text." where the printed book has a page of prose, a
page of the list of contents or the basmala. `added_pages.json` holds them:

- "pages": a leaf read from the print, block by block, with the verse links of its words. Urdu follows the
  print; the words of an ayah are the mushaf's own (`quran_ayahs.json`) except where the book prints its
  quotations without marks, which stay as printed; other Arabic is letter for letter as printed.
- "withoutText": a leaf with no printed words (a handwritten letter, photographs, a drawing). It gets a
  record without text, the same record the other such leaves have, so that every page of a book is
  accounted for. The readers show such a page as they did before.
- "layout": one layout letter of a page already stored, settled by a leaf added here (its "was" must be
  the page's layout as it stands).

Nothing here changes the text of a page that exists. A page is added only where its number has no record;
where every page is already in, the step says so and writes nothing, and a seed that holds some of them
but not all, or another text at one of the numbers, is refused. Each block and each link's words must be
in the normal form the read pages are stored in (NFC) and free of signs no font shows; every link must be
found on its page by the search the apps use, must name an ayah that exists, and its letters must stand
in that ayah.

`book_pages_index.json` (how many records each book has) is brought in step with the pages. Run after
fix_book_links.py. The readings themselves, the scans they were read from and the tools are kept in
`outputs/darul-urdu-recheck-2026-12-09/work/added`.
"""

from __future__ import annotations

import json
import re
import sys
import unicodedata
from collections import Counter
from pathlib import Path

HERE = Path(__file__).resolve().parent
SEED = HERE.parents[2] / "DarulIrfanApp" / "Resources" / "SeedData"
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parents[1] / "Library" / "book_links"))
from apply_proofread import seed_layout  # noqa: E402
from build_book_links import client_pieces, skel  # noqa: E402

KINDS = "hpvaftc"
ROW_KEYS = ["bookID", "page", "text", "blocks", "unresolvedBlocks", "reviewState", "validator", "layout"]
TARGET = re.compile(r"q:(\d+):(\d+)(?:-(\d+))?")


def unwanted(text: str) -> list[str]:
    """Code points a stored page must not carry: private-use signs, zero-width and wide spaces, controls."""
    found = []
    for ch in text:
        o = ord(ch)
        if (0xE000 <= o <= 0xF8FF or 0x2000 <= o <= 0x200F or 0x2028 <= o <= 0x202F or 0x2060 <= o <= 0x206F
                or o in (0x00A0, 0x00AD, 0x3000, 0xFEFF, 0xFFFD) or (o < 0x20 and ch != "\n") or 0x7F <= o < 0xA0):
            found.append(f"U+{o:04X}")
    return found


def frame(text: str) -> str:
    """Letters only, one form for each letter, and the closed ta as ta: the Urdu books print 'امت' for 'امة'."""
    return skel(text.replace(chr(0x629), chr(0x62A)).replace(chr(0x6C3), chr(0x62A)))


def page_row(item: dict) -> dict:
    blocks = [block["text"] for block in item["blocks"]]
    return {"bookID": item["book"], "page": item["page"], "text": "\n\n".join(blocks), "blocks": len(blocks),
            "unresolvedBlocks": 0, "reviewState": "final", "validator": "",
            "layout": "".join(block["kind"] for block in item["blocks"])}


def empty_row(item: dict) -> dict:
    return {"bookID": item["book"], "page": item["page"], "text": "", "blocks": 0,
            "unresolvedBlocks": 0, "reviewState": "final", "validator": ""}


def check_data(data: dict, last_page: dict[str, int], ayat: dict[tuple[int, int], str]) -> None:
    """The data file by itself: anything wrong with it stops the step before the seed is looked at."""
    seen = set()
    for item in data["pages"] + data["withoutText"]:
        where = f"{item['book']} p{item['page']}"
        if item["book"] not in last_page:
            raise SystemExit(f"{where}: no such book in book_pages.json; nothing written")
        if not 1 <= item["page"] < last_page[item["book"]]:
            raise SystemExit(f"{where}: not a page inside the book (its last is {last_page[item['book']]}); nothing written")
        if (item["book"], item["page"]) in seen:
            raise SystemExit(f"{where}: listed twice; nothing written")
        seen.add((item["book"], item["page"]))
    for item in data["pages"]:
        where = f"{item['book']} p{item['page']}"
        if not item["blocks"]:
            raise SystemExit(f"{where}: no blocks; a leaf without printed words belongs in withoutText; nothing written")
        for number, block in enumerate(item["blocks"], 1):
            text = block["text"]
            if block["kind"] not in KINDS or len(block["kind"]) != 1:
                raise SystemExit(f"{where} block {number}: unknown kind {block['kind']!r}; nothing written")
            if not text.strip() or text != text.strip() or "\n\n" in text or any(line != line.strip() or not line for line in text.split("\n")):
                raise SystemExit(f"{where} block {number}: empty, or with a blank line or a space at an end of a line; nothing written")
            if not unicodedata.is_normalized("NFC", text):
                raise SystemExit(f"{where} block {number}: not in the stored normal form (NFC); nothing written")
            if unwanted(text):
                raise SystemExit(f"{where} block {number}: carries {sorted(set(unwanted(text)))}; nothing written")
        row = page_row(item)
        if len(row["layout"]) != row["text"].count("\n\n") + 1:
            raise SystemExit(f"{where}: the layout letters do not match the blocks; nothing written")
        for link in item["links"]:
            words = link["m"]
            if list(link) != ["m", "t"] or not words or not unicodedata.is_normalized("NFC", words) or unwanted(words):
                raise SystemExit(f"{where}: a link is not well formed («{words[:40]}»); nothing written")
            target = TARGET.fullmatch(link["t"])
            if not target:
                raise SystemExit(f"{where}: «{words[:40]}» has a target that is not an ayah ({link['t']}); nothing written")
            surah, first, last = int(target.group(1)), int(target.group(2)), int(target.group(3) or target.group(2))
            if last < first or any((surah, ayah) not in ayat for ayah in range(first, last + 1)):
                raise SystemExit(f"{where}: «{words[:40]}» names an ayah that does not exist ({link['t']}); nothing written")
            if not frame(words) or frame(words) not in frame(" ".join(ayat[(surah, ayah)] for ayah in range(first, last + 1))):
                raise SystemExit(f"{where}: the letters of «{words[:40]}» do not stand in the ayah it opens ({link['t']}); nothing written")
        found = {index for _, _, index in client_pieces(row["text"], item["links"])}
        for index, link in enumerate(item["links"]):
            if index not in found:
                raise SystemExit(f"{where}: «{link['m'][:60]}» is not found on the page as the apps search it; nothing written")
    for item in data["layout"]:
        if len(item["was"]) != len(item["now"]) or set(item["now"]) - set(KINDS):
            raise SystemExit(f"{item['book']} p{item['page']}: the layout letters are not a like-for-like change; nothing written")


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    data = json.loads((HERE / "added_pages.json").read_text(encoding="utf-8"))
    pages, pages_layout = seed_layout((SEED / "book_pages.json").read_bytes())
    index, index_layout = seed_layout((SEED / "book_pages_index.json").read_bytes())
    links, links_layout = seed_layout((SEED / "book_links.json").read_bytes())
    books = links["books"]
    ayat = {(row["surahNumber"], row["ayahNumber"]): row["textArabic"]
            for row in json.loads((SEED / "quran_ayahs.json").read_text(encoding="utf-8"))}

    order = [(row["bookID"], row["page"]) for row in pages]
    if order != sorted(order) or len(set(order)) != len(order):
        raise SystemExit("book_pages.json is not in order of book and page, or holds a page twice; nothing written")
    rows = {key: row for key, row in zip(order, pages)}
    last_page: dict[str, int] = {}
    for book, page in order:
        last_page[book] = max(last_page.get(book, 0), page)
    check_data(data, last_page, ayat)

    # Where each item stands: to do, done, or something else stands at its number.
    states, wrong = Counter(), []
    for item in data["pages"]:
        key, want = (item["book"], item["page"]), page_row(item)
        have, have_links = rows.get(key), books.get(item["book"], {}).get(str(item["page"]))
        if have is None and have_links is None:
            states["to do"] += 1
        elif have == want and list(have) == ROW_KEYS and (have_links or []) == item["links"]:
            states["done"] += 1
        else:
            states["wrong"] += 1
            wrong.append(f"{key[0]} p{key[1]}: the seed holds another text or other links at this number")
    for item in data["withoutText"]:
        key = (item["book"], item["page"])
        have = rows.get(key)
        if have is None:
            states["to do"] += 1
        elif have == empty_row(item) and str(item["page"]) not in books.get(item["book"], {}):
            states["done"] += 1
        else:
            states["wrong"] += 1
            wrong.append(f"{key[0]} p{key[1]}: the seed holds a record with text or links at this number")
    for item in data["layout"]:
        have = rows.get((item["book"], item["page"]), {}).get("layout")
        found = "to do" if have == item["was"] else "done" if have == item["now"] else "wrong"
        states[found] += 1
        if found == "wrong":
            wrong.append(f"{item['book']} p{item['page']}: its layout is {have}, not the one read")
    for line in wrong:
        print("  not as expected:", line)
    if wrong or (states["to do"] and states["done"]):
        raise SystemExit(f"{dict(states)}: the seed holds some of this and not the rest, or something else; nothing written")

    counted = Counter(book for book, _ in order)
    index_now = [(entry["bookID"], entry["pages"]) for entry in index]
    if not states["to do"]:
        if index_now != sorted(counted.items()):
            raise SystemExit("book_pages_index.json does not agree with book_pages.json; nothing written")
        print(f"all {states['done']} items are already in the seed ({len(pages)} records, "
              f"{sum(len(entries) for by_page in books.values() for entries in by_page.values())} links)")
        return 0

    before_text = {key: row["text"] for key, row in rows.items()}
    added_links = 0
    for item in data["pages"]:
        rows[(item["book"], item["page"])] = page_row(item)
        if item["links"]:
            by_page = books.setdefault(item["book"], {})
            by_page[str(item["page"])] = [dict(link) for link in item["links"]]
            books[item["book"]] = {page: by_page[page] for page in sorted(by_page, key=int)}
            added_links += len(item["links"])
    for item in data["withoutText"]:
        rows[(item["book"], item["page"])] = empty_row(item)
    for item in data["layout"]:
        rows[(item["book"], item["page"])]["layout"] = item["now"]
    links["books"] = {book: books[book] for book in sorted(books)}
    new_pages = [rows[key] for key in sorted(rows)]

    # What must hold of the result.
    for key, text in before_text.items():
        if rows[key]["text"] != text:
            raise SystemExit(f"{key[0]} p{key[1]}: the text of a stored page would change; nothing written")
    for row in new_pages:
        if "layout" in row and len(row["layout"]) != row["text"].count("\n\n") + 1 and (row["bookID"], row["page"]) not in before_text:
            raise SystemExit(f"{row['bookID']} p{row['page']}: layout and blocks disagree; nothing written")
    for item in data["layout"]:
        row = rows[(item["book"], item["page"])]
        if len(row["layout"]) != row["text"].count("\n\n") + 1:
            raise SystemExit(f"{item['book']} p{item['page']}: layout and blocks disagree; nothing written")
    # The index is either in step with the pages as they stood, or (where the pages were built again from
    # the start and the index was left as it was) already with what they become.
    counted_new = Counter(row["bookID"] for row in new_pages)
    if index_now not in (sorted(counted.items()), sorted(counted_new.items())):
        raise SystemExit("book_pages_index.json agrees neither with book_pages.json as it stands nor with what it becomes; nothing written")
    counted = counted_new
    grown = []
    for entry in index:
        if entry["pages"] != counted[entry["bookID"]]:
            grown.append(f"{entry['bookID']} {entry['pages']} -> {counted[entry['bookID']]}")
            entry["pages"] = counted[entry["bookID"]]
    complete = [book for book in sorted({item["book"] for item in data["pages"] + data["withoutText"]})
                if counted[book] == last_page[book]]

    total_links = sum(len(entries) for by_page in links["books"].values() for entries in by_page.values())
    print(f"pages with text added: {len(data['pages'])} | records without text added: {len(data['withoutText'])} | "
          f"layout letters: {len(data['layout'])} | links added: {added_links}")
    print(f"records: {len(pages)} -> {len(new_pages)} | links: {total_links - added_links} -> {total_links}")
    print("books whose count grew:", "; ".join(grown) or "none (the index already had them)")
    print(f"books that now have a record for every page from 1 to their last: {len(complete)} of "
          f"{len({item['book'] for item in data['pages'] + data['withoutText']})}")
    if "--write" in sys.argv:
        (SEED / "book_pages.json").write_text(pages_layout.render(new_pages), encoding="utf-8", newline="")
        (SEED / "book_pages_index.json").write_text(index_layout.render(index), encoding="utf-8", newline="")
        (SEED / "book_links.json").write_text(links_layout.render(links), encoding="utf-8", newline="")
        print(f"wrote book_pages.json, book_pages_index.json and book_links.json in {SEED}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
