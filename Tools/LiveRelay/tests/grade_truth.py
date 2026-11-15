"""Replays the recorded Zikrs through an audio picker and grades what it gave
against the hand-labelled ground truth (relay-recordings/ground-truth/<key>.json).

    python tests/grade_truth.py --relay relay                      # all 10, inline
    python tests/grade_truth.py --relay relay --shift-ms -40       # ...the call clips taken 40 ms earlier
    python tests/grade_truth.py --relay relay --mode threaded --speed 8 --keys d13,t12
    python tests/grade_truth.py --relay <old picker folder> --tag old

Two ways to run, because the live relay is not the inline replay (the
13 November audit: replays read every call at once, live readings queued,
were dropped and skipped, and two of them raced):
  inline    every reading runs on the feeding thread, at once;
  threaded  the picker's own worker thread, the sound fed in real time at
            --speed times 1x, every reading taking its measured time (times
            --slow, for a slower server) divided by the same speed, and the
            platform taking --ack seconds to show a stage the picker gave.

Readings are cached by the clip's bytes (--cache), so a second run - the
other mode, or a tuning run - costs no model time, and the threaded mode
waits exactly as long as the reading took when it was made.

--shift-ms N takes every call clip N ms later in the recording (earlier when
negative): a call's scores move by about 0.3 with 20-90 ms of alignment (14
November), so a change is accepted only when it holds at several shifts
(0, -40, -20, +30, +60, +100), not at the one the recording happens to give.

Each stage the picker gives goes through the relay's own order check
(relay_agent._picked: never behind the stage last given or shown, the
picker's "raabta" checked as the return and shown as "latifa-1"), as live;
a stage the relay drops is listed as "dropped by the relay" and is not
given. A picker without platform_id (before the 13 November rebuild) ran
under a relay with no such check, so none is applied to it.

Grading, per stage of the truth: truth_t, picker_t, delta and a verdict -
ok (within 15 s either way), late, early, missed; and for any other stage the
picker gave: wrong (another stage's call was being made), spurious (no such
call in the recording) or backward (behind the stage it had already given).
The return to the 1st Latifa after the 7th is graded as "raabta", whatever
the picker calls it (it posts "latifa-1")."""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import pickle
import sys
import threading
import time
import wave
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
RECORDINGS_DIR = HERE.parents[3] / "relay-recordings"
RECORDINGS = {
    "d10": "daily-20261110-zikr.wav", "d11": "daily-20261111-full.wav", "d12": "daily-20261112-full.wav",
    "d13": "daily-20261113.wav", "t9": "tahajjud-20261109.wav", "t10": "tahajjud-20261110.wav",
    "t11": "tahajjud-20261111.wav", "t12": "tahajjud-20261112.wav",
    "d14": "daily-20261114.wav", "t13": "tahajjud-20261113.wav",
}
# 9 November's recording starts in the 4th Latifa: live, a host's typed cue
# put the platform there 189 s in (relay log 18:53:32 -> 18:56:41), so the
# replay's platform shows nothing until then, as live.
START = {"t9": "latifa-4"}
START_AT = {"t9": 189.0}
TOLERANCE = 15.0
LATIFAS = [f"latifa-{n}" for n in range(1, 8)]
MURAQABAT = ["ahadiyat", "maiyyat", "aqrabiyyat", "sair-kaaba", "rauza-athar", "masjid-nabawi"]
SEQUENCE = ["tasbih", "istighfar", "shahadah", "taawwudh", "basmalah"] + LATIFAS + ["raabta"] + MURAQABAT + ["shajra"]
TARGET = set(LATIFAS + ["raabta"] + MURAQABAT + ["shajra"])  # the acceptance target: within 15 s
PHASES = {"waiting", "bayan", "bayan-after"}
# Calls the ground truth marks as not audible in the recording: graded, but
# outside the target (12 November Tahajjud: only a host's typed cue placed it;
# 13 November Tahajjud: Ahadiyat is two low sounds with no words, and Maiyyat
# falls in 6 minutes of digital silence - both placed from the typed cues).
INAUDIBLE = {("t12", "rauza-athar"), ("t13", "ahadiyat"), ("t13", "maiyyat")}


def load_picker(relay_dir: Path, tag: str):
    sys.path.insert(0, str(relay_dir))
    spec = importlib.util.spec_from_file_location(f"audio_picker_{tag}", relay_dir / "audio_picker.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class Cache:
    """Readings by (what was read, the clip's bytes, how): the value and the
    seconds it took (wall and CPU) when it was made."""

    def __init__(self, path: Path | None) -> None:
        self.path = path
        self.data: dict = {}
        self.lock = threading.Lock()
        self.new = 0
        if path and path.exists():
            with open(path, "rb") as f:
                self.data = pickle.load(f)

    def save(self) -> None:
        if self.path and self.new:
            with self.lock:
                tmp = self.path.with_suffix(".tmp")
                with open(tmp, "wb") as f:
                    pickle.dump(self.data, f)
                tmp.replace(self.path)
            self.new = 0


def wrap_readings(picker, cache: Cache, threaded: bool, speed: float, slow: float, stats: dict,
                  computing: threading.Event | None = None) -> None:
    """Every model reading through the cache; threaded, a cached reading still
    takes its measured time (times `slow`) over `speed`. A reading not in the
    cache is made with the sound held (`computing` set: the feed waits), then
    takes its scaled time like any other - else one reading made on a busy
    machine would stall the worker for `speed` times as long in the room."""
    for name in ("transcribe", "score"):
        original = getattr(picker, name, None)
        if original is None:
            continue

        def reading(clip, *args, _name=name, _original=original, **kwargs):
            key = (_name, hashlib.sha1(np.ascontiguousarray(clip).tobytes()).hexdigest(), args, tuple(sorted(kwargs.items())))
            with cache.lock:
                hit = cache.data.get(key)
            if hit is None:
                if computing is not None:
                    computing.set()
                wall, cpu = time.perf_counter(), time.process_time()
                try:
                    value = _original(clip, *args, **kwargs)
                finally:
                    if computing is not None:
                        computing.clear()
                hit = (value, time.perf_counter() - wall, time.process_time() - cpu)
                with cache.lock:
                    cache.data[key] = hit
                    cache.new += 1
                if cache.new >= 50:
                    cache.save()
            if threaded:
                time.sleep(hit[1] * slow / speed)
            stats.setdefault(_name, []).append((hit[1], hit[2]))
            return hit[0]

        setattr(picker, name, reading)


def replay(module, key: str, mode: str, speed: float, slow: float, ack: float, cache: Cache,
           recordings: Path, quiet: bool = False, setup=None, shift_ms: int = 0) -> tuple[list, dict]:
    wf = wave.open(str(recordings / RECORDINGS[key]), "rb")
    x = np.frombuffer(wf.readframes(wf.getnframes()), dtype=np.int16)
    start_at = START_AT.get(key, 0.0)
    state = {"stage": START.get(key) if start_at <= 0 else None, "picked": None}
    guard = hasattr(module, "platform_id")  # the relay's order check came with it
    shown = getattr(module, "platform_id", lambda stage: stage)
    events: list[tuple[float, str | None, str]] = []
    acks: list[tuple[float, str]] = []
    lock = threading.Lock()
    threaded = mode == "threaded"
    holder = {}

    def on_stage(stage, why):
        picker = holder["p"]
        t = round(picker.clock, 1)
        with lock:
            if stage and guard and stage in module.ORDER:
                # relay_agent._picked: the stage last given (for 60 s), else the platform's.
                last = state["picked"] if state["picked"] and t - state["picked"][1] <= 60 else None
                behind_of = last[0] if last else state["stage"]
                if behind_of and not module.ahead(stage, behind_of):
                    events.append((t, None, f"dropped by the relay: {stage} behind {behind_of} ({why})"))
                    return False
                if stage == getattr(module, "RETURN", None) and state["stage"] == shown(stage):
                    events.append((t, None, f"the return already shown ({why})"))
                    return None
                state["picked"] = (stage, t)
            events.append((t, stage, why))
            if stage:
                if threaded and ack > 0:
                    acks.append((t + ack, shown(stage)))
                else:
                    state["stage"] = shown(stage)
        return None
        if not quiet and stage:
            print(f"  {key} {int(t // 60):02d}:{t % 60:04.1f} ({t:7.1f}) -> {stage}   ({why})", flush=True)

    picker = module.Picker(on_stage, lambda: state["stage"], inline=not threaded)
    holder["p"] = picker
    picker.tahajjud = key.startswith("t")
    if shift_ms:
        # The same call clip (CLIP_BEFORE before the burst to this moment),
        # cut from the recording `shift_ms` later.
        shift = int(shift_ms * module.RATE / 1000)

        def _check(burst):
            frames = int((picker.clock - burst["t"] + module.CLIP_BEFORE) * 10 + 0.5)
            end = int(round(picker.clock * module.RATE))
            clip = x[max(0, end - frames * module.FRAME + shift):max(0, end + shift)].copy()
            picker._queue(picker._judge, clip, burst, picker.generation, call=True)

        picker._check = _check
    if setup:
        setup(picker)
    stats: dict = {}
    computing = threading.Event()
    wrap_readings(picker, cache, threaded, speed, slow, stats, computing)
    block = 8000 if threaded else 4800
    start = time.perf_counter()
    for i in range(0, len(x), block):
        if threaded:
            held = time.perf_counter()
            while computing.is_set():
                time.sleep(0.005)
            start += time.perf_counter() - held  # the sound held while a reading was made
            due = start + (i / module.RATE) / speed
            pause = due - time.perf_counter()
            if pause > 0:
                time.sleep(pause)
            with lock:
                for due_at, stage in [a for a in acks if a[0] <= picker.clock]:
                    acks.remove((due_at, stage))
                    state["stage"] = stage
        if start_at > 0 and picker.clock >= start_at:
            with lock:
                state["stage"], start_at = START[key], 0.0  # the host's typed cue reaches the platform
        picker.feed(x[i:i + block])
    if threaded:
        time.sleep(10 / speed + 2)  # the last readings finish
    cache.save()
    stats["dropped"] = getattr(picker, "dropped", 0)
    stats["skipped"] = getattr(picker, "skipped", 0)
    stats["seconds"] = round(time.perf_counter() - start, 1)
    return events, stats


def truth(key: str, recordings: Path) -> list[tuple[str, float]]:
    calls = json.load(open(recordings / "ground-truth" / f"{key}.json", encoding="utf-8"))["calls"]
    out = []
    for call in calls:
        stage = call["stage"].split(" ")[0]
        if stage in SEQUENCE or stage in PHASES:
            out.append((stage, float(call["t"])))
    return out


def picked(events: list, start: str | None) -> list[tuple[float, str, str]]:
    """The stages the picker gave, the return to the 1st Latifa named "raabta"."""
    out = []
    furthest = SEQUENCE.index(start) if start in SEQUENCE else -1
    for t, stage, why in events:
        if not stage:
            continue
        if stage == "latifa-1" and furthest >= SEQUENCE.index("latifa-6"):
            stage = "raabta"
        if stage in SEQUENCE:
            furthest = max(furthest, SEQUENCE.index(stage))
        out.append((t, stage, why))
    return out


def grade(key: str, events: list, recordings: Path) -> dict:
    calls = truth(key, recordings)
    given = picked(events, START.get(key))
    rows = []
    used = set()
    for stage, t in calls:
        same = [(abs(p - t), i, p) for i, (p, s, _) in enumerate(given) if s == stage and i not in used]
        hit = min(same)[1:] if same else None
        if hit is None:
            rows.append(dict(stage=stage, truth_t=t, picker_t=None, delta=None, verdict="missed"))
            continue
        i, p = hit
        delta = round(p - t, 1)
        if abs(delta) > TOLERANCE and any(s != stage and t2 - 2 <= p <= t2 + TOLERANCE for s, t2 in calls):
            # Off its own time and during another stage's call: that call
            # taken for this stage (graded below as wrong), this one missed.
            rows.append(dict(stage=stage, truth_t=t, picker_t=None, delta=None, verdict="missed"))
            continue
        used.add(i)
        verdict = "ok" if abs(delta) <= TOLERANCE else ("late" if delta > 0 else "early")
        rows.append(dict(stage=stage, truth_t=t, picker_t=p, delta=delta, verdict=verdict))
    # Every other stage given: behind the last one, during another call, or no such call.
    position = SEQUENCE.index(START[key]) if START.get(key) in SEQUENCE else -1
    extra = []
    for i, (p, stage, why) in enumerate(given):
        index = SEQUENCE.index(stage) if stage in SEQUENCE else None
        if i > 0 and given[i - 1][1] == stage and i not in used:
            # The stage just given, again: the relay drops it (its cue is on its way, or on).
            extra.append(dict(stage=stage, truth_t=None, picker_t=p, delta=None, verdict="repeat", why=why[:60]))
        elif index is not None and index < position:
            extra.append(dict(stage=stage, truth_t=None, picker_t=p, delta=None, verdict="backward", why=why[:60]))
        elif i not in used and stage in PHASES:
            # A phase the truth does not list (it lists calls): shown, not counted.
            extra.append(dict(stage=stage, truth_t=None, picker_t=p, delta=None, verdict="phase", why=why[:60]))
        elif i not in used:
            during = [s for s, t in calls if s != stage and t - 2 <= p <= t + TOLERANCE]
            verdict = "wrong" if during else "spurious"
            extra.append(dict(stage=stage, truth_t=None, picker_t=p, delta=None,
                              verdict=verdict + (f" ({during[0]}'s call)" if during else ""), why=why[:60]))
        if index is not None:
            position = max(position, index)
    # A cascade: two or more stages in a row given during another stage's call.
    run = longest = 0
    for _, stage, _ in given:
        if any(e["stage"] == stage and e["verdict"].startswith("wrong") for e in extra):
            run += 1
            longest = max(longest, run)
        else:
            run = 0
    for t, stage, why in events:
        if stage is None and why.startswith("dropped by the relay"):
            extra.append(dict(stage=why.split(": ")[1].split(" ")[0], truth_t=None, picker_t=t, delta=None,
                              verdict="dropped by the relay", why=why[:60]))
    target = [r for r in rows if r["stage"] in TARGET and (key, r["stage"]) not in INAUDIBLE]
    first = [r for r in rows if r["stage"] == "latifa-1"]
    return dict(key=key, rows=rows, extra=extra, cascade=longest >= 2,
                target_ok=sum(r["verdict"] == "ok" for r in target), target_n=len(target),
                backward=sum(e["verdict"] == "backward" for e in extra),
                wrong=sum(e["verdict"].startswith("wrong") for e in extra),
                spurious=sum(e["verdict"] == "spurious" for e in extra),
                latifa1=first[0]["verdict"] if first else "n/a")


def show(result: dict) -> str:
    lines = [f"== {result['key']}: target {result['target_ok']}/{result['target_n']} within 15 s, "
             f"wrong {result['wrong']}, spurious {result['spurious']}, backward {result['backward']}, "
             f"cascade {'YES' if result['cascade'] else 'no'}, 1st Latifa {result['latifa1']}"]
    for r in result["rows"]:
        p = "-" if r["picker_t"] is None else f"{r['picker_t']:7.1f}"
        d = "" if r["delta"] is None else f"{r['delta']:+6.1f}"
        mark = "" if r["stage"] in TARGET else "  (not in target)"
        lines.append(f"   {r['stage']:<14} truth {r['truth_t']:7.1f}  picker {p:>7}  {d:>6}  {r['verdict']}{mark}")
    for e in result["extra"]:
        lines.append(f"   {e['stage']:<14} {'':>13}  picker {e['picker_t']:7.1f}          {e['verdict']}  ({e['why']})")
    return "\n".join(lines)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--relay", default=str(HERE.parent / "relay"))
    parser.add_argument("--tag", default="new")
    parser.add_argument("--keys", default=",".join(RECORDINGS))
    parser.add_argument("--mode", choices=("inline", "threaded"), default="inline")
    parser.add_argument("--speed", type=float, default=8.0)
    parser.add_argument("--slow", type=float, default=1.0)
    parser.add_argument("--ack", type=float, default=1.0)
    parser.add_argument("--recordings", default=str(RECORDINGS_DIR))
    parser.add_argument("--cache", default=None, help="folder for the readings cache")
    parser.add_argument("--out", default=None, help="write the graded results here (JSON)")
    parser.add_argument("--quiet", action="store_true")
    parser.add_argument("--shift-ms", type=int, default=0,
                        help="take every call clip this many ms later in the recording (negative: earlier)")
    parser.add_argument("--cold", action="store_true",
                        help="no host's typed cue at all (9 November: the picker alone from the 4th Latifa)")
    args = parser.parse_args()
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")  # the readings are Urdu, the console may not be
    recordings = Path(args.recordings)
    if args.cold:
        START_AT.update({key: 1e9 for key in START})
    module = load_picker(Path(args.relay), args.tag)
    results = []
    for key in args.keys.split(","):
        cache = Cache(Path(args.cache) / f"{args.tag}-{key}.pkl" if args.cache else None)
        events, stats = replay(module, key, args.mode, args.speed, args.slow, args.ack, cache, recordings, args.quiet,
                               shift_ms=args.shift_ms)
        result = grade(key, events, recordings)
        result["stats"] = {k: (v if not isinstance(v, list) else
                               dict(n=len(v), wall=round(sum(w for w, _ in v), 1), cpu=round(sum(c for _, c in v), 1),
                                    cpu_max=round(max((c for _, c in v), default=0), 2)))
                           for k, v in stats.items()}
        result["events"] = [(t, s, w) for t, s, w in events if s or w.startswith("dropped by the relay")]
        results.append(result)
        print(show(result), flush=True)
        print(f"   readings: {result['stats']}", flush=True)
    total_ok = sum(r["target_ok"] for r in results)
    total_n = sum(r["target_n"] for r in results)
    print(f"ALL ({args.tag}, {args.mode}{f', call clips {args.shift_ms:+d} ms' if args.shift_ms else ''}): target {total_ok}/{total_n} within 15 s, "
          f"wrong {sum(r['wrong'] for r in results)}, spurious {sum(r['spurious'] for r in results)}, "
          f"backward {sum(r['backward'] for r in results)}, cascades {sum(r['cascade'] for r in results)}")
    if args.out:
        json.dump(results, open(args.out, "w", encoding="utf-8"), ensure_ascii=False, indent=1)


if __name__ == "__main__":
    main()
