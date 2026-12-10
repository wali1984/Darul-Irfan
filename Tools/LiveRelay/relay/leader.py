"""Who leads the Zikr: the Sheikh, or a Khalifa-e-Majaz in his place (owner,
8 December 2026).

The hosts' typed stage lines say it, and nothing else does: the account a
line is typed from, or the name it is passed on for ("ameer_imam: 2nd",
typed by siqarian2, is the Sheikh's Zikr). A line that names no leader
changes nothing, and with no name read none is shown: never a wrong name,
nothing rather than a guess.

The relay tells the platform (cues.PlatformCues.leader), which shows the
leader on the stage, and lays the leader's heading on every picture it sends
to YouTube (Strips): leader/<key>.png beside this file, a picture the size
of the stage picture (1920x1080), transparent but for the heading. The file
leader-off.flag beside the relay turns all of it off, looked at while
running. Whatever fails here, the picture goes out as it came.

The same Strips lay the "live from" box at the foot of the picture (owner,
10 December 2026): source/<key>.png, "paltalk" while the relay carries the
Paltalk room, "app" while the app's broadcast is on air; source-off.flag
takes it off."""

from __future__ import annotations

import threading
from pathlib import Path

from cues import is_dua, passed_on

LEADER_KEYS = ("sheikh", "ghazi-faiz", "haleem")
# Paltalk account -> the leader it is (LEADER_ACCOUNTS in relay.env).
DEFAULT_ACCOUNTS = "ameer_imam=sheikh,ghazi_faiz=ghazi-faiz,haleem9=haleem"
LEADER_FLAG = Path(__file__).resolve().parent / "leader-off.flag"
# Where the stream's Zikr comes from: the box at the foot of the picture.
SOURCE_KEYS = ("paltalk", "app")
SOURCE_FLAG = Path(__file__).resolve().parent / "source-off.flag"


def accounts_from(value: str | None) -> dict[str, str]:
    """LEADER_ACCOUNTS ("account=leader,account=leader") as {account in
    lower case: leader}. An entry that names none of the leaders is left
    out; with nothing left, the accounts are the default ones."""
    def read(text: str | None) -> dict[str, str]:
        found = {}
        for entry in (text or "").split(","):
            name, sep, key = entry.partition("=")
            name, key = name.strip().lower(), key.strip().lower()
            if sep and name and key in LEADER_KEYS:
                found[name] = key
        return found
    return read(value) or read(DEFAULT_ACCOUNTS)


def leader_of(sender: str, text: str, accounts: dict[str, str]) -> str | None:
    """Whose Zikr a host's stage line says it is - the caller knows the line
    is one (a cue, or a Dua). A line passed on for another ("name: cue") is
    that name's, or nobody's when the name is no leader's account; any other
    line is its sender's, when the sender is a leader. None changes nothing:
    another admin's own line ("2nd" from siqarian2) says nothing about who
    leads. Nor does a Dua, whoever types it: by then the stage lines have
    said who leads, and another host's "Dua" would put that host's name on
    the Zikr's last minutes (no host typed one in the 64 sessions of the
    relay's log to 8 December, so nothing is lost by it)."""
    if is_dua(text or ""):
        return None
    name, _line = passed_on(text or "")
    who = sender if name is None else name
    return accounts.get((who or "").strip().lower())


def leader_switch() -> str:
    """"" while the leader is named, else the file that turns it off:
    leader-off.flag (or .txt, as Explorer saves it) beside the relay. Looked
    at each time it is asked: no restart."""
    return _switch(LEADER_FLAG)


def source_switch() -> str:
    """"" while the "live from" box is laid, else source-off.flag (or
    .txt) beside the relay, as leader_switch."""
    return _switch(SOURCE_FLAG)


def _switch(flag: Path) -> str:
    for path in (flag, flag.with_name(flag.name + ".txt")):
        try:
            if path.exists():
                return path.name
        except OSError:
            pass
    return ""


class Strips:
    """The leaders' headings, laid on the stage picture.

    <folder>/<key>.png is a whole frame, transparent but for the heading.
    Only the part of it that is drawn is kept (scaled first when the stage
    picture has another size), and only that part of the picture is
    touched. A file replaced while the relay runs is read again (mark tells
    the relay to lay the picture again). A missing file, no leader, or any
    error: the picture as it came, said once.

    keys, what and noun make the same thing of the "live from" boxes
    (SOURCE_KEYS, "source", "box")."""

    KEPT = 6  # headings kept ready (one for each leader and picture size)

    def __init__(self, folder: Path, log=None, keys: tuple = LEADER_KEYS,  # noqa: ANN001 - (message) -> None
                 what: str = "leader", noun: str = "heading") -> None:
        self.folder = Path(folder)
        self.log = log or (lambda message: None)
        self.keys, self.what, self.noun = tuple(keys), what, noun
        self._lock = threading.Lock()
        # (leader, picture size) -> (the file's time, the heading or None, where it goes)
        self._cut: dict[tuple, tuple] = {}
        self._said: set[tuple[str, str]] = set()

    def path(self, key: str) -> Path:
        return self.folder / f"{key}.png"

    def mark(self, key: str | None) -> tuple | None:
        """What a picture laid for `key` now is laid with: the leader and
        the heading's file as it is (None for no leader). A picture whose
        mark is no longer this one is laid again."""
        if key not in self.keys:
            return None
        try:
            return key, self.path(key).stat().st_mtime_ns
        except OSError:
            return key, None  # no file: laid again once there is one

    def apply(self, picture: bytes, key: str | None) -> bytes:
        """`picture` (PNG) with the leader's heading on it, as PNG; the very
        bytes given when there is no leader, no heading, or anything fails."""
        if key not in self.keys:
            return picture
        try:
            path = self.path(key)
            try:
                stamp = path.stat().st_mtime_ns
            except OSError:
                self._say(key, "missing", f"[{self.what}] no {self.noun} for {key} ({path}): the picture goes out without one")
                return picture
            import io
            from PIL import Image
            base = Image.open(io.BytesIO(picture))
            base.load()
            if base.mode not in ("RGB", "RGBA"):
                base = base.convert("RGBA" if base.mode in ("LA", "PA") or "transparency" in base.info else "RGB")
            heading, box, why = self._heading(key, path, stamp, base.size)
            if heading is None:
                self._say(key, why, f"[{self.what}] {path.name} is not laid on the picture ({why}): it goes out without a {self.noun}")
                return picture
            part = base.crop(box)
            if part.mode != "RGBA":
                part = part.convert("RGBA")
            part.alpha_composite(heading)
            base.paste(part if base.mode == "RGBA" else part.convert(base.mode), box[:2])
            out = io.BytesIO()
            base.save(out, format="PNG", compress_level=1)
            with self._lock:  # it works: the next thing that goes wrong with it is said again
                self._said = {said for said in self._said if said[0] != key}
            return out.getvalue()
        except Exception as error:  # noqa: BLE001 - never the stream's picture for a heading
            self._say(key, type(error).__name__,
                      f"[{self.what}] the {self.noun} for {key} was not laid on the picture ({error!r}): it goes out without one")
            return picture

    def _heading(self, key: str, path: Path, stamp: int, size: tuple[int, int]) -> tuple:
        """The heading for a picture of `size`: (its drawn part as RGBA,
        the box it goes in, ""), or (None, None, why) for a file with no
        heading to lay. Kept until the file changes."""
        with self._lock:
            kept = self._cut.get((key, size))
            if kept is not None and kept[0] == stamp:
                return kept[1:]
            from PIL import Image
            with Image.open(path) as opened:
                strip = opened.convert("RGBA")
            heading, box, why = None, None, ""
            if strip.size != size:
                # The same shape only: stretched, the heading would lie over the stage's own text.
                if abs(strip.width * size[1] - strip.height * size[0]) > 0.02 * strip.height * size[0]:
                    why = f"it is {strip.width}x{strip.height}, the picture {size[0]}x{size[1]}"
                else:
                    strip = strip.resize(size, getattr(Image, "Resampling", Image).LANCZOS)
            if not why:
                alpha = strip.getchannel("A")
                box = alpha.getbbox()
                if box is None:
                    why = "nothing is drawn on it"
                elif alpha.getextrema()[0] == 255:
                    why = "no part of it is transparent"  # it would hide the whole stage
                else:
                    heading = strip.crop(box)
            if heading is None:
                box = None
            for other in [k for k, v in self._cut.items() if k[0] == key and v[0] != stamp]:
                del self._cut[other]  # the file before this one
            if len(self._cut) >= self.KEPT:
                self._cut.clear()
            self._cut[(key, size)] = (stamp, heading, box, why)
            return heading, box, why

    def _say(self, key: str, cause: str, message: str) -> None:
        with self._lock:
            if (key, cause) in self._said:
                return
            self._said.add((key, cause))
        try:
            self.log(message)
        except Exception:  # noqa: BLE001 - only a log line
            pass
