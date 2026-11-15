"""The relay runs the follower (v3) from relay/: its modules and its
parameters are copies of follower/ (where they are fitted, benched and
unit-tested). This check fails when the two drift apart.

    python tests/test_follower_sync.py
"""
import hashlib
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RELAY, FOLLOWER = ROOT / "relay", ROOT / "follower"
MODULES = {"audio_picker.py": "audio_picker.py", "stages.py": "stages.py", "opening.py": "opening.py",
           "evidence.py": "evidence.py", "decoder.py": "decoder.py"}

failures = 0


def digest(path: Path) -> str:
    return hashlib.sha1(path.read_bytes().replace(b"\r\n", b"\n")).hexdigest()


def check(ok: bool, what: str) -> None:
    global failures
    print(("PASS " if ok else "FAIL ") + what)
    failures += 0 if ok else 1


for relay_name, follower_name in MODULES.items():
    a, b = RELAY / relay_name, FOLLOWER / follower_name
    check(a.exists() and b.exists() and digest(a) == digest(b), f"relay/{relay_name} is follower/{follower_name}")

wanted = sorted(p.name for p in (FOLLOWER / "params").glob("*-all.json"))
have = sorted(p.name for p in (RELAY / "params").glob("*.json"))
check(wanted == have, f"relay/params holds exactly the -all parameter files ({len(wanted)})")
for name in wanted:
    check(digest(RELAY / "params" / name) == digest(FOLLOWER / "params" / name), f"relay/params/{name} is follower/params/{name}")
check((RELAY / "audio_picker_v2.py").exists(), "relay/audio_picker_v2.py is kept for rollback (PICKER_VERSION=v2)")

print(f"{failures} failure(s)")
sys.exit(1 if failures else 0)
