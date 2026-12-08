"""Leave one kind of a pool holding only the references named, as SQL for the platform.

    pools_only.py zikr ayah 7:205 --remove --sql f      (wrangler d1 execute darul-irfan --remote --file f)
    pools_only.py zikr ayah 7:205 --sql f               the same, hiding the others in place of removing them

With `--remove` every other item of that kind leaves the pool as the console's own Remove takes one out: the
pool's history keeps it, and the console can bring it back from there. Without it the others are hidden
(`shown = 0`): they stay in the console, where the Markaz can show them again, and leave the apps' feed. The
references named are shown if they were hidden. Each change is put in the pool's history as the console's own
are, by 'system', and the pools' revision is raised once, so the apps take the new list at their next check.

A reference named that the pool does not hold is a mistake: every statement asks first that all of them are
there, and with one missing nothing at all is changed.

Owner, 2026-12-08: "Zikr page should have quran, hadith and saying section. the only ayat that needs to be
displayed is 7:205", and then "live pool change approved. remove the older pool". The Zikr page's Qur'an is
the ayat of pool `zikr` (pw/CONTENT_POOLS_CONTRACT.md), so that pool keeps 7:205 alone among its ayat.
`pools_load.py` puts back whatever its selection file holds: after a load of `zikr` from a selection that
still names other ayat, run this again.
"""
from __future__ import annotations

import argparse
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

KINDS = ("ayah", "hadith", "saying")
# The item as the platform's history keeps one (Server/src/pools.ts, `kept`), in its order.
KEPT = ("id", "pool_id", "kind", "ref", "chunk", "text_urdu", "text_english", "attribution_urdu",
        "attribution_english", "link", "note", "shown", "position", "added_by", "added_at")


def sql(value) -> str:
    return "'" + str(value).replace("'", "''") + "'"


def kept(shown: str) -> str:
    """The history's picture of an item, with `shown` as given (a column name or a number)."""
    return "json_object(" + ",".join(f"'{name}',{shown if name == 'shown' else name}" for name in KEPT) + ")"


def statements(pool: str, kind: str, keep: list[str], now: datetime, remove: bool = False) -> str:
    at = now.strftime("%Y-%m-%dT%H:%M:%SZ")
    floor = max(0, int((now - datetime(2026, 1, 1, tzinfo=timezone.utc)).total_seconds() // 60))
    named = ",".join(sql(ref) for ref in keep)
    of_kind = f"pool_id={sql(pool)} AND kind={sql(kind)}"
    # Nothing is changed unless the pool holds every reference named.
    all_there = f"(SELECT COUNT(*) FROM content_pool_items WHERE {of_kind} AND ref IN ({named}))={len(set(keep))}"
    others = f"{of_kind} AND ref NOT IN ({named}) AND {all_there}"
    out = []
    if remove:
        out.append("INSERT INTO content_pool_log(pool_id,item_id,action,before_json,after_json,by,at) "
                   f"SELECT pool_id,id,'remove',{kept('shown')},NULL,'system',{sql(at)} "
                   f"FROM content_pool_items WHERE {others} ORDER BY position,id;")
        out.append(f"DELETE FROM content_pool_items WHERE {others};")
    changes = [("show", 1, f"{of_kind} AND shown=0 AND ref IN ({named}) AND {all_there}")]
    if not remove:
        changes.insert(0, ("hide", 0, f"{others} AND shown=1"))
    for action, shown, rows in changes:
        out.append("INSERT INTO content_pool_log(pool_id,item_id,action,before_json,after_json,by,at) "
                   f"SELECT pool_id,id,{sql(action)},{kept('shown')},{kept(str(shown))},'system',{sql(at)} "
                   f"FROM content_pool_items WHERE {rows} ORDER BY position,id;")
        out.append(f"UPDATE content_pool_items SET shown={shown},updated_by='system',updated_at={sql(at)} WHERE {rows};")
    out.append(f"INSERT OR IGNORE INTO content_settings(key,value,updated_at) VALUES('pools:revision','0',{sql(at)});")
    out.append(f"UPDATE content_settings SET value=CAST(MAX(CAST(value AS INTEGER),{floor})+1 AS TEXT),updated_at={sql(at)} "
               f"WHERE key='pools:revision' AND {all_there};")
    return "\n".join(out) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("pool")
    parser.add_argument("kind", choices=KINDS)
    parser.add_argument("keep", nargs="+", help="the references that stay: 7:205, 33:41-42, or a narration's canonicalID")
    parser.add_argument("--remove", action="store_true", help="take the others out of the pool (its history keeps them) in place of hiding them")
    parser.add_argument("--sql", type=Path, required=True, help="write the statements to this file")
    args = parser.parse_args()
    if not re.fullmatch(r"[a-z0-9-]{1,40}", args.pool):
        parser.error("not a pool's id")
    if args.kind == "saying":
        parser.error("a saying has no reference: change it in the console")
    if args.kind == "ayah" and not all(re.fullmatch(r"\d+:\d+(-\d+)?", ref) for ref in args.keep):
        parser.error("an ayah is named as 7:205 or 33:41-42")
    args.sql.write_text(statements(args.pool, args.kind, args.keep, datetime.now(timezone.utc), args.remove),
                        encoding="utf-8", newline="\n")
    print(f"written: {args.sql}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
