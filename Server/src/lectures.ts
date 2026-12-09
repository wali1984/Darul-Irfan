import type { Env } from "./contracts";
import { json, sha256 } from "./util";
import { revisionFloor } from "./content";

// The lectures feed (owner 2026-12-08: "Recent Bayans audio and video lectures
// are not being updated which needs to be fixed"). The apps' lecture lists were
// read from the seed alone, so a lecture the Silsila's site added reached a
// reader only inside the next build. The platform gathers them from the site
// itself and every app asks it. The contract is pw/MEDIA_FEED_CONTRACT.md.
//
// An item here must be, key for key, the item the seed tools build for the
// same lecture (Tools/Content/official_site.py, import_missing_lectures.py,
// import_video_archives.py, Tools/ContentIngest/schema.py), or one lecture
// would be listed twice: once from the seed and once from the feed. The first
// half of this file is therefore those tools' reading of a page, step for
// step; test/lectures.test.ts holds it to them on the site's own pages.

export const SITE = "https://www.naqshbandiaowaisiah.org";
/** How the seed tools name themselves to the site (official_site.py). */
const USER_AGENT = "Mozilla/5.0 (DarulIrfanAudit/1.0)";
const REVISION = "media:revision", READ = "media:read";

/** Lectures dated before this are the seed's alone: every build that knows this feed holds each of
 *  them the site has (the seed against the whole site, 2026-12-08). The first gathering is then a
 *  handful of lectures, not a second asking for every recording of the year. */
export const GATHER_FROM = "2026-09-01";
/** The site's list is read at most this often. */
const EVERY_MS = 6 * 3_600_000;
/** After a gathering that brought lectures in and left others waiting their turn, this soon: the
 *  timer's next visit, which is a quarter of an hour later (a minute less, not to miss it by a second). */
const WAITING_MS = 14 * 60_000;
/** Lectures added in one gathering, recordings asked for in one, and videos asked of YouTube in one:
 *  a gathering is at most a page or four of the site and some twenty short requests. */
const ROWS_PER_READ = 8, FILES_PER_READ = 12, VIDEOS_PER_READ = 6;
/** Pages of the site's video list read in one gathering (ten lectures a page, newest first). */
const LISTING_PAGES = 2;
/** How long after a lecture the site's video for it is still looked for. */
const PAIRING_DAYS = 120;
/** How long a page is waited for, and how long a recording's first bytes or YouTube's word. */
const TIMEOUT_MS = 30_000, SHORT_TIMEOUT_MS = 15_000;

export type MediaItem = Record<string, string | number>;
/** One lecture of a /lectures/<year> page, as official_site.lecture_rows gives it (the date as YYYY-MM-DD). */
export interface LectureRow { lectureID: string; title: string; href: string; date: string | null; speaker: string | null; mp3: string[]; wma: string[]; youtube: boolean }
/** One item of a /video-lectures page, as official_site.listing_items gives it. */
export interface ListingItem { itemID: string | null; title: string; href: string; date: string | null; speaker: string | null; youtube: string[] }

// MARK: - Text, as the seed tools' Python reads it

/** Python's whitespace: what its strip() takes off and its pattern \s matches. Not JavaScript's
 *  (which adds U+FEFF and leaves out U+001C to U+001F and U+0085). */
const PY_SPACE = new Set([0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x1c, 0x1d, 0x1e, 0x1f, 0x20, 0x85, 0xa0, 0x1680, 0x2000, 0x2001, 0x2002, 0x2003,
  0x2004, 0x2005, 0x2006, 0x2007, 0x2008, 0x2009, 0x200a, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000]);
const isSpace = (text: string, at: number) => PY_SPACE.has(text.charCodeAt(at));

function strip(text: string): string {
  let from = 0, to = text.length;
  while (from < to && isSpace(text, from)) from += 1;
  while (to > from && isSpace(text, to - 1)) to -= 1;
  return text.slice(from, to);
}

/** official_site.clean_text: every run of whitespace one space, NFC, trimmed. */
export function canonicalText(text: string): string {
  let out = "", gap = false;
  for (let at = 0; at < text.length; at += 1) {
    if (isSpace(text, at)) { gap = true; continue; }
    if (gap) out += " ";
    gap = false;
    out += text[at];
  }
  return strip((gap ? `${out} ` : out).normalize("NFC"));
}

/** Named references the site's pages can hold, by code point; any other name is left as it is written. */
const NAMED = new Map<string, number>([["amp", 38], ["lt", 60], ["gt", 62], ["quot", 34], ["apos", 39], ["nbsp", 160], ["shy", 173],
  ["laquo", 171], ["raquo", 187], ["copy", 169], ["reg", 174], ["deg", 176], ["middot", 183], ["ndash", 8211], ["mdash", 8212],
  ["lsquo", 8216], ["rsquo", 8217], ["ldquo", 8220], ["rdquo", 8221], ["bull", 8226], ["hellip", 8230], ["trade", 8482],
  ["zwnj", 8204], ["zwj", 8205], ["lrm", 8206], ["rlm", 8207]]);
/** What a numeric reference to 0x80 to 0x9F stands for (the HTML rule Python's html.unescape follows). */
const WINDOWS_1252 = [0x20ac, 0x81, 0x201a, 0x0192, 0x201e, 0x2026, 0x2020, 0x2021, 0x02c6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8d, 0x017d, 0x8f,
  0x90, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014, 0x02dc, 0x2122, 0x0161, 0x203a, 0x0153, 0x9d, 0x017e, 0x0178];

function unescape(text: string): string {
  if (!text.includes("&")) return text;
  return text.replace(/&(?:#(\d+);?|#[xX]([0-9a-fA-F]+);?|([A-Za-z][A-Za-z0-9]*);)/g, (whole, decimal?: string, hex?: string, name?: string) => {
    if (name !== undefined) { const code = NAMED.get(name); return code === undefined ? whole : String.fromCodePoint(code); }
    const code = decimal !== undefined ? Number.parseInt(decimal, 10) : Number.parseInt(hex ?? "", 16);
    if (code >= 0x80 && code <= 0x9f) return String.fromCodePoint(WINDOWS_1252[code - 0x80] ?? 0xfffd);
    if (!Number.isFinite(code) || code === 0 || code > 0x10ffff || (code >= 0xd800 && code <= 0xdfff)) return String.fromCodePoint(0xfffd);
    return String.fromCodePoint(code);
  });
}

// MARK: - A page, as the seed tools' reader holds it

/** One element: where its tag opens, and where what is inside it begins and ends. */
export interface El { name: string; attrs: Map<string, string>; start: number; inner: number; innerEnd: number }
/** A page's elements in order, and what of it is not text (tags, comments, a script's inside) as pairs of from and to. */
export interface Page { html: string; all: El[]; cuts: number[] }

/** Elements that never hold anything, as the seed tools' reader knows them. */
const VOID = new Set(["area", "base", "basefont", "bgsound", "br", "col", "command", "embed", "frame", "hr", "image", "img", "input", "isindex",
  "keygen", "link", "menuitem", "meta", "nextid", "param", "source", "spacer", "track", "wbr"]);
// A start tag is read as Python's html.parser reads one, attribute by attribute: the site writes
// some attributes in single quotes around a title that holds an apostrophe, and only this reading
// comes out of such a tag where that parser does.
const START = /<([A-Za-z][^\t\n\r\f />]*)(?:\s|\/(?!>))*/y;
const ATTRIBUTE = /([^\s/>][^\s/=>]*)(\s*=+\s*('[^']*'|"[^"]*"|(?!['"])[^>\s]*))?(?:\s|\/(?!>))*/y;
const END = /<\/([A-Za-z][^\t\n\r\f />]*)[^>]*>/y;

/** Every element of the page in order. An end tag closes the nearest open element of its name with
 *  all that was opened inside it, and does nothing when none is open: the rule of the reader the
 *  seed tools use, so a row holds here exactly what it holds there. */
export function read(html: string): Page {
  const all: El[] = [], open: El[] = [], cuts: number[] = [];
  let at = 0;
  for (;;) {
    const lt = html.indexOf("<", at);
    if (lt < 0) break;
    const next = html.charCodeAt(lt + 1);
    if (html.startsWith("<!--", lt)) {
      const end = html.indexOf("-->", lt + 4);
      at = end < 0 ? html.length : end + 3;
      cuts.push(lt, at);
      continue;
    }
    if (next === 0x21 || next === 0x3f) {
      const end = html.indexOf(">", lt + 2);
      at = end < 0 ? html.length : end + 1;
      cuts.push(lt, at);
      continue;
    }
    if (next === 0x2f) {
      END.lastIndex = lt;
      const tag = END.exec(html);
      if (!tag) { at = lt + 1; continue; }
      at = END.lastIndex;
      cuts.push(lt, at);
      const name = (tag[1] ?? "").toLowerCase();
      let depth = open.length - 1;
      while (depth >= 0 && open[depth]?.name !== name) depth -= 1;
      if (depth >= 0) for (const closed of open.splice(depth)) closed.innerEnd = lt;
      continue;
    }
    START.lastIndex = lt;
    const tag = START.exec(html);
    if (!tag) { at = lt + 1; continue; }
    let to = START.lastIndex;
    const attrs = new Map<string, string>();
    for (;;) {
      // An attribute's name follows a space, a slash or a quote.
      const before = html.charCodeAt(to - 1);
      if (before !== 0x22 && before !== 0x27 && before !== 0x2f && !isSpace(html, to - 1)) break;
      ATTRIBUTE.lastIndex = to;
      const found = ATTRIBUTE.exec(html);
      if (!found) break;
      const raw = found[3] ?? "";
      const quoted = raw.length > 1 && (raw[0] === "'" || raw[0] === "\"") && raw[0] === raw[raw.length - 1];
      attrs.set((found[1] ?? "").toLowerCase(), found[2] === undefined ? "" : unescape(quoted ? raw.slice(1, -1) : raw));
      to = ATTRIBUTE.lastIndex;
    }
    const selfClosed = html.startsWith("/>", to);
    if (!selfClosed && html.charCodeAt(to) !== 0x3e) { at = lt + 1; continue; }
    at = to + (selfClosed ? 2 : 1);
    cuts.push(lt, at);
    const name = (tag[1] ?? "").toLowerCase();
    const el: El = { name, attrs, start: lt, inner: at, innerEnd: html.length };
    all.push(el);
    if (selfClosed || VOID.has(name)) { el.innerEnd = at; continue; }
    open.push(el);
    if (name === "script" || name === "style") {
      // What a script or a style holds is not read as tags, and is not text of the page.
      const end = name === "script" ? /<\/script/gi : /<\/style/gi;
      end.lastIndex = at;
      const close = end.exec(html)?.index ?? html.length;
      cuts.push(at, close);
      at = close;
    }
  }
  return { html, all, cuts };
}

export const within = (el: El, of: El) => el.start >= of.inner && el.start < of.innerEnd;
export const hasClass = (el: El, name: string) => (el.attrs.get("class") ?? "").split(/[ \t\n\f\r]+/).includes(name);

/** An element's text: each run of text between two tags trimmed, the runs joined by one space. */
export function textOf(page: Page, el: El): string {
  const { html, cuts } = page, runs: string[] = [];
  const take = (from: number, to: number) => {
    if (to <= from) return;
    const text = strip(unescape(html.slice(from, to)));
    if (text) runs.push(text);
  };
  let low = 0, high = cuts.length / 2;
  while (low < high) {
    const middle = (low + high) >> 1;
    if ((cuts[middle * 2 + 1] ?? 0) <= el.inner) low = middle + 1; else high = middle;
  }
  let from = el.inner;
  for (let index = low; index * 2 < cuts.length; index += 1) {
    const start = cuts[index * 2] ?? 0, end = cuts[index * 2 + 1] ?? 0;
    if (start >= el.innerEnd) break;
    take(from, start);
    from = Math.max(from, end);
  }
  take(from, el.innerEnd);
  return runs.join(" ");
}

const MONTHS = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];
const SITE_DATE = /^(\d{2})-([A-Za-z]{3})-(\d{4})$/;

/** "04-Oct-2026" as 2026-10-04; null when it is not a day of the calendar. */
export function siteDate(text: string): string | null {
  const parts = SITE_DATE.exec(text);
  if (!parts) return null;
  const day = Number(parts[1]), month = MONTHS.indexOf((parts[2] ?? "").toLowerCase()) + 1, year = Number(parts[3]);
  if (month < 1 || year < 1) return null;
  const real = new Date(Date.UTC(year, month - 1, day));
  if (real.getUTCFullYear() !== year || real.getUTCMonth() !== month - 1 || real.getUTCDate() !== day) return null;
  return `${parts[3]}-${String(month).padStart(2, "0")}-${parts[1]}`;
}

/** official_site.lecture_rows: the lectures of one /lectures/<year> page. A lecture's recordings and
 *  dates are read only from inside its own row. */
export function lectureRows(html: string): LectureRow[] {
  const page = read(html);
  const divs = page.all.filter(el => el.name === "div");
  const titleDivs = divs.filter(el => hasClass(el, "lecture-title")), dateDivs = divs.filter(el => hasClass(el, "lecture-date"));
  const anchors = page.all.filter(el => el.name === "a"), spans = page.all.filter(el => el.name === "span");
  const rows: LectureRow[] = [];
  for (const row of divs.filter(el => hasClass(el, "lectures-not-uploaded"))) {
    const links = anchors.filter(a => within(a, row));
    const title = links.find(a => a.attrs.has("data-id") && titleDivs.some(div => within(a, div)));
    const href = title?.attrs.get("href");
    if (!title || href === undefined) continue;
    const texts = spans.filter(span => within(span, row) && dateDivs.some(div => within(span, div))).map(span => textOf(page, span));
    const typed = (kind: string) => links.filter(a => a.attrs.get("data-linktype") === kind);
    const hrefs = (kind: string) => typed(kind).map(a => a.attrs.get("href")).filter((value): value is string => value !== undefined);
    const day = texts.find(text => SITE_DATE.test(text));
    rows.push({
      lectureID: title.attrs.get("data-id") ?? "",
      title: title.attrs.get("data-title") || textOf(page, title),
      href,
      date: day === undefined ? null : siteDate(day),
      speaker: texts.find(text => text.startsWith("By ")) ?? null,
      mp3: hrefs("audio-mp3"), wma: hrefs("audio-wma"), youtube: typed("youtube-link").length > 0,
    });
  }
  return rows;
}

/** official_site.listing_items: the items of one /video-lectures page. A video belongs to the item
 *  whose id its block carries, not to the item it stands beside. */
export function listingItems(html: string): ListingItem[] {
  const page = read(html);
  const divs = page.all.filter(el => el.name === "div"), spans = page.all.filter(el => el.name === "span" && hasClass(el, "margin-left-5"));
  const videos = new Map<string | undefined, string[]>();
  for (const block of divs) {
    const id = block.attrs.get("id");
    if (block.attrs.get("data-linktype") !== "youtube" || !id) continue;
    const key = block.attrs.get("data-id");
    videos.set(key, [...(videos.get(key) ?? []), id]);
  }
  const items: ListingItem[] = [];
  for (const link of page.all) {
    if (link.name !== "a" || link.attrs.get("data-linktype") !== "event-title") continue;
    const href = link.attrs.get("href");
    if (href === undefined) continue;
    let box: El | undefined;
    for (const div of divs) if (within(link, div) && (!box || div.start > box.start)) box = div;
    const holder = box;
    const texts = holder ? spans.filter(span => within(span, holder)).map(span => textOf(page, span)) : [];
    const day = texts.find(text => SITE_DATE.test(text));
    items.push({
      itemID: link.attrs.get("data-id") ?? null,
      title: link.attrs.get("data-title") || textOf(page, link),
      href,
      date: day === undefined ? null : siteDate(day),
      speaker: texts.find(text => text.startsWith("By ")) ?? null,
      youtube: [...new Set(videos.get(link.attrs.get("data-id")) ?? [])],
    });
  }
  return items;
}

/** official_site.youtube_ids: the videos a lecture's own page embeds, each once, in the page's order. */
export function youtubeIDs(html: string): string[] {
  const found = [...html.matchAll(/(?:youtube(?:-nocookie)?\.com\/(?:embed\/|watch\?v=)|youtu\.be\/)([A-Za-z0-9_-]{11})/g)].map(match => match[1] ?? "");
  return [...new Set(found)];
}

// MARK: - An item, as the seed tools build it

// import_missing_lectures.TITLE_WORDS: slips that recur across a series. (Its TITLE_FIXES name ten
// lectures of 2005 to 2014 by number; the platform reads only the current year's list.)
const TITLE_WORDS: ReadonlyArray<readonly [string, string]> = [
  ["سورۃ ال عمران", "سورۃ آل عمران"],
  ["سورۃالاعراف", "سورۃ الاعراف"],
];

/** import_missing_lectures.clean_title: the site's own words in canonical form. Nothing is reworded. */
export function lectureTitle(raw: string): string {
  let title = canonicalText(raw);
  for (const [slip, right] of TITLE_WORDS) title = title.split(slip).join(right);
  return title.replace(/(نمبر)(\p{Nd})/gu, "$1 $2").replace(/(\p{Nd})(تا)/gu, "$1 $2");
}

const DECODER = new TextDecoder("utf-8"), ENCODER = new TextEncoder();

/** Python's unquote: runs of %XX read as UTF-8, a broken one as U+FFFD, anything else left. */
function unquote(text: string): string {
  return text.replace(/(?:%[0-9A-Fa-f]{2})+/g, run => {
    const bytes = new Uint8Array(run.length / 3);
    for (let at = 0; at < bytes.length; at += 1) bytes[at] = Number.parseInt(run.slice(at * 3 + 1, at * 3 + 3), 16);
    return DECODER.decode(bytes);
  });
}

/** schema.slug_from_url: an item's id is its page's address without the site: lowercased, every run
 *  of anything but a to z and 0 to 9 one hyphen, the extension dropped. */
export function slugFromURL(url: string): string {
  let rest = url;
  const hash = rest.indexOf("#");
  if (hash >= 0) rest = rest.slice(0, hash);
  const query = rest.indexOf("?");
  if (query >= 0) rest = rest.slice(0, query);
  const scheme = /^[A-Za-z][A-Za-z0-9+.-]*:/.exec(rest);
  if (scheme) rest = rest.slice(scheme[0].length);
  if (rest.startsWith("//")) { const slash = rest.indexOf("/", 2); rest = slash < 0 ? "" : rest.slice(slash); }
  // Python's urlparse takes ";parameters" off the last part of the path.
  const parameters = rest.indexOf(";", Math.max(rest.lastIndexOf("/"), 0));
  if (parameters >= 0) rest = rest.slice(0, parameters);
  const path = unquote(rest).replace(/\.(html?|pdf|mp3|wma|php|aspx?)$/i, "");
  return path.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "") || "item";
}

const URL_SAFE = new Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.-~:/?#[]@!$&'()*+,;=%");

/** official_site.encode_url: spaces and letters outside ASCII percent-encoded, an address's own marks kept. */
export function encodeURL(url: string): string {
  let out = "";
  for (const char of url) {
    if (URL_SAFE.has(char)) { out += char; continue; }
    for (const byte of ENCODER.encode(char)) out += `%${byte.toString(16).toUpperCase().padStart(2, "0")}`;
  }
  return out;
}

const ESCAPE = `${String.fromCharCode(92)}u`;

/** schema.canonical_json for an item: keys in order, no spaces, everything outside ASCII escaped. */
export function canonicalJSON(item: MediaItem): string {
  const parts = Object.keys(item).sort().map(key => {
    const value = item[key];
    const plain = JSON.stringify(typeof value === "number" ? value : String(value));
    let out = "";
    for (let at = 0; at < plain.length; at += 1) {
      const code = plain.charCodeAt(at);
      out += code > 0x7e ? ESCAPE + code.toString(16).padStart(4, "0") : plain[at];
    }
    return `${JSON.stringify(key)}:${out}`;
  });
  return `{${parts.join(",")}}`;
}

/** schema.checksum_for: SHA-256 of the item without its checksum. */
export async function checksumFor(item: MediaItem): Promise<string> {
  const { checksum: _checksum, curated: _curated, ...content } = item;
  return sha256(canonicalJSON(content));
}

/** The item with its keys in order and its checksum, as the seed tools write a new row. */
async function sealed(item: MediaItem): Promise<MediaItem> {
  const whole: MediaItem = { ...item, checksum: await checksumFor(item) };
  return Object.fromEntries(Object.keys(whole).sort().map(key => [key, whole[key] as string | number]));
}

/** What a lecture's item is built from: a row of the year's list, or (for a lecture the list gives only as WMA) its item on the video list. */
interface Source { lectureID: string; title: string; href: string; date: string | null; speaker: string | null }

function common(source: Source, keep?: string): MediaItem | null {
  const title = lectureTitle(source.title);
  if (source.date === null || !title) return null;
  return {
    id: keep ?? slugFromURL(source.href), title, language: "ur",
    ...(source.speaker === null ? {} : { speaker: source.speaker }),
    date: `${source.date}T00:00:00Z`, sourceUrl: source.href,
    year: Number(source.date.slice(0, 4)), month: Number(source.date.slice(5, 7)),
    rightsStatus: "permissionConfirmed",
  };
}

/** The recording of a row an app plays: the one in the lecture's own folder, as the seed keeps it. */
export function ownRecording(row: LectureRow): string | null {
  const first = row.mp3.find(url => url.includes(`/uploads/${row.lectureID}/`)) ?? row.mp3[0];
  return first === undefined ? null : encodeURL(first);
}

/** import_missing_lectures: a lecture with an MP3, with the video the site pairs with it when there is one. */
export async function audioItem(row: LectureRow, video?: string, keep?: string): Promise<MediaItem | null> {
  const base = common(row, keep), recording = ownRecording(row);
  if (!base || recording === null) return null;
  return sealed({ ...base, category: "audioLectures", mediaType: "audio", streamUrl: recording, downloadUrl: recording, ...(video ? { youtubeId: video } : {}) });
}

/** import_video_archives: a lecture whose only playable form is a video, under Video Lectures. */
export async function videoItem(source: Source, video: string, keep?: string): Promise<MediaItem | null> {
  const base = common(source, keep);
  return base ? sealed({ ...base, category: "videoLectures", mediaType: "youtube", youtubeId: video }) : null;
}

// MARK: - Gathering

/** What the last gathering did, kept in content_settings['media:read']. */
export interface ReadState {
  at?: string; ok?: boolean; error?: string;
  /** Lectures the lists held from GATHER_FROM on; those added and replaced; those still waiting their turn. */
  rows?: number; added?: number; replaced?: number; waiting?: number;
  note?: string;
  /** Lecture number to the video the site shows for it that was not taken, so YouTube is not asked again. */
  refused?: Record<string, string>;
}

/** The daily Zikr recordings are not lectures (the apps know one by the same words in its title:
 *  ZikrHomeViewModel.isZikrRecording). The site's lists do not hold them; were one ever to, as a
 *  lecture or as the video beside one, it stays out. */
const isZikrRecording = (title: string) => /online\s+zikr/i.test(title);

/** A video's own title that carries a date, and not the lecture's: the site has shown a neighbour's
 *  video beside a lecture before (import_video_archives.WRONG_VIDEO). A title with no date says nothing. */
export function namesAnotherDay(title: string, date: string): boolean {
  const year = Number(date.slice(0, 4)), month = Number(date.slice(5, 7)), day = Number(date.slice(8, 10));
  const dates = [...title.matchAll(/(?<!\d)(\d{1,2})[-./](\d{1,2})[-./](\d{4}|\d{2})(?!\d)/g)];
  return dates.length > 0 && !dates.some(found => Number(found[1]) === day && Number(found[2]) === month
    && (Number(found[3]) === year || Number(found[3]) === year % 100));
}

/** The video id of a block on the video list: the site sometimes leaves "&t=9s" after it. */
function videoID(raw: string | undefined): string | null {
  return /^([A-Za-z0-9_-]{11})(?:[&?#].*)?$/.exec(raw ?? "")?.[1] ?? null;
}

/** An address of the Silsila's own site. The platform asks no other for a page or for a recording. */
const onSite = (url: string) => url.startsWith(`${SITE}/`);

/** A page of the site: its status and, when it answered 200, its text. Status 0 when it did not answer at all. */
export async function page(path: string): Promise<{ status: number; text: string }> {
  const url = path.startsWith("/") ? `${SITE}${path}` : path;
  if (!onSite(url)) return { status: 0, text: "" };
  try {
    const response = await fetch(url, { headers: { "user-agent": USER_AGENT }, signal: AbortSignal.timeout(TIMEOUT_MS) });
    return { status: response.status, text: response.status === 200 ? await response.text() : "" };
  } catch { return { status: 0, text: "" }; }
}

/** official_site.sniff_audio: the address answers, and its first bytes are an MP3's (or MP4 audio's).
 *  Only the first bytes are read, whatever the site sends. */
async function answersWithAudio(url: string): Promise<boolean> {
  if (!onSite(url)) return false;
  try {
    const response = await fetch(url, { headers: { "user-agent": USER_AGENT, range: "bytes=0-2047" }, signal: AbortSignal.timeout(SHORT_TIMEOUT_MS) });
    if ((response.status !== 200 && response.status !== 206) || !response.body) return false;
    const reader = response.body.getReader();
    const head = new Uint8Array(8);
    let held = 0;
    while (held < head.length) {
      const { done, value } = await reader.read();
      if (done || !value) break;
      head.set(value.subarray(0, head.length - held), held);
      held += Math.min(value.length, head.length - held);
    }
    await reader.cancel().catch(() => undefined);
    if (held >= 3 && head[0] === 0x49 && head[1] === 0x44 && head[2] === 0x33) return true;
    if (held >= 2 && head[0] === 0xff && ((head[1] ?? 0) & 0xe0) === 0xe0) return true;
    return held >= 8 && head[4] === 0x66 && head[5] === 0x74 && head[6] === 0x79 && head[7] === 0x70;
  } catch { return false; }
}

/** official_site.youtube_playable, and the video's own title: "yes" when YouTube answers for a public
 *  video that can be embedded, whose title does not name another day and is not a Zikr recording's;
 *  "no" when it never will; "later" when YouTube could not be asked. */
async function videoStands(video: string, date: string): Promise<"yes" | "no" | "later"> {
  try {
    const response = await fetch(`https://www.youtube.com/oembed?format=json&url=${encodeURIComponent(`https://www.youtube.com/watch?v=${video}`)}`,
      { headers: { "user-agent": USER_AGENT, accept: "application/json" }, signal: AbortSignal.timeout(SHORT_TIMEOUT_MS) });
    // Private, removed, not to be embedded, or no such video: YouTube's own word. Anything else is YouTube not answering.
    if (response.status >= 400 && response.status < 500 && response.status !== 408 && response.status !== 429) return "no";
    if (response.status !== 200) return "later";
    const answer = await response.json<{ title?: unknown }>();
    return typeof answer.title === "string" && (isZikrRecording(answer.title) || namesAnotherDay(answer.title, date)) ? "no" : "yes";
  } catch { return "later"; }
}

export async function setting(env: Env, key: string): Promise<string | null> {
  return (await env.DB.prepare("SELECT value FROM content_settings WHERE key=?").bind(key).first<{ value: string }>())?.value ?? null;
}

export const keep = (env: Env, key: string, value: string, at: string) =>
  env.DB.prepare("INSERT INTO content_settings(key,value,updated_at) VALUES(?,?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value,updated_at=excluded.updated_at").bind(key, value, at);

/** What the last gathering did; an empty record before the first. */
export async function lecturesRead(env: Env): Promise<ReadState> {
  try {
    const state: unknown = JSON.parse((await setting(env, READ)) ?? "{}");
    return state && typeof state === "object" && !Array.isArray(state) ? state as ReadState : {};
  } catch { return {}; }
}

function parsed(text: string | undefined): MediaItem | null {
  try {
    const item: unknown = JSON.parse(text ?? "");
    return item && typeof item === "object" && !Array.isArray(item) && typeof (item as MediaItem).id === "string" ? item as MediaItem : null;
  } catch { return null; }
}

function due(state: ReadState, now: Date): boolean {
  const last = Date.parse(state.at ?? "");
  if (!Number.isFinite(last)) return true;
  // Sooner only after a gathering that itself brought lectures in and left others waiting: one that
  // could bring in nothing waits the full time, whatever is waiting, so the site is never asked
  // every quarter of an hour for something it will not give.
  const moving = state.ok === true && (state.waiting ?? 0) > 0 && (state.added ?? 0) + (state.replaced ?? 0) > 0;
  return now.getTime() - last >= (moving ? WAITING_MS : EVERY_MS);
}

interface Kept { id: string; site_id: string | null; item_json: string; origin: string }

/** The week a moment falls in, Monday to Sunday (UTC), as a number; NaN for no moment. */
const weekOf = (moment: string | undefined) => Math.floor((Date.parse(moment ?? "") / 86_400_000 + 3) / 7);

/** One reading of the site. It only adds and replaces: a lecture that has left the site's list stays,
 *  `shown` is never changed, and a row that did not come from the site is never touched. */
async function gather(env: Env, now: Date, before: ReadState): Promise<ReadState> {
  const at = now.toISOString(), notes: string[] = [];
  // The year's list; in January and February last year's as well (a December lecture is often put up late).
  const year = now.getUTCFullYear();
  const years = now.getUTCMonth() < 2 ? [year, year - 1] : [year];
  const seen = new Map<string, LectureRow>();
  let answered = 0;
  for (const each of years) {
    const list = await page(`/lectures/${each}`);
    if (list.status !== 200) { notes.push(list.status ? `/lectures/${each} answered ${list.status}` : `/lectures/${each} did not answer`); continue; }
    answered += 1;
    const found = lectureRows(list.text);
    if (!found.length) notes.push(`/lectures/${each} held no lectures`);
    for (const row of found) if (!seen.has(row.lectureID)) seen.set(row.lectureID, row);
  }
  // A site that does not answer, and a page with no lectures on it at all, are a reading that failed.
  if (!answered || !seen.size) throw new Error(notes.join("; "));

  const rows = [...seen.values()]
    .filter(row => /^\d{1,9}$/.test(row.lectureID) && onSite(row.href) && row.date !== null && row.date >= GATHER_FROM && !isZikrRecording(row.title))
    .sort((a, b) => (a.date ?? "") < (b.date ?? "") ? 1 : (a.date ?? "") > (b.date ?? "") ? -1 : Number(b.lectureID) - Number(a.lectureID));
  const done = (state: ReadState): ReadState => notes.length ? { ...state, note: notes.join("; ") } : state;
  // A list with nothing on it from GATHER_FROM on changes nothing but the record of the reading.
  if (!rows.length) {
    const state = done({ at, ok: true, rows: 0, added: 0, replaced: 0, waiting: 0, refused: {} });
    await keep(env, READ, JSON.stringify(state), at).run();
    return state;
  }

  const kept = (await env.DB.prepare("SELECT id,site_id,item_json,origin FROM media_feed_items").all<Kept>()).results ?? [];
  const bySite = new Map(kept.filter(row => row.site_id !== null).map(row => [row.site_id as string, row]));
  const ids = new Set(kept.map(row => row.id));
  const old = (row: LectureRow) => parsed(bySite.get(row.lectureID)?.item_json);
  const oldVideo = (row: LectureRow) => { const video = old(row)?.youtubeId; return typeof video === "string" && video ? video : undefined; };
  // A video that was not taken is remembered while its lecture is on the list without one, so YouTube
  // is asked about it once and not at every reading; and forgotten with the week, so a video that was
  // private, or whose title has been put right, is asked about again.
  const refused: Record<string, string> = {};
  if (weekOf(before.at) === weekOf(at)) {
    for (const row of rows) { const video = before.refused?.[row.lectureID]; if (typeof video === "string" && !oldVideo(row)) refused[row.lectureID] = video; }
  }

  // The videos. The year's list says which lectures have one; the site's video list says which.
  const horizon = new Date(now.getTime() - PAIRING_DAYS * 86_400_000).toISOString().slice(0, 10);
  const wanting = rows.filter(row => row.youtube && !oldVideo(row) && (bySite.get(row.lectureID)?.origin ?? "site") === "site"
    && (!row.mp3.length || !bySite.has(row.lectureID) || (row.date ?? "") >= horizon));
  const listed = new Map<string, ListingItem>();
  for (let number = 1; wanting.length && number <= LISTING_PAGES; number += 1) {
    const list = await page(`/video-lectures/page/${number}`);
    if (list.status !== 200) { notes.push(list.status ? `/video-lectures/page/${number} answered ${list.status}` : `/video-lectures/page/${number} did not answer`); break; }
    const items = listingItems(list.text);
    for (const item of items) if (item.itemID !== null && !listed.has(item.itemID)) listed.set(item.itemID, item);
    if (!items.length || wanting.every(row => listed.has(row.lectureID))) break;
  }
  const videos = new Map<string, string>(), unasked: string[] = [];
  let asked = 0, waiting = 0;
  for (const row of wanting) {
    const entry = listed.get(row.lectureID);
    let video = entry && entry.date !== null && entry.youtube.length === 1 ? videoID(entry.youtube[0]) : null;
    // import_missing_lectures: a lecture the list gives only as a video takes the one video its own
    // page embeds. That page is read only when the video list does not settle it.
    const videoOnly = !row.mp3.length && !row.wma.length;
    if (video === null && !videoOnly) continue;
    if (video !== null && refused[row.lectureID] === video) continue;
    if (asked >= VIDEOS_PER_READ) { waiting += 1; continue; }
    asked += 1;
    if (video === null) {
      const own = await page(row.href);
      const found = own.status === 200 ? youtubeIDs(own.text) : [];
      video = found.length === 1 ? found[0] ?? null : null;
      if (video === null || refused[row.lectureID] === video) continue;
    }
    const verdict = await videoStands(video, row.date ?? "");
    if (verdict === "yes") { videos.set(row.lectureID, video); delete refused[row.lectureID]; }
    else if (verdict === "no") refused[row.lectureID] = video;
    else unasked.push(row.lectureID);
  }
  if (unasked.length) notes.push(`YouTube could not be asked about the video of ${unasked.join(", ")}`);

  // The items. Newest first, so the lecture a reader is waiting for is never behind an older one.
  const writes: D1PreparedStatement[] = [], silent: string[] = [];
  let added = 0, replaced = 0, files = 0;
  for (const row of rows) {
    const mine = bySite.get(row.lectureID);
    if (mine && mine.origin !== "site") continue;
    const was = old(row), video = oldVideo(row) ?? videos.get(row.lectureID);
    let item: MediaItem | null = null;
    if (row.mp3.length) item = await audioItem(row, video, mine?.id);
    else if (row.youtube && video) {
      // A lecture the list gives as WMA and a video is built from its item on the video list
      // (import_video_archives); one it gives as a video alone, from its row (import_missing_lectures).
      const entry = listed.get(row.lectureID);
      const source: Source | null = row.wma.length ? (entry ? { ...entry, lectureID: row.lectureID } : null) : row;
      item = source ? await videoItem(source, video, mine?.id) : null;
    }
    if (!item || typeof item.id !== "string" || typeof item.date !== "string") continue;
    const recording = item.mediaType === "audio" ? String(item.streamUrl) : null;
    if (!mine) {
      if (ids.has(item.id)) continue;
      if (added >= ROWS_PER_READ || (recording !== null && files >= FILES_PER_READ)) { waiting += 1; continue; }
      if (recording !== null) { files += 1; if (!(await answersWithAudio(recording))) { silent.push(row.lectureID); continue; } }
      writes.push(env.DB.prepare("INSERT INTO media_feed_items(id,site_id,item_json,lecture_date,shown,origin,first_seen_at,updated_at) VALUES(?,?,?,?,1,'site',?,?)")
        .bind(item.id, row.lectureID, JSON.stringify(item), item.date, at, at));
      ids.add(item.id);
      added += 1;
    } else if (!was || canonicalJSON(item) !== canonicalJSON(was)) {
      if (recording !== null && recording !== was?.streamUrl) {
        if (files >= FILES_PER_READ) { waiting += 1; continue; }
        files += 1;
        if (!(await answersWithAudio(recording))) { silent.push(row.lectureID); continue; }
      }
      writes.push(env.DB.prepare("UPDATE media_feed_items SET item_json=?,lecture_date=?,updated_at=? WHERE id=? AND origin='site'")
        .bind(JSON.stringify(item), item.date, at, mine.id));
      replaced += 1;
    }
  }

  // A lecture whose recording does not answer as audio is left for the next reading, and said here.
  if (silent.length) notes.push(`no audio at the recording of ${silent.join(", ")}`);
  const state = done({ at, ok: true, rows: rows.length, added, replaced, waiting, refused });
  // The revision is raised once, in the batch of the changes it stands for, numbered by the clock as the pools' is.
  if (writes.length) writes.push(
    env.DB.prepare("INSERT OR IGNORE INTO content_settings(key,value,updated_at) VALUES(?,'0',?)").bind(REVISION, at),
    env.DB.prepare("UPDATE content_settings SET value=CAST(MAX(CAST(value AS INTEGER),?)+1 AS TEXT),updated_at=? WHERE key=?").bind(revisionFloor(now), at, REVISION),
  );
  writes.push(keep(env, READ, JSON.stringify(state), at));
  await env.DB.batch(writes);
  return state;
}

/** The timer's hook. It reads the site only when a reading is due (six hours after the last; the
 *  timer's next visit after one that brought lectures in and left others waiting), and never throws:
 *  a reading that fails changes nothing but the record of what happened. */
export async function gatherLecturesIfDue(env: Env, now = new Date()): Promise<ReadState | null> {
  try {
    const before = await lecturesRead(env);
    if (!due(before, now)) return null;
    const at = now.toISOString();
    // The time is taken first, and nothing is left waiting: a reading that is cut short is not started
    // again at the timer's next visit.
    await keep(env, READ, JSON.stringify({ ...before, at, waiting: 0 }), at).run();
    try {
      return await gather(env, now, before);
    } catch (error) {
      const message = (error instanceof Error ? error.message : String(error)).slice(0, 300);
      const failed: ReadState = { at, ok: false, error: message, ...(before.refused ? { refused: before.refused } : {}) };
      await keep(env, READ, JSON.stringify(failed), at).run();
      console.error(`lectures read failed: ${message}`);
      return failed;
    }
  } catch (error) {
    console.error("lectures read could not start", error instanceof Error ? error.message : "unknown error");
    return null;
  }
}

// MARK: - The public feed

/** GET /v1/content/media?since= - public: every shown lecture, newest first, each as the seed holds a
 *  row; or `unchanged` when the app already holds this revision. */
export async function mediaFeed(env: Env, url: URL): Promise<Response> {
  const since = Number(url.searchParams.get("since") ?? 0);
  if (!Number.isInteger(since) || since < 0) return json({ error: "Invalid revision" }, { status: 400 });
  const headers = { "content-type": "application/json; charset=utf-8", "cache-control": "public, max-age=60", "x-content-type-options": "nosniff" };
  // The revision is read before the items: an answer may then hold a change newer than its number
  // (the app asks again and gets it again), never a number newer than what it holds.
  const value = Number((await setting(env, REVISION)) ?? 0);
  const revision = Number.isInteger(value) && value > 0 ? value : 0;
  if (since > 0 && since === revision) return new Response(JSON.stringify({ revision, unchanged: true }), { headers });
  const rows = await env.DB.prepare("SELECT item_json FROM media_feed_items WHERE shown=1 ORDER BY lecture_date DESC,id DESC").all<{ item_json: string }>();
  const items = (rows.results ?? []).map(row => parsed(row.item_json)).filter((item): item is MediaItem => item !== null);
  return new Response(JSON.stringify({ revision, items }), { headers });
}
