"""When the relay may try to join the Paltalk room (owner, 10 December 2026:
around the two Zikrs only, on Pakistan's prayer times; at other times no
join tries, even with the room open). Once in the room the relay stays until
it closes, and a Zikr live on the platform still brings joins (a drop).

The windows follow the prayers at Dar-ul-Irfan, Munara (Karachi method,
Fajr and Isha at 18 degrees, as the apps' prayer tests):
- Tahajjud: from 1 h 30 min before Fajr - 04:00 PKT at the latest, the
  owner's 6 PM New York in winter;
- Daily: from 1 h after Isha - 20:00 PKT at the latest;
each until 3 h after the later of the two. The owner's own times were 10:15
AM and 6 PM New York, then "1.5 hours before sunrise and after Isha". Before
sunrise would open the Tahajjud window at 7:31 PM New York on 10 December,
after every Tahajjud room of 9 Nov - 10 Dec had opened (6:23-7:04 PM). And
the Daily room opened at 10:06 AM New York on 11 and 26 November, so Isha +
1 h, not + 1.5 h (that was 10:02-10:07 then). The two "at the latest" hours
keep a Zikr held at its winter clock time inside the window in summer, when
Fajr and Isha move by two hours or more."""

from __future__ import annotations

import calendar
import math
import os
import time
from datetime import date, timedelta

MUNARA = (32.6678, 72.5133)  # latitude, longitude (the apps' PrayerAccuracyTests)
PKT = 5.0                    # Pakistan keeps UTC+5 all year
FAJR_ANGLE = ISHA_ANGLE = 18.0
TAHAJJUD_BEFORE_FAJR = 1.5   # hours
DAILY_AFTER_ISHA = 1.0       # hours
TAHAJJUD_BY = 4.0            # PKT hour: the Tahajjud window is open by then
DAILY_BY = 20.0              # PKT hour: the Daily window is open by then
LENGTH = 3.0                 # hours after the later start


def _sun(jd: float) -> tuple[float, float]:
    """Declination (radians) and equation of time (hours): the low-precision
    solar coordinates of the Astronomical Almanac, a minute or so."""
    d = jd - 2451545.0
    g = math.radians((357.529 + 0.98560028 * d) % 360)
    q = (280.459 + 0.98564736 * d) % 360
    lon = math.radians(q + 1.915 * math.sin(g) + 0.020 * math.sin(2 * g))
    e = math.radians(23.439 - 0.00000036 * d)
    ra = math.degrees(math.atan2(math.cos(e) * math.sin(lon), math.cos(lon))) / 15
    eqt = (q / 15 - ra % 24 + 12) % 24 - 12
    return math.asin(math.sin(e) * math.sin(lon)), eqt


def prayer_hours(day: date, lat: float = MUNARA[0], lng: float = MUNARA[1], tz: float = PKT) -> dict[str, float]:
    """Fajr, sunrise and Isha on `day`, in hours of the local clock (tz)."""
    jd = day.toordinal() + 1721424.5 - lng / 360
    _, eqt = _sun(jd + 0.5)
    noon = 12 + tz - lng / 15 - eqt
    phi = math.radians(lat)

    def span(angle: float, at: float) -> float:
        dcl, _ = _sun(jd + (at - tz) / 24)
        c = (-math.sin(math.radians(angle)) - math.sin(dcl) * math.sin(phi)) / (math.cos(dcl) * math.cos(phi))
        return math.degrees(math.acos(max(-1.0, min(1.0, c)))) / 15

    out = {}
    for name, angle, sign in (("fajr", FAJR_ANGLE, -1), ("sunrise", 0.833, -1), ("isha", ISHA_ANGLE, 1)):
        guess = noon + sign * span(angle, noon + sign * 6)
        out[name] = noon + sign * span(angle, guess)  # once more, with the sun where it is then
    return out


def _at(day: date, hours: float) -> float:
    return calendar.timegm((day.year, day.month, day.day, 0, 0, 0)) + (hours - PKT) * 3600


def windows_on(day: date) -> list[tuple[str, float, float, str]]:
    """The two windows of a Pakistan day: (name, start, end, why), epoch seconds."""
    p = prayer_hours(day)
    tahajjud = p["fajr"] - TAHAJJUD_BEFORE_FAJR
    daily = p["isha"] + DAILY_AFTER_ISHA
    return [
        ("Tahajjud", _at(day, min(tahajjud, TAHAJJUD_BY)), _at(day, max(tahajjud, TAHAJJUD_BY) + LENGTH),
         f"Fajr {hm(p['fajr'])} PKT less 1 h 30, by {hm(TAHAJJUD_BY)} PKT"),
        ("Daily", _at(day, min(daily, DAILY_BY)), _at(day, max(daily, DAILY_BY) + LENGTH),
         f"Isha {hm(p['isha'])} PKT and 1 h, by {hm(DAILY_BY)} PKT"),
    ]


def _pk_day(now: float) -> date:
    return date(*time.gmtime(now + PKT * 3600)[:3])


def window_at(now: float) -> tuple[str, float, float, str] | None:
    """The window `now` is in, else None."""
    today = _pk_day(now)
    for day in (today - timedelta(days=1), today):
        for window in windows_on(day):
            if window[1] <= now < window[2]:
                return window
    return None


def next_window(now: float) -> tuple[str, float, float, str]:
    """The next window to open after `now`."""
    today = _pk_day(now)
    return min((w for d in range(3) for w in windows_on(today + timedelta(days=d)) if w[1] > now), key=lambda w: w[1])


def hm(hours: float) -> str:
    minutes = round(hours * 60) % (24 * 60)
    return f"{minutes // 60:02d}:{minutes % 60:02d}"


def switch() -> str:
    """Why the windows are off (join tries at any hour, as before 10 December),
    or "": join-windows-off.flag beside this file (Explorer may save it as
    .txt), or JOIN_WINDOWS=off in relay.env; read while the relay runs."""
    if os.environ.get("JOIN_WINDOWS", "").strip().lower() == "off":
        return "JOIN_WINDOWS=off"
    here = os.path.dirname(os.path.abspath(__file__))
    for name in ("join-windows-off.flag", "join-windows-off.flag.txt"):
        if os.path.exists(os.path.join(here, name)):
            return name
    return ""
