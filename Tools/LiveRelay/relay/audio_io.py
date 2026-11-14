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


class DeviceInput:
    """Records an input device (Paltalk's speaker cable) into PcmBuffers."""

    def __init__(self, name: str, *buffers: PcmBuffer, tap=None) -> None:  # noqa: ANN001
        import sounddevice as sd
        self.buffers, self.tap = buffers, tap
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
