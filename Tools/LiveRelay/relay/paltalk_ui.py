"""Paltalk desktop through UI Automation: find, join and read the room.

The detections are the ones the listener proved in rehearsals on Our Sheikh
(Tools/LiveListener/listener_agent.py). Nothing here clicks with the mouse:
controls are invoked through accessibility, so the relay PC's cursor never
moves. Writing to the room (mic, chat) lives in RoomWriter and is refused
when the relay runs listen-only."""

from __future__ import annotations

import ctypes
import re
import subprocess
import time
from pathlib import Path

import psutil

PALTALK_PATHS = [
    Path(r"C:\Program Files\Paltalk\paltalk.exe"),
    Path(r"C:\Program Files (x86)\Paltalk\paltalk.exe"),
]


def log(message: str) -> None:
    print(f"{time.strftime('%H:%M:%S')} [paltalk] {message}", flush=True)


def paltalk_exe() -> Path | None:
    import os
    local = Path(os.environ.get("LOCALAPPDATA", ""))
    # The current installer puts Paltalk under the user's LocalAppData.
    for path in [*PALTALK_PATHS, local / "Paltalk" / "Paltalk.exe", local / "Programs" / "Paltalk" / "paltalk.exe"]:
        if path.exists():
            return path
    return None


def running() -> bool:
    return any((p.info.get("name") or "").lower() == "paltalk.exe" for p in psutil.process_iter(["name"]))


def main_window():
    """Paltalk's main window. After signing in, Paltalk can leave its old
    sign-in window ("LoggingWidget") open beside the main one, both named
    "Paltalk"; the main one holds ui::MainWidget."""
    from pywinauto import Desktop
    windows = [w for w in Desktop(backend="uia").windows() if (w.element_info.name or "") == "Paltalk"]
    if len(windows) > 1:
        for window in windows:
            try:
                try:
                    groups = [n for n in walk(window.element_info.element) if n.kind == "Group"]
                except Exception:  # noqa: BLE001 - the quick walk failed: the old one
                    groups = window.descendants(control_type="Group")
                if any(_aid(g).endswith("ui::MainWidget") for g in groups):
                    return window
            except Exception:  # noqa: BLE001
                continue
    return windows[0] if windows else None


def dismiss_prompt() -> bool:
    """Cancels a Paltalk confirmation box (e.g. its camera "Video Settings"
    prompt), which otherwise sits over the room unattended."""
    window = main_window()
    try:
        box = next((g for g in window.descendants(control_type="Group")
                    if (g.element_info.automation_id or "").endswith("ConfirmationMessageBox")), None) if window else None
        if box is None:
            return False
        buttons = {b.element_info.name or "": b for b in box.parent().descendants(control_type="Button")}
        # Only the camera prompt: other boxes may ask something that matters.
        cancel = buttons.get("Cancel") if "Video Settings" in buttons else None
        if cancel is None:
            return False
        cancel.invoke()
        log("cancelled a Paltalk prompt")
        return True
    except Exception:  # noqa: BLE001
        return False


_started_at = 0.0


def ensure_running() -> str | None:
    """Starts Paltalk if needed. Returns a problem, or None."""
    global _started_at
    if running():
        return None if main_window() else "Paltalk is running but its window is hidden"
    exe = paltalk_exe()
    if not exe:
        return "Paltalk is not installed"
    if time.time() - _started_at < 90:
        # 9 November: started four times in six seconds while Paltalk's
        # launcher handed over to its updater; one start, then wait.
        return "Paltalk is starting"
    _started_at = time.time()
    subprocess.Popen([str(exe)], close_fds=True)
    log("started Paltalk")
    return "Paltalk was not running (started)"


def signed_in() -> bool:
    """Paltalk has passed its loading/sign-in screen: its contacts panel or
    room browser exists. Before that, opening a room link only restarts the
    loading."""
    window = main_window()
    if window is None:
        return False
    try:
        return any(any(key in (e.element_info.automation_id or "") for key in ("LeftPanelWidget", "ROOM_BROWSER_WIDGET", "RoomWidget"))
                   for e in window.descendants(control_type="Group"))
    except Exception:  # noqa: BLE001
        return False


def login_form() -> bool:
    """Paltalk is on its log-in form (signed out: the account was used
    elsewhere, or Paltalk's own login service failed, e.g. "unknown status:
    502"). Starting Paltalk over does not help there: someone must sign in."""
    from pywinauto import Desktop
    try:
        for window in Desktop(backend="uia").windows():
            if (window.element_info.name or "") != "Paltalk":
                continue
            if any((b.element_info.name or "") == "Log in" for b in window.descendants(control_type="Button")):
                return True
    except Exception:  # noqa: BLE001
        pass
    return False


def remote_desktop_connected() -> bool:
    """This desktop is being shown over Remote Desktop (someone is working on
    it), not running on the console unattended."""
    return bool(ctypes.windll.user32.GetSystemMetrics(0x1000))  # SM_REMOTESESSION


def restart() -> None:
    """Closes Paltalk; ensure_running starts it again."""
    for proc in psutil.process_iter(["name"]):
        if (proc.info.get("name") or "").lower() == "paltalk.exe":
            try:
                proc.kill()
            except psutil.Error:
                pass
    log("Paltalk closed for a restart")


def room_panel(window):
    return next((e for e in window.descendants(control_type="Group")
                 if (e.element_info.automation_id or "").endswith("ui::rooms::RoomWidget")), None)


def joined(markers: list[str]) -> str | None:
    """The joined room's matching text line, or None when not in that room.
    The room name is drawn as a picture, so the room is recognised by its
    topic line (or any text) containing one of `markers`."""
    window = main_window()
    if window is None:
        return None
    try:
        panel = room_panel(window)
        if panel is None:
            return None
        if _close_failed_room(panel):
            return None
        wanted = [m.lower() for m in markers if m]
        # Opened by the room's own id (PALTALK_ROOM_LINK), an open room panel
        # is that room; no topic line is needed.
        if not wanted:
            return "room open"
        for label in panel.descendants(control_type="Text"):
            text = label.element_info.name or ""
            if any(m in text.lower() for m in wanted):
                return text
    except Exception:  # noqa: BLE001 - the UI changes under us
        return None
    return None


def close_popups() -> bool:
    """Paltalk's tips ("View a member on webcam"...) open as a layered
    overlay over the room, and the room cannot be read behind them. Their
    own close button only - never the room tab's."""
    window = main_window()
    if window is None:
        return False
    closed = False
    try:
        for button in window.descendants(control_type="Button"):
            aid = button.element_info.automation_id or ""
            if "ui::vog::LayeredWidget" in aid and "close" in (button.element_info.name or "").lower():
                button.invoke()
                closed = True
    except Exception:  # noqa: BLE001 - the UI changes under us
        pass
    if closed:
        log("closed a Paltalk pop-up")
    return closed


def _close_failed_room(panel) -> bool:
    """A room that closed (or never opened) leaves its tab behind with
    "The room you are trying to enter is currently not open... [Close Room]"
    over it - the tab is not the room. Press Close Room, so the next join
    opens the room afresh; True while that notice is up."""
    for overlay in panel.descendants(control_type="Group"):
        if not (overlay.element_info.automation_id or "").endswith("JoinRoomFailedMessageOverlayWidget"):
            continue
        if not overlay.is_visible():
            return False
        for button in overlay.descendants(control_type="Button"):
            try:
                button.invoke()
                log("the room is not open: closed its tab")
            except Exception:  # noqa: BLE001 - the next round tries again
                pass
            break
        return True
    return False


def try_join(room: str, link: str | None = None) -> bool:
    """Opens the room by its deep link (paltalk://group/<id>, what the room's
    public paltalk.im link resolves to), else searches it and opens its tile."""
    if link:
        import os
        try:
            os.startfile(link)
            log(f"opened {link}")
            return True
        except OSError as error:
            log(f"could not open {link}: {error}")
    window = main_window()
    if window is None:
        return False
    try:
        if window.is_minimized():
            window.restore()
        box = next((e for e in window.descendants(control_type="Edit")
                    if (e.element_info.name or "") == "Search Room"), None)
        if box is None:
            # The search lives on the room browser: open it first.
            rooms = next((b for b in window.descendants(control_type="Button")
                          if (b.element_info.name or "") == "ContactList_RoomsButton"), None)
            if rooms is not None:
                rooms.invoke()
                time.sleep(4)
                box = next((e for e in window.descendants(control_type="Edit")
                            if (e.element_info.name or "") == "Search Room"), None)
        if box is None:
            log("search box not found")
            return False
        box.set_edit_text(room)
        # The search's own button, pressed through accessibility: an Enter
        # key only lands when Paltalk is the foreground window, which a
        # remote or console session cannot promise.
        start = next((e for e in window.descendants(control_type="Button")
                      if (e.element_info.name or "") == "Start Search"), None)
        if start is not None:
            start.invoke()
        else:
            try:
                window.set_focus()
                box.set_focus()
            except Exception:  # noqa: BLE001 - Windows may refuse to change focus
                pass
            box.type_keys("{ENTER}", set_foreground=False)
        time.sleep(4)
        wanted = room.strip().lower()
        tiles = [t for t in window.descendants(control_type="Button")
                 if (t.element_info.automation_id or "").endswith("RoomTiles")]
        exact = [t for t in tiles if (t.element_info.name or "").strip().lower() == wanted]
        close = [t for t in tiles if wanted in (t.element_info.name or "").strip().lower()]
        for tile in exact or close:
            log(f"room listed: {tile.element_info.name}; opening it")
            tile.invoke()
            return True
        log(f"room {room!r} not listed (closed?); tiles: {[t.element_info.name for t in tiles][:6]}")
    except Exception as error:  # noqa: BLE001
        log(f"room search failed: {error}")
    return False


def someone_talking() -> bool:
    window = main_window()
    try:
        panel = room_panel(window) if window else None
        return panel is not None and any(
            (e.element_info.automation_id or "").endswith("ui::rooms::TalkerWidget")
            for e in panel.descendants(control_type="Group"))
    except Exception:  # noqa: BLE001
        return False


def toggle_speaker() -> bool:
    window = main_window()
    try:
        panel = room_panel(window) if window else None
        button = next((e for e in panel.descendants(control_type="Button")
                       if (e.element_info.name or "") == "Toggle Speaker"), None) if panel else None
        if button is None:
            return False
        button.invoke()
        return True
    except Exception:  # noqa: BLE001
        return False


def hide_video() -> bool:
    """Closes the room's video area: the relay needs only sound and chat,
    and decoding cameras costs memory a 2 GB server does not have."""
    window = main_window()
    try:
        panel = room_panel(window) if window else None
        button = next((e for e in panel.descendants(control_type="Button")
                       if (e.element_info.name or "") == "Hide Video Area"), None) if panel else None
        if button is None:
            return False
        button.invoke()
        return True
    except Exception:  # noqa: BLE001
        return False


def chat_messages() -> list[tuple[str, str]]:
    """(sender, text) for each message in the room's chat, top to bottom.
    Paltalk names the sender only on the first of consecutive messages, so
    an unnamed message belongs to the previous sender."""
    window = main_window()
    if window is None:
        return []
    found = []
    try:
        items = [i for i in window.descendants()
                 if (i.element_info.automation_id or "").endswith("ui::chatlog::TextMessageWidget")]
        items.sort(key=lambda i: i.rectangle().top)
        previous = ""
        for item in items:
            sender = text = ""
            for part in item.descendants():
                kind = (part.element_info.automation_id or "").rsplit(".", 1)[-1]
                if kind == "QLabel" and not sender:
                    sender = part.window_text() or ""
                elif kind == "QTextBrowser":
                    try:
                        text = part.iface_text.DocumentRange.GetText(-1) or ""
                    except Exception:  # noqa: BLE001
                        text = part.window_text() or ""
            sender = sender.strip() or previous
            previous = sender
            if sender and text.strip():
                found.append((sender, text.strip()))
    except Exception:  # noqa: BLE001
        return []
    return found


class ChatFollower:
    """Yields only messages that appeared since the last read."""

    def __init__(self) -> None:
        self.seen: list[tuple[str, str]] | None = None

    def new(self) -> list[tuple[str, str]]:
        current = chat_messages()
        if self.seen is None:
            self.seen = current
            return []
        start = 0
        for size in range(min(len(self.seen), len(current)), 0, -1):
            if self.seen[-size:] == current[:size]:
                start = size
                break
        if start == 0 and current and self.seen and current[-1] == self.seen[-1]:
            start = len(current)
        fresh = current[start:]
        self.seen = current
        return fresh


def dump_controls(path: Path) -> None:
    """Writes every control in Paltalk's window (type, name, automation id)
    to a file, for finding the mic and chat-input controls in a new client."""
    window = main_window()
    if window is None:
        path.write_text("Paltalk window not found\n", encoding="utf-8")
        return
    lines = []
    for e in window.descendants():
        info = e.element_info
        lines.append(f"{info.control_type}\t{info.name!r}\t{info.automation_id}")
    path.write_text("\n".join(lines), encoding="utf-8")


class RoomWriter:
    """Mic and chat in the room. Only in a room the relay is allowed to speak
    in; the agent never builds one in listen-only mode."""

    MIC_NAMES = ("Talk", "Push to Talk", "Mic", "Microphone", "Lock Mic", "Hold Mic")

    def _panel(self):
        window = main_window()
        return room_panel(window) if window else None

    def mic_button(self):
        panel = self._panel()
        if panel is None:
            return None
        for e in panel.descendants(control_type="Button"):
            name = (e.element_info.name or "").strip()
            if any(name.lower() == n.lower() for n in self.MIC_NAMES) or "talk" in (e.element_info.automation_id or "").lower():
                return e
        return None

    def press_mic(self) -> bool:
        button = self.mic_button()
        if button is None:
            return False
        try:
            button.invoke()
            return True
        except Exception:  # noqa: BLE001
            return False

    def send_chat(self, text: str) -> bool:
        """Types into the room's message box ("Send message") and sends, then
        confirms the line appeared in the chat log. A private room hides its
        chat until "Toggle Chat Visibility" is pressed. Proven 2026-11-06 in
        the simulation room: focus the box, type, Enter (setting the text
        through accessibility did not send)."""
        panel = self._panel()
        if panel is None:
            return False
        try:
            def box_of():
                return next((e for e in panel.descendants(control_type="Edit")
                             if (e.element_info.name or "") == "Send message"
                             or "RoomEditMessageWidget" in (e.element_info.automation_id or "")), None)
            box = box_of()
            if box is None:
                show = next((b for b in panel.descendants(control_type="Button")
                             if (b.element_info.name or "") == "Toggle Chat Visibility"), None)
                if show is not None:
                    show.invoke()
                    time.sleep(2)
                    box = box_of()
            if box is None:
                return False
            box.set_focus()
            box.type_keys(text, with_spaces=True, set_foreground=True)
            time.sleep(0.3)
            box.type_keys("{ENTER}", set_foreground=True)
            time.sleep(1.5)
            return any(t == text for _, t in chat_messages()[-5:])
        except Exception:  # noqa: BLE001
            return False


# MARK: - One look per round (since 2026-11-06)
#
# The relay used to walk Paltalk's accessibility tree five or six times every
# two seconds, and any error in a walk read as "not in the room". On
# 6 November that sent the dua in the middle of the Zikr. Now the window is
# walked once per round with its properties fetched in the same call, and a
# failed read is "unknown" - which never counts as leaving the room.


def _aid(element) -> str:
    if type(element) is Node:
        return element.aid
    try:
        return element.element_info.automation_id or ""
    except Exception:  # noqa: BLE001 - a control that just went away
        return ""


def _name(element) -> str:
    if type(element) is Node:
        return element.name
    try:
        return element.element_info.name or ""
    except Exception:  # noqa: BLE001
        return ""


def _kind(element) -> str:
    if type(element) is Node:
        return element.kind
    try:
        return element.element_info.control_type or ""
    except Exception:  # noqa: BLE001
        return ""


# MARK: - The cached raw walk (since 2026-11-13)
#
# pywinauto's descendants() wraps every control in objects that point at each
# other, so a walk of Paltalk's window left tens of thousands of objects only
# Python's full garbage collection could free - 100-160 ms with every thread
# stopped, the sound callback included (52 s of the 13 November Zikr lost).
# And it fetched each control's automation id from Paltalk again on every
# filter: nine trips into Paltalk per control per round, a 50-90 s round in a
# full room. Now one UI Automation call fetches every control with the five
# properties the relay reads, and all the filtering is plain Python. Any
# trouble with it (a window that went away under the walk) falls back to the
# old walk, so a round is never lost to it.

_uia = None


def _uia_parts():
    """pywinauto's UI Automation object, its ids, and the request that fetches
    every property the relay reads in the walk itself."""
    global _uia
    if _uia is None:
        from pywinauto.uia_defines import IUIA
        uia = IUIA()
        ids = uia.UIA_dll
        request = uia.iuia.CreateCacheRequest()
        for prop in (ids.UIA_AutomationIdPropertyId, ids.UIA_NamePropertyId, ids.UIA_ControlTypePropertyId,
                     ids.UIA_ClassNamePropertyId, ids.UIA_BoundingRectanglePropertyId, ids.UIA_RuntimeIdPropertyId):
            request.AddProperty(prop)
        # The request's own filter (UI Automation's control view) is kept: it
        # is what pywinauto's FindAll walk returned, control for control
        # (tests/test_uia_walk.py); the raw view adds a third more.
        _uia = (uia, ids, request)
    return _uia


class Node:
    """One control as fetched in the walk: plain values, no links to other
    objects, so it is freed the moment the view is dropped. It answers the
    few pywinauto calls the relay makes (invoke, is_visible, rectangle,
    descendants, window_text, element_info), so the helpers below take it
    or a pywinauto wrapper alike."""

    __slots__ = ("aid", "name", "kind", "cls", "rect", "rid", "el")

    def __init__(self, element) -> None:  # noqa: ANN001 - IUIAutomationElement
        uia, ids, _ = _uia_parts()
        self.el = element
        self.aid = element.CachedAutomationId or ""
        self.name = element.CachedName or ""
        self.kind = uia.known_control_type_ids.get(element.CachedControlType, "")
        self.cls = element.CachedClassName or ""
        box = element.CachedBoundingRectangle
        self.rect = (box.left, box.top, box.right, box.bottom)
        try:
            rid = element.GetCachedPropertyValue(ids.UIA_RuntimeIdPropertyId)
            self.rid = tuple(rid) if rid else ()
        except Exception:  # noqa: BLE001 - a control without one
            self.rid = ()

    # pywinauto's element_info, for code written against wrappers.
    @property
    def element_info(self) -> "Node":
        return self

    @property
    def automation_id(self) -> str:
        return self.aid

    @property
    def control_type(self) -> str:
        return self.kind

    @property
    def class_name(self) -> str:
        return self.cls

    @property
    def runtime_id(self) -> tuple:
        return self.rid

    def key(self) -> str:
        """The control's identity while Paltalk keeps it (its runtime id)."""
        return ".".join(str(n) for n in self.rid)

    def wrapper(self):
        """A pywinauto wrapper of this control, made only to act on it."""
        from pywinauto.controls.uiawrapper import UIAWrapper
        from pywinauto.uia_element_info import UIAElementInfo
        return UIAWrapper(UIAElementInfo(self.el))

    def invoke(self):
        return self.wrapper().invoke()

    def is_visible(self) -> bool:
        return self.wrapper().is_visible()

    def rectangle(self):
        """Where the control is now (as pywinauto reads it), else where it was
        in the walk: the speaker icon is read from the screen at this box."""
        from pywinauto.win32structures import RECT
        box = RECT()
        try:
            now = self.el.CurrentBoundingRectangle
            box.left, box.top, box.right, box.bottom = now.left, now.top, now.right, now.bottom
        except Exception:  # noqa: BLE001 - gone since the walk
            box.left, box.top, box.right, box.bottom = self.rect
        return box

    def descendants(self, control_type: str | None = None) -> list["Node"]:
        return [n for n in walk(self.el) if not control_type or n.kind == control_type]

    def text(self) -> str:
        """The control's text through its Text pattern (raises without one)."""
        from pywinauto.uia_defines import get_elem_interface
        return get_elem_interface(self.el, "Text").DocumentRange.GetText(-1) or ""

    def window_text(self) -> str:
        """pywinauto's window_text(): the Text pattern's words when the
        control has a class and the pattern, else its name."""
        if not self.cls:
            return self.name
        try:
            return self.text()
        except Exception:  # noqa: BLE001
            return self.name


def walk(element) -> list[Node]:  # noqa: ANN001 - IUIAutomationElement
    """Every control under `element`, fetched in one call with its properties."""
    uia, _, request = _uia_parts()
    found = element.FindAllBuildCache(uia.tree_scope["descendants"], uia.true_condition, request)
    if not found:
        return []
    return [Node(found.GetElement(i)) for i in range(found.Length)]


class View:
    """Paltalk's main window as read in one walk."""

    def __init__(self) -> None:
        self.window = None
        self.elements: list = []
        self.ok = False
        self.error = ""
        self.seconds = 0.0
        self.raw = False   # read by the cached raw walk (Nodes), not pywinauto's
        self.scope = ""    # "" the whole window; "chat" or "rooms" for look_part()

    def first(self, suffix: str = "", name: str = "", kind: str = "", contains: str = ""):
        for element in self.elements:
            if suffix and not _aid(element).endswith(suffix):
                continue
            if contains and contains not in _aid(element):
                continue
            if name and _name(element) != name:
                continue
            if kind and _kind(element) != kind:
                continue
            return element
        return None

    def all(self, suffix: str = "", contains: str = "", kind: str = "") -> list:
        return [e for e in self.elements
                if (not suffix or _aid(e).endswith(suffix)) and (not contains or contains in _aid(e))
                and (not kind or _kind(e) == kind)]


looked = (0.0, 0)  # the last full walk: (seconds, controls), for the health line

# The quick walk was proven on other windows, never on Paltalk's own before
# it went live. So the relay proves it as it runs: the first three walks, and
# then every 150th, are read the old way too, and the two must name the same
# controls. Paltalk draws between the two reads (a chat line, a member), so a
# few may differ; two checks in a row far apart mean the quick walk is wrong
# for this Paltalk, and the relay goes back to the old walk until restarted.
CHECK_FIRST, CHECK_EVERY = 3, 150
_looks = 0
_disagreed = 0
_slow_only = False


def _cross_check(view: View, quick_seconds: float) -> None:
    global _looks, _disagreed, _slow_only
    _looks += 1
    if _looks > CHECK_FIRST and _looks % CHECK_EVERY:
        return
    from collections import Counter
    started = time.time()
    try:
        try:
            old = view.window.descendants(cache_enable=True)
        except TypeError:
            old = view.window.descendants()
        slow = Counter((_aid(e), _kind(e)) for e in old)
    except Exception as error:  # noqa: BLE001 - the window changed under the old walk: no verdict
        log(f"walk check skipped ({str(error)[:60]})")
        return
    quick = Counter((_aid(e), _kind(e)) for e in view.elements)
    apart = sum(((slow - quick) + (quick - slow)).values())
    allowed = max(12, len(old) // 20)
    if apart <= allowed:
        _disagreed = 0
        log(f"walk check: the quick walk agrees with the old one ({len(view.elements)} controls, {apart} apart; "
            f"quick {quick_seconds:.1f} s, old {time.time() - started:.1f} s)")
        return
    _disagreed += 1
    log(f"walk check: the walks DISAGREE ({len(view.elements)} quick, {len(old)} old, {apart} apart)")
    if _disagreed >= 2:
        _slow_only = True
        log("walk check: twice in a row: reading Paltalk the old way from now on")
    else:
        _looks = 0  # check the next walk as well


def look() -> View:
    """One walk of Paltalk's main window, its properties fetched in the walk."""
    global looked
    view = View()
    started = time.time()
    try:
        view.window = main_window()
    except Exception as error:  # noqa: BLE001
        view.error = f"window: {error!r}"[:120]
        return view
    if view.window is None:
        view.error = "no Paltalk window"
        return view
    try:
        if _slow_only:
            raise RuntimeError("the two walks disagreed earlier")
        # Paltalk redrawing under the walk (a tab opening, a chat line) fails
        # it with "an event was unable to invoke any of the subscribers";
        # the same walk a moment later reads it.
        for again in range(3):
            try:
                view.elements = walk(view.window.element_info.element)
                break
            except Exception:  # noqa: BLE001
                if again == 2:
                    raise
                time.sleep(0.2)
        view.raw = view.ok = True
        _cross_check(view, time.time() - started)
    except Exception as raw_error:  # noqa: BLE001 - COM error or a window gone stale: the old walk
        try:
            try:
                view.elements = view.window.descendants(cache_enable=True)
            except TypeError:
                view.elements = view.window.descendants()
            view.ok, view.raw = True, False
            if not _slow_only:
                log(f"the quick walk failed ({str(raw_error)[:80]}); read the slow way")
        except Exception as error:  # noqa: BLE001 - the UI changed under the walk
            view.error = f"walk: {error!r}"[:120]
    view.seconds = time.time() - started
    looked = (view.seconds, len(view.elements))
    return view


# The chat log and Active Rooms can be read again on their own between full
# walks: a walk of only that part of the window costs a fraction of the whole.
# The part is the nearest container holding everything the full walk found
# for it, remembered until a read of it fails.
PARTS = {
    "chat": lambda n: _aid(n).endswith("ui::chatlog::TextMessageWidget"),
    "rooms": lambda n: ".RoomItem_" in _aid(n) or (_kind(n) == "Button" and _name(n).startswith("RoomItem_")),
}
_containers: dict[str, object] = {}


def _container(view: View, part: str):
    """The nearest ancestor holding every control of `part` the full walk
    saw, or None."""
    select = PARTS[part]
    mine = [n for n in view.elements if type(n) is Node and select(n)]
    if not mine:
        return None
    wanted = {n.key() for n in mine}
    uia, _, _ = _uia_parts()
    climb = uia.iuia.RawViewWalker
    element = mine[0].el
    for _ in range(4):
        element = climb.GetParentElement(element)
        if not element:
            return None
        if wanted <= {n.key() for n in walk(element) if select(n)}:
            return element
    return None


def look_part(part: str, last: View | None = None) -> View:
    """Only the chat log ("chat") or Active Rooms ("rooms"), found from the
    last full walk `last`; the full walk itself whenever the part cannot be
    read on its own (not found yet, gone, or a COM error)."""
    started = time.time()
    element = _containers.get(part)
    try:
        if element is None and last is not None and last.ok and last.raw:
            element = _container(last, part)
        if element is not None:
            nodes = walk(element)
            if any(PARTS[part](n) for n in nodes):
                _containers[part] = element
                view = View()
                view.window = last.window if last is not None else None
                view.elements, view.ok, view.raw, view.scope = nodes, True, True, part
                view.seconds = time.time() - started
                return view
    except Exception:  # noqa: BLE001 - Paltalk rebuilt that part: find it again
        pass
    _containers.pop(part, None)
    return look()


def room_status(view: View, markers: list[str], room: str = "") -> tuple[str, str]:
    """("in", text) in the room; ("closed", why) when Paltalk says the room is
    not open; ("out", why) when no room is open at all; ("unknown", why) when
    the window could not be read - which says nothing about the room."""
    if not view.ok:
        return "unknown", view.error or "window not read"
    # "Reconnecting - hold tight while we attempt to get you back online":
    # Paltalk has lost its own servers. Its room tab stays listed with a stale
    # member count and a blank room (6 November, an hour of it), which is not
    # the room and not leaving it either.
    # The dialog is Paltalk's ReconnectWidget (its buttons are named
    # ReconnectWidget_HideButton / _CloseAppButton, not by their words).
    reconnect = view.first(contains="ReconnectWidget")
    if reconnect is not None:
        try:
            showing = reconnect.is_visible()
        except Exception:  # noqa: BLE001
            showing = True
        if showing:
            return "unknown", "Paltalk is reconnecting to its servers"
    overlay = view.first(suffix="JoinRoomFailedMessageOverlayWidget")
    if overlay is not None:
        try:
            showing = overlay.is_visible()
        except Exception:  # noqa: BLE001
            showing = False
        if showing:
            try:
                button = next(iter(overlay.descendants(control_type="Button")), None)
                if button is not None:
                    button.invoke()
                    log("the room is not open: closed its tab")
            except Exception:  # noqa: BLE001 - the next round tries again
                pass
            return "closed", "Paltalk says the room is not open"
    panel = view.first(suffix="ui::rooms::RoomWidget")
    tab = view.first(contains=".RoomItem_", kind="Group")
    if room and tab is not None:
        # Active Rooms names each open room ("RoomItem_<name>"): another room
        # open on the relay's Paltalk is not ours - close it.
        tabs = view.all(contains=".RoomItem_", kind="Group")
        ours = [t for t in tabs if _aid(t).endswith(f"RoomItem_{room}")]
        if not ours:
            names = [_aid(t).rsplit("RoomItem_", 1)[-1] for t in tabs]
            for close in view.all(kind="Button"):
                if _name(close).startswith("RoomItem_") and _name(close).endswith("_CloseButton"):
                    try:
                        close.invoke()
                        log(f"closed another room's tab ({_name(close)[9:-12]})")
                    except Exception:  # noqa: BLE001
                        pass
            return "out", f"another room is open ({', '.join(names)[:80]}), not {room!r}"
    if panel is None:
        if tab is not None:
            # Joined, but another page (home, settings) is in front.
            return "unknown", "the room's tab is open but not shown"
        return "out", "no room open in Paltalk"
    if room_chatters(view) == 0:
        # 9 November, Contabo: Paltalk listed the room, its panel and topic,
        # but drew nothing and counted 0 chatters - the room was not open,
        # and a Zikr started on it with silence for 22 minutes. An open
        # room always has its host in it.
        return "unknown", "the room's tab shows 0 chatters (not open yet)"
    wanted = [m.lower() for m in markers if m]
    if not wanted:
        return "in", "room open"
    for element in view.elements:
        if "RoomWidget" in _aid(element) and _kind(element) == "Text":
            text = _name(element)
            if any(m in text.lower() for m in wanted):
                return "in", text
    return "unknown", "a room is open but its topic does not match"


CHATTERS = re.compile(r"^\s*(\d+)\s+chatters?\s*$", re.IGNORECASE)


def room_chatters(view: View) -> int | None:
    """The chatter count under Active Rooms ("46 chatters"), or None when
    Paltalk does not show one to UI automation."""
    for element in view.all(contains=".RoomItem_"):
        match = CHATTERS.match(_name(element))
        if match:
            return int(match.group(1))
    return None


def room_tab_open(view: View) -> bool:
    """A room is listed under Active Rooms (joined, or its tab still open)."""
    return view.ok and (view.first(contains=".RoomItem_", kind="Group") is not None
                        or view.first(suffix="ui::rooms::RoomWidget") is not None)


def speaker_icon(view: View):
    """The room's speaker icon under Active Rooms, or None."""
    for element in view.all(contains=".RoomItem_", kind="Image"):
        if _aid(element).endswith(".QLabel"):
            return element
    return None


def speaker_on(view: View) -> bool | None:
    """Whether the room's speaker is on, read from its icon under Active
    Rooms: a green speaker when on, a grey crossed one when muted. Paltalk
    exposes the state nowhere else (proven 2026-11-06). None when it cannot
    be told (no icon, or the screen is not being drawn)."""
    return icon_on(speaker_icon(view))


def icon_on(icon) -> bool | None:  # noqa: ANN001
    if icon is None:
        return None
    try:
        from PIL import ImageGrab
        box = icon.rectangle()
        if box.width() < 6 or box.height() < 6:
            return None
        pixels = list(ImageGrab.grab(bbox=(box.left, box.top, box.right, box.bottom)).convert("RGB").getdata())
    except Exception:  # noqa: BLE001 - no screen to read (e.g. a session not drawn)
        return None
    green = sum(1 for r, g, b in pixels if g > r + 40 and g > b + 20)
    if green >= 8:
        return True
    # A drawn icon has edges; a flat area means nothing is drawn there.
    if max(sum(p) for p in pixels) - min(sum(p) for p in pixels) < 60:
        return None
    return False


def leave_room(view: View, room: str) -> bool:
    """Closes the room's tab under Active Rooms (its RoomItem close button)."""
    for button in view.all(kind="Button"):
        name = _name(button)
        if name.startswith("RoomItem_") and name.endswith("_CloseButton") and (not room or name == f"RoomItem_{room}_CloseButton"):
            try:
                button.invoke()
                return True
            except Exception:  # noqa: BLE001
                return False
    return False


def press_speaker(view: View) -> bool:
    button = view.first(name="Toggle Speaker", kind="Button")
    if button is None:
        return False
    try:
        button.invoke()
        return True
    except Exception:  # noqa: BLE001
        return False


def close_popups_in(view: View) -> bool:
    closed = False
    for button in view.all(contains="ui::vog::LayeredWidget", kind="Button"):
        if "close" in _name(button).lower():
            try:
                button.invoke()
                closed = True
            except Exception:  # noqa: BLE001
                pass
    if closed:
        log("closed a Paltalk pop-up")
    return closed


def signed_in_view(view: View) -> bool:
    return view.ok and any(any(key in _aid(e) for key in ("LeftPanelWidget", "ROOM_BROWSER_WIDGET", "RoomWidget"))
                           for e in view.elements)


def _read_message(item) -> tuple[str, str]:  # noqa: ANN001
    """(sender as shown, text) of one TextMessageWidget; the sender is blank
    on a message that continues the previous sender's."""
    sender = text = ""
    for part in item.descendants():
        kind = _aid(part).rsplit(".", 1)[-1]
        if kind == "QLabel" and not sender:
            sender = part.window_text() or ""
        elif kind == "QTextBrowser":
            try:
                text = part.text() if type(part) is Node else (part.iface_text.DocumentRange.GetText(-1) or "")
            except Exception:  # noqa: BLE001
                text = part.window_text() or ""
    return sender, text


def messages_in(view: View, known: dict[str, tuple[str, str]] | None = None) -> list[tuple[str, str, str]]:
    """(key, sender, text) for each chat message on screen, top to bottom.
    The key is the message's own accessibility id while Paltalk keeps it, so
    a redraw that shows the same messages again is not read as new ones.
    `known` (key -> what was read) spares opening a message twice: the walk
    already gives every message's place and key, so only new ones cost a
    trip into Paltalk (before, every message on screen did, every round)."""
    items = view.all(suffix="ui::chatlog::TextMessageWidget")
    found = []
    try:
        items.sort(key=lambda i: i.rect[1] if type(i) is Node else i.rectangle().top)
    except Exception:  # noqa: BLE001
        pass
    previous = ""
    seen: dict[str, tuple[str, str]] = {}
    for item in items:
        try:
            key = item.key() if type(item) is Node else ".".join(str(n) for n in (item.element_info.runtime_id or ()))
            if known is not None and key and key in known:
                sender, text = known[key]
            else:
                sender, text = _read_message(item)
        except Exception:  # noqa: BLE001 - scrolled away while being read
            continue
        if text.strip():
            # A blank read is not remembered: with 190 people in the room
            # Paltalk can answer before the words are filled in, and keeping
            # the blank would hide that message's cue for as long as it stays
            # on screen. It is read again next round, as before the cache.
            seen[key] = (sender, text)
        sender = sender.strip() or previous
        previous = sender
        if sender and text.strip():
            found.append((key, sender, text.strip()))
    if known is not None:
        # Only what is on screen now: the cache never outgrows the chat.
        known.clear()
        known.update(seen)
    return found


class MessageFollower:
    """Messages that appeared since the last read, each given once: by its
    on-screen identity, and by its words for the same sender within a few
    minutes (Paltalk can rebuild the chat with new identities)."""

    def __init__(self) -> None:
        self.keys: set[str] = set()
        self.words: dict[tuple[str, str], float] = {}
        self.primed = False
        self.read: dict[str, tuple[str, str]] = {}  # key -> (sender, text) of the messages on screen
        self.seconds = 0.0  # how long the last read took (the health line's chat=)

    def new(self, view: View) -> list[tuple[str, str]]:
        now = time.time()
        started = time.perf_counter()
        current = messages_in(view, self.read)
        self.seconds = time.perf_counter() - started
        if self.primed and len(current) >= 5 and not any(key in self.keys for key, _, _ in current):
            # 12 November: ameer_imam's "1st Latifa" was never read while 190
            # people joined - the chat scrolled past it between two reads.
            log(f"[chat] {len(current)} new messages and none from the last read: some scrolled past unread")
        fresh = []
        for key, sender, text in current:
            words = (sender.lower(), " ".join(text.lower().split()))
            if key in self.keys:
                continue
            self.keys.add(key)
            seen = self.words.get(words)
            self.words[words] = now
            if not self.primed or (seen is not None and now - seen < 600):
                continue
            fresh.append((sender, text))
        self.primed = True
        if len(self.keys) > 5000:
            self.keys = {key for key, _, _ in current}
        self.words = {w: t for w, t in self.words.items() if now - t < 900}
        return fresh


def _foreground_is_paltalk() -> bool:
    from ctypes import wintypes
    window = main_window()
    if window is None:
        return False
    pid = wintypes.DWORD()
    ctypes.windll.user32.GetWindowThreadProcessId(ctypes.windll.user32.GetForegroundWindow(), ctypes.byref(pid))
    return pid.value == window.process_id()
