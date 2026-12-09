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

Four steps follow `apply_proofread.py --write` (step 5), in this order. Each reports by default and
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

Steps 3 and 4 can be run again on their own result: they say all is in and write nothing. Then the
checks of step 6 (`verify_arabic.py` takes the added pages from `added_pages.json`: a page that was
not there before must be one of them, with the very text listed), and step 7 (`spread.py` carries
`book_pages_index.json` with the others, to the checkouts that share this one's name).

## What is never changed

- `quran_ayahs.json`, ever; and Arabic wherever it is quoted, except the
  findings the owner approved one by one (`arabic_approved.json`). A new slip
  in Arabic is written to `arabic-awaiting-approval.json` and left as printed
  until the owner has seen it and approved it. An earlier approval of similar
  slips is not an approval of this one.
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
