"""Evaluation of the opening detector (follower/opening.py) on every recording.

    python eval_opening.py                       # every recording, LOSO params, inline + server speed
    python eval_opening.py --keys d14,t13 --modes inline
    python eval_opening.py --params params/opening-all.json   # one parameter file for all (not honest)
    python eval_opening.py --truth refined       # grade on REFINED's word-timed starts (a second view)
    python eval_opening.py --calibrate           # this laptop's reading times -> the server's (cost model)
    python eval_opening.py --variants plain,tasbih-dropout,join,dropouts,worst
    python eval_opening.py --selftest            # the API: inline = worker thread; hold(); reset()
    python eval_opening.py --live-check d14      # the real worker thread and model, in real time

Results: follower-data/results/opening_eval_v3[_refined].json (every event, reading and grade)
and .txt (the tables), plus the reading load over each Bayan before a Zikr.

Each recording is replayed frame by frame (100 ms) through OpeningDetector
exactly as the relay would feed it. Every reading goes through a cache keyed
by the clip's bytes and the phrase's text and prompt
(relay-recordings/follower-data/cache/opening-small-<key>.pkl), so a rerun
costs no model time. Two timings:
  inline   every reading at once (the window's end is the decision time);
  server   readings one at a time on a simulated server: each takes the
           server's time for its clip length and phrases (this laptop's,
           measured by --calibrate, times the ratio of the server's call
           check, 3.2 s, to this laptop's), and the detector reads the newest
           sound whenever the reader is free - as live.
Params: by default each recording is replayed with the parameters fitted
WITHOUT it (params/opening-loso-<key>.json, written by fit_opening.py), so
every number is held out.

Graded against the truth (relay-recordings/ground-truth/<key>.json): per
opening recitation the decision time, its latency from the recitation's
truth start, whether it was shown while the recitation was still being
recited (decided before the next one's truth start; and with the platform's
1 s on top), misses, anything out of order; the 1st Latifa's latency from
its call; and every event outside an opening (a false opening). Variants:
  plain     the recording as it is
  dropouts  1-5 s of the sound zeroed at random, 0.5 per minute (seeded), as the bench
  join      the relay starts hearing inside the opening (Tasbih +3, +8, +15 s): digital zero before
  worst     never stood down: re-armed 60 s after each opening it followed, so it watches the whole
            Zikr, the Shajra and the Bayan after it (any event there is a false opening)
  tasbih-dropout   1.75 s of the sound lost 0.5 s and 2.9 s into the Tasbih (the bench's d13 case)
"""
from __future__ import annotations

import os

os.environ.setdefault("HF_HUB_OFFLINE", "1")   # the models are cached; never reach the network

import argparse
import hashlib
import json
import pickle
import sys
import time
import wave
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))
import opening  # noqa: E402
import stages  # noqa: E402

LIVE_RELAY = HERE.parent
REC_DIR = LIVE_RELAY.parents[2] / "relay-recordings"
GT_DIR = REC_DIR / "ground-truth"
DATA_DIR = REC_DIR / "follower-data"
CACHE_DIR = DATA_DIR / "cache"
RESULTS_DIR = DATA_DIR / "results"
PARAMS_DIR = HERE / "params"
COST_PATH = RESULTS_DIR / "opening_cost.json"
RATE, FRAME = stages.RATE, stages.FRAME
SERVER_CALL_SECONDS = 3.2   # the server's 17-phrase call check on a 5.4 s clip, 4 threads (relay log 9-14 Nov)
ACK = 1.0                   # the platform shows a stage about 1 s after it is given (the bench's --ack)

RECORDINGS = {
    "d10": "daily-20261110-zikr.wav", "d11": "daily-20261111-full.wav", "d12": "daily-20261112-full.wav",
    "d13": "daily-20261113.wav", "d14": "daily-20261114.wav",
    "t9": "tahajjud-20261109.wav", "t10": "tahajjud-20261110.wav", "t11": "tahajjud-20261111.wav",
    "t12": "tahajjud-20261112.wav", "t13": "tahajjud-20261113.wav", "t14": "tahajjud-20261114.wav",
    # no opening in these (negatives only): Bayans, and a Zikr recorded from after its 1st Latifa
    "b10": "daily-20261110-bayan.wav", "bayan-1": "bayan-1.wav", "bayan-2": "bayan-2.wav", "zikr-2": "zikr-2.wav",
    "zl1": "zikr-from-latifa1.wav",
}
SESSIONS = ["d10", "d11", "d12", "d13", "d14", "t9", "t10", "t11", "t12", "t13", "t14"]
WITH_OPENING = ["d10", "d11", "d12", "d13", "d14", "t10", "t12", "t13"]
NEGATIVES = ["b10", "bayan-1", "bayan-2", "zikr-2", "zl1"]
ALL_KEYS = SESSIONS + NEGATIVES
REC_DIRS = [REC_DIR, LIVE_RELAY / "tests" / "recordings",
            REC_DIR.parent / "DarulIrfan-iOS-liverelay" / "Tools" / "LiveRelay" / "tests" / "recordings"]
MIDDLE = ["istighfar", "shahadah", "taawwudh", "basmalah"]
# A second grading only (--truth refined; the given truth stays the reference): the opening
# recitations' starts read from Whisper large-v3-turbo's word timestamps on overlapping 5 s
# windows (15 Nov, scratchpad words.py; good to about +-0.5 s), where they differ from the
# truth file by a second or more. d10: the Istighfar IS recited ("استغفالله ربي من ... توبه",
# 23.8-26.6 s; the truth says it was not) and the Shahadah's "أشاد" comes at 27.5; d12/d13: the
# truth's times were read from 5 s windows (low/medium confidence) and sit 1-3 s early; t10:
# the Shahadah's "أشهد" at 41.4 and the Basmalah's "بسم" at 51.4; t12: the Ta'awwudh's "أعوذ" at 3068.0.
REFINED = {
    "d10": {"istighfar": 23.8, "shahadah": 27.5},
    "d12": {"istighfar": 1637.0, "shahadah": 1641.0, "taawwudh": 1646.4},
    "d13": {"istighfar": 2329.0, "shahadah": 2332.7, "taawwudh": 2337.1, "basmalah": 2339.4},
    "t10": {"shahadah": 41.4, "basmalah": 51.4},
    "t12": {"taawwudh": 3068.0},
}
TRUTH_MODE = {"mode": "given"}


def tahajjud(key: str) -> bool:
    return key.startswith("t")


def wav_path(key: str) -> Path:
    for folder in REC_DIRS:
        path = folder / RECORDINGS[key]
        if path.exists():
            return path
    raise FileNotFoundError(RECORDINGS[key])


_WAVS: dict = {}
_LEVELS: dict = {}


def load_wav(key: str) -> np.ndarray:
    if key not in _WAVS:
        with wave.open(str(wav_path(key)), "rb") as wf:
            assert wf.getframerate() == RATE and wf.getnchannels() == 1 and wf.getsampwidth() == 2
            _WAVS[key] = np.frombuffer(wf.readframes(wf.getnframes()), dtype=np.int16)
    return _WAVS[key]


def frame_levels(x: np.ndarray) -> np.ndarray:
    """stages.level_db of every 100 ms frame (vectorised; the same float32 sums)."""
    n = len(x) // FRAME
    frames = x[:n * FRAME].reshape(n, FRAME).astype(np.float32)
    return (20 * np.log10(np.sqrt(np.mean(frames ** 2, axis=1)) + 1)).astype(np.float64)


def load_truth(key: str) -> dict | None:
    path = GT_DIR / f"{key}.json"
    return json.load(open(path, encoding="utf-8")) if path.exists() else None


def truth_opening(key: str, refined: bool | None = None) -> list[tuple[float, str]]:
    """(t, stage) of the truth's opening recitations and the 1st Latifa's first call, in time
    order; with `refined` (default: --truth), REFINED's word-timed starts instead."""
    raw = load_truth(key)
    if raw is None:
        return []
    out = []
    for call in raw["calls"]:
        stage = call["stage"].split(" ")[0]
        if stage in stages.OPENING or stage == "latifa-1":
            if stage == "latifa-1" and any(s == "latifa-1" for _, s in out):
                continue
            out.append((float(call["t"]), stage))
    if refined if refined is not None else TRUTH_MODE["mode"] == "refined":
        fix = REFINED.get(key, {})
        out = [(fix.get(s, t), s) for t, s in out if True]
        out += [(t, s) for s, t in fix.items() if s not in {x for _, x in out}]
    return sorted(out)


def truth_calls(key: str) -> list[tuple[float, str]]:
    raw = load_truth(key)
    if raw is None:
        return []
    out = []
    for call in raw["calls"]:
        stage = call["stage"].split(" ")[0]
        if stage in stages.ORDER or stage in stages.OPENING or stage == "raabta":
            out.append((float(call["t"]), stage))
    return sorted(out)


# MARK: - The readings cache

def phrase_key(phrase_id: str, language: str) -> str:
    """A phrase's cache key: its text and prompt, so a changed text never meets an old reading."""
    return hashlib.sha1(f"{language}|{opening.TEXTS[phrase_id]}".encode("utf-8")).hexdigest()[:10]


def clip_key(clip: np.ndarray) -> bytes:
    return hashlib.blake2b(np.ascontiguousarray(clip).tobytes(), digest_size=16).digest()


class ScoreCache:
    """Closed-set scores by (the clip's bytes, the phrase's text and prompt), one
    file per recording (follower-data/cache/opening-<model>-<key>.pkl), merged
    on save under a lock file so several processes can share it."""

    def __init__(self, key: str, model: str = "small") -> None:
        self.path = CACHE_DIR / f"opening-{model}-{key}.pkl"
        self.data: dict = self._load(self.path)
        self.new: dict = {}

    @staticmethod
    def _load(path: Path) -> dict:
        try:
            with open(path, "rb") as f:
                return pickle.load(f)
        except (FileNotFoundError, EOFError, pickle.UnpicklingError):
            return {}

    def get(self, ck: bytes, pk: str):
        return self.data.get((ck, pk))

    def put(self, ck: bytes, pk: str, value: float) -> None:
        self.data[(ck, pk)] = value
        self.new[(ck, pk)] = value

    def save(self) -> None:
        if not self.new:
            return
        CACHE_DIR.mkdir(parents=True, exist_ok=True)
        lock = self.path.with_suffix(".lock")
        for _ in range(900):
            try:
                os.close(os.open(lock, os.O_CREAT | os.O_EXCL | os.O_WRONLY))
                break
            except FileExistsError:
                try:
                    if time.time() - lock.stat().st_mtime > 120:
                        lock.unlink()
                except FileNotFoundError:
                    pass
                time.sleep(0.2)
        try:
            data = self._load(self.path)
            data.update(self.new)
            tmp = self.path.with_suffix(f".tmp{os.getpid()}")
            with open(tmp, "wb") as f:
                pickle.dump(data, f, protocol=pickle.HIGHEST_PROTOCOL)
            os.replace(tmp, self.path)
            self.data = data
            self.new = {}
        finally:
            try:
                lock.unlink()
            except FileNotFoundError:
                pass


class CachedScorer:
    """The detector's scorer through the cache: only readings never made are
    computed (by a PhraseScorer, loaded on the first miss)."""

    _shared: dict = {}

    def __init__(self, cache: ScoreCache, scorer=None, threads: int = 2) -> None:
        self.cache = cache
        self.scorer = scorer
        self.threads = threads
        self.hits = self.misses = 0
        self.compute_seconds = 0.0
        self.since_save = 0

    def __call__(self, clip: np.ndarray, phrase_ids, language: str = "ar") -> dict[str, float]:
        ck = clip_key(clip)
        out, missing = {}, []
        for p in phrase_ids:
            value = self.cache.get(ck, phrase_key(p, language))
            if value is None:
                missing.append(p)
            else:
                out[p] = value
        self.hits += len(out)
        if missing:
            if self.scorer is None:
                if self.threads not in CachedScorer._shared:
                    CachedScorer._shared[self.threads] = opening.PhraseScorer(threads=self.threads)
                self.scorer = CachedScorer._shared[self.threads]
            began = time.perf_counter()
            got = self.scorer(clip, missing, language)
            self.compute_seconds += time.perf_counter() - began
            for p, value in got.items():
                self.cache.put(ck, phrase_key(p, language), float(value))
                out[p] = float(value)
            self.misses += len(missing)
            self.since_save += 1
            if self.since_save >= 500:
                self.cache.save()
                self.since_save = 0
        return out


# MARK: - The server's reading times

def calibrate(threads: int = 4, repeats: int = 5) -> dict:
    """Times readings of every shape the detector makes on this laptop (wall
    and CPU), fits laptop_seconds = a + b*L + T*(c + d*L) + (groups-1)*e for a
    clip of L s and phrases of T tokens in all, and times the relay's 17-phrase call check on
    the same clips: the server's reading = this laptop's x (3.2 / that check)."""
    import ctranslate2  # noqa: F401 - the scorer's
    scorer = opening.PhraseScorer(threads=threads)
    scorer.load()
    x = load_wav("d14")
    starts = [3051.1, 3058.6, 3062.0, 3066.9, 3298.3, 1900.0, 2100.0]
    rows = []
    shapes = [(L, groups) for L in (1.5, 2.0, 2.5, 3.0, 4.0, 5.0, 6.0, 8.0, 9.0)
              for groups in ([("ar", ["tasbih"])], [("ar", ["tasbih", "tasbih-b"])],
                             [("ar", ["tasbih", "tasbih-b", "istighfar", "shahadah", "shahadah-b"])],
                             [("ar", ["taawwudh", "basmalah"]), ("ur", ["latifa-1", "latifa-1q"])],
                             [("ar", ["istighfar", "shahadah", "shahadah-b", "taawwudh"])])]
    for L, groups in shapes:
        for r in range(repeats):
            s = starts[r % len(starts)] + 0.1 * r
            clip = x[int(round(s * 10)) * FRAME:int(round((s + L) * 10)) * FRAME].copy()
            clip[0] ^= 1  # a fresh clip each time (no reuse of the last encoding)
            w0, c0 = time.perf_counter(), time.process_time()
            for language, ids in groups:
                scorer(clip, ids, language)
            rows.append((L, sum(len(scorer._phrase(p)) for _, ids in groups for p in ids), len(groups),
                         time.perf_counter() - w0, time.process_time() - c0))
    tokens = {p: len(scorer._phrase(p)) for p in opening.TEXTS}
    A = np.array([[1, L, T, T * L, g - 1] for L, T, g, _, _ in rows], float)
    wall = np.linalg.lstsq(A, np.array([r[3] for r in rows]), rcond=None)[0]
    cpu = np.linalg.lstsq(A, np.array([r[4] for r in rows]), rcond=None)[0]
    calls = [ph for ph, _ in stages.PHRASES]
    checks = []
    for t in (3298.3, 3787.1, 3932.1, 4653.2, 4589.7) * 2:
        clip = x[int(round((t - 0.3) * 10)) * FRAME:int(round((t + 5.0) * 10)) * FRAME].copy()
        clip[0] ^= 1
        w0 = time.perf_counter()
        scorer(clip, calls, "ur")
        checks.append(time.perf_counter() - w0)
    laptop_call = float(np.median(checks))
    out = dict(threads=threads, wall=[round(float(v), 5) for v in wall], cpu=[round(float(v), 5) for v in cpu],
               model="seconds = a + b*L + T*(c + d*L) + (groups-1)*e, T = the phrases' tokens", tokens=tokens,
               laptop_call_check=round(laptop_call, 3),
               server_call_check=SERVER_CALL_SECONDS, factor=round(SERVER_CALL_SECONDS / laptop_call, 3),
               n=len(rows), made=time.strftime("%Y-%m-%d %H:%M:%S"))
    RESULTS_DIR.mkdir(parents=True, exist_ok=True)
    COST_PATH.write_text(json.dumps(out, indent=1))
    return out


def load_cost() -> dict:
    if not COST_PATH.exists():
        return calibrate()
    return json.loads(COST_PATH.read_text())


def reading_seconds(cost: dict, job, which: str = "wall", server: bool = True) -> float:
    a, b, c, d, e = cost[which]
    L = len(job.clip) / RATE
    T = sum(cost["tokens"].get(p, 15) for _, ids in job.groups for p in ids)
    g = sum(1 for _, ids in job.groups if ids)
    seconds = max(0.02, a + b * L + T * (c + d * L) + max(0, g - 1) * max(0.0, e))
    return seconds * (cost["factor"] if server else 1.0)


class SimRunner:
    """Readings one at a time with the server's timing: each is made at once
    (through the cache) but finishes its server time after it began; the
    detector sees it at the first frame after that."""

    def __init__(self, scorer, cost: dict, factor: float = 1.0) -> None:
        self.scorer = scorer
        self.cost = cost
        self.factor = factor     # >1: a slower server than the calibration
        self.pending: list = []
        self.now = 0.0
        self.busy_seconds = 0.0
        self.cpu_seconds = 0.0   # the server's CPU seconds (the laptop's x the factor)
        self.log: list = []      # (kind, clip end, server seconds, server CPU seconds) per reading

    def idle(self) -> bool:
        return not self.pending

    def submit(self, job, now: float) -> None:
        job.run(self.scorer)
        seconds = reading_seconds(self.cost, job) * self.factor
        cpu = reading_seconds(self.cost, job, "cpu") * self.factor
        job.finished = now + seconds
        self.busy_seconds += seconds
        self.cpu_seconds += cpu
        self.log.append((job.kind, round(job.end, 1), round(seconds, 3), round(cpu, 3)))
        self.pending.append(job)

    def poll(self, now: float) -> list:
        self.now = now
        done = [job for job in self.pending if job.finished <= now + 1e-9]
        self.pending = [job for job in self.pending if job.finished > now + 1e-9]
        return done


class CountingRunner(opening.InlineRunner):
    """Inline, also counting the server time and CPU the readings would take."""

    def __init__(self, scorer, cost: dict) -> None:
        super().__init__(scorer)
        self.cost = cost
        self.busy_seconds = 0.0
        self.cpu_seconds = 0.0
        self.log: list = []

    def submit(self, job, now: float) -> None:
        super().submit(job, now)   # runs it (the second stage, if any, is known only after)
        seconds, cpu = reading_seconds(self.cost, job), reading_seconds(self.cost, job, "cpu")
        self.busy_seconds += seconds
        self.cpu_seconds += cpu
        self.log.append((job.kind, round(job.end, 1), round(seconds, 3), round(cpu, 3)))


# MARK: - Replays

def dropouts(duration: float, seed: int, key: str, rate: float = 0.5) -> list[tuple[float, float]]:
    """1-5 s of zeros, `rate` per minute, seeded per recording (the bench's kind of dropout)."""
    rng = np.random.default_rng(int(hashlib.sha1(f"{key}-{seed}".encode()).hexdigest()[:8], 16))
    out, t = [], 0.0
    while True:
        t += rng.exponential(60.0 / rate)
        if t >= duration:
            break
        length = float(rng.uniform(1.0, 5.0))
        out.append((round(t, 1), round(min(duration, t + length), 1)))
        t += length
    return out


def replay(key: str, params: dict, mode: str = "inline", *, start: float = 0.0, end: float | None = None,
           zero: list | None = None, rearm: float | None = None, hold_at: float | None = None,
           cost: dict | None = None, threads: int = 2) -> dict:
    """One recording through a fresh detector. `zero`: spans made digital
    zero (dropouts; sound not heard before a join). `rearm`: reset this long
    after each 1st Latifa (the worst case: never stood down). `hold_at`: the
    picker stands it down from then (the Zikr known from elsewhere)."""
    x = load_wav(key)
    if zero:
        x = x.copy()
        for a, b in zero:
            x[int(a * RATE):int(b * RATE)] = 0
        levels = frame_levels(x)
    else:
        if key not in _LEVELS:
            _LEVELS[key] = frame_levels(x)
        levels = _LEVELS[key]
    cache = ScoreCache(key)
    scorer = CachedScorer(cache, threads=threads)
    cost = cost or load_cost()
    runner = SimRunner(scorer, cost) if mode == "server" else CountingRunner(scorer, cost)
    det = opening.OpeningDetector(params, scorer, runner=runner)
    events, lines = [], []
    det.log = lambda text: lines.append(text)
    first = int(round(start * 10))
    last = len(levels) if end is None else min(len(levels), int(round(end * 10)))
    done_at = None
    active_frames = 0
    began = time.perf_counter()
    for i in range(first, last):
        t = round(i / 10, 1)
        if hold_at is not None and t >= hold_at and not det.held:
            det.hold(True)
        got = det.feed(t, x[i * FRAME:(i + 1) * FRAME], float(levels[i]))
        active_frames += det.active()
        for event in got:
            events.append(event)
            if event["stage"] == "latifa-1":
                done_at = t
        if rearm is not None and done_at is not None and t >= done_at + rearm:
            det.reset()
            done_at = None
    cache.save()
    return dict(key=key, mode=mode, events=events, log=lines[-400:], readings=det.readings,
                phrases=det.reading_phrases, server_busy=round(runner.busy_seconds, 2),
                server_cpu=round(runner.cpu_seconds, 2), reading_log=runner.log, active_seconds=active_frames / 10,
                misses=scorer.misses, laptop_compute=round(scorer.compute_seconds, 1),
                replay_seconds=round(time.perf_counter() - began, 1), start=start, end=last / 10)


# MARK: - Grading

def grade(key: str, result: dict, *, join_at: float | None = None) -> dict:
    """Per opening stage: decided (at), latency, during (decided before the next
    recitation's truth start), during+ack; misses; out of order; false openings."""
    truth = truth_opening(key)
    events = result["events"]
    rows = []
    order = [s for _, s in truth]
    span = (truth[0][0] - 5.0, truth[-1][0] + 30.0) if truth else None
    first_at = {}
    for ev in events:
        first_at.setdefault(ev["stage"], ev)
    for i, (t, stage) in enumerate(truth):
        nxt = truth[i + 1][0] if i + 1 < len(truth) else None
        ev = first_at.get(stage)
        heard = join_at is None or t >= join_at - 0.05 or stage == "latifa-1"
        row = dict(stage=stage, truth=t, next=nxt, at=None, t_est=None, latency=None, during=None, during_ack=None,
                   heard=heard)
        if ev is not None:
            row.update(at=ev["at"], t_est=ev["t"], latency=round(ev["at"] - t, 2), conf=ev["conf"], why=ev["why"])
            if stage == "latifa-1":
                row["during"] = ev["at"] - t <= 8.0
                row["during_ack"] = ev["at"] + ACK - t <= 8.0
            elif nxt is not None:
                row["during"] = t - 1.0 <= ev["at"] < nxt
                row["during_ack"] = t - 1.0 <= ev["at"] + ACK < nxt
        rows.append(row)
    seq = [ev["stage"] for ev in events]
    idx = [opening.STATES.index(s) for s in seq if s in opening.STATES]
    out_of_order = sum(1 for a, b in zip(idx, idx[1:]) if b <= a)
    false = []
    for ev in events:
        inside = span is not None and span[0] <= ev["at"] <= span[1]
        if not inside or ev["stage"] not in order:
            false.append(ev)
        elif ev["stage"] != "latifa-1":
            # shown well before its own recitation began, while another was being recited
            t = dict((s, tt) for tt, s in truth)[ev["stage"]]
            if ev["at"] < t - 1.0:
                false.append(dict(ev, early=True))
    return dict(key=key, rows=rows, out_of_order=out_of_order, false=false, n_events=len(events))


def table(grades: list, title: str) -> list[str]:
    lines = [f"### {title}", "",
             "| session | tasbih | istighfar | shahadah | taawwudh | basmalah | 1st Latifa | middle shown while recited (+1 s) | out of order | false |",
             "|---|---|---|---|---|---|---|---|---|---|"]
    for g in grades:
        cells = []
        by = {r["stage"]: r for r in g["rows"]}
        mid_n = mid_ok = mid_ack = 0
        for stage in ["tasbih"] + MIDDLE + ["latifa-1"]:
            r = by.get(stage)
            if r is None:
                cells.append("n/a")
                continue
            if not r["heard"]:
                cells.append("not heard")
                continue
            if r["at"] is None:
                cells.append("MISS")
            else:
                mark = ""
                if stage in MIDDLE:
                    mark = "" if r["during"] else " (after)"
                elif stage == "latifa-1":
                    mark = "" if r["during"] else " (>8 s)"
                cells.append(f"{r['latency']:+.1f}{mark}")
            if stage in MIDDLE:
                mid_n += 1
                mid_ok += bool(r["during"])
                mid_ack += bool(r["during_ack"])
        false = len(g["false"])
        lines.append(f"| {g['key']} | " + " | ".join(cells) + f" | {mid_ok}/{mid_n} ({mid_ack}/{mid_n}) | {g['out_of_order']} | {false} |")
    return lines


def summary(grades: list) -> dict:
    out = dict(tasbih=[], middle_n=0, middle_during=0, middle_during_ack=0, middle_missed=0, latifa=[],
               out_of_order=0, false=0, sessions=len(grades))
    for g in grades:
        out["out_of_order"] += g["out_of_order"]
        out["false"] += len(g["false"])
        for r in g["rows"]:
            if not r["heard"]:
                continue
            if r["stage"] == "tasbih":
                out["tasbih"].append(r["latency"])
            elif r["stage"] in MIDDLE:
                out["middle_n"] += 1
                out["middle_during"] += bool(r["during"])
                out["middle_during_ack"] += bool(r["during_ack"])
                out["middle_missed"] += r["at"] is None
            elif r["stage"] == "latifa-1":
                out["latifa"].append(r["latency"])
    return out


# The pre-Zikr Bayans (segment timelines of follower/research/common.py) and the Bayan-only recordings.
BAYAN_SPANS = {"d11": (3216.8, 3474.0), "d13": (1199.2, 1773.0), "d14": (1808.5, 2293.0)}


def load_over(result: dict, span: tuple | None) -> dict:
    """The detector's reading load over a span: server seconds busy and CPU seconds per
    second of sound (CPU seconds / second = cores), by reading kind."""
    a, b = span if span else (result["start"], result["end"])
    rows = [r for r in result["reading_log"] if a <= r[1] <= b]
    out = dict(span=[a, b], seconds=round(b - a, 1), readings=len(rows),
               server_busy_share=round(sum(r[2] for r in rows) / max(1e-9, b - a), 3),
               server_cores=round(sum(r[3] for r in rows) / max(1e-9, b - a), 3), by_kind={})
    for kind in sorted({r[0] for r in rows}):
        k = [r for r in rows if r[0] == kind]
        out["by_kind"][kind] = dict(n=len(k), server_s=round(sum(r[2] for r in k), 1), cpu_s=round(sum(r[3] for r in k), 1))
    return out


def live_check(key: str, params: dict, speed: float = 1.0, threads: int = 4) -> dict:
    """The live path end to end on one opening: a real worker thread and the real
    model (no cache), the sound fed at `speed` x real time in 100 ms frames.
    Returns the events and each reading's wall seconds on this laptop."""
    truth = truth_opening(key)
    t0, t1 = truth[0][0], truth[-1][0]
    x = load_wav(key)
    levels = frame_levels(x)
    scorer = opening.PhraseScorer(threads=threads)
    scorer.load()
    walls = []

    def timed(clip, ids, language):
        began = time.perf_counter()
        out = scorer(clip, ids, language)
        walls.append(time.perf_counter() - began)
        return out

    det = opening.OpeningDetector(params, timed, inline=False)
    events = []
    first, last = int(round((t0 - 15.0) * 10)), int(round((t1 + 20.0) * 10))
    began = time.perf_counter()
    for i in range(first, last):
        due = began + (i - first) * 0.1 / speed
        pause = due - time.perf_counter()
        if pause > 0:
            time.sleep(pause)
        events += det.feed(round(i / 10, 1), x[i * FRAME:(i + 1) * FRAME], float(levels[i]))
    return dict(key=key, events=events, readings=det.readings, wall_median=round(float(np.median(walls)), 3) if walls else None,
                wall_max=round(float(max(walls)), 3) if walls else None, speed=speed, threads=threads)


def selftest(params_path: str | None = None) -> bool:
    """The detector's API on d14's opening: inline events; the same through the
    worker thread (cached readings, fed 4x real time); reset() and hold()."""
    ok = True
    key = "d14"
    params = params_for(key, params_path)
    truth = truth_opening(key)
    t0, t1 = truth[0][0], truth[-1][0]
    x = load_wav(key)
    levels = frame_levels(x)
    cache = ScoreCache(key)
    scorer = CachedScorer(cache)
    first, last = int(round((t0 - 15.0) * 10)), int(round((t1 + 20.0) * 10))

    def run(det, speed=None):
        got = []
        began = time.perf_counter()
        for i in range(first, last):
            if speed:
                pause = began + (i - first) * 0.1 / speed - time.perf_counter()
                if pause > 0:
                    time.sleep(pause)
            got += det.feed(round(i / 10, 1), x[i * FRAME:(i + 1) * FRAME], float(levels[i]))
        return got

    inline = run(opening.OpeningDetector(params, scorer, inline=True))
    threaded_det = opening.OpeningDetector(params, scorer, inline=False)
    threaded = run(threaded_det, speed=4.0)
    a = [e["stage"] for e in inline]
    b = [e["stage"] for e in threaded]
    print("inline  :", [(e["stage"], e["at"]) for e in inline])
    print("threaded:", [(e["stage"], e["at"]) for e in threaded])
    if a != b:
        print("FAIL: the worker thread gave other stages"); ok = False
    late = max((tb["at"] - ta["at"] for ta, tb in zip(inline, threaded)), default=0.0)
    print(f"threaded later than inline by at most {late:.1f} s (4x real time, cached readings)")
    queued = threaded_det.pop_events()
    if [e["stage"] for e in queued] != b:
        print("FAIL: pop_events() does not hold what feed() returned"); ok = False
    det = opening.OpeningDetector(params, scorer, inline=True)
    det.hold(True)
    if run(det):
        print("FAIL: a held detector gave events"); ok = False
    det.hold(False)
    det.reset()
    if [e["stage"] for e in run(det)] != a:
        print("FAIL: after hold(False) and reset() the events differ"); ok = False
    cache.save()
    print("SELFTEST", "OK" if ok else "FAILED")
    return ok


def params_for(key: str, path: str | None) -> dict:
    if path:
        return opening.load_params(path)
    loso = PARAMS_DIR / f"opening-loso-{key}.json"
    if loso.exists():
        return opening.load_params(loso)
    return opening.load_params(PARAMS_DIR / "opening-all.json")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--keys", default=",".join(ALL_KEYS))
    ap.add_argument("--modes", default="inline,server")
    ap.add_argument("--variants", default="plain,dropouts,join,worst")
    ap.add_argument("--params", default=None, help="one parameter file for every recording (default: LOSO files)")
    ap.add_argument("--calibrate", action="store_true")
    ap.add_argument("--live-check", default="", help="keys: the real worker thread and model, in real time")
    ap.add_argument("--selftest", action="store_true", help="the API on d14: inline = worker thread; hold; reset")
    ap.add_argument("--speed", type=float, default=1.0, help="--live-check: times real time")
    ap.add_argument("--threads", type=int, default=2)
    ap.add_argument("--truth", default="given", choices=("given", "refined"),
                    help="grade on the truth files (given) or with REFINED's word-timed starts")
    ap.add_argument("--out", default=None)
    args = ap.parse_args()
    TRUTH_MODE["mode"] = args.truth
    if args.out is None:
        args.out = str(RESULTS_DIR / f"opening_eval_v3{'' if args.truth == 'given' else '_refined'}.json")
    if args.calibrate:
        print(json.dumps(calibrate(), indent=1))
        return
    if args.selftest:
        raise SystemExit(0 if selftest(args.params) else 1)
    if args.live_check:
        for key in args.live_check.split(","):
            out = live_check(key, params_for(key, args.params), speed=args.speed)
            print(json.dumps(out, indent=1, ensure_ascii=False))
        return
    run(args)


def run(args) -> dict:
    keys = [k for k in args.keys.split(",") if k]
    modes = [m for m in args.modes.split(",") if m]
    variants = [v for v in args.variants.split(",") if v]
    cost = load_cost()
    report: dict = dict(cost=cost, made=time.strftime("%Y-%m-%d %H:%M:%S"), params=args.params or "loso", runs={})
    lines: list[str] = []
    for mode in modes:
        for variant in variants:
            grades, results = [], []
            for key in keys:
                params = params_for(key, args.params)
                truth = truth_opening(key)
                if variant == "plain":
                    jobs = [(key, {})]
                elif variant == "dropouts":
                    x = load_wav(key)
                    jobs = [(key, dict(zero=dropouts(len(x) / RATE, 1, key)))]
                elif variant == "join":
                    if not any(s == "tasbih" for _, s in truth):
                        continue
                    t0, t1 = truth[0][0], truth[-1][0]
                    # the relay hears nothing (digital zero) until d s into the opening
                    jobs = [(f"{key}@+{d:g}", dict(start=t0 - 15.0, end=t1 + 30.0, zero=[(t0 - 15.0, t0 + d)],
                                                   join_at=t0 + d)) for d in (3.0, 8.0, 15.0)]
                elif variant == "tasbih-dropout":
                    # the bench's d13 case: 1.75 s of the sound lost 2.9 s into the Tasbih (and 0.5 s into it)
                    if not any(s == "tasbih" for _, s in truth):
                        continue
                    t0, t1 = truth[0][0], truth[-1][0]
                    jobs = [(f"{key}@{d:g}", dict(start=t0 - 15.0, end=t1 + 30.0, zero=[(t0 + d, t0 + d + 1.75)]))
                            for d in (0.5, 2.9)]
                elif variant == "worst":
                    jobs = [(key, dict(rearm=60.0))]
                else:
                    raise SystemExit(f"unknown variant {variant}")
                for name, extra in jobs:
                    join_at = extra.pop("join_at", None)
                    res = replay(key, params, mode, cost=cost, threads=args.threads, **extra)
                    g = grade(key, res, join_at=join_at)
                    g["key"] = name
                    if extra.get("zero") and variant == "dropouts":
                        g["dropouts_in_opening"] = [z for z in extra["zero"] if truth and truth[0][0] - 2 <= z[0] <= truth[-1][0] + 5]
                    grades.append(g)
                    results.append(dict(name=name, **{k: v for k, v in res.items() if k != "log"}, grade=g))
                    print(f"[{mode}/{variant}] {name}: {len(res['events'])} events, {res['readings']} readings, "
                          f"server busy {res['server_busy']:.0f} s, misses {res['misses']}, {res['replay_seconds']:.0f} s",
                          flush=True)
            if not grades:
                continue
            s = summary([g for g in grades if any(r["stage"] == "tasbih" for r in g["rows"]) or variant != "join"])
            report["runs"][f"{mode}/{variant}"] = dict(summary=s, results=results)
            lines += table([g for g in grades if g["rows"]], f"{mode} / {variant}") + [""]
            if variant == "plain":
                loads = {}
                for r in results:
                    if r["key"] in BAYAN_SPANS:
                        loads[r["key"]] = load_over(r, BAYAN_SPANS[r["key"]])
                    elif r["key"] in ("b10", "bayan-1", "bayan-2", "zikr-2"):
                        loads[r["key"]] = load_over(r, None)
                report["runs"][f"{mode}/{variant}"]["bayan_load"] = loads
                if loads:
                    lines.append("Reading load over the Bayans before a Zikr (server cores = server CPU s per s): " +
                                 ", ".join(f"{k} {v['server_cores']:.2f} cores ({v['readings']} readings in {v['seconds']:.0f} s)"
                                           for k, v in loads.items()))
            negatives = [g for g in grades if not g["rows"]]
            if negatives:
                lines.append("Recordings with no opening: " + ", ".join(f"{g['key']} {len(g['false'])} false" for g in negatives))
            lines.append(f"Summary: tasbih latencies {s['tasbih']}; middle shown while recited {s['middle_during']}/{s['middle_n']} "
                         f"(+1 s: {s['middle_during_ack']}/{s['middle_n']}), missed {s['middle_missed']}; 1st Latifa {s['latifa']}; "
                         f"out of order {s['out_of_order']}; false {s['false']}")
            lines.append("")
    Path(args.out).parent.mkdir(parents=True, exist_ok=True)
    Path(args.out).write_text(json.dumps(report, indent=1, default=float))
    Path(args.out).with_suffix(".txt").write_text("\n".join(lines), encoding="utf-8")
    print("\n".join(lines))
    return report


if __name__ == "__main__":
    main()
