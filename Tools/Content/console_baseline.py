"""The Markaz console's baseline: the texts exactly as the apps ship them, cut
into small files for the console to read (pw/CONTENT_CONSOLE_CONTRACT.md, 3).

    console_baseline.py              build into --out and print what was made
    console_baseline.py --upload     also send it to storage and make it the baseline in use

One folder per seed version: content/base/<version>/index.json lists the works
(their chunks, fields and unit counts), content/base/<version>/<kind>/<id>/<chunk>.json
holds a chunk's units. content/base/current.json names the version in use and is
written last, so the console never sees half a baseline.

A unit's chunk is a pure function of the unit (a surah, a page's block of 25, a
narration's block of 50), so chunks never move between versions.

Nothing here changes a word: fields are copied as they are. The Qur'an's Arabic
is included only as context beside its translation.
"""
import argparse
import json
import math
import os
import re
import sys
from collections import OrderedDict, defaultdict
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
SEEDS = REPO / "DarulIrfanApp" / "Resources" / "SeedData"
DEFAULT_OUT = Path(os.environ.get("DARUL_CONSOLE_OUT", REPO.parents[2] / "outputs" / "content-console" / "base"))
DEFAULT_KEYS = Path(os.environ.get("DARUL_CLOUDFLARE_MD", REPO.parents[1] / "cloudflare.md"))
BUCKET = "darul-irfan-media"
ROOT = "content/base"

PAGES_PER_CHUNK = 25
HADITH_PER_CHUNK = 50

TRANSLATIONS = OrderedDict([
    ("akram-ut-tarajum-ur", ("Akram-ut-Tarajum (Urdu)", "اکرم التراجم", "ur")),
    ("akram-ut-tarajum-en", ("Akram-ut-Tarajum (English)", None, "en")),
    ("asrar-at-tanzil-en", ("Asrar-at-Tanzil, translation of the ayat (English)", None, "en")),
])
BOOK_GROUPS = {
    "quranTafsir": "Tafsir volumes", "books": "Books", "booklets": "Booklets",
    "sufiPoetry": "Poetry", "trainingCourses": "Training courses",
}
HADITH_FIELDS = [("urduSanad", "Chain (Urdu)"), ("urduText", "Text (Urdu)"), ("text_ur", "Urdu"), ("chapterTitleUrdu", "Chapter title (Urdu)")]
SCRIPT = {"ur": "urdu", "ar": "arabic", "pa": "urdu"}


def load(name):
    return json.loads((SEEDS / f"{name}.json").read_text(encoding="utf-8"))


def dump(value):
    return json.dumps(value, ensure_ascii=False, separators=(",", ":")).encode("utf-8")


def natural(text):
    return [int(part) if part.isdigit() else part for part in re.split(r"(\d+)", text)]


class Baseline:
    def __init__(self):
        self.files = {}   # path under the version folder -> bytes
        self.works = []

    def add(self, work, chunks):
        """chunks: ordered {chunk id: (label, [units])}"""
        listed = []
        for chunk_id, (label, units) in chunks.items():
            if not units:
                continue
            self.files[f"{work['id'].replace(':', '/')}/{chunk_id}.json"] = dump({"work": work["id"], "chunk": chunk_id, "units": units})
            listed.append({"id": chunk_id, "label": label, "units": len(units)})
        if not listed:
            return
        self.works.append({**work, "units": sum(item["units"] for item in listed), "chunks": listed})


def translations(base):
    surahs = {row["id"]: row for row in load("quran_surahs")}
    arabic = {(row["surahNumber"], row["ayahNumber"]): row["textArabic"] for row in load("quran_ayahs")}
    by_edition = defaultdict(lambda: defaultdict(list))
    for row in load("quran_translations"):
        by_edition[row["editionID"]][row["surahNumber"]].append(row)
    for edition, (title, title_urdu, language) in TRANSLATIONS.items():
        chunks = OrderedDict()
        for number in sorted(by_edition.get(edition, {})):
            rows = sorted(by_edition[edition][number], key=lambda row: row["ayahNumber"])
            units = [{
                "key": f"{number}:{row['ayahNumber']}", "label": f"{number}:{row['ayahNumber']}",
                "context": [{"label": "Arabic", "text": arabic.get((number, row["ayahNumber"]), ""), "script": "quran"}],
                "fields": {"text": row["text"]},
            } for row in rows]
            chunks[str(number)] = (f"{number}. {surahs[number]['nameTransliterated']}", units)
        work = {"id": f"translation:{edition}", "kind": "translation", "group": "Qur'an translations", "title": title,
                "language": language, "fields": [{"name": "text", "label": "Translation", "script": SCRIPT.get(language, "latin")}]}
        if title_urdu:
            work["titleUrdu"] = title_urdu
        base.add(work, chunks)


def books(base):
    items = {item["id"]: item for item in load("library_items")}
    pages = defaultdict(list)
    for row in load("book_pages"):
        pages[row["bookID"]].append(row)
    order = {group: index for index, group in enumerate(BOOK_GROUPS.values())}

    def place(book_id):
        item = items[book_id]
        return (order.get(BOOK_GROUPS.get(item.get("category"), "Books"), 99), natural(book_id))

    for book_id in sorted(pages, key=place):
        item = items[book_id]
        chunks = OrderedDict()
        grouped = defaultdict(list)
        for row in sorted(pages[book_id], key=lambda row: row["page"]):
            grouped[math.ceil(max(row["page"], 1) / PAGES_PER_CHUNK)].append(row)
        for number in sorted(grouped):
            rows = grouped[number]
            units = []
            for row in rows:
                unit = {"key": str(row["page"]), "label": f"Page {row['page']}", "fields": {"text": row["text"]}}
                if row.get("layout"):
                    unit["layout"] = row["layout"]
                units.append(unit)
            first, last = rows[0]["page"], rows[-1]["page"]
            chunks[str(number)] = (f"Pages {first}–{last}" if first != last else f"Page {first}", units)
        language = item.get("language") or "ur"
        work = {"id": f"book:{book_id}", "kind": "book", "group": BOOK_GROUPS.get(item.get("category"), "Books"),
                "title": item["title"], "language": language,
                "fields": [{"name": "text", "label": "Text", "script": SCRIPT.get(language, "latin")}]}
        if item.get("titleUrdu"):
            work["titleUrdu"] = item["titleUrdu"]
        given = item.get("downloadUrls") or []
        links = [link for link in (given if isinstance(given, list) else re.findall(r"https?://[^'\"\s\]]+", given))
                 if isinstance(link, str) and link.lower().endswith(".pdf")]
        if links:
            work["print"] = links[0]
        base.add(work, chunks)


def hadith(base):
    for book in load("hadith_books")["books"]:
        path = SEEDS / f"hadith_{book['id']}.json"
        if not path.exists():
            continue
        rows = json.loads(path.read_text(encoding="utf-8"))
        present = [name for name, _ in HADITH_FIELDS if any(isinstance(row.get(name), str) and row[name].strip() for row in rows)]
        if not present:
            continue
        grouped = defaultdict(list)
        for row in sorted(rows, key=lambda row: int(row["sourceSequence"])):
            # The apps show the chain and text when a narration has them, and the one Urdu field otherwise.
            split = any(isinstance(row.get(name), str) and row[name].strip() for name in ("urduSanad", "urduText"))
            fields = OrderedDict()
            for name, _ in HADITH_FIELDS:
                if name == "text_ur" and split:
                    continue
                if isinstance(row.get(name), str) and row[name].strip():
                    fields[name] = row[name]
            if not fields:
                continue
            context = []
            if row.get("text_ar"):
                context.append({"label": "Arabic", "text": row["text_ar"], "script": "arabic"})
            if row.get("text_en"):
                context.append({"label": "English", "text": row["text_en"], "script": "latin"})
            grouped[math.ceil(max(int(row["sourceSequence"]), 1) / HADITH_PER_CHUNK)].append(
                {"key": row["canonicalID"], "label": f"No. {row['displayNumber']}", "context": context, "fields": fields})
        chunks = OrderedDict()
        for number in sorted(grouped):
            units = grouped[number]
            first, last = units[0]["label"][4:], units[-1]["label"][4:]
            chunks[str(number)] = (f"Nos. {first}–{last}" if first != last else f"No. {first}", units)
        labels = dict(HADITH_FIELDS)
        work = {"id": f"hadith:{book['id']}", "kind": "hadith", "group": "Hadith (Urdu)", "title": book["titleEnglish"], "language": "ur",
                "fields": [{"name": name, "label": labels[name], "script": "urdu"} for name in present]}
        if book.get("titleUrdu"):
            work["titleUrdu"] = book["titleUrdu"]
        base.add(work, chunks)


def build():
    manifest = load("manifest")
    base = Baseline()
    translations(base)
    books(base)
    hadith(base)
    index = {"version": manifest["version"], "corrections": int(manifest.get("corrections", 0)),
             "generatedAt": manifest.get("generatedAt"), "works": base.works}
    for work in base.works:
        if not re.fullmatch(r"[a-z]+:[A-Za-z0-9._-]{1,90}", work["id"]):
            sys.exit(f"work id the console cannot address: {work['id']}")
    return manifest["version"], index, base.files


def storage(keys_file):
    import boto3
    text = Path(keys_file).read_text(encoding="utf-8")
    section = text[text.index("# R2 upload token"):]
    section = section[:section.index("# Realtime SFU")] if "# Realtime SFU" in section else section
    key = re.search(r"Access Key ID\s+(\S+)", section).group(1)
    secret = re.search(r"Secret Access Key\s+(\S+)", section).group(1)
    endpoint = re.search(r"(https://\S+\.r2\.cloudflarestorage\.com)", section).group(1)
    return boto3.client("s3", endpoint_url=endpoint, aws_access_key_id=key, aws_secret_access_key=secret, region_name="auto")


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT)
    parser.add_argument("--upload", action="store_true")
    parser.add_argument("--keys", type=Path, default=DEFAULT_KEYS)
    args = parser.parse_args()

    version, index, files = build()
    folder = args.out / str(version)
    for name, body in files.items():
        target = folder / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(body)
    (folder / "index.json").write_bytes(dump(index))

    kinds = defaultdict(lambda: [0, 0])
    for work in index["works"]:
        kinds[work["kind"]][0] += 1
        kinds[work["kind"]][1] += work["units"]
    print(f"baseline {version} (corrections {index['corrections']}): {len(index['works'])} works, {len(files)} chunk files, "
          f"{sum(len(body) for body in files.values()) / 1e6:.1f} MB, largest {max(len(body) for body in files.values()) / 1e3:.0f} KB")
    for kind, (count, units) in kinds.items():
        print(f"  {kind}: {count} works, {units} units")
    print(f"written to {folder}")
    if not args.upload:
        return

    client = storage(args.keys)

    def send(item):
        name, body = item
        client.put_object(Bucket=BUCKET, Key=f"{ROOT}/{version}/{name}", Body=body, ContentType="application/json; charset=utf-8")
        return name

    done = 0
    with ThreadPoolExecutor(16) as pool:
        for _ in pool.map(send, files.items()):
            done += 1
            if done % 500 == 0:
                print(f"  {done}/{len(files)}", flush=True)
    send(("index.json", dump(index)))
    # Read back before the console is pointed at it.
    listed = 0
    token = None
    while True:
        answer = client.list_objects_v2(Bucket=BUCKET, Prefix=f"{ROOT}/{version}/", **({"ContinuationToken": token} if token else {}))
        listed += answer.get("KeyCount", 0)
        token = answer.get("NextContinuationToken")
        if not token:
            break
    if listed < len(files) + 1:
        sys.exit(f"storage holds {listed} files, expected {len(files) + 1}: current.json not moved")
    client.put_object(Bucket=BUCKET, Key=f"{ROOT}/current.json", Body=dump({"version": version}), ContentType="application/json; charset=utf-8")
    print(f"uploaded {len(files) + 1} files; content/base/current.json now names {version}")


if __name__ == "__main__":
    main()
