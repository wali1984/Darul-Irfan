"""The Zikr's stages: the one shared definition for the follower (v3).

Copied from relay/audio_picker.py (v2) so the follower's modules never
import the old picker: on the server these files sit in relay/ beside it,
and the follower's audio_picker.py replaces the old one there.

Every follower module imports its names from here, as a plain sibling
module (`import stages` / `from stages import ...`), never as a package.
"""

from __future__ import annotations

import numpy as np

RATE = 16_000
FRAME = RATE // 10  # 100 ms

# The Zikr's fixed order (owner, 2026-11-06 and 11-11): the opening
# recitations, the seven Latifas, the return to the 1st Latifa, the six
# Muraqabat, then the Shajra. "tasbih" stands for the whole opening in ORDER.
ORDER = ["tasbih", "latifa-1", "latifa-2", "latifa-3", "latifa-4", "latifa-5", "latifa-6", "latifa-7",
         "raabta", "ahadiyat", "maiyyat", "aqrabiyyat", "sair-kaaba", "rauza-athar", "masjid-nabawi", "shajra"]
OPENING = ("tasbih", "istighfar", "shahadah", "taawwudh", "basmalah")
RETURN = "raabta"  # the return to the 1st Latifa after the 7th holds Raabta's place; posted as "latifa-1"
LATIFAS = [f"latifa-{n}" for n in range(1, 8)]
MURAQABAT = ["ahadiyat", "maiyyat", "aqrabiyyat", "sair-kaaba", "rauza-athar", "masjid-nabawi"]
# The stages that are called out loud (each has a burst of its own, except
# the 1st Latifa, which is called inside the opening's continuous voice).
CALLED = LATIFAS + [RETURN] + MURAQABAT + ["shajra"]

# What the room is doing outside the stages (owner, 11 November). Posted on
# the platform like stages; to the follower the first two are "no stage yet"
# and the last is "after the Shajra" (the Daily only; the Tahajjud ends with
# the Dua, which the relay itself decides).
WAITING, BAYAN, BAYAN_AFTER = "waiting", "bayan", "bayan-after"
PHASES = (WAITING, BAYAN, BAYAN_AFTER)

# The closed set the calls are scored against (exactly the v2 picker's: the
# readings cache and every measurement in relay-recordings/follower-data use
# these). "x-allah" and "x-music" are what the Zikr's own sound and the
# room's noise score best as. Alternate phrasings of a stage carry a suffix
# after the stage id ("latifa-1q").
PHRASES = [
    ("latifa-1", "پہلا لطیفہ"), ("latifa-1q", "لطیفہ قلب"), ("latifa-2", "دوسرا لطیفہ"), ("latifa-3", "تیسرا لطیفہ"),
    ("latifa-4", "چوتھا لطیفہ"), ("latifa-5", "پانچواں لطیفہ"), ("latifa-6", "چھٹا لطیفہ"), ("latifa-7", "ساتواں لطیفہ"),
    ("ahadiyat", "مراقبہ احدیت"), ("maiyyat", "مراقبہ معیت"), ("aqrabiyyat", "مراقبہ اقربیت"),
    ("sair-kaaba", "مراقبہ سیر کعبہ"), ("rauza-athar", "مراقبہ روضہ اطہر"), ("masjid-nabawi", "مراقبہ مسجد نبوی"),
    ("shajra", "الحمد للہ رب العالمین"), ("x-allah", "اللہ اللہ"), ("x-music", "موسیقی"),
]
NOISE_PHRASES = ("x-allah", "x-music")


def phrase_stage(phrase_id: str) -> str | None:
    """The stage a phrase names ("latifa-1q" -> "latifa-1"); None for the noise phrases.
    The return to the 1st Latifa is said with the 1st Latifa's words."""
    if phrase_id in NOISE_PHRASES:
        return None
    return "latifa-1" if phrase_id == "latifa-1q" else phrase_id


def level_db(frame: np.ndarray) -> float:
    return float(20 * np.log10(np.sqrt(np.mean(frame.astype(np.float32) ** 2)) + 1))


def platform_id(stage: str) -> str:
    """The stage id the platform is given: the return to the 1st Latifa is
    posted as the 1st Latifa (owner, 9 and 11 November)."""
    return "latifa-1" if stage == RETURN else stage


def ahead(stage: str, current: str | None) -> bool:
    """Whether `stage` comes after `current` in the order. One step goes
    back: after the 7th Latifa the Zikr returns to the 1st, then the
    Muraqabat (owner: "7th Latifa, 1st Latifa, Muraqabat")."""
    if current not in ORDER:
        return True
    if current == "latifa-7" and stage == "latifa-1":
        return True
    return stage in ORDER and ORDER.index(stage) > ORDER.index(current)


def position(stage: str | None) -> int:
    """Where a stage sits in ORDER: -1 before the Zikr, 0 for any opening recitation."""
    if stage in OPENING:
        return 0
    return ORDER.index(stage) if stage in ORDER else -1


def next_stage(current: str | None) -> str | None:
    """The stage after `current` (the return is "raabta")."""
    if current is None or current in OPENING:
        return "latifa-1"
    if current not in ORDER:
        return None
    index = ORDER.index(current)
    return ORDER[index + 1] if index + 1 < len(ORDER) else None
