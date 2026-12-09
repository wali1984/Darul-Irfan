"""The Asrar-at-Tanzil English translation as printed (content 69, 9 December 2026).

    python Tools/Content/urdu_proofread/fix_asrar_english.py            report only
    python Tools/Content/urdu_proofread/fix_asrar_english.py --write    write quran_translations.json

The app shows the translation of each ayah from `quran_translations.json` (edition `asrar-at-tanzil-en`).
Set word by word beside the same translation on the book's own pages (`asrar-S-en`, read against the
print), it differed in a few hundred ayat: words left out ("let him [hang himself, and then let him] look"),
a word the print does not have ("believe" where the print says "belie": deny), an ayah standing twice or
carrying the next one's words, words cut at the old line ends ("be- neath", "Al-lah"). Each difference was
then looked for in a second, separate reading of the scanned page, and only those the print settles are
here. In 21 ayat the app also stopped where a printed page ends ("they are the dwell-", "so forgive"),
without the words the print carries on to the top of the next page; those words, each seen on the scan,
complete the ayah. `asrar_english_fixes.json` holds, for each ayah, the text it had ("old"), the text as
printed ("new"), the printed page(s) ("page") and what differed ("why"); `asrar_english_ayat.txt` lists the
same ayat, one "surah:ayah" a line, for those who follow the text (the narration).

Where the print itself has a slip, the word meant is kept ("upon" where the print has "u on", "Allah" where
it has "Allan"). The print's honorific marks (a raised AS or SAW after a name, 8 in 7 ayat of the
translation) are written out as the app writes them everywhere else, the Asrar tafsir and Akram-ut-Tarajum
included: "Mūsā (Alaihi as-Salam)", "the Prophets (Alaihim as-Salam)", "(the Holy Prophet - Sall Allah-o
Alaihi wa Sallam)"; the app had dropped two of them, shown one as the word "as" (2:246) and kept the bare
letters in the rest. The print's older wording where the meaning is the same ("Say you:", "a thing
formidable", "He it is Who") is not here: those ayat stay as they were. Ayat the print numbers otherwise
(1:7, 84:3) and those on leaves missing from the scans are left alone.

An ayah is written only where its text is still exactly "old"; if one is not (and is not already "new"),
nothing is written. Only this edition's text changes: every other row, field and byte stays. The list was
built with `outputs/darul-urdu-recheck-2026-12-09/work/f20_en_compare.py` (the comparison),
`f21_ocr_pages.py` / `f21b_ocr_columns.py` (the second reading), `f26_carry_walk.py` (the words carried
over a page end), `f22_decide.py` (the decision on each difference) and `f22_scan_check.py` (the check
and the new texts).
"""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
SEED = HERE.parents[2] / "DarulIrfanApp" / "Resources" / "SeedData"
EDITION = "asrar-at-tanzil-en"
ARABIC = re.compile("[؀-ۿݐ-ݿࢠ-ࣿﭐ-﷿ﹰ-﻿]")


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    path = SEED / "quran_translations.json"
    raw = path.read_bytes()
    rows = json.loads(raw)
    if json.dumps(rows, ensure_ascii=False, indent=1).encode("utf-8") != raw:
        print("quran_translations.json is not written the way this tool writes it: nothing done")
        return 1
    fixes = json.loads(HERE.joinpath("asrar_english_fixes.json").read_text(encoding="utf-8"))["ayat"]
    where = {(row["editionID"], row["surahNumber"], row["ayahNumber"]): n for n, row in enumerate(rows)}
    problems, done, already = [], 0, 0
    listed = HERE.joinpath("asrar_english_ayat.txt").read_text(encoding="utf-8").split()
    if listed != [f"{fix['surah']}:{fix['ayah']}" for fix in fixes]:
        problems.append("asrar_english_ayat.txt does not list the ayat of asrar_english_fixes.json, in its order")
    seen = set()
    for fix in fixes:
        ref = f"{fix['surah']}:{fix['ayah']}"
        if (fix["surah"], fix["ayah"]) in seen:
            problems.append(f"{ref}: listed twice")
            continue
        seen.add((fix["surah"], fix["ayah"]))
        if ARABIC.search(fix["old"]) or ARABIC.search(fix["new"]):
            problems.append(f"{ref}: Arabic letters in the English text")
            continue
        if fix["new"] != " ".join(fix["new"].split()) or not fix["new"]:
            problems.append(f"{ref}: the new text is empty or not single-spaced")
            continue
        n = where.get((EDITION, fix["surah"], fix["ayah"]))
        if n is None:
            problems.append(f"{ref}: no such row")
            continue
        if rows[n]["text"] == fix["new"]:
            already += 1
            continue
        if rows[n]["text"] != fix["old"]:
            problems.append(f"{ref}: the text is not the one read ({rows[n]['text'][:60]!r})")
            continue
        rows[n]["text"] = fix["new"]
        done += 1
    for line in problems:
        print(line)
    print(f"ayat listed: {len(fixes)} | to write: {done} | already as printed: {already} | problems: {len(problems)}")
    if problems:
        print("nothing written")
        return 1
    if "--write" in sys.argv and done:
        path.write_text(json.dumps(rows, ensure_ascii=False, indent=1), encoding="utf-8", newline="")
        print(f"wrote {path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
