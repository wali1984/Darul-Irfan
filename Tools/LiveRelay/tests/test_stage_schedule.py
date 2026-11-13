"""Ready stage pictures drawn between sessions, not at their start
(stage_picture.py): New York hours, the schedule, Edge's priority, the
Shajra's length.

    python tests/test_stage_schedule.py      (prints "0 failure(s)")"""

from __future__ import annotations

import builtins
import datetime
import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "relay"))
import stage_picture as sp  # noqa: E402

failures = 0


def check(ok: bool, what: str) -> None:
    global failures
    print(("PASS  " if ok else "FAIL  ") + what)
    failures += 0 if ok else 1


def ny(year, month, day, hour, minute) -> float:
    """A New York wall-clock time as a timestamp."""
    from zoneinfo import ZoneInfo
    return datetime.datetime(year, month, day, hour, minute, tzinfo=ZoneInfo("America/New_York")).timestamp()


# New York time without a zone database: the US rule gives the same clock.
real_import = builtins.__import__


def no_zoneinfo(name, *args, **kwargs):  # noqa: ANN001, ANN002, ANN003
    if name == "zoneinfo":
        raise ImportError("no tzdata")
    return real_import(name, *args, **kwargs)


moments = [ny(2026, m, d, h, 30) for m, d in ((1, 15), (3, 7), (3, 9), (6, 1), (10, 31), (11, 2), (11, 13), (12, 31)) for h in (0, 3, 9, 18)]
with_db = [sp.new_york(t).strftime("%Y-%m-%d %H:%M %z") for t in moments]
builtins.__import__ = no_zoneinfo
try:
    without_db = [sp.new_york(t).strftime("%Y-%m-%d %H:%M %z") for t in moments]
finally:
    builtins.__import__ = real_import
check(with_db == without_db, f"New York time the same without a zone database ({len(moments)} moments, both sides of DST)")

# The Zikr's hours (New York): the Daily from 10:00, the Tahajjud room as early as 17:54.
hours = {(9, 0): False, (9, 20): True, (10, 40): True, (12, 20): True, (12, 40): False, (15, 50): False,
         (17, 0): False, (17, 35): True, (17, 54): True, (19, 30): True, (20, 5): False, (23, 0): False, (3, 0): False}
got = {hm: sp.in_session_hours(ny(2026, 11, 13, *hm)) for hm in hours}
check(got == hours, f"Zikr hours with the lead before each: {[hm for hm in hours if got[hm] != hours[hm]] or 'all right'}")
check(sp.in_prepare_slot(ny(2026, 11, 13, 8, 30)) and sp.in_prepare_slot(ny(2026, 11, 13, 16, 45))
      and not sp.in_prepare_slot(ny(2026, 11, 13, 12, 45)), "prepare slots before the Daily and the Tahajjud")
check(not any(sp.in_session_hours(ny(2026, 11, 13, *start)) for start, _ in sp.PREPARE_SLOTS),
      "no prepare slot starts inside the Zikr's hours")

# prepare(): what is drawn, at which priority.
folder = Path(tempfile.mkdtemp(prefix="stage-test-"))
picture = sp.StagePicture("https://example.invalid/broadcast", "https://platform.invalid", "our-sheikh", folder / "stage.png")
drawn: list[tuple[str, str]] = []


def fake_capture(url: str, out: Path, priority: str = "below") -> bool:
    drawn.append((out.stem, priority))
    out.write_bytes(b"png")
    return True


sp.capture = fake_capture
sp.commit_free_mb = lambda: 1 << 20
names = [name for name, _ in picture._ready_items()]

sp.in_session_hours = lambda now=None: True  # a session starting: only what is missing
picture.prepare()
check(len(drawn) == len(names) == 32, f"Zikr hours, nothing drawn yet: all {len(names)} drawn (missing)")
check({p for _, p in drawn} == {"idle"}, "ready pictures drawn by an idle-priority Edge")
old = time.time() - 30 * 3600
for name in names:
    os.utime(folder / "stage_ready" / f"{name}.png", (old, old))
(folder / "stage_ready" / "latifa-3.png").unlink()
drawn.clear()
picture.prepare()
check(drawn == [("latifa-3", "idle")], "Zikr hours: only the missing one drawn, the 30 h old ones left alone")

sp.in_session_hours = lambda now=None: False
picture.live = lambda: True
drawn.clear()
picture.prepare()
check(drawn == [], "a Zikr on outside the usual hours: nothing old redrawn")
picture.live = lambda: False

drawn.clear()
picture.prepare()
check(len(drawn) == 31, "between sessions: everything older than 26 h drawn again")
drawn.clear()
picture.prepare()
check(drawn == [], "and nothing fresh drawn twice")

# The schedule: a fresh set once per slot, the 26 h limit elsewhere, nothing in Zikr hours.
sp.in_session_hours = lambda now=None: False
sp.in_prepare_slot = lambda now=None: True
four_h = time.time() - 5 * 3600
for name in names:
    os.utime(folder / "stage_ready" / f"{name}.png", (four_h, four_h))
drawn.clear()
check(picture.scheduled_round() == sp.SLOT_MAX_AGE and len(drawn) == 32, "prepare slot: a fresh set (all over 4 h old)")
for name in names:
    os.utime(folder / "stage_ready" / f"{name}.png", (four_h, four_h))
drawn.clear()
check(picture.scheduled_round() is None and drawn == [], "the same slot: not again")
sp.in_prepare_slot = lambda now=None: False
check(picture.scheduled_round() == sp.READY_MAX_AGE and drawn == [], "outside a slot: only past 26 h (none are)")
sp.in_session_hours = lambda now=None: True
check(picture.scheduled_round() is None, "Zikr hours: the schedule draws nothing")
check(sp.READY_MAX_AGE == 26 * 3600, "READY_MAX_AGE is 26 h")

# Edge's priority class on the real capture (Edge itself is not started).
flags: list[int] = []


class FakeEdge:
    pid = 0

    def __init__(self, args, **kwargs):  # noqa: ANN001, ANN003
        flags.append(kwargs.get("creationflags", 0))

    def wait(self, timeout=None):  # noqa: ANN001
        return 0


# capture() was replaced above for prepare(); a fresh copy of the module
# tests the real one, with Popen faked so no Edge starts.
import importlib.util  # noqa: E402
spec = importlib.util.spec_from_file_location("stage_picture_fresh", Path(sp.__file__))
fresh = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fresh)
fresh.subprocess = type("S", (), {"Popen": FakeEdge, "DEVNULL": subprocess.DEVNULL, "TimeoutExpired": subprocess.TimeoutExpired,
                                  "CREATE_NO_WINDOW": getattr(subprocess, "CREATE_NO_WINDOW", 0),
                                  "IDLE_PRIORITY_CLASS": getattr(subprocess, "IDLE_PRIORITY_CLASS", 0),
                                  "BELOW_NORMAL_PRIORITY_CLASS": getattr(subprocess, "BELOW_NORMAL_PRIORITY_CLASS", 0)})
fresh.EDGE = Path(sys.executable)
fresh.capture("https://example.invalid", folder / "x.png", priority="idle")
fresh.capture("https://example.invalid", folder / "y.png")
idle, below = getattr(subprocess, "IDLE_PRIORITY_CLASS", 0), getattr(subprocess, "BELOW_NORMAL_PRIORITY_CLASS", 0)
check(len(flags) == 2 and flags[0] & idle and flags[1] & below and not flags[1] & idle,
      "Edge started at idle priority for ready pictures, below normal for the live page")

# The Shajra: 57 s (measured on the recordings), a line every 4 s.
check(sp.SHAJRA_SECONDS == 57.0, f"SHAJRA_SECONDS is 57 s ({sp.SHAJRA_SECONDS})")
check(sp.shajra_frame(0) == 0 and sp.shajra_frame(sp.SHAJRA_SECONDS) == sp.SHAJRA_FRAMES - 1
      and sp.shajra_frame(28.5) in (3, 4), "Shajra frames spread over the 57 s")

print(f"{failures} failure(s)")
sys.exit(1 if failures else 0)
