"""Paltalk desktop through UI Automation: find, join and read the room.

The detections are the ones the listener proved in rehearsals on Our Sheikh
(Tools/LiveListener/listener_agent.py). Nothing here clicks with the mouse:
controls are invoked through accessibility, so the relay PC's cursor never
moves. Writing to the room (mic, chat) lives in RoomWriter and is refused
when the relay runs listen-only."""

from __future__ import annotations

import ctypes
import os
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
    global _main_handle
    windows = [w for w in Desktop(backend="uia").windows() if (w.element_info.name or "") == "Paltalk"]
    if len(windows) > 1:
        # The one found to be the main window before is still it: no walk of
        # every "Paltalk" window on every look. (Not with the switch to the
        # old walk on: that walks them as on 14 November.)
        if _main_handle is not None and not walk_switch():
            for window in windows:
                try:
                    if window.element_info.handle == _main_handle:
                        return window
                except Exception:  # noqa: BLE001
                    break
        for window in windows:
            try:
                try:
                    groups = [n for n in walk(window.element_info.element) if n.kind == "Group"]
                except Exception:  # noqa: BLE001 - the quick walk failed: the old one
                    groups = window.descendants(control_type="Group")
                if any(_aid(g).endswith("ui::MainWidget") for g in groups):
                    try:
                        _main_handle = window.element_info.handle or None
                    except Exception:  # noqa: BLE001
                        _main_handle = None
                    return window
            except Exception:  # noqa: BLE001
                continue
    return windows[0] if windows else None


def dismiss_prompt() -> bool:
    """Cancels a Paltalk confirmation box (e.g. its camera "Video Settings"
    prompt), which otherwise sits over the room unattended."""
    window = main_window()
    try:
        groups = window.descendants(control_type="Group") if window else []
        # Paltalk's "no webcam" box, at every start on a server without a
        # camera (10 Dec, the Ozonti server: Windows Server 2022 cannot run
        # the Darul Irfan Stage camera). It sits over the main window until
        # answered: Cancel, as for the camera prompt below.
        webcam = next((g for g in groups if _aid(g).endswith("confirm.webcamError")), None)
        if webcam is not None:
            cancel = next((b for b in webcam.descendants(control_type="Button")
                           if _aid(b).endswith("confirm.webcamError.reject")), None)
            if cancel is not None:
                cancel.invoke()
                log("cancelled Paltalk's no-webcam box")
                return True
        box = next((g for g in groups if _aid(g).endswith("ConfirmationMessageBox")), None)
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
    global _started_at, _reconnect_at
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
    _reconnect_at = 0.0  # a new Paltalk: the last one's Reconnecting dialog is not its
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
    global _reconnect_at
    for proc in psutil.process_iter(["name"]):
        if (proc.info.get("name") or "").lower() == "paltalk.exe":
            try:
                proc.kill()
            except psutil.Error:
                pass
    # Its dialog and its speaker went with it: neither is news of the new one.
    _reconnect_at = 0.0
    forget_speaker()
    forget_blind()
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
                forget_blind()
                log("the room is not open: closed its tab")
            except Exception:  # noqa: BLE001 - the next round tries again
                pass
            break
        return True
    return False


def try_join(room: str, link: str | None = None) -> bool:
    """Opens the room by its deep link (paltalk://group/<id>, what the room's
    public paltalk.im link resolves to), else searches it and opens its tile."""
    global _join_try_at
    _join_try_at = time.time()  # the room's tab opens and closes: no walk check meanwhile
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

    @classmethod
    def plain(cls, element, aid: str = "", name: str = "", kind: str = "", class_name: str = "",  # noqa: ANN001
              rect: tuple = (0, 0, 0, 0), rid: tuple = ()) -> "Node":
        """A Node from values already read (the old walk's controls, or a
        control read property by property)."""
        node = object.__new__(cls)
        node.el, node.aid, node.name, node.kind, node.cls, node.rect, node.rid = element, aid, name, kind, class_name, rect, rid
        return node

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


def _find(element, scope: str) -> list[Node]:  # noqa: ANN001 - IUIAutomationElement
    uia, _, request = _uia_parts()
    found = element.FindAllBuildCache(uia.tree_scope[scope], uia.true_condition, request)
    if not found:
        return []
    return [Node(found.GetElement(i)) for i in range(found.Length)]


def walk(element) -> list[Node]:  # noqa: ANN001 - IUIAutomationElement
    """Every control under `element`, fetched in one call with its properties."""
    return _find(element, "descendants")


# MARK: - The walk in parts (after the 14 November Daily Zikr)
#
# One FindAllBuildCache over the whole window is all or nothing: UI Automation
# reads every control's properties from Paltalk as it goes, and one control it
# cannot read fails the call for all 2,400 with 0x80040201
# (UIA_E_ELEMENTNOTAVAILABLE, which Windows words as "an event was unable to
# invoke any of the subscribers"). In the full room about two calls in three
# failed; three in a row sent the round to the old walk 30 times in 45
# minutes, a 41-69 s round each - two thirds of the Zikr's time.
#
# Now the whole window is tried once. When that fails it is read in parts:
# the window's children are listed and each child's subtree is read in its
# own call, going down only into what fails (or what the last whole walk
# showed to be very large), for at most PARTS_BUDGET seconds. Whatever was
# not read is counted (view.skipped) and never passes for "not there": a
# view read in parts can say the relay is in the room, never that it is out
# of it. When a view read in parts does not show the room, or may be missing
# the chat, the old walk reads the window as before - at most once in
# SLOW_EVERY seconds, the read in between being "unknown", which changes
# nothing.
#
# A container that keeps having to be read in parts and has never held a
# control the relay reads (the room's member list: 2,000 of the 2,400
# controls) is left unread on later walks in parts, for SKIP_SECONDS at a
# time, then read once more to make sure. Only the long list itself: never a
# container around it, where Paltalk may later put something beside the list.
ELEMENT_GONE = -2147220991   # 0x80040201, UIA_E_ELEMENTNOTAVAILABLE
ROOT = "<window>"            # the window's own key in the tables below
PART_DEPTH = 24              # how far down a failing subtree is split
PARTS_BUDGET = 8.0           # seconds for one walk in parts, the item-by-item reads included. Looked at between
                             # calls only: a walk overruns it by its last call (about 5 s on a large subtree)
PART_BIG = 400               # a container this large in the last whole walk is read child by child at once
SPLIT_SECONDS = 300.0        # a container that failed whole is read child by child for this long
SLOW_EVERY = 30.0            # the old walk at most this often, counted from its start (so with a lasting blind
                             # spot about every second or third look); between, an unsure read is "unknown"
BLIND_SPLIT = 60.0           # a failed whole walk whose walk in parts came back blind is not tried again for this long
CLOSED_HOLD = 90.0           # a blind view does not read "in" this long after Paltalk's "not open" was read
SLOW_ONLY_SECONDS = 1800.0   # "the old walk only" (the walks disagreed) lasts this long, then the quick walk is tried again
SKIP_AFTER = 3               # walks in which a container had to be read in parts before it may be left unread
SKIP_CLEAN = 2               # times its whole contents were read and held nothing the relay reads
SKIP_MIN = 150               # only a container of at least this many controls
SKIP_ITEMS = 100             # ... that is itself the long list: this many children, 99 in 100 of one kind
SKIP_SECONDS = 60.0          # left unread for this long, then read again to make sure
NEEDED_HOLD = 1800.0         # a container that held a control the relay reads is not left unread for this long
KID_SECONDS = 600.0          # how long a child's "read, nothing the relay reads" counts
LOG_EVERY = 30.0             # walk trouble: at most one line in this many seconds
SUMMARY_EVERY = 600.0        # and a summary line this often

_split: dict[str, float] = {}   # runtime id (ROOT = the window) -> read child by child until
_skip: dict[str, float] = {}    # runtime id -> left unread until
_recs: dict[str, "_Rec"] = {}   # what the walks in parts learned of the containers they split
_last_aids: list[str] = []      # the automation ids of the last whole walk, for the sizes
_last_whole_at = 0.0
_size_table: tuple | None = None
_slow_at = 0.0
_parts_off_until = 0.0
_markers: list[str] | None = None   # the room's markers and name as room_status was last asked
_room = ""
_in_since = 0.0                 # since when room_status has read "in" without a break
_join_try_at = 0.0
_main_handle = None
# Since the start, for the health line: each look is one of whole (one call),
# parts (read in parts), slow (the old walk) or none (no view: "unknown");
# partial counts the parts views that came back with something unread.
walks = {"whole": 0, "parts": 0, "partial": 0, "slow": 0, "none": 0}
_log_at = 0.0
_log_held = 0
_stats: dict = {}
_summary_at = 0.0

# What the relay reads from a view (room_status, room_chatters, speaker_icon,
# press_speaker, leave_room, close_popups_in, signed_in_view, messages_in,
# and the agent's "Hide Video Area"): a container that has held any of these
# is never left unread.
READS = ("ReconnectWidget", "JoinRoomFailedMessageOverlayWidget", "RoomBouncedOverlayWidget", ".RoomItem_", "ui::vog::LayeredWidget",
         "ui::chatlog::", "LeftPanelWidget", "ROOM_BROWSER_WIDGET", "ConfirmationMessageBox")
READ_BUTTONS = ("Toggle Speaker", "Hide Video Area", "Toggle Chat Visibility")


def _relay_reads(node: Node) -> bool:
    aid = node.aid
    if aid.endswith("ui::rooms::RoomWidget") or any(key in aid for key in READS):
        return True
    if node.kind == "Button":
        return node.name in READ_BUTTONS or node.name.startswith("RoomItem_")
    if node.kind == "Text" and "RoomWidget" in aid:
        # The room's topic line. Until room_status has said which words mark
        # the room, any text of the room may be it.
        if _markers is None:
            return True
        name = node.name.lower()
        return any(m in name for m in _markers)
    return False


def _hresult(error) -> int | None:  # noqa: ANN001
    code = getattr(error, "hresult", None)
    if code is None and getattr(error, "args", None):
        code = error.args[0]
    return code if isinstance(code, int) else None


def _code(error) -> str:  # noqa: ANN001
    code = _hresult(error)
    return f"0x{code & 0xFFFFFFFF:08X}" if code is not None else (type(error).__name__ + ": " + str(error))[:60]


def _gone(element) -> bool:  # noqa: ANN001
    """Paltalk says the control no longer exists."""
    try:
        element.CurrentControlType  # noqa: B018 - a live read
        return False
    except Exception as error:  # noqa: BLE001
        return _hresult(error) == ELEMENT_GONE


def _emptied(node: Node) -> bool:
    """Nothing was read under `node`, where the last whole walk had controls,
    and Paltalk says it no longer exists. Asked only then (a live read costs
    a call), so a control with nothing under it costs nothing more."""
    try:
        return _estimate(node.aid) > 0 and _gone(node.el)
    except Exception:  # noqa: BLE001 - as before: taken as read
        return False


def _live_node(element) -> Node:  # noqa: ANN001
    """One control read property by property (it could not be read with the
    others). Raises when its id, name or type cannot be read; its place is
    needed only where the relay uses it (the chat's order, the room's icon)."""
    uia, _, _ = _uia_parts()
    aid = element.CurrentAutomationId or ""
    name = element.CurrentName or ""
    kind = uia.known_control_type_ids.get(element.CurrentControlType, "")
    try:
        box = element.CurrentBoundingRectangle
        rect = (box.left, box.top, box.right, box.bottom)
    except Exception:  # noqa: BLE001
        if "ui::chatlog::" in aid or ".RoomItem_" in aid:
            raise
        rect = (0, 0, 0, 0)
    try:
        cls = element.CurrentClassName or ""
    except Exception:  # noqa: BLE001
        cls = ""
    try:
        rid = tuple(element.GetRuntimeId() or ())
    except Exception:  # noqa: BLE001
        rid = ()
    return Node.plain(element, aid, name, kind, cls, rect, rid)


def _label(node: Node | None) -> str:
    if node is None:
        return "the window"
    return f"{node.kind or '?'} {node.aid[-60:] or '(no id)'}"


def _estimate(aid: str) -> int:
    """About how many controls sat under the container with this automation
    id in the last whole walk (Paltalk's ids are paths: a control's id starts
    with its container's). Only a hint for which containers to read child by
    child at once; 0 when it cannot be told."""
    global _size_table
    if not aid or not _last_aids:
        return 0
    if _size_table is None or _size_table[0] is not _last_aids:
        under: dict[str, int] = {}
        exact: dict[str, int] = {}
        for one in _last_aids:
            if not one:
                continue
            exact[one] = exact.get(one, 0) + 1
            at = one.find(".")
            while at != -1:
                under[one[:at]] = under.get(one[:at], 0) + 1
                at = one.find(".", at + 1)
        _size_table = (_last_aids, under, exact)
    return _size_table[1].get(aid, 0) // max(1, _size_table[2].get(aid, 1))


class _Rec:
    """What the walks in parts know of one container they had to split."""

    __slots__ = ("label", "looks", "clean", "size", "items", "needed_at", "proved", "kids", "told", "listy", "aid")

    def __init__(self, label: str, aid: str = "") -> None:
        self.label = label
        self.aid = aid        # its automation id (the walk check leaves a long list's items out by it)
        self.looks = 0        # walks in which it was read child by child
        self.clean = 0        # times all its children were read and held nothing the relay reads
        self.size = 0
        self.items = 0
        self.needed_at = 0.0  # when a control the relay reads was last seen under it
        self.proved = False   # clean SKIP_CLEAN times: what is unread under it is not the relay's
        self.kids: dict[str, tuple[int, float]] = {}  # child runtime id -> (controls, when read clean)
        self.told = False
        self.listy = False    # a long list of one kind of item (the member list), not a container around one


class _Task:
    """One container being read child by child in this walk."""

    __slots__ = ("node", "el", "slot", "home", "depth", "keys", "labels", "kids", "listed", "lost", "why",
                 "complete", "needed", "size", "covered")

    def __init__(self, node, el, slot, home, depth, keys, labels) -> None:  # noqa: ANN001
        self.node, self.el, self.slot, self.home, self.depth = node, el, slot, home, depth
        self.keys, self.labels = keys, labels
        self.kids: list[list] = []   # [child, state, task, its subtree]: read / later / ignored / budget / unread
        self.listed = False
        self.lost = 0                # children the listing could not read
        self.why = ""                # why nothing under it was read: budget / failed / gone
        self.complete = self.needed = self.covered = False
        self.size = 0


def new_report() -> dict:
    return {"calls": 0, "failed": 0, "error": "", "where": "", "unread": [], "ignored": [], "gone": 0, "budget": False}


def _children(element, report: dict, deadline: float = float("inf")) -> tuple[list[Node], list]:  # noqa: ANN001
    """The children of `element` with their properties, and one entry for
    each child that could not be read (True: Paltalk says it is gone; None:
    not reached in time).
    Listing with properties reads every child, so one child that cannot be
    read fails the listing: then they are named without reading and read one
    by one, and only that child is lost (and those not reached by
    `deadline`). Raises when they cannot be named."""
    for _ in range(2):
        try:
            report["calls"] += 1
            return _find(element, "children"), []
        except Exception:  # noqa: BLE001 - once more, then one by one
            pass
    uia, _, request = _uia_parts()
    report["calls"] += 1
    found = element.FindAll(uia.tree_scope["children"], uia.true_condition)
    nodes: list[Node] = []
    lost: list[bool] = []
    for i in range(found.Length if found else 0):
        if time.time() > deadline:
            report["budget"] = True
            lost.append(None)
            continue
        child = found.GetElement(i)
        report["calls"] += 1
        try:
            nodes.append(Node(child.BuildUpdatedCache(request)))
        except Exception:  # noqa: BLE001
            try:
                nodes.append(_live_node(child))
            except Exception as error:  # noqa: BLE001 - this one control cannot be read
                lost.append(_hresult(error) == ELEMENT_GONE)
    return nodes, lost


def _flat(slot: list, out: list) -> list:
    for item in slot:
        if type(item) is list:
            _flat(item, out)
        else:
            out.append(item)
    return out


def _expand(task: _Task, queue, report: dict, deadline: float) -> None:  # noqa: ANN001
    if task.node is not None and time.time() > deadline:
        task.why = "budget"
        report["budget"] = True
        report["unread"].append((" > ".join(task.labels[-3:]), task.keys, "budget"))
        return
    try:
        children, lost = _children(task.el, report, deadline)
        if task.node is not None and not children and not lost and _emptied(task.node):
            # A control that has gone can list no children and raise nothing.
            raise OSError(ELEMENT_GONE, "listed nothing, and gone")
    except Exception as error:  # noqa: BLE001
        if task.node is None:
            raise  # the window's own children cannot be listed: not a walk
        gone = _hresult(error) == ELEMENT_GONE and _gone(task.el)
        task.why = "gone" if gone else "failed"
        report["failed"] += 1
        report["error"] = report["error"] or _code(error)
        report["where"] = " > ".join(task.labels[-3:])
        report["unread"].append((report["where"], task.keys, task.why))
        if gone:
            # It no longer exists: it is not shown as there, and what took
            # its place has not been read (so the view is not whole).
            report["gone"] += 1
            try:
                task.home.remove(task.node)
            except ValueError:
                pass
        return
    task.listed, task.lost = True, len(lost)
    for flag in lost:
        if flag is None:
            report["unread"].append((" > ".join([*task.labels[-2:], "a control not reached in time"]), task.keys, "budget"))
            continue
        report["failed"] += 1
        report["gone"] += 1 if flag else 0
        report["where"] = " > ".join([*task.labels[-2:], "a control that cannot be read"])
        report["unread"].append((report["where"], task.keys, "gone" if flag else "failed"))
    now = time.time()
    key = task.keys[-1]
    rec = _recs.get(key)
    order = list(range(len(children)))
    if rec is not None and rec.kids:
        # Short of time, the children not yet seen clean are read first.
        order.sort(key=lambda i: children[i].key() in rec.kids)
    subs = []
    for child in children:
        sub: list = []
        subs.append(sub)
        task.slot.append(child)
        task.slot.append(sub)
        task.kids.append([child, "", None, sub])
    first = len(task.kids) - len(children)
    for i in order:
        child, sub, kid = children[i], subs[i], task.kids[first + i]
        ckey = child.key()
        labels = (*task.labels, _label(child))
        keys = (*task.keys, ckey)
        if ckey and _skip.get(ckey, 0.0) > now:
            kid[1] = "ignored"
            known = _recs.get(ckey)
            report["ignored"].append(f"{_label(child)} ({known.size if known else '?'} controls)")
            continue
        if time.time() > deadline:
            kid[1] = "budget"
            report["budget"] = True
            report["unread"].append((" > ".join(labels[-3:]), keys, "budget"))
            continue
        if not ((ckey and _split.get(ckey, 0.0) > now) or _estimate(child.aid) >= PART_BIG):
            try:
                report["calls"] += 1
                below = _find(child.el, "descendants")
                if not below and _emptied(child):
                    # A control that has gone can read as empty with no error
                    # (seen on a closed window): that is not "nothing there".
                    kid[1] = "unread"
                    report["failed"] += 1
                    report["gone"] += 1
                    report["where"] = " > ".join(labels[-3:])
                    report["unread"].append((report["where"], keys, "gone"))
                    continue
                sub.extend(below)
                kid[1] = "read"
                continue
            except Exception as error:  # noqa: BLE001 - something under this child cannot be read
                report["failed"] += 1
                report["error"] = report["error"] or _code(error)
                report["where"] = " > ".join(labels[-3:])
                if ckey:
                    _split[ckey] = time.time() + SPLIT_SECONDS
        if task.depth + 1 > PART_DEPTH:
            kid[1] = "unread"
            report["unread"].append((" > ".join(labels[-3:]), keys, "failed"))
            continue
        kid[1] = "later"
        kid[2] = _Task(child, child.el, sub, task.slot, task.depth + 1, keys, labels)
        queue.append(kid[2])


def _learn(task: _Task, now: float) -> None:
    """After the walk: what each split container held, for leaving the
    member list unread later (see _skip) and for telling whether what was
    not read could have held anything the relay reads."""
    key = task.keys[-1]
    rec = None
    if key:
        rec = _recs.get(key)
        if rec is None:
            rec = _recs[key] = _Rec(_label(task.node), task.node.aid if task.node is not None else "")
        rec.looks += 1
    if not task.listed:
        return
    complete, needed, size = not task.lost, False, 0
    clean: dict[str, int] = {}
    nameless = 0
    failed: list[Node] = []
    unseen = 0
    kinds: dict[str, int] = {}
    for child, state, sub_task, sub in task.kids:
        kinds[child.kind] = kinds.get(child.kind, 0) + 1
        ckey = child.key()
        mine = _relay_reads(child)
        ok = covered = under = False
        count = 1
        if state == "read":
            ok = covered = True
            under = any(_relay_reads(n) for n in sub)
            count = 1 + len(sub)
        elif state == "later":
            _learn(sub_task, now)
            ok, covered, under, count = sub_task.complete, sub_task.covered, sub_task.needed, 1 + sub_task.size
        elif state == "ignored":
            ok = covered = True
        needed = needed or mine or under
        complete = complete and ok
        size += count
        if mine or under:
            continue
        if covered:
            if ckey:
                clean[ckey] = count
            else:
                nameless += count
            continue
        budget = state == "budget" or (state == "later" and sub_task.why == "budget")
        if budget and rec is not None and ckey and ckey in rec.kids and now - rec.kids[ckey][1] < KID_SECONDS:
            clean[ckey] = -1  # read clean on an earlier walk; not reached on this one
        elif budget:
            unseen += 1
        else:
            failed.append(child)
    task.complete, task.needed, task.size = complete, needed, size
    if failed or task.lost:
        # In a long list of the same items, one whose subtree cannot be read
        # - or that cannot be read itself - is taken for one more of them.
        most = max(kinds.values()) if kinds else 0
        same = all(kinds.get(c.kind, 0) == most for c in failed) and most >= len(task.kids) * 0.99
        if not (len(task.kids) >= 100 and same and len(failed) + task.lost <= max(1, len(task.kids) // 100)):
            unseen += len(failed) + task.lost
    task.covered = not unseen and not needed
    if rec is None:
        return
    if needed:
        rec.needed_at, rec.proved, rec.clean, rec.kids = now, False, 0, {}
        _skip.pop(key, None)
        return
    kids: dict[str, tuple[int, float]] = {}
    for ckey, count in clean.items():
        kids[ckey] = rec.kids[ckey] if count < 0 else (count, now)
    rec.kids = kids
    if not task.covered:
        return
    rec.clean += 1
    rec.size = sum(count for count, _ in kids.values()) + nameless + len(failed)
    rec.items = len(task.kids)
    # The long list itself (its own children, 99 in 100 of one kind): a
    # container around it is "clean" only because the list is, and Paltalk
    # may put the room's notice beside the list in it.
    rec.listy = rec.items >= SKIP_ITEMS and max(kinds.values(), default=0) >= rec.items * 0.99
    if rec.clean >= SKIP_CLEAN:
        rec.proved = True
    if (task.node is not None and rec.proved and rec.listy and rec.looks >= SKIP_AFTER and rec.size >= SKIP_MIN
            and now - rec.needed_at > NEEDED_HOLD):
        _skip[key] = now + SKIP_SECONDS
        # The next read of it, when this lapses, must see every child afresh.
        rec.clean, rec.kids = SKIP_CLEAN - 1, {}
        if not rec.told:
            rec.told = True
            log(f"walk in parts: {rec.label} had to be read in parts {rec.looks} times and has held nothing the relay "
                f"reads ({rec.size} controls in {rec.items} items): not read on walks in parts from now on "
                f"(looked at again every {SKIP_SECONDS:.0f} s)")


def walk_parts(root, report: dict, deadline: float) -> list[Node]:  # noqa: ANN001
    """Every control under `root` in the whole walk's order, read a child's
    subtree at a time, breadth first: what fails is split after everything
    beside it has been read, so the deepest and largest part (the member
    list) comes last and the budget runs out there, not before the room.
    What was not read is in report["unread"]. Raises only when the window's
    own children cannot be listed."""
    from collections import deque
    out: list = []
    top = _Task(None, root, out, None, 0, (ROOT,), ("the window",))
    queue = deque([top])
    while queue:
        _expand(queue.popleft(), queue, report, deadline)
    now = time.time()
    for table in (_split, _skip):
        for key in [k for k, until in table.items() if until <= now]:
            del table[key]
    try:
        _learn(top, now)
    except Exception as error:  # noqa: BLE001 - the learning must never cost the walk
        log(f"walk in parts: could not note what was read ({error!r})"[:160])
    if len(_recs) > 400:
        for key in sorted(_recs, key=lambda k: max((at for _, at in _recs[k].kids.values()), default=0.0))[:200]:
            if key not in _skip:
                del _recs[key]
    return _flat(out, [])


def _harmless(keys: tuple, now: float) -> bool:
    """What was not read lies under a container that has only ever held
    controls the relay does not read."""
    for key in keys:
        rec = _recs.get(key)
        if rec is not None and rec.proved and now - rec.needed_at > NEEDED_HOLD:
            return True
    return False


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
        self.parts = False     # read in parts: what is not in it is not thereby absent
        self.skipped = 0       # parts of the window that could not be read
        self.unread: set[str] = set()  # those parts: the container's type and automation id
        self.ignored: list[str] = []   # containers left unread on purpose (never the relay's)
        self.blind = False     # something unread may hold what the relay reads (the chat, the room)

    @property
    def partial(self) -> bool:
        return self.skipped > 0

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


def _unsure(view) -> bool:  # noqa: ANN001
    """The view cannot show that something is NOT in Paltalk's window."""
    return bool(getattr(view, "parts", False) or getattr(view, "skipped", 0) or getattr(view, "ignored", None))


looked = (0.0, 0)  # the last full walk: (seconds, controls), for the health line


def _walk_log(line: str) -> None:
    """Walk trouble, at most one line in LOG_EVERY seconds."""
    global _log_at, _log_held
    now = time.time()
    if now - _log_at < LOG_EVERY:
        _log_held += 1
        return
    log(line + (f" [{_log_held} more like this not logged]" if _log_held else ""))
    _log_at, _log_held = now, 0


def _count(name: str, amount: float = 1) -> None:
    _stats[name] = _stats.get(name, 0) + amount


def _summary(now: float) -> None:
    """Every SUMMARY_EVERY seconds with any walk trouble in them, one line."""
    global _summary_at
    if not _summary_at:
        _summary_at = now
    if now - _summary_at < SUMMARY_EVERY:
        return
    stats = dict(_stats)
    _stats.clear()
    _summary_at = now
    if not (stats.get("failed") or stats.get("parts") or stats.get("slow") or stats.get("none")):
        return
    codes = ", ".join(f"{k[5:]} x{int(v)}" for k, v in sorted(stats.items()) if k.startswith("code "))
    wheres = sorted(((v, k[6:]) for k, v in stats.items() if k.startswith("where ")), reverse=True)[:3]
    parts = int(stats.get("parts", 0))
    slow = int(stats.get("slow", 0))
    log(f"walks in the last {SUMMARY_EVERY / 60:.0f} min: whole {int(stats.get('whole', 0))}, whole failed "
        f"{int(stats.get('failed', 0))} ({codes or '-'}; {stats.get('failed s', 0.0):.0f} s), in parts {parts} "
        f"(partial {int(stats.get('partial', 0))}, {stats.get('parts s', 0.0) / max(1, parts):.1f} s and "
        f"{stats.get('calls', 0) / max(1, parts):.0f} calls each, longest {stats.get('parts max', 0.0):.1f} s, "
        f"unread {int(stats.get('unread', 0))}, gone {int(stats.get('gone', 0))}), slow {slow} "
        f"({stats.get('slow s', 0.0) / max(1, slow):.1f} s each), no view {int(stats.get('none', 0))}"
        + (f"; failing at: {'; '.join(f'{where} x{int(n)}' for n, where in wheres)}" if wheres else ""))


# The quick walk was proven on other windows, never on Paltalk's own before
# it went live. So the relay proves it as it runs: CHECK_FIRST walks at the
# start and then every CHECK_EVERY-th are read the old way too, and the two
# must name the same controls.
#
# 14 November: three "DISAGREE" verdicts all came from the room's tab opening
# or closing between the two reads. So a verdict needs the window to have
# held still: the quick walk before the old one and a second quick walk after
# it. The old walk agreeing with either is agreement; a disagreement counts
# only when the two quick walks agree with each other. And a check is made
# only when the relay has read "in the room" steadily for CHECK_STEADY
# seconds with no join tried in that time. Two disagreements in a row mean
# the quick walk is wrong for this Paltalk: the old walk only, for
# SLOW_ONLY_SECONDS (not until a restart).
#
# The walk in parts is proven against the whole walk instead, which costs
# nothing: a walk in parts made within PARTS_CHECK_AGE seconds of a whole
# walk must name the same controls. Differing twice in a row switches only
# the walk in parts off, for SLOW_ONLY_SECONDS (a failed whole walk then
# goes to the old walk, as before 14 November) - never "the old walk only" -
# and the whole walk is tried again at the next look.
#
# 15 November review: up to 30 s lie between the two walks, and the members
# coming into the room at a Zikr's start (30 of them are 150 controls, over
# the 115 allowed) read as a difference. The items of the long lists the
# walks in parts have learned (the member list: never anything the relay
# reads) are therefore left out of the comparison - the rest of the window
# must still match - and two differences are "in a row" only within
# PARTS_RECENT seconds of each other (one at a Zikr's start no longer pairs
# with the members leaving at its close).
CHECK_FIRST, CHECK_EVERY = 1, 150
CHECK_GAP = 300.0     # between two checks
CHECK_RETRY = 60.0    # after a disagreement, before the check that confirms it
CHECK_STEADY = 120.0
PARTS_CHECK_AGE = 30.0
PARTS_RECENT = 600.0  # a difference counts toward "twice in a row" only this long after the one before
_looks = 0
_checks = 0
_recheck = False
_checked_at = 0.0
_disagreed = 0
_parts_checks = 0
_parts_disagreed = 0
_parts_disagreed_at = 0.0
_slow_only = False
_slow_until = 0.0


def _slow_only_now(now: float) -> bool:
    global _slow_only, _disagreed
    if _slow_only and _slow_until and now >= _slow_until:
        _slow_only, _disagreed = False, 0
        log(f"walk check: {SLOW_ONLY_SECONDS / 60:.0f} min on the old walk: trying the quick walk again")
    return _slow_only


def _old_walk(window) -> list:  # noqa: ANN001
    try:
        return window.descendants(cache_enable=True)
    except TypeError:
        return window.descendants()


def _steady(now: float) -> bool:
    """In the room for a while, and no join tried: its tab is not opening or closing."""
    return bool(_in_since) and now - _in_since >= CHECK_STEADY and now - _join_try_at >= CHECK_STEADY


def _apart(a, b) -> int:  # noqa: ANN001 - two Counters
    return sum(((a - b) + (b - a)).values())


def _cross_check(view: View, quick_seconds: float) -> None:
    """A whole quick walk against the old walk (see above)."""
    global _looks, _checks, _recheck, _checked_at, _disagreed, _slow_only, _slow_until
    from collections import Counter
    _looks += 1
    if not (_checks < CHECK_FIRST or _looks >= CHECK_EVERY or _recheck):
        return
    now = time.time()
    if now - _checked_at < (CHECK_RETRY if _recheck else CHECK_GAP) or not _steady(now):
        return
    _checked_at = now

    def done() -> None:
        global _looks, _checks, _recheck
        _looks, _recheck = 0, False
        _checks += 1

    def no_verdict(why: str) -> None:
        # Not tried again in five minutes: each try is an old walk, 10 s and
        # more in a full room. The next check comes in its turn. An earlier
        # disagreement is not left standing: "twice in a row" is a
        # disagreement and the check that confirms it a minute later, not
        # one more disagreement hours on.
        global _disagreed
        log(f"walk check: no verdict ({why})")
        _disagreed = 0
        done()

    try:
        old = _old_walk(view.window)
        slow = Counter((_aid(e), _kind(e)) for e in old)
    except Exception as error:  # noqa: BLE001 - the window changed under the old walk
        no_verdict(f"the old walk failed: {_code(error)}")
        return
    old_seconds = time.time() - now
    if not old:
        no_verdict("the old walk read nothing")
        return
    try:
        after = Counter((n.aid, n.kind) for n in walk(view.window.element_info.element))
    except Exception as error:  # noqa: BLE001
        no_verdict(f"the window could not be read again after the old walk: {_code(error)}")
        return
    before = Counter((_aid(e), _kind(e)) for e in view.elements)
    allowed = max(12, len(old) // 20)
    first, second, moved = _apart(slow, before), _apart(slow, after), _apart(before, after)
    if min(first, second) <= allowed:
        done()
        _disagreed = 0
        log(f"walk check: the quick walk agrees with the old one ({len(view.elements)} controls, {min(first, second)} apart; "
            f"quick {quick_seconds:.1f} s, old {old_seconds:.1f} s)")
        return
    if moved > max(6, allowed // 2):
        no_verdict(f"the window changed during the check: {moved} controls between the two quick walks")
        return
    log(f"walk check: the walks DISAGREE (quick {len(view.elements)}, old {len(old)}, {first} and {second} apart; "
        f"the window held still: {moved} between the two quick walks)")
    _disagreed += 1
    if _disagreed >= 2:
        done()
        _slow_only, _slow_until = True, time.time() + SLOW_ONLY_SECONDS
        log(f"walk check: twice in a row: reading Paltalk the old way for {SLOW_ONLY_SECONDS / 60:.0f} min")
    else:
        _recheck = True  # the next check, a minute on, confirms or clears it


def _parts_check(view: View, now: float) -> None:
    """A walk in parts with nothing unread against the whole walk of a moment
    before: no call into Paltalk. The items of the long lists the walks in
    parts have learned (rec.listy: the member list, whose items come and go
    as people do) are left out on both sides; everything else must match."""
    global _parts_checks, _parts_disagreed, _parts_off_until, _parts_disagreed_at
    from collections import Counter
    if now - _last_whole_at > PARTS_CHECK_AGE or not _last_aids or not _steady(now):
        return
    lists = tuple(rec.aid + "." for rec in _recs.values() if rec.listy and rec.aid)
    whole = Counter(aid for aid in _last_aids if not aid.startswith(lists))
    parts = Counter(aid for aid in (_aid(n) for n in view.elements) if not aid.startswith(lists))
    apart = _apart(whole, parts)
    size, mine = sum(whole.values()), sum(parts.values())
    besides = " outside the member list" if lists else ""
    _parts_checks += 1
    if apart <= max(12, size // 20):
        if _parts_disagreed or _parts_checks == 1:
            log(f"walk check: the walk in parts names the same controls as the whole walk {now - _last_whole_at:.0f} s before "
                f"({mine} controls{besides}, {apart} apart)")
        _parts_disagreed = 0
        return
    if _parts_disagreed and now - _parts_disagreed_at > PARTS_RECENT:
        _parts_disagreed = 0  # the difference before was too long ago to make this one "twice in a row"
    _parts_disagreed += 1
    _parts_disagreed_at = now
    log(f"walk check: the walk in parts DIFFERS from the whole walk {now - _last_whole_at:.0f} s before "
        f"({mine} against {size} controls{besides}, {apart} apart)")
    if _parts_disagreed >= 2:
        _parts_disagreed = 0
        _parts_off_until = now + SLOW_ONLY_SECONDS
        # The look that read in parts has just put the whole walk off for
        # SPLIT_SECONDS: with no walk in parts it is what reads the window
        # now (with the old walk), so it is tried again at the next look.
        _split.pop(ROOT, None)
        log(f"walk check: twice in a row: no walk in parts for {SLOW_ONLY_SECONDS / 60:.0f} min "
            "(a failed quick walk goes to the old walk)")


def _plain(old: list) -> list:
    """The old walk's controls as plain Nodes, each property fetched from
    Paltalk once. pywinauto asks Paltalk for a control's automation id again
    on every read, so a view of its wrappers made each later scan of the
    round 2,400 trips into Paltalk (25-35 s a round on 14 November) and left
    garbage only a long collection frees. The place and identity are fetched
    only for chat messages - the one kind the relay sorts and remembers."""
    nodes = []
    for wrapper in old:
        try:
            info = wrapper.element_info
            aid = info.automation_id or ""
            rect, rid, cls = (0, 0, 0, 0), (), ""
            if "ui::chatlog::" in aid:
                box = info.rectangle
                rect = (box.left, box.top, box.right, box.bottom)
                rid = tuple(info.runtime_id or ())
                cls = info.class_name or ""
            nodes.append(Node.plain(info.element, aid, info.name or "", info.control_type or "", cls, rect, rid))
        except Exception:  # noqa: BLE001 - this one stays as it was read
            nodes.append(wrapper)
    return nodes


def _reads_room(view: View) -> bool:
    """The view shows the room (or Paltalk's own word that it is closed or
    reconnecting), by what room_status was last asked for."""
    try:
        status, detail = _room_status(view, _markers or [], _room, False)
    except Exception:  # noqa: BLE001
        return False
    return status in ("in", "closed") or detail.startswith("Paltalk is reconnecting")


def _quick(view: View, root, started: float) -> str:  # noqa: ANN001
    """Fills `view` by the whole walk, else in parts. Returns "" when the
    view can be used as it is, else why the old walk should read the window
    (the view may then hold what the walk in parts did read)."""
    global _last_aids, _last_whole_at
    now = time.time()
    why = ""
    if _split.get(ROOT, 0.0) <= now:
        try:
            nodes = walk(root)
            if not nodes:
                raise RuntimeError("the quick walk read nothing")
        except Exception as error:  # noqa: BLE001 - one control could not be read: no second try of the whole
            nodes = None
            took = time.time() - now
            why = f"the quick walk failed ({_code(error)}, {took:.1f} s)"
            _count("failed")
            _count("failed s", took)
            _count(f"code {_code(error)}")
        if nodes is not None:
            view.elements, view.raw, view.ok = nodes, True, True
            _last_aids, _last_whole_at = [n.aid for n in nodes], time.time()
            walks["whole"] += 1
            _count("whole")
            try:
                _cross_check(view, time.time() - started)
            except Exception as error:  # noqa: BLE001 - a check must never cost the read
                log(f"walk check failed ({error!r})"[:160])
            return ""
    if time.time() < _parts_off_until:
        return why or "no walk in parts"
    report = new_report()
    began = time.time()
    try:
        nodes = walk_parts(root, report, began + PARTS_BUDGET)
    except Exception as error:  # noqa: BLE001 - the window's own children cannot be listed
        _split.pop(ROOT, None)
        return f"{why + '; ' if why else ''}the window could not be read in parts ({_code(error)})"
    took = time.time() - began
    now = time.time()
    view.elements, view.raw, view.ok, view.parts = nodes, True, True, True
    view.skipped = len(report["unread"])
    view.unread = {where for where, _, _ in report["unread"]}
    view.ignored = list(report["ignored"])
    view.blind = any(not _harmless(keys, now) for _, keys, _ in report["unread"])
    shows = _reads_room(view)
    _count("parts s", took)
    _count("calls", report["calls"])
    _count("unread", view.skipped)
    _count("gone", report["gone"])
    _stats["parts max"] = max(_stats.get("parts max", 0.0), took)
    if report["where"]:
        _count(f"where {report['where']}")
    line = (f"{why or 'the window is read in parts'}; in parts: {len(nodes)} controls in {took:.1f} s, "
            f"{report['calls']} calls, {view.skipped} unread, {report['gone']} gone"
            + (" (out of time)" if report["budget"] else "")
            + (f", {len(view.ignored)} left unread on purpose" if view.ignored else "")
            + (f"; failed at {report['where']}" if report["where"] else ""))
    if shows and not view.blind:
        if why or view.skipped:
            _walk_log(line)
        if _split.get(ROOT, 0.0) <= now:
            # The whole walk is not tried again for a while: in the full room
            # it failed two times in three, at five seconds a time.
            _split[ROOT] = now + SPLIT_SECONDS
        if not view.skipped and not view.ignored:
            try:
                _parts_check(view, now)
            except Exception as error:  # noqa: BLE001
                log(f"walk check failed ({error!r})"[:160])
        return ""
    if not shows:
        _split.pop(ROOT, None)
    elif why:
        # The room is shown but something the relay reads may be unread (a
        # control that cannot be read in the chat or the room): the whole
        # walk has just failed on it and would on every look, five seconds a
        # time. It is tried again in a minute; the old walk reads the window
        # meanwhile, as below.
        _split[ROOT] = now + BLIND_SPLIT
    if view.ignored and not shows:
        # The room is not in what was read: read everything again.
        _skip.clear()
    return line + ("; the room is not shown in it" if not shows else "; the chat may be in what was not read")


# MARK: - The switch back to the old walk (15 November)
#
# The walk in parts has never run against Paltalk itself. If it misbehaves on
# the server, the walk can go back to the one that ran on 13 and 14 November
# (git a925138) without a restart: put a file named walk-old.flag in this
# folder (relay/, beside relay_agent.py), or start the relay with
# PALTALK_WALK=old in its environment. It is looked at on every look; delete
# the file and the next look is the new walk again. While it is on, look()
# is that day's look() exactly: the whole quick walk tried three times, 0.2 s
# apart, else pywinauto's walk (its wrappers, no copy, no 30 s limit), with
# that day's walk check (the first three quick walks, then every 150th, and
# two disagreements in a row: the old walk only until a restart). Nothing is
# read in parts and nothing is left unread, so the readers below take its
# views as complete, as they did then.
#
# The switch no longer stops the speaker probe at the join (unmute_room,
# below; it did until 16 November); unmute-off.flag in the same folder (or
# PALTALK_UNMUTE=off) stops it. Either flag may also be named
# with ".txt" after it (as Explorer saves a new text file with the file
# extensions hidden), and PALTALK_WALK / PALTALK_UNMUTE in relay.env are
# put into the relay's environment at its start (relay_agent.export_switches).
# The relay names both flags' full paths in its log at start-up.
WALK_FLAG = Path(__file__).resolve().parent / "walk-old.flag"
UNMUTE_FLAG = Path(__file__).resolve().parent / "unmute-off.flag"
HEAD_CHECK_FIRST, HEAD_CHECK_EVERY = 3, 150   # the walk check as on 14 November
_head_looks = 0
_head_disagreed = 0
_head_slow_only = False
_head_slow_until = 0.0   # "the old way" ends then, and the quick walk is tried again
_head_due = False        # a check that fell on a window whose tabs were changing: made at the next steady look
HEAD_STEADY = 600.0      # ... which is this long into the room: the check is an old walk more (10-30 s in a full
                         # room), kept out of the minutes the Tahajjud's opening is recited in
_switch_said = ""   # the switch as the log last named it ("" off)


def _flag(path) -> str:  # noqa: ANN001 - a Path
    """The flag file's name when it is there, also as "<name>.txt"; else ""."""
    for one in (path, path.with_name(path.name + ".txt")):
        if one.exists():
            return one.name
    return ""


def walk_switch() -> str:
    """What asks for the old walk ("PALTALK_WALK=old", "walk-old.flag" or
    "walk-old.flag.txt"), or "" for the walk in parts. A switch that cannot
    be read is off."""
    try:
        if os.environ.get("PALTALK_WALK", "").strip().lower() == "old":
            return "PALTALK_WALK=old"
        return _flag(WALK_FLAG)
    except Exception:  # noqa: BLE001
        pass
    return ""


def unmute_switch() -> str:
    """What stops the speaker probe at the join ("PALTALK_UNMUTE=off" or
    "unmute-off.flag[.txt]"), or "" while it runs. A switch that cannot be
    read is off. The switch to the old walk no longer stops it (16 November
    Tahajjud: walk-old.flag, put on for the walk's sound gaps, also kept the
    speaker muted for the first 2 minutes of the room - its whole opening)."""
    try:
        if os.environ.get("PALTALK_UNMUTE", "").strip().lower() in ("off", "0", "no"):
            return "PALTALK_UNMUTE=off"
        own = _flag(UNMUTE_FLAG)
        if own:
            return own
    except Exception:  # noqa: BLE001
        pass
    return ""


def switches() -> str:
    """The relay's start-up line: where each switch is looked for, and what it is now."""
    return (f"the walk as on 14 November: {WALK_FLAG} (or {WALK_FLAG.name}.txt, or PALTALK_WALK=old) - "
            f"{walk_switch() or 'off'}; no speaker probe at the join: {UNMUTE_FLAG} (or {UNMUTE_FLAG.name}.txt, "
            f"or PALTALK_UNMUTE=off) - {unmute_switch() or 'off'}")


def _head_cross_check(view: View, quick_seconds: float) -> None:
    """The walk check as on 14 November (git a925138), with its own counts."""
    global _head_looks, _head_disagreed, _head_slow_only, _head_slow_until, _head_due
    _head_looks += 1
    if _head_looks > HEAD_CHECK_FIRST and _head_looks % HEAD_CHECK_EVERY and not _head_due:
        return
    now = time.time()
    if not (_steady(now) and now - _in_since >= HEAD_STEADY):
        # The two walks are seconds apart: while the room's tab opens and
        # closes (a join try every few seconds with the room closed) they
        # differ by that tab's controls, which says nothing of the quick walk.
        # 17 November 18:15: 22-24 of 349 controls apart at two join tries in
        # a row, and every read of the next 17 days was the old walk - 11.7 s
        # for a window the quick walk read in 1.3 s, 10-30 s in a full room.
        # Checked only in the room (HEAD_STEADY s into it), with no join tried for CHECK_STEADY s.
        _head_due = True
        return
    _head_due = False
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
        _head_disagreed = 0
        log(f"walk check: the quick walk agrees with the old one ({len(view.elements)} controls, {apart} apart; "
            f"quick {quick_seconds:.1f} s, old {time.time() - started:.1f} s)")
        return
    _head_disagreed += 1
    log(f"walk check: the walks DISAGREE ({len(view.elements)} quick, {len(old)} old, {apart} apart)")
    if _head_disagreed >= 2:
        _head_slow_only, _head_slow_until = True, time.time() + SLOW_ONLY_SECONDS
        log(f"walk check: twice in a row: reading Paltalk the old way for {SLOW_ONLY_SECONDS / 60:.0f} min")
    else:
        _head_looks = 0  # check the next walk as well


def _look_head() -> View:
    """look() as on 14 November (git a925138); only the walks counters added
    (and, 4 December, an end to "the old way" after a walk check)."""
    global looked, _head_slow_only, _head_disagreed
    view = View()
    started = time.time()
    try:
        view.window = main_window()
    except Exception as error:  # noqa: BLE001
        view.error = f"window: {error!r}"[:120]
        walks["none"] += 1
        return view
    if view.window is None:
        view.error = "no Paltalk window"
        walks["none"] += 1
        return view
    try:
        if _head_slow_only and time.time() >= _head_slow_until:
            _head_slow_only, _head_disagreed = False, 0
            log(f"walk check: {SLOW_ONLY_SECONDS / 60:.0f} min on the old walk: trying the quick walk again")
        if _head_slow_only:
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
        _head_cross_check(view, time.time() - started)
    except Exception as raw_error:  # noqa: BLE001 - COM error or a window gone stale: the old walk
        try:
            try:
                view.elements = view.window.descendants(cache_enable=True)
            except TypeError:
                view.elements = view.window.descendants()
            view.ok, view.raw = True, False
            if not _head_slow_only:
                log(f"the quick walk failed ({str(raw_error)[:80]}); read the slow way")
        except Exception as error:  # noqa: BLE001 - the UI changed under the walk
            view.error = f"walk: {error!r}"[:120]
    walks["none" if not view.ok else "whole" if view.raw else "slow"] += 1
    view.seconds = time.time() - started
    looked = (view.seconds, len(view.elements))
    return view


def look() -> View:
    """One read of Paltalk's main window: the quick walk whole, else in
    parts, else (rate-limited) the old walk. With the switch on (see
    walk_switch), the walk as on 14 November instead."""
    global looked, _slow_at, _switch_said
    switch = walk_switch()
    if switch != _switch_said:
        _switch_said = switch
        if switch:
            log(f"{switch}: reading Paltalk the old way, as on 14 November (the whole quick walk tried three "
                f"times, then pywinauto's walk); nothing is read in parts")
        else:
            log("the switch to the old walk is off: one whole quick walk, then the walk in parts")
    if switch:
        return _look_head()
    view = View()
    started = time.time()
    try:
        view.window = main_window()
    except Exception as error:  # noqa: BLE001
        view.error = f"window: {error!r}"[:120]
        walks["none"] += 1
        return view
    if view.window is None:
        view.error = "no Paltalk window"
        walks["none"] += 1
        return view
    slow_only = _slow_only_now(started)
    why = "the two walks disagreed earlier"
    if not slow_only:
        try:
            why = _quick(view, view.window.element_info.element, started)
        except Exception as error:  # noqa: BLE001 - anything at all: the old walk, as before
            view.elements, view.ok, view.raw, view.parts = [], False, False, False
            view.skipped, view.unread, view.ignored, view.blind = 0, set(), [], False
            why = f"the quick walk failed ({error!r})"[:160]
    if why:
        now = time.time()
        if not slow_only and now - _slow_at < SLOW_EVERY:
            # The old walk costs 10-30 s in a full room: not twice in
            # SLOW_EVERY seconds. Until then this read says only what it
            # positively shows; room_status reads the rest as "unknown",
            # which changes nothing.
            _walk_log(f"{why}; the old walk ran {now - _slow_at:.0f} s ago: this read is "
                      f"{'partial' if view.ok else 'unknown'}")
            if not view.ok:
                view.error = f"walk: {why}"[:120]
        else:
            _slow_at = now
            try:
                old = _old_walk(view.window)
                walked = time.time() - now
                if not old:
                    # pywinauto swallows a COM error in its walk and returns
                    # nothing: that is a failed read, never an empty window.
                    raise RuntimeError("the old walk read nothing")
                try:
                    old = _plain(old)
                except Exception:  # noqa: BLE001 - as read, then
                    pass
                view.elements, view.ok, view.raw, view.parts = old, True, False, False
                view.skipped, view.unread, view.ignored, view.blind = 0, set(), [], False
                view.error = ""
                _count("slow s", time.time() - now)
                if not slow_only:
                    _walk_log(f"{why}; read the slow way ({len(old)} controls, walk {walked:.1f} s, "
                              f"copied in {time.time() - now - walked:.1f} s)")
            except Exception as error:  # noqa: BLE001 - the UI changed under the walk
                if not view.ok:
                    view.error = f"walk: {error!r}"[:120]
                _walk_log(f"{why}; and the old walk failed ({error!r})"[:200])
    kind = "none" if not view.ok else "parts" if view.parts else "whole" if view.raw else "slow"
    if kind != "whole":  # the whole walk is counted where it is made
        walks[kind] += 1
        _count(kind)
    if view.ok and view.parts and view.skipped:
        walks["partial"] += 1
        _count("partial")
    view.seconds = time.time() - started
    looked = (view.seconds, len(view.elements))
    try:
        _summary(time.time())
    except Exception:  # noqa: BLE001
        pass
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


UNSURE = "part of Paltalk's window was not read"
RECONNECTING = "Paltalk is reconnecting to its servers"   # the dialog itself read (a held reading says more after it)
BOUNCED = "Paltalk says the relay's account was bounced from the room (only a room admin can lift it)"
# What the room was last read to be, and when: "closed" from any view (Paltalk's
# notice was read, and shown), "in" or "out" only from a complete one (whole
# or old walk) - a view read in parts cannot show that the notice is gone.
_complete_status: tuple = ("", 0.0)
# When Paltalk's Reconnecting dialog was last read (on any view); 0.0 once a
# view that would show it (read, and not blind) did not.
_reconnect_at = 0.0


def room_status(view: View, markers: list[str], room: str = "") -> tuple[str, str]:
    """("in", text) in the room; ("closed", why) when Paltalk says the room is
    not open; ("out", why) when no room is open at all; ("unknown", why) when
    the window could not be read - which says nothing about the room.

    A view read in parts, or with anything unread (view.parts, view.skipped,
    view.ignored), can show the room but not its absence: on it "no room
    open", "another room is open" (no tab is closed) and "the room's tab is
    open but not shown" (which brings a join) are all "unknown". And a view
    that may be missing what the relay reads (view.blind) does not read "in"
    for CLOSED_HOLD seconds after a read of "closed" (Paltalk's notice, read
    on any view), unless a complete view has read "in" or "out" since.

    Only "closed" holds: the notice lies over a room panel that is still
    there, so a view missing the notice still shows the room. After "out" the
    panel, its chatter count and its topic were not there; a view that shows
    them is a join, which must not wait. And only a blind view is held: a
    view read in parts with nothing the relay reads unread would show the
    notice, and holding it too would hold up a join into a full room (whose
    whole walk fails) for the whole CLOSED_HOLD; a blind view brings the old
    walk instead, at most SLOW_EVERY seconds on.

    Paltalk's Reconnecting dialog holds the same way (15 November review):
    for CLOSED_HOLD seconds after it was read (on any view), a view that
    could not show it gone - blind, or no view at all - reads ("unknown",
    "Paltalk is reconnecting to its servers (read N s ago; ...)") instead of
    "in" or another "unknown", so the relay's RECONNECT_RESTART timer runs
    on between the reads of the dialog (on 6 November it lasted an hour). A
    view read without a blind spot that does not show the dialog ends it."""
    global _markers, _room, _in_since, _complete_status, _reconnect_at
    _markers, _room = [m.lower() for m in markers if m], room
    status, detail = _room_status(view, markers, room, True)
    try:
        now = time.time()
        if status == "closed" or (not _unsure(view) and status in ("in", "out")):
            _complete_status = (status, now)
        elif (status == "in" and getattr(view, "blind", False) and _complete_status[0] == "closed"
              and 0 <= now - _complete_status[1] < CLOSED_HOLD):
            # Paltalk's "the room is not open" was read a moment ago and may
            # sit in what this view did not read: the room showing in the
            # rest is not news of it. "unknown" changes nothing; "in" here
            # would undo the closing between every two reads of the notice,
            # and the close dua could never be confirmed.
            status, detail = "unknown", f"{UNSURE}: Paltalk said the room is not open {now - _complete_status[1]:.0f} s ago"
        # The dialog is among what the relay reads (READS): a view with no
        # blind spot would show it.
        sees = bool(getattr(view, "ok", False) and getattr(view, "elements", None)) and not getattr(view, "blind", False)
        if detail == RECONNECTING:
            _reconnect_at = now
        elif sees:
            _reconnect_at = 0.0
        elif status in ("in", "unknown") and _reconnect_at and 0 <= now - _reconnect_at < CLOSED_HOLD:
            # Read only by the old walk (its place cannot be read with the
            # others, so every quick walk fails), the dialog is out of sight
            # of the blind walks in parts between: "in" there would end the
            # relay's count of it at every such look, and Paltalk stuck
            # reconnecting would never be started over.
            status, detail = "unknown", f"{RECONNECTING} (read {now - _reconnect_at:.0f} s ago; this read cannot show it gone)"
    except Exception:  # noqa: BLE001 - as read, then
        pass
    if status != "in":
        _in_since = 0.0
    elif not _in_since:
        _in_since = time.time()
    return status, detail


def _room_status(view: View, markers: list[str], room: str, act: bool) -> tuple[str, str]:
    """room_status itself; with `act` off it presses nothing (look() asks
    whether a view read in parts shows the room)."""
    if not view.ok:
        return "unknown", view.error or "window not read"
    if not view.elements:
        # Paltalk's window always has controls: nothing read is a failed read.
        return "unknown", "nothing was read of Paltalk's window"
    unsure = _unsure(view)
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
            return "unknown", RECONNECTING
    # 10 December, 18:55 (New York): a room admin bounced the relay's account
    # for 24 hours. Paltalk lays its RoomBouncedOverlayWidget ("You have been
    # bounced from <room> ... [Close Room]") over the room's panel, which
    # stays there with its topic: read "in" for half an hour, the Zikr live
    # on every screen and silent. Not "out": that tries the link every few
    # seconds. Nothing is pressed here.
    bounced = view.first(suffix="RoomBouncedOverlayWidget")
    if bounced is not None:
        try:
            showing = bounced.is_visible()
        except Exception:  # noqa: BLE001 - there: taken as showing
            showing = True
        if showing:
            return "bounced", BOUNCED
    overlay = view.first(suffix="JoinRoomFailedMessageOverlayWidget")
    if overlay is not None:
        try:
            showing = overlay.is_visible()
        except Exception:  # noqa: BLE001
            showing = False
        if showing:
            try:
                button = next(iter(overlay.descendants(control_type="Button")), None) if act else None
                if button is not None:
                    button.invoke()
                    forget_blind()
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
            if unsure:
                # Our tab may be in what was not read: close nothing.
                return "unknown", f"{UNSURE}: the room's own tab is not in what was"
            for close in view.all(kind="Button") if act else ():
                other = closes_room(close)
                if other is not None and other != room:
                    try:
                        close.invoke()
                        log(f"closed another room's tab ({other})")
                    except Exception:  # noqa: BLE001
                        pass
            return "out", f"another room is open ({', '.join(names)[:80]}), not {room!r}"
    if panel is None:
        if unsure:
            # The room may be in what was not read: not "out", and not the
            # "tab is open but not shown" that brings a join.
            return "unknown", f"{UNSURE}: the room is not in what was"
        if tab is not None:
            # Joined, but another page (home, settings) is in front.
            return "unknown", "the room's tab is open but not shown"
        return "out", "no room open in Paltalk"
    chatters = room_chatters(view)
    if chatters is None and unsure:
        # The count that tells an open room from one Paltalk has only listed
        # (below) may be in what was not read: not "in" without it.
        return "unknown", f"{UNSURE}: the room's chatter count is not in what was"
    if chatters == 0:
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
    be told (no icon, or the screen is not being drawn).

    On a view read in parts (or with anything unread) and no icon in it, a
    last reading of "on" stands (for up to two minutes): the icon was not
    looked at, which is no news of the speaker - and "cannot be told" in a
    live Zikr's silence is what a rejoin is decided on. A last reading of
    "off" is never carried over: the relay may have switched the speaker on
    since (it confirms that through icon_on, not here), and a stale "off"
    would have it pressed again - muting the room."""
    global _speaker_last
    icon = speaker_icon(view)
    if icon is None and _unsure(view) and _speaker_last[0] is True and time.time() - _speaker_last[1] < 120:
        return True
    on = icon_on(icon)
    if icon is not None:
        _speaker_last = (on, time.time())
    return on


_speaker_last: tuple = (None, 0.0)


def forget_speaker() -> None:
    """The last speaker reading is forgotten: it belonged to a room tab that
    has gone (the relay left the room, Paltalk was restarted, or a new link
    is being opened). A carried-over "on" would keep a muted new tab from
    being looked at on a view without its icon (15 November review)."""
    global _speaker_last
    _speaker_last = (None, 0.0)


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
        _lit(icon)
        return True
    # A drawn icon has edges; a flat area means nothing is drawn there.
    if max(sum(p) for p in pixels) - min(sum(p) for p in pixels) < 60:
        return None
    return False


def screen_drawn() -> bool | None:
    """Whether this desktop is being drawn. A Remote Desktop window that is
    minimized (or a session with no display) draws nothing: no icon reads,
    and nothing says so but a failed grab (12 December: "screen grab
    failed" for as long as the owner's Remote Desktop window was minimized).
    None when it cannot be told."""
    try:
        from PIL import ImageGrab
        ImageGrab.grab(bbox=(0, 0, 4, 4))
        return True
    except OSError:
        return False
    except Exception:  # noqa: BLE001 - no Pillow, or a grab that failed some other way
        return None


_blind_tab: tuple = ()  # the room tab (its icon's or button's runtime id) whose speaker was pressed unseen (unmute_room)
_lit_tab: tuple = ()    # the room tab whose speaker was last seen on (its icon green), by its icon's runtime id


def _lit(icon) -> None:  # noqa: ANN001
    """A tab whose speaker was seen on: remembered, so that it is not pressed
    unseen later (the screen drawn at its join, not drawn at a later link to
    the same tab - one press there would mute it)."""
    global _lit_tab
    tab = tuple(getattr(icon, "rid", ()) or ())
    if tab:
        _lit_tab = tab


def forget_blind() -> None:
    """The tab pressed unseen, or seen on, has gone (the room left, its tab
    closed, Paltalk restarted): the next tab is a new one, muted again."""
    global _blind_tab, _lit_tab
    _blind_tab = _lit_tab = ()


def closes_room(button) -> str | None:  # noqa: ANN001 - a Node or wrapper
    """The room a close button under Active Rooms closes, else None. On
    Paltalk 2.21 the button is named "Room close" and its automation id ends
    "RoomItem_<room>_CloseButton" (16 November dump); it used to be read from
    the name alone, which never matched there."""
    for text in (_name(button), _aid(button).rsplit(".", 1)[-1]):
        if text.startswith("RoomItem_") and text.endswith("_CloseButton"):
            return text[len("RoomItem_"):-len("_CloseButton")]
    return None


def leave_room(view: View, room: str) -> bool:
    """Closes the room's tab under Active Rooms (its RoomItem close button)."""
    for button in view.all(kind="Button"):
        closes = closes_room(button)
        if closes is not None and (not room or closes == room):
            try:
                button.invoke()
                forget_blind()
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
    if view.ok and getattr(view, "skipped", 0) and view.elements:
        return True  # its panels may be in what was not read: not "signed out" on that
    return view.ok and any(any(key in _aid(e) for key in ("LeftPanelWidget", "ROOM_BROWSER_WIDGET", "RoomWidget"))
                           for e in view.elements)


def _read_message(item) -> tuple[str, str]:  # noqa: ANN001
    """(sender as shown, text) of one TextMessageWidget; the sender is blank
    on a message that continues the previous sender's."""
    sender = text = ""
    try:
        parts = item.descendants()
    except Exception:  # noqa: BLE001
        if type(item) is not Node:
            raise
        parts = None
    if not parts and type(item) is Node:
        # One control of the line cannot be read with its properties (or the
        # read came back empty): the line is opened as before 14 November,
        # by pywinauto, which names the controls and reads each on its own.
        try:
            parts = item.wrapper().descendants()
        except Exception:  # noqa: BLE001
            if parts is None:
                raise
    if not parts:
        # Nothing of the line could be read either way (a control that has
        # gone can read as empty with no error): a message always has its
        # sender's label and its text. Whose line it is, is not known - and
        # so neither are the unnamed lines after it (messages_in).
        raise LookupError("none of the chat line's controls could be read")
    for part in parts:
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
    if getattr(view, "scope", "") != "chat":
        _note_chat(items)  # the chat's own container is found from these (look_chat)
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
        except Exception:  # noqa: BLE001 - scrolled away while being read, or none of it could be read
            # Whose line this was is not known, so neither is whose the
            # unnamed lines after it are: they are left out of this read
            # (and so read again on the next), not given to the sender above.
            previous = ""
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


# MARK: - The chat on its own (4 December)
#
# The chat was read once a round, with the whole window: 56 s apart at the
# median in a full room and up to 237 s (24 November - 4 December), so a
# host's typed cue reached the platform one to four minutes late, two cues
# often in one read, and a line could scroll past between two reads. On the
# days the leader's microphone did not work (22, 25 and 27 November, 2
# December) the typed cues were all there was. look_chat() reads only the
# chat log - some hundred controls of the window's 1,500-3,000 - every few
# seconds, whatever the round is doing. Its container is found from the chat
# messages of the last whole read (messages_in notes them): the nearest
# ancestor that holds most of them, never the room's panel itself.
CHAT_LEVELS = 3          # how far up from a message its container is looked for
CHAT_MOST = 0.6          # of the last whole read's messages the container must hold
CHAT_MAX = 900           # controls: a "container" this large is the room's panel, not the chat
_chat_seed = None        # one chat message's element from the last whole read
_chat_count = 0          # how many messages that read showed
_chat_box = None         # the chat log's container, while it can be read
chat_fast = {"reads": 0, "misses": 0, "seconds": 0.0, "controls": 0}


def _note_chat(items: list) -> None:
    global _chat_seed, _chat_count
    for item in items:
        try:
            element = item.el if type(item) is Node else item.element_info.element
        except Exception:  # noqa: BLE001
            continue
        if element is not None:
            _chat_seed, _chat_count = element, len(items)
            return


def forget_chat() -> None:
    """A new join: the chat log is found again from its first whole read."""
    global _chat_seed, _chat_count, _chat_box
    _chat_seed, _chat_count, _chat_box = None, 0, None


def look_chat() -> View | None:
    """Only the chat log, as a view messages_in() reads; None when it cannot
    be read on its own now (no whole read has shown a message yet, or Paltalk
    rebuilt the chat: the next whole read finds it again)."""
    global _chat_box
    started = time.time()
    select = PARTS["chat"]
    try:
        nodes = None
        if _chat_box is not None:
            nodes = walk(_chat_box)
            if not any(select(n) for n in nodes):
                nodes, _chat_box = None, None
        if nodes is None:
            if _chat_seed is None:
                chat_fast["misses"] += 1
                return None
            climb = _uia_parts()[0].iuia.RawViewWalker
            element = _chat_seed
            need = max(1, int(CHAT_MOST * _chat_count))
            for _ in range(CHAT_LEVELS):
                element = climb.GetParentElement(element)
                if not element or (element.CurrentAutomationId or "").endswith("ui::rooms::RoomWidget"):
                    break
                inside = walk(element)
                if len(inside) > CHAT_MAX:
                    break
                if sum(1 for n in inside if select(n)) >= need:
                    nodes, _chat_box = inside, element
                    break
            if nodes is None:
                chat_fast["misses"] += 1
                return None
    except Exception:  # noqa: BLE001 - Paltalk rebuilt that part: found again from the next whole read
        _chat_box = None
        chat_fast["misses"] += 1
        return None
    view = View()
    view.elements, view.ok, view.raw, view.scope = nodes, True, True, "chat"
    view.seconds = time.time() - started
    chat_fast["reads"] += 1
    chat_fast["seconds"], chat_fast["controls"] = view.seconds, len(nodes)
    return view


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
        self.blind_logged = 0.0

    def new(self, view: View) -> list[tuple[str, str]]:
        now = time.time()
        if getattr(view, "blind", False):
            # Part of the window was not read and the chat may be in it. A
            # message missing from the middle would give the lines after it
            # to the wrong sender (Paltalk names only the first of a run), so
            # nothing is taken from this read: the lines are still on screen
            # for the next whole one.
            self.seconds = 0.0
            if now - self.blind_logged > 60:
                self.blind_logged = now
                log(f"[chat] not read this round: part of Paltalk's window was not read "
                    f"({', '.join(sorted(getattr(view, 'unread', ())))[:160]})")
            return []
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


# MARK: - The speaker at the join (15 November; rebuilt 16 November)
#
# Paltalk joins every room muted, and the relay switched the speaker on only
# once it had read the room "in" twice - a whole walk each - and looked at its
# icon: 44-99 s after the room's link on the Tahajjud joins of 10-14 November,
# while the opening is recited 58-154 s after the link. A muted Paltalk sends
# digital zero; no buffer brings that sound back. unmute_room() runs right
# after the link (and again every few seconds while the relay is joining:
# relay_agent._speaker_while_joining) and finds only what it needs, without a
# walk of the whole window, so a filling room whose walks fail cannot hold it
# up. It keeps a press only if the speaker is confirmed on, and otherwise
# presses again to leave it as it was: a guess is never left in place.
#
# 16 November: the probe had never pressed anything live. Every join logged
# "no close button": the room's close button is named "Room close" on the
# server - "RoomItem_<room>_CloseButton" is its automation id (the control
# dump of 16 November 22:15) - and Paltalk gives the item's texts no names,
# so the chatter count it also required was never read live either. The
# opening of that night's Tahajjud was recited into a muted Paltalk. Now:
#   - the room's Active Rooms item is found from its close button: a "Room
#     close" button whose automation id ends "RoomItem_<room>_CloseButton"
#     (also a button named that way, as before), then the item's own icon;
#   - Paltalk's "room is not open" notice in the room's panel (its
#     JoinRoomFailedMessageOverlayWidget, reached from the panel's "Toggle
#     Speaker" button, children only) means a closed room: nothing pressed;
#   - an icon that reads off is pressed, and the press is kept when the icon
#     turns green, or when the room is heard (heard(since): a muted Paltalk
#     sends digital zero, so sound after the press is the speaker on);
#   - a chatter count, when Paltalk shows one, still says "not open" at 0 and
#     still holds a count a press did not turn green at (`hold`); its absence
#     no longer stops the press. press=False only looks.
UNMUTE_EVERY = 0.5     # seconds between looks
UNMUTE_APPEAR = 8.0    # nothing of the room this long after the link: given up ("absent")
UNMUTE_SETTLE = 5.0    # the room's item there this long with nothing to press: not open ("not open")
UNMUTE_CONFIRM = 10.0  # seconds for the icon to turn green (or the room to be heard) after the press
UNMUTE_NO_CLOSE = 3.0  # the room's panel drawn this long with no close button for the room: given up ("no close button")
BLIND_SETTLE = 2.0     # with the screen not drawn, the room's item there this long before the unseen press
CLOSE_NAME = "Room close"  # the close button's name on Paltalk 2.21 (16 November dump)
probe_saw: dict = {}   # what the last probe saw of the room's item: chatters (int or None), icon (True/False/None), button
_no_close_said = False


def probe_seen() -> str:
    """What the last probe saw of the room's Active Rooms item, for the
    relay's log ("icon off", "187 chatters, icon off"); "" when it saw none
    of it."""
    saw = dict(probe_saw)
    if not saw:
        return ""
    count = saw.get("chatters")
    icon = {True: "on", False: "off"}.get(saw.get("icon"), "not readable")
    return (f"{'' if count is None else f'{count} chatters, '}icon {icon}"
            f"{'' if saw.get('button', True) else ', no Toggle Speaker button'}"
            f"{', the room is not open' if saw.get('closed') else ''}")


def _cached(element, prop: str) -> str:  # noqa: ANN001
    try:
        return getattr(element, prop) or ""
    except Exception:  # noqa: BLE001 - gone, or not readable
        return ""


def _close_button(root, scope, request, iu, ids, room: str):  # noqa: ANN001
    """The room's close button under Active Rooms: a "Room close" button
    whose automation id ends "RoomItem_<room>_CloseButton" (another room's
    is never taken for ours), else a button named "RoomItem_<room>_CloseButton"."""
    wanted = f"RoomItem_{room}_CloseButton"

    def named(name: str):  # noqa: ANN202
        return iu.CreateAndCondition(iu.CreatePropertyCondition(ids.UIA_ControlTypePropertyId, ids.UIA_ButtonControlTypeId),
                                     iu.CreatePropertyCondition(ids.UIA_NamePropertyId, name))

    found = root.FindAllBuildCache(scope, named(CLOSE_NAME), request)
    for i in range(found.Length if found else 0):
        button = found.GetElement(i)
        if _cached(button, "CachedAutomationId").endswith(wanted):
            return button
    return root.FindFirstBuildCache(scope, named(wanted), request)


def _room_item(root, scope, request, iu, ids, room: str):  # noqa: ANN001
    """The room's Active Rooms item, found from its close button: (its
    speaker icon or None, its chatter count or None); None while the close
    button is not there."""
    close = _close_button(root, scope, request, iu, ids, room)
    if not close:
        return None
    climb = _uia_parts()[0].iuia.RawViewWalker
    item = node = climb.GetParentElement(close)
    for _ in range(3):
        # The item is the ancestor room_status knows ("...RoomItem_<room>");
        # the button may sit a level or two below it.
        if not node:
            break
        try:
            if (node.CurrentAutomationId or "").endswith(f"RoomItem_{room}"):
                item = node
                break
        except Exception:  # noqa: BLE001 - not readable: the button's own parent, then
            break
        node = climb.GetParentElement(node)
    if not item:
        return None
    nodes = _find(item, "descendants")
    icon = next((n for n in nodes if n.kind == "Image" and n.aid.endswith(".QLabel")), None)
    counts = (CHATTERS.match(n.name) for n in nodes)
    return icon, next((int(match.group(1)) for match in counts if match), None)


def _not_open_notice(speaker) -> bool:  # noqa: ANN001
    """Paltalk's "this room is not open" notice showing in the room's panel:
    the panel (ui::rooms::RoomWidget) is reached by climbing from its "Toggle
    Speaker" button, and the notice looked for three levels down, children
    only (never the member list or the chat beside it)."""
    climb = _uia_parts()[0].iuia.RawViewWalker
    panel = speaker
    for _ in range(6):
        panel = climb.GetParentElement(panel) if panel else None
        if not panel:
            return False
        if _cached(panel, "CurrentAutomationId").endswith("ui::rooms::RoomWidget"):
            break
    else:
        return False
    level = [panel]
    for _ in range(3):
        below = []
        for element in level:
            for node in _find(element, "children"):
                if node.aid.endswith("JoinRoomFailedMessageOverlayWidget"):
                    try:
                        return bool(node.is_visible())
                    except Exception:  # noqa: BLE001 - there: taken as showing
                        return True
                below.append(node.el)
        level = below[:40]
    return False


def unmute_room(room: str, budget: float = 12.0, hold: int | None = None, press: bool = True,
                heard=None) -> tuple[str, float]:  # noqa: ANN001
    """The room's speaker switched on right after its link was opened.
    Returns (what, seconds since the call):
      "on"        the icon read off, the button was pressed, and the icon turned
                  green or the room was heard (heard(since) True);
      "already"   the icon read on: nothing pressed;
      "unsure"    pressed, not confirmed in UNMUTE_CONFIRM s: pressed again, as it was;
      "failed"    the press itself failed (nothing changed, as far as is known);
      "blind"     the screen is not being drawn (screen_drawn() False: a Remote
                  Desktop window minimized), so no icon can read: pressed once
                  and left - Paltalk joins every room muted, so one press on a
                  new tab switches it on. Never a second press on the same tab
                  ("already" then: the tab is known by its runtime id). "on" if
                  the room was heard after the press;
      "unchanged" the icon off, and not pressed: press=False, or the room counts
                  exactly `hold` chatters (the count at a press that never
                  confirmed);
      "not open"  Paltalk's "not open" notice in the room's panel, a count of 0
                  chatters, or the item there for UNMUTE_SETTLE s with nothing
                  to press (its icon not drawn, no speaker button);
      "no close button"  the room's panel drawn UNMUTE_NO_CLOSE s with no close
                  button for the room (said once);
      "absent"    no Paltalk window, or nothing of the room in UNMUTE_APPEAR s.
    What it saw of the room's item is in probe_saw (probe_seen() for the log)."""
    global _speaker_last, probe_saw, _no_close_said
    started = time.time()
    blind = None  # whether the screen is not being drawn: asked once, when an icon first fails to read
    probe_saw = {}
    # A new link opens a new tab, muted: what was read of the last one's
    # speaker is not this one's.
    forget_speaker()

    def took() -> float:
        return max(0.0, time.time() - started)

    try:
        window = main_window()
        if window is None:
            return "absent", took()
        uia, ids, request = _uia_parts()
        iu = uia.iuia
        root = window.element_info.element
        scope = uia.tree_scope["descendants"]
        speaker_q = iu.CreateAndCondition(iu.CreatePropertyCondition(ids.UIA_ControlTypePropertyId, ids.UIA_ButtonControlTypeId),
                                          iu.CreatePropertyCondition(ids.UIA_NamePropertyId, "Toggle Speaker"))
    except Exception as error:  # noqa: BLE001 - the relay's own look in the room still switches it on
        log(f"the speaker at the join: Paltalk's window not read ({error!r})"[:200])
        return "absent", took()
    seen_at = panel_at = None
    # A bound on the looks as well as on the time: a clock that stands still
    # (a stalled machine's, a test's) cannot keep a round here.
    for _ in range(int(budget / UNMUTE_EVERY) + 2):
        if took() >= budget:
            break
        try:
            item = _room_item(root, scope, request, iu, ids, room)
            speaker = root.FindFirstBuildCache(scope, speaker_q, request)
        except Exception:  # noqa: BLE001 - the room still being drawn: look again
            item = speaker = None
        if item:
            seen_at = time.time() if seen_at is None else seen_at
            icon, chatters = item
            state = icon_on(icon)
            probe_saw = {"chatters": chatters, "icon": state, "button": bool(speaker)}
            if state is True:
                _speaker_last = (True, time.time())
                _lit(icon)
                return "already", took()
            closed = False
            if speaker:
                try:
                    closed = _not_open_notice(speaker)
                except Exception:  # noqa: BLE001 - not read: the press is still confirmed or undone
                    closed = False
            if closed or chatters == 0:
                probe_saw["closed"] = closed
                return "not open", took()
            if state is False and speaker:
                if not press or (hold is not None and chatters == hold):
                    # Only looking; or the very count a press did not turn
                    # green at: the closed room's stale tab again.
                    return "unchanged", took()
                return _press_on(speaker, icon, took, heard)
            if state is None and speaker:
                if blind is None:
                    blind = screen_drawn() is False
                if blind:
                    # 12 December: two rejoins with the owner's Remote Desktop
                    # window minimized left the room muted through 9 minutes
                    # of a Bayan - nothing was pressed, since no icon read off.
                    tab = tuple(getattr(icon, "rid", ()) or ()) or tuple(getattr(Node(speaker), "rid", ()) or ())
                    probe_saw["blind"] = True
                    if tab and tab in (_blind_tab, _lit_tab):
                        # This very tab was pressed unseen before, or its speaker seen on: not again (that would mute it).
                        return "already", took()
                    if not press or (hold is not None and chatters == hold):
                        return "unchanged", took()
                    if time.time() - seen_at >= BLIND_SETTLE:  # a closed room's notice has had time to show
                        return _press_blind(speaker, tab, took, heard)
            if time.time() - seen_at >= UNMUTE_SETTLE:
                return "not open", took()
        else:
            if speaker:
                # The room's panel is drawn: its Active Rooms item should be
                # there too. If its close button is not found, the names
                # differ on this Paltalk: no use looking on.
                panel_at = time.time() if panel_at is None else panel_at
                if time.time() - panel_at >= UNMUTE_NO_CLOSE:
                    if not _no_close_said:
                        _no_close_said = True
                        log(f"the speaker at the join: the room's panel is drawn but no close button for {room!r} "
                            f"(a {CLOSE_NAME!r} button with the automation id ending 'RoomItem_{room}_CloseButton') after "
                            f"{UNMUTE_NO_CLOSE:.0f} s; the probe gives up at each join (said once; relay_agent.py "
                            "--dump-controls shows the names)")
                    return "no close button", took()
            if took() >= UNMUTE_APPEAR:
                break
        time.sleep(UNMUTE_EVERY)
    return ("not open" if seen_at is not None else "absent"), took()


def _press_blind(speaker, tab: tuple, took, heard=None) -> tuple[str, float]:  # noqa: ANN001
    """unmute_room's press with the screen not drawn: one press, left in
    place (a new tab is muted, so it is on now), and the tab remembered so
    that it is never pressed unseen again. "on" when the room is heard after
    it in UNMUTE_CONFIRM s; "blind" when it stays silent (no microphone open
    yet, as far as can be told)."""
    global _speaker_last, _blind_tab
    pressed = time.time()
    try:
        Node(speaker).invoke()
    except Exception:  # noqa: BLE001
        return "failed", took()
    _blind_tab = tab
    for _ in range(int(UNMUTE_CONFIRM / UNMUTE_EVERY)):
        time.sleep(UNMUTE_EVERY)
        try:
            sound = bool(heard(pressed)) if heard is not None else False
        except Exception:  # noqa: BLE001 - not heard, then
            sound = False
        if sound:
            _speaker_last = (True, time.time())
            return "on", took()
    return "blind", took()


def _press_on(speaker, icon, took, heard=None) -> tuple[str, float]:  # noqa: ANN001
    """unmute_room's press: kept only if the icon turns green, or the room is
    heard after it (heard(since)), in UNMUTE_CONFIRM s; else pressed again to
    leave it as it was."""
    global _speaker_last
    pressed = time.time()
    try:
        Node(speaker).invoke()
    except Exception:  # noqa: BLE001
        return "failed", took()
    for _ in range(int(UNMUTE_CONFIRM / UNMUTE_EVERY)):
        time.sleep(UNMUTE_EVERY)
        sound = False
        if heard is not None:
            try:
                sound = bool(heard(pressed))
            except Exception:  # noqa: BLE001 - the icon still decides
                sound = False
        if sound or icon_on(icon) is True:
            _speaker_last = (True, time.time())
            _lit(icon)
            return "on", took()
    try:
        Node(speaker).invoke()  # as it was
    except Exception:  # noqa: BLE001 - the relay looks at the icon again once in the room
        pass
    return "unsure", took()
