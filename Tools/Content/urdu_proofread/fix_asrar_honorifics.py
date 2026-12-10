"""The honorific marks of the English Asrar-at-Tanzil book pages written out (content 72, 10 December 2026).

    python Tools/Content/urdu_proofread/fix_asrar_honorifics.py            report only
    python Tools/Content/urdu_proofread/fix_asrar_honorifics.py --write    write book_pages.json

The English Asrar-at-Tanzil books (asrar-<surah>-en) keep the print's raised marks glued to a word:
"Prophet-SAW", "Prophets^AS", "Companions-RAU", "Imām Mālik-RUA", "Qatada RA", "Kulsum(RA)", "YūsufAS". The
same books' passages in the Qur'an reader (quran_tafsir.json, asrar-at-tanzil-en), the translation (content
69) and every other text of the app write them out: (Sall Allah-o Alaihi wa Sallam), (Alaihi as-Salam),
(Alaihim as-Salam), (Alaiha as-Salam), (Radi Allah-o Anhu), (Radi Allah-o Anhum), (Radi Allah-o Anha),
(Rahmat Ullah Alaihi), (Rahmat Ullah Alaihim). Here the book pages are written the same way, 7,448 marks on
1,564 pages of 106 books:

  * where the tafsir passage holds the same place with a written-out form of the mark's own family, that
    form (6,968);
  * where it holds none, or one of another family (it writes the durood after "Prophets", "Companions",
    Mūsā or 'Ali in 92 places), the page's own mark, by the word's number and gender (312), and the same
    for the marks glued to their word (119);
  * 36 places put right (listed under "corrected", each with its reason): the tafsir's form in the wrong
    number or gender (women given "Anhu", "Companions" and the Tābi'īn a singular form), a mark that cannot
    stand for its word ("Messengers-SAW", "Companions-RUA", "Caliphs AS", Abū Bakr Ṣiddīq with -RUA), Maryam's
    one -RAU (the books mark her -AS everywhere else), a mark misplaced on a nation ("The People of
    Thamūd-AS" -> "Thamūd"), "Nūḥ'ş-AS" (the print's "'s"), Qatada, a Tābi'ī, with RA;
  * 13 marks read by hand (listed under "hand"): after an apostrophe ("Zakariya'AS"), at the top of a page
    whose word stands at the foot of the page before ("The Holy Prophet" | "SAW may forgive them"),
    "Say (O' Prophet SAW)!", and "Prophets-" whose mark the print lost.

Left as printed: the subtitle "(PROPHET NŪḤ AS)" of Sūrah Nūḥ, in capitals. Nothing else on a page changes:
not its Arabic, not its parts or layout letters, not its links (no link's words hold a mark). The amd
narration does not read these pages (it reads the tafsir passages), and export_quran_works.py writes no
English Asrar book.

`asrar_honorific_fixes.json` gives each page its text's sha256 before ("was") and after ("now") and its
changes as [start, old, new], start a code-point offset into the text before. A page that reads "now" is
counted as done; one that reads "was" is changed, and must then read "now"; any other is a problem, and then
nothing is written. Built and checked by `outputs/darul-format-2026-12-10/work/honorifics/`
(honorifics2.py aligns each surah's pages with its tafsir passages word by word; build_honorific_fixes.py).
"""

from __future__ import annotations

import hashlib
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
SEED = HERE.parents[2] / "DarulIrfanApp" / "Resources" / "SeedData"


def dump(obj) -> bytes:
    return json.dumps(obj, ensure_ascii=False, separators=(",", ":")).encode("utf-8")


def sha(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    raw = (SEED / "book_pages.json").read_bytes()
    rows = json.loads(raw)
    if dump(rows) != raw:
        print("book_pages.json is not written the way this tool writes it\nnothing done")
        return 1
    pages = {(row["bookID"], row["page"]): row for row in rows}
    fixes = json.loads(HERE.joinpath("asrar_honorific_fixes.json").read_text(encoding="utf-8"))["pages"]
    problems, done, already, marks = [], 0, 0, 0
    for fix in fixes:
        where = f"{fix['book']} p{fix['page']}"
        row = pages.get((fix["book"], fix["page"]))
        if row is None:
            problems.append(f"{where}: no such page")
            continue
        state = sha(row["text"])
        if state == fix["now"]:
            already += 1
            continue
        if state != fix["was"]:
            problems.append(f"{where}: the page is neither as it was nor as it becomes")
            continue
        text = row["text"]
        for start, old, new in sorted(fix["edits"], reverse=True):
            if text[start:start + len(old)] != old:
                problems.append(f"{where}: {old!r} is not at {start}")
                break
            text = text[:start] + new + text[start + len(old):]
        else:
            if sha(text) != fix["now"] or text.count("\n\n") != row["text"].count("\n\n"):
                problems.append(f"{where}: the result is not the page listed")
                continue
            row["text"] = text
            done += 1
            marks += len(fix["edits"])
    for line in problems:
        print(line)
    print(f"pages listed: {len(fixes)} | to write: {done} ({marks} marks) | already in: {already} | problems: {len(problems)}")
    if problems:
        print("nothing written")
        return 1
    if "--write" in sys.argv and done:
        (SEED / "book_pages.json").write_bytes(dump(rows))
        print(f"wrote {SEED / 'book_pages.json'}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
