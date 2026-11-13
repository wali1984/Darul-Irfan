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
outside 15 s of the dua or after the room's sound ended.

Then Shajra cues that come early by mistake (the 13 November review): one
3 s after each labelled call from the 1st Latifa to Masjid-e-Nabawi (a call
misread as the Shajra), and one every 15 s through Masjid-e-Nabawi (talk
misread). The relay arms the chant rule only for a Shajra after at least
CHANT_AFTER_FOR s of Masjid-e-Nabawi (relay_agent), so a misread call is
never armed; an armed one must not show the card before the real Shajra."""

from __future__ import annotations

import sys
import wave
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "relay"))
from room_levels import CHANT_BACKGROUND, RoomLevels, chant_over  # noqa: E402

CHANT_AFTER, CHANT_AFTER_FOR = "masjid-nabawi", 45.0  # as in relay_agent (which needs Paltalk to import)
GROUND = {"tahajjud-20261109.wav": "t9", "tahajjud-20261110.wav": "t10",
          "tahajjud-20261111.wav": "t11", "tahajjud-20261112.wav": "t12"}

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
    failures += false_cues()
    print(f"{failures} failure(s)")
    return failures


def false_cues() -> int:
    """Early Shajra cues: armed only after CHANT_AFTER_FOR s of Masjid-e-
    Nabawi, and an armed one shows no card before the real Shajra."""
    import json
    failures = 0
    for name, (begins, _cue, _dua, ends) in CASES.items():
        path, truth = FOLDER / name, FOLDER / "ground-truth" / f"{GROUND[name]}.json"
        if not path.exists() or not truth.exists():
            continue
        calls = [(float(c["t"]), c["stage"]) for c in json.loads(truth.read_text(encoding="utf-8"))["calls"]]
        stages = [(t, st) for t, st in calls if t < begins - 1]
        meter = levels(path, max(stages[0][0] - CHANT_BACKGROUND - 10, 0), begins + 30)
        tries = [(t + 3, before, t - bt) for (bt, before), (t, _st) in zip(stages, stages[1:])]  # a call misread
        nabawi = next(t for t, st in stages if st == CHANT_AFTER)
        tries += [(nabawi + k, CHANT_AFTER, k) for k in range(15, int(begins - nabawi), 15)]  # talk misread
        armed = early = 0
        for cue, before, lasted in tries:
            if not (before == CHANT_AFTER and lasted >= CHANT_AFTER_FOR):
                continue
            armed += 1
            for now in range(int(cue) + 1, int(begins)):
                why = chant_over(meter.since(now - CHANT_BACKGROUND), cue, now)
                if why:
                    early += 1
                    print(f"FAIL  {name} early Shajra cue at {cue:.0f}: Dua card at {now}, before the real Shajra ({begins:.0f}) {why}")
                    break
        failures += early
        print(f"{'PASS' if not early else 'FAIL'}  {name}: {len(tries)} early Shajra cues, {armed} armed,"
              f" {early} with a card before the real Shajra")
    return failures


if __name__ == "__main__":
    sys.exit(main())
