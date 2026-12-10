"""Ready stage pictures drawn between sessions, not at their start
(stage_picture.py): the Zikr's hours in Pakistan time, the schedule, Edge's priority, the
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
    """A New York wall-clock time as a timestamp (the server's clock)."""
    from zoneinfo import ZoneInfo
    return datetime.datetime(year, month, day, hour, minute, tzinfo=ZoneInfo("America/New_York")).timestamp()


# Pakistan time is UTC+5 all year, whatever this machine's zone.
check(sp.pakistan(ny(2026, 11, 13, 17, 54)).strftime("%H:%M") == "03:54"
      and sp.pakistan(ny(2026, 7, 1, 17, 54)).strftime("%H:%M") == "02:54", "Pakistan time on both sides of US DST")

# The Zikr's hours. November (EST): the Daily from 10:00 New York, the
# Tahajjud room as early as 17:54 (and once at 15:50).
hours = {(8, 0): False, (9, 5): True, (10, 40): True, (13, 20): True, (13, 45): False, (14, 30): False,
         (15, 0): True, (15, 50): True, (17, 54): True, (20, 20): True, (20, 40): False, (23, 0): False, (3, 0): False}
got = {hm: sp.in_session_hours(ny(2026, 11, 13, *hm)) for hm in hours}
check(got == hours, f"Zikr hours with the lead before each (November): {[hm for hm in hours if got[hm] != hours[hm]] or 'all right'}")
# Summer (EDT, an hour nearer Pakistan, and an earlier dawn): a Tahajjud room
# opening at 17:00 New York is inside the hours, not in a prepare slot.
check(sp.in_session_hours(ny(2026, 6, 20, 17, 0)) and not sp.in_prepare_slot(ny(2026, 6, 20, 17, 0)),
      "a summer Tahajjud at 17:00 New York is in the Zikr's hours")
check(sp.in_session_hours(ny(2026, 6, 20, 11, 30)) and sp.in_session_hours(ny(2026, 6, 20, 14, 0)),
      "a summer Daily an hour later in New York is in the Zikr's hours")
check(sp.in_prepare_slot(ny(2026, 11, 13, 7, 30)) and sp.in_prepare_slot(ny(2026, 11, 13, 13, 50))
      and not sp.in_prepare_slot(ny(2026, 11, 13, 12, 0)), "prepare slots before the Daily and the Tahajjud")
check(sp.prepare_slot(ny(2026, 11, 13, 13, 40)) == sp.prepare_slot(ny(2026, 11, 13, 14, 20)) is not None,
      "a slot across Pakistan's midnight keeps one name (one set, not two)")
minutes_in_day = [ny(2026, m, 13, 0, 0) + 60 * i for m in (1, 6, 11) for i in range(0, 1440, 5)]
check(not any(sp.in_session_hours(t) and sp.in_prepare_slot(t) for t in minutes_in_day),
      "no prepare slot overlaps the Zikr's hours, all year")

# prepare(): what is drawn, at which priority.
folder = Path(tempfile.mkdtemp(prefix="stage-test-"))
picture = sp.StagePicture("https://example.invalid/broadcast", "https://platform.invalid", "our-sheikh", folder / "stage.png")
drawn: list[tuple[str, str]] = []


def picture_of(light: bool) -> bytes:
    """A 1920x1080 PNG: the stage's dark green with a light card on a fifth
    of it (as Hazrat ji's card), or a white page with a grey band (as the
    firewall's "Sorry, you have been blocked")."""
    import io

    from PIL import Image
    if light:
        image = Image.new("RGB", (1920, 1080), (255, 255, 255))
        image.paste((235, 235, 235), (0, 176, 1920, 690))
        image.paste((190, 35, 40), (880, 416, 1040, 576))
    else:
        image = Image.new("RGB", (1920, 1080), (4, 21, 15))
        image.paste((245, 245, 240), (96, 258, 936, 728))
        image.paste((10, 59, 44), (1010, 205, 1830, 790))
    out = io.BytesIO()
    image.save(out, format="PNG")
    return out.getvalue()


STAGE_PNG, BLOCKED_PNG = picture_of(False), picture_of(True)


def fake_capture(url: str, out: Path, priority: str = "below") -> bool:
    drawn.append((out.stem, priority))
    out.write_bytes(STAGE_PNG)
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
sp.prepare_slot = lambda now=None: "0 2026-11-13"
four_h = time.time() - 5 * 3600
for name in names:
    os.utime(folder / "stage_ready" / f"{name}.png", (four_h, four_h))
drawn.clear()
check(picture.scheduled_round() == sp.SLOT_MAX_AGE and len(drawn) == 32, "prepare slot: a fresh set (all over 4 h old)")
for name in names:
    os.utime(folder / "stage_ready" / f"{name}.png", (four_h, four_h))
drawn.clear()
check(picture.scheduled_round() is None and drawn == [], "the same slot: not again")
sp.prepare_slot = lambda now=None: None
check(picture.scheduled_round() == sp.READY_MAX_AGE and drawn == [], "outside a slot: only past 26 h (none are)")
sp.in_session_hours = lambda now=None: True
check(picture.scheduled_round() is None, "Zikr hours: the schedule draws nothing")

# A Zikr that begins while a fresh set is drawn stops it after the picture in hand.
sp.in_session_hours = lambda now=None: False
for name in names:
    os.utime(folder / "stage_ready" / f"{name}.png", (old, old))
drawn.clear()
real_fake = sp.capture


def capture_then_live(url: str, out: Path, priority: str = "below") -> bool:
    if len(drawn) == 2:
        picture.live = lambda: True
    return real_fake(url, out, priority)


sp.capture = capture_then_live
picture.prepare()
check(len(drawn) == 3, f"a Zikr began mid-set: drawing stopped ({len(drawn)} drawn, not 32)")
picture.live = lambda: False
sp.capture = real_fake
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

# A light capture is no stage picture (10 December: the new relay server was
# outside the sites' firewall and every ready picture was its block page).
check(sp.looks_like_stage(STAGE_PNG) and not sp.looks_like_stage(BLOCKED_PNG) and not sp.looks_like_stage(b"not a picture"),
      "the stage (dark, its light card included) can be the stage; a white page or no picture cannot")
shots = {"png": STAGE_PNG}
said_lines: list[str] = []
fresh.log = said_lines.append
fresh.page_status = lambda url: 403


class WritingEdge(FakeEdge):
    """Edge as far as its screenshot: writes shots["png"] where it is told."""

    def __init__(self, args, **kwargs):  # noqa: ANN001, ANN003
        super().__init__(args, **kwargs)
        shot = next(a for a in args if a.startswith("--screenshot=")).split("=", 1)[1]
        Path(shot).write_bytes(shots["png"])


fresh.subprocess.Popen = WritingEdge
kept = folder / "kept.png"
check(fresh.capture("https://example.invalid", kept) and kept.read_bytes() == STAGE_PNG, "a stage capture is kept")
shots["png"] = BLOCKED_PNG
check(not fresh.capture("https://example.invalid", kept) and kept.read_bytes() == STAGE_PNG
      and any("no stage picture" in line and "403" in line for line in said_lines),
      f"a light capture is refused, the last picture kept, and the page's answer said: {said_lines[-1:]}")
shots["png"] = STAGE_PNG

# A light picture already among the ready ones is never shown, and is drawn again as missing.
light = sp.StagePicture("https://example.invalid/broadcast", "https://platform.invalid", "our-sheikh", folder / "stage.png")
light.ready_dir.mkdir(exist_ok=True)
for name, _ in light._ready_items():
    (light.ready_dir / f"{name}.png").write_bytes(STAGE_PNG)
(light.ready_dir / "latifa-2.png").write_bytes(BLOCKED_PNG)
check(light.ready("latifa-2") is None and light.ready("latifa-1") == STAGE_PNG, "a light ready picture is not shown; a stage one is")
drawn.clear()
sp.capture = fake_capture
sp.in_session_hours = lambda now=None: True
light.prepare()
check(drawn == [("latifa-2", "idle")] and light.ready("latifa-2") == STAGE_PNG,
      f"in the Zikr's hours the light one is drawn again as missing, and shown once it is the stage: {drawn}")

# The Shajra: 57 s (measured on the recordings), a line every 4 s.
check(sp.SHAJRA_SECONDS == 57.0, f"SHAJRA_SECONDS is 57 s ({sp.SHAJRA_SECONDS})")
check(sp.shajra_frame(0) == 0 and sp.shajra_frame(sp.SHAJRA_SECONDS) == sp.SHAJRA_FRAMES - 1
      and sp.shajra_frame(28.5) in (3, 4), "Shajra frames spread over the 57 s")

print(f"{failures} failure(s)")
sys.exit(1 if failures else 0)
