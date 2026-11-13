"""The chat cache never keeps a blank read: a message whose words were not
filled in yet (Paltalk busy with a full room) is read again next round, so
its cue is still posted.

    python tests/test_chat_cache.py     (prints "0 failure(s)")"""

from __future__ import annotations

import sys
from pathlib import Path
from types import SimpleNamespace as NS

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "relay"))
import paltalk_ui as pt  # noqa: E402

failures = 0


def check(ok: bool, what: str) -> None:
    global failures
    print(("PASS  " if ok else "FAIL  ") + what)
    failures += 0 if ok else 1


class Part:
    def __init__(self, aid, read):
        self.element_info = NS(automation_id=aid, name="", control_type="")
        self.read = read

    def window_text(self):
        return self.read()

    @property
    def iface_text(self):
        return NS(DocumentRange=NS(GetText=lambda n: self.read()))


class Item:
    def __init__(self, rid, top, parts):
        self.element_info = NS(automation_id="x.ui::chatlog::TextMessageWidget", runtime_id=rid, name="", control_type="")
        self.top = top
        self.parts = parts

    def rectangle(self):
        return NS(top=self.top)

    def descendants(self):
        return self.parts


reads = {"n": 0}


def cue_text():
    reads["n"] += 1
    return "" if reads["n"] <= 2 else "1st Latifa"  # the first two reads come back blank


old = [Item((42, i), i, [Part("a.QLabel", lambda: "host"), Part("a.QTextBrowser", lambda: f"salam {i}")]) for i in range(6)]
cue = Item((42, 99), 99, [Part("a.QLabel", lambda: "ameer_imam"), Part("a.QTextBrowser", cue_text)])
view = pt.View()
view.ok = True
follower = pt.MessageFollower()
view.elements = old
follower.new(view)
got = []
for _ in range(4):
    view.elements = old + [cue]
    got.append(follower.new(view))
check(got == [[], [], [("ameer_imam", "1st Latifa")], []],
      f"a blank first read is tried again and the cue is given once ({got})")
check(follower.read.get("42.99") == ("ameer_imam", "1st Latifa"), "the filled-in read is cached")

# Messages already read are not opened again.
counted = {"n": 0}


def counted_text():
    counted["n"] += 1
    return "hello"


once = Item((42, 7), 7, [Part("a.QLabel", lambda: "x"), Part("a.QTextBrowser", counted_text)])
follower2 = pt.MessageFollower()
for _ in range(4):
    view.elements = [once]
    follower2.new(view)
check(counted["n"] == 1, f"a read message is opened once ({counted['n']} reads)")

print(f"{failures} failure(s)")
sys.exit(1 if failures else 0)
