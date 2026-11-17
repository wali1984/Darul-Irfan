"""Audio plumbing for the relay: 48 kHz stereo 16-bit everywhere.

    SFU track  --(pull)-->  PcmBuffer  -->  virtual cable into Paltalk's mic
    Paltalk's speaker cable  -->  PcmBuffer  --(publish)-->  SFU track
    whichever is on air  -->  programme PcmBuffer  -->  ffmpeg  -->  YouTube
"""

from __future__ import annotations

import asyncio
import fractions
import math
import threading
import time
from collections import deque

import numpy as np
from av import AudioFrame, AudioResampler
from aiortc import MediaStreamTrack
from aiortc.mediastreams import MediaStreamError

RATE = 48_000
CHANNELS = 2
FRAME = 960  # 20 ms


class PcmBuffer:
    """A bounded FIFO of int16 stereo samples. Readers get silence when it
    runs dry; writers drop the oldest audio when it overfills, so delay never
    builds up on a live stream.

    With a cushion, a buffer that ran dry stays silent until it holds that
    much again. A listener then hears one short gap after a hiccup in the
    capture, not a stutter of twenty-millisecond holes while the sound
    trickles back, and the next hiccup up to the cushion's length is not
    heard at all (the audit of 13 November: every late block was a gap)."""

    def __init__(self, max_seconds: float = 1.0, cushion: float = 0.0) -> None:
        self.max_frames = int(RATE * max_seconds)
        self.cushion = int(RATE * cushion)
        self.chunks: deque[np.ndarray] = deque()
        self.frames = 0
        self.lock = threading.Lock()
        self.peak = 0
        self.last_sound = 0.0
        self.started = False    # it has played sound: silence it gives from now on is a gap
        self.playing = False    # the last read was filled: a dry read now is an underrun
        self.refilling = True   # waiting for the cushion (from the start, and after an underrun)
        self.underruns = 0      # times the reader found it dry while playing
        self.gap_frames = 0     # silence given to the reader since it first played (the health line's gaps)
        self.trimmed_frames = 0  # oldest sound thrown away because the reader fell behind
        # When each underrun happened (wall time), for the relay's main loop
        # to log: a gap can then be matched to what else went on that second.
        self.underrun_times: deque[float] = deque(maxlen=100)

    def write(self, samples: np.ndarray) -> None:
        if samples.size == 0:
            return
        loudest = int(np.abs(samples[::8]).max())
        with self.lock:
            self.peak = max(self.peak, loudest)
            if loudest >= 200:
                self.last_sound = time.time()
            self.chunks.append(samples)
            self.frames += len(samples)
            while self.frames > self.max_frames and self.chunks:
                dropped = len(self.chunks.popleft())
                self.frames -= dropped
                self.trimmed_frames += dropped

    def read(self, frames: int) -> np.ndarray:
        out = np.zeros((frames, CHANNELS), dtype=np.int16)
        filled = 0
        with self.lock:
            if self.cushion and self.refilling and self.frames < self.cushion:
                if self.started:
                    self.gap_frames += frames
                return out
            self.refilling = False
            while filled < frames and self.chunks:
                chunk = self.chunks[0]
                take = min(frames - filled, len(chunk))
                out[filled:filled + take] = chunk[:take]
                filled += take
                if take == len(chunk):
                    self.chunks.popleft()
                else:
                    self.chunks[0] = chunk[take:]
                self.frames -= take
            if filled < frames:
                if self.started:
                    self.gap_frames += frames - filled
                if self.playing:
                    self.underruns += 1
                    self.underrun_times.append(time.time())
                self.playing = False
                self.refilling = True
            else:
                self.playing = True
            self.started = self.started or filled > 0
        return out

    def clear(self) -> None:
        with self.lock:
            self.chunks.clear()
            self.frames = 0
            self.playing, self.refilling = False, True

    def take_peak(self) -> int:
        with self.lock:
            peak, self.peak = self.peak, 0
        return peak


STRETCH_FRAME = 1440                # 30 ms: one overlapped window of the stretch
STRETCH_HOP = STRETCH_FRAME // 2    # 15 ms of sound out per step
STRETCH_SEARCH = 480                # +-10 ms: a whole period of the lowest voice
STRETCH_DECIM = 4                   # the search is on mono sound at 12 kHz, then set right at 48 kHz
STRETCH_WINDOW = (0.5 - 0.5 * np.cos(2 * np.pi * np.arange(STRETCH_FRAME) / STRETCH_FRAME)).astype(np.float32)[:, None]
QUIET_PEAK = 3                      # under this a frame is digital silence: Paltalk sends exact zeros while nobody
                                    # holds the microphone. A soft voice is NOT quiet: the 17 November Bayan's
                                    # frames peak at 100 in the middle (two in three under 200), and drawn out
                                    # as 'quiet' its speech could no longer be read (4% of its words, from 30%)

ELASTIC_TARGET = 2.0    # seconds of sound held: what a run of the server's freezes may take without a hole
                        # (the 17 November Daily replayed: 390 s of holes; 40 s at 1.0, 17 s at 1.5, 8 s at 2.0)
ELASTIC_DEAD = 0.2      # ...and how far under it the sound still plays untouched (the device hands over 0.1 s at once)
ELASTIC_LOW = 0.25      # held sound at which the slowest playing is reached
ELASTIC_SLOW = 1.5      # the slowest a voice is played (a ratio of time)
ELASTIC_QUIET = 4.0     # digital silence is drawn out fastest: there is nothing in it to hear
ELASTIC_HIGH = 0.5      # seconds over the target before the sound is played a little fast...
ELASTIC_FAST = 0.9      # ...at this ratio, back to 0.2 s over
ELASTIC_STEP = 0.02     # the ratio's change per step: 1.0 to 1.5 takes 0.4 s
ELASTIC_RESUME = 0.4    # seconds held before the sound starts again after a hole
ELASTIC_STALE = 3.0     # seconds without a reader after which only the newest sound is kept


def elastic_switch() -> str:
    """Why the listeners' sound is not stretched over the server's freezes
    (the plain buffer of before 17 November instead), or "". The switch is a
    file beside this one, elastic-off.flag (Explorer may save it as .txt), or
    ELASTIC=off in relay.env; it is read while the relay runs."""
    import os
    if os.environ.get("ELASTIC", "").strip().lower() == "off":
        return "ELASTIC=off"
    here = os.path.dirname(os.path.abspath(__file__))
    for name in ("elastic-off.flag", "elastic-off.flag.txt"):
        if os.path.exists(os.path.join(here, name)):
            return name
    return ""


class ElasticBuffer(PcmBuffer):
    """The room's sound for a reader that plays by the wall clock, on a
    server whose processors are taken away for 40-300 ms many times a minute
    (17 November, measured: a rented, shared machine). The sound cable's
    clock stands still through each such freeze and never makes it up, so
    the cable hands over less sound than time passes - 2 to 10% less in a
    bad hour, 40% in the worst minute. A plain buffer turned every missing
    tenth of a second into a hole of silence: 246 s of holes in the 44
    minutes of the 17 November Daily.

    This buffer holds ELASTIC_TARGET seconds, and when a freeze has taken
    some of it, plays the sound slightly slower until it is held again -
    the voice at its own pitch (overlap-add at the best-matching place,
    WSOLA), the room's digital silence drawn out fastest. Nothing is cut and nothing
    is repeated as a block; with the target held the sound passes through
    exactly as it came. Only when the cable gives so little that the
    slowest playing cannot keep up is there still a hole (counted as
    before: gap_frames, underruns).

    write() is the plain buffer's (the sound callback: a lock and an
    append). All the work is in read(), on the reader's thread, outside the
    lock. Anything going wrong in it, or the switch (elastic_switch), turns
    this back into the plain buffer for good - the sound itself is never
    at stake."""

    def __init__(self, max_seconds: float = 5.0, target: float = ELASTIC_TARGET, resume: float = ELASTIC_RESUME,
                 clock=time.monotonic) -> None:  # noqa: ANN001
        super().__init__(max_seconds, cushion=resume)
        self.target, self.resume, self.clock = target, resume, clock
        self.x = np.zeros((0, CHANNELS), dtype=np.float32)   # sound taken from write()'s queue, not yet played
        self.nom = 0.0              # where in x the next window starts by the clock of the stretch
        self.nat = 0                # where in x the last window's sound goes on by itself
        self.tail: np.ndarray | None = None   # the last window's second half, waiting for the next one's first
        self.ratio = 1.0            # time out for time in: 1.0 passes the sound through
        self.fast = False
        self.out: deque[np.ndarray] = deque()
        self.out_frames = 0
        self.filling = True         # waiting for the target (a new reader) or `resume` (after a hole)
        self.fresh = True           # a new reader: the whole target is held before the sound starts
        self.read_at: float | None = None
        self.switch_at = 0.0
        self.plain = elastic_switch()   # why this is the plain buffer just now, or ""
        self.problem: str | None = None  # what went wrong in the stretch (the relay logs it once)
        self.stretched_frames = 0   # sound made by playing slower: what would have been holes
        self.voice_slow = [0, 0, 0]  # steps of sound (not quiet) played over 3%, 15%, 35% slower
        self.squeezed_frames = 0    # sound saved by playing faster
        self.in_frames = 0          # sound taken into the stretch

    # -- the reader's side

    def read(self, frames: int) -> np.ndarray:
        now = self.clock()
        if now - self.switch_at >= 1.0:
            self.switch_at = now
            plain = self.problem or elastic_switch()
            if plain and not self.plain:
                self._to_plain()
            self.plain = plain
        if self.plain:
            return super().read(frames)
        try:
            return self._read(frames, now)
        except Exception as error:  # noqa: BLE001 - the sound goes on through the plain buffer
            self.problem = self.plain = f"{type(error).__name__}: {error}"
            self._to_plain()
            return super().read(frames)

    def _read(self, frames: int, now: float) -> np.ndarray:
        with self.lock:
            taken = list(self.chunks)
            self.chunks.clear()
            self.frames = 0
        if taken:
            fresh = np.concatenate(taken).astype(np.float32)
            self.in_frames += len(fresh)
            self.x = np.concatenate((self.x, fresh)) if len(self.x) else fresh
        if self.read_at is None or now - self.read_at > ELASTIC_STALE:
            # Nobody was listening: what was held is old. Start from the newest.
            keep = int(self.target * RATE)
            start = int(self.nom)
            if len(self.x) - start > keep:
                self.trimmed_frames += len(self.x) - start - keep
                self.x = self.x[len(self.x) - keep:]
                self.nom, self.nat = 0.0, 0
            self.tail, self.ratio, self.fast = None, 1.0, False
            self.out.clear()
            self.out_frames = 0
            self.filling = self.fresh = True
        self.read_at = now
        over = len(self.x) - int(self.nom) - self.max_frames
        if over > 0:  # a reader far behind: the oldest goes, as in the plain buffer
            self.trimmed_frames += over
            cut = int(self.nom) + over
            self.x = self.x[cut:]
            self.nom, self.nat, self.tail = 0.0, 0, None
        while self.out_frames < frames:
            hop = self._step()
            if hop is None:
                break
            self.out.append(hop)
            self.out_frames += len(hop)
        result = np.zeros((frames, CHANNELS), dtype=np.int16)
        filled = 0
        while filled < frames and self.out:
            chunk = self.out[0]
            take = min(frames - filled, len(chunk))
            result[filled:filled + take] = chunk[:take]
            filled += take
            if take == len(chunk):
                self.out.popleft()
            else:
                self.out[0] = chunk[take:]
            self.out_frames -= take
        if filled < frames:
            if self.started:
                self.gap_frames += frames - filled
            if self.playing:
                self.underruns += 1
                self.underrun_times.append(time.time())
            self.playing = False
        else:
            self.playing = True
        self.started = self.started or filled > 0
        return result

    def held(self) -> float:
        """Seconds of sound held and not yet played."""
        return max(0.0, (len(self.x) - self.nom + self.out_frames) / RATE)

    def _step(self) -> np.ndarray | None:
        """The next STRETCH_HOP samples of sound out, or None when there is
        not the sound for them (the caller gives silence)."""
        x = self.x
        held = (len(x) - self.nom) / RATE
        if self.filling:
            if held < (self.target if self.fresh else self.resume):
                return None
            self.filling = self.fresh = False
            self.nat, self.tail = int(round(self.nom)), None
        centre = int(round(self.nom))
        if len(x) < max(centre + STRETCH_SEARCH, self.nat) + STRETCH_FRAME:
            # Run dry: the last window's end is played out, then silence
            # until `resume` seconds are held again.
            self.filling = True
            self.ratio, self.fast = 1.0, False
            tail, self.tail = self.tail, None
            self.nom = float(min(max(self.nat, 0), len(x)))
            return None if tail is None else _pcm(tail)
        quiet = float(np.abs(x[centre:centre + STRETCH_FRAME]).max()) < QUIET_PEAK
        low = self.target - ELASTIC_DEAD
        if held >= low:
            if held > self.target + ELASTIC_HIGH:
                self.fast = True
            elif held <= self.target + ELASTIC_DEAD:
                self.fast = False
            want = ELASTIC_FAST if self.fast else 1.0
        else:
            self.fast = False
            want = 1.0 + (ELASTIC_SLOW - 1.0) * min(1.0, (low - held) / (low - ELASTIC_LOW))
        if abs(want - self.ratio) <= ELASTIC_STEP:
            self.ratio = want
        else:
            self.ratio += ELASTIC_STEP if want > self.ratio else -ELASTIC_STEP
        ratio = ELASTIC_QUIET if quiet and held < low else self.ratio
        if ratio == 1.0 and self.nat + STRETCH_FRAME <= len(x) and abs(self.nat - centre) <= STRETCH_SEARCH:
            start = self.nat   # the sound simply goes on: out exactly as it came in
        else:
            start = self._match(x, centre)
        frame = x[start:start + STRETCH_FRAME] * STRETCH_WINDOW
        hop = frame[:STRETCH_HOP] if self.tail is None else frame[:STRETCH_HOP] + self.tail
        self.tail = frame[STRETCH_HOP:]
        self.nat = start + STRETCH_HOP
        self.nom += STRETCH_HOP / ratio
        if ratio > 1.0:
            self.stretched_frames += STRETCH_HOP - STRETCH_HOP / ratio
            if not quiet:
                for level, least in enumerate((1.03, 1.15, 1.35)):
                    if ratio > least:
                        self.voice_slow[level] += 1
        elif ratio < 1.0:
            self.squeezed_frames += STRETCH_HOP / ratio - STRETCH_HOP
        cut = min(int(self.nom) - STRETCH_SEARCH, self.nat)
        if cut > RATE // 10:  # the played sound is let go a tenth of a second at a time
            self.x = x[cut:]
            self.nom -= cut
            self.nat -= cut
        return _pcm(hop)

    def _match(self, x: np.ndarray, centre: int) -> int:
        """Where the next window starts: within STRETCH_SEARCH of `centre`,
        the place whose sound is most like the sound that would have come
        next by itself (from self.nat) - so the overlap joins a wave to the
        same wave and the pitch is kept."""
        low = max(0, centre - STRETCH_SEARCH)
        high = min(centre + STRETCH_SEARCH, len(x) - STRETCH_FRAME)
        if self.tail is None or high <= low or self.nat + STRETCH_FRAME > len(x):
            return max(low, min(centre, high))
        d = STRETCH_DECIM
        like = x[self.nat:self.nat + STRETCH_FRAME, 0] + x[self.nat:self.nat + STRETCH_FRAME, 1]
        if float(np.abs(like[::8]).max()) < 2.0:
            return max(low, min(centre, high))  # digital silence: any place is as good
        span = x[low:high + STRETCH_FRAME, 0] + x[low:high + STRETCH_FRAME, 1]
        usable = len(span) // d * d
        coarse = span[:usable].reshape(-1, d).mean(axis=1)
        pattern = like.reshape(-1, d).mean(axis=1)
        scores = np.correlate(coarse, pattern, mode="valid")
        energy = np.cumsum(np.concatenate(([0.0], coarse.astype(np.float64) ** 2)))
        power = energy[len(pattern):] - energy[:-len(pattern)]
        scores = scores / np.sqrt(power[:len(scores)] + 1e-3)
        best = low + int(np.argmax(scores)) * d
        # Set right to the sample, at the full rate.
        first, last = max(low, best - d + 1), min(high, best + d - 1)
        fine = [float(np.dot(x[at:at + STRETCH_FRAME, 0] + x[at:at + STRETCH_FRAME, 1], like)) for at in range(first, last + 1)]
        return first + int(np.argmax(fine)) if fine else best

    def _to_plain(self) -> None:
        """What the stretch still holds goes back to the front of the plain
        buffer's queue: nothing is lost by the switch."""
        rest = [self.out.popleft() for _ in range(len(self.out))]
        start = max(0, min(int(self.nat if self.tail is not None else self.nom), len(self.x)))
        if len(self.x) > start:
            rest.append(_pcm(self.x[start:]))
        self.out_frames = 0
        self.x = np.zeros((0, CHANNELS), dtype=np.float32)
        self.nom, self.nat, self.tail, self.ratio, self.fast, self.filling, self.fresh = 0.0, 0, None, 1.0, False, True, True
        with self.lock:
            for chunk in reversed(rest):
                self.chunks.appendleft(chunk)
                self.frames += len(chunk)
            self.refilling = False

    def clear(self) -> None:
        super().clear()
        self.x = np.zeros((0, CHANNELS), dtype=np.float32)
        self.nom, self.nat, self.tail, self.ratio, self.fast, self.filling, self.fresh = 0.0, 0, None, 1.0, False, True, True
        self.out.clear()
        self.out_frames = 0


def _pcm(samples: np.ndarray) -> np.ndarray:
    return np.clip(np.rint(samples), -32768, 32767).astype(np.int16)


def _frame(samples: np.ndarray, pts: int) -> AudioFrame:
    frame = AudioFrame.from_ndarray(samples.reshape(1, -1), format="s16", layout="stereo")
    frame.sample_rate = RATE
    frame.pts = pts
    frame.time_base = fractions.Fraction(1, RATE)
    return frame


class BufferTrack(MediaStreamTrack):
    """An outgoing WebRTC audio track read from a PcmBuffer in real time."""

    kind = "audio"

    def __init__(self, buffer: PcmBuffer) -> None:
        super().__init__()
        self.buffer = buffer
        self.pts = 0
        self.start: float | None = None

    async def recv(self) -> AudioFrame:
        if self.readyState != "live":
            raise MediaStreamError
        if self.start is None:
            self.start = time.time()
        wait = self.start + self.pts / RATE - time.time()
        if wait > 0:
            await asyncio.sleep(wait)
        frame = _frame(self.buffer.read(FRAME), self.pts)
        self.pts += FRAME
        return frame


class ToneTrack(BufferTrack):
    """A test tone, for checks without a microphone."""

    def __init__(self, hz: float = 440.0) -> None:
        super().__init__(PcmBuffer())
        self.hz = hz

    async def recv(self) -> AudioFrame:
        t = (np.arange(FRAME) + self.pts) / RATE
        wave = (np.sin(2 * math.pi * self.hz * t) * 9000).astype(np.int16)
        self.buffer.write(np.stack([wave, wave], axis=1))
        return await super().recv()


async def drain(track, *buffers: PcmBuffer) -> None:
    """Copies an incoming WebRTC track into buffers until the track ends."""
    resampler = AudioResampler(format="s16", layout="stereo", rate=RATE)
    while True:
        try:
            frame = await track.recv()
        except MediaStreamError:
            return
        for converted in resampler.resample(frame):
            samples = converted.to_ndarray().reshape(-1, CHANNELS)
            for buffer in buffers:
                buffer.write(samples)


def find_device(name: str, output: bool) -> int:
    """A device whose name contains `name`, on the MME host API (which
    converts sample rates for us)."""
    import sounddevice as sd
    apis = sd.query_hostapis()
    wanted = name.lower()
    matches = []
    for index, device in enumerate(sd.query_devices()):
        channels = device["max_output_channels"] if output else device["max_input_channels"]
        if channels and wanted in device["name"].lower():
            # A name that starts with what was asked for first: "CABLE Output"
            # is also inside "Hi-Fi Cable Output", the silent mic cable, and
            # on the Contabo server (9 November) that one was listed first -
            # the room was captured as silence through a whole Tahajjud start.
            matches.append((not device["name"].lower().startswith(wanted), apis[device["hostapi"]]["name"] != "MME", index))
    if not matches:
        raise RuntimeError(f"no {'output' if output else 'input'} device named like {name!r}")
    return sorted(matches)[0][-1]


class DeviceOutput:
    """Plays a PcmBuffer to an output device (the cable into Paltalk's mic)."""

    def __init__(self, name: str, buffer: PcmBuffer) -> None:
        import sounddevice as sd
        self.buffer = buffer
        self.stream = sd.OutputStream(device=find_device(name, True), samplerate=RATE, channels=CHANNELS,
                                      dtype="int16", blocksize=FRAME, callback=self._callback)
        self.stream.start()

    def _callback(self, outdata, frames, info, status) -> None:  # noqa: ANN001 - PortAudio signature
        outdata[:] = self.buffer.read(frames)

    def close(self) -> None:
        self.stream.stop()
        self.stream.close()


LOSS_JUMP = 0.1     # seconds the clock may run ahead of the samples delivered before it is a loss
LOSS_WINDOW = 150   # callbacks (3 s of sound) a jump must last: longer than the device's 1 s buffer can hold back


class LossWatch:
    """Finds each real loss of captured sound when it happens: a jump of
    more than LOSS_JUMP seconds between the callback's time and the samples
    delivered so far (14 November: 1.6 s went at 11:33 and the minute's
    health line could not say when).

    The time is this machine's monotonic clock at the callback, as in
    lost_seconds(). PortAudio's ADC time is no clock on MME, the host the
    cable is opened on: measured on the cable it reads 0.00-0.08 s over and
    over (the place in a 100 ms host buffer), with currentTime 0. MME also
    hands over five 20 ms callbacks at once every 100 ms, so the gap wobbles
    by 0.1 s all the time: only its smallest value over a window is steady.

    A stall (garbage collection, a busy server) makes the same jump, but the
    device then hands over what it held and the jump is gone within its one
    second of buffer: that sound was late, not lost. So a jump counts only
    when the smallest gap over a whole window of LOSS_WINDOW callbacks stays
    up. Each window's smallest gap is the next one's base, so a slow drift
    between the two clocks is never a loss.

    step() runs in the sound callback: a few float operations, no lock, no
    log. The relay's main loop takes `events` (wall time of the jump, its
    seconds, samples delivered before it) and logs them."""

    def __init__(self, jump: float = LOSS_JUMP, window: int = LOSS_WINDOW) -> None:
        self.jump, self.window = jump, window
        self.adc0: float | None = None
        self.floor = 0.0            # the last window's smallest gap
        self.lowest = math.inf      # this window's smallest gap so far
        self.count = 0              # callbacks in this window
        self.jumped_at: float | None = None   # wall time the gap first went over the floor by `jump`
        self.jumped_frames = 0
        # The same over this window's own smallest gap so far: a second loss
        # that comes before the first one's window has ended.
        self.rose_at: float | None = None
        self.rose_frames = 0
        self.events: deque[tuple[float, float, int]] = deque(maxlen=200)

    def step(self, clock: float, frames_before: int, wall: float) -> None:
        """One callback: `clock` its time in seconds (any steady clock),
        `frames_before` the samples delivered before it, `wall` the wall
        clock now (for the log)."""
        if self.adc0 is None:
            self.adc0 = clock
        gap = clock - self.adc0 - frames_before / RATE
        if gap - self.floor > self.jump:
            if self.jumped_at is None:
                self.jumped_at, self.jumped_frames = wall, frames_before
        else:
            self.jumped_at = None   # caught up: it was late, not lost
        if gap - self.lowest > self.jump:
            if self.rose_at is None:
                self.rose_at, self.rose_frames = wall, frames_before
        else:
            self.rose_at = None
        if gap < self.lowest:
            self.lowest = gap
        self.count += 1
        if self.count >= self.window:
            rise = self.lowest - self.floor
            if rise > self.jump:
                self.events.append((self.jumped_at or wall, rise, self.jumped_frames or frames_before))
                # A rise since this window's smallest gap is a later loss,
                # still above the new floor: its time is kept for the next
                # event (it was logged up to a window late, as "just before"
                # the next window's first callback).
                self.jumped_at, self.jumped_frames = self.rose_at, self.rose_frames
            self.rose_at = None
            self.floor, self.lowest, self.count = self.lowest, math.inf, 0


class DeviceInput:
    """Records an input device (Paltalk's speaker cable) into PcmBuffers."""

    def __init__(self, name: str, *buffers: PcmBuffer, tap=None) -> None:  # noqa: ANN001
        import sounddevice as sd
        self.buffers, self.tap = buffers, tap
        self.losses = LossWatch()  # each real loss when it happens; the relay logs losses.events
        self.overflows = 0  # sound the device had and PortAudio lost before this callback ran
        self.frames, self.t0 = 0, None  # samples delivered since the first callback, for lost_seconds()
        # A full second of device buffering. The MME callback needs Python's GIL every
        # 20 ms; "high" gave only 40 ms, so any longer stall (garbage collection of a
        # Paltalk window walk) threw the sound away: 52 s of the 13 November Zikr.
        # Tested on the same cable path: 250-900 ms stalls lose 0.01-0.1 s at 1.0 s.
        self.stream = sd.InputStream(device=find_device(name, False), samplerate=RATE, channels=CHANNELS,
                                     dtype="int16", blocksize=FRAME, latency=1.0, callback=self._callback)
        self.stream.start()

    def _callback(self, indata, frames, info, status) -> None:  # noqa: ANN001 - PortAudio signature
        if self.t0 is None:
            self.t0 = time.monotonic()
        try:
            self.losses.step(time.monotonic(), self.frames, time.time())
        except Exception:  # noqa: BLE001 - a log line must never cost the sound
            pass
        self.frames += frames
        if status and status.input_overflow:
            self.overflows += 1
        samples = indata.copy()
        for buffer in self.buffers:
            buffer.write(samples)
        if self.tap:
            self.tap(samples)

    def lost_seconds(self) -> float:
        """Wall time since the first callback that never arrived as samples."""
        if self.t0 is None:
            return 0.0
        late = getattr(self.stream, "latency", 0.0) or 0.0
        return max(0.0, time.monotonic() - self.t0 - self.frames / RATE - late)

    def close(self) -> None:
        self.stream.stop()
        self.stream.close()
