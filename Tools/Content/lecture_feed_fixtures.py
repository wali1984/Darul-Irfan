"""Write the fixtures of the platform's lectures-feed tests (Server/test/lectures.test.ts).

The platform gathers the site's lectures itself (pw/MEDIA_FEED_CONTRACT.md) and must build each
item exactly as the scripts in this folder build it for the seed, or a lecture would be listed
twice. Its tests hold it to them on the site's own pages. This writes what they compare against:

* lectures-<year>.html and video-lectures-1.html: the year's list and the first page of the video
  list, whole, byte for byte as the site sent them;
* lectures-<year>.json: what official_site.py reads from each of the two pages; the seed's rows
  for the lectures of that list as they stand today; and a few short pieces of markup that are
  easy to read wrongly (PIECES below), each with what official_site.py reads from it.

The seed's rows are a record of that day. A title corrected in the seed later does not change
them, and the tests do not read the seed, so a correction never fails a platform test.

    python Tools/Content/lecture_feed_fixtures.py --year 2026 [--cache DIR]
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from datetime import date
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "ContentIngest"))

import official_site as site  # noqa: E402
from seed_io import IOS_ROOT, load  # noqa: E402

FIXTURES = IOS_ROOT / "Server" / "test" / "fixtures"
LECTURE_ID = re.compile(r"/lectures?/(\d+)/")
S = site.SITE
SHEIKH = "By Sheikh-e-Silsila Naqshbandia Owaisiah Hazrat Ameer Abdul Qadeer Awan (MZA)"


def row(number: int, slug: str, day: str, title: str, title_attribute: str | None = None, text: str | None = None,
        mp3: bool = True, video: bool = False) -> str:
    """One lecture of a year's list, in the site's own markup."""
    attribute = f'data-title="{title}"' if title_attribute is None else title_attribute
    href = f"{S}/lecture/{number}/{slug}.html"
    audio = (f'<div class="col-md-9 lecture-audio"><a download="{slug}.mp3" target="_blank" data-source="audio-lecture-page" '
             f'data-linktype="audio-mp3" {attribute}  data-id="{number}" class="custom-links" href="{S}/uploads/{number}/{slug}.mp3">'
             f'Download (mp3)</a>&nbsp;&nbsp;<audio controls preload="none"><source src="{S}//uploads/{number}/{slug}.mp3" '
             f'type="audio/mpeg">Your browser does not support the audio element.</audio></div>') if mp3 else ""
    watch = (f'<div class="col-md-9 lecture-audio-icons"><a data-source="audio-lecture-page" data-linktype="youtube-link" {attribute} '
             f'data-id="{number}" class="custom-links" target="_blank" href="{href}">YouTube Video (click to view)</a></div>') if video else ""
    return (f'<div class="lectures-not-uploaded"><div class="col-md-12 lecture-title"><a data-source="audio-lecture-page" '
            f'data-linktype="title" {attribute} data-id="{number}" style="color:#ff6b57 !important;" href="{href}">'
            f'<span class="lecture-urdu-heading">{title if text is None else text}</span></a></div>\n'
            f'\t<div class="icon-user theme-color col-md-12 lecture-date hidden-xs hidden-sm">\n'
            f'\t\t<span class="margin-left-5 font-family hidden-xs hidden-sm">{SHEIKH}</span>\n\t</div>\n'
            f'\t<div class="icon-calendar theme-color col-md-12 lecture-date hidden-xs hidden-sm margin-left-5" style="margin-top:0px">\n'
            f'\t\t<span class="margin-left-5 font-family hidden-xs hidden-sm">{day}</span>\n\t</div>\n'
            f'\t<div class="col-md-3"><img style="width: 100%;" src="{S}/assets/images/icons/file-format2.png" alt="mp3 file">'
            f'<span style="font-size: 11px;">MP3</span></div>{audio}{watch}</div>')


def entry(number: int, slug: str, day: str, title: str, video: str, picture: str | None = None) -> str:
    """One item of the video list, in the site's own markup (its video block is written in single quotes)."""
    alt = f"Watch {slug} YouTube Video" if picture is None else picture
    return (f'<hr>\n<div>\n\t<h2 class="listing-urdu-heading" ><a data-source="event-listing-page" data-linktype="event-title" '
            f'data-title="{title}" data-id="{number}" href="{S}/lecture/{number}/{slug}.html">{title}</a></h2>\n'
            f'\t<p><span class="icon-user theme-color hidden-xs hidden-sm"></span><span class="margin-left-5 hidden-xs hidden-sm">{SHEIKH}</span></p>\n'
            f'\t<p><span class="icon-pointer theme-color hidden-xs hidden-sm"></span><span class="margin-left-5 hidden-xs hidden-sm">Munara, Chakwal, Pakistan</span></p>\n'
            f'\t<p><span class="icon-calendar theme-color hidden-xs hidden-sm margin-left-5"></span><span class="margin-left-5 hidden-xs hidden-sm">{day}</span></p>\n'
            f"\t<div class='margin-25'>\n\t\t<div><div data-linktype='youtube' data-title='{title}' data-id='{number}' "
            f"data-source='event-linting-page'  class='youtube c-margin-t-10 c-margin-b-10' id='{video}' "
            f"data-link='https://www.youtube.com/embed/{video}'><img style='width:100%' class='youTubeThumbnail' alt='{alt}' "
            f"src='https://img.youtube.com/vi/{video}/hqdefault.jpg' /><span class='youtubeBtn'></span></div></div></div></div>")


def page(*parts: str) -> str:
    return "<!DOCTYPE html>\n<html><head><title>Lectures</title></head><body><div class=\"tab-content\">\n" + "\n".join(parts) + "\n</div></body></html>\n"


# Short pieces in the site's own markup that are easy to read wrongly. The first two are on the
# site as they stand here (lecture 71 on /lectures/2017; item 3339 on /video-lectures/page/11).
PIECES = [
    ("a title that opens with a quotation mark, written into the attribute as it is", page(
        row(70, "2017-06-17-sabr", "17-Jun-2017", "Sabr"),
        row(71, "2017-06-18-moseebat-o-preshani-insan-k-kirdar-ka-nateeja", "18-Jun-2017", "",
            title_attribute='data-title=""Moseebat o Preshani" Insan k kirdar ka nateeja"',
            text='"Moseebat o Preshani" Insan k kirdar ka nateeja', video=True),
        row(72, "2017-06-23-shukr", "23-Jun-2017", "Shukr"))),
    ("an apostrophe inside an attribute written in single quotes", page(
        entry(3340, "2025-03-21-sabr", "21-Mar-2025", "صبر", "AAAAAAAAAAA"),
        entry(3339, "2025-03-14-sab-se-bara-mojza", "14-Mar-2025", "سب سے بڑا معجزہ", "25X2c1VviVw",
              picture="Watch Sab se bara mo'jza YouTube Video"),
        entry(3338, "2025-03-07-shukr", "07-Mar-2025", "شکر", "BBBBBBBBBBB"))),
    ("references, a comment that holds a lecture, a script that holds one, and a video's time after its id", page(
        row(80, "2026-09-04-sabr-o-shukr", "04-Sep-2026", "Sabr &amp; Shukr &#8211; &quot;Ijtima&quot;", video=True),
        "<!-- " + row(81, "2026-09-05-not-here", "05-Sep-2026", "Not here") + " -->",
        "<script>var row = '" + row(82, "2026-09-06-not-here-either", "06-Sep-2026", "Not here either") + "';</script>",
        row(83, "2026-09-11-zikr", "11-Sep-2026", "", text="ذکر\n\t\t<b>قلبی</b>  کی اہمیت ", mp3=False, video=True),
        entry(80, "2026-09-04-sabr-o-shukr", "04-Sep-2026", "Sabr &amp; Shukr &#8211; &quot;Ijtima&quot;", "tuNbtiLbf_0&t=9s"),
        "<!-- " + entry(81, "2026-09-05-not-here", "05-Sep-2026", "Not here", "CCCCCCCCCCC") + " -->")),
]


def fetched(url: str, cache: Path | None) -> bytes:
    status, body, _ = site.get(url, cache)
    if status != 200:
        raise SystemExit(f"{url} answered {status}")
    return body


def read(html: str) -> tuple[list[dict], list[dict]]:
    """What official_site.py reads from a page: its lectures and its video-list items, dates as text."""
    rows, items = site.lecture_rows(html), site.listing_items(html)
    for each in rows + items:
        each["date"] = each["date"].isoformat() if each["date"] else None
    return rows, items


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--year", type=int, required=True)
    parser.add_argument("--cache", type=Path, help="read the pages from this folder when it holds them")
    args = parser.parse_args()

    year_page = fetched(f"{site.SITE}/lectures/{args.year}", args.cache)
    listing = fetched(f"{site.SITE}/video-lectures/page/1", args.cache)
    rows, _ = read(year_page.decode("utf-8", "replace"))
    _, items = read(listing.decode("utf-8", "replace"))

    seed, _ = load("media_items.json")
    by_lecture = {m.group(1): item for item in seed if (m := LECTURE_ID.search(item["sourceUrl"]))}
    held = [by_lecture[each["lectureID"]] for each in rows if each["lectureID"] in by_lecture]

    pieces = []
    for name, html in PIECES:
        piece_rows, piece_items = read(html)
        pieces.append({"name": name, "html": html, "rows": piece_rows, "listing": piece_items})

    FIXTURES.mkdir(parents=True, exist_ok=True)
    (FIXTURES / f"lectures-{args.year}.html").write_bytes(year_page)
    (FIXTURES / "video-lectures-1.html").write_bytes(listing)
    record = {"written": date.today().isoformat(), "rows": rows, "listing": items, "seed": held, "pieces": pieces}
    (FIXTURES / f"lectures-{args.year}.json").write_text(
        json.dumps(record, ensure_ascii=False, indent=1) + "\n", encoding="utf-8", newline="\n")
    print(f"{len(rows)} lectures on the list, {len(items)} items on the video list, {len(held)} of the lectures in the seed, "
          f"{len(pieces)} pieces of markup")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
