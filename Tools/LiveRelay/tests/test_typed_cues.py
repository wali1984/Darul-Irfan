"""A host's typed cue (relay/cues.py): the lines the hosts type, and a cue
one host passes on for another ("ameer_imam: 2nd", 22 and 25 November).
    python tests/test_typed_cues.py"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "relay"))
from cues import is_dua, stage_id  # noqa: E402

failures = 0


def check(text: str, stage, dua: bool = False) -> None:
    global failures
    got = (stage_id(text), is_dua(text))
    if got != (stage, dua):
        failures += 1
        print(f"FAIL {text!r}: {got}, wanted {(stage, dua)}")


# As the hosts type them (the relay's log, 17 November - 4 December).
for text, stage in [("1st Latifa", "latifa-1"), ("1st latifa", "latifa-1"), ("1st", "latifa-1"), ("2nd", "latifa-2"),
                    ("3rd", "latifa-3"), ("4th", "latifa-4"), ("5th", "latifa-5"), ("6th", "latifa-6"), ("7th", "latifa-7"),
                    ("Ahdiat", "ahadiyat"), ("Maeiat", "maiyyat"), ("Maieat", "maiyyat"), ("Akrabiat", "aqrabiyyat"),
                    ("Aqrabiyat", "aqrabiyyat"), ("S-Kahba", "sair-kaaba"), ("Sare Kahba", "sair-kaaba"),
                    ("R-Athar", "rauza-athar"), ("Roza Athar", "rauza-athar"), ("M-Nabvee", "masjid-nabawi"),
                    ("Masjid Nabvee", "masjid-nabawi")]:
    check(text, stage)
# Passed on by another host while the leader's own line did not reach the room.
for text, stage in [("ameer_imam: 2nd", "latifa-2"), ("ameer_imam: 3rd", "latifa-3"), ("ameer_imam: 6th", "latifa-6"),
                    ("ameer_imam: 1st Latifa", "latifa-1"), ("ameer_imam:Ahdiat", "ahadiyat"), ("ghazi_faiz : M-Nabvee", "masjid-nabawi")]:
    check(text, stage)
check("ameer_imam: Dua", None, True)
check("Dua", None, True)
# Never a cue: what the hosts say besides.
for text in ["Alhamdolillah...voice is fine", "voice is fine Alhamdo lillah", "wa alaikum assalam", "Assalamo Alaikum",
             "subhan Allah", "bayshak", "aameen", "Aameen Allah Hafiz", "Mic", "ameer_imam: Mic", "ameer_imam: voice is fine",
             "todays jummah tul Mubarak bayan", "Allah kareem ke panah", "ameer_imam:", "siqarian2: Alhamdolillah...voice is fine"]:
    check(text, None)
print(f"{failures} failure(s)")
sys.exit(1 if failures else 0)
