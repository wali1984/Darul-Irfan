"""Who leads the Zikr (relay/leader.py, cues.PlatformCues.leader and their
places in relay_agent.py): the name from the hosts' typed stage lines, its
heading laid on the stream's picture, the platform told once - and none of
it ever in the relay's way. No Paltalk, no network (one call to this PC's
own loopback).

    python tests/test_leader.py        (prints "0 failure(s)")"""

from __future__ import annotations

import asyncio
import atexit
import http.server
import io
import json
import os
import random
import shutil
import subprocess
import sys
import tempfile
import threading
import types
from pathlib import Path

from PIL import Image

RELAY = Path(__file__).resolve().parents[1] / "relay"
sys.path.insert(0, str(RELAY))

import cues as cue_module  # noqa: E402
import leader as leader_module  # noqa: E402
from leader import LEADER_KEYS, SOURCE_KEYS, Strips, accounts_from, leader_of  # noqa: E402

TMP = Path(tempfile.mkdtemp(prefix="relay-test-leader-"))
atexit.register(shutil.rmtree, TMP, ignore_errors=True)
failures = 0


def check(name, ok, detail=""):
    global failures
    print(f"{'PASS' if ok else 'FAIL'}  {name}{'' if ok else '  ' + str(detail)}")
    failures += 0 if ok else 1


# 1. Whose Zikr a host's stage line says it is (the lines as the hosts type
#    them: the relay's log, 17 November - 4 December).
ACCOUNTS = accounts_from(None)
check("the accounts, when relay.env names none", ACCOUNTS == {"ameer_imam": "sheikh", "ghazi_faiz": "ghazi-faiz", "haleem9": "haleem"},
      ACCOUNTS)
for sender, text, wanted in [
        ("ameer_imam", "2nd", "sheikh"),                    # the Sheikh's own line
        ("ghazi_faiz", "1st latifa", "ghazi-faiz"),         # a Khalifa leads
        ("Haleem9", "Ahdiat", "haleem"),
        ("siqarian2", "ameer_imam: 2nd", "sheikh"),         # passed on for the Sheikh (22 and 25 November)
        ("siqarian2", "2nd", None),                         # another admin's own line says nothing
        ("ghazi_faiz", "ameer_imam: 3rd", "sheikh"),        # a Khalifa passing the Sheikh's cue on
        ("ghazi_faiz", "someone: 2nd", None),               # passed on for nobody we know: not the one who typed it either
        ("ameer_imam", "Dua", None),                        # a Dua names nobody, whoever types it:
        ("ghazi_faiz", "Dua", None),                        # the stage lines have said who leads
        ("Haleem9", "دعا", None),
        ("siqarian2", "Dua", None),
        ("siqarian2", "ameer_imam: Dua", None),
        ("ghazi_faiz", "dua.", None),
        ("siqarian2", "Ghazi_Faiz : M-Nabvee", "ghazi-faiz"),  # the name's case and the spaces round the colon
        ("siqarian2", "haleem9:Ahdiat", "haleem"),
        ("AMEER_IMAM", "3rd", "sheikh"),
        (" ghazi_faiz ", "7th", "ghazi-faiz"),
        ("", "2nd", None),
]:
    got = leader_of(sender, text, ACCOUNTS)
    check(f"{sender!r} typing {text!a} -> {wanted}", got == wanted, got)  # (!a: the console may not print Urdu)
check("LEADER_ACCOUNTS: its own accounts, case and spaces aside",
      accounts_from(" Ameer_Imam = sheikh , khalifa2=haleem") == {"ameer_imam": "sheikh", "khalifa2": "haleem"})
check("...an entry that names none of the leaders is left out",
      accounts_from("ameer_imam=sheikh,ghazi_faiz=khalifa,=haleem,haleem9") == {"ameer_imam": "sheikh"})
check("...and with nothing left, the default accounts", accounts_from("nonsense") == ACCOUNTS and accounts_from("") == ACCOUNTS)
check("the leaders", LEADER_KEYS == ("sheikh", "ghazi-faiz", "haleem"))
example = {}
for line in (RELAY / "relay.env.example").read_text(encoding="utf-8").splitlines():  # as relay_agent.settings() reads relay.env
    key, sep, value = line.strip().partition("=")
    if sep and key and not key.startswith("#"):
        example[key.strip()] = value.strip()
check("relay.env.example names the accounts as the relay reads its settings",
      example.get("LEADER_ACCOUNTS") == leader_module.DEFAULT_ACCOUNTS and accounts_from(example.get("LEADER_ACCOUNTS")) == ACCOUNTS,
      example.get("LEADER_ACCOUNTS"))
# One pattern for "name: line": the cue reader's, with the name kept.
check("a line passed on: the name and the line", cue_module.passed_on("ameer_imam: 2nd") == ("ameer_imam", "2nd")
      and cue_module.passed_on("ghazi_faiz : M-Nabvee") == ("ghazi_faiz", "M-Nabvee"))
check("...a host's own line: no name", cue_module.passed_on("2nd") == (None, "2nd")
      and cue_module.passed_on("ameer_imam:") == (None, "ameer_imam:") and cue_module.passed_on("1st Latifa") == (None, "1st Latifa"))
check("...and the cue reader reads as before", cue_module.unquoted("ameer_imam: 2nd") == "2nd" and cue_module.unquoted("2nd") == "2nd"
      and cue_module.stage_id("siqarian2: Alhamdolillah...voice is fine") is None and cue_module.stage_id("ameer_imam:Ahdiat") == "ahadiyat")


# 2. The headings on the picture (Strips). The pictures here are small (the
#    real ones are 1920x1080): a stage of noise, and headings that are
#    transparent but for a box low in the middle, its rim half transparent.
SIZE = (320, 180)
BOX = (80, 150, 240, 170)
GOLD, BLUE = (201, 162, 39), (20, 90, 160)
STRIPS = TMP / "strips"
STRIPS.mkdir()


def png(image) -> bytes:
    out = io.BytesIO()
    image.save(out, format="PNG")
    return out.getvalue()


def stage_picture(size=SIZE, seed=7, mode="RGB") -> Image.Image:
    noise = Image.frombytes("RGB", size, random.Random(seed).randbytes(size[0] * size[1] * 3))
    return noise if mode == "RGB" else noise.convert(mode)


def heading(colour, size=SIZE, box=BOX) -> Image.Image:
    strip = Image.new("RGBA", size, (0, 0, 0, 0))
    strip.paste((*colour, 128), box)
    strip.paste((*colour, 255), (box[0] + 10, box[1] + 2, box[2] - 10, box[3] - 2))
    return strip


def opened(data: bytes) -> Image.Image:
    image = Image.open(io.BytesIO(data))
    image.load()
    return image


def same_outside(a: Image.Image, b: Image.Image, box) -> bool:
    """Every pixel outside `box` is the same in both, byte for byte."""
    a, b = a.copy(), b.copy()
    blank = Image.new(a.mode, (box[2] - box[0], box[3] - box[1]))
    a.paste(blank, box[:2])
    b.paste(blank, box[:2])
    return a.mode == b.mode and a.tobytes() == b.tobytes()


def whole_frame(base: Image.Image, strip: Image.Image) -> Image.Image:
    """The heading laid the plain way, over the whole frame: what Strips must equal."""
    return Image.alpha_composite(base.convert("RGBA"), strip).convert(base.mode)


said_lines: list[str] = []


def said(fragment: str) -> int:
    return sum(1 for line in said_lines if fragment in line)


heading(GOLD).save(STRIPS / "sheikh.png")
heading(BLUE).save(STRIPS / "ghazi-faiz.png")  # (no haleem.png: a missing heading)
strips = Strips(STRIPS, said_lines.append)
BASE = stage_picture()
BASE_PNG = png(BASE)

laid = strips.apply(BASE_PNG, "sheikh")
out = opened(laid)
check("the heading is laid: a new PNG of the same size and kind", laid is not BASE_PNG and laid[:8] == b"\x89PNG\r\n\x1a\n"
      and out.size == SIZE and out.mode == "RGB", f"{out.size} {out.mode}")
check("...only inside the heading's box: every other pixel as it was", same_outside(out, BASE, BOX) and out.tobytes() != BASE.tobytes())
check("...and inside it, exactly as laid over the whole frame", out.tobytes() == whole_frame(BASE, heading(GOLD)).tobytes())
check("...solid where the heading is solid, mixed with the stage in its rim",
      out.getpixel((160, 160)) == GOLD and out.getpixel((82, 151)) not in (GOLD, BASE.getpixel((82, 151))), out.getpixel((160, 160)))
check("each leader has their own heading", opened(strips.apply(BASE_PNG, "ghazi-faiz")).getpixel((160, 160)) == BLUE)
check("no leader: the very bytes given", strips.apply(BASE_PNG, None) is BASE_PNG)
check("a name that is no leader's: the very bytes given", strips.apply(BASE_PNG, "someone") is BASE_PNG
      and strips.apply(BASE_PNG, "../sheikh") is BASE_PNG)
said_lines.clear()
check("a missing heading: the very bytes given, said once",
      strips.apply(BASE_PNG, "haleem") is BASE_PNG and strips.apply(BASE_PNG, "haleem") is BASE_PNG
      and said("no heading for haleem") == 1, said_lines)
said_lines.clear()
bad = b"not a picture"
check("bytes that are no picture: the very bytes given, said once",
      strips.apply(bad, "sheikh") is bad and strips.apply(bad, "sheikh") is bad and len(said_lines) == 1, said_lines)

# Another size of the same shape: the heading is scaled to the picture.
big = stage_picture((640, 360), seed=8)
big_png = png(big)
scaled = heading(GOLD).resize((640, 360), Image.Resampling.LANCZOS)
out = opened(strips.apply(big_png, "sheikh"))
check("a picture twice the size: the heading scaled to it (LANCZOS), nothing else touched",
      out.size == (640, 360) and out.tobytes() == whole_frame(big, scaled).tobytes()
      and same_outside(out, big, (150, 290, 490, 350)) and out.getpixel((320, 320)) == GOLD, out.getpixel((320, 320)))
check("...kept for the next picture of that size, beside the first",
      {key for key in strips._cut} >= {("sheikh", SIZE), ("sheikh", (640, 360))}, list(strips._cut))
said_lines.clear()
other_shape = png(stage_picture((320, 240), seed=9))
check("a picture of another shape: not stretched over it - the very bytes given, said once",
      strips.apply(other_shape, "sheikh") is other_shape and strips.apply(other_shape, "sheikh") is other_shape
      and said("320x180") == 1, said_lines)

# The stage picture's own kind is kept.
rgba = stage_picture(mode="RGBA")
out = opened(strips.apply(png(rgba), "sheikh"))
check("a picture with an alpha channel keeps it", out.mode == "RGBA" and out.tobytes() == whole_frame(rgba, heading(GOLD)).tobytes()
      and out.getchannel("A").getextrema() == (255, 255))
palette = stage_picture().quantize(64)
out = opened(strips.apply(png(palette), "sheikh"))
check("a palette picture is laid as colour", out.mode == "RGB" and out.tobytes() == whole_frame(palette.convert("RGB"), heading(GOLD)).tobytes())

# A file replaced while the relay runs: read again when its time changes.
path = STRIPS / "sheikh.png"
before = path.stat()
mark = strips.mark("sheikh")
check("the mark: the leader and the heading file's time; nothing for no leader; no time for no file",
      mark == ("sheikh", before.st_mtime_ns) and strips.mark(None) is None and strips.mark("someone") is None
      and strips.mark("haleem") == ("haleem", None), mark)
heading(BLUE).save(path)
os.utime(path, ns=(before.st_atime_ns, before.st_mtime_ns))
check("the heading is kept ready: not read again while the file's time is the same",
      opened(strips.apply(BASE_PNG, "sheikh")).getpixel((160, 160)) == GOLD and strips.mark("sheikh") == mark)
os.utime(path, ns=(before.st_atime_ns, before.st_mtime_ns + 2_000_000_000))
check("the file's time changed: read again, and the mark says so",
      opened(strips.apply(BASE_PNG, "sheikh")).getpixel((160, 160)) == BLUE and strips.mark("sheikh") != mark)
check("...and the heading of the file before it is not kept", all(kept[0] == path.stat().st_mtime_ns
                                                                 for key, kept in strips._cut.items() if key[0] == "sheikh"))

# What is no heading is never laid.
said_lines.clear()
Image.new("RGBA", SIZE, (*GOLD, 255)).save(path)
os.utime(path, ns=(before.st_atime_ns, before.st_mtime_ns + 4_000_000_000))
check("a file with no transparent part would hide the stage: the very bytes given, said once",
      strips.apply(BASE_PNG, "sheikh") is BASE_PNG and strips.apply(BASE_PNG, "sheikh") is BASE_PNG
      and said("no part of it is transparent") == 1, said_lines)
Image.new("RGBA", SIZE, (0, 0, 0, 0)).save(path)
os.utime(path, ns=(before.st_atime_ns, before.st_mtime_ns + 6_000_000_000))
check("an empty heading: the very bytes given", strips.apply(BASE_PNG, "sheikh") is BASE_PNG and said("nothing is drawn on it") == 1,
      said_lines)
path.write_bytes(b"\x89PNG\r\n\x1a\n half a file")
os.utime(path, ns=(before.st_atime_ns, before.st_mtime_ns + 8_000_000_000))
check("a heading file that cannot be read (half copied): the very bytes given",
      strips.apply(BASE_PNG, "sheikh") is BASE_PNG and strips.apply(BASE_PNG, "sheikh") is BASE_PNG, said_lines)
said_lines.clear()
heading(GOLD).save(path)
os.utime(path, ns=(before.st_atime_ns, before.st_mtime_ns + 10_000_000_000))
check("...and laid again once the file is whole", opened(strips.apply(BASE_PNG, "sheikh")).getpixel((160, 160)) == GOLD)
path.unlink()
lost = strips.apply(BASE_PNG, "sheikh") is BASE_PNG and strips.apply(BASE_PNG, "sheikh") is BASE_PNG and said("no heading for sheikh") == 1
heading(GOLD).save(path)
back = opened(strips.apply(BASE_PNG, "sheikh")).getpixel((160, 160)) == GOLD
path.unlink()
check("a heading lost, back and lost again: each loss said once (it had worked between)",
      lost and back and strips.apply(BASE_PNG, "sheikh") is BASE_PNG and said("no heading for sheikh") == 2, said_lines)
heading(GOLD).save(path)

# The headings' folder is named as the module is: the module still loads.
beside = TMP / "beside"
(beside / "leader").mkdir(parents=True)
shutil.copy(RELAY / "leader.py", beside / "leader.py")
heading(GOLD).save(beside / "leader" / "sheikh.png")
found = subprocess.run([sys.executable, "-c", "import sys; sys.path[:0] = sys.argv[1:3]; import leader; "
                        "print(leader.__file__); print(leader.leader_of('ameer_imam', '2nd', leader.accounts_from(None)))",
                        str(beside), str(RELAY)], capture_output=True, text=True, timeout=120)
check("a folder leader/ beside leader.py does not hide the module",
      found.stdout.splitlines() == [str(beside / "leader.py"), "sheikh"], found.stdout + found.stderr)


# 3. Telling the platform: POST /v1/service/groups/:id/leader.
sent: list = []
platform_cues = cue_module.PlatformCues("https://p/", "our-sheikh", "t")
platform_cues._send = lambda url, body: (sent.append((url, dict(body))), (200, "{}"))[1]
platform_cues.leader("sheikh")
platform_cues.session_id = "s-42"
platform_cues.leader("ghazi-faiz")
platform_cues.leader(None)
platform_cues.leader("haleem", "s-41")
check("the leader goes to the Halqah's leader route", {url for url, _ in sent} == {"https://p/v1/service/groups/our-sheikh/leader"}, sent)
check("...with the session as the other calls send it; None takes the name away",
      [body for _, body in sent[:3]] == [{"leader": "sheikh"}, {"leader": "ghazi-faiz", "sessionID": "s-42"},
                                         {"leader": None, "sessionID": "s-42"}], sent)
check("...or with the session the name was read for", sent[3][1] == {"leader": "haleem", "sessionID": "s-41"}, sent[3])


class _Platform(http.server.BaseHTTPRequestHandler):
    """A platform on this PC's loopback that answers as the brief says."""
    seen: list = []
    answer = (200, {"leader": {"key": "sheikh"}})

    def do_POST(self):  # noqa: N802
        body = json.loads(self.rfile.read(int(self.headers.get("content-length", "0"))) or b"{}")
        _Platform.seen.append((self.path, self.headers.get("authorization"), self.headers.get("content-type"), body))
        status, answer = _Platform.answer
        data = json.dumps(answer).encode()
        self.send_response(status)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *args):  # noqa: ANN002
        pass


os.environ["NO_PROXY"] = "127.0.0.1,localhost"  # this PC's loopback, never through a proxy it may be set to use
server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), _Platform)
threading.Thread(target=server.serve_forever, daemon=True).start()
real = cue_module.PlatformCues(f"http://127.0.0.1:{server.server_address[1]}", "our-sheikh", "tok")
real.session_id = "s-7"
answers = []
for answer in [(200, {"leader": {"key": "sheikh"}}), (409, {"error": "No live Zikr in this Halqah."}), (409, {"error": "stale session"}),
               (400, {"error": "unknown leader"}), (404, {"error": "Not found"}), (401, {"error": "unauthorized"}), (503, {})]:
    _Platform.answer = answer
    answers.append(real.leader("sheikh"))
server.shutdown()
server.server_close()
check("on the wire: the route, the relay's token, JSON, the leader and the session",
      _Platform.seen[0] == ("/v1/service/groups/our-sheikh/leader", "Bearer tok", "application/json", {"leader": "sheikh", "sessionID": "s-7"}),
      _Platform.seen[:1])
check("the platform's answers as the relay reads them", [status for status, _ in answers] == [200, 409, 409, 400, 404, 401, 503]
      and answers[1][1] == "no live Zikr on the platform" and answers[2][1] == "stale session", answers)
dead = cue_module.PlatformCues("http://127.0.0.1:9", "our-sheikh", "tok").leader("sheikh")
check("no platform to reach: 0, never an error raised", dead[0] == 0, dead)


# 4. In the relay (relay_agent.Relay), with a fake clock, platform and chat.
for name in ("aiortc", "aiortc.mediastreams", "av"):
    sys.modules.setdefault(name, types.ModuleType(name))
audio_io = types.ModuleType("audio_io")


class _Buffer:
    def __init__(self, *a, **k):
        self.last_sound = 0.0

    def take_peak(self):
        return 0

    def write(self, *_):
        pass


audio_io.PcmBuffer = audio_io.ElasticBuffer = _Buffer
audio_io.elastic_switch = lambda: ""
audio_io.BufferTrack = audio_io.DeviceInput = audio_io.DeviceOutput = object
audio_io.drain = None
sys.modules["audio_io"] = audio_io
live_client = types.ModuleType("live_client")
live_client.ApiError = Exception
live_client.Worker = lambda *a, **k: types.SimpleNamespace(call=None)
live_client.publish = live_client.pull = None
sys.modules["live_client"] = live_client
programme = types.ModuleType("programme")
programme.Programme = object
sys.modules["programme"] = programme
stage_picture_module = types.ModuleType("stage_picture")
stage_picture_module.StagePicture = lambda *a, **k: None
sys.modules["stage_picture"] = stage_picture_module
audio_picker = types.ModuleType("audio_picker")
audio_picker.ORDER = ["tasbih", "latifa-1", "latifa-2", "latifa-3", "latifa-4", "latifa-5", "latifa-6", "latifa-7",
                      "raabta", "ahadiyat", "maiyyat", "aqrabiyyat", "sair-kaaba", "rauza-athar", "masjid-nabawi", "shajra"]
audio_picker.ahead = lambda a, b: (b not in audio_picker.ORDER or (b == "latifa-7" and a == "latifa-1")
                                   or (a in audio_picker.ORDER and audio_picker.ORDER.index(a) > audio_picker.ORDER.index(b)))
audio_picker.WAITING, audio_picker.BAYAN, audio_picker.BAYAN_AFTER = "waiting", "bayan", "bayan-after"
audio_picker.RETURN = "raabta"
audio_picker.platform_id = lambda stage: "latifa-1" if stage == audio_picker.RETURN else stage
sys.modules["audio_picker"] = audio_picker

import relay_agent as ra  # noqa: E402

pt = ra.pt
ra.log = said_lines.append
FLAG = TMP / "leader-off.flag"
leader_module.LEADER_FLAG = FLAG  # never the relay folder's own switch
SOURCE_FLAG = TMP / "source-off.flag"
leader_module.SOURCE_FLAG = SOURCE_FLAG  # ...nor its "live from" switch
SOURCE = TMP / "source"  # the "live from" boxes: none until section 5b lays some
SOURCE.mkdir()
ra.DUA_FILE = TMP / "dua.txt"
ra.PENDING_FILE = TMP / "pending.json"


class Stop(Exception):
    pass


class Clock:
    def __init__(self):
        self.now = 1_000_000.0


class Chat:
    """A chat follower that gives what was typed since the last read."""

    def __init__(self):
        self.lines: list = []
        self.seconds = 0.0

    def new(self, view):
        lines, self.lines = self.lines, []
        return lines


class Stream:
    """The encoder's side: each picture it was given, in order."""

    def __init__(self):
        self.pictures: list = []
        self.started = self.stopped = 0
        self.state = "idle"
        self.buffer = types.SimpleNamespace(write=lambda *a: None)

    def set_picture(self, picture):
        self.pictures.append(picture)

    def start(self):
        self.started += 1

    def stop(self):
        self.stopped += 1


def make(token="t", **more):
    """A Relay in the room with the lease; `posts` are its calls to the
    platform's leader route, answered from `answers` (200 when empty)."""
    clock = Clock()
    ra.time.time = lambda: clock.now

    async def fake_sleep(seconds):
        clock.now += max(seconds, 0)

    async def to_thread(fn, *args, **kwargs):
        return fn(*args, **kwargs)

    ra.asyncio.sleep, ra.asyncio.to_thread = fake_sleep, to_thread
    ra.DUA_FILE.unlink(missing_ok=True)
    ra.PENDING_FILE.unlink(missing_ok=True)
    FLAG.unlink(missing_ok=True)
    said_lines.clear()
    cfg = {"WORKER_URL": "http://x", "RELAY_KEY": "k", "AUDIO_PICKER": "0", "RECORD_SESSIONS": "0",
           "CUE_HOSTS": "ameer_imam,ghazi_faiz,siqarian2,Haleem9", "PALTALK_ROOM": "Our Sheikh", "PALTALK_USER": "Our Shiekh TEST", **more}
    if token:
        cfg["PLATFORM_CUE_TOKEN"] = token
    relay = ra.Relay(cfg)
    relay.lease, relay.lease_deadline = True, float("inf")
    relay.joined, relay.joined_at = "room open", clock.now - 600
    relay.chat = Chat()
    relay.leader_strips = Strips(STRIPS, lambda message: ra.log(message))
    relay.source_strips = Strips(SOURCE, lambda message: ra.log(message), keys=SOURCE_KEYS, what="source", noun="box")
    relay.posts, relay.answers, relay.cues, relay.post_times = [], [], [], []

    def leader(key, session_id=None):
        relay.posts.append((key, session_id))
        relay.post_times.append(clock.now)
        answer = relay.answers.pop(0) if relay.answers else (200, '{"leader":{}}')
        if isinstance(answer, Exception):
            raise answer
        return answer

    if relay.platform_cues is not None:
        relay.platform_cues.leader = leader
        relay.platform_cues.post = lambda stage, cue_id=None: (relay.cues.append(stage), (201, "{}"))[1]
        relay.platform_cues.start = lambda title: (201, "{}")
        relay.platform_cues.dua = lambda reason=None: (200, "{}")

    async def worker_call(*a, **k):
        return {}

    relay.worker.call = worker_call
    return relay, clock


async def settle():
    """Lets tasks scheduled on the loop run (the fake sleep never yields)."""
    loop = asyncio.get_running_loop()
    for _ in range(3):
        turn = loop.create_future()
        loop.call_soon(turn.set_result, None)
        await turn
    for task in [t for t in asyncio.all_tasks() if t is not asyncio.current_task()]:
        try:
            await task
        except Exception:  # noqa: BLE001
            pass


async def look(relay, clock, live=None, stage=None, after=3.0):
    """One look of follow_platform, `after` seconds on: `live` is the
    platform's live entry for the Halqah (None: no Zikr)."""
    clock.now += after
    entry = {"id": "our-sheikh", "live": live, "stage": {"stageID": stage} if stage else None}
    real_get, fake = ra._get_json, ra.asyncio.sleep
    ra._get_json = lambda url: {"halqahs": [entry]}

    async def one_round(seconds):
        raise Stop

    ra.asyncio.sleep = one_round
    try:
        await relay.follow_platform()
    except Stop:
        pass
    finally:
        ra.asyncio.sleep, ra._get_json = fake, real_get
    await settle()


async def typed(relay, *lines):
    """The chat read, with `lines` ((sender, text)) typed since the last."""
    relay.chat.lines = list(lines)
    await relay._read_chat(types.SimpleNamespace(ok=True, blind=False))
    await settle()


S1, S2, S3 = {"sessionID": "s-1"}, {"sessionID": "s-2"}, {"sessionID": "s-3"}


async def named_and_told():
    relay, clock = make()
    await look(relay, clock, S1)
    check("a Zikr live and no host's line read: no leader, nothing sent",
          relay.leader is None and relay.posts == [] and relay._picture_leader() is None)
    await typed(relay, ("ameer_imam", "1st Latifa"))
    check("a host's typed cue names the leader", relay.leader == "sheikh" and said("[leader] sheikh: ameer_imam's '1st Latifa'") == 1,
          f"{relay.leader} {said_lines}")
    check("...and the cue itself goes to the platform as ever", relay.cues == ["latifa-1"], relay.cues)
    check("...the platform is told at the platform's next look, not before", relay.posts == [])
    await look(relay, clock, S1)
    check("the next look tells the platform, with the session the name is for",
          relay.posts == [("sheikh", "s-1")] and relay.leader_posted == ("sheikh", "s-1") and said("[leader] sheikh on the platform") == 1,
          relay.posts)
    for _ in range(5):
        await look(relay, clock, S1)
    check("...once: the looks after it send nothing", relay.posts == [("sheikh", "s-1")], relay.posts)
    await typed(relay, ("ameer_imam", "1st Latifa"))
    await look(relay, clock, S1, after=6)
    check("the same cue again (a redraw, a repeat): the same leader, nothing sent again",
          relay.leader == "sheikh" and relay.posts == [("sheikh", "s-1")] and relay.cues == ["latifa-1"], f"{relay.posts} {relay.cues}")
    await typed(relay, ("siqarian2", "2nd"))
    check("another admin's own line changes nothing", relay.leader == "sheikh")
    await typed(relay, ("ghazi_faiz", "1st Latifa"))
    check("a cue seen already is not sent again, and still names who leads",
          relay.leader == "ghazi-faiz" and relay.cues.count("latifa-1") == 1, f"{relay.leader} {relay.cues}")
    await look(relay, clock, S1, after=6)
    check("...and the platform is told of the change", relay.posts == [("sheikh", "s-1"), ("ghazi-faiz", "s-1")], relay.posts)
    await typed(relay, ("siqarian2", "ameer_imam: 3rd"))
    check("a line passed on for the Sheikh names the Sheikh", relay.leader == "sheikh")
    relay.platform_stage, relay.health_at = "latifa-3", 0.0
    relay._health(clock.now)
    line = next((entry for entry in reversed(said_lines) if "[health]" in entry), "")
    check("the health line says who leads, and that the platform has not got it yet",
          "stage=latifa-3 leader=sheikh(not on the platform) dua=no" in line, line)
    await look(relay, clock, S1, after=6)
    check("...and plainly once it has", relay._leader_health() == "sheikh" and relay.posts[-1] == ("sheikh", "s-1"), relay.posts)
    await typed(relay, ("ghazi_faiz", "someone: 4th"))
    check("a line passed on for nobody we know changes nothing", relay.leader == "sheikh")
    await typed(relay, ("Haleem9", "4th"), ("Haleem9", "5th"), ("siqarian2", "ameer_imam: 6th"), ("ghazi_faiz", "7th"))
    check("old lines read as new (over two cues at once): only the newest names the leader",
          relay.leader == "ghazi-faiz" and said("cues at once: only the newest is current") == 1, relay.leader)
    await typed(relay, ("member1", "ameer_imam: 2nd"), ("member2", "Dua"))
    check("a member's line is no host's: it names nobody", relay.leader == "ghazi-faiz")
    await typed(relay, ("ameer_imam", "2nd"), ("member1", "ghazi_faiz: 3rd"), ("member2", "haleem9: Dua"))
    check("...nor after a host's cue in the same read: the host's line names the leader, not the lines under it",
          relay.leader == "sheikh", relay.leader)
    await typed(relay, ("ghazi_faiz", "7th"))
    await typed(relay, ("ameer_imam", "Dua"))
    check("a host's Dua names nobody: who leads stays as the stage lines said", relay.leader == "ghazi-faiz", relay.leader)
    await typed(relay, ("siqarian2", "ameer_imam: Dua"))
    check("...nor a Dua passed on for another", relay.leader == "ghazi-faiz", relay.leader)


asyncio.run(named_and_told())


async def sessions():
    relay, clock = make()
    flips = []
    new_session = relay._new_session
    relay._new_session = lambda live: (flips.append((live, relay.leader)), new_session(live))[1]
    await look(relay, clock, S1)
    await typed(relay, ("ameer_imam", "2nd"))
    await look(relay, clock, S1)
    await look(relay, clock, None)
    check("the session over: the name is held (the next session decides), nothing more sent",
          relay.leader == "sheikh" and relay.posts == [("sheikh", "s-1")] and relay._picture_leader() is None, relay.posts)
    await look(relay, clock, S2, after=3600)
    check("a new session an hour on: the last session's leader is dropped, and nothing sent for it",
          relay.leader is None and relay.posts == [("sheikh", "s-1")] and said("before this session: no leader") == 1, said_lines[-3:])
    check("...before the relay takes the Zikr as live: the old name is never the new session's", flips[-1] == (True, None), flips)
    await typed(relay, ("ghazi_faiz", "1st Latifa"))
    await look(relay, clock, S2)
    check("...until a host's line names one for it", relay.posts[-1] == ("ghazi-faiz", "s-2"), relay.posts)

    # The typed line that starts a session is read before the session is live.
    relay, clock = make()
    await typed(relay, ("ghazi_faiz", "1st Latifa"))
    check("a line read with no Zikr live names the leader, and nothing is sent yet", relay.leader == "ghazi-faiz" and relay.posts == [])
    await look(relay, clock, None, after=10)
    await look(relay, clock, S3, after=50)
    check("a name read 60 s before the session began is the session's: kept and sent for it",
          relay.leader == "ghazi-faiz" and relay.posts == [("ghazi-faiz", "s-3")] and said("60 s before this session, kept for it") == 1,
          f"{relay.posts} {said_lines[-3:]}")
    relay, clock = make()
    await typed(relay, ("ghazi_faiz", "1st Latifa"))
    await look(relay, clock, S3, after=ra.LEADER_FRESH + 1)
    check("...one read over three minutes before it is not", relay.leader is None and relay.posts == [])
    relay, clock = make()
    await typed(relay, ("ghazi_faiz", "1st Latifa"))
    await look(relay, clock, S3, after=-86_400)
    check("...nor one the clock, set back, dates after the session's start", relay.leader is None and relay.posts == [])

    # Yesterday's leader, named again today by the line that starts today's session.
    relay, clock = make()
    await look(relay, clock, S1)
    await typed(relay, ("ameer_imam", "7th"))
    await look(relay, clock, S1)
    await look(relay, clock, None)
    clock.now += 86_400
    await typed(relay, ("ameer_imam", "1st Latifa"))
    await look(relay, clock, S2, after=20)
    check("the same leader named again for the next day's session is kept, and sent for that session",
          relay.leader == "sheikh" and relay.posts == [("sheikh", "s-1"), ("sheikh", "s-2")], relay.posts)

    # One session straight after another, with no look between them that saw none.
    relay, clock = make()
    await look(relay, clock, S1)
    await typed(relay, ("ameer_imam", "2nd"))
    await look(relay, clock, S1)
    await look(relay, clock, S2, after=600)
    check("a new session with no 'not live' seen between: the old name is dropped all the same",
          relay.leader is None and relay.posts == [("sheikh", "s-1")], relay.posts)
    # A platform that gives its sessions no id: the look that saw none still parts them.
    relay, clock = make()
    await look(relay, clock, {"startedAt": "2026-12-08T05:00:00Z"})
    await typed(relay, ("ameer_imam", "2nd"))
    await look(relay, clock, {"startedAt": "2026-12-08T05:00:00Z"})
    check("a session without an id: the name is sent without one", relay.posts == [("sheikh", None)], relay.posts)
    await look(relay, clock, None)
    await look(relay, clock, True, after=3600)
    check("...and the next session, whatever it is called, starts with no leader", relay.leader is None and len(relay.posts) == 1)


asyncio.run(sessions())


async def restart_in_mid_session():
    relay, clock = make()
    live = {"sessionID": "s-9", "leader": {"key": "ghazi-faiz", "heading": "Zikr led by Khalifa-e-Majaz", "name": "Ghazi Faiz"}}
    await look(relay, clock, live)
    check("a relay started in mid-session takes the leader the platform has, and sends nothing",
          relay.leader == "ghazi-faiz" and relay.leader_posted == ("ghazi-faiz", "s-9") and relay.posts == []
          and said("[leader] ghazi-faiz: as the platform has it") == 1 and relay._leader_health() == "ghazi-faiz", said_lines)
    for _ in range(3):
        await look(relay, clock, live)
    check("...once", said("as the platform has it") == 1 and relay.posts == [])
    await typed(relay, ("siqarian2", "ameer_imam: 5th"))
    await look(relay, clock, live, after=6)
    check("a host's line after it names the leader as ever, and the platform is told",
          relay.leader == "sheikh" and relay.posts == [("sheikh", "s-9")], relay.posts)
    await look(relay, clock, live, after=6)
    check("the relay's own reading stands over what the platform still shows", relay.leader == "sheikh" and len(relay.posts) == 1)
    for theirs in ({"key": "someone"}, {"key": None}, {}, None, "sheikh", ["sheikh"], {"key": ["sheikh"]}):
        relay, clock = make()
        await look(relay, clock, {"sessionID": "s-9", "leader": theirs})
        check(f"the platform's leader as {theirs!r}: not taken", relay.leader is None and relay.posts == []
              and relay.platform_is_live and not said("failed"), said_lines)


asyncio.run(restart_in_mid_session())


async def switched_off():
    relay, clock = make()
    FLAG.write_text("")
    await look(relay, clock, {"sessionID": "s-1", "leader": {"key": "haleem"}})
    await typed(relay, ("ameer_imam", "2nd"))
    await look(relay, clock, S1)
    check("leader-off.flag: no name read, none taken from the platform, none sent; the cue goes as ever",
          relay.leader is None and relay.posts == [] and relay.cues == ["latifa-2"] and relay._leader_health() == "off"
          and not said("[leader]"), said_lines)
    FLAG.unlink()
    await typed(relay, ("ameer_imam", "3rd"))
    await look(relay, clock, S1)
    check("the flag taken away, while running: the next line names the leader and the platform is told",
          relay.leader == "sheikh" and relay.posts == [("sheikh", "s-1")], relay.posts)
    Path(str(FLAG) + ".txt").write_text("")
    await look(relay, clock, S1)
    await typed(relay, ("ghazi_faiz", "4th"))
    await look(relay, clock, S1, after=6)
    check("put back in mid-session (saved as .txt): the name is forgotten and nothing more is sent",
          relay.leader is None and relay.posts == [("sheikh", "s-1")] and relay._picture_leader() is None, relay.posts)
    Path(str(FLAG) + ".txt").unlink()
    await look(relay, clock, {"sessionID": "s-1", "leader": {"key": "sheikh"}})
    check("...and taken away again, the relay goes on as after a restart: the platform's name for the session",
          relay.leader == "sheikh" and relay.posts == [("sheikh", "s-1")], relay.posts)


asyncio.run(switched_off())


async def platform_trouble():
    relay, clock = make()
    await look(relay, clock, S1)
    await typed(relay, ("ameer_imam", "2nd"))
    relay.answers = [RuntimeError("boom")]
    await look(relay, clock, S1)
    check("a call that raises never reaches the relay's loop: the Zikr is followed, the name held",
          relay.platform_is_live and relay.leader == "sheikh" and relay.leader_posted is None and not relay.leader_posting
          and said("telling the platform who leads failed") == 1, said_lines)
    for _ in range(10):
        await look(relay, clock, S1)
    check("...and is not tried again at every look", len(relay.posts) == 1, relay.posts)
    await look(relay, clock, S1, after=ra.LEADER_ASK_AGAIN + 1)
    check("...but ten minutes on, and then taken", len(relay.posts) == 2 and relay.leader_posted == ("sheikh", "s-1"), relay.posts)

    relay, clock = make()
    await look(relay, clock, S1)
    await typed(relay, ("ameer_imam", "2nd"))
    relay.answers = [(503, "refused"), (503, "refused"), (0, "TimeoutError"), (409, "stale session"), (409, "no live Zikr on the platform")]
    await look(relay, clock, S1)
    await look(relay, clock, S1, after=3)
    check("the platform down (503): not tried again within five seconds", len(relay.posts) == 1, relay.posts)
    for _ in range(12):
        await look(relay, clock, S1, after=3)
    check("...tried again on later looks until it is taken (503, the network, 409), each trouble said once",
          len(relay.posts) == 6 and relay.leader_posted == ("sheikh", "s-1") and said("not taken by the platform (503 refused)") == 1
          and said("not taken by the platform (0 TimeoutError)") == 1 and said("(409 stale session)") == 1
          and said("[leader] sheikh on the platform") == 1, f"{relay.posts} {said_lines}")
    spaced = [b - a for a, b in zip(relay.post_times, relay.post_times[1:])]
    check("...never more than one try in five seconds", len(spaced) == 5 and all(gap >= ra.LEADER_POST_EVERY for gap in spaced), spaced)

    relay, clock = make()
    await look(relay, clock, S1)
    await typed(relay, ("ameer_imam", "2nd"))
    relay.answers = [(404, "refused"), (404, "refused")]
    for _ in range(20):
        await look(relay, clock, S1)
    check("a platform without the route yet (404): said once, not asked again for ten minutes",
          len(relay.posts) == 1 and said("no route for the leader yet (404)") == 1 and relay._leader_health() == "sheikh(not on the platform)",
          relay.posts)
    await look(relay, clock, S1, after=ra.LEADER_ASK_AGAIN + 1)
    await look(relay, clock, S1, after=ra.LEADER_ASK_AGAIN + 1)
    check("...asked again then, said no second time, and taken once the platform knows the route",
          len(relay.posts) == 3 and said("no route for the leader yet (404)") == 1 and relay.leader_posted == ("sheikh", "s-1"), relay.posts)

    relay, clock = make()
    await look(relay, clock, S1)
    await typed(relay, ("ameer_imam", "2nd"))
    relay.answers = [(401, "bad token"), (403, "refused"), (400, "refused")]
    for _ in range(20):
        await look(relay, clock, S1)
    check("a refused token (401): the relay's usual word for it, once, and no storm of tries",
          len(relay.posts) == 1 and said(ra.TOKEN_REFUSED) == 1 and relay.platform_problem == ra.TOKEN_REFUSED, f"{relay.posts} {said_lines}")
    await look(relay, clock, S1, after=ra.LEADER_ASK_AGAIN + 1)
    await look(relay, clock, S1, after=ra.LEADER_ASK_AGAIN + 1)
    check("...403 the same; a key the platform does not know (400) is not sent every few seconds either",
          len(relay.posts) == 3 and said(ra.TOKEN_REFUSED) == 1 and said("refused by the platform (400 refused)") == 1, relay.posts)
    await look(relay, clock, S1, after=ra.LEADER_ASK_AGAIN + 1)
    check("...and a write taken again clears the refusal", relay.leader_posted == ("sheikh", "s-1") and relay.platform_problem is None
          and said("the platform takes the relay's writes again") == 1, said_lines[-3:])

    relay, clock = make()
    await look(relay, clock, S1)
    await typed(relay, ("ghazi_faiz", "2nd"))
    relay.answers = [(400, "refused")]
    for _ in range(6):
        await look(relay, clock, S1)
    await typed(relay, ("siqarian2", "ameer_imam: 3rd"))
    await look(relay, clock, S1)
    soon = list(relay.posts)
    await look(relay, clock, S1)
    check("another name is not held back by the wait after the last one's refusal - nor sent within five seconds of being read",
          soon == [("ghazi-faiz", "s-1")] and relay.posts == [("ghazi-faiz", "s-1"), ("sheikh", "s-1")]
          and relay.leader_posted == ("sheikh", "s-1"), f"{soon} {relay.posts}")

    relay, clock = make()
    relay.lease = False
    await look(relay, clock, S1)
    await typed(relay, ("ameer_imam", "2nd"))
    await look(relay, clock, S1)
    check("no lease (another relay acts): the name is read, nothing is sent", relay.leader == "sheikh" and relay.posts == [])
    relay.lease = True
    await look(relay, clock, S1)
    check("...sent once the lease is this relay's", relay.posts == [("sheikh", "s-1")])

    relay, clock = make()
    await look(relay, clock, S1)
    await typed(relay, ("ameer_imam", "2nd"))
    relay.leader_posting = True
    await look(relay, clock, S1)
    check("a try still on its way: no second one beside it", relay.posts == [])

    relay, clock = make(token="")
    await look(relay, clock, S1)
    await typed(relay, ("ameer_imam", "2nd"))
    await look(relay, clock, S1)
    check("a relay with no platform token: the name is read, nothing sent, nothing fails",
          relay.platform_cues is None and relay.leader == "sheikh" and relay.platform_is_live and not said("failed"), said_lines)

    # The leader's own code failing is never the relay's failure.
    relay, clock = make()
    real_of = ra.leader_of
    ra.leader_of = lambda *a: (_ for _ in ()).throw(ValueError("broken"))
    await look(relay, clock, S1)
    await typed(relay, ("ameer_imam", "2nd"))
    await typed(relay, ("ameer_imam", "3rd"))
    ra.leader_of = real_of
    check("the reading failing: the cues go as ever, no name, said once",
          relay.cues == ["latifa-2", "latifa-3"] and relay.leader is None and said("reading the leader from the chat failed") == 1, said_lines)
    relay, clock = make()
    await look(relay, clock, S1)
    await typed(relay, ("ameer_imam", "2nd"))
    real_switch = ra.leader_switch
    ra.leader_switch = lambda: (_ for _ in ()).throw(OSError("no disk"))
    await look(relay, clock, S1, stage="latifa-2")
    await look(relay, clock, None)
    ra.leader_switch = real_switch
    check("the session's following failing: the platform is followed as ever, with no name rather than a wrong one, said once",
          relay.leader is None and relay.posts == [] and not relay.platform_is_live
          and said("following the platform's session for the leader failed") == 1 and relay._picture_leader() is None, said_lines)


asyncio.run(platform_trouble())

# The start's line, beside the other switches'.
relay, clock = make()
line = relay._leader_switch_line()
check("the start's line: whose accounts name whom, the switch and its state, the headings' folder and what is not in it",
      line.startswith("[switches] ") and "(ameer_imam=sheikh, ghazi_faiz=ghazi-faiz, haleem9=haleem)" in line
      and "leader-off.flag turns it off" in line and " - on; " in line and f"headings in {STRIPS}, not there: haleem.png" in line
      and "CUE_HOSTS" not in line, line)
relay, clock = make(CUE_HOSTS="ameer_imam,ghazi_faiz,siqarian2", LEADER_ACCOUNTS="ameer_imam=sheikh,Haleem9=haleem,x=nobody")
FLAG.write_text("")
line = relay._leader_switch_line()
check("...an account whose own lines are no cues is named, and the switch when it is set",
      "(ameer_imam=sheikh, haleem9=haleem)" in line and " - leader-off.flag; " in line
      and line.endswith("not among CUE_HOSTS, so their own lines name nobody: haleem9"), line)
FLAG.unlink()


# 5. The stream's picture.
RAW = {None: png(stage_picture(seed=20)), "latifa-1": png(stage_picture(seed=21)), "latifa-2": png(stage_picture(seed=22))}
CAPTURE = png(stage_picture(seed=23))
PLAIN = {name: opened(data).getpixel((160, 160)) for name, data in RAW.items()}


def shows(picture: bytes):
    """What lies in the heading's place: a leader's heading, or the stage itself (None)."""
    return {GOLD: "sheikh", BLUE: "ghazi-faiz"}.get(opened(picture).getpixel((160, 160)))


def picture_relay():
    relay, clock = make()
    relay.programme = Stream()
    relay.shot = None
    relay.picture = types.SimpleNamespace(ready=lambda stage, age: RAW.get(stage), prepare=lambda: None,
                                          refresh=lambda: (relay.shot, setattr(relay, "shot", None))[0])
    relay.platform_is_live, relay.platform_stage = True, "latifa-1"
    return relay, clock, relay.programme.pictures


async def pictures():
    relay, clock, shown = picture_relay()
    await relay._show_ready_picture()
    check("no leader named: the stage's picture goes out as it came (the very bytes)", len(shown) == 1 and shown[0] is RAW["latifa-1"])
    await relay._show_ready_picture()
    check("...once, as before", len(shown) == 1)
    relay.leader = "sheikh"
    await relay._show_ready_picture()
    check("a leader named though the stage did not change: the picture is laid again, under the leader's heading",
          len(shown) == 2 and shows(shown[1]) == "sheikh" and same_outside(opened(shown[1]), opened(RAW["latifa-1"]), BOX)
          and said("[leader] the stream's picture laid again: sheikh") == 1, said_lines)
    for _ in range(4):
        await relay._show_ready_picture()
    check("...once", len(shown) == 2)
    relay.leader = "ghazi-faiz"
    await relay._show_ready_picture()
    check("another host leads: the same stage's picture under the other heading", len(shown) == 3 and shows(shown[2]) == "ghazi-faiz"
          and same_outside(opened(shown[2]), opened(RAW["latifa-1"]), BOX))
    relay.platform_stage = "latifa-2"
    await relay._show_ready_picture()
    check("the next stage: its picture, under the heading",
          len(shown) == 4 and shows(shown[3]) == "ghazi-faiz" and same_outside(opened(shown[3]), opened(RAW["latifa-2"]), BOX)
          and relay.picture_shown is RAW["latifa-2"] and said("[stage] picture: latifa-2 (drawn ahead)") == 1)
    FLAG.write_text("")
    await relay._show_ready_picture()
    check("leader-off.flag, while running: the picture again as it came, within the half second",
          len(shown) == 5 and shown[4] is RAW["latifa-2"])
    FLAG.unlink()
    await relay._show_ready_picture()
    check("...and under the heading again with the flag gone", len(shown) == 6 and shows(shown[5]) == "ghazi-faiz")
    path = STRIPS / "ghazi-faiz.png"
    was = path.stat()
    heading(GOLD).save(path)
    os.utime(path, ns=(was.st_atime_ns, was.st_mtime_ns + 2_000_000_000))
    await relay._show_ready_picture()
    check("a heading's file replaced while running: the picture laid again from the new file",
          len(shown) == 7 and shows(shown[6]) == "sheikh")
    heading(BLUE).save(path)
    os.utime(path, ns=(was.st_atime_ns, was.st_mtime_ns + 4_000_000_000))
    relay.leader = "haleem"
    await relay._show_ready_picture()
    await relay._show_ready_picture()
    check("a leader with no heading file: the picture as it came, laid once",
          len(shown) == 8 and shown[7] is RAW["latifa-2"] and said("no heading for haleem") == 1)
    heading(BLUE).save(STRIPS / "haleem.png")
    await relay._show_ready_picture()
    check("...and under the heading once the file is there (no restart)", len(shown) == 9 and shows(shown[8]) == "ghazi-faiz")
    (STRIPS / "haleem.png").unlink()
    relay.platform_is_live = False
    await relay._show_ready_picture()
    check("no Zikr live on the platform (the app on air): the picture before the first stage, without a heading",
          len(shown) == 10 and shown[9] is RAW[None])

    # A stage with no picture drawn ahead: the live page's capture, kept as it came.
    relay, clock, shown = picture_relay()
    relay.leader, relay.platform_stage, relay.shot = "sheikh", "custom", CAPTURE
    await programme_rounds(relay, clock, {"sessionID": "s-1"}, 1)
    check("a captured picture goes out under the heading too", len(shown) == 1 and shows(shown[0]) == "sheikh"
          and same_outside(opened(shown[0]), opened(CAPTURE), BOX) and relay.picture_shown is None and relay.stream_raw is CAPTURE)
    relay.leader = "ghazi-faiz"
    await programme_rounds(relay, clock, {"sessionID": "s-1"}, 1)
    check("...and is laid again from the capture as it came when the leader changes (no new capture)",
          len(shown) == 2 and shows(shown[1]) == "ghazi-faiz" and same_outside(opened(shown[1]), opened(CAPTURE), BOX))
    relay.leader = None
    await programme_rounds(relay, clock, {"sessionID": "s-1"}, 1)
    check("...and as it came with no leader", len(shown) == 3 and shown[2] is CAPTURE)

    # Paltalk's camera gets what the stream gets; the resting frame is never touched.
    relay, clock, shown = picture_relay()
    camera: list = []
    relay.camera = types.SimpleNamespace(set_picture=camera.append)
    relay.leader = "sheikh"
    laid_with: list = []
    apply = relay.leader_strips.apply
    relay.leader_strips.apply = lambda picture, key: (laid_with.append(key), apply(picture, key))[1]
    await programme_rounds(relay, clock, {"sessionID": "s-1"}, 1)
    check("the camera's picture is the stream's", len(camera) == 1 and camera[0] is shown[0] and shows(camera[0]) == "sheikh")
    relay.platform_is_live = False
    await programme_rounds(relay, clock, None, 1)
    resting = (ra.HERE / "daily_zikr_frame.png").read_bytes()
    check("between sessions: the resting frame as it is on disk, never under a heading",
          camera[-1] == resting and laid_with == ["sheikh"] and len(shown) == 1, laid_with)

    # The heading failing is never the picture's failure.
    relay, clock, shown = picture_relay()
    relay.leader = "sheikh"
    relay.leader_strips.apply = lambda picture, key: (_ for _ in ()).throw(MemoryError("no memory"))
    await relay._show_ready_picture()
    await relay._show_ready_picture()
    relay.platform_stage = "latifa-2"
    await relay._show_ready_picture()
    check("the laying failing: each stage's picture goes out as it came, said once",
          [picture is RAW[name] for picture, name in zip(shown, ("latifa-1", "latifa-2"))] == [True, True] and len(shown) == 2
          and said("laying the leader's heading on the picture failed") == 1, said_lines)
    relay, clock, shown = picture_relay()
    relay.leader = "sheikh"
    relay.leader_strips.mark = lambda key: (_ for _ in ()).throw(OSError("no disk"))
    await relay._show_ready_picture()
    await relay._show_ready_picture()
    check("the heading's file not to be looked at: the picture as it came, once", len(shown) == 1 and shown[0] is RAW["latifa-1"], len(shown))
    relay, clock, shown = picture_relay()
    relay.picture.ready = lambda stage, age: b"not a picture"
    relay.leader = "sheikh"
    await relay._show_ready_picture()
    check("a stage picture that is no picture goes to the encoder as before", shown == [b"not a picture"])


async def programme_rounds(relay, clock, live, rounds):
    """`rounds` rounds of run_programme (each one waits 10 x 0.5 s), the
    platform's live entry being `live`."""
    sleeps = {"n": 0}
    fake, real_get = ra.asyncio.sleep, ra._get_json

    async def sleep(seconds):
        sleeps["n"] += 1
        await fake(seconds)
        if sleeps["n"] >= rounds * 10:
            raise Stop

    ra.asyncio.sleep = sleep
    ra._get_json = lambda url: {"halqahs": [{"id": "our-sheikh", "live": live}]}
    try:
        await relay.run_programme()
    except Stop:
        pass
    finally:
        ra.asyncio.sleep, ra._get_json = fake, real_get


asyncio.run(pictures())


# 5b. The "live from" box at the foot of the stream's picture (owner, 10
# December 2026): the Paltalk room's while the relay is in the room, the app's
# while the app's broadcast is on air, none otherwise - laid with the leader's
# heading, never over it, and never the picture's failure.
FOOT = (100, 172, 220, 179)
RED, GREEN = (200, 40, 40), (40, 160, 60)


def box_of(picture: bytes):
    """What lies in the box's place: a source's box, or the stage itself (None)."""
    return {RED: "paltalk", GREEN: "app"}.get(opened(picture).getpixel((160, 175)))


def laid_plainly(raw: bytes, *strips) -> bytes:
    """`raw` with each strip laid over the whole frame, in turn: what the relay must send."""
    image = opened(raw)
    for strip in strips:
        image = whole_frame(image, strip)
    return image.tobytes()


async def source_boxes():
    heading(RED, box=FOOT).save(SOURCE / "paltalk.png")
    heading(GREEN, box=FOOT).save(SOURCE / "app.png")
    relay, clock, shown = picture_relay()
    paltalk_box, app_box, sheikh = heading(RED, box=FOOT), heading(GREEN, box=FOOT), heading(GOLD)
    await relay._show_ready_picture()
    check("in the Paltalk room: the stage's picture under the room's box, the rest of it as it came",
          len(shown) == 1 and box_of(shown[0]) == "paltalk" and shows(shown[0]) is None
          and opened(shown[0]).tobytes() == laid_plainly(RAW["latifa-1"], paltalk_box))
    await relay._show_ready_picture()
    check("...once", len(shown) == 1)
    relay.leader = "sheikh"
    await relay._show_ready_picture()
    check("a leader named: the heading and the box, each in its own place; only the leader's line said",
          len(shown) == 2 and opened(shown[1]).tobytes() == laid_plainly(RAW["latifa-1"], sheikh, paltalk_box)
          and said("[leader] the stream's picture laid again: sheikh") == 1 and said("[source] the stream's picture laid again") == 0,
          said_lines[-3:])
    relay.mode = "app"
    await relay._show_ready_picture()
    await relay._show_ready_picture()
    check("the app's broadcast on the air: the same stage laid again once, under the app's box; only the box's line said",
          len(shown) == 3 and opened(shown[2]).tobytes() == laid_plainly(RAW["latifa-1"], sheikh, app_box)
          and said("[source] the stream's picture laid again: app") == 1 and said("[leader] the stream's picture laid again") == 1,
          said_lines[-3:])
    relay.platform_stage = "latifa-2"
    await relay._show_ready_picture()
    check("the next stage: its picture, under the heading and the box",
          len(shown) == 4 and opened(shown[3]).tobytes() == laid_plainly(RAW["latifa-2"], sheikh, app_box))
    relay.mode, relay.joined = "idle", None
    await relay._show_ready_picture()
    check("neither in the room nor the app on air: no box, the heading stays",
          len(shown) == 5 and opened(shown[4]).tobytes() == laid_plainly(RAW["latifa-2"], sheikh)
          and said("[source] the stream's picture laid again: no box") == 1)
    relay.mode, relay.joined = "paltalk", "room open"
    await relay._show_ready_picture()
    check("in the room again: the room's box again", len(shown) == 6 and box_of(shown[5]) == "paltalk" and shows(shown[5]) == "sheikh")
    SOURCE_FLAG.write_text("")
    await relay._show_ready_picture()
    check("source-off.flag, while running: no box within the half second, the heading stays",
          len(shown) == 7 and box_of(shown[6]) is None and shows(shown[6]) == "sheikh" and "source-off" in relay._source_switch_line())
    FLAG.write_text("")
    await relay._show_ready_picture()
    check("...and with leader-off.flag too: the stage's picture as it came (the very bytes)", len(shown) == 8 and shown[7] is RAW["latifa-2"])
    FLAG.unlink()
    SOURCE_FLAG.unlink()
    await relay._show_ready_picture()
    check("...and both back with the flags gone", len(shown) == 9 and box_of(shown[8]) == "paltalk" and shows(shown[8]) == "sheikh")
    (SOURCE / "app.png").rename(SOURCE / "app.kept")
    relay.mode = "app"
    await relay._show_ready_picture()
    await relay._show_ready_picture()
    check("the app's box missing: the picture under the heading alone, said once",
          len(shown) == 10 and box_of(shown[9]) is None and shows(shown[9]) == "sheikh" and said("[source] no box for app") == 1
          and "not there: app.png" in relay._source_switch_line())
    (SOURCE / "app.kept").rename(SOURCE / "app.png")
    await relay._show_ready_picture()
    check("...and under it once the file is there (no restart)", len(shown) == 11 and box_of(shown[10]) == "app")
    relay.platform_is_live = False
    await relay._show_ready_picture()
    check("no Zikr live on the platform, the app on air: the picture before the first stage, under the app's box alone",
          len(shown) == 12 and opened(shown[11]).tobytes() == laid_plainly(RAW[None], app_box))

    # A captured picture (no stage drawn ahead) gets the box too, and is laid again from the capture as it came.
    relay, clock, shown = picture_relay()
    relay.leader, relay.platform_stage, relay.shot = "ghazi-faiz", "custom", CAPTURE
    await programme_rounds(relay, clock, {"sessionID": "s-1"}, 1)
    check("a captured picture goes out under the heading and the box",
          len(shown) == 1 and opened(shown[0]).tobytes() == laid_plainly(CAPTURE, heading(BLUE), paltalk_box) and relay.stream_raw is CAPTURE)
    relay.mode = "app"
    await programme_rounds(relay, clock, {"sessionID": "s-1"}, 1)
    check("...and is laid again from the capture as it came when the app goes on the air (no new capture)",
          len(shown) == 2 and opened(shown[1]).tobytes() == laid_plainly(CAPTURE, heading(BLUE), app_box))

    # The box failing is never the picture's failure, nor the heading's.
    relay, clock, shown = picture_relay()
    relay.leader = "sheikh"
    relay.source_strips.apply = lambda picture, key: (_ for _ in ()).throw(MemoryError("no memory"))
    await relay._show_ready_picture()
    await relay._show_ready_picture()
    relay.platform_stage = "latifa-2"
    await relay._show_ready_picture()
    check("the box's laying failing: each stage's picture under the heading alone, said once",
          len(shown) == 2 and opened(shown[0]).tobytes() == laid_plainly(RAW["latifa-1"], sheikh)
          and opened(shown[1]).tobytes() == laid_plainly(RAW["latifa-2"], sheikh)
          and said('[source] laying the "live from" box on the picture failed') == 1, said_lines[-3:])
    relay, clock, shown = picture_relay()
    relay.source_strips.mark = lambda key: (_ for _ in ()).throw(OSError("no disk"))
    await relay._show_ready_picture()
    await relay._show_ready_picture()
    check("the box's file not to be looked at: the picture as it came, once", len(shown) == 1 and shown[0] is RAW["latifa-1"], len(shown))
    relay, clock, shown = picture_relay()
    relay._picture_source = lambda: (_ for _ in ()).throw(RuntimeError("no mode"))
    relay.leader = "sheikh"
    await relay._show_ready_picture()
    check("choosing the box failing: the picture under the heading alone", len(shown) == 1 and shows(shown[0]) == "sheikh"
          and box_of(shown[0]) is None)
    for path in SOURCE.iterdir():
        path.unlink()


asyncio.run(source_boxes())


# 6. Paltalk's chat rebuilt in mid-session: lines over ten minutes old read
#    as new again (the real follower, on lines as pywinauto shows them). The
#    line of a leader who has since handed over must not bring them back.
class _Part:
    def __init__(self, aid, text):
        self.element_info = types.SimpleNamespace(automation_id=aid, name="", control_type="")
        self.words = text

    def window_text(self):
        return self.words

    @property
    def iface_text(self):
        return types.SimpleNamespace(DocumentRange=types.SimpleNamespace(GetText=lambda n: self.words))


class _Line:
    serial = 0

    def __init__(self, sender, text):
        _Line.serial += 1
        self.element_info = types.SimpleNamespace(automation_id="x.ui::chatlog::TextMessageWidget",
                                                  runtime_id=(7, _Line.serial), name="", control_type="")
        self.top = _Line.serial
        self.parts = [_Part("a.QLabel", sender), _Part("a.QTextBrowser", text)]

    def rectangle(self):
        return types.SimpleNamespace(top=self.top)

    def descendants(self):
        return self.parts


def chat_view(lines):
    view = pt.View()
    view.ok, view.elements = True, list(lines)
    return view


async def chat_rebuilt():
    relay, clock = make()
    relay.chat = pt.MessageFollower()
    await look(relay, clock, S1)
    await relay._read_chat(chat_view([]))  # the join's first read
    first = _Line("siqarian2", "ameer_imam: 2nd")
    await relay._read_chat(chat_view([first]))
    await settle()
    check("(the real follower) a line passed on for the Sheikh names the Sheikh", relay.leader == "sheikh", relay.leader)
    clock.now += 700
    second = _Line("ghazi_faiz", "3rd")
    await relay._read_chat(chat_view([first, second]))
    await settle()
    check("...and a Khalifa's own line twelve minutes on, the Khalifa", relay.leader == "ghazi-faiz", relay.leader)
    clock.now += 60
    await relay._read_chat(chat_view([_Line("siqarian2", "ameer_imam: 2nd"), _Line("ghazi_faiz", "3rd")]))
    await settle()
    check("the chat rebuilt: the old line reads as new, and names nobody - a newer stage line stands under it",
          relay.leader == "ghazi-faiz" and said("an old line read again") == 1, f"{relay.leader} {said_lines[-4:]}")
    await relay._read_chat(chat_view([_Line("siqarian2", "ameer_imam: 2nd"), _Line("ghazi_faiz", "3rd"), _Line("ameer_imam", "4th")]))
    await settle()
    check("...and the newest line on screen names the leader as ever", relay.leader == "sheikh", relay.leader)
    # Paltalk names only the first line of a sender's run.
    relay, clock = make()
    relay.chat = pt.MessageFollower()
    await relay._read_chat(chat_view([]))
    await relay._read_chat(chat_view([_Line("ghazi_faiz", "1st Latifa"), _Line("", "2nd")]))
    await settle()
    check("a run of one sender's lines (only the first named on screen): the newest is that sender's",
          relay.leader == "ghazi-faiz" and not said("an old line read again"), said_lines)


asyncio.run(chat_rebuilt())

# The headings as they are kept beside the relay (tools/leader_strips.py makes
# them from the websites' own drawing of /broadcast): whole frames, clear but
# for the heading, which stands under both cards in the centre. The page keeps
# everything from row 888 down for it; the cards end at 876 (Sites/src/home.js:
# both lifted 30 dots on 10 December for the "live from" box at the foot).
CARDS_END = 876
for key in LEADER_KEYS:
    path = RELAY / "leader" / f"{key}.png"
    if not path.exists():
        check(f"the heading for {key} is kept beside the relay", False, path)
        continue
    with Image.open(path) as opened:
        strip = opened.convert("RGBA")
    cover = strip.getchannel("A")
    box = cover.getbbox()
    check(f"{key}.png: a whole frame with the heading alone, under the cards and in the centre",
          strip.size == (1920, 1080) and box is not None and box[1] >= CARDS_END and box[3] <= 1080
          and abs((box[0] + box[2]) / 2 - 960) <= 12 and cover.getextrema()[0] == 0, f"{strip.size} {box}")
    plain = Image.new("RGB", (1920, 1080), (10, 59, 44))
    held = io.BytesIO()
    plain.save(held, format="PNG")
    laid = Image.open(io.BytesIO(Strips(RELAY / "leader").apply(held.getvalue(), key))).convert("RGB")
    above, under = (0, 0, 1920, CARDS_END), (0, CARDS_END, 1920, 1080)
    check("...laid on a picture it leaves the cards' part as it was and draws under it",
          laid.size == plain.size and laid.crop(above).tobytes() == plain.crop(above).tobytes()
          and laid.crop(under).tobytes() != plain.crop(under).tobytes())
check("no __init__.py in relay/leader: the folder must never hide leader.py", not (RELAY / "leader" / "__init__.py").exists())

# The "live from" boxes as they are kept beside the relay (the same tool makes
# them from /broadcast?strip=source-<key>): whole frames, clear but for the box,
# at the foot in the centre, on no dot any leader's heading draws on.
HEADINGS = {key: Image.open(RELAY / "leader" / f"{key}.png").convert("RGBA").getchannel("A")
            for key in LEADER_KEYS if (RELAY / "leader" / f"{key}.png").exists()}
for key in SOURCE_KEYS:
    path = RELAY / "source" / f"{key}.png"
    if not path.exists():
        check(f"the box for {key} is kept beside the relay", False, path)
        continue
    with Image.open(path) as opened_box:
        strip = opened_box.convert("RGBA")
    cover = strip.getchannel("A")
    box = cover.getbbox()
    check(f"source/{key}.png: a whole frame with the box alone, at the foot and in the centre",
          strip.size == (1920, 1080) and box is not None and box[1] >= 1000 and box[3] <= 1080
          and abs((box[0] + box[2]) / 2 - 960) <= 12 and cover.getextrema()[0] == 0, f"{strip.size} {box}")
    overlaps = {name: alpha.crop(box).getextrema()[1] for name, alpha in HEADINGS.items()}
    check("...on no dot a leader's heading draws on (a heading's faint shadow aside)",
          len(overlaps) == len(LEADER_KEYS) and max(overlaps.values()) <= 2, overlaps)
    plain = Image.new("RGB", (1920, 1080), (10, 59, 44))
    held = io.BytesIO()
    plain.save(held, format="PNG")
    laid = Image.open(io.BytesIO(Strips(RELAY / "source", keys=SOURCE_KEYS).apply(held.getvalue(), key))).convert("RGB")
    above = (0, 0, 1920, box[1])
    check("...laid on a picture it leaves all above it as it was and draws at the foot",
          laid.crop(above).tobytes() == plain.crop(above).tobytes() and laid.tobytes() != plain.tobytes())
check("no __init__.py in relay/source", not (RELAY / "source" / "__init__.py").exists())
check("the boxes' keys", SOURCE_KEYS == ("paltalk", "app"))

FLAG.unlink(missing_ok=True)
print(f"{failures} failure(s)")
sys.exit(1 if failures else 0)
