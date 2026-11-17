"""The listeners' sound over the server's freezes (17 November 2026): the
cable hands over less sound than time passes, and the buffer plays slightly
slower instead of leaving holes. Synthetic sound and a simulated clock.

    python tests/test_elastic_buffer.py"""
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "relay"))
import audio_io  # noqa: E402
from audio_io import CHANNELS, FRAME, RATE, ElasticBuffer, PcmBuffer  # noqa: E402

RNG = np.random.default_rng(17)


class Clock:
    def __init__(self) -> None:
        self.now = 1000.0

    def __call__(self) -> float:
        return self.now


def tone(seconds: float, hz: float = 220.0, level: float = 8000.0, start: int = 0) -> np.ndarray:
    t = (np.arange(int(seconds * RATE)) + start) / RATE
    wave = (np.sin(2 * np.pi * hz * t) * level).astype(np.int16)
    return np.stack([wave, wave], axis=1)


def voice(seconds: float) -> np.ndarray:
    """A voice-like sound: a pitch that glides, harmonics, syllables."""
    n = int(seconds * RATE)
    t = np.arange(n) / RATE
    pitch = 130 + 30 * np.sin(2 * np.pi * 0.7 * t)
    phase = 2 * np.pi * np.cumsum(pitch) / RATE
    wave = sum(np.sin(k * phase) / k for k in range(1, 9))
    wave = wave * (0.55 + 0.45 * np.sin(2 * np.pi * 3.1 * t)) * 5000
    wave = wave.astype(np.int16)
    return np.stack([wave, wave], axis=1)


def run(buffer, clock: Clock, sound: np.ndarray, freezes: dict[int, float], seconds: float) -> np.ndarray:
    """Plays `sound` through `buffer`: the cable hands over 20 ms blocks by
    its own clock, which stands still for freezes[block] seconds before that
    block (the sound after it simply comes later); the reader takes 20 ms
    every 20 ms of wall time. Returns what the reader got."""
    out = []
    wall, fed, due = 0.0, 0, 0.0
    blocks = len(sound) // FRAME
    for step in range(int(seconds * 50)):
        wall = step * 0.02
        while fed < blocks and due <= wall + 1e-9:
            due += freezes.get(fed, 0.0)
            if due > wall + 1e-9:
                freezes = {k: v for k, v in freezes.items() if k != fed}
                continue
            buffer.write(sound[fed * FRAME:(fed + 1) * FRAME])
            fed += 1
            due += 0.02
        clock.now = 1000.0 + wall
        out.append(buffer.read(FRAME))
    return np.concatenate(out)


def every(seconds: float, freeze: float, total: float) -> dict[int, float]:
    """A freeze of `freeze` seconds every `seconds` of the cable's sound."""
    return {int(at * 50): freeze for at in np.arange(seconds, total, seconds)}


def holes(out: np.ndarray) -> float:
    """Seconds of silence inside the played sound (after it began): runs of
    1 ms and more of exact zero (one zero sample is a wave crossing zero)."""
    silent = (np.abs(out).max(axis=1) == 0)
    begun = int(np.argmax(~silent)) if (~silent).any() else len(out)
    silent = silent[begun:].astype(np.int8)
    edges = np.diff(np.concatenate(([0], silent, [0])))
    starts, ends = np.flatnonzero(edges == 1), np.flatnonzero(edges == -1)
    runs = ends - starts
    return float(runs[runs >= RATE // 1000].sum()) / RATE


def pitch_of(out: np.ndarray) -> float:
    wave = out[:, 0].astype(np.float64)
    loud = np.abs(wave) > 0
    first, last = np.argmax(loud), len(wave) - np.argmax(loud[::-1])
    wave = wave[first:last]
    crossings = np.sum((wave[:-1] < 0) & (wave[1:] >= 0))
    return crossings / (len(wave) / RATE)


def test_untouched_when_the_sound_keeps_coming() -> None:
    clock = Clock()
    buffer = ElasticBuffer(clock=clock)
    sound = np.clip(RNG.normal(0, 3000, (20 * RATE, CHANNELS)), -30000, 30000).astype(np.int16)
    out = run(buffer, clock, sound, {}, 20)
    begun = int(np.argmax(np.abs(out).max(axis=1) > 0)) // FRAME * FRAME   # the read it began in (a fade-in starts at zero)
    played = out[begun:]
    # The first 15 ms fade in (the start of any playing); from there on the
    # sound is the sound that came, sample for sample.
    fade = audio_io.STRETCH_HOP
    assert begun / RATE <= audio_io.ELASTIC_TARGET + 0.1, begun / RATE
    assert np.array_equal(played[fade:], sound[fade:len(played)]), "sound changed with nothing lost"
    assert buffer.gap_frames == 0 and buffer.underruns == 0
    assert buffer.stretched_frames == 0 and buffer.squeezed_frames == 0
    print("ok  untouched when the sound keeps coming (sample for sample)")


def test_no_holes_at_ten_percent_lost() -> None:
    clock = Clock()
    total = 60
    freezes = every(2.0, 0.2, total)                 # 10% of the time
    plain = PcmBuffer(max_seconds=2.0, cushion=0.4)
    old = run(plain, Clock(), tone(total), dict(freezes), total)
    buffer = ElasticBuffer(clock=clock)
    new = run(buffer, clock, tone(total), dict(freezes), total)
    assert holes(old) > 4.0, holes(old)              # the plain buffer: every freeze a hole
    assert holes(new) == 0.0 and buffer.gap_frames == 0, (holes(new), buffer.gap_frames)
    assert abs(pitch_of(new) - 220.0) < 1.0, pitch_of(new)   # slower, at the same pitch
    jumps = np.abs(np.diff(new[:, 0].astype(np.int32)))
    assert jumps.max() <= 1.6 * np.abs(np.diff(tone(1)[:, 0].astype(np.int32))).max(), jumps.max()  # no clicks
    assert 4.0 < buffer.stretched_frames / RATE < 6.5, buffer.stretched_frames / RATE
    print(f"ok  10% lost: plain {holes(old):.1f} s of holes, elastic 0.0 s (pitch {pitch_of(new):.1f} Hz, "
          f"{buffer.stretched_frames / RATE:.1f} s made by playing slower)")


def test_voice_and_big_freezes() -> None:
    clock = Clock()
    total = 60
    freezes = {int(at * 50): size for at, size in ((5, 0.3), (9, 0.6), (9.5, 0.3), (20, 0.9), (31, 0.2), (31.4, 0.35), (45, 0.7))}
    sound = voice(total)
    old = run(PcmBuffer(max_seconds=2.0, cushion=0.4), Clock(), sound, dict(freezes), total)
    buffer = ElasticBuffer(clock=clock)
    new = run(buffer, clock, sound, dict(freezes), total)
    assert holes(old) > 2.5, holes(old)
    assert holes(new) == 0.0, holes(new)
    level = float(np.sqrt(np.mean(new[RATE * 2:, 0].astype(np.float64) ** 2)))
    source = float(np.sqrt(np.mean(sound[:, 0].astype(np.float64) ** 2)))
    assert 0.8 < level / source < 1.2, level / source   # joined wave to wave: no cancelling, no doubling
    print(f"ok  a voice over freezes of 0.2-0.9 s: plain {holes(old):.1f} s of holes, elastic 0.0 s (level {level / source:.2f} of the source)")


def test_quiet_is_drawn_out_first() -> None:
    clock = Clock()
    total = 40
    sound = np.concatenate([tone(2), np.zeros((6 * RATE, CHANNELS), np.int16)] * 5)
    freezes = every(1.0, 0.25, total)                # a quarter of the time gone
    buffer = ElasticBuffer(clock=clock)
    new = run(buffer, clock, sound, dict(freezes), total)
    assert buffer.gap_frames == 0 and buffer.underruns == 0, (buffer.gap_frames, buffer.underruns)
    print("ok  25% lost in a mostly quiet room: no underrun (the quiet is drawn out)")


def test_more_lost_than_can_be_hidden() -> None:
    clock = Clock()
    total = 40
    freezes = every(1.0, 1.0, total)                 # half of the time gone
    old_buffer = PcmBuffer(max_seconds=2.0, cushion=0.4)
    old = run(old_buffer, Clock(), tone(total), dict(freezes), total)
    buffer = ElasticBuffer(clock=clock)
    new = run(buffer, clock, tone(total), dict(freezes), total)
    assert buffer.underruns > 0 and buffer.gap_frames > 0
    assert holes(new) < 0.7 * holes(old), (holes(new), holes(old))
    assert buffer.problem is None
    print(f"ok  50% lost: holes remain, fewer ({holes(old):.1f} s -> {holes(new):.1f} s), counted as before")


def test_the_switch_and_a_fault_fall_back_to_the_plain_buffer() -> None:
    clock = Clock()
    buffer = ElasticBuffer(clock=clock)
    sound = tone(20)
    real = audio_io.elastic_switch
    state = {"off": ""}
    audio_io.elastic_switch = lambda: state["off"]
    try:
        first = run(buffer, clock, sound[:10 * RATE], {}, 10)
        state["off"] = "elastic-off.flag"
        clock.now += 2
        rest = []
        for block in range(500):
            buffer.write(sound[10 * RATE + block * FRAME:10 * RATE + (block + 1) * FRAME])
            clock.now += 0.02
            rest.append(buffer.read(FRAME))
        out = np.concatenate([first] + rest)
        assert buffer.plain == "elastic-off.flag"
        assert holes(out) < 0.05, holes(out)
        assert abs(pitch_of(out) - 220.0) < 1.0
    finally:
        audio_io.elastic_switch = real
    clock = Clock()
    buffer = ElasticBuffer(clock=clock)

    def broken() -> None:
        raise ZeroDivisionError("a fault in the stretch")

    first = run(buffer, clock, sound[:5 * RATE], {}, 5)
    buffer._step = broken
    rest = []
    for block in range(500):
        buffer.write(sound[5 * RATE + block * FRAME:5 * RATE + (block + 1) * FRAME])
        clock.now += 0.02
        rest.append(buffer.read(FRAME))
    out = np.concatenate([first] + rest)
    assert buffer.problem and "ZeroDivisionError" in buffer.problem and buffer.plain
    assert holes(out) < 0.05, holes(out)
    print("ok  the switch, and a fault in the stretch, give the plain buffer with nothing lost")


def test_a_new_reader_gets_the_newest_sound() -> None:
    clock = Clock()
    buffer = ElasticBuffer(clock=clock)
    marks = np.concatenate([tone(1, hz=200 + 100 * second) for second in range(12)])   # each second its own pitch
    for block in range(12 * 50):
        buffer.write(marks[block * FRAME:(block + 1) * FRAME])
    clock.now += 12
    got = np.concatenate([buffer.read(FRAME) for _ in range(40)])
    assert buffer.held() <= audio_io.ELASTIC_TARGET + 0.05
    assert pitch_of(got) > 1150, pitch_of(got)       # the newest two seconds (1200 and 1300 Hz), not the 9th (1000 Hz)
    # ...and a reader that stalls for 2 s and catches up loses nothing.
    clock = Clock()
    buffer = ElasticBuffer(clock=clock)
    sound = tone(30)
    out = []
    fed = 0
    for step in range(30 * 50):
        buffer.write(sound[fed * FRAME:(fed + 1) * FRAME])
        fed += 1
        clock.now = 1000 + step * 0.02
        if 500 <= step < 600:
            continue                                 # the reader's thread held up for 2 s
        for _ in range(101 if step == 600 else 1):   # ...then catching up, as a track does
            out.append(buffer.read(FRAME))
    out = np.concatenate(out)
    assert buffer.trimmed_frames == 0 and holes(out) == 0.0, (buffer.trimmed_frames, holes(out))
    print("ok  a new reader starts from the newest sound; a held-up reader loses nothing")


def test_cost() -> None:
    import time
    clock = Clock()
    buffer = ElasticBuffer(clock=clock)
    sound = voice(30)
    freezes = every(1.0, 0.15, 30)
    started = time.perf_counter()
    run(buffer, clock, sound, freezes, 30)
    spent = time.perf_counter() - started
    assert spent < 6.0, spent
    print(f"ok  30 s of sound with freezes stretched in {spent:.2f} s on this machine ({spent / 30 * 100:.1f}% of one processor)")


if __name__ == "__main__":
    for name, test in sorted(globals().items()):
        if name.startswith("test_"):
            test()
    print("elastic buffer ok")
