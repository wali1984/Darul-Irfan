"""A recorded Zikr played again through the listeners' buffer, with the
sound the cable lost that day lost again at the same places (the relay's
log says where: "[audio] capture lost 0.34 s of sound just before 10:35:45.3
(43294.4 s into the capture)"). The plain buffer of before 17 November and
the elastic one side by side: seconds of holes a listener got, minute by
minute, and how much slower the sound was played to have none.

    python tests/replay_elastic.py RECORDING.wav RELAY.log --first 43176 [--from 150] [--save 5010:5130 out-prefix]

--first   the capture's seconds at the recording's first sample
--from    seconds into the recording to start at (the Zikr going live)
--save    seconds into the recording, start:end; writes PREFIX-before.wav and
          PREFIX-after.wav (16 kHz mono) of what a listener heard"""
import argparse
import re
import sys
import wave
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "relay"))
from audio_io import FRAME, RATE, ElasticBuffer, PcmBuffer  # noqa: E402

LOST = re.compile(r"capture lost ([\d.]+) s of sound just before [\d:.]+ \(([\d.]+) s into the capture\)")


class Clock:
    now = 0.0

    def __call__(self) -> float:
        return self.now


def losses(log: Path, first: float, last: float) -> list[tuple[float, float]]:
    """(capture seconds, seconds lost) between two capture positions. A log
    holds many captures (each restart counts from zero): the newest run of
    lines that fits is taken."""
    found: list[tuple[float, float]] = []
    previous = -1.0
    for line in log.read_text(encoding="utf-8", errors="replace").splitlines():
        match = LOST.search(line)
        if not match:
            continue
        at, lost = float(match.group(2)), float(match.group(1))
        if at < previous - 5:      # a new capture began
            found = []
        previous = at
        if first <= at <= last:
            found.append((at, lost))
    return found


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("recording", type=Path)
    parser.add_argument("log", type=Path)
    parser.add_argument("--first", type=float, required=True)
    parser.add_argument("--from", dest="start", type=float, default=0.0)
    parser.add_argument("--save", nargs=2, action="append", default=[])
    args = parser.parse_args()

    with wave.open(str(args.recording), "rb") as file:
        assert file.getframerate() == 16000 and file.getnchannels() == 1, "a 16 kHz mono session recording"
        sound = np.frombuffer(file.readframes(file.getnframes()), dtype=np.int16)
    begin = int(args.start * 50)
    blocks = len(sound) // 320
    events = losses(args.log, args.first + args.start, args.first + blocks / 50)
    lost_before = np.zeros(blocks + 1)
    for at, lost in events:
        block = int((at - args.first) * 50)
        if begin <= block <= blocks:
            lost_before[block] += lost
    lost_before = np.cumsum(lost_before)
    lost_before -= lost_before[begin]
    print(f"{args.recording.name}: {(blocks - begin) / 50 / 60:.1f} minutes replayed, {len(events)} losses, {sum(l for _, l in events):.1f} s of sound lost by the cable")

    saves = [(float(span.split(":")[0]), float(span.split(":")[1]), prefix) for span, prefix in args.save]
    names = ("before", "after")
    clocks = (Clock(), Clock())
    buffers = (PcmBuffer(max_seconds=2.0, cushion=0.4), ElasticBuffer(clock=clocks[1]))
    kept = {(name, prefix): [] for name in names for _, _, prefix in saves}
    minutes: dict[int, list[float]] = {}
    slow_seconds = np.zeros(4)   # seconds played over 3%, 10%, 25%, 45% slower
    gap_before = [0, 0]
    # Holes that broke into sound: silence given within 0.3 s of sound that
    # was not quiet, before or after (a hole in the room's own quiet is not heard).
    loud_at = [-9.0, -9.0]
    hole = [None, None]          # [start, frames, sound just before it]
    in_sound = [[0, 0.0], [0, 0.0]]   # holes, seconds
    stretched_before = 0.0
    fed = begin
    wall = 0.0
    step = 0
    while fed < blocks or step < 50:
        wall = step * 0.02
        # The device hands over five 20 ms blocks every 100 ms, by its own
        # clock; each loss holds everything after it back for good.
        while fed < blocks and ((fed - begin) // 5 + 1) * 0.1 + lost_before[fed] <= wall + 1e-9:
            block = np.repeat(sound[fed * 320:(fed + 1) * 320], 3)
            pair = np.stack([block, block], axis=1)
            for buffer in buffers:
                buffer.write(pair)
            fed += 1
        if fed >= blocks:
            step += 1 if step < 50 else 0
            if all(b.held() < 0.1 if hasattr(b, "held") else b.frames == 0 for b in buffers):
                break
        position = fed / 50   # seconds into the recording, about what is being heard
        for index, (name, buffer) in enumerate(zip(names, buffers)):
            clocks[index].now = wall
            gap_then = buffer.gap_frames
            out = buffer.read(FRAME)
            gap = buffer.gap_frames - gap_then
            if gap:
                if hole[index] is None:
                    hole[index] = [wall, 0, wall - loud_at[index] <= 0.3]
                hole[index][1] += gap
            if int(np.abs(out[::8]).max()) >= 200:
                loud_at[index] = wall
                if hole[index] is not None and not hole[index][2] and wall - (hole[index][0] + hole[index][1] / RATE) <= 0.3:
                    hole[index][2] = True
            if hole[index] is not None and not gap and wall - (hole[index][0] + hole[index][1] / RATE) > 0.3:
                if hole[index][2]:
                    in_sound[index][0] += 1
                    in_sound[index][1] += hole[index][1] / RATE
                hole[index] = None
            for low, high, prefix in saves:
                if low <= position < high:
                    kept[(name, prefix)].append(out[:, 0].reshape(-1, 3).mean(axis=1).astype(np.int16))
        step += 1
        if step % 50 == 0:
            minute = int(wall // 60)
            row = minutes.setdefault(minute, [0.0, 0.0, 0.0])
            for index, buffer in enumerate(buffers):
                row[index] += (buffer.gap_frames - gap_before[index]) / RATE
                gap_before[index] = buffer.gap_frames
            made = (buffers[1].stretched_frames - stretched_before) / RATE
            stretched_before = buffers[1].stretched_frames
            row[2] += made
            for level, least in enumerate((0.03, 0.10, 0.25, 0.45)):
                if made / max(1e-9, 1 - made) > least:
                    slow_seconds[level] += 1
    total = wall
    print("minute   holes before   holes after   made by playing slower")
    for minute in sorted(minutes):
        before, after, made = minutes[minute]
        if before >= 3 or after > 0:
            print(f"  {minute:3d}      {before:6.1f} s      {after:6.1f} s      {made:6.1f} s")
    before = sum(row[0] for row in minutes.values())
    after = sum(row[1] for row in minutes.values())
    made = sum(row[2] for row in minutes.values())
    elastic = buffers[1]
    print(f"TOTAL over {total / 60:.1f} min: holes before {before:.1f} s ({buffers[0].underruns} holes), after {after:.1f} s ({elastic.underruns} holes); "
          f"{made:.1f} s made by playing slower; problem: {elastic.problem}")
    print(f"seconds played slower by more than 3%: {slow_seconds[0]:.0f}, 10%: {slow_seconds[1]:.0f}, 25%: {slow_seconds[2]:.0f}, 45%: {slow_seconds[3]:.0f} "
          f"(of {total:.0f}); minutes with any hole: before {sum(1 for r in minutes.values() if r[0] > 0)}, after {sum(1 for r in minutes.values() if r[1] > 0)}")
    print(f"holes that broke into sound: before {in_sound[0][0]} ({in_sound[0][1]:.1f} s), after {in_sound[1][0]} ({in_sound[1][1]:.1f} s)")
    slow = [steps * 0.015 for steps in elastic.voice_slow]
    print(f"of the sound that is not quiet: {slow[0]:.0f} s played over 3% slower, {slow[1]:.0f} s over 15%, {slow[2]:.0f} s over 35%")
    for (name, prefix), parts in kept.items():
        if parts:
            path = Path(f"{prefix}-{name}.wav")
            with wave.open(str(path), "wb") as file:
                file.setnchannels(1)
                file.setsampwidth(2)
                file.setframerate(16000)
                file.writeframes(np.concatenate(parts).tobytes())
            print(f"wrote {path} ({sum(len(p) for p in parts) / 16000:.0f} s)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
