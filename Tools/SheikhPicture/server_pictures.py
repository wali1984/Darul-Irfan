"""The two files the server hands out, made from the master picture that
edit_picture.py writes.

Usage: python server_pictures.py MASTER.png OUT_FOLDER
Writes OUT_FOLDER/our-sheikh-hd.jpg (1280x720) and OUT_FOLDER/our-sheikh-hq.jpg
(480x360: the picture at 480x270 with 45 rows of black above and below, as
YouTube lays out its own hqdefault.jpg, so a screen that crops that size crops
this one the same way).
"""
import sys
from pathlib import Path

from PIL import Image

master = Image.open(sys.argv[1]).convert("RGB")
assert master.size == (1280, 720), master.size
out = Path(sys.argv[2])

master.save(out / "our-sheikh-hd.jpg", quality=92, subsampling=0, optimize=True)

small = Image.new("RGB", (480, 360), (0, 0, 0))
small.paste(master.resize((480, 270), Image.LANCZOS), (0, 45))
small.save(out / "our-sheikh-hq.jpg", quality=90, subsampling=0, optimize=True)

print("written", out / "our-sheikh-hd.jpg", "and", out / "our-sheikh-hq.jpg")
