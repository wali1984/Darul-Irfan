# Urdu proofreading: from the register to the apps

The Urdu text of the library (books, Asrar-at-Tanzil, Akram-ut-Tafaseer: 17,551
pages of `book_pages.json`) is being read page by page. The reader's findings
are kept outside the repository, in
`outputs/darul-urdu-proofread-2026-11-20/findings.json`, anchored to the seed as
it stood at commit `3ae7029`. The register grows while the reading goes on.

Everything here starts again from that commit's seed each time, so it can be
run as often as the register changes.

## A round

Run from the iOS checkout (`pw/i-proof`, branch `claude/urdu-proofread`).

1. `python Tools/Content/urdu_proofread/apply_proofread.py` - report only. It
   says how many findings it would apply, hold, or leave for a reading.
2. `python Tools/Content/urdu_proofread/review_queue.py` - writes the findings
   that change wording and have no decision yet as batches, and `HELD.csv`.
3. Each batch is read by a fluent reader of Urdu, who answers `apply` or `hold`
   for every finding (the rules are in the batch brief; in short: apply a plain
   slip with one possible fix, hold anything that is the author's own usage,
   changes meaning, or that the printed book also has). The answers go beside
   the batch as `decisions-…json`.
4. `python Tools/Content/urdu_proofread/merge_decisions.py` - gathers the
   answers into `decisions.json` (kept in the repository).
5. `python Tools/Content/urdu_proofread/apply_proofread.py --write` - writes
   `book_pages.json`, `book_links.json` and `quran_tafsir.json` in the iOS seed.
6. `python Tools/Content/urdu_proofread/scan_arabic.py` - lists edits that could
   be a change to Arabic the shield cannot see. Read every new line; what is
   Arabic goes into `arabic_held.json`, and step 5 is run again. Then
   `python Tools/Content/urdu_proofread/verify_arabic.py <commit before>` and
   `python Tools/ContentIntegrity/check_content.py` - both must pass.
7. `python Tools/Content/urdu_proofread/spread.py` - copies the three files and `manifest.json` to Android
   (`app/src/main/assets/seed`) and the desktop (`content`), byte for byte.

## After the build

Eight steps follow `apply_proofread.py --write` (step 5), in this order. Each reports by default and
writes with `--write`, and each leaves the seed alone where it is not as the step expects.

1. `apply_layout_fixes.py` - layout letters and printed words the text had left out
   (`layout_fixes.json`). For a fresh build only: run a second time on its own result it would put
   some of those words in twice.
2. `remove_outside_translations.py` - takes the translations that are not the Silsila's out of the
   Asrar-at-Tanzil Urdu books (`outside_translations.json`).
3. `fix_book_links.py` - verse links that opened another ayah than the one the page quotes, and
   links on words that are not an ayah (`book_link_fixes.json`, 683 links). Writes `book_links.json`
   only.
4. `add_missing_pages.py` - the 21 page numbers inside nine books that had no record
   (`added_pages.json`): 15 leaves read from the print, 6 records without text for leaves with no
   printed words, one layout letter of a neighbouring page. Writes `book_pages.json`,
   `book_links.json` and `book_pages_index.json` (the count of records of each book).
5. `fix_page_text.py` - the text of pages put right from the scans of the printed books
   (`page_text_fixes.json`, 448 pages): ruku, section and side headings left out or misread or
   misplaced, lines and headings lost at the foot of a page, misread words, ayat completed from the
   mushaf. Each page is pinned by the digest of its text, layout and links before and after; the
   step refuses a page that is neither, and refuses a change that would touch any other words of
   the page. Writes `book_pages.json` and `book_links.json`.
6. `fix_book_links.py --record range_link_splits.json` - a verse link over a range of ayat cut
   into one link per ayah, so that each ayah's words open that ayah (2,208 links into 10,799),
   wherever every cut can be checked against the mushaf: the words of each piece are its ayah's,
   no cut falls inside a word, and each piece stands once on its page. Three surah openings that
   joined the Basmala to the surah's first ayah as "1:1-2" are put right the same way, and one
   range link that was never shown (a longer one with the same words took its place) goes. Runs
   after step 5, whose pins hold each page's links as step 5 found them. Writes `book_links.json`
   only.
7. `fix_book_links.py --record added_links.json` - one link over each printed ayah of the tafsir
   volumes, from its first word to its printed number, where those words opened nothing or only in
   pieces (1,806 links over 1,252 pages; 2,457 pieces give way to them, and one link to a twin ayah
   inside the words of 3:54 is turned to it). The mushaf writes the seat of a final alif with a
   dotless letter («وَضُحٰٮهَا») where the books print «ى», and spells some words apart or together,
   which hid many ayat from the link builder; an ayah of one word was never linked. A link is put
   only where the words before the printed number are that ayah by their letters (whole, after the
   book's own words such as «فرمایا:», or its end where it began on the line before), and the apps'
   matcher then puts it there while every other link keeps its places. Built on content 67 by
   `outputs/darul-urdu-recheck-2026-12-09/work/f15_build_added_links.py`. Writes `book_links.json`
   only.
8. `fix_asrar_english.py` - the Asrar-at-Tanzil English translation of the ayat (edition
   `asrar-at-tanzil-en` in `quran_translations.json`) as printed, in 353 ayat
   (`asrar_english_fixes.json`; the list of ayat in `asrar_english_ayat.txt`). Set word by word
   beside the book's own pages and then beside a second reading of the scans, it had words left out
   or added, words the print does not have ("believe" for "belie"), ayat standing twice, words cut at
   the old line ends, and in 21 ayat it stopped where a printed page ends, without the words the
   print carries on to the next page ("they are the dwell-"). The print's own slips keep the word
   meant ("upon" for its "u on"); the print's older wording ("Say you:", "He it is Who") is not in
   it. The print's honorific marks (AS, SAW; 8 in 7 ayat) are written out as the app writes them
   everywhere else: (Alaihi as-Salam), (Alaihim as-Salam), (Sall Allah-o Alaihi wa Sallam).
   An ayah is written only where its text is still the one read. Built by
   `outputs/darul-urdu-recheck-2026-12-09/work/f22_scan_check.py` with `f22_decide.py` and
   `f26_carry_walk.py`. Writes `quran_translations.json` only, and `verify_arabic.py` lets that
   file change in exactly those ayat, from their old text to their new one.
9. `fix_owner_arabic.py` - Arabic changed place by place (`owner_arabic_fixes.json`). Content 70, which
   the owner approved place by place on 9 December 2026: 2:54 and 7:131 where the print has «وَ» for the
   Qur'an's «فَ»; 39:23 quoted with «عَنْ» or «عَلٰى» for the Qur'an's «اِلٰى» (Tareeq-e-Nisbat-e-Owaisiah
   p153 and the teaching "The Need for Zikr", plain body and HTML copy); the number of 7:205 on Zikr
   Allah p3; a misread sign on «يُحِبُّوْنَهٗ» (Lataif aur Tazkiya-e-Nafs p9); the print's numbers for
   two ayat on Asrar Al-An'aam (Urdu) p101, with the one link whose words end in such a number.
   Content 71, on the owner's word of the same evening to validate and correct without asking: 458
   pause signs the books typed as letters inside quoted ayat (ط for ؕ, ج for ۚ, and others), each
   replaced by the signs the app's Qur'an has at that very place (or, where it has another sign there,
   by the small sign the book typed), with the 47 links whose words hold them; and 39:23 on
   Tareeq-e-Nisbat-e-Owaisiah p160 («عَلٰى» → «اِلٰى», as on p153). Built and checked place by place by
   `outputs/darul-urdu-recheck-2026-12-09/work/f31/f31_build_71.py` and `validate_71.py`. Content 73, on
   the owner's ask of 10 December 2026 to put right the books' formatting: 114 places on 100 pages of 22 books
   where a space stood inside a word of quoted Arabic (an ayah, a hadith, a saying), each taken out or moved
   to the word's end, with the 3 links whose words hold such a place; no letter or sign changes, and words
   the app's Qur'an itself writes apart stay apart (built by
   `outputs/darul-format-2026-12-10/work/arabic-spacing/build73.py` and `gen73.py`). Content 74, on the
   same ask: 130 places on 106 pages of 41 books where two (or three) words of a quoted ayah ran together,
   each given the space the app's word-by-word Qur'an has between them, only where the letters split into
   its consecutive words in exactly one way, with the 23 links whose words hold such a place; and the round
   sign closing 48:10 on Mahafil-e-Sheikh p135, typed as a lone «ه», written «○» (built by
   `outputs/darul-format-2026-12-10/work/joined74/build74.py` and `gen74.py`). Each change
   names its place, its old and new text and how often the old stands there; nothing is written unless
   every place is as listed. Writes `book_pages.json`, `library_items.json` and `book_links.json`, and
   `verify_arabic.py` lets them change there only.
10. `fix_asrar_honorifics.py` - the honorific marks of the English Asrar-at-Tanzil book pages
   (`asrar-<surah>-en`) written out as the app writes them everywhere else (`asrar_honorific_fixes.json`;
   content 72, 10 December 2026): "Prophet-SAW", "Prophets^AS", "Companions-RAU", "Mālik-RUA",
   "Qatada RA", "Kulsum(RA)", "YūsufAS" become "Prophet (Sall Allah-o Alaihi wa Sallam)",
   "Prophets (Alaihim as-Salam)", "Companions (Radi Allah-o Anhum)", "Mālik (Rahmat Ullah Alaihi)" and so
   on, 7,448 marks on 1,564 pages of 106 books. The form is the one the same book's passages in the Qur'an
   reader (`quran_tafsir.json`) write at that place where they hold it in the mark's own family (6,968);
   elsewhere the page's own mark by the word's number and gender (431); 36 places are put right, each with
   its reason (women given "Anhu", a plural given a singular form, "Messengers-SAW", "Companions-RUA",
   Abū Bakr Ṣiddīq with -RUA, a mark misplaced on Thamūd); 13 were read by hand. Only the capitals
   subtitle "(PROPHET NŪḤ AS)" keeps its mark. Each page is pinned by the sha256 of its text before and
   after. Writes `book_pages.json` only: no link's words hold a mark, and the tafsir passages, the
   translations and every Arabic letter stay as they are.

Steps 3, 4, 5, 6, 7, 8, 9 and 10 can be run again on their own result: they say all is in and write nothing.
Run again after a later step, an earlier one finds some of its links changed (step 7 makes whole
links of pieces that steps 4 and 6 put) and writes nothing: to build again, run them all in this
order from the register. Then
the checks of step 6 (`verify_arabic.py` takes the added pages from `added_pages.json`: a page that
was not there before must be one of them, with the very text listed; and from `page_text_fixes.json`
the words of ayat it replaced, which may go on their own page only, while every vowelled word it put
into an ayah must be a word of the mushaf), and step 7 (`spread.py` carries `book_pages_index.json`
with the others, to the checkouts that share this one's name).

## What is never changed

- `quran_ayahs.json`, ever; and Arabic wherever it is quoted, except the
  findings the owner approved one by one (`arabic_approved.json`) and the
  places of `owner_arabic_fixes.json` (step 9). A new slip in Arabic found by
  the reading is written to `arabic-awaiting-approval.json` and left as printed
  until it is decided. An earlier decision on similar slips is not a decision
  on this one. (Since 9 December 2026 the owner leaves such corrections to be
  validated and made without asking; each is still checked against the
  mushaf, place by place.)
- The wording of the author where the printed book reads as the app does. Such
  findings are held for the owner (`HELD.csv`).

## Files written outside the repository

`outputs/darul-urdu-proofread-apply/`: `summary.json`, `ledger.json` (every
finding and what became of it), `applied-edits.json` (before and after),
`not-applied.json`, `HELD.csv`, `review/`.

## Arabic: what changes it, and nothing else

- `arabic_approved.json`: the owner's approved wordings, each pinned to its finding (45, then 215).
  An entry with `span` was approved over more words than the finding's own.
- `arabic_kept.json`: proposals the owner answered "leave as printed".
- `arabic_held.json`: changes read as Arabic that the rules cannot see. `unseen_arabic()` holds the
  common kinds by rule: bare phrases, Arabic spellings, surah names in citations.
- After every build read `scan_arabic.py`. The shield alone has missed bare Arabic before: before any
  export or release, have the applied changes read independently as well.
- Checks and exports must read the register the build read: copy it and set `DI_PROOFREAD_REGISTER`.
- `export_quran_works.py` writes the Qur'an works for amd (`quran-works-proofread` there).
- An approved entry with `authority` was delegated: the owner left that page to judgement, and only
  what two independent readers and a final check all passed was pinned. It is leave for that page
  only, never a rule for later findings.
