"""Put right the text of stored book pages from the scans of the printed books (9 December 2026).

    python Tools/Content/urdu_proofread/fix_page_text.py            report only
    python Tools/Content/urdu_proofread/fix_page_text.py --write    write book_pages.json and book_links.json

`page_text_fixes.json` lists, page by page, what the scans of the printed books show that the stored text
lacks or has wrong: headings the reading left out or put in the wrong place (the numbers of a ruku heading,
the heading that opens a commentary, the side headings of the Asrar-at-Tanzil Urdu commentary), lines and
paragraphs left out (the last lines of a leaf, the end of an ayah carried over to the next leaf), the
translation blocks of the editions the Silsila does not use that the earlier removal missed are NOT here
(they are in outside_translations.json), and words misread. Urdu follows the print; the words of an ayah
are the mushaf's own (`quran_ayahs.json`); other Arabic stays letter for letter as printed.

Each page lists its changes, applied in order:
- "words": an exact stretch of a block becomes another ("old" stands once on the page, inside one block);
- "insert": a new block of a given kind goes before a phrase (a block that starts with it, or the place in
  a block where the phrase starts: the block is split there, after a space), after the block that ends
  with a phrase, or at the start or the end of the page;
- "append": words go on at the end of the block that ends with a phrase, after "sep";
- "rewrite": a heading block becomes another heading (the numbers of a ruku heading, or its form);
- "move": a heading block of the page goes to before a phrase; with "join", the two prose blocks it stood
  between become one block again.
Where the verse links of a page change, "links" gives the page's whole list after the change.

Each page must stand as it was ("was", a digest of its text, layout letters and links) or as it becomes
("now"); a seed that holds some pages done and others not, or a page in neither state, is refused. After
the changes: the prose of each page, its headings set aside, is the prose it was with the word changes
made and the new words added, and nothing else; its headings are the ones it had with the rewritten and
new ones; every block is in NFC and free of signs no font shows; the layout letters agree with the blocks;
every link of the page is found by the search the apps use, no link stands in a new heading, a link that
was on the page is found where it was (not in a new block), and the letters of a new verse link stand in
its ayah. No other page or link changes. Run after add_missing_pages.py. The decisions, the scans they were
read from and the tool that writes this file are kept in `outputs/darul-urdu-recheck-2026-12-09/work/f3`.
"""

from __future__ import annotations

import hashlib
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
from add_missing_pages import frame, unwanted  # noqa: E402
from apply_proofread import seed_layout  # noqa: E402
from build_book_links import client_pieces  # noqa: E402

KINDS = "hpvaftc"
DOS = {"words": {"old", "new"}, "insert": {"kind", "text"}, "append": {"end", "text", "sep"},
       "rewrite": {"block", "text"}, "move": {"block", "before"}}
OPTIONAL = {"why", "before", "after", "at", "join"}
TARGET = re.compile(r"q:(\d+):(\d+)(?:-(\d+))?")


class Refused(Exception):
    """A change that cannot be made as written: nothing is written."""


def digest(text: str, layout: str | None, links: list[dict]) -> str:
    return hashlib.sha256(json.dumps([text, layout, links], ensure_ascii=False).encode("utf-8")).hexdigest()


def flat(text: str) -> str:
    return " ".join(text.split())


def clean_block(text: str, where: str) -> None:
    if not text.strip() or text != text.strip() or "\n\n" in text or any(line != line.strip() or not line for line in text.split("\n")):
        raise Refused(f"{where}: empty, or with a blank line or a space at an end of a line")
    if not unicodedata.is_normalized("NFC", text):
        raise Refused(f"{where}: not in the stored normal form (NFC)")
    if unwanted(text):
        raise Refused(f"{where}: carries {sorted(set(unwanted(text)))}")


def check_change(change: dict, where: str) -> None:
    """One change by itself, before any page is looked at."""
    do = change.get("do")
    if do not in DOS:
        raise Refused(f"{where}: unknown change {do!r}")
    if not DOS[do] <= set(change) or set(change) - DOS[do] - OPTIONAL - {"do"}:
        raise Refused(f"{where}: a {do} change has {sorted(change)}, it needs {sorted(DOS[do])}")
    if "why" not in change:
        raise Refused(f"{where}: no reason given (why)")
    for key in ("text", "new"):
        if key in change and change[key] != "":
            clean_block(change[key], f"{where} ({key})")
    if "kind" in change and (change["kind"] not in KINDS or len(change["kind"]) != 1):
        raise Refused(f"{where}: unknown kind {change['kind']!r}")
    for key in ("old", "before", "after", "end", "block"):
        if key in change and (not change[key] or "\n\n" in change[key] or change[key] != change[key].strip()):
            raise Refused(f"{where}: {key} is empty, crosses blocks or has a space at an end")
    if do == "insert" and sum(key in change for key in ("before", "after", "at")) != 1:
        raise Refused(f"{where}: an insert goes before a phrase, after one, or at the start or end")
    if do == "insert" and change.get("at") not in (None, "start", "end"):
        raise Refused(f"{where}: at is start or end")
    if do == "append" and change.get("sep") not in ("", " "):
        raise Refused(f"{where}: sep is a space or nothing")


class Page:
    """The blocks of one page while its changes are made; "new" marks the blocks a change put in."""

    def __init__(self, text: str, layout: str, where: str):
        self.blocks = text.split("\n\n")
        self.kinds = list(layout)
        self.new = [False] * len(self.blocks)
        self.where = where
        if len(self.kinds) != len(self.blocks):
            raise Refused(f"{where}: the layout letters do not fit the blocks")

    def text(self) -> str:
        return "\n\n".join(self.blocks)

    def layout(self) -> str:
        return "".join(self.kinds)

    def find(self, phrase: str, what: str) -> tuple[int, int]:
        """The block and the offset where a phrase stands, once on the page and inside one block."""
        hits = [(i, m.start()) for i, block in enumerate(self.blocks) for m in re.finditer(re.escape(phrase), block)]
        if len(hits) != 1:
            raise Refused(f"{self.where}: {what} «{phrase[:50]}» stands {len(hits)} times on the page, not once")
        if self.text().count(phrase) != 1:
            raise Refused(f"{self.where}: {what} «{phrase[:50]}» does not stand once on the page")
        return hits[0]

    def put(self, index: int, kind: str, text: str) -> None:
        self.blocks.insert(index, text)
        self.kinds.insert(index, kind)
        self.new.insert(index, True)

    def split_before(self, phrase: str, what: str) -> int:
        """The index a block put before the phrase gets: the block holding it is split where it starts."""
        index, offset = self.find(phrase, what)
        if self.new[index]:
            raise Refused(f"{self.where}: {what} «{phrase[:50]}» stands in a block a change put in")
        if offset == 0:
            return index
        block = self.blocks[index]
        if block[offset - 1] not in " \n":
            raise Refused(f"{self.where}: {what} «{phrase[:50]}» does not start after a space")
        left, right = block[:offset].rstrip(), block[offset:]
        self.blocks[index:index + 1] = [left, right]
        self.kinds[index:index + 1] = [self.kinds[index]] * 2
        self.new[index:index + 1] = [False, False]
        return index + 1

    def ending(self, phrase: str, what: str) -> int:
        index, offset = self.find(phrase, what)
        if offset + len(phrase) != len(self.blocks[index]):
            raise Refused(f"{self.where}: {what} «{phrase[:50]}» does not end its block")
        return index

    def whole(self, text: str, kind: str | None, what: str) -> int:
        hits = [i for i, block in enumerate(self.blocks) if block == text and not self.new[i]]
        if len(hits) != 1:
            raise Refused(f"{self.where}: {what} «{text[:50]}» is {len(hits)} blocks of the page, not one")
        if kind and self.kinds[hits[0]] != kind:
            raise Refused(f"{self.where}: {what} «{text[:50]}» is not a block of kind {kind}")
        return hits[0]

    def apply(self, change: dict) -> None:
        do = change["do"]
        if do == "words":
            index, offset = self.find(change["old"], "the words")
            if self.kinds[index] == "h":
                raise Refused(f"{self.where}: «{change['old'][:50]}» is in a heading; a heading is rewritten whole")
            block = self.blocks[index]
            self.blocks[index] = block[:offset] + change["new"] + block[offset + len(change["old"]):]
            if not self.blocks[index].strip() or self.blocks[index] != self.blocks[index].strip():
                raise Refused(f"{self.where}: the words leave a block empty or with a space at an end")
        elif do == "insert":
            if "before" in change:
                index = self.split_before(change["before"], "the place")
            elif "after" in change:
                index = self.ending(change["after"], "the place") + 1
            else:
                index = 0 if change["at"] == "start" else len(self.blocks)
            self.put(index, change["kind"], change["text"])
        elif do == "append":
            index = self.ending(change["end"], "the end")
            if self.new[index]:
                raise Refused(f"{self.where}: «{change['end'][:50]}» ends a block a change put in")
            self.blocks[index] += change["sep"] + change["text"]
        elif do == "rewrite":
            index = self.whole(change["block"], "h", "the heading")
            self.blocks[index] = change["text"]
            self.new[index] = True
        elif do == "move":
            index = self.whole(change["block"], "h", "the heading")
            del self.blocks[index], self.kinds[index], self.new[index]
            if change.get("join"):
                if not 0 < index < len(self.blocks) or self.kinds[index - 1] != "p" or self.kinds[index] != "p":
                    raise Refused(f"{self.where}: the heading did not stand between two prose blocks")
                self.blocks[index - 1:index + 1] = [self.blocks[index - 1] + " " + self.blocks[index]]
                self.kinds[index - 1:index + 1] = ["p"]
                self.new[index - 1:index + 1] = [False]
            self.put(self.split_before(change["before"], "the place"), "h", change["block"])


def apply_entry(text: str, layout: str, entry: dict) -> tuple[str, str, list[bool]]:
    page = Page(text, layout, f"{entry['book']} p{entry['page']}")
    for number, change in enumerate(entry["changes"], 1):
        check_change(change, f"{entry['book']} p{entry['page']} change {number}")
        page.apply(change)
    return page.text(), page.layout(), page.new


def check_result(entry: dict, old: tuple[str, str, list[dict]], new: tuple[str, str, list[dict]],
                 added: list[bool], ayat: dict[tuple[int, int], str]) -> None:
    """What must hold of a page after its changes, checked from the change list itself."""
    where = f"{entry['book']} p{entry['page']}"
    old_text, old_layout, old_links = old
    new_text, new_layout, new_links = new
    old_blocks, new_blocks = old_text.split("\n\n"), new_text.split("\n\n")
    if len(new_layout) != len(new_blocks):
        raise Refused(f"{where}: layout letters and blocks disagree")
    for number, block in enumerate(new_blocks, 1):
        if block not in old_blocks:
            clean_block(block, f"{where} block {number}")

    # The prose: the old prose with the word changes = the new prose without the new blocks and words.
    changes = entry["changes"]
    prose_old = flat(" ".join(b for b, k in zip(old_blocks, old_layout) if k != "h"))
    for change in changes:
        if change["do"] == "words":
            old, new = flat(change["old"]), flat(change["new"])
            if prose_old.count(old) != 1:
                raise Refused(f"{where}: «{old[:50]}» is not once in the prose of the page")
            prose_old = prose_old.replace(old, new)
    remaining = [(b, k) for b, k in zip(new_blocks, new_layout) if k != "h"]
    for change in changes:
        if change["do"] == "insert" and change["kind"] != "h":
            spot = [i for i, (b, k) in enumerate(remaining) if b == change["text"] and k == change["kind"]]
            if not spot:
                raise Refused(f"{where}: the new block «{change['text'][:50]}» is not on the page")
            del remaining[spot[0]]
    prose_new = flat(" ".join(b for b, _ in remaining))
    for change in changes:
        if change["do"] == "append":
            tail = flat(change["text"])
            if prose_new.count(tail) != 1:
                raise Refused(f"{where}: the added words «{tail[:50]}» are not once in the prose")
            prose_new = flat(prose_new.replace(tail, "", 1))
    if prose_new != prose_old:
        raise Refused(f"{where}: the prose of the page would change beyond the listed words")

    # The headings: the old ones, rewritten, with the new ones; each new one stands where it was put.
    want = Counter(b for b, k in zip(old_blocks, old_layout) if k == "h")
    for change in changes:
        if change["do"] == "rewrite":
            want[change["block"]] -= 1
            want[change["text"]] += 1
        elif change["do"] == "insert" and change["kind"] == "h":
            want[change["text"]] += 1
    have = Counter(b for b, k in zip(new_blocks, new_layout) if k == "h")
    if +want != have:
        raise Refused(f"{where}: the headings of the page are not the ones it had with the listed changes")
    starts = {}
    for change in changes:
        if change["do"] in ("insert", "move") and "before" in change:
            starts[change["text"] if change["do"] == "insert" else change["block"]] = change["before"]
    for index, block in enumerate(new_blocks):
        if added[index] and block in starts:
            following = next((b for b, a in zip(new_blocks[index + 1:], added[index + 1:]) if not a), None)
            if following is None or not following.startswith(starts[block]):
                raise Refused(f"{where}: «{block[:50]}» does not stand before «{starts[block][:50]}»")

    # The links: each is found (one the search did not find before the change is left as it was); none in a new
    # heading; one that was on the page is not found in a new block; a new one is well formed and stands in its ayah.
    pieces = client_pieces(new_text, new_links)
    found = {index for _, _, index in pieces}
    kept = {(link["m"], link["t"]) for link in old_links}
    unfound_before = {(old_links[i]["m"], old_links[i]["t"]) for i in range(len(old_links))} - {
        (old_links[i]["m"], old_links[i]["t"]) for _, _, i in client_pieces(old_text, old_links)}
    for index, link in enumerate(new_links):
        if (link["m"], link["t"]) not in kept and (list(link) != ["m", "t"] or not link["m"]
                                                   or not unicodedata.is_normalized("NFC", link["m"]) or unwanted(link["m"])):
            raise Refused(f"{where}: a new link is not well formed («{link['m'][:40]}»)")
        if index not in found and (link["m"], link["t"]) not in unfound_before:
            raise Refused(f"{where}: «{link['m'][:60]}» is not found on the page as the apps search it")
    bounds, start = [], 0
    for block in new_blocks:
        bounds.append((start, start + len(block)))
        start += len(block) + 2
    for start, end, index in pieces:
        block = next(i for i, (a, b) in enumerate(bounds) if a <= start < b + 1)
        link = new_links[index]
        if new_layout[block] == "h" and added[block]:
            raise Refused(f"{where}: «{link['m'][:50]}» is found in a new heading")
        if (link["m"], link["t"]) in kept and added[block]:
            raise Refused(f"{where}: «{link['m'][:50]}», a link of the page, is now found in a new block")
        if (link["m"], link["t"]) not in kept:
            target = TARGET.fullmatch(link["t"])
            if not target:
                raise Refused(f"{where}: the new link «{link['m'][:40]}» does not name an ayah ({link['t']})")
            surah, first, last = int(target.group(1)), int(target.group(2)), int(target.group(3) or target.group(2))
            if last < first or any((surah, ayah) not in ayat for ayah in range(first, last + 1)):
                raise Refused(f"{where}: «{link['m'][:40]}» names an ayah that does not exist ({link['t']})")
            if frame(link["m"]) not in frame(" ".join(ayat[(surah, ayah)] for ayah in range(first, last + 1))):
                raise Refused(f"{where}: the letters of «{link['m'][:40]}» do not stand in its ayah ({link['t']})")


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    data = json.loads((HERE / "page_text_fixes.json").read_text(encoding="utf-8"))
    pages, pages_layout = seed_layout((SEED / "book_pages.json").read_bytes())
    links, links_layout = seed_layout((SEED / "book_links.json").read_bytes())
    books = links["books"]
    ayat = {(row["surahNumber"], row["ayahNumber"]): row["textArabic"]
            for row in json.loads((SEED / "quran_ayahs.json").read_text(encoding="utf-8"))}
    order = [(row["bookID"], row["page"]) for row in pages]
    if order != sorted(order) or len(set(order)) != len(order):
        raise SystemExit("book_pages.json is not in order of book and page, or holds a page twice; nothing written")
    rows = dict(zip(order, pages))

    seen, states, wrong, results = set(), Counter(), [], []
    try:
        for entry in data["pages"]:
            key, where = (entry["book"], entry["page"]), f"{entry['book']} p{entry['page']}"
            if key in seen:
                raise Refused(f"{where}: listed twice")
            seen.add(key)
            row = rows.get(key)
            if row is None or not row["text"] or not row.get("layout"):
                raise Refused(f"{where}: no page with text and layout letters at this number")
            page_links = books.get(entry["book"], {}).get(str(entry["page"]), [])
            state = digest(row["text"], row["layout"], page_links)
            if state == entry["now"]:
                states["done"] += 1
                continue
            if state != entry["was"]:
                states["wrong"] += 1
                wrong.append(f"{where}: the page stands neither as it was nor as it becomes")
                continue
            states["to do"] += 1
            text, layout, added = apply_entry(row["text"], row["layout"], entry)
            new_links = entry.get("links", page_links)
            check_result(entry, (row["text"], row["layout"], page_links), (text, layout, new_links), added, ayat)
            if digest(text, layout, new_links) != entry["now"]:
                raise Refused(f"{where}: the changes give another page than the one listed as its result")
            results.append((key, text, layout, new_links, "links" in entry))
    except Refused as fault:
        raise SystemExit(f"{fault}; nothing written")
    for line in wrong:
        print("  not as expected:", line)
    if wrong or (states["to do"] and states["done"]):
        raise SystemExit(f"{dict(states)}: the seed holds some of this and not the rest, or something else; nothing written")
    if not states["to do"]:
        print(f"all {states['done']} pages are already put right")
        return 0

    before = {key: dict(row) for key, row in rows.items()}
    before_links = json.dumps(books, ensure_ascii=False, sort_keys=True)
    kinds = Counter(change["do"] for entry in data["pages"] for change in entry["changes"])
    link_pages = 0
    for key, text, layout, new_links, has_links in results:
        row = rows[key]
        row["text"], row["layout"], row["blocks"] = text, layout, text.count("\n\n") + 1
        if has_links:
            link_pages += 1
            by_page = books.setdefault(key[0], {})
            by_page[str(key[1])] = [dict(link) for link in new_links]
            books[key[0]] = {page: by_page[page] for page in sorted(by_page, key=int)}
    links["books"] = {book: books[book] for book in sorted(books)}
    touched = {key for key, *_ in results}
    for key, row in rows.items():
        if key not in touched and row != before[key]:
            raise SystemExit(f"{key[0]} p{key[1]}: a page not listed would change; nothing written")
    untouched_before = json.loads(before_links)
    for book, by_page in links["books"].items():
        for page, entries in by_page.items():
            if (book, int(page)) not in touched and entries != untouched_before.get(book, {}).get(page):
                raise SystemExit(f"{book} p{page}: links of a page not listed would change; nothing written")
    print(f"pages put right: {len(results)} | changes: {dict(kinds)} | pages whose links change: {link_pages}")
    if "--write" in sys.argv:
        (SEED / "book_pages.json").write_text(pages_layout.render(pages), encoding="utf-8", newline="")
        (SEED / "book_links.json").write_text(links_layout.render(links), encoding="utf-8", newline="")
        print(f"wrote book_pages.json and book_links.json in {SEED}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
