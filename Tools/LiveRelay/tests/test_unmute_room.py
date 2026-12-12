"""The speaker at the join (paltalk_ui.unmute_room, 15 November): Paltalk
joins every room muted, and the speaker came on 44-99 s after the room's link
on the Tahajjud joins of 10-14 November. Right after the link the relay now
switches it on from exact-name UI Automation queries (no walk): it presses
only an icon that reads off in a room that counts chatters, keeps the press
only if the icon turns green, and otherwise presses again to leave it as it
was.

On a fake UI Automation tree laid out as tests/test_uia_walk_parts.py lays
out a room (the Active Rooms item holding the chatter count, the speaker
icon and the close button; the room panel holding "Toggle Speaker") and a
fake clock. Nothing here touches a real window or presses anything real.

    python tests/test_unmute_room.py      (prints "0 failure(s)")"""

from __future__ import annotations

import sys
import types
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "relay"))
import paltalk_ui as pt  # noqa: E402

failures = 0
logged: list[str] = []
pt.log = logged.append


def check(ok: bool, what: str) -> None:
    global failures
    print(("PASS  " if ok else "FAIL  ") + what)
    failures += 0 if ok else 1


class Clock:
    """The probe's time: sleeps move it; `frozen` stands it still."""

    def __init__(self) -> None:
        self.now = 1_000_000.0
        self.frozen = False

    def time(self) -> float:
        return self.now

    def perf_counter(self) -> float:
        return self.now

    def sleep(self, seconds: float) -> None:
        if not self.frozen:
            self.now += seconds

    def strftime(self, *_):
        return "00:00:00"


clock = Clock()
pt.time = clock
COST = 0.01  # each call into "Paltalk"


class ComError(Exception):
    """0x80040201 (UIA_E_ELEMENTNOTAVAILABLE): a control went away under the search."""

    hresult = -2147220991


class El:
    """An IUIAutomationElement as unmute_room uses it (cached and live
    properties, FindFirstBuildCache with an exact-name condition,
    FindAllBuildCache, its parent through RawViewWalker)."""

    serial = 0

    def __init__(self, aid, kind="Group", name="", children=(), room=None, shown_at=None):
        El.serial += 1
        self.rid = (42, El.serial)
        self.aid, self.kind, self.name = aid, kind, name
        self.box = types.SimpleNamespace(left=0, top=El.serial, right=20, bottom=El.serial + 20)
        self.children = list(children)
        self.parent = None
        for child in self.children:
            child.parent = self
        self.room = room          # the room this control belongs to (its icon, its button)
        self.shown_at = shown_at  # not drawn before this time (None: always there)
        self.searches = {"first": 0, "all": 0, "all_true": 0}

    def drawn(self) -> bool:
        return self.shown_at is None or clock.now >= self.shown_at

    def below(self):
        for child in self.children:
            if child.drawn():
                yield child
                yield from child.below()

    CachedAutomationId = property(lambda self: self.aid)
    CachedName = property(lambda self: self.name)
    CachedClassName = property(lambda self: "QWidget")
    CachedControlType = property(lambda self: self.kind)
    CachedBoundingRectangle = property(lambda self: self.box)
    CurrentAutomationId = property(lambda self: self.aid)

    def GetCachedPropertyValue(self, _):  # noqa: N802
        return self.rid

    def FindFirstBuildCache(self, scope, condition, _request):  # noqa: N802
        clock.now += COST
        self.searches["first"] += 1
        failing = getattr(self, "failing_until", None)
        if failing is not None and clock.now < failing:
            raise ComError("an event was unable to invoke any of the subscribers")
        assert scope == "descendants"
        return next((e for e in self.below() if matches(e, condition)), None)

    def FindAllBuildCache(self, scope, condition, _request):  # noqa: N802
        clock.now += COST
        self.searches["all"] += 1
        self.searches["all_true"] += condition is None
        failing = getattr(self, "failing_until", None)
        if failing is not None and clock.now < failing:
            raise ComError("an event was unable to invoke any of the subscribers")
        found = list(self.below()) if scope == "descendants" else [c for c in self.children if c.drawn()]
        if condition is not None:
            found = [e for e in found if matches(e, condition)]
        return types.SimpleNamespace(Length=len(found), GetElement=lambda i: found[i])


def matches(element, condition) -> bool:
    if condition[0] == "and":
        return matches(element, condition[1]) and matches(element, condition[2])
    _, prop, value = condition
    return (element.kind if prop == "type" else element.name) == value


class IUIA:
    def CreatePropertyCondition(self, prop, value):  # noqa: N802
        return ("is", prop, value)

    def CreateAndCondition(self, a, b):  # noqa: N802
        return ("and", a, b)

    RawViewWalker = types.SimpleNamespace(GetParentElement=lambda e: e.parent)


KINDS = ("Group", "Text", "Button", "Image", "List", "ListItem", "Pane")
pt._uia = (types.SimpleNamespace(iuia=IUIA(), tree_scope={"descendants": "descendants", "children": "children"},
                                 true_condition=None, known_control_type_ids={k: k for k in KINDS}),
           types.SimpleNamespace(UIA_ControlTypePropertyId="type", UIA_NamePropertyId="name",
                                 UIA_ButtonControlTypeId="Button", UIA_RuntimeIdPropertyId=30000),
           None)

CENTRE = "main.ui::MainWidget"
PANEL = CENTRE + ".stack.ui::rooms::RoomWidget"
LEFT = CENTRE + ".ui::LeftPanelWidget"
ROOM = "Our Sheikh"


class Room:
    """Paltalk with the room's tab open. `on`: the speaker as Paltalk has it;
    a press switches it when `switches` (a closed room's never turns green),
    and the icon shows a change `redraw` s after it."""

    def __init__(self, on=False, chatters="190 chatters", switches=True, redraw=1.5, shown_after=0.0,
                 nested=False, other_room=False, speaker_button=True, icon=True, press_fails=False, close_name=None,
                 close_aid=None, notice=False):
        self.on = on
        self.switches, self.redraw, self.press_fails = switches, redraw, press_fails
        self.changed_at = -1e9
        self.presses: list[float] = []
        self.icon_reads = 0
        self.icon_readable = True
        shown = clock.now + shown_after if shown_after else None
        base = LEFT + f".rooms.RoomItem_{ROOM}"
        # Paltalk 2.21 (16 November dump): named "Room close", the room in its automation id.
        close = El(close_aid or base + f".RoomItem_{ROOM}_CloseButton", "Button", close_name or "Room close")
        parts = [El(base + ".count", "Text", chatters)] if chatters is not None else []
        if icon:
            parts.append(El(base + ".QLabel", "Image", room=self))
        parts.append(El(base + ".bar", "Group", children=[close]) if nested else close)
        items = []
        if other_room:
            other = LEFT + ".rooms.RoomItem_Another Room"
            self.other_icon = El(other + ".QLabel", "Image", room=None)
            items.append(El(other, "Group", children=[El(other + ".count", "Text", "12 chatters"), self.other_icon,
                                                      El(other + ".RoomItem_Another Room_CloseButton", "Button", "Room close")]))
        self.item = El(base, "Group", children=parts, shown_at=shown)
        items.append(self.item)
        self.button = El(PANEL + ".bar", "Button", "Toggle Speaker", room=self)
        over = PANEL + ".QStackedWidget.QWidget.ui::rooms::JoinRoomFailedMessageOverlayWidget"
        stack = [El(PANEL + ".QStackedWidget", "Group", children=[El(PANEL + ".QStackedWidget.QWidget", "Group", children=[
            El(over, "Group", children=[El(over + ".BaseButton1", "Button", "BaseButton1")])])])] if notice else []
        panel = El(PANEL, "Pane", shown_at=shown, children=stack + [
            El(PANEL + ".topic", "Text", "Naqsh Bandia Owaisiah")] + ([self.button] if speaker_button else []) + [
            El(PANEL + ".members", "List", children=[El(PANEL + f".members.m{i}", "ListItem", f"member{i}") for i in range(20)])])
        self.root = El("main", "Pane", children=[El("main.title", "Text", "Paltalk"), El(CENTRE, "Group", children=[
            El(LEFT, "Group", children=[El(LEFT + ".rooms", "List", children=items)]),
            El(CENTRE + ".stack", "Pane", children=[panel])])])
        self.window = types.SimpleNamespace(element_info=types.SimpleNamespace(element=self.root))

    def press(self) -> None:
        if self.press_fails:
            raise ComError("the button went away")
        self.presses.append(clock.now)
        if self.switches:
            self.on = not self.on
            self.changed_at = clock.now

    def shows(self):
        """What the icon shows now: green (True), grey (False), nothing (None)."""
        self.icon_reads += 1
        if not self.icon_readable:
            return None
        if clock.now - self.changed_at < self.redraw:
            return not self.on  # not redrawn yet
        return self.on


def icon_on(icon):
    if icon is None:
        return None
    room = getattr(icon.el, "room", None)
    return True if room is None else room.shows()  # another room's icon: green (it must never be the one read)


pt.icon_on = icon_on
pt.screen_drawn = lambda: True  # never the real one (it would grab this PC's screen); the blind scenarios set it False
pt.Node.invoke = lambda self: self.el.room.press()
pt.Node.is_visible = lambda self: True


def probe(room: Room | None, budget: float = 12.0, **kwargs):
    pt.main_window = (lambda: room.window) if room is not None else (lambda: None)
    pt._speaker_last = (None, 0.0)
    logged.clear()
    began = clock.now
    what, took = pt.unmute_room(ROOM, budget, **kwargs)
    return what, took, clock.now - began


# 1. The usual join: grey, pressed, green 1.5 s later.
room = Room()
what, took, _ = probe(room)
check(what == "on" and len(room.presses) == 1 and room.on and took < 3.0,
      f"grey -> one press -> green: 'on' {took:.1f} s after the link ({what}, {len(room.presses)} press)")
check(pt._speaker_last[0] is True, "...and a view read in parts without the icon reads it on from now (speaker_on's last reading)")
check(room.root.searches["all_true"] == 0 and room.root.searches["first"] + room.root.searches["all"] <= 6,
      f"no walk of the window: {room.root.searches['first'] + room.root.searches['all']} exact-name searches, no unconditioned FindAll")

# 2. Already green: nothing pressed.
room = Room(on=True)
what, took, _ = probe(room)
check(what == "already" and room.presses == [] and room.on, f"already green: 'already', no press ({what})")

# 3. Never green (a closed room that takes the press, 14 November 09:04 and 09:56): pressed, then pressed back.
room = Room(switches=False)
what, took, _ = probe(room)
check(what == "unsure" and len(room.presses) == 2 and not room.on,
      f"never green: pressed, then pressed again to leave it as it was ({what}, {len(room.presses)} presses)")
check(abs((room.presses[1] - room.presses[0]) - pt.UNMUTE_CONFIRM) < 0.2 and pt._speaker_last[0] is not True,
      f"...after {room.presses[1] - room.presses[0]:.1f} s of watching the icon, and no 'on' remembered")
# A press that takes effect too late is undone too: the speaker ends as it was.
room = Room(redraw=pt.UNMUTE_CONFIRM + 2.0)
what, _, _ = probe(room)
check(what == "unsure" and len(room.presses) == 2 and not room.on,
      "a press confirmed only after the watch: pressed back, the speaker as it was (off)")

# 4. Zero chatters (Paltalk has only listed the room): no press.
room = Room(chatters="0 chatters")
what, took, _ = probe(room)
check(what == "not open" and room.presses == [] and took < 1.0,
      f"0 chatters (when Paltalk shows a count): no press, 'not open' at once ({what})")
room = Room(chatters=None)
what, _, _ = probe(room)
check(what == "on" and len(room.presses) == 1,
      f"no chatter count at all (Paltalk 2.21 shows none to UI Automation): pressed, 'on' (was: never pressed) ({what})")

# 5. The icon not drawn (None) or the panel's speaker button not there: no press.
room = Room()
room.icon_readable = False
what, _, _ = probe(room)
check(what == "not open" and room.presses == [], f"icon not readable: no press ({what})")
room = Room(icon=False)
what, _, _ = probe(room)
check(what == "not open" and room.presses == [], f"no icon in the item: no press ({what})")
room = Room(speaker_button=False)
what, _, _ = probe(room)
check(what == "not open" and room.presses == [], f"no Toggle Speaker button: no press ({what})")

# 6. No Paltalk window; nothing of the room ever drawn.
what, took, _ = probe(None)
check(what == "absent" and took == 0.0, f"no Paltalk window: 'absent' at once ({what})")
room = Room(shown_after=1e6)
what, took, _ = probe(room)
check(what == "absent" and room.presses == [] and pt.UNMUTE_APPEAR - 0.1 <= took <= pt.UNMUTE_APPEAR + 0.6,
      f"the room never drawn: 'absent' after {took:.1f} s, nothing pressed")

# 7. The room drawn 3 s after the link: looked for until then, then switched on.
room = Room(shown_after=3.0)
what, took, _ = probe(room)
check(what == "on" and len(room.presses) == 1 and room.presses[0] >= room.item.shown_at and 3.0 <= took < 6.0,
      f"drawn 3 s after the link: switched on {took:.1f} s after it")

# 8. Searches failing while the room fills (UIA_E_ELEMENTNOTAVAILABLE): looked again, then switched on.
room = Room()
room.root.failing_until = clock.now + 2.0
what, took, _ = probe(room)
check(what == "on" and len(room.presses) == 1 and took >= 2.0, f"searches failing for 2 s: switched on after them ({took:.1f} s)")

# 9. The press itself fails: 'failed', and no second press.
room = Room(press_fails=True)
what, _, _ = probe(room)
check(what == "failed" and room.presses == [] and not room.on, f"the press fails: 'failed', nothing pressed back ({what})")

# 10. The close button a level below the item; another room listed above ours.
room = Room(nested=True)
what, _, _ = probe(room)
check(what == "on" and len(room.presses) == 1, f"close button nested below the item: its icon and count found ({what})")
room = Room(other_room=True)
what, _, _ = probe(room)
check(what == "on" and len(room.presses) == 1 and room.icon_reads >= 2,
      f"another room's item listed first (its icon green): our room's icon is the one read ({what})")

# 11. A clock that stands still cannot keep the probe: bounded looks.
clock.frozen = True
try:
    room = Room(shown_after=1e6)
    what, took, _ = probe(room)
    looks = room.root.searches["first"]
    room = Room(switches=False)
    what2, _, _ = probe(room)
finally:
    clock.frozen = False
check(what == "absent" and looks <= 2 * (int(12.0 / pt.UNMUTE_EVERY) + 2) and what2 == "unsure" and len(room.presses) == 2,
      f"a clock that stands still: the probe ends anyway ({looks} searches, two a look; a press still undone)")


# 12. The 15 November review of the probe.
print("\n12. the review of the probe (15 November)")
# A slow redraw (the relay's own press took 8 s to show green on the busy
# server, 14 November): kept, not pressed back.
for redraw in (4.5, 6.0, 8.0):
    room = Room(redraw=redraw)
    what, _, _ = probe(room)
    check(what == "on" and len(room.presses) == 1 and room.on,
          f"green {redraw:.1f} s after the press: 'on', one press, the speaker left on (was pressed back after 4 s)")
check(pt.UNMUTE_CONFIRM >= 8.0, f"the icon is watched {pt.UNMUTE_CONFIRM:.0f} s after the press")

# What the probe saw of the room's item, for the relay's log.
room = Room(switches=False, chatters="187 chatters")
what, _, _ = probe(room)
check(what == "unsure" and pt.probe_saw.get("chatters") == 187 and pt.probe_seen() == "187 chatters, icon off",
      f"'unsure' says what it saw: {pt.probe_seen()!r}")
room = Room(chatters=None, speaker_button=False)
what, _, _ = probe(room)
check(what == "not open" and pt.probe_seen() == "icon off, no Toggle Speaker button", f"'not open' too: {pt.probe_seen()!r}")
room = Room(speaker_button=False)
what, _, _ = probe(room)
check(what == "not open" and pt.probe_seen() == "190 chatters, icon off, no Toggle Speaker button", f"...{pt.probe_seen()!r}")
what, _, _ = probe(None)
check(what == "absent" and pt.probe_seen() == "", "nothing of the room seen: nothing said")

# The count a press did not turn green at: not pressed again ("unchanged");
# a room counting anything else is pressed as before.
room = Room(switches=False, chatters="187 chatters")
what, took, _ = probe(room, hold=187)
check(what == "unchanged" and room.presses == [] and took < 1.0,
      f"the closed room's stale tab, still at 187 chatters: not pressed ('{what}', {took:.1f} s)")
room = Room(chatters="3 chatters")
what, _, _ = probe(room, hold=187)
check(what == "on" and len(room.presses) == 1, f"a room opening (3 chatters) with 187 held: pressed, 'on' ({what})")
room = Room(on=True, chatters="187 chatters")
what, _, _ = probe(room, hold=187)
check(what == "already" and room.presses == [], f"the held count with the icon green: 'already' ({what})")

# The close button not named as expected (not yet confirmed on the server):
# given up soon after the room's panel is drawn, and said once.
pt._no_close_said = False
room = Room(close_aid=LEFT + ".rooms.RoomItem_Our Sheikh.Close", close_name="Close")
what, took, _ = probe(room)
first_log = list(logged)
check(what == "no close button" and room.presses == [] and pt.UNMUTE_NO_CLOSE <= took < pt.UNMUTE_NO_CLOSE + 1.0
      and sum("no close button for 'Our Sheikh'" in line for line in first_log) == 1,
      f"no close button for the room, the panel drawn: given up after {took:.1f} s (was 8 s), and said")
room = Room(close_aid=LEFT + ".rooms.RoomItem_Our Sheikh.Close", close_name="Close")
what, _, _ = probe(room)
check(what == "no close button" and not any("no close button for" in line for line in logged), "...said once only")
room = Room(shown_after=3.0)
what, took, _ = probe(room)
check(what == "on", f"(the panel and the item drawn together 3 s late: still 'on', {took:.1f} s)")

# The last speaker reading belonged to the tab the link replaces: forgotten.
room = Room()
room.icon_readable = False
pt.main_window = lambda: room.window
pt._speaker_last = (True, clock.now)
what, _ = pt.unmute_room(ROOM, 12.0)
check(what == "not open" and pt._speaker_last == (None, 0.0), f"a reading of 'on' from before the link is forgotten ({what})")
pt._speaker_last = (True, clock.now)
pt.forget_speaker()
check(pt._speaker_last == (None, 0.0), "forget_speaker() forgets it (the relay calls it on leaving the room)")


# 13. The 16 November rebuild (the control dump of 22:15 that night).
print("\n13. the rebuild after the 16 November Tahajjud")
room = Room()
check(room.item.children[-1].name == "Room close", "(the fake's close button is named as on the server: 'Room close')")
what, _, _ = probe(room)
check(what == "on" and len(room.presses) == 1, f"found from a 'Room close' button whose id ends RoomItem_<room>_CloseButton: 'on' ({what})")
room = Room(close_name=f"RoomItem_{ROOM}_CloseButton", close_aid=LEFT + ".rooms.RoomItem_Our Sheikh.x")
what, _, _ = probe(room)
check(what == "on" and len(room.presses) == 1, f"the old name still found (a Paltalk that names it so): 'on' ({what})")
room = Room(other_room=True, close_aid=LEFT + ".rooms.RoomItem_Our Sheikh.x")
pt._no_close_said = True
what, _, _ = probe(room)
check(what == "no close button" and room.presses == [], f"...another room's 'Room close' is never taken for ours ({what})")
pt._no_close_said = False

# Paltalk's "not open" notice in the room's panel: a closed room, nothing pressed.
room = Room(notice=True)
what, took, _ = probe(room)
check(what == "not open" and room.presses == [] and took < 1.0 and "the room is not open" in pt.probe_seen(),
      f"the 'not open' notice: no press, 'not open' at once ({what}, {pt.probe_seen()!r})")

# Heard: a press whose icon never turns green but after which the room is heard.
room = Room(switches=False)
what, _, _ = probe(room, heard=lambda since: clock.now - since >= 2.0)
check(what == "on" and len(room.presses) == 1, f"the icon not green, the room heard 2 s after the press: kept, 'on' ({what})")
room = Room(switches=False)
what, _, _ = probe(room, heard=lambda since: False)
check(what == "unsure" and len(room.presses) == 2, f"neither green nor heard: pressed back as before ({what})")
room = Room(switches=False)
what, _, _ = probe(room, heard=lambda since: 1 / 0)
check(what == "unsure" and len(room.presses) == 2, f"a hearing that fails is no hearing ({what})")

# press=False only looks.
room = Room()
what, _, _ = probe(room, press=False)
check(what == "unchanged" and room.presses == [], f"press=False: looked at, not pressed ({what})")
room = Room(on=True)
what, _, _ = probe(room, press=False)
check(what == "already" and room.presses == [], f"press=False, already green: 'already' ({what})")

# closes_room: the close buttons as Paltalk 2.21 names them (leave_room, another room's tab).
def node(aid, name):
    return pt.Node.plain(None, aid=aid, name=name, kind="Button")


check(pt.closes_room(node(LEFT + ".rooms.RoomItem_Our Sheikh.RoomItem_Our Sheikh_CloseButton", "Room close")) == ROOM
      and pt.closes_room(node("x", "RoomItem_Other Room_CloseButton")) == "Other Room"
      and pt.closes_room(node("x.Toggle", "Toggle Speaker")) is None,
      "closes_room reads the room from the id ('Room close') or the old name")


# 14. 12 December: the owner's Remote Desktop window was minimized, so the server's screen was not
#     drawn and no icon read. Two rejoins in that state pressed nothing, and the room stayed muted
#     through 9 minutes of a Bayan. With the screen not drawn the new tab (muted, as every join) is
#     pressed once, unseen, and the press left; the same tab is never pressed unseen again.
print("\n14. the screen not drawn (12 December)")
pt.screen_drawn = lambda: False
pt.forget_blind()
room = Room()
room.icon_readable = False
what, took, _ = probe(room)
check(what == "blind" and len(room.presses) == 1 and room.on,
      f"screen not drawn, a new tab: one press, left in place - the room is on ({what}, {len(room.presses)} press, {took:.1f} s)")
check(room.presses and room.presses[0] - (clock.now - took) >= pt.BLIND_SETTLE - 0.6,
      "...pressed only once the room's item had been there BLIND_SETTLE s (a closed room's notice shows by then)")
what, _, _ = probe(room)
check(what == "already" and len(room.presses) == 1 and room.on,
      f"the same tab at the next link: not pressed again (that would mute it) ({what}, {len(room.presses)} press)")
pt.forget_blind()
room = Room()
room.icon_readable = False
what, took, _ = probe(room, heard=lambda since: clock.now - since >= 1.5)
check(what == "on" and len(room.presses) == 1 and took < pt.BLIND_SETTLE + 3.0,
      f"...and the room heard after the unseen press: 'on' ({what}, {took:.1f} s)")
old_room = room
room = Room()
room.icon_readable = False
what, _, _ = probe(room)
check(what == "blind" and len(room.presses) == 1 and room.on and old_room.presses == old_room.presses[:1],
      f"a new tab after that one (the room joined again): pressed once ({what})")
pt.forget_blind()
room = Room(notice=True)
room.icon_readable = False
what, _, _ = probe(room)
check(what == "not open" and room.presses == [], f"screen not drawn, Paltalk's 'not open' notice up: nothing pressed ({what})")
room = Room(chatters="0 chatters")
room.icon_readable = False
what, _, _ = probe(room)
check(what == "not open" and room.presses == [], f"screen not drawn, 0 chatters: nothing pressed ({what})")
room = Room()
room.icon_readable = False
what, _, _ = probe(room, press=False)
check(what == "unchanged" and room.presses == [], f"screen not drawn, press=False: only looked at ({what})")
room = Room(chatters="187 chatters")
room.icon_readable = False
what, _, _ = probe(room, hold=187)
check(what == "unchanged" and room.presses == [], f"screen not drawn, the held count: not pressed ({what})")
room = Room(speaker_button=False)
room.icon_readable = False
what, _, _ = probe(room)
check(what == "not open" and room.presses == [], f"screen not drawn, no Toggle Speaker button: nothing to press ({what})")
room = Room(press_fails=True)
room.icon_readable = False
what, _, _ = probe(room)
check(what == "failed" and room.presses == [] and pt._blind_tab == (), f"screen not drawn, the press fails: 'failed', no tab remembered ({what})")
# A tab pressed unseen, then left: forgotten, so the next tab is pressed even if Paltalk gave it the same id.
room = Room()
room.icon_readable = False
what, _, _ = probe(room)
pt.forget_blind()
what2, _, _ = probe(room)
check(what == "blind" and what2 == "blind" and len(room.presses) == 2,
      "forget_blind() (the room left, its tab closed, Paltalk restarted): the tab counts as new again")
pt.forget_blind()
# A tab whose speaker was seen on with the screen drawn (already on, or switched on by a press that turned
# green), and the screen not drawn at a later link to the same tab: never pressed unseen (it would mute it).
pt.screen_drawn = lambda: True
room = Room(on=True)
what, _, _ = probe(room)
pt.screen_drawn = lambda: False
room.icon_readable = False
what2, _, _ = probe(room)
check(what == "already" and what2 == "already" and room.presses == [] and room.on,
      f"a tab seen on, then the screen not drawn at a later link to it: not pressed ({what}, {what2})")
pt.forget_blind()
pt.screen_drawn = lambda: True
room = Room()
what, _, _ = probe(room)
pt.screen_drawn = lambda: False
room.icon_readable = False
what2, _, _ = probe(room)
check(what == "on" and what2 == "already" and len(room.presses) == 1 and room.on,
      f"a tab switched on by a seen press, then the screen not drawn: not pressed again ({what}, {what2}, {len(room.presses)} press)")
newer = Room()
newer.icon_readable = False
what3, _, _ = probe(newer)
check(what3 == "blind" and len(newer.presses) == 1 and newer.on, f"...and the next tab (a new join) is pressed once, unseen ({what3})")
pt.forget_blind()
# The screen drawn and the icon not drawn yet (the room still filling): as before, nothing pressed.
pt.screen_drawn = lambda: True
room = Room()
room.icon_readable = False
what, _, _ = probe(room)
check(what == "not open" and room.presses == [], f"the screen drawn and the icon not readable: no press, as before ({what})")
pt.screen_drawn = lambda: None
room = Room()
room.icon_readable = False
what, _, _ = probe(room)
check(what == "not open" and room.presses == [], f"whether the screen is drawn cannot be told: no press ({what})")
pt.screen_drawn = lambda: True

print(f"{failures} failure(s)")
sys.exit(1 if failures else 0)
