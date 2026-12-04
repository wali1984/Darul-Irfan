"""The follower in a process of its own (4 December).

The follower (audio_picker.Picker: the Zikr's stages from the room's sound)
ran on threads of the relay's one Python process, beside the reading of
Paltalk's window. In a full room that reading holds the interpreter for most
of 15-30 s in every minute and its garbage collections stop every thread for
up to 3.8 s; the follower's sound queue was a second deep, so its sound was
dropped (170 blocks in the four minutes before the 1st Latifa on 4 December)
and its readings ran three to four times late. From 24 November to 4 December
a card of the opening was shown in 6 of 21 sessions, the whole opening in 3;
the recordings still kept (8), read with nothing else in the process, all
give the whole opening.

Here the follower has its own interpreter: nothing the relay's process does
can hold it, and no sound is ever dropped on the way to it - sound that
arrives late is read late, in order. The relay's side (FollowerProcess) has
the Picker's interface, so relay_agent uses either the same way:

    feed(samples)   16 kHz mono int16
    reset(), announce(), speaker_on(), warm_in_background(), tahajjud
    clock, heard, dropped, skipped, check_seconds, scorer, load_problem
    on_stage(stage, why) -> None | False, current_stage() -> str | None

Run as a script it is the child: frames on stdin, frames on stdout (its own
prints and any library's go to stderr, which the relay appends to
follower.log). A frame is one type byte, a 4-byte length, the payload.

    relay -> child   A audio   R reset   T tahajjud (0/1)   N announce
                     O speaker on   W warm   S the platform's stage (utf-8,
                     empty: none)   Y the answer to a stage given (json)
    child -> relay   L a log line   G a stage given (json: n, stage, why)
                     H health (json, once a second)

A child that dies, or whose health stops while sound is being sent, is
started again: the new follower begins from the platform's stage, as a relay
restarted in the middle of a Zikr does."""

from __future__ import annotations

import json
import os
import struct
import subprocess
import sys
import threading
import time
from collections import deque
from pathlib import Path

HEALTH_EVERY = 1.0       # the child's health frames
ANSWER_WAIT = 3.0        # the child waits this long for the relay's answer to a stage given
SILENT_RESTART = 60.0    # no health for this long while sound is being sent: the child is started again
RESTART_GAP = 5.0        # between two starts
QUEUE_MAX_S = 600.0      # the child keeps at most this much unread sound (never reached unless it is stuck)


def _frame(kind: bytes, payload: bytes = b"") -> bytes:
    return kind + struct.pack("<I", len(payload)) + payload


def _write_all(pipe, data: bytes) -> None:  # noqa: ANN001 - an unbuffered pipe
    view = memoryview(data)
    while len(view):
        done = pipe.write(view)
        view = view[done if done else len(view):]


def _read_exact(read, count: int) -> bytes | None:  # noqa: ANN001
    parts = []
    while count:
        part = read(count)
        if not part:
            return None
        parts.append(part)
        count -= len(part)
    return b"".join(parts)


def _read_frame(read) -> tuple[bytes, bytes] | None:  # noqa: ANN001
    head = _read_exact(read, 5)
    if head is None:
        return None
    (length,) = struct.unpack("<I", head[1:])
    payload = _read_exact(read, length) if length else b""
    if payload is None:
        return None
    return head[:1], payload


# MARK: - The relay's side

class FollowerProcess:
    """The Picker's interface over a child process (see the module's text)."""

    def __init__(self, on_stage, current_stage, model_name: str = "base", call_model: str = "small",  # noqa: ANN001
                 threads: int = 4, module: str = "audio_picker", priority: str = "same",
                 log_path: Path | None = None, python: str | None = None) -> None:
        self.on_stage = on_stage
        self.current_stage = current_stage
        self.args = {"model_name": model_name, "call_model": call_model, "threads": threads, "module": module}
        self.priority = priority
        self.log_path = log_path or Path(__file__).resolve().parent / "follower.log"
        self.python = python or self._python()
        self.child: subprocess.Popen | None = None
        self.write_lock = threading.Lock()
        self.started_at = 0.0
        self.starts = 0
        self.health_at = 0.0
        self.fed_at = 0.0
        self.sent_stage: object = object()
        self._tahajjud = False
        # What the Picker shows the relay (from the child's health frames).
        self.clock = 0.0
        self.heard: list = []
        self.dropped = 0
        self.skipped = 0
        self.check_seconds: list = []
        self.scorer = None            # truthy once the child's call model is loaded
        self.load_problem: str | None = None
        self.behind = 0.0             # seconds of sound the child has not read yet
        self.pid: int | None = None
        self._start()
        threading.Thread(target=self._watch, daemon=True, name="follower-watch").start()

    @staticmethod
    def _python() -> str:
        """python.exe beside this interpreter: the child talks over its
        standard handles, which pythonw does not have."""
        here = Path(sys.executable)
        plain = here.with_name("python.exe")
        return str(plain if here.name.lower() == "pythonw.exe" and plain.exists() else here)

    # The Picker's methods.

    @property
    def tahajjud(self) -> bool:
        return self._tahajjud

    @tahajjud.setter
    def tahajjud(self, value) -> None:  # noqa: ANN001
        self._tahajjud = bool(value)
        self._send(b"T", b"1" if self._tahajjud else b"0")

    def reset(self) -> None:
        self._send(b"R")

    def announce(self) -> None:
        self._send(b"N")

    def speaker_on(self) -> None:
        self._send(b"O")

    def warm_in_background(self) -> None:
        self._send(b"W")

    def feed(self, samples) -> None:  # noqa: ANN001 - int16 mono 16 kHz
        stage = self._stage()
        if stage != self.sent_stage:
            if self._send(b"S", (stage or "").encode("utf-8")):
                self.sent_stage = stage
        self.fed_at = time.monotonic()
        self._send(b"A", samples.tobytes())

    def stop(self) -> None:
        child, self.child = self.child, None
        if child is not None:
            try:
                child.stdin.close()
            except Exception:  # noqa: BLE001
                pass
            try:
                child.wait(3)
            except Exception:  # noqa: BLE001
                child.kill()

    # The child.

    def _stage(self) -> str | None:
        try:
            return self.current_stage()
        except Exception:  # noqa: BLE001
            return None

    def _say(self, line: str) -> None:
        try:
            self.on_stage(None, line)
        except Exception:  # noqa: BLE001
            pass

    def _start(self) -> None:
        self.started_at = time.monotonic()
        self.starts += 1
        flags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
        if self.priority == "normal":
            flags |= getattr(subprocess, "NORMAL_PRIORITY_CLASS", 0)
        try:
            errors = open(self.log_path, "ab", buffering=0)  # noqa: SIM115 - the child's for its whole life
        except Exception:  # noqa: BLE001
            errors = subprocess.DEVNULL
        try:
            child = subprocess.Popen(
                [self.python, "-u", str(Path(__file__).resolve()), json.dumps(self.args)],
                stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=errors, bufsize=0,
                cwd=str(Path(__file__).resolve().parent), creationflags=flags)
        except Exception as error:  # noqa: BLE001
            self.child = None
            self.load_problem = f"the follower's process did not start: {error!r}"[:200]
            self._say(self.load_problem)
            return
        finally:
            if errors is not subprocess.DEVNULL:
                errors.close()
        self.child, self.pid = child, child.pid
        self.health_at = time.monotonic()
        self.sent_stage = object()
        self.scorer = None
        threading.Thread(target=self._read, args=(child,), daemon=True, name="follower-read").start()
        self._send(b"T", b"1" if self._tahajjud else b"0")
        if self.starts > 1:
            # A child started again in a session: it begins from the platform's
            # stage (sent with the next sound); the join's calls are not made
            # again - a reset now would be a new join in the middle of a Zikr.
            self._say(f"the follower's process started again (start {self.starts}, pid {child.pid})")
        else:
            self._say(f"the follower in its own process (pid {child.pid}, {self.priority} priority)")

    def _send(self, kind: bytes, payload: bytes = b"") -> bool:
        child = self.child
        if child is None or child.poll() is not None:
            return False
        try:
            with self.write_lock:
                _write_all(child.stdin, _frame(kind, payload))
            return True
        except Exception:  # noqa: BLE001 - the child went: _watch starts another
            return False

    def _read(self, child: subprocess.Popen) -> None:
        read = child.stdout.read
        while True:
            try:
                frame = _read_frame(read)
            except Exception:  # noqa: BLE001
                frame = None
            if frame is None:
                return
            kind, payload = frame
            try:
                if kind == b"H":
                    health = json.loads(payload)
                    self.health_at = time.monotonic()
                    self.clock = health["clock"]
                    self.heard = [tuple(pair) for pair in health["heard"]]
                    self.dropped, self.skipped = health["dropped"], health["skipped"]
                    self.check_seconds = health["checks"]
                    self.scorer = True if health["model"] == "ok" else None
                    self.load_problem = health["problem"]
                    self.behind = health["behind"]
                elif kind == b"L":
                    self.on_stage(None, payload.decode("utf-8", "replace"))
                elif kind == b"G":
                    given = json.loads(payload)
                    answer = None
                    try:
                        answer = self.on_stage(given["stage"], given["why"])
                    finally:
                        self._send(b"Y", json.dumps({"n": given["n"], "r": answer is False}).encode())
            except Exception as error:  # noqa: BLE001 - one bad frame must not end the reading
                self._say(f"a frame from the follower's process was not understood: {error!r}")

    def _watch(self) -> None:
        while True:
            time.sleep(1.0)
            child = self.child
            now = time.monotonic()
            if now - self.started_at < RESTART_GAP:
                continue
            gone = child is None or child.poll() is not None
            silent = (not gone and now - self.fed_at < 5.0 and now - self.health_at > SILENT_RESTART)
            if not (gone or silent):
                continue
            if silent:
                self._say(f"the follower's process has said nothing for {now - self.health_at:.0f} s: started again")
                try:
                    child.kill()
                except Exception:  # noqa: BLE001
                    pass
            elif child is not None:
                self._say(f"the follower's process ended (code {child.returncode}): started again; see {self.log_path.name}")
            self._start()


# MARK: - The child

def _child(args: dict) -> None:
    import importlib
    import queue

    import numpy as np

    # Frames go out on the handle the relay gave as stdout; anything printed
    # (by this code or a library) goes to stderr instead and cannot break a frame.
    out = os.fdopen(os.dup(1), "wb", buffering=0)
    os.dup2(2, 1)
    sys.stdout = sys.stderr
    stdin = os.fdopen(os.dup(0), "rb", buffering=0)
    out_lock = threading.Lock()

    def send(kind: bytes, payload: bytes = b"") -> None:
        try:
            with out_lock:
                _write_all(out, _frame(kind, payload))
        except Exception:  # noqa: BLE001 - the relay went
            os._exit(0)

    state = {"stage": None, "n": 0, "queued": 0}
    answers: dict[int, bool] = {}
    answered = threading.Condition()

    def on_stage(stage, why):  # noqa: ANN001, ANN202
        if stage is None:
            send(b"L", str(why).encode("utf-8", "replace"))
            return None
        with answered:
            state["n"] += 1
            n = state["n"]
        send(b"G", json.dumps({"n": n, "stage": stage, "why": str(why)}).encode())
        end = time.monotonic() + ANSWER_WAIT
        with answered:
            while n not in answers:
                left = end - time.monotonic()
                if left <= 0:
                    return None
                answered.wait(left)
            return False if answers.pop(n) else None

    module = importlib.import_module(args.get("module", "audio_picker"))
    picker = module.Picker(on_stage, lambda: state["stage"], model_name=args.get("model_name", "base"),
                           call_model=args.get("call_model", "small"), threads=int(args.get("threads", 4)))
    work: queue.Queue = queue.Queue()

    def read() -> None:
        while True:
            frame = _read_frame(stdin.read)
            if frame is None:
                os._exit(0)  # the relay closed the pipe (or ended): nothing to follow for
            kind, payload = frame
            if kind == b"Y":
                answer = json.loads(payload)
                with answered:
                    answers[answer["n"]] = bool(answer["r"])
                    answered.notify_all()
            elif kind == b"S":
                state["stage"] = payload.decode("utf-8") or None
            else:
                if kind == b"A":
                    state["queued"] += len(payload) // 2
                work.put((kind, payload))

    def health() -> None:
        while True:
            time.sleep(HEALTH_EVERY)
            try:
                model = "ok" if getattr(picker, "scorer", None) is not None else (
                    "MISSING" if getattr(picker, "load_problem", None) else "loading")
                send(b"H", json.dumps({
                    "clock": float(picker.clock), "heard": [[float(t), bool(talk)] for t, talk in list(getattr(picker, "heard", []) or [])],
                    "dropped": int(getattr(picker, "dropped", 0)), "skipped": int(getattr(picker, "skipped", 0)),
                    "checks": [float(s) for s in list(getattr(picker, "check_seconds", []) or [])],
                    "model": model, "problem": getattr(picker, "load_problem", None),
                    "behind": round(state["queued"] / 16000.0, 2)}).encode())
            except Exception as error:  # noqa: BLE001
                print(f"health: {error!r}", file=sys.stderr, flush=True)

    threading.Thread(target=read, daemon=True, name="follower-in").start()
    threading.Thread(target=health, daemon=True, name="follower-health").start()
    picker.warm_in_background()
    while True:
        kind, payload = work.get()
        try:
            if kind == b"A":
                state["queued"] -= len(payload) // 2
                if state["queued"] > QUEUE_MAX_S * 16000:
                    continue  # stuck for ten minutes: the oldest sound goes (never seen; said by `behind`)
                picker.feed(np.frombuffer(payload, dtype=np.int16))
            elif kind == b"R":
                picker.reset()
            elif kind == b"T":
                picker.tahajjud = payload == b"1"
            elif kind == b"N":
                picker.announce()
            elif kind == b"O":
                picker.speaker_on()
            elif kind == b"W":
                picker.warm_in_background()
        except Exception as error:  # noqa: BLE001 - one bad block must not end the follower
            send(b"L", f"{error!r}".encode("utf-8", "replace"))


if __name__ == "__main__":
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    _child(json.loads(sys.argv[1]) if len(sys.argv) > 1 else {})
