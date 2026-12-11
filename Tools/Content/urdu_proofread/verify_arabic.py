"""Check, by a different road, that a proofreading build left the Arabic alone.

`apply_proofread.py` refuses any change to the Qur'an's Arabic. This does not
reuse its rules. It compares the seed in the working tree with the seed at
HEAD (or a commit given as the first argument) and insists that, in every row
whose text changed:

  * no fully vowelled word (three or more harakat: Arabic) has gone, other
    than the approved slips recorded in `arabic_typos.json`, and the words of
    ayat that `page_text_fixes.json` replaces, on their own page; every vowelled
    word that changed at all is listed, to be read;
  * every vowelled word those two put into an ayah is a word of the mushaf;
  * a page still has one layout letter per blank-line-separated part;
  * nothing but the text, the layout and the count of parts changed.

It also insists that `quran_ayahs.json` and `quran_translations.json` are
byte for byte what they were, but for the Asrar English ayat that
`asrar_english_fixes.json` lists (content 69), each changed from its "old"
text to its "new" one and nothing else.

The Arabic of `owner_arabic_fixes.json` (content 70, approved by the owner
place by place; content 71, on the owner's word to validate and correct;
content 73, spaces taken out of words of quoted Arabic; content 74, words of
a quoted ayah run together given their space) may
change there only: on a listed page the words its old text had may go, every
listed place must read as listed, and `library_items.json` may differ from the
commit only in the listed places of its articles.

    python Tools/Content/urdu_proofread/verify_arabic.py [commit]
"""

from __future__ import annotations

import hashlib
import json
import subprocess
import sys
import unicodedata
from collections import Counter
from pathlib import Path

IOS = Path(__file__).resolve().parents[3]
SEED = IOS / "DarulIrfanApp" / "Resources" / "SeedData"
_WORDS = Path(__file__).with_name("outside_translation_words.json")
OUTSIDE_TRANSLATION_WORDS = {(entry["book"], entry["page"]): set(entry["words"])
                             for entry in json.loads(_WORDS.read_text(encoding="utf-8"))} if _WORDS.exists() else {}
HARAKAT = set("ًٌٍَُِّْٰٖٗ")
BREAKS = set(" \t\n\r()[]{}«»\"'“”‘’،۔؟!:؛.,|/-–—﴿﴾*0123456789۰۱۲۳۴۵۶۷۸۹٠١٢٣٤٥٦٧٨٩\u06dd\u06de\u0600\u200b\u200f")


def vowelled(text: str) -> list[str]:
    words, word = [], []
    for ch in text + " ":
        if ch in BREAKS:
            if sum(c in HARAKAT for c in word) >= 2:
                words.append("".join(word))
            word = []
        else:
            word.append(ch)
    return words


def bare(word: str) -> str:
    """A word as the mushaf has it: without the stops around it, hidden marks or a pause sign at its end."""
    return "".join(ch for ch in word.strip("۔،؟!:؛()«»\"'○“”‘’.") if ord(ch) not in (0x200B, 0x200C, 0x200F, 0xFEFF)
                   and not 0xE000 <= ord(ch) <= 0xF8FF).rstrip("ؕۖۗۘۙۚۛۜ")


def at(commit: str, name: str) -> bytes:
    return subprocess.run(["git", "-C", str(IOS), "show", f"{commit}:DarulIrfanApp/Resources/SeedData/{name}"],
                          capture_output=True, check=True).stdout


def added_pages() -> dict[tuple[str, int], str]:
    """The pages add_missing_pages.py puts in, with the text each must have ("" for a leaf without printed words)."""
    record = Path(__file__).with_name("added_pages.json")
    if not record.exists():
        return {}
    data = json.loads(record.read_text(encoding="utf-8"))
    pages = {(item["book"], item["page"]): "\n\n".join(block["text"] for block in item["blocks"]) for item in data["pages"]}
    pages.update({(item["book"], item["page"]): "" for item in data["withoutText"]})
    return pages


def owner_changes() -> list[dict]:
    """The places of Arabic fix_owner_arabic.py changes (content 70, 71, 73 and 74)."""
    record = Path(__file__).with_name("owner_arabic_fixes.json")
    return json.loads(record.read_text(encoding="utf-8"))["changes"] if record.exists() else []


def library_owner_only(before: bytes, now: bytes, changes: list[dict]) -> list[str]:
    """library_items.json may differ from the commit only in the article places owner_arabic_fixes.json lists,
    each from its old text to its new one; every other item, field and byte stays. Every listed place must read
    as listed. The problems found, [] for none."""
    old_items, new_items = json.loads(before), json.loads(now)
    if [item.get("id") for item in old_items] != [item.get("id") for item in new_items]:
        return ["the items are not the same ones, in the same order"]
    listed: dict[tuple[str, str], list[dict]] = {}
    for change in changes:
        if change["file"] == "library_items.json":
            listed.setdefault((change["id"], change["field"]), []).append(change)
    wrong: list[str] = []
    for a, b in zip(old_items, new_items):
        for field in sorted(set(a) | set(b)):
            if a.get(field) == b.get(field):
                continue
            mine = listed.get((a["id"], field))
            if not mine or not isinstance(a.get(field), str) or not isinstance(b.get(field), str):
                wrong.append(f"{a['id']} {field}: changed, and owner_arabic_fixes.json does not list it")
                continue
            text = a[field]
            for change in mine:
                if text.count(change["old"]) != change["count"]:
                    wrong.append(f"{a['id']} {field}: {change['old']!r} did not stand {change['count']} times before")
                text = text.replace(change["old"], change["new"])
            if text != b[field]:
                wrong.append(f"{a['id']} {field}: changed otherwise than owner_arabic_fixes.json says")
    shown = {item.get("id"): item for item in new_items}
    for (ident, field), mine in listed.items():
        value = shown.get(ident, {}).get(field)
        for change in mine:
            if not isinstance(value, str) or change["old"] in value or value.count(change["new"]) < change["count"]:
                wrong.append(f"{ident} {field}: listed, but does not read as owner_arabic_fixes.json says")
    if json.dumps(new_items, ensure_ascii=False, separators=(",", ":")).encode("utf-8") != now:
        wrong.append("not written the way the seed is written")
    return wrong


def english_fixes_only(before: bytes, now: bytes) -> list[str] | None:
    """quran_translations.json may change in one way only: the Asrar English ayat that asrar_english_fixes.json
    lists (fix_asrar_english.py), each from its "old" text to its "new" one. Every other row, every other field
    and the way the file is written stay; no Arabic letter is in either text. None where no such list stands
    beside this tool (then any change is a problem); else the problems found, [] for none."""
    record = Path(__file__).with_name("asrar_english_fixes.json")
    if not record.exists():
        return None
    listed = {(fix["surah"], fix["ayah"]): fix for fix in json.loads(record.read_text(encoding="utf-8"))["ayat"]}
    old_rows, new_rows = json.loads(before), json.loads(now)
    wrong: list[str] = []
    if len(old_rows) != len(new_rows):
        return [f"{len(old_rows)} rows before, {len(new_rows)} now"]
    changed = 0
    for a, b in zip(old_rows, new_rows):
        if a == b:
            continue
        ref = f"{a.get('editionID')} {a.get('surahNumber')}:{a.get('ayahNumber')}"
        fix = listed.get((a.get("surahNumber"), a.get("ayahNumber")))
        if (a.get("editionID") != "asrar-at-tanzil-en" or set(a) != set(b)
                or any(a[field] != b[field] for field in a if field != "text")):
            wrong.append(f"{ref}: more than the Asrar English text changed")
        elif fix is None or a["text"] != fix["old"] or b["text"] != fix["new"]:
            wrong.append(f"{ref}: changed otherwise than asrar_english_fixes.json says")
        elif any("؀" <= ch <= "ۿ" or "ﭐ" <= ch <= "﻿" for ch in a["text"] + b["text"]):
            wrong.append(f"{ref}: Arabic letters in the English text")
        changed += 1
    shown = {(row.get("surahNumber"), row.get("ayahNumber")): row.get("text") for row in new_rows
             if row.get("editionID") == "asrar-at-tanzil-en"}
    for (surah, ayah), fix in listed.items():
        if shown.get((surah, ayah)) != fix["new"]:
            wrong.append(f"asrar-at-tanzil-en {surah}:{ayah}: listed, but not as asrar_english_fixes.json says")
    if json.dumps(new_rows, ensure_ascii=False, indent=1).encode("utf-8") != now:
        wrong.append("not written the way the seed is written")
    if not wrong:
        print(f"quran_translations.json: {changed} Asrar English ayat changed, each as asrar_english_fixes.json says; nothing else")
    return wrong


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    commit = sys.argv[1] if len(sys.argv) > 1 else "HEAD"
    problems = 0
    # The slips in Arabic quotations that were approved and put right
    # (arabic_typos.json): these words, and only these, may have gone.
    approved: set[str] = set()
    mushaf: set[str] = set()
    for ayah in json.loads((SEED / "quran_ayahs.json").read_text(encoding="utf-8")):
        for word in ayah["textArabic"].split():
            word = "".join(ch for ch in word if ord(ch) not in (0x200B, 0x200C, 0x200F, 0xFEFF) and not 0xE000 <= ord(ch) <= 0xF8FF)
            mushaf.update((word, word.rstrip("ؕۖۗۘۙۚۛۜ")))
    record = Path(__file__).with_name("arabic_typos.json")
    if record.exists():
        printed = {(r["bookID"], r["page"]): r["text"] for r in json.loads(at(commit, "book_pages.json"))}
        for entry in json.loads(record.read_text(encoding="utf-8")):
            approved.update(vowelled(entry["was"]))
            # An approved span can stop inside a word as printed (before a sign on it): that whole word may go.
            page, start = printed.get((entry["book"], entry["page"]), ""), -1
            while (start := page.find(entry["was"], start + 1)) != -1:
                left, right = start, start + len(entry["was"])
                while left and page[left - 1] not in BREAKS:
                    left -= 1
                while right < len(page) and page[right] not in BREAKS:
                    right += 1
                approved.update(vowelled(page[left:right]))
            if entry["how"].startswith("mushaf"):
                # What was put in must be the mushaf's own words, letter for letter.
                before = set(entry["was"].split())
                for word in entry["now"].split():
                    if word not in before and sum(c in HARAKAT for c in bare(word)) >= 1 and bare(word) not in mushaf:
                        problems += 1
                        print(f"{entry['id']}: {bare(word)} is not a word of the mushaf")
    # The page-text step (fix_page_text.py) completes ayat and puts right their words from the
    # mushaf, in text whose marks stand in the stored (NFC) order: on its own page, a word of an
    # ayah it replaces may go, and every vowelled word it puts into an ayah is a word of the mushaf.
    ayah_words_replaced: dict[tuple[str, int], set[str]] = {}
    record = Path(__file__).with_name("page_text_fixes.json")
    if record.exists():
        in_mushaf = {unicodedata.normalize("NFC", word) for word in mushaf}
        for page in json.loads(record.read_text(encoding="utf-8"))["pages"]:
            for change in page["changes"]:
                if not change["why"].startswith("ayah"):
                    continue
                old = change.get("old", "")
                ayah_words_replaced.setdefault((page["book"], page["page"]), set()).update(vowelled(old))
                for word in change.get("new", change.get("text", "")).split():
                    if word not in old.split() and sum(c in HARAKAT for c in bare(word)) >= 1 \
                            and unicodedata.normalize("NFC", bare(word)) not in in_mushaf:
                        problems += 1
                        print(f"page_text_fixes.json {page['book']} p{page['page']}: {bare(word)} is not a word of the mushaf")
    # The places of fix_owner_arabic.py (content 70, 71, 73 and 74): on its page, the words a listed place
    # had may go; the place must then read as listed (checked below).
    owner = owner_changes()
    owner_words: dict[tuple[str, int], set[str]] = {}
    if any(change["file"] == "book_pages.json" for change in owner):
        before_pages = {(r["bookID"], r["page"]): r["text"] for r in json.loads(at(commit, "book_pages.json"))}
        for change in owner:
            if change["file"] != "book_pages.json":
                continue
            words = owner_words.setdefault((change["book"], change["page"]), set())
            words.update(vowelled(change["old"]))
            # The place may stand inside a longer word as printed ("وَيُحِبُّوْنَه‘"): that whole word may go.
            page, start = before_pages.get((change["book"], change["page"]), ""), -1
            while (start := page.find(change["old"], start + 1)) != -1:
                left, right = start, start + len(change["old"])
                while left and page[left - 1] not in BREAKS:
                    left -= 1
                while right < len(page) and page[right] not in BREAKS:
                    right += 1
                words.update(vowelled(page[left:right]))
    keys = {
        "book_pages.json": lambda r: (r["bookID"], r["page"]),
        "quran_tafsir.json": lambda r: (r["editionID"], r["surahNumber"], r["ayahStart"], r["ayahEnd"]),
    }
    for name, key in keys.items():
        old = json.loads(at(commit, name))
        new = json.loads((SEED / name).read_text(encoding="utf-8"))
        if name == "book_pages.json":
            # Pages added since (add_missing_pages.py): only the ones its data file lists, each with the
            # very text listed there. They have no earlier text to compare with and are left out below.
            was = {key(row) for row in old}
            listed = added_pages()
            extra = [row for row in new if key(row) not in was]
            unlisted = [row for row in extra if listed.get(key(row)) != row["text"]]
            for row in unlisted:
                problems += 1
                print(f"{name} {key(row)}: a page that was not there before, and not as added_pages.json has it")
            if extra:
                print(f"{name}: {len(extra)} pages added since, {sum(bool(row['text']) for row in extra)} of them with text; "
                      f"{len(extra) - len(unlisted)} are as added_pages.json has them")
            new = [row for row in new if key(row) in was]
        if len(old) != len(new):
            print(f"{name}: {len(old)} rows before, {len(new)} now")
            return 1
        changed = compared = listed = 0
        for a, b in zip(old, new):
            if key(a) != key(b):
                print(f"{name}: rows are no longer in the same order at {key(a)}")
                return 1
            other = {k for k in set(a) | set(b) if k not in ("text", "layout", "blocks") and a.get(k) != b.get(k)}
            # A page's two stamps may become the plain values, and only those.
            if b.get("reviewState") == "final":
                other.discard("reviewState")
            if b.get("validator") == "":
                other.discard("validator")
            if other:
                problems += 1
                print(f"{name} {key(a)}: {sorted(other)} changed")
            if a["text"] == b["text"]:
                continue
            changed += 1
            before, after = Counter(vowelled(a["text"])), Counter(vowelled(b["text"]))
            compared += sum(before.values())
            gone, came = before - after, after - before
            if gone or came:
                # Urdu is vowelled here and there too ("اُمّت", "حُسنِ"), and a
                # correction may add or move such a mark: listed, to be read.
                # A fully vowelled word that is no longer there is Arabic lost.
                # Vowelled Urdu words inside the Pickthall and Jalandhry translations the
                # owner had taken out (23 November 2026) may go, on their own page only.
                lost = [word for word in gone if sum(c in HARAKAT for c in word) >= 3 and word not in approved
                        and word not in OUTSIDE_TRANSLATION_WORDS.get(key(a), ())
                        and word not in ayah_words_replaced.get(key(a), ())
                        and word not in owner_words.get(key(a), ())]
                print(f"{name} {key(a)}: was {dict(gone)} now {dict(came)}" + ("  <-- ARABIC LOST" if lost else ""))
                problems += bool(lost)
                listed += 1
            if "layout" in b and b["layout"] is not None and len(b["layout"]) != b["text"].count("\n\n") + 1:
                problems += 1
                print(f"{name} {key(a)}: {len(b['layout'])} layout letters for {b['text'].count(chr(10) * 2) + 1} parts")
        print(f"{name}: {changed} rows changed; {compared} vowelled words compared; {listed} rows listed above")
        if name == "book_pages.json":
            reads = {key(row): row["text"] for row in new}
            for change in owner:
                if change["file"] != name:
                    continue
                text = reads.get((change["book"], change["page"]))
                if text is None or change["old"] in text or text.count(change["new"]) < change["count"]:
                    problems += 1
                    print(f"{name} {change['book']} p{change['page']}: listed in owner_arabic_fixes.json, but does not read so")
    for name in ("quran_ayahs.json", "quran_translations.json"):
        same = hashlib.sha256(at(commit, name)).digest() == hashlib.sha256((SEED / name).read_bytes()).digest()
        if not same and name == "quran_translations.json":
            wrong = english_fixes_only(at(commit, name), (SEED / name).read_bytes())
            if wrong is not None:
                for line in wrong:
                    print(f"{name}: {line}")
                problems += len(wrong) or 0
                continue
        print(f"{name}: {'unchanged' if same else 'CHANGED'}")
        problems += not same
    before, now = at(commit, "library_items.json"), (SEED / "library_items.json").read_bytes()
    wrong = library_owner_only(before, now, owner)
    for line in wrong:
        print(f"library_items.json: {line}")
    problems += len(wrong)
    if not wrong:
        print(f"library_items.json: {'unchanged' if before == now else 'changed only where owner_arabic_fixes.json says'}")
    print(f"problems: {problems}")
    return 1 if problems else 0


if __name__ == "__main__":
    raise SystemExit(main())
