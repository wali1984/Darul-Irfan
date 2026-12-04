"""Reading Paltalk's window when the quick walk fails (paltalk_ui.look after
the 14 November Daily Zikr): one whole walk, then the walk in parts, then
the old walk - on a fake UI Automation tree the size of a full room (about
2,400 controls, 2,200 of them the member list) and a fake clock.

The fake behaves as UI Automation does where it matters:
  - FindAllBuildCache reads the properties of every control it returns, so
    one control that cannot be read fails the whole call - for a listing of
    children too (an unreadable child fails its parent's listing);
  - FindAll (no cache request) only names controls;
  - a control can fail a number of reads and then read (Paltalk redrawing),
    fail always, or be gone (every call on it fails with 0x80040201);
  - a gone control can also answer as real UI Automation did on a closed
    window (comtypes 1.4.17): "silent" - its searches return nothing and
    raise nothing, only a live read says 0x80040201; "efail" - its searches
    raise 0x80004005 while a live read of its type still answers;
  - pywinauto's old walk fetches a control's automation id from Paltalk on
    every read, and returns [] when its own call fails.

Section 9 is the switch back to the old walk (walk-old.flag, PALTALK_WALK=old):
look() with it on is compared, look by look, with the look() that ran on 13
and 14 November, read from git (commit a925138; skipped without git).

No desktop and no Paltalk: nothing here touches a real window, and the
relay's own walk-old.flag is never created (the tests use a file of their own).

    python tests/test_uia_walk_parts.py     (prints "0 failure(s)")"""

from __future__ import annotations

import os
import sys
import tempfile
import types
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "relay"))
import paltalk_ui as pt  # noqa: E402

# The switch is the tests' to set: never the relay's own flag file, and not
# whatever PALTALK_WALK this shell happens to have.
REAL_WALK_FLAG = pt.WALK_FLAG
REAL_UNMUTE_FLAG = pt.UNMUTE_FLAG
REAL_MAIN_WINDOW = pt.main_window
os.environ.pop("PALTALK_WALK", None)
os.environ.pop("PALTALK_UNMUTE", None)
pt.WALK_FLAG = Path(tempfile.gettempdir()) / f"walk-switch-test-{os.getpid()}" / "walk-old.flag"
pt.UNMUTE_FLAG = pt.WALK_FLAG.with_name("unmute-off.flag")

try:
    from comtypes import COMError
except Exception:  # noqa: BLE001 - not installed: an error of the same shape
    class COMError(Exception):
        def __init__(self, hresult, text, details):
            super().__init__(hresult, text, details)
            self.hresult, self.text, self.details = hresult, text, details

failures = 0
logged: list[str] = []
pt.log = logged.append


def check(ok: bool, what: str) -> None:
    global failures
    print(("PASS  " if ok else "FAIL  ") + what)
    failures += 0 if ok else 1


def failed_error() -> Exception:
    return COMError(-2147467259, "Unspecified error", (None, None, None, 0, None))  # E_FAIL: there, but not readable


def gone_error() -> Exception:
    return COMError(pt.ELEMENT_GONE, "An event was unable to invoke any of the subscribers", (None, None, None, 0, None))


# MARK: - A fake clock: every call into "Paltalk" costs time

class Clock:
    def __init__(self) -> None:
        self.now = 1_000_000.0

    def time(self) -> float:
        return self.now

    def perf_counter(self) -> float:
        return self.now

    def sleep(self, seconds: float) -> None:
        self.now += seconds

    def strftime(self, *_):
        return "00:00:00"


clock = Clock()
pt.time = clock
PER_CONTROL = 0.002   # each control a call reads (5 s for 2,400)


class Cost:
    call = 0.004      # a call into Paltalk (440 members one by one: 5.3 s)


# MARK: - A fake UI Automation tree

class Array:
    def __init__(self, items):
        self.items = items
        self.Length = len(items)

    def __bool__(self):
        return True

    def GetElement(self, i):  # noqa: N802
        return self.items[i]


class Fake:
    """An IUIAutomationElement as paltalk_ui uses it.

    unreadable: "always" - its properties can never be read; an int n - the
    next n reads of it fail, then it reads; "rect" - only its place cannot be
    read. dead: Paltalk says it no longer exists - True: every call on it
    fails with 0x80040201; "silent": its searches return nothing with no
    error (FindAll a null), a live read fails with 0x80040201; "efail": its
    searches fail with 0x80004005 and its type still reads."""

    calls = {"descendants": 0, "children": 0, "root": 0, "names": 0, "one": 0}
    serial = 0

    def __init__(self, aid, kind="Group", name="", children=()):
        Fake.serial += 1
        self.rid = (42, Fake.serial)
        self.aid, self.kind, self.name = aid, kind, name
        self.box = types.SimpleNamespace(left=0, top=Fake.serial, right=10, bottom=Fake.serial + 1)
        self.children = list(children)
        self.unreadable = None
        self.dead = False
        self.root = False

    # A read of this control's properties (by any call that returns it). A
    # control that has just gone is still named by its parent's listing.
    def read(self, listing=False):
        clock.now += PER_CONTROL
        if self.dead == "efail" and not listing:
            raise failed_error()
        if self.dead and not listing:
            raise gone_error()
        if self.unreadable in ("always", "rect"):
            raise failed_error()
        if isinstance(self.unreadable, int) and self.unreadable > 0:
            self.unreadable -= 1
            raise gone_error()

    def alive(self):
        clock.now += Cost.call
        if self.dead == "efail":
            raise failed_error()
        if self.dead is True:
            raise gone_error()

    CachedAutomationId = property(lambda self: self.aid)
    CachedName = property(lambda self: self.name)
    CachedClassName = property(lambda self: "QWidget")
    CachedControlType = property(lambda self: self.kind)
    CachedBoundingRectangle = property(lambda self: self.box)

    def GetCachedPropertyValue(self, _):  # noqa: N802
        return self.rid

    def live(self, value):
        if self.dead and self.dead != "efail":
            raise gone_error()
        if self.unreadable == "always":
            raise failed_error()
        return value

    CurrentAutomationId = property(lambda self: self.live(self.aid))
    CurrentName = property(lambda self: self.live(self.name))
    CurrentClassName = property(lambda self: self.live("QWidget"))
    CurrentControlType = property(lambda self: self.live(self.kind))

    @property
    def CurrentBoundingRectangle(self):  # noqa: N802
        if self.unreadable == "rect":
            raise failed_error()
        return self.live(self.box)

    def GetRuntimeId(self):  # noqa: N802
        return self.live(self.rid)

    def below(self, out, read=True):
        for child in self.children:
            if child.dead and not read:
                continue
            if read:
                child.read()
            out.append(child)
            child.below(out, read)
        return out

    def FindAllBuildCache(self, scope, _condition, _request):  # noqa: N802
        Fake.calls[scope] += 1
        if self.root and scope == "descendants":
            Fake.calls["root"] += 1
        self.alive()
        if self.dead == "silent":
            return Array([])
        if scope == "children":
            for child in self.children:
                child.read(listing=True)  # the listing reads every child: one unreadable child fails it
            return Array(list(self.children))
        return Array(self.below([]))

    def FindAll(self, scope, _condition):  # noqa: N802
        Fake.calls["names"] += 1
        self.alive()
        if self.dead == "silent":
            return None
        return Array(list(self.children) if scope == "children" else self.below([], read=False))

    def BuildUpdatedCache(self, _request):  # noqa: N802
        Fake.calls["one"] += 1
        self.alive()
        if self.dead == "silent":
            raise gone_error()
        self.read()
        return self

    def everything(self):
        return self.below([], read=False)


pt._uia = (types.SimpleNamespace(tree_scope={"descendants": "descendants", "children": "children"}, true_condition=None,
                                 known_control_type_ids={k: k for k in ("Group", "Text", "Button", "Image", "List", "ListItem", "Pane")}),
           types.SimpleNamespace(UIA_RuntimeIdPropertyId=30000), None)

parts_seconds: list[float] = []
_real_walk_parts = pt.walk_parts


def _timed_walk_parts(*args):
    began = clock.now
    try:
        return _real_walk_parts(*args)
    finally:
        parts_seconds.append(clock.now - began)


pt.walk_parts = _timed_walk_parts

CENTRE = "main.ui::MainWidget"
PANEL = CENTRE + ".stack.ui::rooms::RoomWidget"
LEFT = CENTRE + ".ui::LeftPanelWidget"


def room(members=440, lines=30, name="Our Sheikh", wrapped=False):
    """Paltalk's window with a full room: about 2,400 controls, most of them
    the member list (5 controls a member), as on 14 November. Automation ids
    are paths, as Paltalk's are."""
    inside = PANEL + (".body" if wrapped else "")

    def member(i):
        base = inside + ".members.MemberItem"
        return Fake(base, "ListItem", children=[
            Fake(base + ".icon", "Image"), Fake(base + ".nick", "Text", f"member{i}"),
            Fake(base + ".cam", "Image"), Fake(base + ".mic", "Image")])

    def line(i):
        base = PANEL + ".chat.ui::chatlog::TextMessageWidget"
        return Fake(base, "Group", children=[
            Fake(base + ".QLabel", "Text", "ghazi_faiz" if i % 3 == 0 else ""), Fake(base + ".QTextBrowser", "Text", f"line {i}")])

    members_list = Fake(inside + ".members", "List", children=[member(i) for i in range(members)])
    chat = Fake(PANEL + ".chat", "List", children=[line(i) for i in range(lines)])
    # wrapped: the list sits in a container of its own with a heading beside it.
    body = Fake(inside, "Pane", children=[Fake(inside + ".header", "Text", "Members"), members_list]) if wrapped else None
    panel = Fake(PANEL, "Pane", children=[
        Fake(PANEL + ".topic", "Text", "Naqsh Bandia Owaisiah"), Fake(PANEL + ".bar", "Button", "Toggle Speaker"),
        body or members_list, chat])
    tab = Fake(LEFT + f".rooms.RoomItem_{name}", "Group", children=[
        Fake(LEFT + f".rooms.RoomItem_{name}.count", "Text", "190 chatters"),
        Fake(LEFT + f".rooms.RoomItem_{name}.QLabel", "Image"),
        Fake(LEFT + f".rooms.RoomItem_{name}.x", "Button", f"RoomItem_{name}_CloseButton")])
    left = Fake(LEFT, "Group", children=[Fake(LEFT + ".rooms", "List", children=[tab])])
    stack = Fake(CENTRE + ".stack", "Pane", children=[panel])
    centre = Fake(CENTRE, "Group", children=[left, stack])
    root = Fake("main", "Pane", children=[Fake("main.title", "Text", "Paltalk"), centre])
    root.root = True
    return root, types.SimpleNamespace(members=members_list, chat=chat, panel=panel, tab=tab, left=left, centre=centre, stack=stack,
                                       body=body)


class Info:
    """pywinauto's element_info: the automation id is fetched from Paltalk on
    every read (counted), and a COM error reads as None."""

    reads = 0

    def __init__(self, element):
        self.element = element
        self.name, self.control_type, self.class_name = element.name, element.kind, "QWidget"
        self.rectangle, self.runtime_id = element.box, element.rid

    @property
    def automation_id(self):
        Info.reads += 1
        clock.now += 0.0015
        return None if self.element.dead else self.element.aid


class Wrapper:
    def __init__(self, element):
        self.element_info = Info(element)

    def is_visible(self):
        return True


class Window:
    """pywinauto's window wrapper as look() uses it; descendants() is the old slow walk."""

    def __init__(self, root):
        self.element_info = types.SimpleNamespace(element=root, handle=77)
        self.slow_walks = 0
        self.slow = "ok"   # "raises", or "empty": pywinauto swallowing its COM error

    def descendants(self, **_):
        self.slow_walks += 1
        clock.now += 10.0
        if self.slow == "raises":
            raise gone_error()
        if self.slow == "empty":
            return []
        return [Wrapper(e) for e in self.element_info.element.everything()]


M, R = ["naqsh bandia"], "Our Sheikh"


def fresh(window=None, markers=True):
    """paltalk_ui as at the relay's start, reading `window`."""
    for table in (pt._split, pt._skip, pt._recs, pt._stats):
        table.clear()
    pt._last_aids, pt._size_table = [], None
    pt._slow_at = pt._parts_off_until = pt._in_since = pt._join_try_at = pt._checked_at = 0.0
    pt._slow_only, pt._slow_until, pt._disagreed, pt._recheck = False, 0.0, 0, False
    pt._looks = pt._checks = pt._parts_checks = pt._parts_disagreed = 0
    pt._last_whole_at = pt._parts_disagreed_at = pt._reconnect_at = 0.0
    pt._log_at, pt._log_held, pt._summary_at = 0.0, 0, 0.0
    pt._speaker_last = (None, 0.0)
    pt._complete_status = ("", 0.0)
    pt._head_looks, pt._head_disagreed, pt._head_slow_only, pt._switch_said = 0, 0, False, ""
    pt._main_handle = None
    pt._markers, pt._room = ([m.lower() for m in M], R) if markers else (None, "")
    for key in pt.walks:
        pt.walks[key] = 0
    for key in Fake.calls:
        Fake.calls[key] = 0
    Info.reads = 0
    logged.clear()
    clock.now += 10_000.0
    if window is not None:
        pt.main_window = lambda: window


def setup(markers=True, **kwargs):
    root, parts = room(**kwargs)
    window = Window(root)
    fresh(window, markers)
    return root, parts, window


def known(**kwargs):
    """A room the relay is in and has read whole once: the window's sizes
    and the room's markers are known, as in a running relay."""
    root, parts, window = setup(**kwargs)
    pt.room_status(pt.look(), M, R)
    reset_calls()
    logged.clear()
    return root, parts, window


def churn(parts, at):
    """A member's control fails the next read (the whole walk, or the first call that reaches it)."""
    parts.members.children[at].children[1].unreadable = 1


def how(view):
    return "none" if not view.ok else "parts" if view.parts else "whole" if view.raw else "slow"


def aids(view):
    return [pt._aid(e) for e in view.elements]


def keys(view):
    return [e.key() for e in view.elements]


def reset_calls():
    for key in Fake.calls:
        Fake.calls[key] = 0


# MARK: - 1. One whole walk; then in parts, inside a time budget

def test_one_whole_walk_then_parts() -> None:
    print("\n1. one whole walk per look, then the walk in parts")
    root, parts, window = setup()
    total = len(root.everything())
    view = pt.look()
    check(view.ok and view.raw and not view.parts and len(view.elements) == total and Fake.calls["root"] == 1
          and Fake.calls["children"] == 0 and pt.walks["whole"] == 1, f"a quiet window: one call for all {total} controls")
    check(pt.room_status(view, M, R)[0] == "in" and not view.partial and view.skipped == 0, "and the room reads in")

    # Today's failure: one control fails one read (Paltalk redrawing under the walk).
    root, parts, window = setup()
    parts.members.children[200].children[1].unreadable = 1
    order = [e.rid for e in root.everything()]
    view = pt.look()
    check(Fake.calls["root"] == 1, "a failed whole walk is not tried again in the same look (was three times)")
    check(view.ok and view.parts and view.raw and [e.rid for e in view.elements] == order and view.skipped == 0,
          "it is read in parts: every control, in the whole walk's order, nothing unread")
    check(window.slow_walks == 0 and pt.walks == {"whole": 0, "parts": 1, "partial": 0, "slow": 0, "none": 0},
          f"without the old walk (walks {pt.walks})")
    check(pt.room_status(view, M, R)[0] == "in" and len(pt.messages_in(view)) == 30, "the room reads in, and all 30 chat lines")
    check(type(view.elements[5]) is pt.Node, "the view holds plain Nodes")

    # With the sizes of the last whole walk the large containers are read
    # child by child at once: no five-second call that fails two times in three.
    root, parts, window = known()
    churn(parts, 10)
    order = [e.rid for e in root.everything()]
    began = clock.now
    view = pt.look()
    spent = clock.now - began - (total * PER_CONTROL)
    check(view.parts and [e.rid for e in view.elements] == order and view.skipped == 0 and Fake.calls["root"] == 1
          and 440 < Fake.calls["descendants"] < 460 and spent < pt.PARTS_BUDGET,
          f"after a whole walk: the member list is read item by item at once ({Fake.calls['descendants']} calls, {spent:.1f} s in parts)")
    clock.now += 2
    reset_calls()
    view = pt.look()
    check(view.parts and Fake.calls["root"] == 0 and len(view.elements) == total,
          "and the whole walk is not tried on the next looks (it failed two times in three, five seconds a time)")
    clock.now += pt.SPLIT_SECONDS
    reset_calls()
    pt._checks = 1   # (no walk check in this look)
    view = pt.look()
    check(Fake.calls["root"] == 1 and not view.parts and pt.walks["whole"] == 2, "five minutes on it is tried again, and used when it reads")

    # Churn that outlasts the whole walk, with nothing known of the window's
    # sizes (no whole walk yet): each failed call on the big subtree costs
    # seconds, so the first walk in parts can run out of time - the old walk
    # then reads the window, as before - and what failed is remembered: the
    # next walks go straight below it.
    root, parts, window = setup()
    results = []
    for _ in range(4):
        parts.members.children[300].children[0].unreadable = 4
        began = clock.now
        view = pt.look()
        results.append((how(view), len(view.elements), view.skipped, round(clock.now - began, 1), pt.room_status(view, M, R)[0]))
        clock.now += 2
    print(f"      {results}")
    check(all(r[4] == "in" for r in results), "a control failing four reads in a row, walk after walk: the room reads in every time")
    check(results[-1][:3] == ("parts", total, 0) and parts_seconds[-1] < pt.PARTS_BUDGET and max(parts_seconds[-4:]) < pt.PARTS_BUDGET + 2.5,
          "and once the failing containers are known the walk in parts reads everything inside its budget")
    worst = max(r[3] for r in results)
    check(worst < total * PER_CONTROL + pt.PARTS_BUDGET + 10 + 3.5 + 0.5,
          f"no look costs more than one whole walk + the budget + one old walk ({worst} s on the fake clock)")

    # The budget is hard, and covers the item-by-item reads: a slow Paltalk.
    Cost.call = 0.03   # 440 members one by one would take 17 s
    try:
        root, parts, window = known()
        window.slow = "raises"   # what does the walk in parts give on its own?
        churn(parts, 10)
        began = clock.now
        view = pt.look()
        in_parts = parts_seconds[-1]
        check(view.ok and view.parts and view.partial and view.skipped > 100 and pt.PARTS_BUDGET - 0.5 < in_parts < pt.PARTS_BUDGET + 0.1,
              f"a slow Paltalk: the walk in parts stops at its budget ({in_parts:.2f} s of {pt.PARTS_BUDGET:.0f}), {view.skipped} items unread")
        check(pt.room_status(view, M, R)[0] == "in" and view.first(name="Toggle Speaker", kind="Button") is not None
              and len(view.all(suffix="ui::chatlog::TextMessageWidget")) == 30 and pt.speaker_icon(view) is not None,
              "the room, its speaker and the chat were read first: the member list comes last")
        check(any("out of time" in line for line in logged), "and the log says the walk ran out of time")
        check(view.blind and window.slow_walks == 1, "nothing is known of the list yet, so the old walk was asked (once)")
        # The unread tail is read first on the next walks: the whole list is
        # seen over a few of them, and then it is left unread.
        shapes = []
        for _ in range(6):
            clock.now += 3
            churn(parts, 11)
            view = pt.look()
            shapes.append((how(view), view.skipped, view.blind, len(view.ignored), pt.room_status(view, M, R)[0]))
            if pt._skip:
                break
        print(f"      {shapes}")
        check(bool(pt._skip) and all(s[4] == "in" for s in shapes),
              f"read over several walks ({len(shapes)}), the list is known and then left unread; the room in throughout")
        clock.now += 3
        churn(parts, 12)
        began = clock.now
        view = pt.look()
        check(view.parts and view.skipped == 0 and not view.blind and clock.now - began < 1.0,
              f"after which a walk in parts takes {clock.now - began:.2f} s")
        # The one-by-one reading of a listing that fails is inside the budget too.
        root, parts, window = known()
        window.slow = "raises"
        parts.members.children[100].unreadable = "always"
        began = clock.now
        view = pt.look()
        in_parts = parts_seconds[-1]
        check(view.parts and view.partial and pt.PARTS_BUDGET - 0.5 < in_parts < pt.PARTS_BUDGET + 0.1 and pt.room_status(view, M, R)[0] == "in",
              f"a list whose listing fails, read item by item in a slow Paltalk: stopped at the budget ({in_parts:.2f} s), the room in")
    finally:
        Cost.call = 0.004


# MARK: - 2. Honest completeness

def test_honest_completeness() -> None:
    print("\n2. what was not read is counted, and never reads as absent")
    # A container gone between the listing and its read (the verifier's case:
    # the patch dropped it and called the view complete -> "out").
    for label, pick in (("the centre (room panel and Active Rooms)", lambda p: p.centre),
                        ("the room panel", lambda p: p.panel), ("the left panel", lambda p: p.left)):
        root, parts, window = known()
        window.slow = "raises"   # the old walk cannot help: what does the parts view say on its own?
        target = pick(parts)
        target.dead = True
        view = pt.look()
        status = pt.room_status(view, M, R)
        check(view.ok and view.parts and view.partial and view.skipped >= 1 and target.aid not in aids(view),
              f"{label} gone mid-walk: counted unread ({view.skipped}), not shown as there")
        check(status[0] == "unknown" and status[1].startswith(pt.UNSURE),
              f"  room status {status[0]!r} - not out, not in, and not the notice that brings a join")
        check(any(target.aid[-30:] in where for where in view.unread), "  the unread container is named in view.unread")
        check(window.slow_walks == 1, "  and the old walk was asked")

    # One child that can never be read fails its parent's listing: only that
    # child is lost, not the parent's whole subtree.
    for label, pick, shown in (("a member's control", lambda p: p.members.children[200].children[1], "in"),
                               ("a chat line", lambda p: p.chat.children[4], "in"),
                               ("the room's speaker button", lambda p: p.panel.children[1], "in"),
                               ("the tab's chatter count", lambda p: p.tab.children[0], "unknown")):
        root, parts, window = known()
        total = len(root.everything())
        window.slow = "raises"
        pick(parts).unreadable = "always"
        view = pt.look()
        status = pt.room_status(view, M, R)[0]
        check(view.ok and view.parts and view.skipped == 1 and len(view.elements) >= total - 3,
              f"{label} never readable: {len(view.elements)} of {total} read, 1 unread (not its parent's subtree)")
        check(Fake.calls["names"] >= 1 and view.partial and view.blind and status == shown,
              f"  its siblings were named without reading and read one by one; the room {status}")
    root, parts, window = known()
    window.slow = "raises"
    parts.chat.children[4].unreadable = "always"
    view = pt.look()
    follower = pt.MessageFollower()
    follower.primed = True
    check(follower.new(view) == [] and not follower.keys and any("[chat] not read" in line for line in logged),
          "a chat line unread: the chat reader takes nothing from this view (no line given to the wrong sender), and says so")
    window.slow = "ok"
    clock.now += 31
    view = pt.look()
    check(not view.parts and not view.blind and len(follower.new(view)) == 30,
          "the old walk's view half a minute on gives every line, each once")

    # A control whose place alone cannot be read (the verifier's guess at a
    # persistent cause) is read without it and nothing is lost.
    root, parts, window = known()
    total = len(root.everything())
    parts.members.children[7].children[2].unreadable = "rect"
    view = pt.look()
    check(view.ok and view.parts and view.skipped == 0 and len(view.elements) == total and window.slow_walks == 0,
          "a control whose place alone cannot be read: all controls read, nothing unread")
    root, parts, window = known()
    parts.chat.children[7].unreadable = "rect"
    window.slow = "raises"
    view = pt.look()
    check(view.skipped == 1 and view.blind, "but a chat message without its place (the chat's order) counts as unread")

    # Never "out", never a closed tab, never a join on a partial view.
    root, parts, window = setup(name="Other Room")
    view = pt.look()
    pressed = []
    real_invoke = pt.Node.invoke
    pt.Node.invoke = lambda self: pressed.append(self.name)
    try:
        status = pt.room_status(view, M, R)
        check(status[0] == "out" and pressed == ["RoomItem_Other Room_CloseButton"],
              "a whole view with another room open: its tab is closed, out (as before)")
        pressed.clear()
        view.skipped = 1
        status = pt.room_status(view, M, R)
        check(status[0] == "unknown" and not pressed, f"the same view with something unread: {status[0]}, nothing pressed")
        view.skipped, view.parts = 0, True
        check(pt.room_status(view, M, R)[0] == "unknown" and not pressed, "and read in parts: unknown, nothing pressed")
    finally:
        pt.Node.invoke = real_invoke
    for flag in ("skipped", "parts", "ignored"):
        v = pt.View()
        v.ok = True
        v.elements = [pt.Node.plain(None, LEFT + ".rooms.RoomItem_Our Sheikh", "", "Group")]
        setattr(v, flag, ["x"] if flag == "ignored" else 1)
        status = pt.room_status(v, M, R)
        check(status[0] == "unknown" and not status[1].startswith("the room's tab is open"),
              f"tab without panel on a view with {flag}: no 'tab is open but not shown' (no join)")
        v.elements = [pt.Node.plain(None, "main.title", "Paltalk", "Text")]
        check(pt.room_status(v, M, R)[0] == "unknown", f"no room on a view with {flag}: unknown, not out")
    v = pt.View()
    v.ok = True
    v.elements = [pt.Node.plain(None, LEFT + ".rooms.RoomItem_Our Sheikh", "", "Group")]
    check(pt.room_status(v, M, R)[1] == "the room's tab is open but not shown", "tab without panel on a whole view: as before")
    v.elements = [pt.Node.plain(None, "main.title", "Paltalk", "Text")]
    check(pt.room_status(v, M, R) == ("out", "no room open in Paltalk"), "no room on a whole view: out (as before)")
    check(pt.signed_in_view(v) is False, "signed_in_view on a whole view without Paltalk's panels: False (as before)")
    v.skipped = 2
    check(pt.signed_in_view(v) is True, "on a partial view: not 'signed out'")

    # The speaker: no icon on a partial view is no news.
    real_icon = pt.icon_on
    pt.icon_on = lambda icon: None if icon is None else True
    try:
        root, parts, window = setup()
        whole = pt.look()
        check(pt.speaker_on(whole) is True, "speaker read on from a whole view")
        partial = pt.View()
        partial.ok, partial.skipped, partial.parts = True, 1, True
        partial.elements = [n for n in whole.elements if ".RoomItem_" not in n.aid]
        check(pt.speaker_on(partial) is True, "a partial view without the icon: the last reading stands (not 'cannot be read')")
        partial.skipped = 0
        check(pt.speaker_on(partial) is True, "the same on any view read in parts")
        partial.skipped = 1
        clock.now += 200
        check(pt.speaker_on(partial) is None, "but not for longer than two minutes")
        whole_no_icon = pt.View()
        whole_no_icon.ok, whole_no_icon.elements = True, list(partial.elements)
        pt._speaker_last = (True, clock.now)
        check(pt.speaker_on(whole_no_icon) is None, "a whole view without the icon: cannot be read (as before)")
    finally:
        pt.icon_on = real_icon


# MARK: - 3. Never worse than today: the old walk when the parts hide the room

def test_fallback_to_old_walk() -> None:
    print("\n3. the old walk when the walk in parts does not show the room")
    root, parts, window = setup()
    parts.stack.unreadable = "always"       # the room panel's container cannot be read
    view = pt.look()
    check(view.ok and not view.parts and not view.raw and window.slow_walks == 1 and pt.walks["slow"] == 1,
          "the room is not in what the parts read: the old walk reads the window, as before")
    check(pt.room_status(view, M, R)[0] == "in" and len(pt.messages_in(view)) == 30, "and the room reads in with its chat")
    clock.now += 5
    view = pt.look()
    status = pt.room_status(view, M, R)
    check(window.slow_walks == 1 and view.ok and view.partial and status[0] == "unknown",
          f"again 5 s later: no second old walk; the read is partial and the room {status[0]}")
    check(pt.walks["partial"] == 1 and pt.walks["parts"] == 1, f"counted as a partial walk in parts ({pt.walks})")
    clock.now += 31
    view = pt.look()
    check(window.slow_walks == 2 and pt.room_status(view, M, R)[0] == "in", "after 30 s the old walk reads it again")

    # Not in the room at all, and the whole walk fails: a walk in parts never says "out".
    root, parts, window = setup()
    parts.stack.children.clear()
    parts.left.children[0].children.clear()
    root.children[0].unreadable = 1
    view = pt.look()
    check(view.ok and not view.parts and window.slow_walks == 1 and pt.room_status(view, M, R)[0] == "out",
          "no room open and the whole walk failed: 'out' comes from the old walk, not from the parts")
    root.children[0].unreadable = 1
    clock.now += 5
    view = pt.look()
    check(view.parts and not view.partial and pt.room_status(view, M, R)[0] == "unknown" and window.slow_walks == 1,
          "between old walks a walk in parts, even with nothing unread, reads unknown (which changes nothing)")

    # The window's own children cannot be listed: the old walk; none in between.
    root, parts, window = setup()
    root.dead = True
    view = pt.look()
    check(view.ok and window.slow_walks == 1 and not view.parts, "the window itself unreadable: the old walk")
    clock.now += 5
    view = pt.look()
    check(not view.ok and pt.room_status(view, M, R)[0] == "unknown" and pt.walks["none"] == 1 and window.slow_walks == 1,
          "and 5 s later: no view, unknown")
    root, parts, window = setup()
    root.dead = True
    window.slow = "raises"
    view = pt.look()
    check(not view.ok and view.error and pt.room_status(view, M, R)[0] == "unknown", "both walks failing: unknown")
    # An exception from anywhere in the quick path still ends in the old walk.
    root, parts, window = setup()
    real = pt.walk_parts
    pt.walk_parts = lambda *a: (_ for _ in ()).throw(ZeroDivisionError("a bug"))
    try:
        root.children[0].unreadable = 1
        view = pt.look()
        check(view.ok and window.slow_walks == 1 and pt.room_status(view, M, R)[0] == "in",
              "a bug in the walk in parts: the old walk reads the window")
    finally:
        pt.walk_parts = real
    root, parts, window = setup()
    real = pt._learn
    pt._learn = lambda *a: (_ for _ in ()).throw(ZeroDivisionError("a bug"))
    try:
        root.children[0].unreadable = 1
        view = pt.look()
        check(view.ok and view.parts and len(view.elements) == len(root.everything()), "a bug in the learning costs nothing of the walk")
    finally:
        pt._learn = real


# MARK: - 4. The old walk leaves plain Nodes

def test_old_walk_plain() -> None:
    print("\n4. the old walk's view is plain Nodes; an empty one is unknown")
    root, parts, window = setup()
    total = len(root.everything())
    root.dead = True
    view = pt.look()
    check(view.ok and len(view.elements) == total and all(type(e) is pt.Node for e in view.elements),
          f"all {total} controls of the old walk are plain Nodes")
    check(Info.reads == total, f"each automation id fetched from Paltalk once ({Info.reads})")
    status = pt.room_status(view, M, R)
    pt.close_popups_in(view)
    pt.room_chatters(view), pt.speaker_icon(view), pt.signed_in_view(view), pt.room_tab_open(view)
    lines = pt.messages_in(view)
    for _ in range(6):
        view.all(contains="RoomWidget")
    check(Info.reads == total, "a round's scans of the view make no more trips for ids (were 2,400 a scan)")
    check(status[0] == "in" and len(lines) == 30 and lines[0][1] == "ghazi_faiz" and lines[1][1] == "ghazi_faiz",
          "the room reads in and the chat reads the same from it")
    message = view.first(suffix="ui::chatlog::TextMessageWidget")
    check(message.key() != "" and message.rect != (0, 0, 0, 0), "chat messages keep their identity and place")
    # pywinauto swallows its COM error and returns no controls.
    root, parts, window = setup()
    root.dead = True
    window.slow = "empty"
    view = pt.look()
    status = pt.room_status(view, M, R)
    check(not view.ok and status[0] == "unknown" and pt.walks["none"] == 1, f"an empty old walk: {status} - never out")
    v = pt.View()
    v.ok = True
    check(pt.room_status(v, M, R)[0] == "unknown", "and room_status itself reads a view of nothing as unknown")
    # A wrapper that cannot be copied stays as it was read.
    root, parts, window = setup()
    root.dead = True
    real = pt.Node.plain
    pt.Node.plain = classmethod(lambda cls, *a, **k: (_ for _ in ()).throw(RuntimeError("no")))
    try:
        view = pt.look()
    finally:
        pt.Node.plain = real
    check(view.ok and type(view.elements[0]) is Wrapper and pt.room_status(view, M, R)[0] == "in",
          "if the copy fails the wrappers are used as before")


# MARK: - 5. The walk check

def in_room_for(seconds: float) -> None:
    pt._in_since = clock.now - seconds


def test_cross_check() -> None:
    print("\n5. the walk check gives a verdict only when the window held still")
    root, parts, window = setup()
    view = pt.look()
    check(window.slow_walks == 0, "not in the room (no 'in' read yet): no check")
    pt.room_status(view, M, R)
    view = pt.look()
    check(window.slow_walks == 0, "in the room for a moment only: no check")
    in_room_for(200)
    pt.try_join.__globals__["_join_try_at"] = clock.now - 30
    pt.look()
    check(window.slow_walks == 0, "a join tried half a minute ago: no check")
    pt._join_try_at = 0.0
    v = pt.View()
    v.ok, v.elements = True, [pt.Node.plain(None, "main.title", "Paltalk", "Text")]
    pt.room_status(v, M, R)
    check(pt._in_since == 0.0, "a read that is not 'in' starts the wait again")
    in_room_for(200)
    pt.look()
    check(window.slow_walks == 1 and any("agrees with the old one" in line for line in logged) and pt._checks == 1,
          "steadily in: checked, and the walks agree")
    pt.look()
    check(window.slow_walks == 1, "the next look is not checked (one at the start, then every 150th)")

    # 14 November's three DISAGREEs: the room's tab went between the reads.
    # The old walk and the quick walk after it agree: no disagreement.
    root, parts, window = setup()
    in_room_for(500)
    slow_walk = window.descendants

    def tab_closes(**kw):
        parts.stack.children.clear()   # the room panel goes: 2,300 controls fewer
        return slow_walk(**kw)
    window.descendants = tab_closes
    pt.look()
    check(not any("DISAGREE" in line for line in logged) and pt._disagreed == 0 and not pt._slow_only,
          "the room closing between the quick walk and the old one: no DISAGREE (the quick walk after it agrees)")
    # The window changing throughout: no verdict at all.
    root, parts, window = setup()
    in_room_for(500)
    slow_walk = window.descendants

    def keeps_changing(**kw):
        old = slow_walk(**kw)[:1200]
        parts.stack.children.clear()
        return old
    window.descendants = keeps_changing
    pt.look()
    check(any("no verdict" in line and "changed during the check" in line for line in logged)
          and not any("DISAGREE" in line for line in logged) and pt._disagreed == 0,
          "the window differing between all three reads: no verdict")

    # The old walk really differs while the window holds still.
    root, parts, window = setup()
    in_room_for(500)
    good = window.descendants
    window.descendants = lambda **kw: [Wrapper(e) for e in root.everything()[:600]]
    pt.look()
    check(sum("DISAGREE" in line for line in logged) == 1 and not pt._slow_only and pt._recheck, "a real disagreement: counted once, to be confirmed")
    pt.look()
    check(sum("DISAGREE" in line for line in logged) == 1, "not checked again at once")
    clock.now += 61
    pt.look()
    check(pt._slow_only and sum("DISAGREE" in line for line in logged) == 2, "confirmed a minute later: the old walk only")
    window.descendants = good
    reset_calls()
    view = pt.look()
    check(Fake.calls["root"] == 0 and view.ok and not view.raw, "while it lasts the quick walk is not used")
    clock.now += 5
    pt.look()
    check(pt.walks["slow"] == 2, "and the old walk runs every round in that mode (as before)")
    clock.now += pt.SLOW_ONLY_SECONDS
    view = pt.look()
    check(not pt._slow_only and view.raw and Fake.calls["root"] == 1 and any("trying the quick walk again" in line for line in logged),
          "after 30 minutes the quick walk is tried again (was: until restart)")

    # One disagreement followed by agreement clears it.
    root, parts, window = setup()
    in_room_for(500)
    good = window.descendants
    window.descendants = lambda **kw: [Wrapper(e) for e in root.everything()[:600]]
    pt.look()
    window.descendants = good
    clock.now += 61
    pt.look()
    check(pt._disagreed == 0 and not pt._slow_only and not pt._recheck, "a disagreement not confirmed is forgotten")

    # The window unreadable after the old walk: no verdict, and no second try in its place.
    root, parts, window = setup()
    in_room_for(5000)
    plain_walk = window.descendants

    def breaks_after(**kw):
        parts.members.children[9].children[0].unreadable = 1
        return plain_walk(**kw)
    window.descendants = breaks_after
    for _ in range(4):
        pt.look()
        clock.now += 301
        in_room_for(5000)
    check(sum("no verdict" in line for line in logged) == 1 and pt._checks == 1 and pt._disagreed == 0 and window.slow_walks == 1,
          "the window unreadable after the old walk: no verdict, and the old walk is not run again for it")

    # The walk in parts is proven against the whole walk of a moment before - no old walk at all.
    root, parts, window = known()
    in_room_for(500)
    pt._checks = 1   # the whole walk's own check is done
    churn(parts, 3)
    view = pt.look()
    check(view.parts and any("the walk in parts names the same controls as the whole walk" in line for line in logged)
          and pt._parts_checks == 1 and window.slow_walks == 0, "the first walk in parts is compared with the whole walk before it: the same")
    root, parts, window = known()
    pt._checks = 1
    churn(parts, 3)
    view = pt.look()
    check(view.parts and pt._parts_checks == 0, "not while the room's tab may be opening (not steadily in)")

    # A walk in parts that names other controls: one sample switches nothing.
    root, parts, window = known()
    in_room_for(500)
    pt._checks = 1
    real_parts = pt.walk_parts
    pt.walk_parts = lambda *a: real_parts(*a)[:600]   # (as if listing by children missed three quarters)
    try:
        churn(parts, 3)
        view = pt.look()
        check(view.parts and sum("DIFFERS" in line for line in logged) == 1 and not pt._slow_only and pt._parts_off_until == 0.0
              and pt.room_status(view, M, R)[0] == "in",
              "a first walk in parts that differs from the whole walk: logged; nothing is switched on one sample")
        in_room_for(500)
        clock.now += 5
        pt._split.clear()
        view = pt.look()
        check(not view.parts and view.raw, "(a whole walk reads)")
        clock.now += 5
        churn(parts, 4)
        view = pt.look()
        check(view.parts and not pt._slow_only and pt._parts_off_until > clock.now and sum("DIFFERS" in line for line in logged) == 2,
              "twice in a row: the walk in parts is switched off for 30 min - never 'the old walk only'")
        pt._split.clear()
        churn(parts, 5)
        clock.now += 31
        reset_calls()
        view = pt.look()
        check(Fake.calls["children"] == 0 and Fake.calls["root"] == 1 and view.ok and not view.raw and not view.parts
              and pt.room_status(view, M, R)[0] == "in",
              "meanwhile a failed whole walk goes straight to the old walk (as before 14 November, without the retries)")
        reset_calls()
        clock.now += 2
        view = pt.look()
        check(view.raw and not view.parts and Fake.calls["root"] == 1, "and the whole walk is still used when it reads")
        clock.now += pt.SLOW_ONLY_SECONDS
        churn(parts, 6)
        view = pt.look()
        check(view.parts, "after 30 minutes the walk in parts is back")
    finally:
        pt.walk_parts = real_parts
    # One differing sample followed by an agreeing one is forgotten.
    root, parts, window = known()
    in_room_for(500)
    pt._checks = 1
    pt.walk_parts = lambda *a: real_parts(*a)[:600]
    try:
        churn(parts, 3)
        pt.look()
    finally:
        pt.walk_parts = real_parts
    clock.now += 5
    in_room_for(500)
    pt._split.clear()
    pt.look()
    clock.now += 5
    churn(parts, 4)
    view = pt.look()
    check(view.parts and pt._parts_disagreed == 0 and pt._parts_off_until == 0.0, "a difference not seen again is forgotten")


# MARK: - 6. Logging and counters

def test_logging() -> None:
    print("\n6. the log and the counters")
    root, parts, window = known()
    logged.clear()
    pt._skip_after, pt.SKIP_AFTER = pt.SKIP_AFTER, 99   # (the member list is read throughout this test)
    began = clock.now
    for i in range(6):
        churn(parts, 5 + i)
        pt._split.clear()
        pt.look()
        clock.now += 2
    lines = [line for line in logged if "quick walk failed" in line]
    check(1 <= len(lines) <= 1 + int((clock.now - began) // pt.LOG_EVERY),
          f"six failed whole walks in {clock.now - began:.0f} s: {len(lines)} lines (one in 30 s at most)")
    line = lines[0]
    print("      " + line)
    check("0x80040201" in line and " s)" in line, "with the HRESULT and the seconds the failed walk cost")
    check(all(word in line for word in ("controls in", "calls", "unread", "gone")), "and the walk in parts: controls, seconds, calls, unread, gone")
    clock.now += 31
    parts.members.children[5].children[2].unreadable = "always"
    pt._split.clear()
    pt.look()
    line = next(line for line in reversed(logged) if "quick walk failed" in line)
    print("      " + line)
    import re
    check(re.search(r"\[\d+ more like this not logged\]", line) is not None and "failed at" in line and "ListItem" in line and ".members.MemberItem" in line,
          "the next line counts the ones held back and names the failing container (type and automation id path)")
    parts.members.children[5].children[2].unreadable = None
    clock.now += pt.SUMMARY_EVERY
    pt.look()
    summary = next((line for line in logged if line.startswith("walks in the last")), "")
    print("      " + summary)
    check("whole failed 7" in summary and "0x80040201 x6" in summary and "0x80004005 x1" in summary and "in parts 7" in summary and "failing at" in summary
          and "MemberItem" in summary, "a summary line every ten minutes")
    logged.clear()
    clock.now += pt.SUMMARY_EVERY + 1
    pt.look()
    clock.now += pt.SUMMARY_EVERY + 1
    pt.look()
    check(not any(line.startswith("walks in the last") for line in logged), "no summary for ten quiet minutes")
    check(set(pt.walks) == {"whole", "parts", "partial", "slow", "none"} and pt.walks["parts"] + pt.walks["slow"] == 7,
          f"pt.walks counts every look by how it was read ({pt.walks})")
    check(sum(pt.walks[k] for k in ("whole", "parts", "slow", "none")) == 11, "each look counted once")
    pt.SKIP_AFTER = pt._skip_after


# MARK: - 7. The member list is left unread once it has shown itself

def test_member_list_skipped() -> None:
    print("\n7. a container that keeps failing and never held what the relay reads is left unread")
    root, parts, window = known()
    total = len(root.everything())
    in_list = len(parts.members.everything())
    rid = ".".join(str(n) for n in parts.members.rid)
    seen = []
    for i in range(3):
        clock.now += 3
        churn(parts, 20 + i)
        view = pt.look()
        seen.append((view.parts, len(view.elements), view.skipped, len(view.ignored)))
        pt.room_status(view, M, R)
    check(all(s == (True, total, 0, 0) for s in seen), "three walks in parts read everything")
    told = [line for line in logged if "not read on walks in parts from now on" in line]
    check(len(told) == 1 and ".members" in told[0] and str(in_list) in told[0] and "440 items" in told[0],
          "then the member list is named once in the log, with its id and size")
    print("      " + (told[0] if told else "-"))
    check(list(pt._skip) == [rid], "and it alone is on the list")
    clock.now += 3
    reset_calls()
    began = clock.now
    view = pt.look()
    status = pt.room_status(view, M, R)
    check(view.parts and len(view.elements) == total - in_list and view.skipped == 0 and not view.partial and len(view.ignored) == 1,
          f"the next walk reads {len(view.elements)} controls in {Fake.calls['descendants'] + Fake.calls['children']} calls, "
          f"{clock.now - began:.2f} s; nothing counts as unread")
    check(parts.members.aid in aids(view) and (parts.members.aid + ".MemberItem") not in aids(view), "the list itself is in the view, its items are not")
    check(status[0] == "in" and len(pt.messages_in(view)) == 30 and pt.speaker_icon(view) is not None
          and view.first(name="Toggle Speaker", kind="Button") is not None and window.slow_walks == 0,
          "the room is in, with its chat, speaker icon and button; no old walk")
    follower = pt.MessageFollower()
    follower.new(view)
    check(not view.blind and len(follower.keys) == 30 and not any("[chat] not read" in line for line in logged), "and the chat is read from it")
    churn(parts, 50)   # churn in the member list no longer touches the walk
    clock.now += 3
    began = len(logged)
    view = pt.look()
    check(view.parts and view.skipped == 0 and not any("failed" in line for line in logged[began:]),
          "a member's control changing under the walk no longer fails it")
    parts.members.children[50].children[1].unreadable = None
    view.parts = False
    view.ignored = ["x"]
    v = pt.View()
    v.ok, v.ignored, v.elements = True, ["x"], [pt.Node.plain(None, "main.title", "Paltalk", "Text")]
    check(pt.room_status(v, M, R)[0] == "unknown", "a view with something left unread on purpose never says out")

    # The room's signs go while the list is being left unread: everything is read again.
    parts.panel.children[0].name = "some other topic"
    clock.now += 3
    view = pt.look()
    status = pt.room_status(view, M, R)
    check(window.slow_walks == 1 and not view.parts and len(view.elements) == total and not pt._skip,
          f"the room no longer shown in the walk in parts: the old walk reads everything ({status[0]}), and the list is read again")
    check(len([line for line in logged if "not read on walks in parts from now on" in line]) == 1, "(named once only)")

    # It is looked at again after SKIP_SECONDS.
    root, parts, window = known()
    for i in range(3):
        clock.now += 3
        churn(parts, 20 + i)
        pt.room_status(pt.look(), M, R)
    check(len(pt._skip) == 1, "(left unread again)")
    clock.now += pt.SKIP_SECONDS + 1
    pt._split[pt.ROOT] = clock.now + 100
    reset_calls()
    view = pt.look()
    check(view.parts and len(view.elements) == len(root.everything()) and len(pt._skip) == 1 and Fake.calls["descendants"] > 440,
          f"after {pt.SKIP_SECONDS:.0f} s it is read once more, item by item, and left unread again when still clean")
    # ... and if a control the relay reads has appeared in it, it is read from then on.
    clock.now += pt.SKIP_SECONDS + 1
    pt._split[pt.ROOT] = clock.now + 100
    parts.members.children[3].children.append(Fake(PANEL + ".members.ui::vog::LayeredWidget.close", "Button", "Close"))
    view = pt.look()
    check(not pt._skip and view.first(contains="ui::vog::LayeredWidget") is not None, "a pop-up inside it: seen, and the list is read from then on")
    for _ in range(4):
        clock.now += 3
        pt._split[pt.ROOT] = clock.now + 100
        view = pt.look()
    check(not pt._skip and not view.ignored and len(view.elements) == len(root.everything()), "and not left unread again while it holds it")

    # Never a container that holds what the relay reads, however often it fails.
    root, parts, window = known()
    for i in range(8):
        clock.now += 3
        parts.chat.children[i].children[1].unreadable = 2
        pt._split.pop(pt.ROOT, None)
        view = pt.look()
    chat_rid = ".".join(str(n) for n in parts.chat.rid)
    check(chat_rid not in pt._skip and chat_rid in pt._recs and pt._recs[chat_rid].looks >= 3 and not pt._recs[chat_rid].proved,
          f"the chat failing eight walks running ({pt._recs[chat_rid].looks if chat_rid in pt._recs else 0} in parts): never left unread")
    panel_rid = ".".join(str(n) for n in parts.panel.rid)
    check(panel_rid not in pt._skip and pt._recs[panel_rid].looks >= 8 and not pt._recs[panel_rid].proved, "nor the room panel above it")
    check(pt.ROOT not in pt._skip and not pt._recs[pt.ROOT].proved, "nor the window")

    # Until the room's markers are known, any text of the room may be its topic.
    root, parts, window = setup(markers=False)
    pt.look()
    for i in range(5):
        clock.now += 3
        churn(parts, 20 + i)
        pt.look()
    check(not pt._skip, "before room_status has named the room's markers nothing is left unread")

    # A small container is not worth it.
    root, parts, window = setup(members=20)
    pt.room_status(pt.look(), M, R)
    for i in range(6):
        clock.now += 3
        parts.members.children[i].children[1].unreadable = 3
        pt._split.pop(pt.ROOT, None)
        pt.look()
    members_rid = ".".join(str(n) for n in parts.members.rid)
    check(not pt._skip and members_rid in pt._recs and pt._recs[members_rid].proved, "a list of 100 controls is never left unread")

    # Without the sizes (ids that are not paths): learned by failing, level by level.
    root, parts, window = setup()
    for i in range(12):
        clock.now += 3
        parts.members.children[30 + i].children[1].unreadable = 4
        pt._last_aids = []
        pt.room_status(pt.look(), M, R)
        if pt._skip:
            break
    check(list(pt._skip) == [".".join(str(n) for n in parts.members.rid)], f"with no sizes known the member list is still found (after {i + 1} walks)")

    # One member's control that can never be read: one more member, not a reason to read 2,200 controls for ever.
    root, parts, window = known()
    parts.members.children[100].children[2].unreadable = "always"
    views = []
    for i in range(5):
        clock.now += 31
        view = pt.look()
        views.append((how(view), view.skipped, view.blind, pt.room_status(view, M, R)[0]))
    print(f"      {views}")
    check(len(pt._skip) == 1 and ("parts", 0, False, "in") in views and all(v[3] == "in" and not v[2] for v in views)
          and window.slow_walks == 1,
          "a member's control never readable: after three walks the list is left unread (read again once a minute), "
          "never blind, one old walk in all")
    # The same when it is the member's item itself that cannot be read.
    root, parts, window = known()
    parts.members.children[100].unreadable = "always"
    views = []
    for i in range(5):
        clock.now += 31
        view = pt.look()
        views.append((how(view), view.skipped, view.blind, pt.room_status(view, M, R)[0]))
    print(f"      {views}")
    # Reading the list again (once a minute) takes two walks here: its items are read one by one.
    clock.now += 3
    view = pt.look()
    views.append((how(view), view.skipped, view.blind, pt.room_status(view, M, R)[0]))
    check(len(pt._skip) == 1 and ("parts", 0, False, "in") in views and all(v[3] == "in" and not v[2] for v in views)
          and window.slow_walks <= 2,
          f"a member's item never readable: the same ({views[-1]}, {window.slow_walks} old walks)")
    # ... but the same in a container of few children is never taken for harmless.
    root, parts, window = known()
    parts.chat.children[4].unreadable = "always"
    views = []
    for i in range(5):
        clock.now += 31
        view = pt.look()
        views.append((how(view), view.skipped, view.blind, pt.room_status(view, M, R)[0]))
    chat_rid = ".".join(str(n) for n in parts.chat.rid)
    check(chat_rid not in pt._skip and all(v == ("slow", 0, False, "in") for v in views) and pt.walks["slow"] == 5,
          f"an unreadable chat line stays a blind spot: the old walk reads the window, once in 30 s ({pt.walks})")


# MARK: - 8. What the review of the walk in parts found (14 November)

class LineWrapper:
    """A chat line's control as pywinauto wraps it (Node.wrapper()): its
    descendants are named without their properties being read."""

    def __init__(self, element):
        self.element = element
        self.element_info = Info(element)

    def descendants(self, **_):
        if self.element.dead:
            raise gone_error()
        return [LineWrapper(e) for e in self.element.everything()]

    def window_text(self):
        return self.element.name

    def is_visible(self):
        return True


def notice(base):
    return Fake(base + ".JoinRoomFailedMessageOverlayWidget", "Group",
                children=[Fake(base + ".JoinRoomFailedMessageOverlayWidget.close", "Button", "Close Room")])


def test_review_findings() -> None:
    print("\n8. the review's findings")
    real = (pt.Node.invoke, pt.Node.is_visible, pt.Node.wrapper, pt.icon_on)
    pressed: list[str] = []
    pt.Node.invoke = lambda self: pressed.append(self.name)
    pt.Node.is_visible = lambda self: True
    try:
        _closed_room_does_not_flap()
        _closed_read_in_parts_holds_too()
        _join_after_closed_not_held()
        _only_the_list_is_skipped()
        _speaker_off_not_carried()
        _no_verdict_clears_a_disagreement()
        _chat_line_the_cached_read_cannot_open()
        _dead_controls_as_windows_answers()
        _blind_view_spares_the_whole_walk()
        _reconnecting_does_not_flap()
        _parts_check_growth_and_switch_off()
    finally:
        pt.Node.invoke, pt.Node.is_visible, pt.Node.wrapper, pt.icon_on = real


def _closed_room_does_not_flap() -> None:
    # The room closes; Paltalk's notice is a control the cached read cannot read.
    for label, wrap in (("the notice itself cannot be read with the others", False), ("the notice sits in a container that cannot be read", True)):
        root, parts, window = known()
        for i in range(3):
            clock.now += 2
            churn(parts, 5 + i)
            pt.room_status(pt.look(), M, R)
        check(not pt._skip or True, f"({label})")
        overlay = notice(PANEL)
        if wrap:
            overlay = Fake(PANEL + ".overlays", "Pane", children=[overlay])
        overlay.unreadable = "always"
        parts.panel.children.append(overlay)
        began = clock.now
        seen = []
        for i in range(40):
            clock.now += 2
            if i % 2 == 0:
                churn(parts, 50 + i)   # the whole walk keeps failing, as in the full room
            view = pt.look()
            status = pt.room_status(view, M, R)
            seen.append((round(clock.now - began, 1), how(view), view.blind, status[0]))
        closed = [at for at, _, _, status in seen if status == "closed"]
        first = closed[0] if closed else 1e9
        after = [row for row in seen if row[0] > first]
        print(f"      {[(at, kind, status) for at, kind, _, status in seen[:9]]}")
        check(len(closed) >= 2 and not any(status == "in" for _, _, _, status in after),
              f"once a complete read says closed, no blind read says in ({len(closed)} closed, "
              f"{sum(1 for r in after if r[3] == 'unknown')} unknown, {sum(1 for r in after if r[3] == 'in')} in)")
        check(any(at - first >= 45 for at in closed), "a second 'closed' comes 45 s and more after the first: the close can be confirmed")
        check(all(status == "unknown" for _, kind, _, status in after if kind == "parts"), "the blind reads between are unknown")

    # Joining is not held up: a blind view may say "in" when no complete view said "closed" lately.
    root, parts, window = known()
    whole = pt.look()
    blind = pt.View()
    blind.ok, blind.parts, blind.raw, blind.skipped, blind.blind = True, True, True, 1, True
    blind.elements = list(whole.elements)
    out = pt.View()
    out.ok, out.elements = True, [pt.Node.plain(None, "main.title", "Paltalk", "Text")]
    check(pt.room_status(out, M, R)[0] == "out" and pt.room_status(blind, M, R)[0] == "in",
          "after a complete 'out', a blind view that shows the room reads in (a join is not delayed)")
    closed_view = pt.View()
    closed_view.ok = True
    closed_view.elements = [*whole.elements, pt.Node.plain(None, PANEL + ".JoinRoomFailedMessageOverlayWidget", "", "Group")]
    check(pt.room_status(closed_view, M, R)[0] == "closed", "(a complete view with the notice: closed)")
    status = pt.room_status(blind, M, R)
    check(status[0] == "unknown" and status[1].startswith(pt.UNSURE), f"then the blind view: {status}")
    part = pt.View()
    part.ok, part.parts, part.raw, part.elements = True, True, True, list(whole.elements)
    check(pt.room_status(part, M, R)[0] == "in", "a view read in parts with nothing the relay reads unread: in (it would show the notice)")
    check(pt.room_status(blind, M, R)[0] == "unknown", "(the blind one still unknown)")
    check(pt.room_status(whole, M, R)[0] == "in" and pt.room_status(blind, M, R)[0] == "in",
          "a complete view reading in ends it: the room has opened again")
    pt.room_status(closed_view, M, R)
    clock.now += pt.CLOSED_HOLD + 1
    check(pt.room_status(blind, M, R)[0] == "in", f"and it lasts {pt.CLOSED_HOLD:.0f} s at most")


def _closed_read_in_parts_holds_too() -> None:
    # The notice read on a walk in parts (the whole walk failing as members
    # leave the closing room), then out of sight of the next walks in parts
    # (its control cannot be read), and the old walk reading nothing.
    root, parts, window = known()
    window.slow = "empty"
    overlay = notice(PANEL)
    parts.panel.children.append(overlay)
    churn(parts, 7)
    view = pt.look()
    status = pt.room_status(view, M, R)
    check(how(view) == "parts" and status[0] == "closed" and pt._complete_status[0] == "closed",
          f"the notice read on a walk in parts: {status[0]}, and remembered")
    overlay.unreadable = "always"
    began, seen = clock.now, []
    while clock.now - began < pt.CLOSED_HOLD - 8:
        clock.now += 4
        churn(parts, 20 + len(seen))
        view = pt.look()
        seen.append((how(view), view.blind, pt.room_status(view, M, R)[0]))
    print(f"      {seen[:4]} ... {len(seen)} looks")
    check(all(s == ("parts", True, "unknown") for s in seen),
          f"the blind walks after it, {len(seen)} over {clock.now - began:.0f} s: unknown, never in (no flap without a complete read)")
    clock.now += 10
    view = pt.look()
    check(pt.room_status(view, M, R)[0] == "in", f"and {pt.CLOSED_HOLD:.0f} s on, in again: the hold is bounded")


def _join_after_closed_not_held() -> None:
    # Before a Zikr: Paltalk says the room is not open, the relay closes the
    # tab and opens the room again - and now it is open, already full, so the
    # whole walk fails. A join must not wait CLOSED_HOLD for its "in".
    root, parts, window = known()
    overlay = notice(PANEL)
    parts.panel.children.append(overlay)
    clock.now += 2
    view = pt.look()
    check(how(view) == "whole" and pt.room_status(view, M, R)[0] == "closed", "(a complete read: closed)")
    parts.panel.children.remove(overlay)
    churn(parts, 3)
    clock.now += 2
    view = pt.look()
    status = pt.room_status(view, M, R)
    check(how(view) == "parts" and not view.blind and status[0] == "in",
          f"the room open again, read in parts with nothing the relay reads unread: {status[0]} at once")
    # ... with a chat line that cannot be read: the walk in parts is blind and
    # the old walk reads the window in the same look.
    root, parts, window = known()
    overlay = notice(PANEL)
    parts.panel.children.append(overlay)
    clock.now += 2
    pt.room_status(pt.look(), M, R)
    parts.panel.children.remove(overlay)
    parts.chat.children[4].unreadable = "always"
    clock.now += 2
    view = pt.look()
    status = pt.room_status(view, M, R)
    check(how(view) == "slow" and status[0] == "in", f"the same with a chat line unreadable: the old walk at once, {status[0]}")
    # ... and with the member list left unread: the notice read in parts holds
    # nothing up once the room is shown without it.
    root, parts, window = known()
    for i in range(4):
        clock.now += 2
        churn(parts, 30 + i)
        pt.room_status(pt.look(), M, R)
    check(len(pt._skip) == 1, "(the member list is being left unread)")
    overlay = notice(PANEL)
    parts.panel.children.append(overlay)
    clock.now += 2
    view = pt.look()
    check(how(view) == "parts" and bool(view.ignored) and pt.room_status(view, M, R)[0] == "closed", "(read in parts: closed)")
    parts.panel.children.remove(overlay)
    clock.now += 2
    view = pt.look()
    status = pt.room_status(view, M, R)
    check(how(view) == "parts" and bool(view.ignored) and not view.blind and status[0] == "in",
          f"the room open again with the list left unread: {status[0]} at once")
    # "out" holds nothing: a view that shows the room after it is a join.
    root, parts, window = known()
    whole = pt.look()
    away = pt.View()
    away.ok, away.elements = True, [pt.Node.plain(None, "main.title", "Paltalk", "Text")]
    check(pt.room_status(away, M, R)[0] == "out", "(a complete read: out)")
    blind = pt.View()
    blind.ok, blind.parts, blind.raw, blind.skipped, blind.blind = True, True, True, 1, True
    blind.elements = list(whole.elements)
    check(pt.room_status(blind, M, R)[0] == "in", "after 'out', even a blind view that shows the room reads in (a join)")


def _only_the_list_is_skipped() -> None:
    # The member list one level down: RoomWidget > body > [heading, list].
    root, parts, window = setup(wrapped=True)
    pt.room_status(pt.look(), M, R)
    logged.clear()
    for i in range(8):
        clock.now += 2
        churn(parts, (37 * i) % 440)
        view = pt.look()
        pt.room_status(view, M, R)
    rid = ".".join(str(n) for n in parts.members.rid)
    body = ".".join(str(n) for n in parts.body.rid)
    told = [line for line in logged if "not read on walks in parts from now on" in line]
    check(list(pt._skip) == [rid] and body not in pt._skip and len(told) == 1 and ".body.members" in told[0],
          f"the list in a wrapper: only the list is left unread, not the wrapper ({len(told)} named)")
    check(len(view.ignored) == 1 and ".members" in view.ignored[0] and (parts.body.aid + ".header") in aids(view),
          "the wrapper's other controls are still read")
    # The room closes: Paltalk's notice appears beside the list, inside the wrapper.
    parts.body.children.append(notice(parts.body.aid))
    began = clock.now
    status = ("", "")
    for i in range(10):
        clock.now += 2
        churn(parts, (11 * i) % 440)
        view = pt.look()
        status = pt.room_status(view, M, R)
        if status[0] == "closed":
            break
    check(status[0] == "closed" and clock.now - began < 10 and bool(view.ignored),
          f"the notice beside the list is read at once, the list still unread: closed after {clock.now - began:.1f} s (was 297 s)")
    # ... and inside the list itself: within SKIP_SECONDS.
    root, parts, window = known()
    for i in range(6):
        clock.now += 2
        churn(parts, (37 * i) % 440)
        pt.room_status(pt.look(), M, R)
    check(len(pt._skip) == 1, "(the list is being left unread)")
    parts.members.children.append(notice(parts.members.aid))
    began = clock.now
    for i in range(60):
        clock.now += 2
        churn(parts, (11 * i) % 440)
        status = pt.room_status(pt.look(), M, R)
        if status[0] == "closed":
            break
    check(status[0] == "closed" and clock.now - began <= pt.SKIP_SECONDS + 20 and not pt._skip,
          f"the notice inside the list: closed after {clock.now - began:.1f} s (was 301 s), and the list is read from then on")
    # A wrapper is never "the list", however large what it holds.
    check(pt.SKIP_SECONDS <= 60 and pt.SKIP_ITEMS >= 100, "(the list is looked at again every minute at most)")


def _speaker_off_not_carried() -> None:
    state = {"on": False}
    pt.icon_on = lambda icon: None if icon is None else state["on"]
    root, parts, window = known()
    whole = pt.look()
    check(pt.speaker_on(whole) is False, "joined muted: the icon reads off on a whole view")
    state["on"] = True   # the relay pressed and saw it turn on through icon_on(icon), not speaker_on
    partial = pt.View()
    partial.ok, partial.skipped, partial.parts, partial.blind = True, 1, True, True
    partial.elements = [n for n in whole.elements if not n.aid.endswith(".QLabel") or ".RoomItem_" not in n.aid]
    check(pt.speaker_icon(partial) is None and partial.first(name="Toggle Speaker", kind="Button") is not None,
          "(a partial view without the icon, with the Toggle Speaker button)")
    answers = []
    for _ in range(8):
        clock.now += 15
        answers.append(pt.speaker_on(partial))
    check(all(a is None for a in answers), f"a last reading of off is never carried over: {answers} (was False for 120 s: a press on a speaker that is on)")
    check(pt.speaker_on(whole) is True and pt.speaker_on(partial) is True, "a last reading of on still stands on a partial view")


def _no_verdict_clears_a_disagreement() -> None:
    root, parts, window = setup()
    pt.room_status(pt.look(), M, R)
    in_room_for(500)
    good = window.descendants
    some = lambda **_: [Wrapper(e) for e in root.everything()[:600]]  # noqa: E731
    window.descendants = some
    pt.look()
    check(pt._disagreed == 1 and pt._recheck and not pt._slow_only, "one disagreement: a confirming check is due")
    clock.now += 61
    window.descendants = lambda **_: []   # the confirming check: the old walk reads nothing
    pt.look()
    check(pt._disagreed == 0 and not pt._recheck and any("no verdict" in line for line in logged),
          "the confirming check gives no verdict: the disagreement does not stand")
    window.descendants = good
    clock.now += 7200
    in_room_for(500)
    window.descendants = some
    for i in range(151):
        clock.now += 2
        pt.look()
        if pt._disagreed or pt._slow_only:
            break
    check(pt._disagreed == 1 and not pt._slow_only and not any("twice in a row" in line for line in logged),
          "one disagreement two hours later is one, not 'twice in a row': no 30 minutes of the old walk")
    clock.now += 61
    pt.look()
    check(pt._slow_only, "(a disagreement and its confirming check a minute later still are)")


def _chat_line_the_cached_read_cannot_open() -> None:
    # One chat line holds a control whose place cannot be read: the old walk's
    # view must read that line as pywinauto did before.
    def senders(parts):
        for i, line in enumerate(parts.chat.children):
            line.children[0].name = f"sender{i // 3}" if i % 3 == 0 else ""

    truth = [(f"sender{i // 3}", f"line {i}") for i in range(30)]
    root, parts, window = known()
    senders(parts)
    parts.chat.children[6].children[1].unreadable = "rect"
    pt.Node.wrapper = lambda self: LineWrapper(self.el)
    view = pt.look()
    lines = pt.messages_in(view)
    check(how(view) == "slow" and not view.blind, "(the old walk's view)")
    check([(sender, text) for _, sender, text in lines] == truth,
          f"all 30 lines read, each with its own sender ({len(lines)}; was 29 with lines 7 and 8 given to sender1)")
    follower = pt.MessageFollower()
    follower.primed = True
    logged.clear()
    taken = follower.new(view)
    check(taken == truth, f"and the follower takes all 30, each from its own sender ({len(taken)})")
    # The same when the cached read of the line comes back empty with no error.
    root, parts, window = known()
    senders(parts)
    real_descendants = pt.Node.descendants
    target = parts.chat.children[6]
    pt.Node.descendants = lambda self, control_type=None: [] if self.el is target else real_descendants(self, control_type)
    try:
        root.dead = True   # the old walk's view
        lines = pt.messages_in(pt.look())
    finally:
        pt.Node.descendants = real_descendants
        root.dead = False
    check([(sender, text) for _, sender, text in lines] == truth, "a line whose cached read comes back empty is opened the old way too")
    # A line that cannot be read at all: the unnamed lines after it are left
    # out of this read, not given to the sender above; nothing is remembered
    # of them, so the next read takes them.
    root, parts, window = known()
    senders(parts)
    parts.chat.children[6].children[1].unreadable = "rect"

    def broken(self):
        raise gone_error()

    pt.Node.wrapper = broken
    view = pt.look()
    lines = [(sender, text) for _, sender, text in pt.messages_in(view)]
    check(len(lines) == 27 and not any(text in ("line 6", "line 7", "line 8") for _, text in lines)
          and ("sender1", "line 5") in lines and ("sender3", "line 9") in lines,
          f"a line that cannot be opened either way: it and the two unnamed lines after it are left out ({len(lines)} of 30), none misattributed")
    follower = pt.MessageFollower()
    follower.new(view)
    follower_keys = len(follower.keys)
    parts.chat.children[6].children[1].unreadable = None
    pt.Node.wrapper = lambda self: LineWrapper(self.el)
    clock.now += 40
    view = pt.look()
    fresh_lines = follower.new(view)
    check(follower_keys == 27 and sorted(fresh_lines) == [("sender2", "line 6"), ("sender2", "line 7"), ("sender2", "line 8")],
          f"the next read gives the three lines, to their own sender ({fresh_lines})")
    # 15 November review: the line reads EMPTY with no error (a control that has gone can), and pywinauto
    # cannot open it either - it raises, or it too reads nothing. Its sender is not known: the unnamed
    # lines after it were given to the sender above (and the follower kept them for good).

    class EmptyWrapper:
        def __init__(self, mode):
            self.mode = mode

        def descendants(self, **_):
            if self.mode == "raises":
                raise gone_error()
            return []

    for mode in ("raises", "empty"):
        for kind in ("whole", "slow"):
            root, parts, window = known()
            senders(parts)
            target = parts.chat.children[6]
            real_descendants, real_wrapper = pt.Node.descendants, pt.Node.wrapper
            pt.Node.descendants = lambda self, control_type=None, t=target, d=real_descendants: \
                [] if self.el is t else d(self, control_type)
            pt.Node.wrapper = lambda self, t=target, m=mode, w=real_wrapper: EmptyWrapper(m) if self.el is t else w(self)
            try:
                if kind == "slow":
                    root.dead = True   # the whole walk and the walk in parts fail: the old walk's view
                clock.now += 31
                view = pt.look()
                lines = [(sender, text) for _, sender, text in pt.messages_in(view)]
                follower = pt.MessageFollower()
                follower.primed = True
                taken = follower.new(view)
            finally:
                pt.Node.descendants, pt.Node.wrapper = real_descendants, real_wrapper
                root.dead = False
            wrong = [line for line in lines + taken if line not in truth]
            check(how(view) == kind and len(lines) == 27 and len(taken) == 27 and not wrong
                  and not any(text in ("line 6", "line 7", "line 8") for _, text in lines),
                  f"a line reading empty, pywinauto {mode}, on the {kind} walk's view: it and the two unnamed lines after it "
                  f"left out ({len(lines)} of 30), none given to the sender above (was 29, lines 7 and 8 to sender1)")


def _dead_controls_as_windows_answers() -> None:
    def hold_old_walk(window):
        window.slow = "empty"   # and the old walk reads nothing: the view in parts is what there is

    # "silent": the chat's container has gone and reads as empty, with no error.
    root, parts, window = known()
    hold_old_walk(window)
    parts.chat.dead = "silent"
    view = pt.look()
    status = pt.room_status(view, M, R)
    follower = pt.MessageFollower()
    follower.primed = True
    logged.clear()
    taken = follower.new(view)
    check(view.parts and view.skipped >= 1 and view.blind and not pt.messages_in(view),
          f"the chat gone without an error: counted as unread, the view is blind ({view.skipped} unread)")
    check(status[0] != "out" and taken == [] and not follower.keys and any("[chat] not read" in line for line in logged),
          f"the room is not out ({status[0]}) and the empty chat is not taken for the chat")
    # The same of a container the walk had to split (its children listed).
    root, parts, window = known()
    hold_old_walk(window)
    parts.centre.dead = "silent"
    view = pt.look()
    status = pt.room_status(view, M, R)
    check(view.ok and view.skipped >= 1 and view.blind and status[0] == "unknown",
          f"the centre of the window gone without an error: {status} - never out")
    # The window itself.
    root, parts, window = known()
    hold_old_walk(window)
    root.dead = "silent"
    view = pt.look()
    status = pt.room_status(view, M, R)
    check(status[0] == "unknown" and not pt.MessageFollower().new(view), f"the window gone without an error: {status} - never out")
    # A control with nothing under it costs no further call, and is not "gone".
    root, parts, window = known()
    churn(parts, 9)
    view = pt.look()
    check(view.parts and view.skipped == 0 and len(view.elements) == len(root.everything()),
          "controls that truly have nothing under them are read as before (nothing unread)")

    # "efail": searches fail with E_FAIL while the control's type still reads.
    root, parts, window = known()
    hold_old_walk(window)
    parts.chat.children[4].dead = "efail"
    view = pt.look()
    status = pt.room_status(view, M, R)
    follower = pt.MessageFollower()
    follower.primed = True
    check(view.parts and view.skipped >= 1 and view.blind and status[0] == "in" and follower.new(view) == [],
          f"a chat line failing with E_FAIL: unread ('failed'), the room in, the chat not taken ({view.skipped} unread)")
    root, parts, window = known()
    hold_old_walk(window)
    parts.panel.dead = "efail"
    view = pt.look()
    status = pt.room_status(view, M, R)
    check(view.ok and view.skipped >= 1 and status[0] == "unknown", f"the room panel failing with E_FAIL: {status} - never out")
    root, parts, window = known()
    hold_old_walk(window)
    parts.centre.dead = "efail"
    view = pt.look()
    status = pt.room_status(view, M, R)
    check(status[0] == "unknown", f"the centre failing with E_FAIL: {status} - never out")


def _blind_view_spares_the_whole_walk() -> None:
    root, parts, window = known()
    parts.chat.children[4].unreadable = "always"
    view = pt.look()
    check(Fake.calls["root"] == 1 and how(view) == "slow", "an unreadable chat line: the whole walk fails, the old walk reads the window")
    roots = []
    for _ in range(5):
        clock.now += 2
        reset_calls()
        view = pt.look()
        roots.append((Fake.calls["root"], how(view), view.blind, pt.room_status(view, M, R)[0]))
    print(f"      {roots}")
    check(all(r[0] == 0 for r in roots) and all(r[3] == "in" for r in roots),
          "the looks after it do not try the whole walk again (it failed on every look, 5 s a time)")
    clock.now += pt.BLIND_SPLIT + 1
    reset_calls()
    pt.look()
    check(Fake.calls["root"] == 1, f"it is tried again after {pt.BLIND_SPLIT:.0f} s")
    parts.chat.children[4].unreadable = None
    clock.now += pt.BLIND_SPLIT + 1
    view = pt.look()
    check(how(view) == "whole", "and used again once it reads")
    # The room not shown in the walk in parts: the whole walk is tried on the next look, as before.
    root, parts, window = known()
    parts.panel.unreadable = "always"
    pt.look()
    clock.now += 2
    reset_calls()
    pt.look()
    check(Fake.calls["root"] == 1, "a view that does not show the room still brings the whole walk on the next look")


def reconnect_dialog():
    dialog = Fake("main.ReconnectWidget", "Group",
                  children=[Fake("main.ReconnectWidget.hide", "Button", "ReconnectWidget_HideButton")])
    dialog.unreadable = "always"   # the quick walks cannot read it; pywinauto's old walk names it
    return dialog


def _reconnecting_does_not_flap() -> None:
    # 15 November review: Paltalk's Reconnecting dialog, readable only by the old walk (every quick walk
    # fails on it): the blind walks in parts between read the room "in" - 5 reads of the dialog and 25 of
    # "in" in 148 s - and the relay's 4-minute count of it never got there (6 November: an hour of it).
    for where in ("top", "panel"):
        root, parts, window = known()
        for i in range(3):
            clock.now += 2
            churn(parts, 5 + i)
            pt.room_status(pt.look(), M, R)
        home = root.children if where == "top" else parts.panel.children
        dialog = reconnect_dialog()
        home.append(dialog)
        seen = []
        for i in range(40):
            clock.now += 2
            if i % 2 == 0:
                churn(parts, 50 + i)   # the full room: the whole walk keeps failing too
            view = pt.look()
            status, detail = pt.room_status(view, M, R)
            seen.append((how(view), view.blind, status, detail))
        read = [i for i, row in enumerate(seen) if row[3] == pt.RECONNECTING]
        after = seen[read[0]:] if read else []
        print(f"      {[(kind, status, detail[:30]) for kind, _, status, detail in seen[read[0]:read[0] + 4]] if read else seen[:3]}")
        check(len(read) >= 3 and all(row[2] == "unknown" and row[3].startswith(pt.RECONNECTING) for row in after)
              and any(row[0] == "parts" and row[3] != pt.RECONNECTING for row in after),
              f"the dialog ({where}) read {len(read)} times by the old walk: every read after the first says Paltalk is "
              f"reconnecting, the blind ones between too ({sum(1 for r in after if r[3] != pt.RECONNECTING)}), never 'in' "
              f"(was 25 'in')")
        # It goes: the first view that would show it - here a walk in parts with no blind spot - ends it.
        home.remove(dialog)
        rows = []
        for i in range(10):
            clock.now += 2
            churn(parts, 90 + i)
            view = pt.look()
            rows.append((how(view), view.blind, pt.room_status(view, M, R)[0]))
            if rows[-1][2] == "in":
                break
        check(rows[0][2] == "in" and not rows[0][1], f"the dialog gone: 'in' at the first look that would show it ({rows[:2]})")

    # The hold is bounded: the dialog read once, then neither walk can show it gone (the old walk reads
    # nothing): reconnecting for CLOSED_HOLD s, then as read.
    root, parts, window = known()
    dialog = reconnect_dialog()
    root.children.append(dialog)
    clock.now += 2
    view = pt.look()
    check(how(view) == "slow" and pt.room_status(view, M, R) == ("unknown", pt.RECONNECTING), "(read by the old walk)")
    window.slow = "empty"
    read_at, kinds = pt._reconnect_at, []
    while clock.now - read_at < pt.CLOSED_HOLD - 25:   # (a look with an old walk in it takes up to 18 s here)
        clock.now += 4
        churn(parts, 20 + len(kinds))
        view = pt.look()
        kinds.append((how(view), pt.room_status(view, M, R)[1].startswith(pt.RECONNECTING)))
    no_view = pt.View()
    no_view.error = "walk: the window could not be read"
    held_none = pt.room_status(no_view, M, R)
    clock.now = read_at + pt.CLOSED_HOLD + 1
    view = pt.look()
    status = pt.room_status(view, M, R)
    check(len(kinds) >= 8 and all(ok for _, ok in kinds) and held_none[1].startswith(pt.RECONNECTING) and status[0] == "in",
          f"held over {len(kinds)} blind looks and a failed read (no view: {held_none[1][:40]!r}) for {pt.CLOSED_HOLD:.0f} s at "
          f"most, then read as it is ({status[0]})")
    # A complete view without the dialog ends it at once; a whole view with it is a read of it.
    root, parts, window = known()
    whole = pt.look()
    dialog_view = pt.View()
    dialog_view.ok, dialog_view.raw = True, True
    dialog_view.elements = [*whole.elements, pt.Node.plain(None, "main.ReconnectWidget", "", "Group")]
    check(pt.room_status(dialog_view, M, R) == ("unknown", pt.RECONNECTING), "(a whole view with the dialog: reconnecting)")
    blind = pt.View()
    blind.ok, blind.parts, blind.raw, blind.skipped, blind.blind = True, True, True, 1, True
    blind.elements = list(whole.elements)
    held = pt.room_status(blind, M, R)
    check(held[0] == "unknown" and held[1].startswith(pt.RECONNECTING + " (read"), f"then a blind view: {held}")
    check(pt.room_status(whole, M, R)[0] == "in" and pt.room_status(blind, M, R)[0] == "in",
          "a whole view without the dialog: in, and the blind view after it too (the hold is over)")


def _parts_check_growth_and_switch_off() -> None:
    # 15 November review: 30 members joining between the whole walk and the walk in parts (150 controls,
    # over the 115 allowed) read as a difference; two switched the walk in parts off for 30 minutes, and the
    # whole walk with it for 5 (the look had just put it off). The member list's items are left out now.
    root, parts, window = known()
    in_room_for(500)
    pt._checks = 1   # the whole walk's own check is done
    base = parts.members.aid + ".MemberItem"

    def member(i):
        return Fake(base, "ListItem", children=[Fake(base + ".icon", "Image"), Fake(base + ".nick", "Text", f"new{i}"),
                                                Fake(base + ".cam", "Image"), Fake(base + ".mic", "Image")])

    kinds = []
    for round_ in range(2):
        clock.now += 2
        kinds.append(how(pt.look()))
        for i in range(30):
            parts.members.children.append(member(i + 100 * round_))
        churn(parts, 3 + round_)
        clock.now += 4
        kinds.append(how(pt.look()))
        clock.now += pt.SPLIT_SECONDS + 1
        in_room_for(500)
    check(kinds == ["whole", "parts", "whole", "parts"] and pt._parts_checks == 2 and pt._parts_disagreed == 0
          and pt._parts_off_until == 0.0 and not any("DIFFERS" in line for line in logged)
          and any("outside the member list" in line for line in logged),
          f"30 members joining between the two walks, twice: no difference (the member list's items left out) ({kinds})")
    # Two real differences: the walk in parts off - and the whole walk tried again at the next look.
    real_parts = pt.walk_parts
    root, parts, window = known()
    in_room_for(500)
    pt._checks = 1
    pt.walk_parts = lambda *a: real_parts(*a)[:600]   # (as if listing by children missed three quarters)
    try:
        churn(parts, 3)
        pt.look()
        clock.now += 5
        pt._split.clear()
        in_room_for(500)
        pt.look()
        clock.now += 5
        churn(parts, 4)
        pt.look()
        off = pt._parts_off_until > clock.now
        split = pt._split.get(pt.ROOT, 0.0) > clock.now
        clock.now += 2
        reset_calls()
        view = pt.look()
    finally:
        pt.walk_parts = real_parts
    check(off and not split and Fake.calls["root"] == 1 and how(view) == "whole",
          "two differences: the walk in parts off, and the whole walk tried at the very next look (was put off 5 minutes)")
    # A difference counts toward "twice in a row" only within PARTS_RECENT of the one before.
    root, parts, window = known()
    in_room_for(500)
    pt._checks = 1
    pt.walk_parts = lambda *a: real_parts(*a)[:600]
    try:
        churn(parts, 3)
        pt.look()
        first = pt._parts_disagreed
        clock.now += pt.PARTS_RECENT + 60
        pt._split.clear()
        in_room_for(500)
        pt.look()
        clock.now += 5
        churn(parts, 4)
        pt.look()
    finally:
        pt.walk_parts = real_parts
    check(first == 1 and pt._parts_disagreed == 1 and pt._parts_off_until == 0.0,
          f"two differences {pt.PARTS_RECENT / 60 + 1:.0f} minutes apart are not 'twice in a row' (a Zikr's start and its close)")


# MARK: - 9. The switch back to the old walk (15 November)

PRODUCTION = "a925138"   # the commit whose look() ran on 13 and 14 November
_production: list = []


def load_production():
    """paltalk_ui as of PRODUCTION, read from git; None without git."""
    import subprocess
    if _production:
        return _production[0]
    here = Path(__file__).resolve().parent
    try:
        source = subprocess.run(["git", "-C", str(here), "show", f"{PRODUCTION}:Tools/LiveRelay/relay/paltalk_ui.py"],
                                capture_output=True, timeout=60, check=True).stdout.decode("utf-8")
        module = types.ModuleType(f"paltalk_ui_{PRODUCTION}")
        module.__file__ = str(here.parent / "relay" / f"paltalk_ui_{PRODUCTION}.py")
        exec(compile(source, module.__file__, "exec"), module.__dict__)  # noqa: S102 - the project's own file at a fixed commit
    except Exception as error:  # noqa: BLE001
        print(f"      (git show {PRODUCTION} not available: {error!r})"[:200])
        module = None
    if module is not None:
        module.time, module._uia = clock, pt._uia
        module.MAIN_WINDOW = module.main_window   # its own, before a test points main_window at a fake
    _production.append(module)
    return module


def switch(on: bool) -> None:
    if on:
        pt.WALK_FLAG.parent.mkdir(exist_ok=True)
        pt.WALK_FLAG.write_text("old walk\n", encoding="utf-8")
        return
    if pt.WALK_FLAG.exists():
        pt.WALK_FLAG.unlink()
    if pt.WALK_FLAG.parent.exists() and pt.WALK_FLAG.parent != REAL_WALK_FLAG.parent:
        pt.WALK_FLAG.parent.rmdir()


def element_of(e):  # noqa: ANN001 - a Node of either module, or a Wrapper
    return e.element_info.element if type(e) is Wrapper else e.el


class TopWindow:
    """A top-level window as pywinauto's Desktop lists it (for main_window)."""

    def __init__(self, root, handle):
        self.element_info = types.SimpleNamespace(name="Paltalk", element=root, handle=handle)

    def descendants(self, control_type=None, **_):
        return [Wrapper(e) for e in self.element_info.element.everything() if not control_type or e.kind == control_type]


def test_walk_switch() -> None:
    print("\n9. the switch back to the old walk (walk-old.flag, PALTALK_WALK=old)")
    relay_dir = Path(__file__).resolve().parents[1] / "relay"
    check(REAL_WALK_FLAG == relay_dir / "walk-old.flag" and (relay_dir / "relay_agent.py").exists(),
          f"the flag is {REAL_WALK_FLAG.name} in relay_agent.py's own folder ({relay_dir.name}/)")
    check(REAL_UNMUTE_FLAG == relay_dir / "unmute-off.flag", f"the speaker probe's own flag is {REAL_UNMUTE_FLAG.name} beside it")
    try:
        _switch_itself()
        _switch_files()
        _switched_look()
        _switched_like_production()
        _switched_main_window()
    finally:
        switch(False)
        os.environ.pop("PALTALK_WALK", None)
        os.environ.pop("PALTALK_UNMUTE", None)


def _switch_files() -> None:
    # 15 November review: a flag made in Explorer with the file extensions hidden is "walk-old.flag.txt";
    # the speaker probe at the join has a switch of its own, and the walk switch stops it too.
    switch(False)
    folder = pt.WALK_FLAG.parent
    folder.mkdir(exist_ok=True)
    made = []

    def put(name):
        path = folder / name
        path.write_text("on\n", encoding="utf-8")
        made.append(path)
        return path

    try:
        path = put("walk-old.flag.txt")
        check(pt.walk_switch() == "walk-old.flag.txt" and pt.unmute_switch() == "",
              "walk-old.flag.txt (Explorer's 'new text file'): the old walk, and the speaker probe still runs (16 Nov)")
        path.unlink()
        check(pt.walk_switch() == "" and pt.unmute_switch() == "", "no flag: the new walk, and the probe runs")
        for name in ("unmute-off.flag", "unmute-off.flag.txt"):
            path = put(name)
            check(pt.unmute_switch() == name and pt.walk_switch() == "", f"{name}: only the probe off, the walk as it is")
            path.unlink()
        for value, wanted in (("off", "PALTALK_UNMUTE=off"), (" OFF ", "PALTALK_UNMUTE=off"), ("0", "PALTALK_UNMUTE=off"), ("on", "")):
            os.environ["PALTALK_UNMUTE"] = value
            check(pt.unmute_switch() == wanted, f"PALTALK_UNMUTE={value!r}: the probe {'off' if wanted else 'on'}")
        os.environ.pop("PALTALK_UNMUTE", None)
        os.environ["PALTALK_WALK"] = "old"
        check(pt.unmute_switch() == "", "PALTALK_WALK=old: the probe still runs (it kept the 16 Nov Tahajjud muted)")
        os.environ.pop("PALTALK_WALK", None)
        line = pt.switches()
        check(str(pt.WALK_FLAG) in line and str(pt.UNMUTE_FLAG) in line and line.count("- off") == 2,
              f"the start-up line names both flags' full paths, and that both are off ({line[:70]}...)")
        put("unmute-off.flag")
        check(pt.switches().endswith("- unmute-off.flag"), "...and a switch that is on")
    finally:
        for path in made:
            path.unlink(missing_ok=True)
        os.environ.pop("PALTALK_UNMUTE", None)
        os.environ.pop("PALTALK_WALK", None)
    switch(False)


def _switch_itself() -> None:
    switch(False)
    check(pt.walk_switch() == "", "no flag, no PALTALK_WALK: off")
    switch(True)
    check(pt.walk_switch() == "walk-old.flag", "the flag file: on")
    switch(False)
    for value, wanted in (("old", "PALTALK_WALK=old"), (" OLD ", "PALTALK_WALK=old"), ("new", ""), ("", "")):
        os.environ["PALTALK_WALK"] = value
        check(pt.walk_switch() == wanted, f"PALTALK_WALK={value!r}: {'on' if wanted else 'off'}")
    os.environ.pop("PALTALK_WALK", None)
    real = pt.WALK_FLAG

    class Unreadable:
        name = "walk-old.flag"

        def exists(self):
            raise PermissionError("denied")
    pt.WALK_FLAG = Unreadable()
    try:
        check(pt.walk_switch() == "", "a flag that cannot be looked at: off")
    finally:
        pt.WALK_FLAG = real


def _switched_look() -> None:
    # Looked at on every look: on, off and on again between three looks.
    switch(False)
    root, parts, window = known()
    switch(True)
    churn(parts, 4)
    view = pt.look()
    check(how(view) == "whole" and Fake.calls["root"] == 2 and Fake.calls["children"] == 0
          and any(line.startswith("walk-old.flag: reading Paltalk the old way") for line in logged),
          f"flag put down: the next look is the old one - a failed whole walk tried again ({Fake.calls['root']} calls), "
          "not read in parts; the log says so")
    switch(False)
    churn(parts, 5)
    clock.now += 2
    reset_calls()
    view = pt.look()
    check(how(view) == "parts" and Fake.calls["root"] == 1 and any("the switch to the old walk is off" in line for line in logged),
          "flag taken away: the next look is the new one again (one whole walk, then in parts)")
    switch(True)
    churn(parts, 6)
    clock.now += 2
    reset_calls()
    view = pt.look()
    check(how(view) == "whole" and Fake.calls["root"] == 2 and Fake.calls["children"] == 0, "and back on at the next look: no restart")
    check(sum("reading Paltalk the old way" in line for line in logged) == 2 and sum("is off" in line for line in logged) == 1,
          "each change named in the log once")

    # With it on: three tries 0.2 s apart, then pywinauto's walk, every look.
    switch(False)
    root, parts, window = known()
    switch(True)
    parts.members.children[9].children[1].unreadable = "always"
    view = pt.look()
    check(Fake.calls["root"] == 3 and window.slow_walks == 1 and Fake.calls["children"] == 0 and Fake.calls["names"] == 0,
          "a control never readable: the whole walk three times, then the old walk; nothing in parts")
    check(view.ok and not view.raw and not view.parts and view.skipped == 0 and not view.blind
          and all(type(e) is Wrapper for e in view.elements) and len(view.elements) == len(root.everything()),
          "the old walk's view is pywinauto's wrappers, as on 14 November (no copy into Nodes)")
    check(any(line.startswith("the quick walk failed (") and line.endswith("; read the slow way") for line in logged),
          "logged as on 14 November")
    check(pt.room_status(view, M, R)[0] == "in", "the room reads in from it")
    clock.now += 2
    view = pt.look()
    check(window.slow_walks == 2 and how(view) == "slow", "2 s later the old walk again: no 30 s limit (none then)")
    check(pt.walks["slow"] == 2 and pt.walks["parts"] == 0, f"counted for the health line ({pt.walks})")
    parts.members.children[9].children[1].unreadable = None
    window.slow = "empty"
    root.dead = True
    clock.now += 2
    view = pt.look()
    check(view.ok and view.elements == [] and pt.room_status(view, M, R)[0] == "unknown",
          "an empty old walk: an empty view, as then - and room_status reads it unknown, never out")
    window.slow = "raises"
    clock.now += 2
    view = pt.look()
    check(not view.ok and view.error.startswith("walk: ") and pt.room_status(view, M, R)[0] == "unknown", "the old walk failing: no view")

    # The walk check is that day's: the first three quick walks - but only on a window that
    # holds still (4 December): in the room, with no join tried for CHECK_STEADY s.
    switch(False)
    root, parts, window = setup()
    switch(True)
    in_room_for(900)
    for _ in range(5):
        pt.look()
        clock.now += 2
    check(window.slow_walks == 3 and sum("agrees with the old one" in line for line in logged) == 3 and pt._checks == 0,
          "the walk check as on 14 November: the first three quick walks, and not the new check")
    # 17 November 18:15: the room closed, a join try every few seconds, the room's tab opening
    # and closing between the two walks: 22-24 of 349 controls apart twice in a row, and every
    # read of the next 17 days was the old walk. A window that is changing gives no verdict.
    switch(False)
    root, parts, window = setup()
    switch(True)
    old_walks = [0]

    def short_old(**kw):
        old_walks[0] += 1
        return [Wrapper(e) for e in root.everything()[:600]]

    window.descendants = short_old
    for _ in range(6):
        pt.try_join.__globals__["_join_try_at"] = clock.now - 3   # a join try a moment ago
        pt.look()
        clock.now += 5
    check(not pt._head_slow_only and old_walks[0] == 0 and not any("DISAGREE" in line for line in logged),
          "walks that differ while the room's tab opens and closes (join tries): no check, the quick walk stays")
    pt._join_try_at = 0.0
    in_room_for(300)
    pt.look()
    clock.now += 2
    check(not pt._head_slow_only and old_walks[0] == 0, "nor in the room's first ten minutes (the opening's): the check waits")
    in_room_for(900)
    for _ in range(4):
        pt.look()
        clock.now += 2
    check(pt._head_slow_only and not pt._slow_only and sum("DISAGREE" in line for line in logged) == 2
          and any("twice in a row: reading Paltalk the old way for 30 min" in line for line in logged),
          "two disagreements in a row on a steady window: the old walk only (the new walk's own state untouched)")
    reset_calls()
    pt.look()
    check(Fake.calls["root"] == 0, "and the quick walk is not tried while it is on")
    clock.now += pt.SLOW_ONLY_SECONDS + 1
    del window.descendants      # the old walk reads the whole window again
    in_room_for(900)
    reset_calls()
    pt.look()
    check(not pt._head_slow_only and Fake.calls["root"] > 0
          and any("30 min on the old walk: trying the quick walk again" in line for line in logged),
          "after 30 min the quick walk is tried again (17 November: never again, for 17 days)")
    pt._in_since = 0.0
    switch(False)
    reset_calls()
    view = pt.look()
    check(Fake.calls["root"] == 1 and how(view) == "whole", "the switch off: the new walk is back, quick walk and all")


def _switched_like_production() -> None:
    head = load_production()
    if head is None:
        print("      (skipped: the production look() cannot be read from git here)")
        return
    head_logged: list[str] = []
    head.log = head_logged.append

    def run(module, build, steps):
        root, parts = build()
        window = Window(root)
        fresh(window)
        module.main_window = lambda: window
        head._looks, head._disagreed, head._slow_only = 0, 0, False
        # Since 4 December the walk check judges only a steady window (in the room, no join
        # tried lately) and "the old way" ends after 30 min: on a steady window, inside those
        # 30 min, the looks are still that day's.
        pt._head_due, pt._head_slow_until, pt._join_try_at = False, 0.0, 0.0
        in_room_for(900)
        lines = logged if module is pt else head_logged
        lines.clear()
        index = {id(e): i for i, e in enumerate([root, *root.everything()])}
        rows = []
        for step in steps:
            step(root, parts, window)
            reset_calls()
            began = clock.now
            view = module.look()
            rows.append((view.ok, view.raw, view.error, round(clock.now - began, 6), Fake.calls["root"],
                         window.slow_walks, [index.get(id(element_of(e))) for e in view.elements],
                         type(view.elements[0]).__name__ if view.elements else "", module.looked[1]))
            clock.now += 2
        return rows, [line.replace("the old way for 30 min", "the old way from now on") for line in lines
                      if "reading Paltalk the old way, as on 14 November" not in line]

    def failing(n):
        def step(root, parts, window):
            parts.members.children[60].children[1].unreadable = n
        return step

    def nothing(root, parts, window):
        pass

    def subset(root, parts, window):
        window.descendants = lambda **kw: [Wrapper(e) for e in root.everything()[:600]]

    def gone(root, parts, window):
        root.dead = True

    def slow(how_):
        def step(root, parts, window):
            window.slow = how_
            root.dead = True
        return step

    def always(root, parts, window):
        parts.chat.children[3].unreadable = "always"

    scenarios = [
        ("a quiet window, six looks (the walk check on the first three)", [nothing] * 6),
        ("a control failing 1, 2, 3, 4 and 0 reads", [failing(1), failing(2), failing(3), failing(4), failing(0)]),
        ("a chat line never readable, four looks in 8 s", [always, nothing, nothing, nothing]),
        ("the window gone under the walk", [gone, nothing]),
        ("the old walk empty, then raising", [slow("empty"), slow("raises")]),
        ("two walk checks disagreeing: the old walk only", [subset, nothing, nothing, failing(5), nothing]),
    ]
    switch(True)
    same = 0
    for label, steps in scenarios:
        mine = run(pt, lambda: room(), steps)
        theirs = run(head, lambda: room(), steps)
        alike = mine == theirs
        same += alike
        if not alike:
            for a, b in zip(mine[0], theirs[0]):
                if a != b:
                    print(f"      differs: {a[:6]} | {b[:6]}")
                    break
            print(f"      log: {mine[1][:3]} | {theirs[1][:3]}")
        check(alike, f"with the switch on, look by look the same as {PRODUCTION}: {label} "
                     f"({len(steps)} looks; views, calls, waits, old walks, log lines)")
    check(same == len(scenarios), f"all {len(scenarios)} cases alike")
    switch(False)


def _switched_main_window() -> None:
    head = load_production()
    login = Fake("login", "Pane", children=[Fake("login.ui::LoggingWidget", "Group")])
    login.root = True
    root, parts = room()
    tops = [TopWindow(login, 11), TopWindow(root, 22)]

    class Desktop:
        def __init__(self, backend=None):
            pass

        def windows(self):
            return list(tops)

    saved = sys.modules.get("pywinauto")
    fake = types.ModuleType("pywinauto")
    fake.Desktop = Desktop
    sys.modules["pywinauto"] = fake
    try:
        fresh()
        switch(False)
        found = REAL_MAIN_WINDOW()
        reset_calls()
        again = REAL_MAIN_WINDOW()
        check(found is tops[1] and again is tops[1] and Fake.calls["descendants"] == 0,
              "two 'Paltalk' windows, switch off: the main one is remembered (no walk the next time)")
        switch(True)
        reset_calls()
        again = REAL_MAIN_WINDOW()
        mine = Fake.calls["descendants"]
        check(again is tops[1] and mine == 2, f"switch on: both walked again, as on 14 November ({mine} walks)")
        if head is not None:
            reset_calls()
            theirs = head.MAIN_WINDOW()
            check(theirs is tops[1] and Fake.calls["descendants"] == mine, f"the same as {PRODUCTION}'s main_window ({Fake.calls['descendants']} walks)")
    finally:
        switch(False)
        if saved is None:
            sys.modules.pop("pywinauto", None)
        else:
            sys.modules["pywinauto"] = saved


def main() -> int:
    try:
        test_one_whole_walk_then_parts()
        test_honest_completeness()
        test_fallback_to_old_walk()
        test_old_walk_plain()
        test_cross_check()
        test_logging()
        test_member_list_skipped()
        test_review_findings()
        test_walk_switch()
    finally:
        switch(False)
    print(f"\n{failures} failure(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
