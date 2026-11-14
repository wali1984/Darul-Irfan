"""The cached raw walk (paltalk_ui.walk) against pywinauto's walk it replaced,
on a real window of this PC: every control with the same automation id, name,
type, class, place and runtime id, the View helpers giving the same answers,
and how long each takes and how much garbage each leaves.

Read-only: it walks a window and acts on nothing. It never walks Paltalk
(the relay account's Paltalk is never touched from a test); by default it
picks a File Explorer window, else the taskbar.

    python tests/test_uia_walk.py                 (prints "0 failure(s)")
    python tests/test_uia_walk.py --window Firefox --rounds 3

Without a desktop to read (a service session) it says so and passes."""

from __future__ import annotations

import gc
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "relay"))
import paltalk_ui as pt  # noqa: E402

failures = 0


def check(ok: bool, what: str) -> None:
    global failures
    print(("PASS  " if ok else "FAIL  ") + what)
    failures += 0 if ok else 1


def pick_window(wanted: str):
    from pywinauto import Desktop
    windows = [w for w in Desktop(backend="uia").windows()
               if "paltalk" not in (w.element_info.name or "").lower()]
    if wanted:
        return next((w for w in windows if wanted.lower() in (w.element_info.name or "").lower()), None)
    for cls in ("CabinetWClass", "Shell_TrayWnd"):
        found = next((w for w in windows if w.element_info.class_name == cls), None)
        if found is not None:
            return found
    return windows[0] if windows else None


def fields(element) -> tuple:
    """What the relay reads of a control, from either kind of element."""
    if type(element) is pt.Node:
        return (element.aid, element.name, element.kind, element.cls, element.rect, element.key())
    info = element.element_info
    box = info.rectangle
    return (info.automation_id or "", info.name or "", info.control_type or "", info.class_name or "",
            (box.left, box.top, box.right, box.bottom), ".".join(str(n) for n in (info.runtime_id or ())))


def view_of(window, raw: bool) -> pt.View:
    view = pt.View()
    view.window, view.ok, view.raw = window, True, raw
    started = time.perf_counter()
    view.elements = pt.walk(window.element_info.element) if raw else window.descendants(cache_enable=True)
    view.seconds = time.perf_counter() - started
    return view


def round_of(view: pt.View) -> list:
    """Everything a relay round asks of a view (read-only on a non-Paltalk
    window: nothing here matches Paltalk's controls, so nothing is pressed)."""
    return [
        pt.room_status(view, ["naqsh bandia"]),
        pt.room_chatters(view),
        pt.room_tab_open(view),
        pt.speaker_icon(view) is not None,
        pt.signed_in_view(view),
        [pt._aid(e) for e in view.all(kind="Button")][:50],
        [pt._name(e) for e in view.all(contains="ui::vog::LayeredWidget", kind="Button")],
        pt._name(view.first(kind="Text")) if view.first(kind="Text") is not None else None,
        pt._aid(view.first(suffix="Button")) if view.first(suffix="Button") is not None else None,
        pt.messages_in(view),
    ]


def timed_round(window, raw: bool) -> tuple[float, int, float]:
    """Seconds for a walk plus a relay round's reads; then the objects only
    a full garbage collection frees, and how long that collection held
    every thread (the sound callback's included)."""
    gc.collect()
    gc.disable()
    try:
        started = time.perf_counter()
        view = view_of(window, raw)
        round_of(view)
        for _ in range(6):  # the round's other scans over every control
            view.all(contains="RoomWidget")
        seconds = time.perf_counter() - started
        del view
        started = time.perf_counter()
        garbage = gc.collect()
        collect_ms = (time.perf_counter() - started) * 1000
    finally:
        gc.enable()
    return seconds, garbage, collect_ms


def main() -> int:
    args = sys.argv[1:]
    wanted = args[args.index("--window") + 1] if "--window" in args else ""
    rounds = int(args[args.index("--rounds") + 1]) if "--rounds" in args else 2
    try:
        window = pick_window(wanted)
    except Exception as error:  # noqa: BLE001 - no desktop in this session
        print(f"no desktop to read ({error!r}); nothing to compare")
        print("0 failure(s)")
        return 0
    if window is None:
        print("no window to read; nothing to compare")
        print("0 failure(s)")
        return 0
    print(f"window class {window.element_info.class_name!r}")

    old, new = view_of(window, False), view_of(window, True)
    print(f"controls: old walk {len(old.elements)}, new walk {len(new.elements)}")
    check(len(old.elements) == len(new.elements) and len(new.elements) > 0, "the same number of controls")
    old_fields = [fields(e) for e in old.elements]
    new_fields = [fields(e) for e in new.elements]
    same_order = sum(a == b for a, b in zip(old_fields, new_fields))
    print(f"identical in order: {same_order}/{len(old_fields)}")
    # A window can change a control or two between the two walks (a clock, a
    # caret); everything else must match exactly.
    check(sorted(old_fields, key=repr) == sorted(new_fields, key=repr) or same_order >= len(old_fields) - 2,
          "every control's automation id, name, type, class, place and runtime id the same")
    check(old_fields == new_fields or same_order >= len(old_fields) - 2, "in the same order")

    # The pywinauto calls the relay makes on a control, on a sample.
    sample = list(zip(old.elements, new.elements))[:: max(1, len(new.elements) // 40)][:40]
    texts = sum(o.window_text() == n.window_text() for o, n in sample)
    check(texts >= len(sample) - 1, f"window_text() the same ({texts}/{len(sample)})")
    shown = sum(o.is_visible() == n.is_visible() for o, n in sample)
    check(shown >= len(sample) - 1, f"is_visible() the same ({shown}/{len(sample)})")
    boxes = sum((lambda a, b: (a.left, a.top, a.right, a.bottom) == (b.left, b.top, b.right, b.bottom))(o.rectangle(), n.rectangle())
                for o, n in sample)
    check(boxes >= len(sample) - 1, f"rectangle() the same ({boxes}/{len(sample)})")
    parent_old, parent_new = next(((o, n) for o, n in zip(old.elements, new.elements) if o.element_info.control_type in ("Pane", "Group", "List", "ToolBar")),
                                  (old.elements[0], new.elements[0]))
    check([fields(e) for e in parent_old.descendants(control_type="Button")]
          == [fields(e) for e in parent_new.descendants(control_type="Button")], "descendants(control_type=...) the same")

    check(repr(round_of(old)) == repr(round_of(new)), "every View helper gives the same answer")

    # The scoped walk of a part: its controls are the full walk's under that container.
    full = pt.walk(window.element_info.element)
    sub = next((n for n in full if n.kind in ("List", "Pane", "ToolBar", "Tree") and pt.walk(n.el)), None)
    if sub is not None:
        inside = pt.walk(sub.el)
        keys = {n.key() for n in full}
        check(all(n.key() in keys for n in inside), f"a container's own walk is part of the full walk ({len(inside)} controls)")

    # look_part on this window (main_window pointed at it for the test): the
    # nearest container of a part, read on its own; any failure is a full walk.
    real_main = pt.main_window
    pt.main_window = lambda: window
    try:
        last = pt.look()
        check(last.ok and last.raw and len(last.elements) == len(new.elements), "look() reads with the quick walk")
        # A part as Paltalk's chat is: controls that all sit inside one
        # container (here a list or pane of this window, chosen by its keys).
        box = next((n for n in last.elements if n.kind in ("List", "Pane", "ToolBar", "Tree") and len(pt.walk(n.el)) >= 3), None)
        if box is not None:
            members = {n.key() for n in pt.walk(box.el)}
            pt.PARTS["test"] = lambda n: type(n) is pt.Node and n.key() in members
            part = pt.look_part("test", last)
            got = {n.key() for n in part.elements}
            check(part.scope == "test" and members <= got and len(part.elements) < len(last.elements),
                  f"look_part reads a part on its own ({len(part.elements)} of {len(last.elements)} controls)")

            class Broken:
                def FindAllBuildCache(self, *args):  # noqa: N802, ANN002
                    raise OSError("COM error: the element is gone")
            pt._containers["test"] = Broken()
            again = pt.look_part("test", last)
            check(again.scope == "" and again.ok and "test" not in pt._containers, "a part that cannot be read falls back to the full walk")
            del pt.PARTS["test"]
        no_chat = pt.look_part("chat", last)
        check(no_chat.scope == "" and no_chat.ok, "no chat on screen: the full walk")
    finally:
        pt.main_window = real_main

    print("\nper round (walk + the round's reads)     seconds   garbage objects   collection ms")
    for raw in (False, True):
        for _ in range(rounds):
            seconds, garbage, collect_ms = timed_round(window, raw)
            print(f"  {'new cached raw walk' if raw else 'old pywinauto walk ':<40}{seconds:8.3f}   {garbage:15d}   {collect_ms:13.1f}")
    old_t = timed_round(window, False)
    new_t = timed_round(window, True)
    check(new_t[1] <= max(50, old_t[1] // 20), f"the new walk leaves next to no garbage ({new_t[1]} vs {old_t[1]})")
    print(f"{failures} failure(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
