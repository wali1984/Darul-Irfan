"""paltalk_ui.dismiss_prompt on fake Paltalk windows: the "no webcam" box a
start shows on a server without a camera (10 Dec, the Ozonti server) is
cancelled; the camera's "Video Settings" prompt is cancelled as before; any
other box is left alone. The automation ids are the ones Paltalk showed on the
Ozonti server at 14:02 on 10 Dec.

No desktop and no Paltalk: nothing here touches a real window.

    python tests/test_dismiss_prompt.py     (prints "0 failure(s)")"""

from __future__ import annotations

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "relay"))
import paltalk_ui as pt  # noqa: E402

LAYER = "QApplication.ui::vog::LayeredPresenter"
WEBCAM = f"{LAYER}.confirm.webcamError"


class Info:
    def __init__(self, aid: str, name: str) -> None:
        self.automation_id, self.name = aid, name


class Control:
    def __init__(self, kind: str, aid: str = "", name: str = "", children: list[Control] | None = None) -> None:
        self.kind, self.element_info, self.children, self.pressed = kind, Info(aid, name), children or [], 0
        self._parent: Control | None = None
        for child in self.children:
            child._parent = self

    def descendants(self, control_type: str | None = None) -> list[Control]:
        found = []
        for child in self.children:
            if control_type is None or child.kind == control_type:
                found.append(child)
            found.extend(child.descendants(control_type))
        return found

    def parent(self) -> Control | None:
        return self._parent

    def invoke(self) -> None:
        self.pressed += 1


def webcam_box(with_cancel: bool = True) -> tuple[Control, dict[str, Control]]:
    buttons = {"Video Settings": Control("Button", f"{WEBCAM}.confirm.webcamError.accept", "Video Settings"),
               "close": Control("Button", f"{WEBCAM}.confirm.webcamError.close", "confirm.webcamError.close")}
    if with_cancel:
        buttons["Cancel"] = Control("Button", f"{WEBCAM}.confirm.webcamError.reject", "Cancel")
    box = Control("Group", WEBCAM, "", [*buttons.values(), Control("Group", f"{WEBCAM}.PlainText72")])
    return Control("Window", LAYER, "Paltalk NG", [box]), buttons


def confirmation(names: list[str]) -> tuple[Control, dict[str, Control]]:
    buttons = {name: Control("Button", f"x.{name}", name) for name in names}
    box = Control("Group", "QApplication.ui::vog::LayeredPresenter.ConfirmationMessageBox")
    return Control("Group", "QApplication.ui::vog::LayeredPresenter.confirm", "", [box, *buttons.values()]), buttons


def main_window(*parts: Control) -> Control:
    return Control("Window", "QApplication.mainWindow", "Paltalk",
                   [Control("Group", "QApplication.mainWindow.ui::MainWidget"), *parts])


failures = 0
said: list[str] = []
pt.log = said.append


def check(name: str, ok: bool) -> None:
    global failures
    print(("PASS " if ok else "FAIL ") + name)
    failures += 0 if ok else 1


def run(window: Control | None) -> bool:
    said.clear()
    pt.main_window = lambda: window
    return pt.dismiss_prompt()


# 1. The "no webcam" box: Cancel, never Video Settings or the close cross.
layer, buttons = webcam_box()
check("no-webcam box: answered", run(main_window(layer)) is True)
check("no-webcam box: Cancel pressed once", buttons["Cancel"].pressed == 1)
check("no-webcam box: Video Settings not pressed", buttons["Video Settings"].pressed == 0)
check("no-webcam box: close cross not pressed", buttons["close"].pressed == 0)
check("no-webcam box: said so", said == ["cancelled Paltalk's no-webcam box"])

# 2. The camera's "Video Settings" prompt: Cancel, as before.
box, buttons = confirmation(["Video Settings", "Cancel"])
check("camera prompt: answered", run(main_window(box)) is True)
check("camera prompt: Cancel pressed", buttons["Cancel"].pressed == 1 and buttons["Video Settings"].pressed == 0)

# 3. Any other box is left alone: it may ask something that matters.
box, buttons = confirmation(["Leave Room", "Cancel"])
check("other box: not answered", run(main_window(box)) is False)
check("other box: nothing pressed", all(b.pressed == 0 for b in buttons.values()))

# 4. A no-webcam box without its Cancel (another Paltalk version): nothing
#    guessed - no other button is pressed.
layer, buttons = webcam_box(with_cancel=False)
check("no-webcam box without Cancel: not answered", run(main_window(layer)) is False)
check("no-webcam box without Cancel: nothing pressed", all(b.pressed == 0 for b in buttons.values()))

# 5. No box, and no Paltalk window.
check("no box: not answered", run(main_window()) is False)
check("no window: not answered", run(None) is False)

# 6. Both at once (a start that also asks about the camera): the no-webcam
#    box first; the next look (30 s later) answers the other.
layer, webcam_buttons = webcam_box()
box, prompt_buttons = confirmation(["Video Settings", "Cancel"])
window = main_window(layer, box)
check("both: first look answers the no-webcam box", run(window) is True and webcam_buttons["Cancel"].pressed == 1
      and prompt_buttons["Cancel"].pressed == 0)

print(f"{failures} failure(s)")
sys.exit(1 if failures else 0)
