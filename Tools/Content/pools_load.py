"""Load the pools `zikr` and `today` from a selection file (pw/CONTENT_POOLS_CONTRACT.md), as SQL for the platform.

    pools_load.py SELECTION.json             check every reference against the seed and list the pools
    pools_load.py SELECTION.json --sql f     also write the statements (wrangler d1 execute --file f)

The selection (pools_2026-12-06.json is the one loaded on that day) names, for `zikr`, its ayat, narrations
and sayings, and for `today` the same Zikr items and the topics for day-to-day life, each with its ayat and
narrations. Every item in it was read by two readers for complete context (a passage that stands by itself)
and, for a narration, that its Arabic, Urdu and English are one narration; an item either of them flagged is
not in it.

The statements take out what this tooling loaded before (items added by 'system') and put the selection in
its place; whatever the Markaz added in the console is never touched. In `today` the topics take turns day by
day, with the Zikr items spread evenly among them. An item's topic is kept as its note, which the console
shows and the apps are not sent. An ayah and a narration go in as references only.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import math
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

SEEDS = Path(__file__).resolve().parents[2] / "DarulIrfanApp/Resources/SeedData"
HADITH_PER_CHUNK = 50   # as Tools/Content/console_baseline.py cuts a collection
TARAJUM = ("akram-ut-tarajum-ur", "akram-ut-tarajum-en")
SUNAN = {"tirmidhi", "abudawud", "nasai", "ibnmajah"}
# The ayat of prostration (22:77 is one in some schools): not put on a daily card.
SAJDAH = {(7, 206), (13, 15), (16, 50), (17, 109), (19, 58), (22, 18), (22, 77), (25, 60), (27, 26), (32, 15), (38, 24), (41, 38), (53, 62), (84, 21), (96, 19)}
TOPIC = {"salah": "Salah", "sabr": "Patience", "shukr": "Gratitude", "tawakkul": "Trust in Allah", "tawbah": "Repentance",
         "sidq-amanah": "Truthfulness and trusts", "parents": "Parents", "family": "Family", "kinship-neighbours": "Kin and neighbours",
         "mercy": "Mercy and kindness", "anger-forgiveness": "Anger and forgiving", "tongue": "The tongue", "humility": "Humility",
         "halal-earning": "Lawful earning", "charity": "Charity", "brotherhood": "Brotherhood", "helping-others": "Helping others",
         "knowledge": "Knowledge", "ikhlas": "Sincerity", "dua": "Dua", "akhirah": "The Hereafter",
         "love-allah-messenger": "Love of Allah and His Messenger", "contentment": "Contentment", "istiqamah": "Steadfastness",
         "akhlaq": "Good character", "justice": "Justice", "haya": "Modesty"}
POOL_ROWS = {"today": ("Today", "آج", 2, "The day's ayah, narration and saying on Today: Ayah of the Day, Hadith of the Day and Aqwal-e-Sheikh.")}


def load(name):
    return json.loads((SEEDS / f"{name}.json").read_text(encoding="utf-8"))


def item_id(pool, kind, ref) -> str:
    return "pi-" + hashlib.sha256("|".join((pool, kind, ref)).encode("utf-8")).hexdigest()[:16]


def sql(value) -> str:
    if value is None:
        return "NULL"
    if isinstance(value, int):
        return str(value)
    return "'" + str(value).replace("'", "''") + "'"


def clean(text: str) -> str:
    return re.sub(r"[ \t]+", " ", text.replace("\r", "")).strip()


class Seed:
    def __init__(self):
        self.have = {(row["editionID"], row["surahNumber"], row["ayahNumber"]) for row in load("quran_translations") if row["editionID"] in TARAJUM}
        self.books: dict[str, dict] = {}
        self.english = {row["id"]: row for row in load("aqwal_e_sheikh")}
        self.urdu = {row["id"]: row for row in load("aqwal_urdu")}

    def ayah(self, ref, problems):
        match = re.fullmatch(r"(\d+):(\d+)(?:-(\d+))?", ref)
        if not match:
            problems.append(f"ayah {ref}: not a reference")
            return None
        surah, start, end = int(match[1]), int(match[2]), int(match[3] or match[2])
        if not (1 <= surah <= 114 and 1 <= start <= end < start + 10):
            problems.append(f"ayah {ref}: not a run of at most ten")
        for ayah in range(start, end + 1):
            if (surah, ayah) in SAJDAH:
                problems.append(f"ayah {ref}: holds an ayah of prostration ({surah}:{ayah})")
            for edition in TARAJUM:
                if (edition, surah, ayah) not in self.have:
                    problems.append(f"ayah {ref}: {edition} has no {surah}:{ayah}")
        return surah, start, end

    def hadith(self, ref, problems):
        book = ref.split("|")[0]
        if book not in self.books:
            path = SEEDS / f"hadith_{book}.json"
            self.books[book] = {row["canonicalID"]: row for row in json.loads(path.read_text(encoding="utf-8"))} if path.exists() else {}
        row = self.books[book].get(ref)
        if row is None:
            problems.append(f"hadith {ref}: not in the seed")
            return None
        urdu = (row.get("urduText") or row.get("text_ur") or "").strip()
        for name, text in (("Arabic", row.get("text_ar")), ("Urdu", urdu), ("English", row.get("text_en"))):
            if not (text or "").strip():
                problems.append(f"hadith {ref}: no {name}")
        if book in SUNAN:
            grades = [str(grade).lower() for grade in row.get("grades") or []]
            if not grades or not all(("sahih" in grade or "hasan" in grade) and "daif" not in grade and "da'if" not in grade for grade in grades):
                problems.append(f"hadith {ref}: a grader does not call it sound ({row.get('grades')})")
        return str(math.ceil(max(int(row["sourceSequence"]), 1) / HADITH_PER_CHUNK))

    def saying(self, key, problems):
        if key not in self.english or key not in self.urdu:
            problems.append(f"saying {key}: not in the seed")
            return None
        link = self.urdu[key].get("sourceUrl") or self.english[key].get("sourceUrl")
        if link and not link.startswith("https://"):
            problems.append(f"saying {key}: its link is not https")
        return {"text_urdu": clean(self.urdu[key]["text"]), "text_english": clean(self.english[key]["text"]),
                "attribution_urdu": clean(self.urdu[key]["attribution"]), "attribution_english": clean(self.english[key]["attribution"]), "link": link}


def spread(many, few):
    """`few` set evenly among `many`, keeping each list's own order."""
    if not few:
        return list(many)
    out, step, taken = [], (len(many) + len(few)) / len(few), 0
    rest = iter(many)
    for position in range(len(many) + len(few)):
        if taken < len(few) and position >= round(taken * step):
            out.append(few[taken])
            taken += 1
        else:
            out.append(next(rest))
    return out


def in_turn(lists):
    """One from each list in turn, until all are used."""
    out, longest = [], max((len(items) for items in lists), default=0)
    for index in range(longest):
        out += [items[index] for items in lists if index < len(items)]
    return out


def build(selection):
    seed, problems = Seed(), []
    pools = {}

    def rows(pool, kind, pairs):   # pairs: (ref or saying id, topic)
        out, seen, spans = [], set(), []
        for ref, topic in pairs:
            if ref in seen:
                problems.append(f"{pool} {kind} {ref}: twice")
                continue
            seen.add(ref)
            row = {"id": item_id(pool, kind, ref), "kind": kind, "note": topic}
            if kind == "ayah":
                span = seed.ayah(ref, problems)
                if span:
                    for other in spans:
                        if other[0] == span[0] and not (span[2] < other[1] or span[1] > other[2]):
                            problems.append(f"{pool} ayah {ref}: overlaps {other[0]}:{other[1]}-{other[2]}")
                    spans.append(span)
                row["ref"] = ref
            elif kind == "hadith":
                row["ref"], row["chunk"] = ref, seed.hadith(ref, problems)
            else:
                row.update(seed.saying(ref, problems) or {})
            out.append(row)
        return out

    zikr = selection["zikr"]
    pools["zikr"] = (rows("zikr", "ayah", [(ref, "Zikr") for ref in zikr["ayat"]]) + rows("zikr", "hadith", [(ref, "Zikr") for ref in zikr["hadith"]])
                     + rows("zikr", "saying", [(key, "Zikr") for key in zikr["sayings"]]))
    today = selection["today"]
    for topic in today["topics"]:
        if topic["id"] not in TOPIC:
            problems.append(f"topic {topic['id']}: no short name")
    ayat = spread(in_turn([[(ref, TOPIC.get(topic["id"], topic["id"])) for ref in topic["ayat"]] for topic in today["topics"]]), [(ref, "Zikr") for ref in today["zikr"]["ayat"]])
    hadith = spread(in_turn([[(ref, TOPIC.get(topic["id"], topic["id"])) for ref in topic["hadith"]] for topic in today["topics"]]), [(ref, "Zikr") for ref in today["zikr"]["hadith"]])
    pools["today"] = rows("today", "ayah", ayat) + rows("today", "hadith", hadith) + rows("today", "saying", [(key, "Zikr") for key in today["zikr"]["sayings"]])
    return pools, problems


def statements(pools, now: datetime) -> str:
    at = now.strftime("%Y-%m-%dT%H:%M:%SZ")
    floor = max(0, int((now - datetime(2026, 1, 1, tzinfo=timezone.utc)).total_seconds() // 60))
    out = []
    for pool, items in pools.items():
        if pool in POOL_ROWS:
            title, title_urdu, position, note = POOL_ROWS[pool]
            out.append("INSERT OR IGNORE INTO content_pools(id,title,title_urdu,note,position,created_by,created_at,updated_at) "
                       f"VALUES({sql(pool)},{sql(title)},{sql(title_urdu)},{sql(note)},{position},'system',{sql(at)},{sql(at)});")
        out.append(f"DELETE FROM content_pool_items WHERE pool_id={sql(pool)} AND added_by='system';")
        # After anything the Markaz added themselves, which keeps its place.
        for position, row in enumerate(items, start=1):
            values = [row["id"], pool, row["kind"], row.get("ref"), row.get("chunk"), row.get("text_urdu"), row.get("text_english"),
                      row.get("attribution_urdu"), row.get("attribution_english"), row.get("link"), row.get("note"), 1, position, "system", at, at]
            out.append("INSERT OR IGNORE INTO content_pool_items(id,pool_id,kind,ref,chunk,text_urdu,text_english,attribution_urdu,attribution_english,"
                       f"link,note,shown,position,added_by,added_at,updated_at) VALUES({','.join(sql(value) for value in values)});")
    out.append(f"INSERT OR IGNORE INTO content_settings(key,value,updated_at) VALUES('pools:revision','0',{sql(at)});")
    out.append(f"UPDATE content_settings SET value=CAST(MAX(CAST(value AS INTEGER),{floor})+1 AS TEXT),updated_at={sql(at)} WHERE key='pools:revision';")
    return "\n".join(out) + "\n"


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("selection", type=Path)
    parser.add_argument("--sql", type=Path, help="write the statements that load the pools to this file")
    args = parser.parse_args()
    pools, problems = build(json.loads(args.selection.read_text(encoding="utf-8")))
    for pool, items in pools.items():
        count = lambda kind: sum(1 for row in items if row["kind"] == kind)
        print(f"pool {pool}: {count('ayah')} ayat items, {count('hadith')} narrations, {count('saying')} sayings")
    if problems:
        print("NOT WRITTEN:")
        for problem in problems:
            print(f"  {problem}")
        return 1
    if args.sql:
        args.sql.write_text(statements(pools, datetime.now(timezone.utc)), encoding="utf-8", newline="\n")
        print(f"written: {args.sql}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
