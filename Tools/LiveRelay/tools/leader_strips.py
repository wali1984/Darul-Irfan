"""The relay's leader strips, made from the websites' /broadcast?strip= pictures.

For each leader two pictures of the heading alone are given, one on black and
one on white (Sites/tests/leader-strips.mjs captures them, 1920x1080). What
differs between the two is how much of each dot the heading covers:

    on white - on black = (1 - cover) * 255        so cover = 1 - difference / 255

and on black each dot already holds the heading's own colour times its cover.
The strip written is that colour and cover as a full-frame RGBA PNG, clear
everywhere but the heading, so laying it on any picture gives what the page
itself would have drawn there.

    python leader_strips.py <folder of the pairs> <relay/leader folder> [key ...]

With a <key>-check.png beside a pair (the same heading on the page's green),
the strip is laid on that green and compared with it: more than 2 steps of 255
anywhere and the strip is refused.
"""

from __future__ import annotations

import sys
from pathlib import Path

import numpy as np
from PIL import Image

SIZE = (1920, 1080)
CHECK_GREEN = (0x0A, 0x3B, 0x2C)
TOLERANCE = 2


def strip_from(black: np.ndarray, white: np.ndarray) -> np.ndarray:
    """RGBA (uint8, straight alpha) from the heading on black and on white."""
    black, white = black.astype(np.float64), white.astype(np.float64)
    cover = 1.0 - (white - black).mean(axis=2) / 255.0  # the three colours agree but for the screen's own smoothing
    cover = np.clip(cover, 0.0, 1.0)
    colour = np.zeros_like(black)
    seen = cover > 0
    colour[seen] = np.clip(black[seen] / cover[seen][:, None], 0, 255)
    return np.dstack([np.rint(colour), np.rint(cover * 255.0)]).astype(np.uint8)


def laid_on(strip: np.ndarray, under: np.ndarray) -> np.ndarray:
    """`strip` laid over an RGB picture, as the relay lays it."""
    cover = strip[:, :, 3:4].astype(np.float64) / 255.0
    return np.rint(strip[:, :, :3].astype(np.float64) * cover + under.astype(np.float64) * (1.0 - cover)).astype(np.uint8)


def load(path: Path) -> np.ndarray:
    picture = Image.open(path).convert("RGB")
    if picture.size != SIZE:
        raise SystemExit(f"{path.name} is {picture.size[0]}x{picture.size[1]}, not {SIZE[0]}x{SIZE[1]}")
    return np.asarray(picture)


def main() -> None:
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    source, out = Path(sys.argv[1]), Path(sys.argv[2])
    keys = sys.argv[3:] or sorted(p.name[:-len("-black.png")] for p in source.glob("*-black.png"))
    if not keys:
        raise SystemExit(f"no <key>-black.png in {source}")
    out.mkdir(parents=True, exist_ok=True)
    for key in keys:
        black, white = load(source / f"{key}-black.png"), load(source / f"{key}-white.png")
        strip = strip_from(black, white)
        rows = np.flatnonzero(strip[:, :, 3].any(axis=1))
        cols = np.flatnonzero(strip[:, :, 3].any(axis=0))
        if rows.size == 0:
            raise SystemExit(f"{key}: the two pictures do not differ from a plain page; no heading found")
        # The colours of the screen's smoothing may differ a little from one another; how much is said.
        spread = np.abs((white.astype(np.int16) - black.astype(np.int16)).max(axis=2) - (white.astype(np.int16) - black.astype(np.int16)).min(axis=2)).max()
        worst = [int(np.abs(laid_on(strip, np.zeros_like(black)).astype(np.int16) - black).max()),
                 int(np.abs(laid_on(strip, np.full_like(black, 255)).astype(np.int16) - white).max())]
        note = ""
        check = source / f"{key}-check.png"
        if check.exists():
            wanted = load(check)
            under = np.empty_like(wanted)
            under[:, :] = CHECK_GREEN
            off = int(np.abs(laid_on(strip, under).astype(np.int16) - wanted).max())
            if off > TOLERANCE:
                raise SystemExit(f"{key}: laid on the page's green the strip is {off} steps from the page's own picture; refused")
            note = f", on green within {off}"
        Image.fromarray(strip, "RGBA").save(out / f"{key}.png", optimize=True)
        print(f"{key}: rows {rows[0]}-{rows[-1]}, columns {cols[0]}-{cols[-1]}, colours apart by {int(spread)}, "
              f"on black within {worst[0]}, on white within {worst[1]}{note}; {(out / f'{key}.png').stat().st_size} bytes")


if __name__ == "__main__":
    main()
