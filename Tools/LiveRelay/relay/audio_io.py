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
