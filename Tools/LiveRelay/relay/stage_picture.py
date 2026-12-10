"""The stage picture for YouTube and Facebook: the websites' /broadcast page
(the running Latifa, Muraqaba or recitation in the app's theme, 1920x1080),
captured with Edge headless whenever the platform's stage for the Halqah
changes. Between changes nothing runs, which matters on a 2 GB server."""

from __future__ import annotations

import datetime
import hashlib
import json
import subprocess
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

EDGE = Path(r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe")
USER_AGENT = "DarulIrfanRelay/1.0"
REFRESH_EVERY = 600  # re-capture anyway, in case the page's look changed
RETRY_AFTER = 300  # after a failed capture: Edge is the heaviest thing on the server
MIN_COMMIT_MB = 2500  # Edge is never started with less memory than this left
# A capture lighter than this (its mean grey, 0-255) is no stage picture and
# never goes to the stream: the stage is drawn on dark green (every stage
# measured 55-58, Hazrat ji's light card included), while a browser's error
# page or the sites' firewall page is white - "Sorry, you have been blocked"
# measured 245 (10 December: the new relay server was outside the firewall's
# list, and all 32 ready pictures were that page).
LIGHTEST_STAGE = 140

# Every stage's picture drawn ahead of time (/broadcast?stage=<id>), so the
# stream's picture changes the moment the stage does: a capture after the
# change took 5-10 s (owner, 11 November: "more than 5 seconds delay"). "none"
# is the screen before anything is heard.
READY_STAGES = ["none", "waiting", "bayan", "tasbih", "istighfar", "shahadah", "taawwudh", "basmalah",
                "latifa-1", "latifa-2", "latifa-3", "latifa-4", "latifa-5", "latifa-6", "latifa-7", "raabta",
                "ahadiyat", "maiyyat", "aqrabiyyat", "sair-kaaba", "rauza-athar", "masjid-nabawi", "shajra", "dua",
                "bayan-after"]
# The Shajra's lines rise through its card; a still picture showed only its
# first lines for good (11 November: "Shajra didn't complete"). The stream
# steps through these frames instead, the last held until the next stage.
# 57 s is the Shajra as recited (its start to "...arham ar-rahimeen", or the
# dua) in six of the eight recorded sessions, 9-13 November: 52.8, 57.1,
# 57.4, 57.7, 59.5 and 77.5 s, median 57.5 (the other two were short
# closings of 31-34 s). So a line every 4 s after a second; the apps' and
# websites' Shajra card should rise at the same pace.
SHAJRA_FRAMES = 8
SHAJRA_LINES = 14
SHAJRA_LINE_SECONDS = 4.0
SHAJRA_SECONDS = 1 + SHAJRA_LINES * SHAJRA_LINE_SECONDS  # 57 s

# A ready picture is drawn again when older than this, but only outside the
# Zikr's hours. Drawing all 32 at the start of the Daily (the old 12 h limit
# made them stale every morning) held the server at 82-86% for its first two
# minutes on 13 November. They are now drawn on a schedule between sessions
# (PREPARE_SLOTS: a fresh set shortly before each Zikr, for Hazrat ji's
# picture of the day) and a session's start only draws what is missing.
READY_MAX_AGE = 26 * 3600
# Pakistan time (UTC+5 all year), because both Zikrs follow Pakistan's day:
# the Daily after its evening (20:06-20:49 there, 10-13 November), the
# Tahajjud before its dawn (03:54-04:53 there). New York hours would drift by
# an hour at each US clock change and the Tahajjud moves earlier with the
# summer dawn, so the windows are wide. No ready picture is drawn in them
# except a missing one, and none starts SESSION_LEAD before them, so a set
# never takes its two minutes as the room opens.
SESSION_WINDOWS = [((19, 45), (23, 30)), ((1, 30), (6, 30))]  # Daily, Tahajjud (Pakistan)
SESSION_LEAD = 45 * 60
PREPARE_SLOTS = [((17, 0), (18, 15)), ((23, 30), (0, 30))]  # a fresh set before each (Pakistan)
SLOT_MAX_AGE = 4 * 3600  # in a slot, anything older than this is drawn again
SCHEDULE_EVERY = 300  # seconds between looks by the schedule


def commit_free_mb() -> int:
    """Memory Windows can still promise (RAM + page file), in MB. On
    9 November repeated Edge captures used it all up mid-Zikr: nothing on the
    server could start, not even the encoder or a remote shell."""
    try:
        import ctypes

        class Status(ctypes.Structure):
            _fields_ = [("dwLength", ctypes.c_ulong), ("dwMemoryLoad", ctypes.c_ulong),
                        ("ullTotalPhys", ctypes.c_ulonglong), ("ullAvailPhys", ctypes.c_ulonglong),
                        ("ullTotalPageFile", ctypes.c_ulonglong), ("ullAvailPageFile", ctypes.c_ulonglong),
                        ("ullTotalVirtual", ctypes.c_ulonglong), ("ullAvailVirtual", ctypes.c_ulonglong),
                        ("ullAvailExtendedVirtual", ctypes.c_ulonglong)]

        status = Status()
        status.dwLength = ctypes.sizeof(Status)
        ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(status))
        return int(status.ullAvailPageFile / 1_048_576)
    except Exception:  # noqa: BLE001 - not Windows
        return 1 << 20


def log(message: str) -> None:
    print(f"{time.strftime('%H:%M:%S')} [stage] {message}", flush=True)


def pakistan(now: float | None = None) -> datetime.datetime:
    """The time in Pakistan (UTC+5, no daylight saving), whatever this
    machine's own zone."""
    return datetime.datetime.fromtimestamp(time.time() if now is None else now,
                                           datetime.timezone(datetime.timedelta(hours=5)))


def _minutes(clock: datetime.datetime) -> float:
    return clock.hour * 60 + clock.minute + clock.second / 60


def _within(minute: float, start: float, end: float) -> bool:
    """start <= minute < end on a 24-hour clock, across midnight too."""
    start, end = start % 1440, end % 1440
    return start <= minute < end if start <= end else minute >= start or minute < end


def in_session_hours(now: float | None = None) -> bool:
    """Within a Zikr's hours (or SESSION_LEAD before them), Pakistan time."""
    minute = _minutes(pakistan(now))
    lead = SESSION_LEAD / 60
    return any(_within(minute, h1 * 60 + m1 - lead, h2 * 60 + m2) for (h1, m1), (h2, m2) in SESSION_WINDOWS)


def prepare_slot(now: float | None = None) -> str | None:
    """The prepare slot `now` falls in, named by its number and the day it
    started (a slot across midnight keeps one name), or None."""
    clock = pakistan(now)
    minute = _minutes(clock)
    for index, ((h1, m1), (h2, m2)) in enumerate(PREPARE_SLOTS):
        if _within(minute, h1 * 60 + m1, h2 * 60 + m2):
            started = clock - datetime.timedelta(minutes=h1 * 60 + m1)
            return f"{index} {started:%Y-%m-%d}"
    return None


def in_prepare_slot(now: float | None = None) -> bool:
    return prepare_slot(now) is not None


def stage_signature(platform: str, halqah: str) -> str | None:
    """A fingerprint of the Halqah's live state and stage, or None when the
    platform cannot be reached."""
    request = urllib.request.Request(f"{platform.rstrip('/')}/v1/public/live?ids={halqah}",
                                     headers={"user-agent": USER_AGENT})
    try:
        with urllib.request.urlopen(request, timeout=10) as response:
            data = json.loads(response.read())
    except Exception:  # noqa: BLE001 - the next round retries
        return None
    entry = next((h for h in data.get("halqahs", []) if h.get("id") == halqah), {})
    return hashlib.sha1(json.dumps({"live": entry.get("live"), "stage": entry.get("stage")}, sort_keys=True).encode()).hexdigest()


def capture(url: str, out: Path, priority: str = "below") -> bool:
    """Renders the page at 1920x1080 into `out` (written atomically). Edge
    runs below the relay and Paltalk: "idle" for the pictures drawn ahead
    (they can wait for a quiet processor), "below" (below normal) for the
    live page during a session, which must still finish within 45 s."""
    if not EDGE.exists():
        log("Edge not found; keeping the previous picture")
        return False
    # ignore_cleanup_errors: on 9 November a timed-out Edge still held a file
    # in its profile, the folder's removal raised, and the whole relay died
    # four minutes into the Daily Zikr.
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as profile:
        shot = Path(profile) / "shot.png"
        edge = subprocess.Popen([
            # --do-not-de-elevate: the relay runs elevated, and Edge started
            # elevated in a desktop session relaunches itself un-elevated
            # without these arguments and exits at once (Contabo, 9 November:
            # every capture "produced no picture" in 0.2 s).
            str(EDGE), "--headless=new", "--do-not-de-elevate", "--disable-gpu", "--hide-scrollbars", "--mute-audio",
            "--no-first-run", "--disable-extensions", f"--user-data-dir={profile}",
            "--renderer-process-limit=1", "--disable-background-networking", "--disable-component-update",
            "--disable-sync", "--no-default-browser-check", "--js-flags=--max-old-space-size=128",
            "--window-size=1920,1080", "--virtual-time-budget=8000", f"--screenshot={shot}", url,
        ], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0) | _priority_flag(priority))
        try:
            edge.wait(timeout=45)
        except subprocess.TimeoutExpired:
            # Edge's helpers too, or they keep the processor and the profile.
            subprocess.run(["taskkill", "/T", "/F", "/PID", str(edge.pid)], capture_output=True)
            log("capture timed out")
            return False
        if not shot.exists() or shot.stat().st_size < 1000:
            log("capture produced no picture")
            return False
        png = shot.read_bytes()
        if not looks_like_stage(png):
            log(f"capture is no stage picture (a light page: the page answers this server {page_status(url)}): "
                "not used, the last picture stays")
            return False
        temp = out.with_suffix(".tmp.png")
        temp.write_bytes(png)
        temp.replace(out)
    return True


def looks_like_stage(png: bytes) -> bool:
    """Whether a capture can be the stage: no lighter than LIGHTEST_STAGE.
    A capture that is no picture at all cannot be; with no way to look
    (Pillow missing), every picture can, as before."""
    try:
        import io

        from PIL import Image, ImageStat
    except ImportError:
        return True
    try:
        with Image.open(io.BytesIO(png)) as image:
            grey = image.convert("L").resize((64, 36))
        return ImageStat.Stat(grey).mean[0] <= LIGHTEST_STAGE
    except Exception:  # noqa: BLE001 - not a picture
        return False


def page_status(url: str) -> int | str:
    """What the page answers this server (its HTTP status, or why there is
    none): said beside a capture that is no stage, to tell the firewall from
    an error."""
    try:
        request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
        with urllib.request.urlopen(request, timeout=15) as response:
            return response.status
    except urllib.error.HTTPError as error:
        return error.code
    except Exception as error:  # noqa: BLE001 - only for the log
        return type(error).__name__


def _priority_flag(priority: str) -> int:
    """Windows' priority class for Edge (its helper processes inherit it)."""
    name = "IDLE_PRIORITY_CLASS" if priority == "idle" else "BELOW_NORMAL_PRIORITY_CLASS"
    return getattr(subprocess, name, 0)


def with_query(url: str, **params: str) -> str:
    parts = urllib.parse.urlsplit(url)
    query = urllib.parse.parse_qsl(parts.query) + list(params.items())
    return urllib.parse.urlunsplit(parts._replace(query=urllib.parse.urlencode(query)))


def shajra_frame(elapsed: float) -> int:
    """The Shajra frame for `elapsed` seconds after the Shajra began."""
    return max(0, min(SHAJRA_FRAMES - 1, int(elapsed / SHAJRA_SECONDS * (SHAJRA_FRAMES - 1) + 0.5)))


class StagePicture:
    def __init__(self, page_url: str, platform: str, halqah: str, out: Path) -> None:
        self.page_url, self.platform, self.halqah, self.out = page_url, platform, halqah, out
        self.signature: str | None = None
        self.captured_at = 0.0
        self.failed_at = 0.0
        self.busy = threading.Lock()
        self.ready_dir = out.parent / "stage_ready"
        self.ready_cache: dict[str, tuple[float, bytes]] = {}
        self.preparing = threading.Lock()
        self.live = lambda: False  # set by the relay: a Zikr is on (only missing pictures are drawn)
        self.slot_done: str | None = None  # the prepare slot already drawn ("YYYY-MM-DD HH")
        self.scheduled = False

    def _usable(self, path: Path) -> bool:
        """A ready picture that can be the stage; one that cannot (drawn
        before light captures were refused) counts as missing."""
        try:
            return looks_like_stage(path.read_bytes())
        except OSError:
            return False

    def _ready_items(self) -> list[tuple[str, dict]]:
        items = []
        for stage in READY_STAGES:
            if stage == "shajra":
                items += [(f"shajra-{k}", {"stage": stage, "roll": f"{k / (SHAJRA_FRAMES - 1):.3f}"}) for k in range(SHAJRA_FRAMES)]
            else:
                items.append((stage, {"stage": stage}))
        return items

    def ready(self, stage: str | None, elapsed: float = 0.0) -> bytes | None:
        """The picture drawn ahead of time for `stage` (None: before anything
        is heard; the Shajra by `elapsed` seconds since it began), or None."""
        name = "none" if stage is None else (f"shajra-{shajra_frame(elapsed)}" if stage == "shajra" else stage)
        path = self.ready_dir / f"{name}.png"
        try:
            mtime = path.stat().st_mtime
        except OSError:
            return None
        cached = self.ready_cache.get(name)
        if cached and cached[0] == mtime:
            return cached[1]
        png = path.read_bytes()
        if not looks_like_stage(png):
            png = None  # a page drawn before the light ones were refused: the live page is captured instead
        self.ready_cache[name] = (mtime, png)
        return png

    def prepare(self, max_age: float | None = None) -> None:
        """Draws the stage pictures that are missing and, outside the Zikr's
        hours, those older than `max_age` (READY_MAX_AGE), one Edge at a
        time at idle priority, in the Zikr's order (the opening first). Run
        on its own thread at the relay's start, as each session begins, and
        by the schedule; in a session's hours or while a Zikr is on only the
        missing ones are drawn. A capture that fails or finds too little
        memory leaves the rest to the next round."""
        if not self.preparing.acquire(blocking=False):
            return
        try:
            self.ready_dir.mkdir(exist_ok=True)
            only_missing = in_session_hours() or self.live()
            limit = READY_MAX_AGE if max_age is None else max_age
            drawn = 0
            for name, params in self._ready_items():
                path = self.ready_dir / f"{name}.png"
                if path.exists() and (only_missing or time.time() - path.stat().st_mtime < limit) and self._usable(path):
                    continue
                if not only_missing and (in_session_hours() or self.live()):
                    # A Zikr began while a fresh set was being drawn: the
                    # old pictures will do; drawing on would take the
                    # processor and the capture lock the session needs.
                    log(f"ready pictures: a Zikr began; {drawn} drawn, the rest after it")
                    return
                if commit_free_mb() < MIN_COMMIT_MB:
                    log("ready pictures: too little memory; the rest next time")
                    return
                with self.busy:  # one Edge at a time, the live capture included
                    if not capture(with_query(self.page_url, **params), path, priority="idle"):
                        log(f"ready picture {name} not drawn; the rest next time")
                        return
                drawn += 1
            if drawn:
                log(f"{drawn} ready stage pictures drawn{' (only the missing: Zikr hours)' if only_missing else ''}")
        finally:
            self.preparing.release()

    def scheduled_round(self, now: float | None = None) -> float | None:
        """One look by the schedule: in a prepare slot, a fresh set once
        (anything older than SLOT_MAX_AGE); elsewhere outside the Zikr's
        hours, anything older than READY_MAX_AGE (after a missed slot).
        Returns the age limit drawn to, or None when nothing was due."""
        if self.live() or in_session_hours(now):
            return None
        slot = prepare_slot(now)
        if slot is not None:
            if self.slot_done == slot:
                return None
            self.prepare(SLOT_MAX_AGE)
            self.slot_done = slot
            return SLOT_MAX_AGE
        self.prepare(READY_MAX_AGE)
        return READY_MAX_AGE

    def schedule(self, live=None) -> None:  # noqa: ANN001 - () -> bool
        """Starts the schedule's thread, once: a scheduled_round every
        SCHEDULE_EVERY seconds."""
        if live is not None:
            self.live = live
        if self.scheduled:
            return
        self.scheduled = True

        def run() -> None:
            while True:
                time.sleep(SCHEDULE_EVERY)
                try:
                    self.scheduled_round()
                except Exception as error:  # noqa: BLE001 - the next look tries again
                    log(f"ready pictures (schedule) failed: {error!r}")

        threading.Thread(target=run, name="stage-pictures", daemon=True).start()

    def refresh(self) -> bytes | None:
        """Captures a new picture when the stage changed; returns its PNG bytes, else None."""
        signature = stage_signature(self.platform, self.halqah)
        due = time.time() - self.captured_at > REFRESH_EVERY
        if signature is None or (signature == self.signature and not due):
            return None
        if time.time() - self.failed_at < RETRY_AFTER:
            return None  # the last picture stays on air
        free = commit_free_mb()
        if free < MIN_COMMIT_MB:
            self.failed_at = time.time()
            log(f"not capturing: only {free} MB of memory left")
            return None
        if not self.busy.acquire(blocking=False):
            return None  # one Edge at a time
        try:
            if capture(self.page_url, self.out):
                self.signature, self.captured_at = signature, time.time()
                log("stage picture updated")
                return self.out.read_bytes()
            self.failed_at = time.time()
            return None
        finally:
            self.busy.release()
