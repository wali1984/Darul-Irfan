# Our Sheikh's stage picture

The picture on Our Sheikh's live stage (the apps, the websites, the YouTube
picture) is the official "Online Zikr with ..." picture with two changes the
owner asked for on 8 December 2026: the red line "Method is in the Description"
is taken out, and the old emblem is replaced with the Silsila's logo as the
websites show it. Nothing else in the picture changes.

The official picture has been one and the same file every day (checked for
10 October - 8 December 2026), so the edit is made once and the server hands it
out only while the day's official picture is still that file
(`Server/src/sheikhPicture.ts`). When the official picture changes, the server
goes back to the official one by itself until a new edit is made here.

## Making the edit

    python edit_picture.py OFFICIAL.jpg logo.webp OUT_STEM

`OFFICIAL.jpg` is `https://i.ytimg.com/vi/<video id>/maxresdefault.jpg` of the
latest official Online Zikr (1280x720). `logo.webp`, kept in this folder, is
the Silsila's seal as the websites show it since 13 November 2026; it is not
the older `Sites/assets/logo.webp` that some branches still carry. The command
writes `OUT_STEM.png` (the master) and `OUT_STEM.jpg` (to look at). Needs
Pillow and numpy. It stops if the red line or the paper round it is not where
it expects them: a new official picture needs its places measured again.

## Giving it to the server

    python server_pictures.py OUT_STEM.png ../../Server/assets

writes the two files the server hands out:

- `our-sheikh-hd.jpg`: the master as a JPEG, 1280x720.
- `our-sheikh-hq.jpg`: 480x360, the master at 480x270 with 45 rows of black
  above and below, as YouTube's own `hqdefault.jpg` is laid out (older screens
  that are given only this size crop it the way they always have).

Then, in `Server/`:

1. `node scripts/embed-sheikh-picture.mjs` writes `src/sheikhPictureData.ts`.
   The two addresses the server gives carry the start of each file's SHA-256,
   so a new picture has new addresses and no screen keeps showing the old one.
2. Put the official file's two SHA-256 values in `src/sheikhPicture.ts`:
   `OFFICIAL_MAXRES_SHA256` for `maxresdefault.jpg` and `OFFICIAL_HQ_SHA256`
   for `hqdefault.jpg` of the same video (`sha256sum` of each download).
3. `npx tsc --noEmit` and `npx vitest run`, then deploy.

## The picture of 8 December 2026

Made from the official file with SHA-256 `03bbef8a...6fa47ade` (its
`hqdefault.jpg`: `18957653...20de8ddf`). With Pillow 12.3.0 and numpy 2.5.1 the
two commands above give exactly the files in `Server/assets/`:
`our-sheikh-hd.jpg` 140,770 bytes, SHA-256 `2fc90954...bcd51a5e`, and
`our-sheikh-hq.jpg` 42,444 bytes, SHA-256 `7e7c82bc...f2c772e5`. Another
version of Pillow may write other bytes for the same picture; that only gives
the files other addresses.
