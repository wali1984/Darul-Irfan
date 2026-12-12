"""Tests of the follower's sequence decoder (follower/decoder.py) on scripted
event streams: a session's calls (bursts with their evidence), non-call
bursts, opening events, silences, typed cues and platform changes, fed in the
order and at the moments the picker would feed them (a burst's early evidence
3 s + 1.2 s after it began, its final evidence 5 s + 1.6 s after), with the
decoder's own DEFAULTS (no fitted params file), so the tests pin the logic.

    python follower/tests/test_decoder.py        ->  "0 failure(s)"
    python -m pytest follower/tests/test_decoder.py
"""
from __future__ import annotations

import heapq
import sys
import traceback
from pathlib import Path

FOLLOWER = Path(__file__).resolve().parent.parent
if str(FOLLOWER) not in sys.path:
    sys.path.insert(0, str(FOLLOWER))

import decoder as D  # noqa: E402
import stages as ST  # noqa: E402

EARLY_AT, FINAL_AT = 3.0 + 1.2, 5.0 + 1.6
CALLED = list(ST.CALLED)


def script(tahajjud: bool = False, opening_at: float = 100.0) -> list[tuple[float, str]]:
    """A session's calls: (time, stage), with the usual lengths."""
    first, latifa, ret, muraqaba = (132.0, 190.0, 138.0, 148.0) if tahajjud else (220.0, 210.0, 45.0, 140.0)
    t = opening_at + (31.0 if tahajjud else 24.0)
    out = [(t, "latifa-1")]
    t += first
    for n in range(2, 8):
        out.append((t, f"latifa-{n}"))
        t += latifa
    out.append((t, ST.RETURN))
    t += ret
    for stage in ST.MURAQABAT:
        out.append((t, stage))
        t += muraqaba
    out.append((t, "shajra"))
    return out


class Run:
    """A decoder fed a scripted session in time order; records what it showed."""

    def __init__(self, tahajjud: bool = False, joined_late: bool = False, known: str | None = None,
                 start: float = 0.0, refuse=None, params: dict | None = None) -> None:
        self.given: list = []
        self.refused: list = []
        self.refuse = refuse
        self.dec = D.Decoder(params, tahajjud, self._on_change)
        self.dec.start(start, known_stage=known, joined_late=joined_late)
        self.queue: list = []
        self.n = 0
        self.now = start

    def _on_change(self, stage, why):
        if self.refuse is not None and self.refuse(stage, self.dec.now):
            self.refused.append((round(self.dec.now, 1), stage))
            return False
        self.given.append((round(self.dec.now, 1), stage, why))
        return None

    def _at(self, at: float, fn) -> None:
        self.n += 1
        heapq.heappush(self.queue, (float(at), self.n, fn))

    def _evidence(self, t: float, at: float, stage: str | None, p: float, strength: float, early: bool,
                  rivals: dict | None, bid, talk: float | None = None) -> dict:
        """What evidence.py would hand over: the stages the decoder asks for, scored."""
        asked = self.dec.candidates(at)
        loglik = {s: 0.0 for s in asked}
        for s in list(loglik):
            same = stage is not None and ("latifa-1" if s == ST.RETURN else s) == ("latifa-1" if stage == ST.RETURN else stage)
            if same:
                loglik[s] = strength
            elif rivals and s in rivals:
                loglik[s] = rivals[s]
        ev = dict(kind="burst", id=bid, t=t, at=at, early=early, p_call=p, loglik=loglik, prior=0.5,
                  peak=80.0, over=30.0, voiced=1.2, dur=1.5)
        if talk is not None:
            ev["talk"] = talk   # the room's talk share (the picker's): 0 = a quiet room
        return ev

    def call(self, t: float, stage: str | None, p: float = 0.95, strength: float = 4.0, early: bool = True,
             early_p: float | None = None, early_strength: float | None = None, rivals: dict | None = None,
             talk: float | None = None) -> None:
        """A burst at t: the call of `stage` (None: not a call)."""
        bid = ("burst", round(t, 1))
        if early:
            self._at(t + EARLY_AT, lambda: self.dec.burst(self._evidence(
                t, t + EARLY_AT, stage, p if early_p is None else early_p,
                strength if early_strength is None else early_strength, True, rivals, bid, talk)))
        self._at(t + FINAL_AT, lambda: self.dec.burst(self._evidence(t, t + FINAL_AT, stage, p, strength, False, rivals,
                                                                     bid, talk)))

    def noncall(self, t: float, p: float = 0.15, like: str | None = None, strength: float = 1.0) -> None:
        self.call(t, like, p=p, strength=strength if like else 0.0)

    def opening(self, t: float, stage: str, conf: float = 0.97, delay: float = 2.0) -> None:
        self._at(t + delay, lambda: self.dec.opening(dict(kind="opening", t=t, at=t + delay, stage=stage, conf=conf,
                                                         why="test")))

    def typed(self, t: float, stage: str, posted: bool = True) -> None:
        """A host's typed cue: the relay posts it, so the platform shows it too."""
        self._at(t, lambda: self.dec.typed(t, stage))
        if posted:
            self._at(t + 0.5, lambda: self.dec.platform(t + 0.5, stage))

    def platform(self, t: float, stage: str) -> None:
        self._at(t, lambda: self.dec.platform(t, stage))

    def silence(self, t0: float, t1: float, kind: str = "zero") -> None:
        """Reported as it grows (every 5 s) and at its end, as the picker would."""
        t = t0 + 5.0
        while t < t1:
            self._at(t, (lambda a=t: self.dec.silence(t0, a, kind)))
            t += 5.0
        self._at(t1, lambda: self.dec.silence(t0, t1, kind))

    def session(self, calls: list, skip: tuple = (), opening_at: float | None = 100.0, **call_kw) -> None:
        """The opening (its recitations and the 1st Latifa as opening events) and every call but `skip`."""
        if opening_at is not None:
            for stage, offset in (("tasbih", 0.0), ("istighfar", 7.0), ("shahadah", 11.0), ("taawwudh", 16.0),
                                  ("basmalah", 19.0)):
                self.opening(opening_at + offset, stage)
        for t, stage in calls:
            if stage in skip:
                continue
            if stage == "latifa-1":
                if opening_at is not None:
                    self.opening(t, "latifa-1", conf=0.95, delay=4.0)
                continue
            self.call(t, stage, **call_kw)

    def run(self, until: float) -> "Run":
        t = self.now
        while self.queue or t < until:
            nxt = self.queue[0][0] if self.queue else until
            while t + 1.0 <= min(nxt, until):
                t += 1.0
                self.dec.tick(t)
            if not self.queue or self.queue[0][0] > until:
                break
            at, _, fn = heapq.heappop(self.queue)
            t = max(t, at)
            fn()
        self.now = until
        return self

    def stages(self) -> list[str]:
        return [s for _, s, _ in self.given]

    def shown_at(self, stage: str) -> float | None:
        return next((t for t, s, _ in self.given if s == stage), None)


def truth_at(calls: list, t: float) -> str | None:
    now = None
    for tc, stage in calls:
        if tc <= t:
            now = stage
    return now


def wrong(run: Run, calls: list) -> list:
    """Every stage given that was not the stage under way when it was shown."""
    return [(t, s) for t, s, _ in run.given if s in CALLED and truth_at(calls, t) != s]


def assert_in_order(run: Run) -> None:
    order = [CALLED.index(s) for s in run.stages() if s in CALLED]
    assert order == sorted(order) and len(order) == len(set(order)), f"out of order or repeated: {run.stages()}"


def assert_followed(run: Run, calls: list, stages: list[str], within: float = 9.0) -> None:
    for tc, stage in calls:
        if stage not in stages:
            continue
        shown = run.shown_at(stage)
        assert shown is not None, f"{stage} (called {tc}) never shown: {run.stages()}"
        assert tc < shown <= tc + within, f"{stage} called {tc}, shown {shown}"


# MARK: - the tests

def test_clean_daily():
    calls = script()
    run = Run().run(0)
    run.session(calls)
    run.run(calls[-1][0] + 120)
    assert run.stages()[:5] == ["tasbih", "istighfar", "shahadah", "taawwudh", "basmalah"], run.stages()
    assert_followed(run, calls, CALLED)
    assert not wrong(run, calls), wrong(run, calls)
    assert_in_order(run)
    assert run.dec.shown() == "shajra"
    assert ST.RETURN in run.stages() and "latifa-1" == ST.platform_id(ST.RETURN)


def test_clean_tahajjud():
    calls = script(tahajjud=True)
    run = Run(tahajjud=True)
    run.session(calls)
    run.run(calls[-1][0] + 120)
    assert_followed(run, calls, CALLED)
    assert not wrong(run, calls), wrong(run, calls)
    assert_in_order(run)


def test_daily_and_tahajjud_lengths_differ():
    daily, tahajjud = D.Decoder(None, False, None), D.Decoder(None, True, None)
    k = D.IDX["latifa-1"]
    # the Tahajjud's 1st Latifa is ~130 s, the Daily's ~220 s: at 130 s the hazard is far higher in the Tahajjud
    assert tahajjud.H[k, 130] > 3 * daily.H[k, 130], (tahajjud.H[k, 130], daily.H[k, 130])
    r = D.IDX[ST.RETURN]
    assert daily.H[r, 45] > tahajjud.H[r, 45]          # the Daily's return is ~45 s
    daily.set_tahajjud(True)
    assert abs(daily.H[k, 130] - tahajjud.H[k, 130]) < 1e-12


def test_missed_call():
    calls = script()
    run = Run()
    run.session(calls, skip=("latifa-4",))
    run.run(calls[-1][0] + 120)
    assert "latifa-4" not in run.stages(), run.stages()
    assert_followed(run, calls, [s for s in CALLED if s != "latifa-4"])
    assert not wrong(run, calls), wrong(run, calls)
    assert_in_order(run)


def test_two_missed_calls():
    calls = script()
    run = Run()
    run.session(calls, skip=("latifa-4", "latifa-5"))
    run.run(calls[-1][0] + 120)
    assert not wrong(run, calls), wrong(run, calls)
    assert_in_order(run)
    t7 = dict((s, t) for t, s in calls)["latifa-7"]
    assert run.dec.shown() == "shajra"
    # right again by the second call heard after the gap (the 7th's)
    shown_by = [s for t, s, _ in run.given if t <= t7 + 9.0]
    assert shown_by and shown_by[-1] in ("latifa-6", "latifa-7"), run.given


def test_noncall_at_the_wrong_time():
    calls = script()
    when = dict((s, t) for t, s in calls)
    run = Run()
    run.session(calls)
    run.noncall(when["latifa-3"] + 30.0, p=0.8, like="latifa-4", strength=4.0)   # sounds like the next call, 30 s in
    run.run(calls[-1][0] + 120)
    assert not wrong(run, calls), wrong(run, calls)
    assert when["latifa-4"] < run.shown_at("latifa-4") <= when["latifa-4"] + 9.0


def test_a_68_second_first_latifa():
    """t14: the room heard from the 1st Latifa on (no opening), the 2nd's call 68 s after the 1st's."""
    run = Run(tahajjud=True)
    run.opening(100.0, "latifa-1", conf=0.95, delay=6.5)      # its call heard, no opening before it
    run.call(168.0, "latifa-2", p=0.98, strength=5.0)
    run.run(400.0)
    assert run.stages()[:2] == ["latifa-1", "latifa-2"], run.given
    assert 168.0 < run.shown_at("latifa-2") <= 177.0, run.given


def test_a_372_second_latifa():
    calls = script(tahajjud=True)
    when = dict((s, t) for t, s in calls)
    shifted = [(t + (372.0 - 190.0) if t >= when["latifa-5"] else t, s) for t, s in calls]
    run = Run(tahajjud=True)
    run.session(shifted)
    run.run(shifted[-1][0] + 120)
    assert_followed(run, shifted, CALLED)
    assert not wrong(run, shifted), wrong(run, shifted)


def test_digital_silence_between_calls():
    """The Tahajjud's Muraqabat: the mic open only for each call."""
    calls = script(tahajjud=True)
    run = Run(tahajjud=True)
    run.session(calls)
    muraqaba = [t for t, s in calls if s in ST.MURAQABAT or s == "shajra"]
    for a, b in zip(muraqaba, muraqaba[1:]):
        run.silence(a + 4.0, b - 1.0, "zero")
    run.run(calls[-1][0] + 120)
    assert_followed(run, calls, CALLED)
    assert not wrong(run, calls), wrong(run, calls)


def test_capture_loss_hides_a_call():
    """330 s of lost sound inside the 4th Latifa with the 5th's call in it; the 6th's call heard."""
    calls = script()
    when = dict((s, t) for t, s in calls)
    run = Run()
    run.session(calls, skip=("latifa-5",))
    run.silence(when["latifa-4"] + 40.0, when["latifa-4"] + 370.0, "loss")
    run.run(calls[-1][0] + 120)
    assert not wrong(run, calls), wrong(run, calls)
    assert when["latifa-6"] < run.shown_at("latifa-6") <= when["latifa-6"] + 9.0, run.given
    assert_in_order(run)


def test_join_mid_session():
    calls = script()
    when = dict((s, t) for t, s in calls)
    join = when["latifa-3"] + 45.0
    run = Run(joined_late=True, start=join)
    run.session([(t, s) for t, s in calls if t > join], opening_at=None)
    run.run(calls[-1][0] + 120)
    assert not wrong(run, calls), wrong(run, calls)
    assert run.given, "nothing shown after a join"
    assert run.given[0][0] > when["latifa-4"], "shown before any call was heard"
    assert run.given[0][0] <= when["latifa-5"] + 9.0, f"not right by the second call heard: {run.given[:2]}"
    assert_in_order(run)


def test_join_ambiguous_first_call():
    calls = script()
    when = dict((s, t) for t, s in calls)
    join = when["latifa-3"] + 45.0
    run = Run(joined_late=True, start=join)
    # the first call heard reads as the 4th or the 6th alike
    run.call(when["latifa-4"], "latifa-4", rivals={"latifa-6": 4.0, ST.RETURN: 3.5})
    run.session([(t, s) for t, s in calls if t > when["latifa-4"] + 1], opening_at=None)
    run.run(calls[-1][0] + 120)
    assert not wrong(run, calls), wrong(run, calls)
    assert all(t > when["latifa-5"] for t, _, _ in run.given), f"shown on the ambiguous call alone: {run.given[:2]}"
    assert run.given and run.given[0][0] <= when["latifa-6"] + 9.0, run.given[:2]


def test_typed_cue_late():
    """The 4th's call too weak to take; a host types it 60 s later."""
    calls = script()
    when = dict((s, t) for t, s in calls)
    run = Run()
    run.session([(t, s) for t, s in calls if s != "latifa-4"])
    run.call(when["latifa-4"], "latifa-4", p=0.3, strength=0.3)
    run.typed(when["latifa-4"] + 60.0, "latifa-4")
    run.run(calls[-1][0] + 120)
    assert run.shown_at("latifa-4") is None or run.shown_at("latifa-4") > when["latifa-4"]
    assert not wrong(run, calls), wrong(run, calls)
    assert when["latifa-5"] < run.shown_at("latifa-5") <= when["latifa-5"] + 9.0, run.given
    assert_in_order(run)


def test_typed_cue_early():
    """A host's cue reaches the platform before the call's evidence: no second post of it."""
    calls = script()
    when = dict((s, t) for t, s in calls)
    run = Run()
    run.session(calls)
    run.typed(when["latifa-4"] + 3.0, "latifa-4")
    run.run(calls[-1][0] + 120)
    assert "latifa-4" not in run.stages(), run.stages()
    assert run.dec.shown() == "shajra"
    assert not wrong(run, calls), wrong(run, calls)
    assert when["latifa-5"] < run.shown_at("latifa-5") <= when["latifa-5"] + 9.0


def test_typed_cue_wrong():
    """A host types the 6th during the 3rd: the platform shows it; the decoder's belief keeps to the voice."""
    calls = script()
    when = dict((s, t) for t, s in calls)
    run = Run()
    run.session(calls)
    run.typed(when["latifa-3"] + 40.0, "latifa-6")
    run.run(when["latifa-4"] + 30.0)
    top = run.dec.belief()[0][0]
    assert top == "latifa-4", run.dec.belief()[:3]
    run.run(calls[-1][0] + 120)
    assert not any(s in ("latifa-4", "latifa-5", "latifa-6") for s in run.stages()), run.stages()
    assert when["latifa-7"] < run.shown_at("latifa-7") <= when["latifa-7"] + 9.0, run.given


def test_platform_change_by_a_host():
    calls = script()
    when = dict((s, t) for t, s in calls)
    run = Run()
    run.session([(t, s) for t, s in calls if s != "latifa-4"])
    run.call(when["latifa-4"], "latifa-4", p=0.3, strength=0.3)        # not taken from the sound
    run.platform(when["latifa-4"] + 20.0, "latifa-4")                    # a host taps it in the app
    run.run(when["latifa-4"] + 30.0)
    assert run.dec.shown() == "latifa-4"
    run.run(calls[-1][0] + 120)
    assert "latifa-4" not in run.stages()
    assert when["latifa-5"] < run.shown_at("latifa-5") <= when["latifa-5"] + 9.0


def test_refused_stage_follows_the_platform():
    """The relay refuses the 4th (the platform is ahead): asked once, not again and again."""
    calls = script()
    when = dict((s, t) for t, s in calls)
    run = Run(refuse=lambda stage, now: stage == "latifa-4")
    run.session(calls)
    run.run(when["latifa-4"] + 40.0)
    assert [s for _, s in run.refused] == ["latifa-4"], run.refused
    run.platform(when["latifa-4"] + 41.0, "latifa-4")
    run.run(calls[-1][0] + 120)
    assert run.refused.count((run.refused[0][0], "latifa-4")) == 1 and len(run.refused) == 1, run.refused
    assert when["latifa-5"] < run.shown_at("latifa-5") <= when["latifa-5"] + 9.0


def test_call_said_again():
    calls = script()
    when = dict((s, t) for t, s in calls)
    run = Run()
    run.session(calls)
    run.call(when["latifa-3"] + 40.0, "latifa-3", p=0.95, strength=4.0)     # the 3rd's call said again
    run.call(when["latifa-3"] + 2.5, "latifa-3", p=0.6, strength=3.0)       # its second half, a burst of its own
    run.run(calls[-1][0] + 120)
    assert not wrong(run, calls), wrong(run, calls)
    assert_followed(run, calls, CALLED)
    assert_in_order(run)


def test_seventh_return_ahadiyat():
    calls = script()
    run = Run()
    run.session(calls)
    run.run(calls[-1][0] + 120)
    i = run.stages().index("latifa-7")
    assert run.stages()[i:i + 3] == ["latifa-7", ST.RETURN, "ahadiyat"], run.stages()
    assert ST.platform_id(ST.RETURN) == "latifa-1"


def test_early_then_final():
    calls = script()
    when = dict((s, t) for t, s in calls)
    run = Run()
    run.session([(t, s) for t, s in calls if s not in ("latifa-3", "latifa-4")])
    run.call(when["latifa-3"], "latifa-3", p=0.99, strength=6.0)                         # clear at 3 s already
    run.call(when["latifa-4"], "latifa-4", early_p=0.4, early_strength=0.5)               # clear only at 5 s
    run.run(calls[-1][0] + 120)
    assert abs(run.shown_at("latifa-3") - (when["latifa-3"] + EARLY_AT)) < 0.6, run.given
    assert abs(run.shown_at("latifa-4") - (when["latifa-4"] + FINAL_AT)) < 0.6, run.given
    assert run.stages().count("latifa-3") == 1 and run.stages().count("latifa-4") == 1


def test_bayan_bursts_show_nothing():
    """A 25-minute Bayan before the Zikr: call-like bursts with any identity."""
    import random
    rng = random.Random(7)
    for tahajjud in (False, True):
        run = Run(tahajjud=tahajjud)
        t = 60.0
        while t < 1500.0:
            run.noncall(t, p=rng.uniform(0.5, 0.9), like=rng.choice(CALLED), strength=rng.uniform(1.0, 5.0))
            t += rng.uniform(20.0, 120.0)
        run.run(1700.0)
        assert not run.given, run.given


def test_bayans_stress():
    """Twenty harsher Bayans: a call-like burst every 15-120 s for 24 minutes, P(call)
    0.5-0.95, words naming a random stage strongly (real Bayans gave 0-7 gated bursts
    in 15-38 minutes, mostly unlike calls): still nothing shown."""
    import random
    for seed in range(10):
        for tahajjud in (False, True):
            rng = random.Random(1000 + seed)
            run = Run(tahajjud=tahajjud)
            t = 60.0
            while t < 1500.0:
                run.noncall(t, p=rng.uniform(0.5, 0.95), like=rng.choice(CALLED), strength=rng.uniform(1.0, 6.0))
                t += rng.uniform(15.0, 120.0)
            run.run(1700.0)
            assert not run.given, (seed, tahajjud, run.given)


def test_opening_events():
    run = Run()
    run.opening(100.0, "tasbih")
    run.opening(107.0, "istighfar")
    run.opening(116.0, "taawwudh")
    run.opening(118.0, "shahadah")          # after the Ta'awwudh: out of order, not shown
    run.opening(124.0, "latifa-1", conf=0.95, delay=4.0)
    run.run(200.0)
    assert run.stages() == ["tasbih", "istighfar", "taawwudh", "latifa-1"], run.stages()
    assert abs(run.shown_at("latifa-1") - 128.0) < 0.6


def test_opening_without_its_end():
    """The opening heard, no event for the 1st Latifa: never shown on time alone (15 Nov review:
    a false opening in a Bayan showed it 22 s after on time alone), nor on a burst inside the
    opening's voice (the heard opening reports its own end: t10's Shahadah held a burst read as
    "pehla latifa"); the 2nd Latifa's call then shows the 2nd Latifa."""
    run = Run()
    run.opening(100.0, "tasbih")
    run.opening(111.0, "shahadah")
    run.run(400.0)
    assert run.shown_at("latifa-1") is None, run.given
    heard = Run()
    heard.opening(100.0, "tasbih")
    heard.opening(111.0, "shahadah")
    heard.call(118.0, "latifa-1", p=0.45)
    heard.opening(119.0, "basmalah")
    heard.run(200.0)
    assert heard.shown_at("latifa-1") is None and heard.shown_at("basmalah") is not None, heard.given
    later = Run()
    later.opening(100.0, "tasbih")
    later.opening(111.0, "shahadah")
    later.call(344.0, "latifa-2")
    later.run(400.0)
    t = later.shown_at("latifa-2")
    assert t is not None and 344.0 < t <= 344.0 + 9.0 and later.shown_at("latifa-1") is None, later.given


def test_opening_not_heard_first_latifa_call():
    """The opening not heard (the relay joined at the 1st Latifa): the 1st Latifa's call enters the
    1st Latifa from "before" (a first named call: not shown on its own), and the 2nd Latifa's call
    is then shown on time (15 Nov review: the 1st Latifa's call was taken for the return's)."""
    calls = script()
    when = dict((s, t) for t, s in calls)
    run = Run()
    run.run(when["latifa-1"] - 1.0)
    run.call(when["latifa-1"], "latifa-1", talk=0.0)    # a quiet room before it (the Zikr's chant reads as no talk)
    run.call(when["latifa-2"], "latifa-2")
    run.run(when["latifa-2"] + 30.0)
    assert run.shown_at("latifa-1") is None, run.given
    # nothing anchored the session (no opening, cue or platform): the belief follows, the show waits
    assert run.dec.belief()[0][0] == "latifa-2" and run.dec.belief()[0][1] >= 0.8, run.dec.belief()
    # with the picker's "Zikr began" event (the chant after a quiet, ~10 s after the call): both shown
    run = Run()
    run.run(when["latifa-1"] - 1.0)
    run.call(when["latifa-1"], "latifa-1", talk=0.0)
    run.opening(when["latifa-1"] - 1.0, "latifa-1", conf=0.85, delay=11.0)
    run.call(when["latifa-2"], "latifa-2")
    run.run(when["latifa-2"] + 30.0)
    assert run.shown_at("latifa-1") is not None, run.given
    t = run.shown_at("latifa-2")
    assert t is not None and when["latifa-2"] < t <= when["latifa-2"] + 9.0, run.given
    assert not wrong(run, calls), wrong(run, calls)


def test_false_opening_retracted():
    """An opening's first recitation never confirmed (a Bayan quoting the Kalimah): shown on the
    detector's decision, believed only tentatively, retracted - and a named 1st Latifa burst inside
    it is only a first named call (15 Nov review blocker)."""
    run = Run()
    run._at(1502.0, lambda: run.dec.opening(dict(kind="opening", t=1500.0, at=1502.0, stage="tasbih", conf=0.76,
                                                 found=True, confirmed=False, why="test")))
    run.call(1520.0, "latifa-1")
    run._at(1526.0, lambda: run.dec.opening(dict(kind="opening", t=1500.0, at=1526.0, stage="tasbih", conf=0.0,
                                                 retract=True, why="test")))
    run.run(1600.0)
    assert run.stages() == ["tasbih"], run.given
    assert run.dec.shown() is None and dict(run.dec.belief()).get(D.OPEN, 0.0) < 0.05, run.dec.belief()


def test_restart_during_the_return():
    """A restart with the platform showing "latifa-1" during the return: both the 1st Latifa and
    the return are believed, so Ahadiyat's call is heard and shown (15 Nov review: seeded as the
    1st Latifa alone, every Muraqaba call after it was taken for noise)."""
    calls = script()
    when = dict((s, t) for t, s in calls)
    start = when[ST.RETURN] + 10.0
    run = Run(known="latifa-1", start=start)
    for t, stage in calls:
        if t > start:
            run.call(t, stage)
    run.run(when["maiyyat"] + 30.0)
    for stage in ("ahadiyat", "maiyyat"):
        t = run.shown_at(stage)
        assert t is not None and when[stage] < t <= when[stage] + 9.0, (stage, run.given)
    assert not wrong(run, calls), wrong(run, calls)


def test_never_many_calls_unheard_on_one_call():
    """A belief led astray never shows a stage several calls ahead on one call: the 4th Latifa's
    call read as the 7th's is refused (15 Nov review: '5 calls not heard')."""
    calls = script()
    when = dict((s, t) for t, s in calls)
    run = Run()
    run.session([(t, s) for t, s in calls if s in ("latifa-1", "latifa-2")])
    run.call(when["latifa-4"], "latifa-7")                 # a misread, as if 4 calls had gone unheard
    run.run(when["latifa-4"] + 30.0)
    assert "latifa-7" not in run.stages(), run.given


def test_refused_stage_not_offered_again_each_second():
    """A stage the relay refused is not offered again on every platform read (15 Nov review: 666
    refusals in 15 min): it stays refused until the platform is at it or past it."""
    calls = script()
    when = dict((s, t) for t, s in calls)
    refusals = []

    def refuse(stage, now):
        if stage == "latifa-3":
            refusals.append(now)
            return True
        return False

    run = Run(refuse=refuse)
    run.session([(t, s) for t, s in calls if s in ("latifa-1", "latifa-2", "latifa-3")])
    for k in range(60):   # the platform read again every second, still at the 2nd Latifa
        run.platform(when["latifa-3"] + 6.0 + k, "latifa-2")
    run.run(when["latifa-3"] + 70.0)
    assert len(refusals) <= 2, refusals   # again only after refused_wait (60 s: the relay's own memory), not each second


def test_candidates():
    calls = script()
    when = dict((s, t) for t, s in calls)
    run = Run()
    assert "latifa-1" in run.dec.candidates(1.0)
    run.session(calls)
    run.run(when["latifa-3"] + 30.0)
    assert run.dec.candidates() == ["latifa-3", "latifa-4", "latifa-5"], run.dec.candidates()
    joined = Run(joined_late=True, start=500.0)       # a spread belief: as many as allowed while unsure
    assert joined.dec.candidates(501.0) == [D.STATES[k] for k in range(D.I_L1, D.I_SHAJRA + 1)], joined.dec.candidates(501.0)


def test_belief_and_shown():
    calls = script()
    run = Run()
    run.session(calls)
    run.run(calls[5][0] + 60.0)
    belief = run.dec.belief()
    assert abs(sum(p for _, p in belief) - 1.0) < 1e-3, belief
    assert run.dec.shown() == run.given[-1][1]
    assert belief[0][0] == run.dec.shown()


def test_evidence_after_the_open_window():
    run = Run()
    run.run(500.0)
    run.dec.burst(dict(kind="burst", id="old", t=100.0, at=500.0, early=False, p_call=0.9,
                       loglik={"latifa-1": 3.0}, prior=0.5))
    assert run.dec.log and "open window" in run.dec.log[-1][1] or any("open window" in line for _, line in run.dec.log)


def shipped() -> dict:
    """The decoder's parameters as the picker lays them: the decision file over the durations (params/)."""
    import json
    folder = FOLLOWER / "params"
    raw = json.loads((folder / "durations-all.json").read_text(encoding="utf-8"))
    for extra in ("room", "decision"):
        raw.update({k: v for k, v in json.loads((folder / f"{extra}-all.json").read_text(encoding="utf-8")).items()
                    if k != "fit"})
    return raw


def test_a_weak_first_reading_shows_no_stage():
    """12 December 11:35:42, with the shipped thresholds: joined in the 4th Latifa, a host's '5th' read at
    the join; 0.3 s of voice read as the 6th Latifa, P(call) 0.44 at 3 s and 0.17 at 5 s, was shown as the
    6th Latifa 37 s before its call (p=0.82 over a threshold of 0.8). The call itself shows it."""
    def run_with(params: dict) -> Run:
        run = Run(known="latifa-4", joined_late=True, params=D.merged(params))
        run.typed(5.0, "latifa-5")
        run.call(126.0, "latifa-6", p=0.17, early_p=0.44, strength=5.0)     # reads as the 6th; weakly a call
        run.call(163.0, "latifa-6", p=0.9, early_p=0.98, strength=4.0)      # the call of the 6th
        run.call(390.0, "latifa-7", p=0.94, early_p=0.98, strength=6.0)     # the call of the 7th
        return run.run(420.0)

    params = shipped()
    assert params["early_min_pcall"] >= 0.5, params["early_min_pcall"]
    assert D.DEFAULTS["early_min_pcall"] >= 0.5
    run = run_with(params)
    assert run.stages() == ["latifa-6", "latifa-7"], run.given
    assert 163.0 < run.shown_at("latifa-6") <= 163.0 + FINAL_AT + 0.6, run.given
    assert 390.0 < run.shown_at("latifa-7") <= 390.0 + FINAL_AT + 0.6, run.given
    # ... and the fault it answers is the one seen: without the rule the same burst shows the 6th at its 3 s check
    before = run_with({**params, "early_min_pcall": 0.0})
    assert abs(before.shown_at("latifa-6") - (126.0 + EARLY_AT)) < 0.6, before.given


TESTS = [v for k, v in sorted(globals().items()) if k.startswith("test_") and callable(v)]


def main() -> int:
    failures = 0
    for test in TESTS:
        try:
            test()
            print(f"ok    {test.__name__}")
        except Exception:  # noqa: BLE001 - every failure is reported
            failures += 1
            print(f"FAIL  {test.__name__}")
            traceback.print_exc()
    print(f"{failures} failure(s)")
    return failures


if __name__ == "__main__":
    sys.exit(1 if main() else 0)
