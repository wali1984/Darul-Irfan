"""When the relay would show the Tahajjud's Dua card, replayed on the four
Tahajjud recordings (relay-recordings/, outside the repo):

    python tests/replay_tahajjud_dua.py [recordings folder]

Each recording is fed through room_levels.RoomLevels in 20 ms blocks, as the
relay's capture does, and room_levels.chant_over is asked every second from
the Shajra's cue, the way the relay asks it. Three cue times per Zikr: 3 s
after the Shajra began (a quick picker), the live relay's own cue (from
relay-log.txt), and 30 s after it began (a late typed or picker cue).

The real dua is from ground-truth/<key>.json and the levels: 9 November has
no dua label, so it is where the chant ends (2058, room silent at 2087);
11 November's dua is not audible, between the chant's end (2482) and the
sound's end (2498), so 2490. Prints each case; the exit code is the number
outside 15 s of the dua or after the room's sound ended."""

from __future__ import annotations

import sys
import wave
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "relay"))
from room_levels import CHANT_BACKGROUND, RoomLevels, chant_over  # noqa: E402

FOLDER = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[4] / "relay-recordings"
# recording: (Shajra begins, the live relay's shajra cue, the real dua, the room's sound ends), seconds into the file
CASES = {
    "tahajjud-20261109.wav": (1998.1, 2001, 2058, 2087),
    "tahajjud-20261110.wav": (2420.6, 2431, 2478, 2510),
    "tahajjud-20261111.wav": (2401.5, 2410, 2490, 2498),
    "tahajjud-20261112.wav": (5337.3, 5365, 5398, 5430),
}
TOLERANCE = 15


def levels(path: Path, start: float, end: float) -> RoomLevels:
    with wave.open(str(path), "rb") as wav:
        rate = wav.getframerate()
        wav.setpos(int(start * rate))
        samples = np.frombuffer(wav.readframes(int((end - start) * rate)), dtype=np.int16)
    meter = RoomLevels()
    block = rate // 50
    for i in range(len(samples) // block):
        meter.add(samples[i * block:(i + 1) * block], start + i / 50)
    return meter


def main() -> int:
    failures = 0
    for name, (begins, live_cue, dua, ends) in CASES.items():
        path = FOLDER / name
        if not path.exists():
            print(f"SKIP  {name}: not in {FOLDER}")
            continue
        meter = levels(path, begins - CHANT_BACKGROUND - 60, ends + 60)
        for label, cue in (("quick cue", begins + 3), ("live cue", live_cue), ("late cue", begins + 30)):
            shown, why = None, ""
            for now in range(int(cue) + 1, int(cue) + 400):
                why = chant_over(meter.since(now - CHANT_BACKGROUND), cue, now)
                if why:
                    shown = now
                    break
            ok = shown is not None and abs(shown - dua) <= TOLERANCE and shown < ends
            failures += 0 if ok else 1
            print(f"{'PASS' if ok else 'FAIL'}  {name} {label} at {cue:.0f}: Dua card at {shown} "
                  f"(real dua {dua}, {'' if shown is None else f'{shown - dua:+d} s, '}sound ends {ends}) {why or ''}")
    print(f"{failures} failure(s)")
    return failures


if __name__ == "__main__":
    sys.exit(main())
