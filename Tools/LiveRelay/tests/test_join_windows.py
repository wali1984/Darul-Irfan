"""The relay's join windows (relay/join_windows.py): the prayer times agree
with the apps' prayer tests at Dar-ul-Irfan, Munara; every room opening the
relay saw from 9 November to 10 December lies inside a window, well after it
opened; the hours between are shut; summer keeps the winter clock times in.

    python tests/test_join_windows.py            (prints "0 failure(s)")"""

from __future__ import annotations

import os
import sys
from datetime import date, datetime
from pathlib import Path
from zoneinfo import ZoneInfo

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "relay"))
import join_windows as jw  # noqa: E402

NY = ZoneInfo("America/New_York")
failures = 0


def check(ok: bool, what: str) -> None:
    global failures
    print(("PASS  " if ok else "FAIL  ") + what)
    failures += 0 if ok else 1


def ny(text: str) -> float:
    return datetime.fromisoformat(text).replace(tzinfo=NY).timestamp()


# The apps' PrayerAccuracyTests (Munara, Karachi method), to two minutes.
for day, want in ((date(2026, 1, 15), {"fajr": "05:45", "sunrise": "07:12", "isha": "18:53"}),
                  (date(2026, 6, 21), {"fajr": "03:20", "isha": "21:02"})):
    got = jw.prayer_hours(day)
    for name, clock in want.items():
        h, m = map(int, clock.split(":"))
        check(abs(got[name] - (h + m / 60)) <= 2 / 60, f"{day} {name} {jw.hm(got[name])} (the apps: {clock})")

# The first "[room] in" of each Zikr, New York time: the old relay's log
# (9 Nov - 8 Dec, joining every 5-20 s from 9:00 AM and 3:30 PM New York)
# and the new server's of 10 Dec.
OPENINGS = (
    '2026-11-09 18:23:16', '2026-11-10 10:30:02', '2026-11-10 18:43:24', '2026-11-11 10:06:38',
    '2026-11-11 18:45:15', '2026-11-12 10:48:29', '2026-11-13 10:40:06', '2026-11-13 18:44:28',
    '2026-11-14 10:29:48', '2026-11-14 18:49:37', '2026-11-15 10:55:05', '2026-11-15 18:44:53',
    '2026-11-16 10:27:21', '2026-11-16 18:45:24', '2026-11-17 10:36:15', '2026-11-17 18:43:41',
    '2026-11-18 10:56:22', '2026-11-18 18:44:20', '2026-11-19 10:28:43', '2026-11-19 18:45:55',
    '2026-11-20 10:47:10', '2026-11-21 10:29:44', '2026-11-21 18:49:04', '2026-11-21 18:49:06',
    '2026-11-22 10:34:19', '2026-11-22 18:48:25', '2026-11-23 10:38:24', '2026-11-23 18:49:44',
    '2026-11-24 10:37:49', '2026-11-24 18:49:14', '2026-11-25 10:24:05', '2026-11-25 18:47:50',
    '2026-11-26 10:06:38', '2026-11-26 18:50:18', '2026-11-27 10:38:25', '2026-11-27 18:49:57',
    '2026-11-28 10:31:03', '2026-11-28 18:49:56', '2026-11-29 10:23:21', '2026-11-29 18:54:13',
    '2026-11-30 10:31:40', '2026-11-30 18:55:46', '2026-12-01 10:34:29', '2026-12-01 18:54:11',
    '2026-12-02 10:34:39', '2026-12-02 18:59:45', '2026-12-03 10:29:21', '2026-12-03 18:57:10',
    '2026-12-04 10:31:36', '2026-12-04 18:58:47', '2026-12-05 10:31:36', '2026-12-05 18:58:35',
    '2026-12-06 10:33:27', '2026-12-06 18:59:38', '2026-12-07 10:41:03', '2026-12-07 18:26:24',
    '2026-12-08 19:01:04', '2026-12-08 19:04:48', '2026-12-10 18:53:58',
)
margins = {"Daily": [], "Tahajjud": []}
for text in OPENINGS:
    at = ny(text)
    window = jw.window_at(at)
    if window is None:
        check(False, f"{text}: the room opened outside every window")
        continue
    margins[window[0]].append((at - window[1]) / 60)
check(sum(len(m) for m in margins.values()) == len(OPENINGS), f"all {len(OPENINGS)} room openings lie inside a window")
check(min(margins["Daily"]) >= 25, f"Daily: the window open {min(margins['Daily']):.0f}-{max(margins['Daily']):.0f} min before the room")
check(min(margins["Tahajjud"]) >= 20,
      f"Tahajjud: the window open {min(margins['Tahajjud']):.0f}-{max(margins['Tahajjud']):.0f} min before the room")

# 10-11 December: Tahajjud from 6:03 PM New York (Fajr 05:34 PKT less 1 h 30),
# Daily from 9:32 AM (Isha 18:32 PKT and 1 h: the room opened at 10:06 on 11
# and 26 November), each for 2 hours (owner: "not more than 2 hours of check").
tahajjud = jw.window_at(ny("2026-12-10 18:04:30"))
daily = jw.window_at(ny("2026-12-11 09:40:00"))
check(tahajjud is not None and tahajjud[0] == "Tahajjud" and jw.window_at(ny("2026-12-10 18:02:00")) is None,
      "10 Dec: the Tahajjud window opens at 6:03 PM New York")
check(daily is not None and daily[0] == "Daily" and jw.window_at(ny("2026-12-11 09:30:00")) is None,
      "11 Dec: the Daily window opens at 9:32 AM New York")
check(all(abs((end - start) - 2 * 3600) < 1 for d in (date(2026, 12, 11), date(2026, 6, 21), date(2027, 3, 20))
          for _, start, end, _ in jw.windows_on(d)), "every window lasts 2 hours")
for text in ("2026-12-10 14:00:00", "2026-12-10 20:10:00", "2026-12-10 21:30:00", "2026-12-11 03:00:00",
             "2026-12-11 08:00:00", "2026-12-11 11:40:00", "2026-12-11 16:00:00"):
    check(jw.window_at(ny(text)) is None, f"{text} New York: no window (no join tries)")
nxt = jw.next_window(ny("2026-12-10 21:30:00"))
check(nxt[0] == "Daily" and datetime.fromtimestamp(nxt[1], NY).strftime("%m-%d %H:%M") == "12-11 09:32",
      "after the Tahajjud window: the next is the Daily at 9:32 AM")

# Summer (21 June: Fajr 03:21, Isha 21:02 PKT): the windows move with the
# prayers - Tahajjud 01:51-03:51 PKT, Daily 22:02-00:02 PKT. A Zikr kept at
# its winter clock time (04:30, 20:30 PKT) would fall outside: the windows
# take the Zikrs to move with Fajr and Isha.
pk = ZoneInfo("Asia/Karachi")
for text, inside in (("2026-06-21 02:00", True), ("2026-06-21 22:30", True), ("2026-06-21 23:50", True),
                     ("2026-06-21 04:30", False), ("2026-06-21 20:30", False), ("2026-06-21 12:00", False)):
    at = datetime.fromisoformat(text).replace(tzinfo=pk).timestamp()
    check((jw.window_at(at) is not None) == inside, f"summer {text} PKT: {'inside' if inside else 'outside'} a window")

# The switch.
saved = os.environ.get("JOIN_WINDOWS")
os.environ["JOIN_WINDOWS"] = "off"
check(jw.switch() == "JOIN_WINDOWS=off", "JOIN_WINDOWS=off turns the windows off")
os.environ.pop("JOIN_WINDOWS")
check(jw.switch() == "", "without it (and no flag) the windows are on")
if saved is not None:
    os.environ["JOIN_WINDOWS"] = saved

print(f"{failures} failure(s)")
sys.exit(1 if failures else 0)
