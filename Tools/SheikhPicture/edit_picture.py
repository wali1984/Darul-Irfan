"""The official Online Zikr picture with two changes (owner, 8 December 2026):
the red line "Method is in the Description" taken out, and the old emblem
replaced with the Silsila's logo as the websites draw it.

Usage: python edit_picture.py OFFICIAL.jpg LOGO.webp OUT_STEM
Writes OUT_STEM.png (the master) and OUT_STEM.jpg.
"""
import sys

import numpy as np
from PIL import Image

official, logo_file, stem = sys.argv[1], sys.argv[2], sys.argv[3]
image = Image.open(official).convert("RGB")
assert image.size == (1280, 720), image.size
pixels = np.asarray(image, dtype=np.float32)

# --- 1. the red line -------------------------------------------------------
def grow(m: np.ndarray, by: int) -> np.ndarray:
    out = m.copy()
    for _ in range(by):
        p = np.pad(out, 1)
        out = p[1:-1, 1:-1] | p[:-2, 1:-1] | p[2:, 1:-1] | p[1:-1, :-2] | p[1:-1, 2:]
    return out


def blur(a: np.ndarray, sigma: float) -> np.ndarray:
    radius = int(sigma * 3)
    x = np.arange(-radius, radius + 1, dtype=np.float32)
    kernel = np.exp(-x * x / (2 * sigma * sigma))
    kernel /= kernel.sum()
    padded = np.pad(a, ((radius, radius), (radius, radius)), mode="edge")
    rows = np.stack([np.convolve(row, kernel, mode="valid") for row in padded])
    return np.stack([np.convolve(col, kernel, mode="valid") for col in rows.T]).T


# The line's own letters are the only strong red in this part of the picture.
SX0, SX1, SY0, SY1 = 100, 712, 520, 606
search = pixels[SY0:SY1, SX0:SX1]
strong = (search[..., 0] - np.maximum(search[..., 1], search[..., 2])) > 60
ys, xs = np.nonzero(strong)
assert len(ys) > 4000, "the red line was not found where it is expected"
tx0, tx1, ty0, ty1 = xs.min() + SX0, xs.max() + SX0, ys.min() + SY0, ys.max() + SY0
assert (126 <= tx0 <= 140 and 676 <= tx1 <= 690 and 538 <= ty0 <= 548 and 578 <= ty1 <= 590), (tx0, tx1, ty0, ty1)
# The working box: the letters and a margin of paper all round them.
X0, X1, Y0, Y1 = tx0 - 22, tx1 + 16, ty0 - 20, ty1 + 16
box = pixels[Y0:Y1, X0:X1]
tint = box[..., 0] - np.maximum(box[..., 1], box[..., 2])
letters = tint > 6  # the letters with their soft edges
inside = np.zeros_like(letters)
inside[ty0 - Y0 - 6:ty1 - Y0 + 7, tx0 - X0 - 6:tx1 - X0 + 7] = True
letters &= inside  # nothing but the line itself (the name plate's gold edge lies near its end)
gone = grow(letters, 7)  # what is replaced: the letters and the halo JPEG leaves round them
assert not gone[0].any() and not gone[-1].any() and not gone[:, 0].any() and not gone[:, -1].any(), "the line reaches the box's edge"
# What it is replaced from: clean paper only, well away from the letters
# (never the grey dots, the jacket or the name plate).
paper = (~grow(letters, 10)) & (box.min(axis=2) > 236) & ((box.max(axis=2) - box.min(axis=2)) < 8)
keep = paper.astype(np.float32)
weight = blur(keep, 9.0)
assert float(weight[gone].min()) > 1e-4, "a part of the line has no paper near enough"
filled = np.stack([blur(box[..., c] * keep, 9.0) / np.maximum(weight, 1e-6) for c in range(3)], axis=-1)
# a soft edge, so no outline is left
soft = np.maximum(np.clip(blur(gone.astype(np.float32), 1.2) * 1.5, 0, 1), gone.astype(np.float32))[..., None]
rng = np.random.default_rng(7)
grain = rng.normal(0, 0.3, size=box.shape[:2]).astype(np.float32)[..., None]
pixels[Y0:Y1, X0:X1] = box * (1 - soft) + (filled + grain) * soft
print("red line at x %d-%d, y %d-%d: %d pixels replaced" % (tx0, tx1, ty0, ty1, int(gone.sum())))

result = Image.fromarray(np.clip(pixels + 0.5, 0, 255).astype(np.uint8))

# --- 2. the logo -----------------------------------------------------------
# The old emblem is a disc centred (CX, CY), radius about 76 with its white
# rim; the new badge is laid over it a little larger, so nothing of the old
# one shows round it.
CX, CY, R = 414.0, 97.5, 80
logo = Image.open(logo_file).convert("RGBA")
size = 2 * R
# drawn four times the size and brought down, for a clean edge
badge = logo.resize((size * 4, size * 4), Image.LANCZOS).resize((size, size), Image.LANCZOS)
result.paste(badge, (int(round(CX - R)), int(round(CY - R))), badge)

result.save(stem + ".png")
result.save(stem + ".jpg", quality=93, subsampling=0)
print("written", stem + ".png", result.size)
