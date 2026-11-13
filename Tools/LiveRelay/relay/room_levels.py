"""How loud the room has been, one figure a second, and the Tahajjud's
"the Shajra's chant has stopped" read from it.

The Tahajjud has no Bayan after the Zikr and nobody types aameen, so until
now the Dua card came only after the room closed - over silence, 1-2 minutes
after the real dua (9-12 November). The Shajra is chanted loud, line after
line, 10-25 dB over the room's own sound; the dua that follows is quiet (or
not heard at all). So the dua begins when the loud chant stops.

Measured on the four Tahajjud recordings (tests/replay_tahajjud_dua.py):
past its first 30 s the chant pauses at most 3 s between lines, and the
rule below lands 2 s before to 15 s after the real dua on all four (the
latest is 10 November, whose short dua was said as loud as the Shajra), for
a quick, the live and a late cue, and before the room closed every time.
4 s of quiet, 7-9 dB and any background window of 2-5 minutes all gave the
same; 5 s of quiet put 10 November 16 s late."""

from __future__ import annotations

import math
import threading
import time
from collections import deque

import numpy as np

CHANT_MIN = 30.0        # seconds after the Shajra's cue before its chant can be over (its lines run ~60-95 s)
CHANT_QUIET = 4         # seconds with no loud second that end it (its lines pause 3 s at most)
CHANT_OVER = 8.0        # dB over the room's background that make a second loud (chant: 10-25 dB over)
CHANT_BACKGROUND = 180  # seconds the background is taken from (60 s inside a long Shajra is mostly chant)
CHANT_PERCENTILE = 10   # ...as this percentile of them
CHANT_LOUD = 15         # loud seconds since the cue that prove a chant was heard (a Muraqaba's silence is not one)
CHANT_CAP = 150.0       # seconds after the cue when a chant that never stopped is over anyway


class RoomLevels:
    """The room's loudness: each 20 ms block's RMS in dB, and each second's
    median of them kept for KEEP seconds. Fed from the sound card's callback,
    so it does as little as it can there."""

    KEEP = 900

    def __init__(self) -> None:
        self.seconds: deque[tuple[int, float]] = deque(maxlen=self.KEEP)
        self.second: int | None = None
        self.blocks: list[float] = []
        self.lock = threading.Lock()

    def add(self, samples: np.ndarray, now: float | None = None) -> None:
        second = int(time.time() if now is None else now)
        x = samples.reshape(-1)[::4].astype(np.float32)
        level = 20 * math.log10(math.sqrt(float(np.mean(x * x))) + 1) if x.size else 0.0
        with self.lock:
            if second != self.second:
                if self.blocks:
                    self.seconds.append((self.second, float(np.median(self.blocks))))
                self.second, self.blocks = second, []
            self.blocks.append(level)

    def since(self, start: float) -> list[tuple[int, float]]:
        """(second, dB) for every whole second from `start` on."""
        with self.lock:
            return [(s, db) for s, db in self.seconds if s >= start]


def chant_over(levels: list[tuple[int, float]], cue_at: float, now: float) -> str | None:
    """Why the Shajra's chant is over by `now`, or None while it goes on.
    `levels` are (second, dB) reaching back CHANT_BACKGROUND before `now` at
    least; `cue_at` is when the Shajra's cue came."""
    if now - cue_at < CHANT_MIN:
        return None
    recent = [db for s, db in levels if now - CHANT_BACKGROUND <= s < now]
    if not recent:
        return None
    background = float(np.percentile(recent, CHANT_PERCENTILE))
    loud = [s for s, db in levels if cue_at <= s < now and db >= background + CHANT_OVER]
    # A chant is heard within CHANT_CAP of its cue or not at all: loud seconds
    # that only pile up later are the next call's voice after a cue that came
    # early by mistake (t9: a card 348 s after such a cue), not the Shajra.
    if sum(1 for s in loud if s < cue_at + CHANT_CAP) < CHANT_LOUD:
        return None  # no chant heard since the cue (a cue in a silent Muraqaba): nothing to end
    quiet = now - (loud[-1] + 1)
    if quiet >= CHANT_QUIET:
        return f"the Shajra's chant stopped {quiet:.0f} s ago ({len(loud)} loud seconds since its cue)"
    if now - cue_at >= CHANT_CAP:
        return f"{CHANT_CAP:.0f} s since the Shajra's cue ({len(loud)} loud seconds)"
    return None
