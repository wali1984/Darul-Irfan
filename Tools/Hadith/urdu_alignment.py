"""Put right the narrations whose Urdu belongs to a neighbouring narration.

The three language editions of a collection were joined by hadith number
(build_hadith_packs.py). Where the Urdu edition orders or counts a chapter's
narrations differently from the Arabic, a row received the Urdu of another row
nearby. The Arabic and the English of a row agree with each other; only the
Urdu sits in the wrong row.

How a row's own Urdu is recognised (decided outside this file, recorded in a
plan): for every row, how well the Urdu of each row within sixty places suits
the row's English and Arabic, from three measures together:
  * the meaning of the English against the Urdu (a multilingual sentence model),
  * the meaning of the Arabic against the Urdu (the same model),
  * the names and words the Arabic and the Urdu share (this file's `score`:
    both folded to one alphabet and cut into words the same way, rare words
    weighted up), which tells apart narrations that say the same thing through
    different chains.
The comparison only chooses which rows are read. Every row it singles out (a row
whose Urdu suits another row better, a row another row's Urdu suits better, a
row that fits its own Urdu poorly) and a random hundred of the rows it leaves
alone were read against the Arabic by readers who were not told which was
which; a plan holds only what a reader confirmed:
  * a row takes the Urdu of another row where a reader found the Urdu in it to
    be another narration's and the other row's Urdu to be its own;
  * a row whose Urdu is another narration's, and whose own was not found, is
    left with none: no Urdu is better than another narration's;
  * one narration printed under two numbers (the same Arabic in both rows, the
    Urdu in one of them) shows its Urdu in both;
  * an Urdu that is a piece of the row itself (its closing note, a passage its
    English carries) stays, as does the whole hadith given under the number of
    a row whose Arabic holds only its second chain;
  * an entry with no Arabic and no English (an entry of the Urdu edition that
    found no narration of its own in the join) keeps its Urdu when the row it
    belongs to takes it: no row is left without text in any language, and no
    row is added or removed.
The plans that were applied are kept in Tools/Hadith/urdu_alignment_plans/.

    urdu_alignment.py check PLAN.json     what the plan would change, and whether it is sound
    urdu_alignment.py apply PLAN.json     apply it to the iOS seed (the file's own JSON layout is kept)

A plan: {"book": "muslim", "fields": ["text_ur"],
         "moves": [{"row": id, "takes": id}],      the row takes the Urdu now in another row, which gives it up
         "copies": [{"row": id, "takes": id}],     the same, where that Urdu is the other row's own as well
         "joins": [{"row": id, "order": [id, id]}], the row's translation stands in two rows: joined in this order
         "blanks": [id]}                           the Urdu in the row is another narration's and its own was not found
A plan is made from readers' verdicts, row by row: the comparison only chooses which rows are read.
`fields` are the Urdu fields that are one translation and move together:
["text_ur"] (the one-piece Urdu); ["text_ur", "urduText"] where the two hold the
same words (Nasa'i, Mishkat); ["text_ur", "urduSanad", "urduText"] in Bukhari,
Abu Dawud and Ibn Majah, where the chain and text kept apart are the one-piece
Urdu in the same words for nearly every row; and ["urduSanad", "urduText"] or
["text_ur"] alone for the few rows of those three whose two Urdu texts differ
and of which a reader found one to be another narration's.
Every value is taken from the file as it stood before the plan, so a chain of
moves cannot overwrite itself.
"""
from __future__ import annotations

import json
import re
import sys
import unicodedata
import zlib
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Content"))
import seed_io  # noqa: E402

SEEDS = Path(__file__).resolve().parents[2] / "DarulIrfanApp/Resources/SeedData"
WINDOW = 60
DIMENSIONS = 1 << 15
URDU_FIELDS = {"text_ur", "urduSanad", "urduText"}
FOLD = str.maketrans({"ي": "ی", "ى": "ی", "ئ": "ی", "ك": "ک", "ة": "ہ", "ه": "ہ", "ھ": "ہ", "أ": "ا", "إ": "ا", "آ": "ا", "ٱ": "ا", "ؤ": "و", "ۃ": "ہ", "ے": "ی"})
LETTERS = re.compile(r"[^ء-يٱ-ۓ]+")
PREFIXES = ("وال", "بال", "فال", "کال", "لل", "ال")
KUNYA = {"ابی": "ابو", "ابا": "ابو", "ابن": "بن"}


def fold(text: str) -> str:
    """One alphabet for Arabic and Urdu: marks off, letter variants joined, everything but letters a space."""
    text = "".join(ch for ch in unicodedata.normalize("NFKD", text or "") if unicodedata.category(ch) != "Mn")
    return LETTERS.sub(" ", text.replace("ـ", "").translate(FOLD))


def words(text: str) -> list[str]:
    """The words of a text as they are compared: the Arabic article and the particles written onto
    it are taken off, and names the two languages space differently are cut the same way
    ("عبدالحمید" and "عبد الحميد" both give عبد + حمید; "ابوہریرہ" and "أبي هريرة" give ابو + ہریرہ)."""
    out = []
    for word in fold(text).split():
        word = KUNYA.get(word, word)
        if word.startswith("عبدال") and len(word) > 6:
            out += ["عبد", word[5:]]
            continue
        if word.startswith("ابو") and len(word) > 5:
            out += ["ابو", word[3:]]
            continue
        for prefix in PREFIXES:
            if word.startswith(prefix) and len(word) - len(prefix) >= 3:
                word = word[len(prefix):]
                break
        if len(word) >= 2:
            out.append(word)
    return out


def sparse(texts: list[str]):
    """Each text as (places, counts), its words hashed to DIMENSIONS places."""
    out = []
    for text in texts:
        counts: dict[int, int] = {}
        for word in words(text):
            place = zlib.crc32(word.encode("utf-8")) % DIMENSIONS
            counts[place] = counts.get(place, 0) + 1
        out.append((np.fromiter(counts.keys(), dtype=np.int64, count=len(counts)), np.fromiter(counts.values(), dtype=np.float32, count=len(counts))))
    return out


def weigh(arabic, urdu):
    """Sublinear counts, rare words weighted up over both languages together, unit length."""
    present = np.zeros(DIMENSIONS, dtype=np.float32)
    for places, _ in arabic + urdu:
        present[places] += 1
    idf = np.log((len(arabic) + len(urdu) + 1) / (present + 1)) + 1.0
    out = []
    for side in (arabic, urdu):
        weighed = []
        for places, counts in side:
            values = np.log1p(counts) * idf[places]
            norm = float(np.linalg.norm(values))
            weighed.append((places, (values / norm if norm else values).astype(np.float32)))
        out.append(weighed)
    return out


def dense(side, low, high):
    block = np.zeros((high - low, DIMENSIONS), dtype=np.float32)
    for row in range(low, high):
        places, values = side[row]
        block[row - low, places] = values
    return block


def banded(arabic, urdu, window: int = WINDOW, step: int = 400) -> np.ndarray:
    """scores[i, d + window] = how well row i's Arabic fits the Urdu of row i + d (nan outside the book)."""
    count = len(arabic)
    scores = np.full((count, 2 * window + 1), np.nan, dtype=np.float32)
    for low in range(0, count, step):
        high = min(count, low + step)
        first, last = max(0, low - window), min(count, high + window)
        fit = dense(arabic, low, high) @ dense(urdu, first, last).T
        for row in range(low, high):
            start, end = max(first, row - window), min(last, row + window + 1)
            scores[row, start - row + window:end - row + window] = fit[row - low, start - first:end - first]
    return scores


def urdu_of(row) -> str:
    """The Urdu the apps show for a narration: its chain and text where the collection has them apart."""
    split = " ".join(part for part in (row.get("urduSanad"), row.get("urduText")) if isinstance(part, str) and part.strip())
    return split if split.strip() else (row.get("text_ur") or "")


def load(book: str):
    rows = json.loads((SEEDS / f"hadith_{book}.json").read_text(encoding="utf-8"))
    return sorted(rows, key=lambda row: int(row["sourceSequence"]))


def score(rows, field=urdu_of):
    """The shared names and words: scores[i, d + WINDOW] for the Arabic of row i and the Urdu of row i + d."""
    arabic, urdu = weigh(sparse([row.get("text_ar") or "" for row in rows]), sparse([field(row) for row in rows]))
    return banded(arabic, urdu)


# MARK: - A plan

def sound(plan, rows_by_id) -> list[str]:
    """What is wrong with a plan (nothing, when it may be applied)."""
    problems = []
    fields = plan.get("fields") or []
    if not fields or not set(fields) <= URDU_FIELDS:
        return [f"unknown fields {fields!r}"]
    moves, copies, joins = plan.get("moves", []), plan.get("copies", []), plan.get("joins", [])
    blanks = set(plan.get("blanks", []))
    changed_rows = [move["row"] for move in moves] + [copy["row"] for copy in copies] + [join["row"] for join in joins] + list(blanks)
    if len(set(changed_rows)) != len(changed_rows):
        twice = sorted({name for name in changed_rows if changed_rows.count(name) > 1})
        problems.append(f"changed in two ways: {twice[:5]}")
    sources = [move["takes"] for move in moves]
    if len(set(sources)) != len(sources):
        problems.append("one row's Urdu is moved to two rows")
    named = set(changed_rows) | set(sources) | {copy["takes"] for copy in copies} | {part for join in joins for part in join["order"]}
    for name in named:
        if name not in rows_by_id:
            problems.append(f"{name}: not in the collection")
    has = lambda name: name in rows_by_id and any((rows_by_id[name].get(field) or "").strip() for field in fields)
    for entry in moves + copies:
        if not has(entry["takes"]):
            problems.append(f"{entry['row']} would take the Urdu of {entry['takes']}, which has none")
    for join in joins:
        if join["row"] not in join["order"] or len(join["order"]) != 2 or not all(has(part) for part in join["order"]):
            problems.append(f"{join['row']}: a join needs its own Urdu and one other piece")
    # A row whose Urdu is moved away (or joined into another row) must not keep it too.
    gone = set(sources) | {part for join in joins for part in join["order"] if part != join["row"]}
    for name in gone:
        if name not in set(changed_rows):
            problems.append(f"{name}: its Urdu is given away but it would keep it as well")
    return problems


def changed(plan, rows_by_id):
    """row id -> the new value of each field of the plan (None = no Urdu). Every value comes from the
    file as it stood before the plan."""
    fields = plan["fields"]
    before = {name: {field: row.get(field) for field in fields} for name, row in rows_by_id.items()}
    out = {}
    for entry in plan.get("moves", []) + plan.get("copies", []):
        out[entry["row"]] = dict(before[entry["takes"]])
    for join in plan.get("joins", []):
        first, second = (before[part] for part in join["order"])
        out[join["row"]] = {field: " ".join(piece.strip() for piece in (first.get(field), second.get(field)) if isinstance(piece, str) and piece.strip()) or None
                            for field in fields}
    for name in plan.get("blanks", []):
        out[name] = {field: None for field in fields}
    return out


def apply(plan_path: Path, write: bool) -> int:
    plan = json.loads(plan_path.read_text(encoding="utf-8"))
    name = f"hadith_{plan['book']}.json"
    rows, layout = seed_io.load(name)
    by_id = {row["canonicalID"]: row for row in rows}
    problems = sound(plan, by_id)
    print(f"{plan['book']} ({', '.join(plan['fields'])}): {len(plan.get('moves', []))} rows take the Urdu of another row; "
          f"{len(plan.get('copies', []))} share one with the row that keeps it; {len(plan.get('joins', []))} are joined from two pieces; "
          f"{len(plan.get('blanks', []))} are left with none")
    if problems:
        print("NOT APPLIED:")
        for problem in problems[:20]:
            print(f"  {problem}")
        return 1
    if not write:
        return 0
    for row_id, values in changed(plan, by_id).items():
        row = by_id[row_id]
        for field, value in values.items():
            if value is None and field != "text_ur":
                row.pop(field, None)        # the chain and text are simply absent on a row without them
            else:
                row[field] = value          # the one-piece Urdu is kept as null, as the file has it
    seed_io.dump(name, rows, layout)
    print(f"written: {name}")
    return 0


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    if len(sys.argv) != 3 or sys.argv[1] not in ("check", "apply"):
        sys.exit(__doc__)
    raise SystemExit(apply(Path(sys.argv[2]), write=sys.argv[1] == "apply"))
