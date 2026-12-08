import type { Env } from "./contracts";
import { OUR_SHEIKH_HD, OUR_SHEIKH_HQ, type EmbeddedPicture } from "./sheikhPictureData";
import { json } from "./util";

// Hazrat ji's picture on Our Sheikh's live stage: the apps, the websites and
// the YouTube picture all take its address from here.
//
// It is the picture of the latest official "Online Zikr with ..." video. That
// picture has been one and the same file every day (10 October - 8 December
// 2026, sixty videos), and on 8 December 2026 the owner asked for two changes
// to it: the Silsila's logo in place of the old emblem, and the red line
// "Method is in the Description" taken out. The edit is made once
// (Tools/SheikhPicture) and kept in the Worker's own code. It is handed out
// only while the day's official picture is still that very file; any other
// official picture is handed out as it is, untouched, until an edit of it is
// made.

/** SHA-256 of the official picture the edit was made from, in YouTube's two sizes. */
export const OFFICIAL_MAXRES_SHA256 = "03bbef8add65338583b46ea9eba127d5e3f6edc6e528291d3a39180d6fa47ade";
export const OFFICIAL_HQ_SHA256 = "1895765305ff556a4e4719868b3a4a5c4797f728d6bea21f328a2c0420de8ddf";

/** The edited picture's two files under /v1/pictures/. The name carries the
 *  start of the file's own SHA-256: a new edit has a new address, so an
 *  address never changes what it shows and may be kept for good. */
export const EDITED_HD_NAME = `our-sheikh-hd-${OUR_SHEIKH_HD.sha256.slice(0, 8)}.jpg`;
export const EDITED_HQ_NAME = `our-sheikh-hq-${OUR_SHEIKH_HQ.sha256.slice(0, 8)}.jpg`;

/** What the last look at the official picture found, kept in app_config under
 *  `sheikhPicture`: the video it was for and whether its picture is the file
 *  the edit was made from; and, when a look got no answer, which video was
 *  tried and when. */
interface PictureState { videoID?: string; edited?: boolean; at?: string; tried?: { videoID?: string; at?: string } }
const STATE_KEY = "sheikhPicture";
/** A verdict that the picture is the known file is looked at again after this
 *  long: the channel may change a video's picture. */
const SAME_FOR_MS = 6 * 3_600_000;
/** A verdict that it is another picture is looked at again far sooner. In a
 *  new video's first minutes YouTube may still answer with a picture of its own
 *  making; that look must not keep the edit away for the whole Zikr. */
const OTHER_FOR_MS = 10 * 60_000;
/** A look that got no answer is tried again after this long, not every minute. */
const RETRY_AFTER_MS = 5 * 60_000;

interface Official { imageURL: string; videoID?: string; state: PictureState | null }

/** The latest official Online Zikr video's picture, and the kept state, in one read. */
async function official(env: Env): Promise<Official | null> {
  const row = await env.DB.prepare(`SELECT image_url,video_id,(SELECT value_json FROM app_config WHERE key='${STATE_KEY}') AS state
      FROM feed_items WHERE source='youtube' AND image_url IS NOT NULL
      AND title LIKE 'Online Zikr with%' ORDER BY published_at DESC LIMIT 1`)
    .first<{ image_url: string; video_id: string | null; state: string | null }>();
  if (!row) return null;
  let state: PictureState | null = null;
  try {
    const value: unknown = row.state ? JSON.parse(row.state) : null;
    if (value && typeof value === "object" && !Array.isArray(value)) state = value as PictureState;
  } catch { /* unreadable: as if never looked at */ }
  return { imageURL: row.image_url, videoID: row.video_id && /^[A-Za-z0-9_-]{11}$/.test(row.video_id) ? row.video_id : undefined, state };
}

/** Hazrat ji's picture: the edited picture while the official one is the file
 *  it was made from, else the thumbnail of the latest official Daily Zikr and
 *  YouTube's full-size frame where the video has one (apps fall back to
 *  pictureURL). A new day's video keeps the edited picture until its own
 *  picture has been looked at and found to be another. */
export async function sheikhPicture(env: Env): Promise<{ pictureURL: string; pictureHDURL?: string; videoID?: string } | null> {
  const latest = await official(env);
  if (!latest) return null;
  const base = typeof env.PUBLIC_BASE_URL === "string" ? env.PUBLIC_BASE_URL.replace(/\/+$/, "") : "";
  if (base && latest.state?.edited === true) {
    return { pictureURL: `${base}/v1/pictures/${EDITED_HQ_NAME}`, videoID: latest.videoID, pictureHDURL: `${base}/v1/pictures/${EDITED_HD_NAME}` };
  }
  return { pictureURL: latest.imageURL, videoID: latest.videoID,
    pictureHDURL: latest.videoID ? `https://i.ytimg.com/vi/${latest.videoID}/maxresdefault.jpg` : undefined };
}

/** SHA-256 of what the address answers with a 200; null for any other answer or none. */
async function fingerprint(url: string): Promise<string | null> {
  try {
    const response = await fetch(url, { signal: AbortSignal.timeout(10_000) });
    if (response.status !== 200) {
      await response.body?.cancel().catch(() => undefined);
      return null;
    }
    const digest = await crypto.subtle.digest("SHA-256", await response.arrayBuffer());
    return [...new Uint8Array(digest)].map(byte => byte.toString(16).padStart(2, "0")).join("");
  } catch {
    return null;
  }
}

/** The official picture's two fingerprints; the tests name small files of their own. */
export interface KnownPicture { maxres: string; hq: string }
const KNOWN: KnownPicture = { maxres: OFFICIAL_MAXRES_SHA256, hq: OFFICIAL_HQ_SHA256 };

/** Whether the video's picture is the file the edit was made from: the full-size
 *  picture decides when YouTube has it, the small one otherwise; null when
 *  neither could be read. */
async function officialIsKnown(videoID: string, known: KnownPicture): Promise<boolean | null> {
  const maxres = await fingerprint(`https://i.ytimg.com/vi/${videoID}/maxresdefault.jpg`);
  if (maxres !== null) return maxres === known.maxres;
  const hq = await fingerprint(`https://i.ytimg.com/vi/${videoID}/hqdefault.jpg`);
  return hq === null ? null : hq === known.hq;
}

const within = (at: string | undefined, span: number, now: Date): boolean => {
  const then = Date.parse(at ?? "");
  return Number.isFinite(then) && now.getTime() - then < span;
};

/** Each minute, and nearly always with nothing to do: the latest official
 *  video's picture is compared with the file the edit was made from, once for
 *  a new video, again every six hours while it is that file and every ten
 *  minutes while it is another. A look that gets no answer (YouTube
 *  not reached, the picture not there yet) is tried again five minutes later
 *  and changes nothing: the last verdict stays. It never fails for the network. */
export async function checkSheikhPicture(env: Env, now = new Date(), known: KnownPicture = KNOWN): Promise<void> {
  const latest = await official(env);
  const videoID = latest?.videoID;
  if (!latest || !videoID) return;
  const state = latest.state;
  const decided = typeof state?.edited === "boolean";
  if (decided && state?.videoID === videoID && within(state.at, state.edited ? SAME_FOR_MS : OTHER_FOR_MS, now)) return;
  if (state?.tried?.videoID === videoID && within(state.tried.at, RETRY_AFTER_MS, now)) return;
  const same = await officialIsKnown(videoID, known);
  const stamp = now.toISOString();
  const next: PictureState = same === null
    ? { ...(decided ? { videoID: state?.videoID, edited: state?.edited, at: state?.at } : {}), tried: { videoID, at: stamp } }
    : { videoID, edited: same, at: stamp };
  await env.DB.prepare(`INSERT INTO app_config(key,value_json,updated_at) VALUES('${STATE_KEY}',?,?)
    ON CONFLICT(key) DO UPDATE SET value_json=excluded.value_json,updated_at=excluded.updated_at`)
    .bind(JSON.stringify(next), stamp).run();
}

const decoded = new Map<string, Uint8Array<ArrayBuffer>>();
/** The picture's bytes, taken out of its base64 once for as long as this Worker instance lives. */
function bytesOf(name: string, picture: EmbeddedPicture): Uint8Array<ArrayBuffer> {
  let bytes = decoded.get(name);
  if (!bytes) {
    const binary = atob(picture.base64);
    bytes = new Uint8Array(binary.length);
    for (let index = 0; index < binary.length; index += 1) bytes[index] = binary.charCodeAt(index);
    decoded.set(name, bytes);
  }
  return bytes;
}

/** GET /v1/pictures/<name>: the edited picture's two files and nothing else.
 *  Public like the official picture it stands in for, and never changing under a name. */
export function sheikhPictureFile(request: Request, name: string): Response {
  const picture = name === EDITED_HD_NAME ? OUR_SHEIKH_HD : name === EDITED_HQ_NAME ? OUR_SHEIKH_HQ : null;
  if (!picture) return json({ error: "Not found" }, { status: 404 });
  const bytes = bytesOf(name, picture);
  return new Response(request.method === "HEAD" ? null : bytes, { headers: {
    "content-type": "image/jpeg", "content-length": String(bytes.byteLength),
    "cache-control": "public,max-age=31536000,immutable", etag: `"${picture.sha256}"`,
    "x-content-type-options": "nosniff", "access-control-allow-origin": "*",
  } });
}
