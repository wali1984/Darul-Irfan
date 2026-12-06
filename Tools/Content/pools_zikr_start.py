"""The first items of the pools `zikr` and `today` (pw/CONTENT_POOLS_CONTRACT.md), as SQL for the platform.

    pools_zikr_start.py             check every reference against the seed and list the pool
    pools_zikr_start.py --sql f     also write the statements that load it (wrangler d1 execute --file f)
    pools_zikr_start.py --sql f --again   the same, replacing what this tool loaded before
    pools_zikr_start.py --pool today ...  the pool Today's daily cards draw from: made if it is
                                          not there, with the same items in another order

A pool is the Markaz's to keep from the console; this only gives each a start,
once. What was chosen:

  Qur'an   every place where Akram-ut-Tarajum speaks of Allah's Zikr as something
           done, commanded, praised or neglected. An ayah that reads as half a
           sentence stands with the ayat it belongs to, where the run is short
           enough for the apps' panel to show whole (120 Arabic letters); a longer
           run is not used, and its ayat stand singly where each reads complete.
  Hadith   the chapters on the virtue of Zikr, of its gatherings and of tasbih and
           tahlil in Bukhari, Muslim, Tirmidhi, Abu Dawud and Ibn Majah: each
           narration once (where the collections repeat one, the first in that
           order), only narrations the apps hold in Arabic, Urdu and English, and
           from the three Sunan only those none of the seed's graders calls weak.
  Sayings  those of the app's Aqwal-e-Sheikh that speak of Zikr.

An ayah and a narration go in as references only; the statements carry no word of
either. Loading twice changes nothing (ids are made from the reference).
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
POOL = "zikr"
# The pools this tool starts. `today` (Today's Ayah of the Day, Hadith of the Day and
# Aqwal-e-Sheikh cards) begins with the same items (the owner: "start with all Zikr related"),
# each kind turned half-way round, so the two screens do not show the same item on the same day.
POOLS = {
    "zikr": None,
    "today": {"title": "Today", "title_urdu": "آج", "position": 2,
              "note": "The day's ayah, narration and saying on Today: Ayah of the Day, Hadith of the Day and Aqwal-e-Sheikh."},
}
HADITH_PER_CHUNK = 50   # as Tools/Content/console_baseline.py cuts a collection
TARAJUM = ("akram-ut-tarajum-ur", "akram-ut-tarajum-en")

AYAT = """
13:28 2:114 2:152 2:198 2:200 2:203 2:239 3:41 3:135 3:191 4:103 4:142 5:91 7:201 7:205 8:2 8:45
18:23-24 18:28 18:100-101 20:14 20:33-34 20:42 20:124 22:35 24:36 24:37 29:45 33:21 33:35
33:41-42 38:17-19 39:22 39:23 43:36 53:29 57:16 58:19 62:9 62:10 63:9 72:16-17 73:6-8 76:25-26 87:14-15
""".split()

HADITH = """
bukhari|6407|6431 bukhari|7405|7431 muslim|6808|6809 tirmidhi|3375|3408 tirmidhi|3377|3410 bukhari|6408|6432
muslim|6855|6856 muslim|6857|6858 muslim|6853|6854 muslim|6966|6967 muslim|826|827 ibnmajah|3792|3792
abudawud|4855|4855 abudawud|4856|4856 tirmidhi|3383|3416 bukhari|6403|6427 bukhari|6405|6429
bukhari|6406|6430 muslim|6843|6844 muslim|6847|6848 muslim|6848|6849 muslim|6852|6853 muslim|534|535
ibnmajah|3811|3811 ibnmajah|3809|3809 muslim|6913|6914
muslim|6915|6916 bukhari|843|846 bukhari|844|847 muslim|1352|1353 tirmidhi|3410|3443 muslim|6862|6863
abudawud|1501|1501
""".split()

SAYINGS = """
aqwal-almurshid-tv-ep194-2017-08-03-0342 aqwal-almurshid-tv-ep021-2014-09-25-0218 aqwal-almurshid-tv-ep089-2015-11-15-1455
aqwal-almurshid-tv-ep122-2016-04-06-0209 aqwal-almurshid-tv-ep025-2014-10-15-1364 aqwal-almurshid-tv-ep131-2016-08-08-1032
aqwal-almurshid-tv-ep193-2017-07-29-1088 aqwal-almurshid-tv-ep034-2015-01-06-0307 aqwal-almurshid-tv-ep017-2014-08-25-1874
aqwal-almurshid-tv-ep052-2015-04-20-1295 aqwal-almurshid-tv-ep203-2017-10-19-1236 aqwal-almurshid-tv-ep212-2017-12-04-0326
aqwal-almurshid-tv-ep063-2015-07-01-1510 aqwal-almurshid-tv-ep064-2015-07-15-1128 aqwal-almurshid-tv-ep027-2014-11-25-0202
aqwal-almurshid-tv-ep087-2015-11-05-1220 aqwal-almurshid-tv-ep140-2016-08-22-2091 aqwal-almurshid-tv-ep161-2016-12-18-1932
aqwal-almurshid-tv-ep178-2017-04-08-1633 aqwal-almurshid-tv-ep210-2017-11-17-0239
""".split()


def load(name):
    return json.loads((SEEDS / f"{name}.json").read_text(encoding="utf-8"))


def item_id(*parts: str) -> str:
    return "pi-" + hashlib.sha256("|".join((POOL,) + parts).encode("utf-8")).hexdigest()[:16]


def sql(value) -> str:
    if value is None:
        return "NULL"
    if isinstance(value, int):
        return str(value)
    return "'" + str(value).replace("'", "''") + "'"


def clean(text: str) -> str:
    return re.sub(r"[ \t]+", " ", text.replace("\r", "")).strip()


def build():
    problems, rows = [], []
    have = {(row["editionID"], row["surahNumber"], row["ayahNumber"]) for row in load("quran_translations") if row["editionID"] in TARAJUM}
    seen = set()
    for ref in AYAT:
        match = re.fullmatch(r"(\d+):(\d+)(?:-(\d+))?", ref)
        surah, start, end = int(match[1]), int(match[2]), int(match[3] or match[2])
        if ref in seen or not (1 <= surah <= 114 and 1 <= start <= end < start + 10):
            problems.append(f"ayah {ref}: repeated or not a run of at most ten")
        seen.add(ref)
        for edition in TARAJUM:
            missing = [ayah for ayah in range(start, end + 1) if (edition, surah, ayah) not in have]
            if missing:
                problems.append(f"ayah {ref}: {edition} has no {surah}:{missing}")
        rows.append({"id": item_id("ayah", ref), "kind": "ayah", "ref": ref})

    books = {}
    for ref in HADITH:
        book = ref.split("|")[0]
        if book not in books:
            books[book] = {row["canonicalID"]: row for row in load(f"hadith_{book}")}
        row = books[book].get(ref)
        if ref in seen or row is None:
            problems.append(f"hadith {ref}: repeated or not in the seed")
            continue
        seen.add(ref)
        urdu = (row.get("urduText") or row.get("text_ur") or "").strip()
        for name, text in (("Arabic", row.get("text_ar")), ("Urdu", urdu), ("English", row.get("text_en"))):
            if not (text or "").strip():
                problems.append(f"hadith {ref}: no {name}")
        chunk = str(math.ceil(max(int(row["sourceSequence"]), 1) / HADITH_PER_CHUNK))
        rows.append({"id": item_id("hadith", ref), "kind": "hadith", "ref": ref, "chunk": chunk, "label": f"{book} {row['displayNumber']}"})

    english = {row["id"]: row for row in load("aqwal_e_sheikh")}
    urdu = {row["id"]: row for row in load("aqwal_urdu")}
    for key in SAYINGS:
        if key in seen or key not in english or key not in urdu:
            problems.append(f"saying {key}: repeated or not in the seed")
            continue
        seen.add(key)
        link = urdu[key].get("sourceUrl") or english[key].get("sourceUrl")
        if link and not link.startswith("https://"):
            problems.append(f"saying {key}: its link is not https")
        rows.append({"id": item_id("saying", key), "kind": "saying", "text_urdu": clean(urdu[key]["text"]), "text_english": clean(english[key]["text"]),
                     "attribution_urdu": clean(urdu[key]["attribution"]), "attribution_english": clean(english[key]["attribution"]), "link": link})
    if POOLS[POOL]:
        turned = []
        for kind in ("ayah", "hadith", "saying"):
            of_kind = [row for row in rows if row["kind"] == kind]
            turned += of_kind[len(of_kind) // 2:] + of_kind[:len(of_kind) // 2]
        rows = turned
    return rows, problems


def statements(rows, now: datetime, again: bool = False) -> str:
    at = now.strftime("%Y-%m-%dT%H:%M:%SZ")
    floor = max(0, int((now - datetime(2026, 1, 1, tzinfo=timezone.utc)).total_seconds() // 60))
    # --again: the items this tool loaded are taken out first, so the pool is this list in this
    # order. Only for before the Markaz has touched the pool; what they added is never removed.
    out = [f"DELETE FROM content_pool_items WHERE pool_id={sql(POOL)} AND added_by='system';"] if again else []
    made = POOLS[POOL]
    if made:
        out.append("INSERT OR IGNORE INTO content_pools(id,title,title_urdu,note,position,created_by,created_at,updated_at) "
                   f"VALUES({sql(POOL)},{sql(made['title'])},{sql(made['title_urdu'])},{sql(made['note'])},{made['position']},'system',{sql(at)},{sql(at)});")
    for position, row in enumerate(rows, start=1):
        values = [row["id"], POOL, row["kind"], row.get("ref"), row.get("chunk"), row.get("text_urdu"), row.get("text_english"),
                  row.get("attribution_urdu"), row.get("attribution_english"), row.get("link"), None, 1, position, "system", at, at]
        out.append("INSERT OR IGNORE INTO content_pool_items(id,pool_id,kind,ref,chunk,text_urdu,text_english,attribution_urdu,attribution_english,"
                   f"link,note,shown,position,added_by,added_at,updated_at) VALUES({','.join(sql(value) for value in values)});")
    # The revision is raised as the platform raises it, so the apps are sent the pool.
    out.append(f"INSERT OR IGNORE INTO content_settings(key,value,updated_at) VALUES('pools:revision','0',{sql(at)});")
    out.append(f"UPDATE content_settings SET value=CAST(MAX(CAST(value AS INTEGER),{floor})+1 AS TEXT),updated_at={sql(at)} WHERE key='pools:revision';")
    return "\n".join(out) + "\n"


def main() -> int:
    global POOL
    sys.stdout.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--sql", type=Path, help="write the statements that load the pool to this file")
    parser.add_argument("--again", action="store_true", help="first take out what this tool loaded before (before the Markaz has touched the pool)")
    parser.add_argument("--pool", choices=sorted(POOLS), default=POOL, help="the pool to start (default: zikr)")
    args = parser.parse_args()
    POOL = args.pool
    rows, problems = build()
    count = lambda kind: sum(1 for row in rows if row["kind"] == kind)
    print(f"pool {POOL}: {count('ayah')} ayat items, {count('hadith')} narrations, {count('saying')} sayings")
    print("  narrations: " + ", ".join(row["label"] for row in rows if row["kind"] == "hadith"))
    if problems:
        print("NOT WRITTEN:")
        for problem in problems:
            print(f"  {problem}")
        return 1
    if args.sql:
        args.sql.write_text(statements(rows, datetime.now(timezone.utc), args.again), encoding="utf-8", newline="\n")
        print(f"written: {args.sql}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
