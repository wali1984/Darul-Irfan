"""The follower's own process (relay/follower_process.py): what the relay
sends arrives in order and whole, a stage given comes back with the relay's
answer, the platform's stage is known to the child, and a child that dies is
started again.     python tests/test_follower_process.py"""
import os
import sys
import time
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "relay"))
os.environ["PYTHONPATH"] = str(HERE) + os.pathsep + os.environ.get("PYTHONPATH", "")
import follower_process as fp  # noqa: E402

failures = []


def check(ok: bool, what: str) -> None:
    print(("ok   " if ok else "FAIL ") + what)
    if not ok:
        failures.append(what)


def wait(condition, seconds: float = 10.0) -> bool:
    end = time.time() + seconds
    while time.time() < end:
        if condition():
            return True
        time.sleep(0.05)
    return False


lines: list[str] = []
given: list[tuple[str, str]] = []
platform = {"stage": None, "refuse": False}


def on_stage(stage, why):
    if stage is None:
        lines.append(why)
        return None
    given.append((stage, why))
    return False if platform["refuse"] else None


log = HERE / "follower-test.log"
follower = fp.FollowerProcess(on_stage, lambda: platform["stage"], module="fake_follower_picker", threads=3, log_path=log)
check(wait(lambda: any("fake picker made (base, small, 3 threads)" in line for line in lines)), "the child starts and makes its picker with the relay's settings")
check(any("the follower in its own process" in line for line in lines), "the relay says the follower has its own process")

block = np.zeros(320, dtype=np.int16)
for _ in range(500):                     # 10 s of sound, as fast as it can be written
    follower.feed(block)
check(wait(lambda: abs(follower.clock - 10.0) < 1e-6, 5), f"every block arrives: the child's clock is {follower.clock} s after 10 s fed")
check(follower.behind == 0.0, "nothing is left unread")
check(follower.scorer is not None and list(follower.check_seconds) == [1.5, 2.5], "the health line's values come across (model, call checks)")

follower.reset(); follower.tahajjud = True; follower.speaker_on(); follower.announce()
follower.feed(block)
check(wait(lambda: lines[-4:] and [l for l in lines if l in ("reset", "tahajjud True", "speaker_on", "announce")][-4:] == ["reset", "tahajjud True", "speaker_on", "announce"]),
      "reset, tahajjud, speaker_on and announce reach the picker in order")

platform["stage"] = "latifa-1"
follower.feed(block)
check(wait(lambda: "platform latifa-1" in lines), "the child's current_stage() is the platform's stage")
platform["stage"] = None
follower.feed(block)
check(wait(lambda: lines[-1] == "platform None"), "... and None again when the platform shows none")

heard = block.copy(); heard[0] = 111
follower.feed(heard)
check(wait(lambda: "answer None" in lines) and given[-1] == ("latifa-2", "heard in the test"), "a stage given reaches the relay; its answer None goes back")
platform["refuse"] = True
follower.feed(heard)
check(wait(lambda: "answer False" in lines), "the relay's refusal (False) goes back to the picker")
check(wait(lambda: len(follower.heard) == 2 and follower.heard[-1][1] is True), "the talk readings come across (heard)")

first = follower.pid
dead = block.copy(); dead[0] = 32000
follower.feed(dead)
check(wait(lambda: follower.pid != first and any("ended (code 7): started again" in line for line in lines), 15), "a child that dies is started again, and the relay says so")
platform["stage"] = "latifa-4"
check(wait(lambda: (follower.feed(block), "platform latifa-4" in lines)[1], 10), "the new child knows the platform's stage and reads on")
check(follower.tahajjud is True and any(l == "tahajjud True" for l in lines[-6:]), "the new child is told the session is a Tahajjud")

started = time.perf_counter()
for _ in range(3000):
    follower.feed(block)
cost = (time.perf_counter() - started) / 60.0
check(cost < 0.05, f"sending a minute of sound costs the relay {cost * 100:.2f}% of a processor")

follower.stop()
check(wait(lambda: follower.child is None), "stop() ends the child")
try:
    log.unlink()
except OSError:
    pass
print("\n" + ("ALL PASS" if not failures else f"{len(failures)} FAILED: " + "; ".join(failures)))
sys.exit(1 if failures else 0)
