"""Copy the proofread seed files from iOS to Android and the desktop, byte for byte.

    python Tools/Content/urdu_proofread/spread.py

Every seed file that differs goes to the Android checkout and the desktop
checkout that belong with this one, by its folder's name: from `pw/i-proof`
to `pw/a-proof` and `DarulIrfanDesktop-proof`, from `pw/i-recheck` to
`pw/a-recheck` and `DarulIrfanDesktop-recheck`. A checkout of another name is
never written to. Afterwards the three folders are compared.
"""

from __future__ import annotations

import hashlib
import sys
from pathlib import Path

IOS = Path(__file__).resolve().parents[3]
# "proof" for pw/i-proof, "recheck" for pw/i-recheck: the name the sister checkouts carry.
NAME = IOS.name[2:] if IOS.name.startswith("i-") else "proof"
FILES = ("book_pages.json", "book_pages_index.json", "book_links.json", "quran_tafsir.json", "manifest.json")
SEEDS = {
    "iOS": IOS / "DarulIrfanApp" / "Resources" / "SeedData",
    "Android": IOS.parent / f"a-{NAME}" / "app" / "src" / "main" / "assets" / "seed",
    "Desktop": IOS.parents[1] / f"DarulIrfanDesktop-{NAME}" / "content",
}


def main() -> int:
    source = SEEDS["iOS"]
    for platform, folder in SEEDS.items():
        if platform == "iOS":
            continue
        if not folder.is_dir():
            print(f"{platform}: {folder} is not there")
            return 1
        # Every seed file both sides have, wherever the bytes differ; the five
        # the proofreading writes are copied even where the other side lacks them.
        names = sorted({path.name for path in source.iterdir() if path.is_file() and (folder / path.name).exists()} | set(FILES))
        for name in names:
            data = (source / name).read_bytes()
            if not (folder / name).exists() or (folder / name).read_bytes() != data:
                (folder / name).write_bytes(data)
                print(f"{platform}: {name} copied")
        missing = sorted(path.name for path in source.iterdir() if path.is_file() and not (folder / path.name).exists())
        if missing:
            print(f"{platform}: does not carry {missing}")
    # Every seed file the platforms share must be the same bytes, not only the four.
    different = []
    for path in sorted(source.iterdir()):
        if not path.is_file():
            continue
        digest = hashlib.sha256(path.read_bytes()).digest()
        for platform, folder in SEEDS.items():
            other = folder / path.name
            if platform != "iOS" and other.exists() and hashlib.sha256(other.read_bytes()).digest() != digest:
                different.append(f"{platform}/{path.name}")
    print("the three seed folders hold the same bytes" if not different else f"DIFFERENT: {different}")
    return 1 if different else 0


if __name__ == "__main__":
    raise SystemExit(main())
