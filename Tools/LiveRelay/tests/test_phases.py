"""The room outside the stages (owner, 11 November 2026): the room sat
silent for an hour while every screen said "Playing Bayan", and the Bayan
after the Zikr stayed on the Shajra. The picker says what the room is doing:
nothing playing ("waiting"), a Bayan before the Zikr ("bayan"), a Bayan after
it ("bayan-after") - never a Bayan in the Tahajjud, never in the Zikr, and
never during the opening recitations (12 November: "Bayan", then "Waiting",
over the opening Tasbih for 3.5 minutes).

Since 13 November it reads 5 s of talk every 5 s, and only before the Zikr
and after the Shajra; "waiting" is the relay's own sound rule (a sample of
200 or more), not a level of its own.

    python -m pytest tests/test_phases.py"""
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "relay"))
import audio_picker_v2 as ap  # noqa: E402  (the v2 picker kept for rollback; v3 is tested in follower/tests)
from audio_picker_v2 import BAYAN, BAYAN_AFTER, RATE, WAITING, Picker  # noqa: E402

TALK = "آج ہم بات کریں گے اس کے بارے میں"
ZIKR = "ایک ایک ایک ایک"
RNG = np.random.default_rng(3)


class Room:
    def __init__(self, stage=None, tahajjud=False):
        self.stage, self.given = stage, []
        self.text = ""
        self.reads = 0
        self.p = Picker(self.give, lambda: self.stage, inline=True)
        self.p.tahajjud = tahajjud
        self.p.score = lambda clip: {key: -3.0 for key, _ in ap.PHRASES}
        self.p.transcribe = self.read
        self.p._follow()
        self.p.stage_at = 0.0  # as if the picker itself heard the stage's call as the room began

    def read(self, clip, padded=False, language="ur"):
        self.reads += 1
        return self.text

    def give(self, stage, why):
        if stage:
            self.given.append(stage)
            self.stage = stage

    def play(self, seconds, db, text=None):
        if text is not None:
            self.text = text
        n = int(seconds * RATE)
        samples = np.zeros(n, dtype=np.int16) if db <= 0 else \
            np.clip(RNG.normal(0, 10 ** (db / 20), n), -32000, 32000).astype(np.int16)
        self.p.feed(samples)


def test_silence_before_the_zikr_is_waiting_not_a_bayan():
    room = Room()
    room.play(25, 0)
    assert room.given == [WAITING]
    assert room.reads == 0  # nothing is read in silence


def test_a_bayan_before_the_zikr_then_its_end():
    room = Room()
    room.play(25, 0)
    room.play(45, 60, TALK)
    assert room.given == [WAITING, BAYAN]
    room.play(45, 0)  # a pause in the Bayan is not its end
    assert room.given == [WAITING, BAYAN]
    room.play(20, 0)
    assert room.given == [WAITING, BAYAN, WAITING]


def test_a_bayan_is_heard_within_40_seconds():
    room = Room()
    room.play(25, 0)
    room.play(30, 60, TALK)
    assert BAYAN not in room.given  # 6 readings: not yet
    room.play(10, 60)
    assert room.given[-1] == BAYAN


def test_a_long_bayan_never_flips_to_waiting():
    room = Room()
    room.play(300, 55, TALK)
    assert room.given == [BAYAN]


def test_a_soft_sound_is_sound_to_the_waiting_rule_as_to_the_relay():
    # 12 November: "waiting: no sound for 61 s" while the relay itself
    # heard sound (its rule is a sample of 200 or more; the picker's was a
    # 40 dB level).
    room = Room()
    room.play(60, 38, "")
    assert WAITING not in room.given


def test_the_opening_recitations_are_never_a_bayan():
    room = Room()
    room.play(25, 0)
    room.play(5, 70, "بیم انگولزم ان ماتوبل ہے اشادر لا اللہ ا")  # the Shahadah, as base read it on 10 November
    room.play(45, 70, TALK)
    assert BAYAN not in room.given


def test_a_garbled_opening_is_never_a_bayan():
    # 12 November: the opening's words were never recognised, it read as
    # talk, and "Bayan" was shown over it. An opening is shorter than BAYAN_SPAN.
    room = Room()
    room.play(25, 0)
    room.play(30, 72, "و رکوے تانلاس لائر لرے لزیم اسفل م")
    room.play(60, 50, "ایسا ایسا ایسا")
    assert BAYAN not in room.given


def test_a_bayans_khutba_does_not_hold_the_bayan_back():
    # 13 November: the Bayan opened "... بسم اللہ ..." and was shown 72 s late.
    room = Room()
    room.play(25, 0)
    room.play(5, 60, "فالذو بلدائه من شهد فانه بلده من بسم الله")
    room.play(35, 60, TALK)
    assert room.given[-1] == BAYAN


def test_the_zikr_is_never_read_and_never_a_bayan():
    room = Room("latifa-3")
    room.play(120, 55, TALK)
    assert room.given == [] and room.reads == 0


def test_the_bayan_after_the_zikr_follows_the_shajra_once_the_mic_changes_hands():
    room = Room("shajra")
    room.play(55, 60, TALK)  # the Shajra and its dua read as talk
    room.play(30, 0)  # nobody on the mic (13 November: 30 s)
    assert room.given == []
    room.play(12, 60, TALK)
    assert room.given == [BAYAN_AFTER]
    # The picker's order sees the Bayan after the Zikr as after the Shajra: no stage after it.
    assert ap.next_stage(room.p.stage) is None


def test_the_shajra_itself_is_not_the_bayan_after():
    room = Room("shajra")
    room.play(ap.AFTER_SHAJRA - 5, 60, TALK)
    assert room.given == []


def test_a_shajra_and_dua_then_silence_has_no_bayan_after():
    # 12 November Daily: the Shajra ran into the closing dua, then silence.
    room = Room("shajra")
    room.play(70, 60, TALK)
    room.play(300, 0)
    assert room.given == []


def test_the_bayan_after_without_a_pause_comes_later():
    room = Room("shajra")
    room.play(ap.AFTER_LONG + 10, 60, TALK)
    assert room.given == [BAYAN_AFTER]


def test_the_tahajjud_has_no_bayan():
    room = Room(tahajjud=True)
    room.play(60, 60, TALK)
    assert BAYAN not in room.given
    room.play(25, 0)
    assert room.given == [WAITING]
    room = Room("shajra", tahajjud=True)
    room.play(200, 60, TALK)
    assert room.given == []


def test_a_phase_is_no_stage_to_the_order():
    for stage in (WAITING, BAYAN):
        room = Room(stage)
        room.play(1, 0)
        assert room.p.stage is None and ap.next_stage(room.p.stage) == "latifa-1"
