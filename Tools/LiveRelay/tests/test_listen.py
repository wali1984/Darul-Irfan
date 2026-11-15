"""The picker's stage decisions (rebuilt 13 November 2026 after the audit of
the 8 recorded Zikrs): a call is found by the room's loudness, checked
against the fixed call phrases, and taken in the fixed order - never back,
never sooner than the shortest stage measured, and two or three ahead only
on a clear lead. No spellings: the readings here are synthetic sound and
synthetic phrase scores.

    python -m pytest tests/test_listen.py"""
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "relay"))
import audio_picker_v2 as ap  # noqa: E402  (the v2 picker kept for rollback; v3 is tested in follower/tests)
from audio_picker_v2 import FRAME, RATE, Bursts, Picker, judge  # noqa: E402

RNG = np.random.default_rng(7)
STAGES = [key for key, _ in ap.PHRASES]


def scores(best: str, value: float = -1.0, rest: float = -3.0, **others) -> dict:
    """Phrase scores with `best` at `value`, every other phrase at `rest`."""
    out = {key: rest for key in STAGES}
    out[best] = value
    out.update({key.replace("_", "-"): v for key, v in others.items()})
    return out


def sound(seconds: float, db: float) -> np.ndarray:
    """Noise at a level (100 ms RMS in dB, as level_db measures it); 0 is digital silence."""
    n = int(seconds * RATE)
    if db <= 0:
        return np.zeros(n, dtype=np.int16)
    return np.clip(RNG.normal(0, 10 ** (db / 20), n), -32000, 32000).astype(np.int16)


class Room:
    """A platform showing what the picker gave (or what a host typed), and a
    picker reading synthetic sound: its call checks score `self.next`, its
    talk readings read `self.text`."""

    def __init__(self, stage=None, tahajjud=False):
        self.stage, self.given, self.why = stage, [], []
        self.next = scores("x-music", -1.0)
        self.text = ""
        self.checked = []
        self.p = Picker(self.give, lambda: self.stage, inline=True)
        self.p.tahajjud = tahajjud
        self.p.score = self.score
        self.p.transcribe = lambda clip, padded=False, language="ur": self.text

    def score(self, clip):
        self.checked.append(round(self.p.clock, 1))
        return self.next

    def give(self, stage, why):
        self.why.append(why)
        if stage:
            self.given.append(stage)
            self.stage = ap.platform_id(stage)  # the relay posts the return as the 1st Latifa

    def play(self, seconds, db):
        self.p.feed(sound(seconds, db))

    def call(self, phrase_scores, room_db=50.0, call_db=80.0, then=10.0):
        """A one-second call over the room, scored as `phrase_scores`."""
        self.next = phrase_scores
        self.play(1.0, call_db)
        self.play(then, room_db)


def levels(pattern):
    """Bursts found in a sequence of (seconds, dB) levels."""
    b, out, t = Bursts(), [], 0.0
    for seconds, db in pattern:
        for _ in range(int(seconds * 10)):
            burst = b.push(round(t, 1), db)
            if burst:
                out.append(burst)
            t += 0.1
    return out


def test_a_shout_over_the_room_is_one_burst():
    found = levels([(30, 50), (1, 80), (20, 50)])
    assert len(found) == 1
    assert found[0]["t"] == 30.0 and found[0]["peak"] == 80 and found[0]["voiced"] == 1.0
    assert levels([(60, 50)]) == []  # the Zikr's steady sound
    assert levels([(30, 50), (0.2, 80), (20, 50)]) == []  # a click
    assert len(levels([(30, 0), (1.5, 75), (30, 0)])) == 1  # a call out of digital silence (the Tahajjud's Muraqabat)
    assert levels([(30, 0), (1.5, 40), (30, 0)]) == []  # a breath over silence is under BURST_FLOOR


def test_the_burst_is_judged_on_its_first_seconds_only():
    found = levels([(30, 50), (10, 80), (20, 50)])
    assert len(found) == 1 and found[0]["voiced"] == ap.FEATURE_SECONDS  # live, only these are there


def test_judge_takes_the_next_stage_when_its_phrase_is_near_the_best():
    at = ap.position("latifa-2")
    assert judge(scores("latifa-3"), at)[0] == "latifa-3"
    # The best stage is another, but the next is within NEXT_MARGIN of it.
    assert judge(scores("latifa-2", -2.0, **{"latifa_3": -2.15}), at)[0] == "latifa-3"
    assert judge(scores("latifa-6", -2.0, **{"latifa_3": -2.5}), at)[0] is None


def test_judge_never_goes_back_and_jumps_only_on_a_clear_lead():
    at = ap.position("latifa-4")
    assert judge(scores("latifa-2", -0.5), at)[0] is None  # a stage behind: never
    assert judge(scores("latifa-6", -1.0, rest=-1.6), at)[0] == "latifa-6"  # the 5th missed: 0.6 lead
    assert judge(scores("latifa-6", -1.0, rest=-1.4), at)[0] is None  # a Latifa needs 0.5
    assert judge(scores("latifa-7", -0.5, rest=-3.0), at)[0] == "latifa-7"  # three ahead is the most...
    assert judge(scores("latifa-7", -0.5, rest=-3.0), ap.position("latifa-3"))[0] is None
    at = ap.position("ahadiyat")
    assert judge(scores("aqrabiyyat", -1.0, rest=-1.35), at)[0] == "aqrabiyyat"  # a Muraqaba needs 0.3
    assert judge(scores("masjid-nabawi", -0.5), ap.position("maiyyat"))[0] is None  # ...four is never


def test_after_the_7th_latifa_the_1st_latifa_phrase_is_the_return():
    at = ap.position("latifa-7")
    assert judge(scores("latifa-1"), at)[0] == "raabta"
    assert judge(scores("latifa-1q"), at)[0] == "raabta"
    # The return missed: the Ahadiyat call itself moves on, on a clear lead.
    assert judge(scores("ahadiyat", -1.0, rest=-2.0), at)[0] == "ahadiyat"
    # The return's "اللہ اللہ اللہ پہلا لطیفہ" scores best as the Zikr's "اللہ اللہ"
    # (12 November Tahajjud): among the stages the return still leads.
    assert judge(scores("x-allah", -0.1, rest=-3.0, latifa_1=-2.8), at)[0] == "raabta"


def test_a_call_moves_the_stage_once_its_words_are_in():
    room = Room("latifa-2")
    room.play(120, 50)
    room.call(scores("latifa-3"))
    assert room.given == ["latifa-3"]
    assert len(room.checked) == 1 and abs(room.checked[0] - (120 + ap.CLIP_AFTER)) < 0.2


def test_no_call_is_even_checked_sooner_than_the_shortest_stage():
    room = Room("latifa-2")
    room.play(30, 50)  # the platform shows the 2nd: counted from TYPED_LATE before it was seen
    room.call(scores("latifa-3"))
    assert room.given == [] and room.checked == []
    room.play(60, 50)
    room.call(scores("latifa-3"))
    assert room.given == ["latifa-3"]
    room.play(40, 50)
    room.call(scores("latifa-4"))  # 50 s after the 3rd's call
    assert room.given == ["latifa-3"] and len(room.checked) == 1


def test_the_leaders_words_and_the_room_are_not_calls():
    room = Room("latifa-3")
    room.play(120, 50)
    room.call(scores("x-music", -1.0, rest=-3.0))  # "موسیقی": the room's noise
    # A word that is clearly an earlier stage's (more than NOISE_MARGIN over
    # the 4th's phrase), though no stage still to come is nearer than the 4th.
    room.call(scores("latifa-2", -2.0, rest=-3.0, latifa_4=-2.9))
    assert room.given == []
    room.call(scores("latifa-4"))
    assert room.given == ["latifa-4"]


# The real scores (Whisper small, tests/grade_truth.py) of three calls.
THE_4TH_14_NOV = {  # daily-20261114 @3787.1, from the 3rd: refused live, and the 5th, 6th... after it
    "latifa-1": -2.83, "latifa-1q": -3.50, "latifa-2": -2.89, "latifa-3": -3.48, "latifa-4": -3.46, "latifa-5": -3.78,
    "latifa-6": -3.17, "latifa-7": -4.36, "ahadiyat": -3.75, "maiyyat": -4.27, "aqrabiyyat": -3.95, "sair-kaaba": -3.73,
    "rauza-athar": -3.75, "masjid-nabawi": -3.71, "shajra": -4.86, "x-allah": -2.97, "x-music": -2.75}
THE_5TH_14_NOV = {  # daily-20261114 @3932.1: its own phrase the best of all, refused as "not the 4th"
    "latifa-1": -2.54, "latifa-1q": -2.75, "latifa-2": -2.38, "latifa-3": -2.93, "latifa-4": -3.27, "latifa-5": -2.17,
    "latifa-6": -2.49, "latifa-7": -3.44, "ahadiyat": -3.97, "maiyyat": -4.37, "aqrabiyyat": -3.97, "sair-kaaba": -3.53,
    "rauza-athar": -3.72, "masjid-nabawi": -3.78, "shajra": -4.83, "x-allah": -3.75, "x-music": -3.03}
RAUZA_12_NOV = {  # daily-20261112 @3754.7, from Sair-e-Kaaba: a real Rauza-e-Athar call, Masjid-e-Nabawi 0.11 over it
    "latifa-1": -4.03, "latifa-1q": -4.30, "latifa-2": -3.81, "latifa-3": -4.15, "latifa-4": -4.64, "latifa-5": -4.43,
    "latifa-6": -3.70, "latifa-7": -4.91, "ahadiyat": -3.38, "maiyyat": -3.72, "aqrabiyyat": -3.64, "sair-kaaba": -3.39,
    "rauza-athar": -3.47, "masjid-nabawi": -3.36, "shajra": -4.76, "x-allah": -3.38, "x-music": -2.96}
THE_2ND_14_NOV = {  # daily-20261114 @3298.3: the 2nd Latifa's call, the 3rd's phrase 0.70 under it
    "latifa-1": -3.30, "latifa-1q": -3.50, "latifa-2": -2.05, "latifa-3": -2.75, "latifa-4": -4.22, "latifa-5": -3.97,
    "latifa-6": -3.45, "latifa-7": -4.36, "ahadiyat": -3.85, "maiyyat": -4.49, "aqrabiyyat": -3.79, "sair-kaaba": -3.63,
    "rauza-athar": -3.50, "masjid-nabawi": -3.81, "shajra": -4.93, "x-allah": -4.58, "x-music": -3.09}
THE_7TH_9_NOV = {  # tahajjud-20261109 @829.1, cut 40 ms early: the 7th's call, the 1st's phrase the best stage phrase
    "latifa-1": -2.51, "latifa-1q": -2.72, "latifa-2": -2.64, "latifa-3": -2.63, "latifa-4": -4.18, "latifa-5": -3.15,
    "latifa-6": -3.43, "latifa-7": -3.37, "ahadiyat": -3.66, "maiyyat": -4.21, "aqrabiyyat": -3.67, "sair-kaaba": -3.57,
    "rauza-athar": -3.65, "masjid-nabawi": -3.71, "shajra": -4.46, "x-allah": -3.07, "x-music": -2.49}
THE_4TH_12_NOV = {  # daily-20261112 @2338.2, cut 30 ms late: the 4th's call, the 6th's phrase the best
    "latifa-1": -2.70, "latifa-1q": -3.60, "latifa-2": -2.67, "latifa-3": -3.25, "latifa-4": -2.78, "latifa-5": -3.34,
    "latifa-6": -2.31, "latifa-7": -3.93, "ahadiyat": -3.77, "maiyyat": -4.29, "aqrabiyyat": -3.89, "sair-kaaba": -3.58,
    "rauza-athar": -3.67, "masjid-nabawi": -3.69, "shajra": -4.95, "x-allah": -3.34, "x-music": -2.57}


def test_a_stage_behind_is_no_rival_of_the_next_stages_phrase():
    # 14 November: the 4th Latifa's call scored the 1st and 2nd (behind, never
    # given) 0.6 over the 4th; of the stages still to come the 6th was best,
    # 0.29 over it. The stages behind are held to the noise's margin instead.
    at = ap.position("latifa-3")
    stage, why = judge(THE_4TH_14_NOV, at)
    assert stage == "latifa-4" and "next in the order" in why
    # ...but a stage behind heard clearly (more than NOISE_MARGIN over the
    # next stage's phrase) is still not the next call: both sides of 0.8.
    assert judge(scores("latifa-2", -2.0, rest=-3.0, latifa_4=-2.75), at)[0] == "latifa-4"
    assert judge(scores("latifa-2", -2.0, rest=-3.0, latifa_4=-2.85), at)[0] is None
    # The stage the picker is in is not "behind": its own call heard again
    # keeps NEXT_MARGIN (0.35), as before - 0.5 over the next stage's phrase is refused.
    assert judge(scores("latifa-3", -2.0, rest=-3.0, latifa_4=-2.85), at)[0] is None
    assert judge(scores("latifa-3", -2.0, rest=-3.0, latifa_4=-2.5), at)[0] is None
    assert judge(scores("latifa-3", -2.0, rest=-3.0, latifa_4=-2.3), at)[0] == "latifa-4"
    assert judge(THE_2ND_14_NOV, ap.position("latifa-1"))[0] == "latifa-2"
    assert judge(THE_2ND_14_NOV, ap.position("latifa-2"))[0] is None  # the 2nd's call again, in the 2nd
    for unread in (1, 2):
        assert judge(THE_2ND_14_NOV, ap.position("latifa-2"), unread=unread)[0] is None
    # A stage still to come keeps NEXT_MARGIN (0.35), as before.
    assert judge(scores("latifa-6", -2.0, rest=-3.0, latifa_4=-2.3), at)[0] == "latifa-4"
    assert judge(scores("latifa-6", -2.0, rest=-3.0, latifa_4=-2.4), at)[0] is None
    # ...and the noise its own margin.
    assert judge(scores("x-music", -2.0, rest=-2.6, latifa_4=-2.75), at)[0] == "latifa-4"
    assert judge(scores("x-music", -2.0, rest=-2.6, latifa_4=-2.85), at)[0] is None


def test_a_call_not_understood_lets_the_next_one_be_a_stage_further():
    # 14 November: with the 4th refused, the 5th's call (its own phrase the
    # best of all 17) was "not the 4th", and the Lataif were lost from there.
    at = ap.position("latifa-3")
    assert judge(THE_5TH_14_NOV, at)[0] is None  # no call before it went unread: the 4th or nothing
    stage, why = judge(THE_5TH_14_NOV, at, unread=1)
    assert stage == "latifa-5" and "heard and not understood" in why
    assert judge(THE_5TH_14_NOV, ap.position("latifa-4"))[0] == "latifa-5"  # from the 4th it is simply the next
    # One stage further, never more however many went unread, never back.
    assert judge(scores("latifa-5", -2.0, rest=-2.4), at, unread=3)[0] == "latifa-5"
    assert judge(scores("latifa-6", -2.0, rest=-2.4), at, unread=1)[0] is None
    assert judge(scores("latifa-6", -2.0, rest=-2.4), at, unread=2)[0] is None
    for unread in (0, 1, 2, 3):  # 12 November: two unread sounds in the 3rd, then the 4th's call with the 6th's phrase the best
        assert judge(THE_4TH_12_NOV, at, unread=unread)[0] is None
    # Never the return that way: its phrase is the 1st Latifa's, the best
    # stage phrase of many a call (9 November: the 7th's call, from the 6th).
    for unread in (0, 1, 2):
        assert judge(THE_7TH_9_NOV, ap.position("latifa-6"), unread=unread)[0] is None
        assert judge(scores("latifa-1", -2.0, rest=-2.1, latifa_7=-2.5), ap.position("latifa-6"), unread=unread)[0] is None
    assert judge(scores("latifa-1", -2.0, rest=-2.6), ap.position("latifa-6"))[0] == "raabta"  # on a clear lead, as ever
    assert judge(scores("ahadiyat", -2.0, rest=-2.1, latifa_1=-2.5, latifa_1q=-2.5), ap.position("latifa-7"), unread=1)[0] == "ahadiyat"  # past it, one further
    assert judge(scores("latifa-7", -2.0, rest=-2.4), at, unread=5)[0] is None
    assert judge(scores("latifa-2", -1.0, rest=-2.4), at, unread=2)[0] is None
    # ...and only a stage's phrase that is clearly not the room's noise.
    assert judge(scores("latifa-5", -2.0, rest=-2.4, x_music=-1.1), at, unread=1)[0] is None
    # The next stage's own phrase comes first: a real Rauza-e-Athar call with
    # Masjid-e-Nabawi's phrase a little over it stays Rauza-e-Athar, whatever
    # went unread before it (12 November).
    at = ap.position("sair-kaaba")
    for unread in (0, 1, 2):
        assert judge(RAUZA_12_NOV, at, unread=unread)[0] == "rauza-athar"


def test_a_refused_call_then_the_stage_after_next():
    refused = scores("x-music", -1.0, rest=-3.0)
    fifth = scores("latifa-5", -2.0, rest=-2.3, latifa_4=-2.6)  # the best, but no clear lead: not a jump on its own
    room = Room("latifa-3")
    room.play(120, 50)
    room.call(refused)  # the 4th's call, not understood
    assert room.given == [] and len(room.checked) == 1
    assert "all: x-music -1.00 " in room.why[-1] and "latifa-4 -3.00" in room.why[-1]  # every phrase's score in the log
    room.play(40, 50)
    room.call(fifth)  # 51 s later: sooner than a stage can be, so the unread call was not one
    assert room.given == []
    room.play(40, 50)
    room.call(fifth)  # 102 s after the unread call
    assert room.given == ["latifa-5"] and "1 call(s) before it heard and not understood" in room.why[-1]
    assert room.p._unread(room.p.clock) == 0  # the unread call was the 3rd Latifa's: nothing to the 5th
    # From the 5th the order is as ever: an unread call there and the 7th's call.
    room.play(110, 50)
    room.call(refused)
    assert [stage for _, stage in room.p.unread] == ["latifa-5"]  # the old stage's unread calls are dropped
    room.play(100, 50)
    room.call(scores("latifa-7", -2.0, rest=-2.3, latifa_6=-2.6))
    assert room.given == ["latifa-5", "latifa-7"]


def test_two_refused_calls_still_reach_one_stage_further_only():
    refused = scores("x-music", -1.0, rest=-3.0)
    room = Room("latifa-3")
    room.play(120, 50)
    room.call(refused)
    room.play(100, 50)
    room.call(refused)
    assert room.p._unread(room.p.clock + 110) == 2
    room.play(100, 50)
    room.call(THE_4TH_12_NOV)  # the 4th's call, the 6th's phrase the best: not the 6th
    assert room.given == []
    room.call(scores("latifa-5", -2.0, rest=-2.3, latifa_4=-2.6))
    assert room.given == ["latifa-5"]


def test_a_refused_call_never_gives_the_return_at_the_7ths_call():
    room = Room("latifa-6")
    room.play(120, 50)
    room.call(scores("x-music", -1.0, rest=-3.0))
    room.play(100, 50)
    room.call(THE_7TH_9_NOV)
    assert room.given == [] and "not the next call" in room.why[-1]


def test_without_a_refused_call_the_stage_after_next_needs_its_clear_lead():
    room = Room("latifa-3")
    room.play(230, 50)
    room.call(scores("latifa-5", -2.0, rest=-2.3, latifa_4=-2.6))
    assert room.given == []
    # ...and that refused call does not help itself, or a call moments later.
    room.call(scores("latifa-5", -2.0, rest=-2.3, latifa_4=-2.6))
    assert room.given == []


def test_a_typed_stage_forgets_the_unread_calls_before_it():
    room = Room("latifa-3")
    room.play(120, 50)
    room.call(scores("x-music", -1.0, rest=-3.0))
    room.stage = "latifa-4"  # a host typed the 4th
    room.play(110, 50)
    room.call(scores("latifa-6", -2.0, rest=-2.3, latifa_5=-2.6))  # the unread call was the 4th's own: no further reach from it
    assert room.given == []
    room.call(scores("latifa-5", -2.0, rest=-2.3, latifa_4=-2.6))
    assert room.given == ["latifa-5"]


def test_quiet_bursts_after_loud_calls_are_not_checked():
    room = Room("ahadiyat")
    room.p.call_peaks = [80.0, 81.0, 79.0]
    room.play(100, 20)
    room.call(scores("maiyyat"), room_db=20, call_db=62)  # 18 dB under the session's calls: a cough
    assert room.checked == [] and room.given == []
    room.call(scores("maiyyat"), room_db=20, call_db=78)
    assert room.given == ["maiyyat"]


def test_the_return_is_posted_as_the_1st_latifa():
    # The picker hands the relay "raabta" (so the relay's order check knows
    # it is the return); the relay posts it as the 1st Latifa.
    room = Room("latifa-6")
    room.play(120, 50)
    room.call(scores("latifa-7"))
    room.play(150, 50)
    room.call(scores("latifa-1"))
    assert room.given == ["latifa-7", "raabta"]
    assert room.stage == "latifa-1"  # never "raabta" on the platform
    room.play(5, 50)
    assert room.p.stage == "raabta"  # the platform's "latifa-1" is the picker's own return coming back
    room.play(20, 20)
    room.call(scores("ahadiyat"), room_db=20)  # Ahadiyat comes 28 s after the return at the least
    assert room.given == ["latifa-7", "raabta", "ahadiyat"]


def test_the_return_after_a_missed_7th_is_still_the_return():
    # 11 November Daily and 9 November Tahajjud: the 7th's call read as an
    # earlier Latifa; the return's call jumps over it and is the return.
    room = Room("latifa-6")
    room.play(120, 50)
    room.call(scores("latifa-1", -1.0, rest=-3.0))
    assert room.given == ["raabta"] and room.stage == "latifa-1"
    assert room.p.lataif_done
    room.play(5, 50)
    assert room.p.stage == "raabta"
    room.stage = "latifa-1"  # a host's late typed return: the same stage, nothing moves
    room.play(70, 50)
    assert room.p.stage == "raabta"


def test_a_stage_the_relay_refused_is_not_the_pickers_echo():
    room = Room("latifa-3")
    room.give = lambda stage, why: False if stage else None  # the relay: behind the platform
    room.p.on_stage = room.give
    room.play(120, 50)
    room.next = scores("latifa-4")
    room.play(1, 80)
    room.play(10, 50)
    # Not its own stage, and the platform's stage read again: the relay
    # refuses only what is not ahead of the platform, so the platform leads.
    assert "latifa-4" not in room.p.given and room.p.stage == "latifa-3"


def test_a_stale_platform_read_does_not_keep_the_picker_back():
    room = Room("latifa-3")
    room.play(120, 50)
    room.call(scores("latifa-4"), then=12)
    assert room.p.stage == "latifa-4"
    room.stage = "latifa-3"  # a read that began before the cue, returned 12 s on
    room.play(10, 50)
    assert room.p.stage == "latifa-4"  # within STALE_READ of its own stage: the old stage read late
    room.stage = "latifa-4"
    room.play(1, 50)
    room.p.stage = "latifa-3"  # had it followed the stale read back...
    room.stage = "latifa-3"
    room.play(1, 50)
    room.stage = "latifa-4"  # ...the platform showing its own stage again puts it right
    room.play(1, 50)
    assert room.p.stage == "latifa-4" and room.p.stage_at < room.p.clock - 15


def test_the_shajra_is_an_ordinary_next_stage():
    room = Room("masjid-nabawi")
    room.play(100, 20)
    room.call(scores("shajra"), room_db=20)
    assert room.given == ["shajra"]


def test_two_readings_can_never_post_a_stage_behind_the_other():
    # 12 November Tahajjud: Ahadiyat, then the 1st Latifa a second later.
    room = Room("latifa-7")
    room.p._follow()
    assert room.p._give("ahadiyat", "one reading")
    assert not room.p._give("raabta", "the other reading")
    assert not room.p._give("latifa-2", "a stale reading")
    assert room.given == ["ahadiyat"]


def test_a_typed_stage_moves_the_picker_either_way():
    room = Room("latifa-3")
    room.play(5, 50)
    assert room.p.stage == "latifa-3"
    room.stage = "latifa-5"  # a host typed the 5th
    room.play(1, 50)
    assert room.p.stage == "latifa-5"
    assert abs(room.p.stage_at - (room.p.clock - 1 - ap.TYPED_LATE)) < 1.1  # typed late: the gap counts from before it
    room.stage = "latifa-4"  # a host put it back
    room.play(1, 50)
    assert room.p.stage == "latifa-4"


def test_the_pickers_own_stage_coming_back_is_not_a_typed_stage():
    room = Room("latifa-2")
    room.play(120, 50)
    room.call(scores("latifa-3"))
    room.stage = "latifa-2"  # the platform's old stage read again after the picker gave the 3rd
    room.play(1, 50)
    room.stage = "latifa-3"
    room.play(1, 50)
    assert room.p.stage == "latifa-3"


def test_the_1st_latifa_is_the_end_of_the_opening():
    room = Room(None)
    room.play(30, 0)
    room.text = "سبحان الله والحمد لله ولا اله الا الله"
    room.play(25, 72)  # the opening recitations
    assert room.given[-1] == "tasbih"
    room.text = ""
    room.play(12, 50)  # the Zikr: the room 20 dB under the opening
    assert room.given[-1] == "latifa-1"
    began = [w for w in room.why if "opening ended" in w]
    assert began


def test_an_opening_found_late_is_measured_from_its_first_reading():
    # 13 November: "سبحانا" alone, then the Shahadah, then the Ta'awwudh: the
    # opening found from the run, its level from the first of them.
    room = Room(None)
    room.play(30, 0)
    for text in ("سبحانا", "اشاد الله اللہ اللہ اشاد الله", "أوز بالنشة تهنر جيه مسم الله"):
        room.text = text
        room.play(5, 72)
    assert room.given[-1] == "taawwudh"
    room.text = ""
    room.play(8, 50)
    assert room.given[-1] == "latifa-1"


def test_without_the_drop_the_1st_latifa_comes_a_minute_after_the_opening():
    room = Room(None)
    room.play(30, 0)
    room.text = "سبحان الله والحمد لله ولا اله الا الله"
    room.play(10, 70)
    room.text = ""
    room.play(40, 66)  # the room stays loud
    assert "latifa-1" not in room.given
    room.play(15, 66)
    assert room.given[-1] == "latifa-1"


def test_a_bayans_subhanallah_is_not_the_opening():
    room = Room(None)
    room.text = "سبحان اللہ کیا بات ہے"
    room.play(20, 65)
    assert "tasbih" not in room.given


def test_the_tahajjud_joined_after_its_opening_starts_on_the_zikrs_sound():
    room = Room(None, tahajjud=True)
    room.play(25, 0)
    room.text = "ایک ایک ایک ایک"
    room.play(16, 52)
    assert room.given[-1] == "latifa-1"
    assert room.p.guessed
    # A guessed 1st Latifa: the next call may be any later Latifa, on a clear lead.
    room.play(100, 52)
    room.call(scores("latifa-6", -1.0, rest=-3.0), room_db=52)
    assert room.given[-1] == "latifa-6" and not room.p.guessed
    # The Daily never starts on it (a Bayan may come first).
    room = Room(None)
    room.text = "ایک ایک ایک ایک"
    room.play(40, 52)
    assert "latifa-1" not in room.given


def test_the_tahajjud_joined_in_its_zikr_never_guesses_the_1st_latifa():
    # 9 November: the relay restarted with the 4th Latifa sounding. No
    # silence at the start: the Latifa is unknown, so nothing is guessed;
    # a call clear enough names it (or a host's typed stage does).
    room = Room(None, tahajjud=True)
    room.text = "ایک ایک ایک ایک"
    room.play(150, 52)
    assert room.given == []
    room.call(scores("latifa-5", -1.0, rest=-3.0), room_db=52)
    assert room.given == ["latifa-5"]


def test_the_tahajjud_joined_in_its_zikr_calls_out_of_silence_are_checked():
    # 9 November: Paltalk sent digital silence between calls, so each call
    # came after a silence. Not an opening to read closely: the call is checked,
    # and the silence is never "waiting".
    room = Room(None, tahajjud=True)
    room.text = "ایک ایک ایک ایک"
    room.play(30, 52)
    room.play(60, 0)
    assert room.given == []
    room.next = scores("latifa-6", -1.0, rest=-3.0)
    room.play(1, 85)
    room.play(8, 0)
    assert room.given == ["latifa-6"]


def test_the_tahajjud_typed_stage_while_joined_in_its_zikr():
    room = Room(None, tahajjud=True)
    room.text = "ایک ایک ایک ایک"
    room.play(150, 52)
    room.stage = "latifa-4"  # a host typed it (9 November, 189 s in)
    room.play(60, 52)
    room.call(scores("latifa-5", -1.0, rest=-3.0, latifa_4=-1.2), room_db=52)
    assert room.given == ["latifa-5"]


def test_reset_renews_the_state_at_the_next_frame():
    room = Room("latifa-3")
    room.play(2, 50)
    room.p.reset()
    assert room.p.reset_due
    room.stage = None
    room.play(0.1, 50)
    assert room.p.stage is None and not room.p.reset_due and room.p.session_start == room.p.clock - 0.1


def test_a_call_no_longer_due_is_not_read():
    room = Room("latifa-3")
    room.play(120, 50)
    burst = dict(t=room.p.clock - 3, why="a burst", peak=80.0)
    room.p.stage_at = room.p.clock - 1  # another reading moved the stage meanwhile
    room.p._judge(np.zeros(RATE, dtype=np.int16), burst, room.p.generation)
    assert room.checked == []


def test_without_the_call_model_no_call_is_read_and_nothing_is_downloaded_on_the_worker():
    given = []
    p = Picker(lambda stage, why: given.append((stage, why)), lambda: "latifa-3", inline=False)
    p.load_failed_at = __import__("time").monotonic()  # it failed a moment ago
    p.load_problem = "call model small not loaded: no network"
    p.warm_in_background = lambda: None
    p._follow()
    p.clock = 500.0
    p._judge(np.zeros(RATE, dtype=np.int16), dict(t=495.0, why="a burst", peak=80.0), p.generation)
    assert p.stage == "latifa-3" and given and "call not checked: call model small not loaded" in given[-1][1]
    assert not p._load_call()  # inside LOAD_RETRY: not tried again


def test_no_burst_is_checked_in_the_opening():
    room = Room("tasbih")
    room.play(30, 50)
    room.call(scores("latifa-2"))
    assert room.checked == []


def frame_count(seconds):
    return int(seconds * RATE / FRAME)


def test_a_daily_whose_opening_was_missed_starts_on_a_clear_latifa_call():
    # 12 November: the opening too garbled to read; the Zikr's sound reads as
    # no talk, and the 2nd Latifa's call, clearly its words, starts the stages.
    room = Room(None)
    room.play(30, 0)
    room.text = "ایسا ایسا ایسا ایسا"
    room.play(120, 50)
    room.call(scores("latifa-2", -1.0, rest=-2.0))
    assert room.given[-1] == "latifa-2"


def test_a_bayans_loud_words_are_never_checked_as_calls():
    room = Room(None)
    room.play(30, 0)
    room.text = "آج ہم بات کریں گے اس کے بارے میں"
    room.play(120, 55)
    room.call(scores("latifa-2", -1.0, rest=-2.0), room_db=55)
    assert "latifa-2" not in room.given and room.checked == []


def test_the_opening_is_read_not_checked_as_calls():
    # Voice after a silence: the first 45 s are read for the opening; a loud
    # word in it is not a call even before any reading has come back.
    room = Room(None)
    room.play(30, 0)
    room.play(10, 55)
    room.call(scores("latifa-2", -1.0, rest=-2.0), room_db=55)
    assert room.checked == []


# The relay starts the picker afresh at the room's join and, when the
# platform's session begins, calls announce() instead of reset() (15 November
# review: the v2 picker had no announce(), so the session's start still wiped
# what it had heard since the join - the opening, the 1st Latifa).
def test_announce_gives_again_what_was_heard_before_the_session():
    room = Room(None)
    room.play(2, 50)
    room.p._give("latifa-1", "the opening ended")  # heard before the platform's session: posted nowhere then
    room.stage = None                               # (the platform had no session: nothing on it)
    room.p.announce()
    assert room.given == ["latifa-1"] and room.p.announce_due  # only a flag on the caller's thread
    room.play(0.1, 50)
    assert room.given == ["latifa-1", "latifa-1"] and "before the session went live" in room.why[-1]
    assert not room.p.announce_due and room.p.stage == "latifa-1"
    room.play(5, 50)
    assert room.given == ["latifa-1", "latifa-1"]  # once; its echo from the platform is the picker's own


def test_announce_gives_nothing_old_and_nothing_after_a_reset():
    room = Room(None)
    room.play(2, 50)
    room.p._give("latifa-1", "the opening ended")
    room.play(ap.ANNOUNCE_WITHIN + 5, 50)
    room.p.announce()
    room.play(0.1, 50)
    assert room.given == ["latifa-1"]  # older than ANNOUNCE_WITHIN: not given again
    room = Room(None)
    room.play(2, 50)
    room.p._give("latifa-1", "the opening ended")
    room.stage = None  # the platform had no session: nothing on it
    room.p.reset()
    room.p.announce()
    room.play(0.1, 50)
    assert room.given == ["latifa-1"] and room.p.stage is None  # a reset due first: nothing heard since


def test_announce_gives_the_phase_when_no_stage_was_heard():
    room = Room(None)
    room.play(25, 0)
    assert room.given == [ap.WAITING]
    room.p.announce()
    room.play(0.1, 0)
    assert room.given == [ap.WAITING, ap.WAITING]


def test_announce_refused_by_the_relay_is_not_the_pickers_own():
    given = []
    p = Picker(lambda stage, why: given.append(stage) or (False if len(given) == 2 else None), lambda: None, inline=True)
    p.feed(np.zeros(FRAME * 20, dtype=np.int16))
    p._give("latifa-1", "the opening ended")
    p.announce()
    p.feed(np.zeros(FRAME, dtype=np.int16))
    assert given == ["latifa-1", "latifa-1"] and "latifa-1" not in p.given
