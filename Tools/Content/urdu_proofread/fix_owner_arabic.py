"""Arabic changed place by place in the books and articles: content 70 (the owner approved item by item) and
content 71 (on the owner's word to validate and correct), 9 December 2026; content 73 (spaces inside words of
quoted Arabic) and content 74 (words of a quoted ayah run together), 10 December 2026.

    python Tools/Content/urdu_proofread/fix_owner_arabic.py            report only
    python Tools/Content/urdu_proofread/fix_owner_arabic.py --write    write the seed files it names

Arabic quoted in the books and articles changes here only at the places `owner_arabic_fixes.json` lists, each
from its old text to its new one.

Content 70: the places the owner approved on 9 December 2026 (~15:15 New York, "Go with recommendations" to
items 1-5 of the report of 13:00): two slips of the print in the Qur'an's words (2:54, 7:131: «وَ» for the
Qur'an's «فَ»), 39:23 quoted with «عَنْ» or «عَلٰى» where the Qur'an has «اِلٰى» (Tareeq-e-Nisbat-e-Owaisiah p153
and the teaching "The Need for Zikr", plain body and HTML copy), the number of 7:205 on Zikr Allah p3 read as two
circled numbers, a sign on «يُحِبُّوْنَهٗ» misread as a quotation mark (Lataif aur Tazkiya-e-Nafs p9), and the
print's own numbers for two ayat on Asrar Al-An'aam (Urdu) p101, with the one link whose words end in such a
number. The new words of 2:54, 7:131 and 39:23 are the mushaf's own letters.

Content 71 (marked "content": 71), on the owner's word of 9 December 2026 (~19:05 New York, "dont ask me for
approval its your job to validate and correct"): 458 pause signs the books typed as letters inside quoted ayat
(ط for ؕ, ج for ۚ, ز ص ق م for their small signs, rare letters for two signs together), each replaced by the
signs the app's Qur'an has at that very place, or, where it has another sign there, by the small sign the book
typed; the links whose words hold them; and 39:23 on Tareeq-e-Nisbat-e-Owaisiah p160 («عَلٰى» → «اِلٰى», as on
p153). No word of an ayah changes but that one. Each place was found in the app's Qur'an by the words on both
sides and checked (only the typed letter goes; only spacing and the signs the app's Qur'an has there come in):
`outputs/darul-urdu-recheck-2026-12-09/work/f31/` (f31_build_71.py, validate_71.py, content-71-changes.html).

Content 73 (marked "content": 73), on that same word and the owner's ask of 10 December 2026 (~10:55 New York)
to put right the formatting of the books: 114 places on 100 pages of 22 books where the text has a space inside
a word of quoted Arabic (an ayah, a hadith, a saying: «فذ بحوھا», «جَآءَ کُمْ», «یبا یعونک»), each taken out, or,
where it stands a letter off («مَا ذَاتَریٰ»), moved to the word's end; with the 3 links whose words hold such a
place. No letter or sign changes, nor their order: each page less its spaces is the same before and after.
Words the app's Qur'an itself writes apart at that ayah stay apart («كَاَ لْفِ» 22:47, «ذٰ لِكَ» 47:4, «ضا لا»
93:7), and so do «وَ» and «فَ» set apart. Built and checked by `outputs/darul-format-2026-12-10/work/arabic-spacing/`
(build73.py, gen73.py): applied in this order, every place reads as built, every earlier change still reads as
written, and every link on those pages still finds its words at the same place.

Content 74 (marked "content": 74), on the same word and ask: 130 places on 106 pages of 41 books where the text
runs two (or three) words of a quoted ayah together («مَاخَلَقَ», «هُوَالَّذِيْ», «لَارَيْبَ»), each given the space
the app's word-by-word Qur'an (quran_word_timings.json) has between them (131 spaces), with the 23 links whose
words hold such a place. A place is changed only where its letters split into consecutive words of the
word-by-word Qur'an in exactly one way; 40 that do not stay as printed, and so does «یداللّٰہ» on
Tareeq-e-Saluk p166, which stands inside content 71's change there. No letter or sign changes, nor their order:
each page less its spaces is the same before and after. And on Mahafil-e-Sheikh p135 the small round sign that
closes 48:10, typed as a lone «ه», is written «○», the app's own sign for it. Built and checked by
`outputs/darul-format-2026-12-10/work/joined74/` (build74.py, gen74.py), with the same checks as content 73.

Each change names its file (book_pages.json, library_items.json or book_links.json), its place (a page; an
article and its field; a page's link by the ayah it opens), the text there before ("old"), the text after
("new") and how many times the old text stands there ("count"). A link change marked "whole" names the link's
words entire, and "copies" how many links to that ayah on the page have them; any other link change needs the
one link to that ayah on its page. A place is written only where the old text stands exactly that many times;
one that already reads "new" that many times (and "old" no more) is counted as done; anything else is a
problem, and then nothing is written. The changes of a page never overlap, so a run made again on its own
result finds every one in. Every other byte of the files stays: they are written back as the seed writes them
(compact JSON). Built by `outputs/darul-urdu-recheck-2026-12-09/work/f30_build_owner_arabic.py` (content 70)
and `work/f31/f31_build_71.py` with `work/f31/f31_owner_fixes.py` (content 71).
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
SEED = HERE.parents[2] / "DarulIrfanApp" / "Resources" / "SeedData"
FILES = ("book_pages.json", "library_items.json", "book_links.json")


def dump(obj) -> bytes:
    return json.dumps(obj, ensure_ascii=False, separators=(",", ":")).encode("utf-8")


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    data, problems = {}, []
    for name in FILES:
        raw = (SEED / name).read_bytes()
        data[name] = json.loads(raw)
        if dump(data[name]) != raw:
            problems.append(f"{name} is not written the way this tool writes it")
    if problems:
        print("\n".join(problems) + "\nnothing done")
        return 1
    pages = {(row["bookID"], row["page"]): row for row in data["book_pages.json"]}
    items = {item["id"]: item for item in data["library_items.json"]}
    links = data["book_links.json"]["books"]
    changes = json.loads(HERE.joinpath("owner_arabic_fixes.json").read_text(encoding="utf-8"))["changes"]
    done = already = 0
    touched = set()
    for change in changes:
        file, old, new, count = change["file"], change["old"], change["new"], change["count"]
        if file == "book_pages.json":
            holder, field = pages.get((change["book"], change["page"])), "text"
            where = f"{change['book']} p{change['page']}"
        elif file == "library_items.json":
            holder, field = items.get(change["id"]), change["field"]
            where = f"{change['id']} {field}"
        elif file == "book_links.json":
            found = [link for link in links.get(change["book"], {}).get(str(change["page"]), []) if link["t"] == change["target"]]
            where = f"{change['book']} p{change['page']} link {change['target']}"
            if change.get("whole"):
                # The link's words entire, in every link to that ayah on the page that has them.
                copies = change.get("copies", 1)
                holding = [link for link in found if link["m"] == old]
                if not old or old == new or count != 1 or copies < 1:
                    problems.append(f"{where}: the change is empty")
                elif len(holding) == copies:
                    for link in holding:
                        link["m"] = new
                    touched.add(file)
                    done += 1
                elif not holding and sum(link["m"] == new for link in found) >= copies:
                    already += 1
                else:
                    problems.append(f"{where}: {len(holding)} links have the old words, not {copies}")
                continue
            holder, field = (found[0] if len(found) == 1 else None), "m"
        else:
            problems.append(f"{file}: not a file this tool writes")
            continue
        if holder is None or not isinstance(holder.get(field), str):
            problems.append(f"{where}: no such place")
            continue
        if not old or old == new or count < 1:
            problems.append(f"{where}: the change is empty")
            continue
        text = holder[field]
        if text.count(old) == count:
            holder[field] = text.replace(old, new)
            touched.add(file)
            done += 1
        elif text.count(old) == 0 and text.count(new) >= count:
            already += 1
        else:
            problems.append(f"{where}: {old!r} stands {text.count(old)} times, not {count}")
    for line in problems:
        print(line)
    print(f"changes listed: {len(changes)} | to write: {done} | already in: {already} | problems: {len(problems)}")
    if problems:
        print("nothing written")
        return 1
    if "--write" in sys.argv and done:
        for name in FILES:
            if name in touched:
                (SEED / name).write_bytes(dump(data[name]))
                print(f"wrote {SEED / name}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
