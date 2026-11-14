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
import audio_picker as ap  # noqa: E402
from audio_picker import FRAME, RATE, Bursts, Picker, judge  # noqa: E402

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
    room.call(scores("latifa-2", -2.0, rest=-3.0, latifa_4=-2.6))  # a word that sounds nothing like the 4th
    assert room.given == []
    room.call(scores("latifa-4"))
    assert room.given == ["latifa-4"]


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
