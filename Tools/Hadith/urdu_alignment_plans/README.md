# Urdu alignment plans (content 62)

The plans `Tools/Hadith/urdu_alignment.py apply` was run with, in December 2026, to put right
the narrations whose Urdu belonged to a neighbouring narration. They are a record: a plan that
has been applied cannot be applied again (every value was taken from the seed as it stood
before the plan).

| Collection | Rows read | Rows changed | What changed |
|---|---|---|---|
| Sahih Muslim | 745 | 151 | 97 take the Urdu of another row, 29 share one, 2 joined from two rows, 23 left without Urdu |
| Muwatta Malik | 290 | 14 | 4 take, 4 share, 1 joined, 5 left without |
| Jami` at-Tirmidhi | 282 | 21 | 11 take, 1 shares, 9 left without |
| Sunan Ibn Majah | 392 | 13 | the chain-and-text pair (another narration's) removed, so the row's one-piece Urdu shows |
| Sunan Abi Dawud | 575 | 9 | 3 take (749, 750, 751), 1 left without (1159), 5 hidden one-piece texts of another narration removed |
| Sunan an-Nasa'i | 1,253 | 6 | 5 rows without Urdu share the Urdu of the same saying in a neighbouring row, 1 left without (1368) |
| Mishkat al-Masabih | 115 | 0 | nothing to change |
| Sahih al-Bukhari | 844 | 20 | 8 rows without Urdu take it from the row holding the same narration under the next number; in 11 the pair (another narration's) removed, 9 of which now show their own one-piece Urdu and 2 none (3756.2, 5051.2); 1 hidden one-piece text removed (5335) |

No row was added or removed, no Arabic or English was touched, and no word of any Urdu text was
changed: whole fields moved, were copied, were joined end to end, or were emptied.

## Files

- `BOOK-GROUP.json` — the plan. `GROUP` is `text_ur` (the one-piece Urdu), or `shown` where the
  chain and text kept apart move with it (Bukhari, Abu Dawud, Ibn Majah). For those three,
  `BOOK-inner-pair.json` and `BOOK-inner-one.json` are the rows whose two Urdu texts differed
  and of which one was another narration's; they were applied after the main plan.
- `BOOK-GROUP.notes.json` — what was left as it is and why:
  `repeats` are entries with no Arabic and no English that keep an Urdu the row beside them now
  also shows (32 in all: Muslim 28, Malik 3, Tirmidhi 1), `kept_bare` is such an entry holding only
  a placeholder word (Malik 631.5), `pending` and `notes` name rows whose own Urdu lies inside a
  longer text that runs several narrations together and stays in the row that holds it.
- `BOOK-GROUP.settled.json` — rows settled by reading them in full after the first reading:
  `leave` (the Urdu is the row's own, in part), `blank`, `joins`, `moves`.

## Left for a later pass

- The `repeats` above, and the placeholder entry, as a clean-up of their own (removing an entry
  changes the collection's counts and reference tables).
- Rows that show no Urdu because their own lies inside a neighbour's longer text (for example
  Malik 16 and 17 inside 18): cutting those texts at their sentence ends would give each row its own.
- Rows whose Urdu gives only the first of two narrations the Arabic joins (listed under `notes`
  as "two pieces" for Bukhari and Nasa'i).
