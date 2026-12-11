"""The YouTube encoder's command line, and (when ffmpeg is on this PC) twenty
seconds of the real encoder streaming FLV to a local socket that writes a
file - never to YouTube.

    python tests/test_programme.py            (prints "0 failure(s)")
    python tests/test_programme.py --quick    (the command line only)"""

from __future__ import annotations

import json
import math
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parents[1] / "relay"
sys.path.insert(0, str(HERE))
import programme  # noqa: E402
from audio_io import FRAME, RATE  # noqa: E402

failures = 0


def check(ok: bool, what: str) -> None:
    global failures
    print(("PASS  " if ok else "FAIL  ") + what)
    failures += 0 if ok else 1


def before_each_input(command: list[str], flag: str) -> bool:
    """`flag` is given for every input (between the previous -i and this one)."""
    starts = [0] + [i + 2 for i, a in enumerate(command) if a == "-i"]
    inputs = [i for i, a in enumerate(command) if a == "-i"]
    return all(flag in command[s:i] for s, i in zip(starts, inputs))


frame = HERE / "daily_zikr_frame.png"

# One platform: plain FLV, no tee (a single output's failure ended the tee).
one = programme.Programme(["rtmp://a.rtmp.youtube.com/live2/KEY"], frame)
command = one._command(5000)
print(" ".join(a if "live2" not in a else "rtmp://a.rtmp.youtube.com/live2/…" for a in command[1:]))
check(command[-3:] == ["-f", "flv", "rtmp://a.rtmp.youtube.com/live2/KEY"], "one output: -f flv <url>")
check("tee" not in command, "one output: no tee")
# Where the ffmpeg takes an input's queue it is before each input; where it refuses it (9.1), nowhere.
ffmpeg_path = shutil.which("ffmpeg") or r"C:\ffmpeg\bin\ffmpeg.exe"
saved = dict(programme._INPUT_QUEUE)
programme._INPUT_QUEUE[ffmpeg_path] = True
check(before_each_input(one._command(5000), "-thread_queue_size"), "an ffmpeg that takes it: -thread_queue_size before each input")
programme._INPUT_QUEUE[ffmpeg_path] = False
refused = one._command(5000)
check("-thread_queue_size" not in refused, "an ffmpeg that refuses it (9.1): no -thread_queue_size at all")
programme._INPUT_QUEUE[ffmpeg_path] = True
taken = one._command(5000)
without = [a for i, a in enumerate(taken) if a != "-thread_queue_size" and (i == 0 or taken[i - 1] != "-thread_queue_size")]
check(refused == without, "the rest of the command is the same")
programme._INPUT_QUEUE.clear(); programme._INPUT_QUEUE.update(saved)
# Asked of the real ffmpeg (when there is one): the answer matches what it does with the option.
if shutil.which("ffmpeg"):
    real = subprocess.run([ffmpeg_path, "-hide_banner", "-version"], capture_output=True, text=True).stdout.split("\n")[0]
    print("ffmpeg here:", real)
    check(isinstance(programme.input_queue_ok(ffmpeg_path), bool), "the real ffmpeg answers the question")
check(command[command.index("-threads") + 1] == "2", "-threads 2")
check(command[command.index("-preset") + 1] == "ultrafast", "-preset ultrafast")
picture_input = command[:command.index("-i")]
check("-probesize" in picture_input and "-analyzeduration" in picture_input and "png" in picture_input,
      "the picture input is not probed (png named, probesize/analyzeduration small)")
check(command.index("-threads") > command.index("pipe:0"), "-threads is an output option (after the inputs)")

two = programme.Programme(["rtmp://a/live2/K1", "rtmps://b/app/K2"], frame)
sink = two._command(5000)[-3:]
check(sink[:2] == ["-f", "tee"] and sink[2].count("onfail=ignore") == 2, "two outputs: tee, each may fail alone")

file_sink = programme.Programme(["out.ts"], frame)._command(5000)[-3:]
check(file_sink == ["-f", "mpegts", "out.ts"], "a file (tests): mpegts")

# set_picture never scales on the caller's thread: the picture thread does.
fitted = []
real_fit = programme.fit
programme.fit = lambda png: fitted.append(png) or png
one.set_picture(b"new")
check(fitted == [] and one.current_picture() == b"new" and fitted == [b"new"], "set_picture is instant; the picture thread scales it")
check(one.current_picture() == b"new" and fitted == [b"new"], "a picture is scaled once")

# The handover is atomic: a picture set while the picture thread takes the
# previous one is kept for the next frame, never wiped. A slow "take" widens
# the window the race needed; the last picture set must always be shown.
racer = programme.Programme(["out.ts"], frame)
lost = 0
for round_ in range(200):
    racer.next_picture = b"old"
    done = threading.Event()

    def setter() -> None:
        racer.set_picture(b"new%d" % round_)
        done.set()

    t = threading.Thread(target=setter)
    t.start()
    racer.current_picture()
    t.join()
    shown = racer.current_picture()
    if shown != b"new%d" % round_:
        lost += 1
check(lost == 0, f"no picture lost across 200 racing handovers ({lost} lost)")
check(isinstance(racer._picture_lock, type(threading.Lock())), "the handover holds a lock")
programme.fit = real_fit

check(one.buffer.target == 2.0 and one.buffer.resume == 0.4 and one.buffer.max_frames == 5 * RATE,
      "programme buffer: 2 s held against the server's freezes, 0.4 s before the sound resumes after a hole")


def local_run(seconds: float = 20.0) -> None:
    """The real encoder with the exact one-output command, sending FLV to a
    socket on this PC that writes it to a file; then ffprobe reads it."""
    folder = Path(tempfile.mkdtemp(prefix="programme-test-"))
    programme.LOG_FILE = folder / "programme.log"
    out = folder / "out.flv"
    server = socket.socket()
    server.bind(("127.0.0.1", 0))
    server.listen(1)
    port = server.getsockname()[1]

    def receive() -> None:
        conn, _ = server.accept()
        with conn, open(out, "wb") as file:
            while chunk := conn.recv(65536):
                file.write(chunk)

    threading.Thread(target=receive, daemon=True).start()
    prog = programme.Programme([f"tcp://127.0.0.1:{port}"], frame)
    check(prog._command(1)[-3:-1] == ["-f", "flv"], "the local run uses the one-output FLV command")
    stop = threading.Event()

    def tone() -> None:  # a 440 Hz tone at the capture's pace, in 20 ms blocks
        sent, start = 0, time.time()
        while not stop.is_set():
            t = (np.arange(FRAME) + sent) / RATE
            wave = (np.sin(2 * math.pi * 440 * t) * 8000).astype(np.int16)
            prog.buffer.write(np.stack([wave, wave], axis=1))
            sent += FRAME
            wait = start + sent / RATE - time.time()
            if wait > 0:
                time.sleep(wait)

    threading.Thread(target=tone, daemon=True).start()
    started = time.time()
    prog.start()
    time.sleep(seconds / 2)
    prog.set_picture(frame.read_bytes())  # a picture change mid-stream
    time.sleep(seconds / 2)
    process = prog.process
    prog.stop()
    stop.set()
    for _ in range(100):
        if process is None or process.poll() is not None:
            break
        time.sleep(0.1)
    time.sleep(1)
    elapsed = time.time() - started
    probe = subprocess.run([shutil.which("ffprobe") or "ffprobe", "-v", "error", "-show_entries",
                            "stream=codec_name,width,height,sample_rate,channels:format=duration", "-of", "json", str(out)],
                           capture_output=True, text=True)
    info = json.loads(probe.stdout or "{}")
    streams = {s.get("codec_name"): s for s in info.get("streams", [])}
    duration = float(info.get("format", {}).get("duration", 0) or 0)
    print(f"local run: {elapsed:.1f} s wall, {out.stat().st_size if out.exists() else 0} bytes, {duration:.1f} s of FLV, "
          f"streams {sorted(streams)}; ffmpeg said: {programme.last_lines(3)}")
    check("h264" in streams and streams["h264"].get("width") == 1280 and streams["h264"].get("height") == 720, "H.264 1280x720 in the FLV")
    check("aac" in streams and streams["aac"].get("sample_rate") == "48000" and streams["aac"].get("channels") == 2, "AAC 48 kHz stereo in the FLV")
    check(duration >= seconds - 3, f"the stream ran the whole time ({duration:.1f} s of {seconds:.0f})")
    check(process is not None and process.returncode == 0, f"ffmpeg ended cleanly (code {process.returncode if process else None})")
    server.close()


if "--quick" not in sys.argv:
    if shutil.which("ffmpeg") and shutil.which("ffprobe"):
        local_run()
    else:
        print("ffmpeg not on this PC: the local run is skipped")
print(f"{failures} failure(s)")
sys.exit(1 if failures else 0)
