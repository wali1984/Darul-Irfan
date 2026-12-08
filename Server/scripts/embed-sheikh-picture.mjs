// Our Sheikh's stage picture, written into the Worker's code.
//
//   node scripts/embed-sheikh-picture.mjs        (from Server/)
//
// Reads assets/our-sheikh-hd.jpg (1280x720) and assets/our-sheikh-hq.jpg
// (480x360, with the black bars above and below that YouTube's own picture of
// that size has) and writes src/sheikhPictureData.ts. Run it again whenever
// either picture is replaced: the address the apps are given carries the first
// eight characters of the file's SHA-256, so a new picture gets a new address.
// How the pictures are made: Tools/SheikhPicture/README.md.
import { createHash } from "node:crypto";
import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const server = join(dirname(fileURLToPath(import.meta.url)), "..");
const PICTURES = [
  { name: "OUR_SHEIKH_HD", file: "our-sheikh-hd.jpg", width: 1280, height: 720 },
  { name: "OUR_SHEIKH_HQ", file: "our-sheikh-hq.jpg", width: 480, height: 360 },
];
const LINE = 160;

/** A JPEG's size, from its frame header. */
function sizeOf(bytes, file) {
  if (bytes[0] !== 0xff || bytes[1] !== 0xd8) throw new Error(`${file} is not a JPEG`);
  let at = 2;
  while (at + 9 < bytes.length) {
    if (bytes[at] !== 0xff) throw new Error(`${file}: no marker at ${at}`);
    const marker = bytes[at + 1];
    const length = bytes.readUInt16BE(at + 2);
    // SOF0-SOF15 carry the size; DHT (c4), JPG (c8) and DAC (cc) share the range and do not.
    if (marker >= 0xc0 && marker <= 0xcf && marker !== 0xc4 && marker !== 0xc8 && marker !== 0xcc) {
      return { height: bytes.readUInt16BE(at + 5), width: bytes.readUInt16BE(at + 7) };
    }
    at += 2 + length;
  }
  throw new Error(`${file}: no frame header`);
}

const parts = [
  "// Written by scripts/embed-sheikh-picture.mjs from assets/our-sheikh-hd.jpg and",
  "// assets/our-sheikh-hq.jpg. Do not edit: replace the pictures and run the script again.",
  "",
  "/** A picture kept in the Worker's own code: its bytes in base64, and what they are. */",
  "export interface EmbeddedPicture { sha256: string; bytes: number; width: number; height: number; base64: string }",
];
for (const picture of PICTURES) {
  const bytes = readFileSync(join(server, "assets", picture.file));
  const size = sizeOf(bytes, picture.file);
  if (size.width !== picture.width || size.height !== picture.height) {
    throw new Error(`${picture.file} is ${size.width}x${size.height}, not ${picture.width}x${picture.height}`);
  }
  const base64 = bytes.toString("base64");
  const lines = [];
  for (let at = 0; at < base64.length; at += LINE) lines.push(`  "${base64.slice(at, at + LINE)}",`);
  const sha256 = createHash("sha256").update(bytes).digest("hex");
  parts.push("",
    `export const ${picture.name}: EmbeddedPicture = { sha256: "${sha256}", bytes: ${bytes.length}, width: ${size.width}, height: ${size.height}, base64: [`,
    ...lines, `].join("") };`);
  console.log(`${picture.file}: ${bytes.length} bytes, ${size.width}x${size.height}, sha256 ${sha256}`);
}
const out = join(server, "src", "sheikhPictureData.ts");
writeFileSync(out, parts.join("\n") + "\n");
console.log(`written ${out}`);
