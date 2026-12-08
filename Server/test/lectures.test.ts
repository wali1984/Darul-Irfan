/// <reference types="node" />
// The lectures feed (owner 2026-12-08: "Recent Bayans audio and video lectures
// are not being updated which needs to be fixed"). The platform gathers the
// Silsila's lectures from its site and every app asks it. pw/MEDIA_FEED_CONTRACT.md.
//
// fixtures/lectures-2026.html and fixtures/video-lectures-1.html are the site's
// own pages of 2026-12-08, whole. fixtures/lectures-2026.json holds what the
// seed tools read from them, the seed's rows for the same lectures, and a few
// short pieces of markup with the seed tools' reading of each. All of it is
// written by Tools/Content/lecture_feed_fixtures.py.
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import worker from "../src/index";
import type { Env } from "../src/contracts";
import { revisionFloor } from "../src/content";
import { GATHER_FROM, audioItem, checksumFor, gatherLecturesIfDue, lectureRows, lecturesRead, listingItems, namesAnotherDay, videoItem,
  type LectureRow, type ListingItem, type MediaItem, type ReadState } from "../src/lectures";
import { sqliteD1 } from "./sqlite-d1";

// Cloudflare Access is verified in access.test.ts; here it answers with a staff address.
vi.mock("../src/access", () => ({ authenticatedActor: async () => "editor@example.com" }));

// MARK: - The saved pages

const FIXTURES = join(__dirname, "fixtures");
const fixture = (name: string) => new TextDecoder("utf-8").decode(readFileSync(join(FIXTURES, name)));
const YEAR_PAGE = fixture("lectures-2026.html"), VIDEO_LIST = fixture("video-lectures-1.html");
interface Piece { name: string; html: string; rows: LectureRow[]; listing: ListingItem[] }
const RECORD = JSON.parse(fixture("lectures-2026.json")) as { rows: LectureRow[]; listing: ListingItem[]; seed: MediaItem[]; pieces: Piece[] };
/** A lecture's number on the site, from its page's address. */
const lectureNumber = (item: MediaItem) => /\/lectures?\/(\d+)\//.exec(String(item.sourceUrl))?.[1] ?? "";
const SEED = new Map(RECORD.seed.map(item => [lectureNumber(item), item]));
const held = (number: string): MediaItem => {
  const item = SEED.get(number);
  if (!item) throw new Error(`lecture ${number} is not in the seed's rows of the fixture`);
  return item;
};

/** Every lecture of the saved list whose item, built from the site's page as it stood on 2026-12-08,
 *  is not the seed's row, with the keys that differ. All the others are equal, key for key. */
const EXPLAINED: Record<string, string[]> = {
  // The site has since put the date into these pages' addresses. The seed keeps the id it gave each lecture first.
  "3725": ["checksum", "id"],
  "4141": ["checksum", "id"],
  // The same, and the seed's title is put right (the site writes "الرسول" where the seed has "رسول").
  "3835": ["checksum", "id", "title"],
  // The seed's title is put right in its spacing. Its checksum is still the one of the site's spelling.
  "3980": ["title"],
  "4207": ["title"],
  "4214": ["title"],
  // The same, on a row whose checksum was computed after it.
  "4287": ["checksum", "title"],
};

/** The item the platform builds for a row of the saved list, with the video the seed holds for the lecture. */
async function built(row: LectureRow): Promise<MediaItem> {
  const video = held(row.lectureID).youtubeId;
  const item = row.mp3.length ? await audioItem(row, typeof video === "string" ? video : undefined) : await videoItem(row, String(video));
  if (!item) throw new Error(`no item for lecture ${row.lectureID}`);
  return item;
}

describe("The site's pages, read as the seed tools read them", () => {
  it("reads the saved list of the year as official_site.lecture_rows does, row for row", () => {
    const rows = lectureRows(YEAR_PAGE);
    expect(rows).toHaveLength(74);
    expect(rows).toEqual(RECORD.rows);
  });

  it("reads the saved first page of the video list as official_site.listing_items does", () => {
    const items = listingItems(VIDEO_LIST);
    expect(items).toHaveLength(10);
    expect(items).toEqual(RECORD.listing);
  });

  it("reads markup that is easy to read wrongly as they do", () => {
    // A title that opens with a quotation mark; an apostrophe inside single quotes; references,
    // a lecture inside a comment, one inside a script, and a time after a video's id.
    expect(RECORD.pieces.map(piece => [piece.rows.length, piece.listing.length])).toEqual([[3, 0], [0, 3], [2, 1]]);
    for (const piece of RECORD.pieces) {
      expect(lectureRows(piece.html), piece.name).toEqual(piece.rows);
      expect(listingItems(piece.html), piece.name).toEqual(piece.listing);
    }
  });
});

describe("A lecture's item, built as the seed tools build it", () => {
  it("computes a row's checksum as schema.checksum_for does", async () => {
    const stale: string[] = [];
    for (const item of RECORD.seed) if (await checksumFor(item) !== item.checksum) stale.push(lectureNumber(item));
    // Seventy of the seventy-four rows carry the checksum of what they hold. These four were put
    // right in the seed after their checksum was computed (EXPLAINED).
    expect(stale.sort()).toEqual(["3835", "3980", "4207", "4214"]);
  });

  it("builds, for every lecture of the saved list, the row the seed holds: key for key, checksum included", async () => {
    const different: Record<string, string[]> = {};
    for (const row of RECORD.rows) {
      const mine = await built(row), seed = held(row.lectureID);
      const keys = [...new Set([...Object.keys(mine), ...Object.keys(seed)])].sort();
      const differing = keys.filter(key => mine[key] !== seed[key]);
      if (differing.length) different[row.lectureID] = differing;
    }
    expect(different).toEqual(EXPLAINED);
  });

  it("differs from the seed only where the seed was put right or the site renamed a page", async () => {
    const spaceless = (text: unknown) => String(text).replace(/\s+/g, "");
    for (const [number, keys] of Object.entries(EXPLAINED)) {
      const row = RECORD.rows.find(each => each.lectureID === number);
      if (!row) throw new Error(`lecture ${number} is not on the saved list`);
      const mine = await built(row), seed = held(number);
      if (keys.includes("id")) {
        // The seed's id is the page's address before the site put the date into it.
        expect(seed.id, number).toBe(String(mine.id).replace(/^(lecture-\d+)-\d{4}-\d{2}-\d{2}-/, "$1-"));
        // No such lecture is gathered: all three are older than the lectures the platform gathers.
        expect((row.date ?? "") < GATHER_FROM, number).toBe(true);
      }
      if (keys.includes("title")) {
        if (number === "3835") expect(String(mine.title).replace("الرسول", "رسول"), number).toBe(seed.title);
        else {
          expect(mine.title, number).not.toBe(seed.title);
          expect(spaceless(mine.title), number).toBe(spaceless(seed.title));
        }
      }
      // With the seed's own id and title, the item is the seed's row but for the checksum of a row put right later.
      const same = await audioItem({ ...row, title: String(seed.title) }, typeof seed.youtubeId === "string" ? seed.youtubeId : undefined, String(seed.id));
      expect({ ...same, checksum: seed.checksum }, number).toEqual(seed);
      expect(same?.checksum === seed.checksum, number).toBe(number === "3725" || number === "4141" || number === "4287");
    }
  });

  it("pairs each lecture of the video list's first page with the video the seed holds for it", () => {
    expect(RECORD.listing.map(item => item.youtube)).toEqual(RECORD.listing.map(item => [held(item.itemID ?? "").youtubeId]));
  });

  it("refuses a video whose own title names another day, and says nothing against one that names none", () => {
    expect(namesAnotherDay("Jumma Bayan 27-11-2026", "2026-12-04")).toBe(true);
    expect(namesAnotherDay("Jumma Bayan | 3.12.26 | Dar ul Irfan", "2026-12-04")).toBe(true);
    for (const title of ["Jumma Bayan 04-12-2026", "Jumma Bayan 04-12-26", "Bayan (4/12/2026)", "04.12.26 Jumma", "Mahana Ijtima 27-11-26 & 04-12-26",
      "Jumma Bayan", "Almurshed.Tv Ep 182", "Salana Ijtima 2026", "Ramzan 1447"]) expect(namesAnotherDay(title, "2026-12-04"), title).toBe(false);
  });
});

// MARK: - A stand-in for the site and for YouTube

const SITE = "https://www.naqshbandiaowaisiah.org";
const SHEIKH = "By Sheikh-e-Silsila Naqshbandia Owaisiah Hazrat Ameer Abdul Qadeer Awan (MZA)";
const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
/** 2026-10-04 as the site writes a day: 04-Oct-2026. */
const siteDay = (date: string) => `${date.slice(8, 10)}-${MONTHS[Number(date.slice(5, 7)) - 1]}-${date.slice(0, 4)}`;

/** A lecture as the tests' own pages show it: with an MP3 unless `mp3` is false. */
interface Lecture { n: number; date: string; title?: string; slug?: string; file?: string; mp3?: boolean; wma?: boolean; video?: boolean }
const titleOf = (lecture: Lecture) => lecture.title ?? `بیان ${lecture.n}`;
const slugOf = (lecture: Lecture) => lecture.slug ?? `${lecture.date}-bayan-${lecture.n}`;
const address = (lecture: Lecture) => `${SITE}/lecture/${lecture.n}/${slugOf(lecture)}.html`;
const recording = (lecture: Lecture) => `${SITE}/uploads/${lecture.n}/${lecture.file ?? `${lecture.date}.mp3`}`;
const idOf = (lecture: Lecture) => `lecture-${lecture.n}-${slugOf(lecture)}`;

/** A year's list in the site's own markup (the shape of fixtures/lectures-2026.html). */
function yearPage(lectures: Lecture[]): string {
  const row = (lecture: Lecture) => {
    const marks = `data-source="audio-lecture-page" data-title="${titleOf(lecture)}" data-id="${lecture.n}" class="custom-links"`;
    return `<div class="lectures-not-uploaded"><div class="col-md-12 lecture-title"><a data-linktype="title" ${marks} href="${address(lecture)}"><span class="lecture-urdu-heading">${titleOf(lecture)}</span></a></div>
      <div class="icon-user theme-color col-md-12 lecture-date hidden-xs hidden-sm">
        <span class="margin-left-5 font-family hidden-xs hidden-sm">${SHEIKH}</span>
      </div>
      <div class="icon-calendar theme-color col-md-12 lecture-date hidden-xs hidden-sm margin-left-5" style="margin-top:0px">
        <span class="margin-left-5 font-family hidden-xs hidden-sm">${siteDay(lecture.date)}</span>
      </div>`
      + (lecture.mp3 === false ? "" : `<div class="col-md-9 lecture-audio"><a download="${slugOf(lecture)}.mp3" data-linktype="audio-mp3" ${marks} href="${recording(lecture)}">Download (mp3)</a></div>`)
      + (lecture.video ? `<div class="col-md-9 lecture-audio-icons"><a data-linktype="youtube-link" ${marks} href="${address(lecture)}">YouTube Video (click to view)</a></div>` : "")
      + (lecture.wma ? `<div class="col-md-9 lecture-audio"><a data-linktype="audio-wma" ${marks} href="${SITE}/uploads/${lecture.n}/${lecture.date}.wma">Download (wma)</a></div>` : "")
      + "</div>";
  };
  return `<!DOCTYPE html><html><body><div class="tab-content">${lectures.map(row).join("\n")}</div></body></html>`;
}

/** A page of the video list in the site's own markup (the shape of fixtures/video-lectures-1.html). */
function videoList(entries: Array<{ lecture: Lecture; videos: string[]; title?: string }>): string {
  const item = (entry: { lecture: Lecture; videos: string[]; title?: string }) => {
    const { lecture, videos } = entry, title = entry.title ?? titleOf(lecture);
    return `<hr><div><h2 class="listing-urdu-heading" ><a data-source="event-listing-page" data-linktype="event-title" data-title="${title}" data-id="${lecture.n}" href="${address(lecture)}">${title}</a></h2>
      <p><span class="icon-user theme-color hidden-xs hidden-sm"></span><span class="margin-left-5 hidden-xs hidden-sm">${SHEIKH}</span></p>
      <p><span class="icon-calendar theme-color hidden-xs hidden-sm margin-left-5"></span><span class="margin-left-5 hidden-xs hidden-sm">${siteDay(lecture.date)}</span></p>
      <div class='margin-25'>${videos.map(video => `<div><div data-linktype='youtube' data-id='${lecture.n}' class='youtube' id='${video}' data-link='https://www.youtube.com/embed/${video}'><span class='youtubeBtn'></span></div></div>`).join("")}</div></div>`;
  };
  return `<!DOCTYPE html><html><body>${entries.map(item).join("\n")}</body></html>`;
}

/** A lecture's own page, with the videos it embeds. */
const ownPage = (videos: string[]) => `<!DOCTYPE html><html><body>${videos.map(video => `<iframe src="https://www.youtube.com/embed/${video}"></iframe>`).join("")}</body></html>`;

interface Asked { url: string; agent: string | null; range: string | null }
interface World {
  /** A path of the site to its page, or to the status it answers with. A path not named answers 404. */
  pages: Record<string, string | number>;
  /** A video to its own title on YouTube, or to the status YouTube answers with. A video not named has a title that names no day. */
  videos: Record<string, string | number>;
  /** A recording's address to what stands there instead of audio: a page of text, or a status. */
  files: Record<string, "page" | number>;
  /** No recording answers with audio. */
  silent: boolean;
  /** The site does not answer at all. */
  down: boolean;
  asked: Asked[];
}

const MP3 = new Uint8Array([0x49, 0x44, 0x33, 4, 0, 0, 0, 0, 0, 0x21]);
const OEMBED = "https://www.youtube.com/oembed";

function world(pages: World["pages"]): World {
  const site: World = { pages, videos: {}, files: {}, silent: false, down: false, asked: [] };
  vi.stubGlobal("fetch", async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = typeof input === "string" ? input : input instanceof URL ? input.href : input.url;
    const headers = new Headers(init?.headers);
    site.asked.push({ url, agent: headers.get("user-agent"), range: headers.get("range") });
    if (url.startsWith(OEMBED)) {
      const video = new URL(new URL(url).searchParams.get("url") ?? "").searchParams.get("v") ?? "";
      const answer = site.videos[video] ?? "A bayan";
      return typeof answer === "number" ? new Response("", { status: answer }) : Response.json({ type: "video", title: answer });
    }
    if (!url.startsWith(`${SITE}/`)) throw new Error(`not an address the platform asks: ${url}`);
    if (site.down) throw new TypeError("fetch failed");
    if (url.startsWith(`${SITE}/uploads/`)) {
      const answer = site.files[url] ?? (site.silent ? "page" : undefined);
      if (typeof answer === "number") return new Response("", { status: answer });
      return answer === "page" ? new Response("<!DOCTYPE html><html><body>Not found</body></html>", { status: 200 }) : new Response(MP3, { status: 206 });
    }
    const answer = site.pages[url.slice(SITE.length)];
    if (answer === undefined) return new Response("Not found", { status: 404 });
    return typeof answer === "number" ? new Response("", { status: answer }) : new Response(answer, { status: 200, headers: { "content-type": "text/html; charset=UTF-8" } });
  });
  return site;
}

const pagesAsked = (site: World) => site.asked.filter(each => each.url.startsWith(SITE) && !each.url.startsWith(`${SITE}/uploads/`)).map(each => each.url.slice(SITE.length));
const filesAsked = (site: World) => site.asked.filter(each => each.url.startsWith(`${SITE}/uploads/`)).map(each => each.url);
const videosAsked = (site: World) => site.asked.filter(each => each.url.startsWith(OEMBED)).map(each => new URL(new URL(each.url).searchParams.get("url") ?? "").searchParams.get("v"));

interface Feed { revision: number; unchanged?: boolean; items?: MediaItem[]; error?: string }
interface Stored { id: string; site_id: string | null; item_json: string; lecture_date: string; shown: number; origin: string; first_seen_at: string; updated_at: string }

async function setup(pages: World["pages"] = {}) {
  const { db, raw } = sqliteD1();
  const site = world(pages);
  const env = { DB: db, ENVIRONMENT: "test", ADMIN_EDITOR_EMAILS: "editor@example.com", PUBLIC_BASE_URL: "https://api.example.com" } as unknown as Env;
  const ask = (path: string) => worker.fetch(new Request(`https://api.example.com${path}`, { headers: { "cf-connecting-ip": "7.7.7.7" } }), env);
  const feed = async (query = "") => {
    const response = await ask(`/v1/content/media${query}`);
    return { status: response.status, headers: response.headers, body: await response.json() as Feed };
  };
  const items = async () => (await feed()).body.items ?? [];
  /** The timer's hook, at a time of the test's choosing. */
  const read = (at: string) => gatherLecturesIfDue(env, new Date(at));
  const table = () => raw.prepare("SELECT * FROM media_feed_items ORDER BY lecture_date DESC,id DESC").all() as unknown as Stored[];
  const revision = () => Number((raw.prepare("SELECT value FROM content_settings WHERE key='media:revision'").get() as { value: string } | undefined)?.value ?? 0);
  return { raw, env, site, ask, feed, items, read, table, revision };
}

// A reading that fails says so in the log. That is what these tests ask of it, so it is kept off the test run's own output.
beforeEach(() => { vi.spyOn(console, "error").mockImplementation(() => undefined); });
afterEach(() => { vi.unstubAllGlobals(); vi.restoreAllMocks(); });

const T0 = "2026-12-08T12:00:00.000Z";
const MINUTE = 60_000, HOUR = 60 * MINUTE;
/** The time so long after T0. */
const later = (ms: number) => new Date(Date.parse(T0) + ms).toISOString();
const floorAt = (at: string) => revisionFloor(new Date(at));

const A: Lecture = { n: 5001, date: "2026-11-20" };
const B: Lecture = { n: 5002, date: "2026-11-27" };

// MARK: - Gathering

describe("Gathering the site's own pages", () => {
  it("brings in the lectures from September on, each as the seed holds it, with the video the site pairs with it", async () => {
    const { site, read, items, table, revision } = await setup({ "/lectures/2026": YEAR_PAGE, "/video-lectures/page/1": VIDEO_LIST });
    // The videos' own titles carry the lecture's day as the channel writes it.
    Object.assign(site.videos, { TuJXp9srHMs: "Mahana Ijtima 04-10-26", RiA4aF36eKE: "Jumma Bayan 02-10-26", o1F0U4yeSfM: "Jumma Bayan 25-09-26" });
    expect(await read(T0)).toEqual({ at: T0, ok: true, rows: 6, added: 6, replaced: 0, waiting: 0, refused: {} });

    const feed = await items();
    expect(feed.map(lectureNumber)).toEqual(["4328", "4287", "4288", "4289", "4285", "4284"]);
    for (const item of feed) {
      const number = lectureNumber(item), seed = held(number);
      // 4287: the same id, the site's spacing in the title (EXPLAINED). An app keeps the seed's row for an id its seed holds.
      if (number === "4287") expect({ ...item, title: seed.title, checksum: seed.checksum }).toEqual(seed);
      else expect(item, number).toEqual(seed);
      expect(Object.keys(item).sort(), number).toEqual(Object.keys(seed).sort());
    }
    expect(feed.map(item => item.youtubeId)).toEqual([undefined, "TuJXp9srHMs", "RiA4aF36eKE", "o1F0U4yeSfM", "1ZA3qCBKLhw", "DsrXgVy8CV0"]);
    expect(table().map(row => [row.site_id, row.shown, row.origin, row.first_seen_at])).toEqual(feed.map(item => [lectureNumber(item), 1, "site", T0]));
    expect(revision()).toBe(floorAt(T0) + 1);

    // One page of the year, one of the video list, YouTube about five videos, the first bytes of six recordings.
    expect(pagesAsked(site)).toEqual(["/lectures/2026", "/video-lectures/page/1"]);
    expect(videosAsked(site)).toEqual(["TuJXp9srHMs", "RiA4aF36eKE", "o1F0U4yeSfM", "1ZA3qCBKLhw", "DsrXgVy8CV0"]);
    expect(filesAsked(site)).toEqual(feed.map(item => item.streamUrl));
    expect(site.asked).toHaveLength(13);
    // The platform names itself to the site as the seed tools do, and asks a recording for its first bytes only.
    expect(new Set(site.asked.map(each => each.agent))).toEqual(new Set(["Mozilla/5.0 (DarulIrfanAudit/1.0)"]));
    expect(site.asked.filter(each => each.url.includes("/uploads/")).every(each => each.range === "bytes=0-2047")).toBe(true);
    expect(site.asked.filter(each => !each.url.includes("/uploads/")).every(each => each.range === null)).toBe(true);
  });

  it("leaves the lectures before September to the seed", async () => {
    const august: Lecture = { n: 4990, date: "2026-08-31" }, september: Lecture = { n: 4991, date: "2026-09-01" };
    expect(GATHER_FROM).toBe("2026-09-01");
    const { site, env, read, items, revision } = await setup({ "/lectures/2026": yearPage([august, september]) });
    expect(await read(T0)).toMatchObject({ ok: true, rows: 1, added: 1 });
    expect((await items()).map(item => item.id)).toEqual([idOf(september)]);
    // A list with nothing on it from September on is a reading that found nothing to do.
    const first = revision();
    site.pages["/lectures/2026"] = yearPage([august]);
    const state = { at: later(6 * HOUR), ok: true, rows: 0, added: 0, replaced: 0, waiting: 0, refused: {} };
    expect(await read(later(6 * HOUR))).toEqual(state);
    expect(await lecturesRead(env)).toEqual(state);
    expect(revision()).toBe(first);
    expect((await items()).map(item => item.id)).toEqual([idOf(september)]);
  });

  it("builds an audio lecture's item with the keys of a seed row, and no others", async () => {
    const { read, items } = await setup({ "/lectures/2026": yearPage([A]) });
    await read(T0);
    const [item] = await items();
    expect(item).toEqual({
      id: "lecture-5001-2026-11-20-bayan-5001", title: "بیان 5001", language: "ur", speaker: SHEIKH, date: "2026-11-20T00:00:00Z",
      sourceUrl: `${SITE}/lecture/5001/2026-11-20-bayan-5001.html`, year: 2026, month: 11, rightsStatus: "permissionConfirmed",
      category: "audioLectures", mediaType: "audio", streamUrl: `${SITE}/uploads/5001/2026-11-20.mp3`, downloadUrl: `${SITE}/uploads/5001/2026-11-20.mp3`,
      checksum: expect.stringMatching(/^[0-9a-f]{64}$/),
    });
    expect(Object.keys(item ?? {}).sort()).toEqual(Object.keys(held("4328")).sort());
    expect(item?.checksum).toBe(await checksumFor(item ?? {}));
  });

  it("only adds and replaces: a lecture that leaves the site's list stays in the feed", async () => {
    const { site, read, items, revision } = await setup({ "/lectures/2026": yearPage([A, B]) });
    await read(T0);
    const first = revision();
    site.pages["/lectures/2026"] = yearPage([B]);
    expect(await read(later(6 * HOUR))).toMatchObject({ ok: true, rows: 1, added: 0, replaced: 0 });
    expect(revision()).toBe(first);
    expect((await items()).map(item => item.id)).toEqual([idOf(B), idOf(A)]);
  });

  it("changes nothing when the site does not answer, answers with an error, or sends a page with no lectures on it", async () => {
    const { site, env, read, feed, table, revision } = await setup({ "/lectures/2026": yearPage([A, B]) });
    await read(T0);
    const stood = { table: table(), revision: revision(), feed: (await feed()).body };
    expect(stood.feed.items).toHaveLength(2);
    const failures: Array<[() => void, string]> = [
      [() => { site.down = true; }, "/lectures/2026 did not answer"],
      [() => { site.down = false; site.pages["/lectures/2026"] = 503; }, "/lectures/2026 answered 503"],
      [() => { site.pages["/lectures/2026"] = yearPage([]); }, "/lectures/2026 held no lectures"],
      [() => { site.pages["/lectures/2026"] = "<!DOCTYPE html><html><body><h1>Under maintenance</h1></body></html>"; }, "/lectures/2026 held no lectures"],
    ];
    let hours = 6;
    for (const [arrange, error] of failures) {
      arrange();
      const at = later(hours * HOUR);
      expect(await read(at), error).toEqual({ at, ok: false, error, refused: {} });
      expect(await lecturesRead(env), error).toEqual({ at, ok: false, error, refused: {} });
      expect(table(), error).toEqual(stood.table);
      expect(revision(), error).toBe(stood.revision);
      expect((await feed()).body, error).toEqual(stood.feed);
      hours += 6;
    }
    // And when the site is itself again, the reading goes on from where it stood.
    site.pages["/lectures/2026"] = yearPage([A, B, { n: 5003, date: "2026-12-04" }]);
    expect(await read(later(hours * HOUR))).toMatchObject({ ok: true, rows: 3, added: 1, replaced: 0 });
  });

  it("leaves the feed empty and its revision at nothing when the first reading fails", async () => {
    const { site, read, feed } = await setup({ "/lectures/2026": yearPage([A]) });
    site.down = true;
    expect(await read(T0)).toEqual({ at: T0, ok: false, error: "/lectures/2026 did not answer" });
    expect((await feed()).body).toEqual({ revision: 0, items: [] });
    expect(console.error).toHaveBeenCalledWith("lectures read failed: /lectures/2026 did not answer");
  });

  it("raises the revision once for a reading that changed lectures, and not at all for one that changed nothing", async () => {
    const c: Lecture = { n: 5003, date: "2026-12-04" }, d: Lecture = { n: 5004, date: "2026-12-06" };
    const { raw, site, read, table, revision } = await setup({ "/lectures/2026": yearPage([A, B, c]) });
    expect(await read(T0)).toMatchObject({ rows: 3, added: 3, replaced: 0 });
    const first = revision();
    expect(first).toBe(floorAt(T0) + 1);
    expect(await read(later(6 * HOUR))).toMatchObject({ rows: 3, added: 0, replaced: 0 });
    expect(revision()).toBe(first);

    // One lecture's title changes on the site, another gets its video, and a new one is put up.
    site.pages["/lectures/2026"] = yearPage([{ ...A, title: "بیان اول" }, { ...B, video: true }, c, d]);
    site.pages["/video-lectures/page/1"] = videoList([{ lecture: B, videos: ["bbbbbbbbbb1"] }]);
    const at = later(12 * HOUR);
    expect(await read(at)).toMatchObject({ rows: 4, added: 1, replaced: 2 });
    expect(revision()).toBe(floorAt(at) + 1);
    const rows = table();
    expect(rows.filter(row => row.updated_at === at).map(row => row.site_id).sort()).toEqual(["5001", "5002", "5004"]);
    expect(rows.find(row => row.site_id === "5003")).toMatchObject({ first_seen_at: T0, updated_at: T0 });
    expect(rows.find(row => row.site_id === "5001")).toMatchObject({ id: idOf(A), first_seen_at: T0 });
    expect(JSON.parse(rows.find(row => row.site_id === "5001")?.item_json ?? "{}")).toMatchObject({ id: idOf(A), title: "بیان اول" });
    expect(JSON.parse(rows.find(row => row.site_id === "5002")?.item_json ?? "{}")).toMatchObject({ id: idOf(B), youtubeId: "bbbbbbbbbb1", mediaType: "audio" });

    // A revision is never numbered below one already given.
    raw.prepare("UPDATE content_settings SET value='900000000' WHERE key='media:revision'").run();
    site.pages["/lectures/2026"] = yearPage([A, { ...B, video: true }, c, d]);
    expect(await read(later(18 * HOUR))).toMatchObject({ added: 0, replaced: 1 });
    expect(revision()).toBe(900_000_001);
  });

  it("knows a lecture by its number on the site: a page the site renames keeps the id it was first given", async () => {
    const first: Lecture = { n: 5001, date: "2026-11-20", slug: "tazkiya" }, renamed: Lecture = { ...first, slug: "2026-11-20-tazkiya" };
    const { site, read, items, table } = await setup({ "/lectures/2026": yearPage([first]) });
    await read(T0);
    site.pages["/lectures/2026"] = yearPage([renamed]);
    expect(await read(later(6 * HOUR))).toMatchObject({ rows: 1, added: 0, replaced: 1 });
    expect(table().map(row => [row.id, row.site_id])).toEqual([["lecture-5001-tazkiya", "5001"]]);
    expect(await items()).toEqual([expect.objectContaining({ id: "lecture-5001-tazkiya", sourceUrl: address(renamed) })]);
  });

  it("asks no address but the site's own for a lecture's page or its recording", async () => {
    const elsewhere: Lecture = { n: 5005, date: "2026-12-01", mp3: false, video: true };
    const { site, read, items } = await setup({
      "/lectures/2026": yearPage([A, B, elsewhere])
        .replace(recording(A), "https://cdn.example.com/uploads/5001/2026-11-20.mp3")
        .replaceAll(address(elsewhere), "https://lectures.example.com/lecture/5005/2026-12-01-bayan-5005.html"),
    });
    expect(await read(T0)).toEqual({ at: T0, ok: true, rows: 2, added: 1, replaced: 0, waiting: 0, refused: {}, note: "no audio at the recording of 5001" });
    expect((await items()).map(item => item.id)).toEqual([idOf(B)]);
    expect(site.asked.map(each => each.url)).toEqual([`${SITE}/lectures/2026`, recording(B)]);
  });

  it("never touches a row that did not come from the site", async () => {
    const { raw, read, table } = await setup({ "/lectures/2026": yearPage([A, B]) });
    const put = raw.prepare("INSERT INTO media_feed_items(id,site_id,item_json,lecture_date,shown,origin,first_seen_at,updated_at) VALUES(?,?,?,?,1,'console',?,?)");
    // One the Markaz keeps for a lecture of the site, and one of its own under the id the site's lecture would take.
    const forA = JSON.stringify({ id: "lecture-5001-as-the-markaz-has-it", title: "Markaz", date: "2026-11-20T00:00:00Z", category: "audioLectures", streamUrl: "https://example.com/a.mp3" });
    const forB = JSON.stringify({ id: idOf(B), title: "Markaz", date: "2026-11-27T00:00:00Z", category: "audioLectures", streamUrl: "https://example.com/b.mp3" });
    put.run("lecture-5001-as-the-markaz-has-it", "5001", forA, "2026-11-20T00:00:00Z", "2026-12-01T00:00:00.000Z", "2026-12-01T00:00:00.000Z");
    put.run(idOf(B), null, forB, "2026-11-27T00:00:00Z", "2026-12-01T00:00:00.000Z", "2026-12-01T00:00:00.000Z");
    expect(await read(T0)).toMatchObject({ ok: true, rows: 2, added: 0, replaced: 0 });
    expect(table().map(row => [row.id, row.item_json, row.origin, row.updated_at])).toEqual([
      [idOf(B), forB, "console", "2026-12-01T00:00:00.000Z"],
      ["lecture-5001-as-the-markaz-has-it", forA, "console", "2026-12-01T00:00:00.000Z"],
    ]);
  });
});

describe("What is not a lecture an app can play", () => {
  it("leaves out a lecture the site gives only as WMA, and takes one with a video as a video lecture", async () => {
    const wma: Lecture = { n: 5010, date: "2026-11-01", mp3: false, wma: true };
    const wmaAndVideo: Lecture = { n: 5011, date: "2026-11-02", title: "Rah ka Intikhab", mp3: false, wma: true, video: true };
    const videoOnly: Lecture = { n: 5012, date: "2026-11-03", mp3: false, video: true };
    const twoVideos: Lecture = { n: 5013, date: "2026-11-04", mp3: false, video: true };
    const { site, read, items } = await setup({
      "/lectures/2026": yearPage([wma, wmaAndVideo, videoOnly, twoVideos]),
      // The video list writes this title its own way, as it does for some forty lectures of the site.
      "/video-lectures/page/1": videoList([{ lecture: wmaAndVideo, videos: ["wwwwwwwwww1"], title: "Rah Ka Intikhab" }]),
      "/video-lectures/page/2": videoList([]),
      [address(videoOnly).slice(SITE.length)]: ownPage(["oooooooooo1"]),
      [address(twoVideos).slice(SITE.length)]: ownPage(["tttttttttt1", "tttttttttt2"]),
    });
    expect(await read(T0)).toEqual({ at: T0, ok: true, rows: 4, added: 2, replaced: 0, waiting: 0, refused: {} });
    const feed = await items();
    // A lecture the list gives as a video alone is built from its row, and takes the one video its own page embeds.
    expect(feed[0]).toEqual({
      id: idOf(videoOnly), title: "بیان 5012", language: "ur", speaker: SHEIKH, date: "2026-11-03T00:00:00Z", sourceUrl: address(videoOnly),
      year: 2026, month: 11, rightsStatus: "permissionConfirmed", category: "videoLectures", mediaType: "youtube", youtubeId: "oooooooooo1",
      checksum: expect.stringMatching(/^[0-9a-f]{64}$/),
    });
    expect(Object.keys(feed[0] ?? {}).sort()).toEqual(Object.keys(held("3837")).sort());
    // One it gives as WMA and a video is built from its item on the video list.
    expect(feed[1]).toMatchObject({ id: idOf(wmaAndVideo), title: "Rah Ka Intikhab", category: "videoLectures", mediaType: "youtube", youtubeId: "wwwwwwwwww1" });
    expect(feed).toHaveLength(2);
    // No recording is asked for, and a lecture's own page only where the video list does not settle its video.
    expect(filesAsked(site)).toEqual([]);
    expect(pagesAsked(site)).toEqual(["/lectures/2026", "/video-lectures/page/1", "/video-lectures/page/2",
      address(twoVideos).slice(SITE.length), address(videoOnly).slice(SITE.length)]);
    expect(videosAsked(site)).toEqual(["oooooooooo1", "wwwwwwwwww1"]);
  });

  it("never takes a recording of the daily Zikr, as a lecture or as the video beside one", async () => {
    const zikr: Lecture = { n: 5020, date: "2026-12-05", title: "Online Zikr with Sheikh-ul-Mukarram" };
    const bayan: Lecture = { n: 5021, date: "2026-12-06", video: true };
    const { site, read, items } = await setup({
      "/lectures/2026": yearPage([zikr, bayan]),
      "/video-lectures/page/1": videoList([{ lecture: bayan, videos: ["zzzzzzzzzz1"] }]),
    });
    // The video's own title carries the lecture's day, so only what it is can keep it out.
    site.videos["zzzzzzzzzz1"] = "Daily ONLINE  ZIKR 06-12-2026";
    expect(await read(T0)).toEqual({ at: T0, ok: true, rows: 1, added: 1, replaced: 0, waiting: 0, refused: { "5021": "zzzzzzzzzz1" } });
    const feed = await items();
    expect(feed.map(item => item.id)).toEqual([idOf(bayan)]);
    expect(feed[0]).not.toHaveProperty("youtubeId");
    expect(filesAsked(site)).toEqual([recording(bayan)]);
  });

  it("checks a recording before it stands in the feed: a new lecture's, and one whose address changes", async () => {
    const { site, read, items } = await setup({ "/lectures/2026": yearPage([A, B]) });
    site.files[recording(A)] = "page";
    expect(await read(T0)).toEqual({ at: T0, ok: true, rows: 2, added: 1, replaced: 0, waiting: 0, refused: {}, note: "no audio at the recording of 5001" });
    expect((await items()).map(item => item.id)).toEqual([idOf(B)]);
    site.files[recording(A)] = 404;
    expect(await read(later(6 * HOUR))).toMatchObject({ added: 0, note: "no audio at the recording of 5001" });
    // The recording is put up: the lecture comes in at the next reading.
    delete site.files[recording(A)];
    expect(await read(later(12 * HOUR))).toEqual({ at: later(12 * HOUR), ok: true, rows: 2, added: 1, replaced: 0, waiting: 0, refused: {} });
    expect((await items()).map(item => item.id)).toEqual([idOf(B), idOf(A)]);

    // The site moves B's recording to an address where there is no audio yet: the feed keeps the one that plays.
    const moved: Lecture = { ...B, file: "27-11-2026 (new).mp3" };
    site.pages["/lectures/2026"] = yearPage([A, moved]);
    site.files[`${SITE}/uploads/5002/27-11-2026%20(new).mp3`] = "page";
    expect(await read(later(18 * HOUR))).toMatchObject({ added: 0, replaced: 0, note: "no audio at the recording of 5002" });
    expect((await items())[0]).toMatchObject({ id: idOf(B), streamUrl: recording(B) });
    site.files = {};
    expect(await read(later(24 * HOUR))).toMatchObject({ added: 0, replaced: 1 });
    // The address is written as the seed tools write one: the space encoded, the brackets kept.
    expect((await items())[0]).toMatchObject({ id: idOf(B), streamUrl: `${SITE}/uploads/5002/27-11-2026%20(new).mp3`, downloadUrl: `${SITE}/uploads/5002/27-11-2026%20(new).mp3` });
  });
});

describe("The video beside a lecture", () => {
  it("is taken only when YouTube knows it and its own title does not name another day", async () => {
    const friday: Lecture = { n: 5003, date: "2026-12-04", video: true };
    const { site, read, items, revision } = await setup({
      "/lectures/2026": yearPage([friday]),
      "/video-lectures/page/1": videoList([{ lecture: friday, videos: ["vvvvvvvvvv1"] }]),
    });
    site.videos["vvvvvvvvvv1"] = "Jumma Bayan 27-11-2026";
    expect(await read(T0)).toEqual({ at: T0, ok: true, rows: 1, added: 1, replaced: 0, waiting: 0, refused: { "5003": "vvvvvvvvvv1" } });
    expect((await items())[0]).not.toHaveProperty("youtubeId");
    // It is remembered: YouTube is not asked about that video again.
    expect(await read(later(6 * HOUR))).toMatchObject({ added: 0, replaced: 0, refused: { "5003": "vvvvvvvvvv1" } });
    expect(videosAsked(site)).toEqual(["vvvvvvvvvv1"]);

    // The site puts the right video there, with a time after its id as it sometimes writes one.
    site.pages["/video-lectures/page/1"] = videoList([{ lecture: friday, videos: ["vvvvvvvvvv2&t=9s"] }]);
    site.videos["vvvvvvvvvv2"] = "Jumma Bayan 04-12-26";
    const at = later(12 * HOUR);
    expect(await read(at)).toEqual({ at, ok: true, rows: 1, added: 0, replaced: 1, waiting: 0, refused: {} });
    expect(videosAsked(site)).toEqual(["vvvvvvvvvv1", "vvvvvvvvvv2"]);
    expect((await items())[0]).toMatchObject({ id: idOf(friday), youtubeId: "vvvvvvvvvv2", mediaType: "audio", category: "audioLectures" });
    expect(Object.keys((await items())[0] ?? {}).sort()).toEqual(Object.keys(held("4287")).sort());
    expect(revision()).toBe(floorAt(at) + 1);
    // Once a lecture has its video the site's list is not searched for it again.
    expect(await read(later(18 * HOUR))).toMatchObject({ added: 0, replaced: 0 });
    expect(pagesAsked(site).slice(-1)).toEqual(["/lectures/2026"]);
    expect(videosAsked(site)).toHaveLength(2);
  });

  it("is left out when YouTube does not know it, and asked about again when YouTube could not be asked", async () => {
    const one: Lecture = { n: 5301, date: "2026-12-01", video: true }, two: Lecture = { n: 5302, date: "2026-12-02", video: true };
    const { site, read, items } = await setup({
      "/lectures/2026": yearPage([one, two]),
      "/video-lectures/page/1": videoList([{ lecture: two, videos: ["busy0000001"] }, { lecture: one, videos: ["gone0000001"] }]),
    });
    Object.assign(site.videos, { gone0000001: 404, busy0000001: 500 });
    expect(await read(T0)).toEqual({ at: T0, ok: true, rows: 2, added: 2, replaced: 0, waiting: 0, refused: { "5301": "gone0000001" },
      note: "YouTube could not be asked about the video of 5302" });
    expect((await items()).map(item => item.youtubeId)).toEqual([undefined, undefined]);
    site.videos["busy0000001"] = 429;
    expect(await read(later(6 * HOUR))).toMatchObject({ added: 0, replaced: 0, refused: { "5301": "gone0000001" }, note: "YouTube could not be asked about the video of 5302" });
    site.videos["busy0000001"] = "Jumma Bayan";
    expect(await read(later(12 * HOUR))).toEqual({ at: later(12 * HOUR), ok: true, rows: 2, added: 0, replaced: 1, waiting: 0, refused: { "5301": "gone0000001" } });
    expect(videosAsked(site)).toEqual(["busy0000001", "gone0000001", "busy0000001", "busy0000001"]);
    expect((await items()).map(item => item.youtubeId)).toEqual(["busy0000001", undefined]);
  });

  it("is asked about again in a new week when it was refused: a video made public, or a title put right, is then taken", async () => {
    const friday: Lecture = { n: 5003, date: "2026-12-04", video: true };
    const { site, read, items } = await setup({
      "/lectures/2026": yearPage([friday]),
      "/video-lectures/page/1": videoList([{ lecture: friday, videos: ["pppppppppp1"] }]),
    });
    // Private: 403 is YouTube's word for it. (No such video is 400 or 404; one that may not be embedded, 401.)
    site.videos["pppppppppp1"] = 403;
    // T0 is a Tuesday. Through the week YouTube is asked once.
    expect(await read(T0)).toMatchObject({ added: 1, refused: { "5003": "pppppppppp1" } });
    site.videos["pppppppppp1"] = "Jumma Bayan 04-12-2026";
    for (const hours of [6, 24, 96, 126]) expect(await read(later(hours * HOUR)), String(hours)).toMatchObject({ replaced: 0, refused: { "5003": "pppppppppp1" } });
    expect(later(126 * HOUR)).toBe("2026-12-13T18:00:00.000Z");
    expect(videosAsked(site)).toEqual(["pppppppppp1"]);
    // The first reading of Monday asks again.
    expect(await read(later(132 * HOUR))).toMatchObject({ at: "2026-12-14T00:00:00.000Z", added: 0, replaced: 1, refused: {} });
    expect(videosAsked(site)).toEqual(["pppppppppp1", "pppppppppp1"]);
    expect((await items())[0]).toMatchObject({ id: idOf(friday), youtubeId: "pppppppppp1" });
  });

  it("is looked for on two pages of the video list at most, and on none when no lecture wants one", async () => {
    const plain = await setup({ "/lectures/2026": yearPage([A, B]) });
    await plain.read(T0);
    expect(pagesAsked(plain.site)).toEqual(["/lectures/2026"]);

    const wanting: Lecture = { n: 5003, date: "2026-12-04", video: true }, other: Lecture = { n: 4000, date: "2026-06-05", video: true };
    const { site, read, items } = await setup({
      "/lectures/2026": yearPage([wanting]),
      "/video-lectures/page/1": videoList([{ lecture: other, videos: ["xxxxxxxxxx1"] }]),
      "/video-lectures/page/2": videoList([{ lecture: { ...other, n: 3999 }, videos: ["xxxxxxxxxx2"] }]),
      "/video-lectures/page/3": videoList([{ lecture: wanting, videos: ["xxxxxxxxxx3"] }]),
    });
    expect(await read(T0)).toMatchObject({ rows: 1, added: 1, waiting: 0 });
    expect(pagesAsked(site)).toEqual(["/lectures/2026", "/video-lectures/page/1", "/video-lectures/page/2"]);
    expect(videosAsked(site)).toEqual([]);
    expect((await items())[0]).not.toHaveProperty("youtubeId");
  });

  it("is not taken when the video list shows two beside the lecture", async () => {
    const friday: Lecture = { n: 5003, date: "2026-12-04", video: true };
    const { site, read, items } = await setup({
      "/lectures/2026": yearPage([friday]),
      "/video-lectures/page/1": videoList([{ lecture: friday, videos: ["dddddddddd1", "dddddddddd2"] }]),
    });
    expect(await read(T0)).toMatchObject({ rows: 1, added: 1, refused: {} });
    expect(videosAsked(site)).toEqual([]);
    expect((await items())[0]).not.toHaveProperty("youtubeId");
  });
});

describe("How often the site is read", () => {
  it("is at most once in six hours, whatever the last reading did", async () => {
    const { site, read } = await setup({ "/lectures/2026": yearPage([A]) });
    expect(await read(T0)).toMatchObject({ ok: true, added: 1, waiting: 0 });
    const asked = site.asked.length;
    for (const soon of [MINUTE, 15 * MINUTE, HOUR, 6 * HOUR - 1]) expect(await read(later(soon))).toBeNull();
    expect(site.asked).toHaveLength(asked);
    expect(await read(later(6 * HOUR))).toEqual({ at: later(6 * HOUR), ok: true, rows: 1, added: 0, replaced: 0, waiting: 0, refused: {} });
    expect(pagesAsked(site)).toEqual(["/lectures/2026", "/lectures/2026"]);
    // A reading that failed is a reading: the next one is six hours after it.
    site.down = true;
    expect(await read(later(12 * HOUR))).toMatchObject({ ok: false });
    site.down = false;
    for (const soon of [12 * HOUR + 15 * MINUTE, 13 * HOUR, 18 * HOUR - 1]) expect(await read(later(soon))).toBeNull();
    expect(await read(later(18 * HOUR))).toMatchObject({ ok: true });
    expect(pagesAsked(site)).toHaveLength(4);
  });

  it("is a quarter of an hour later only while lectures it found wait their turn and it is bringing lectures in", async () => {
    const many = Array.from({ length: 11 }, (_, index): Lecture => ({ n: 5100 + index, date: `2026-11-${10 + index}` }));
    const { site, read, table } = await setup({ "/lectures/2026": yearPage(many) });
    expect(await read(T0)).toEqual({ at: T0, ok: true, rows: 11, added: 8, replaced: 0, waiting: 3, refused: {} });
    // The newest eight first.
    expect(table().map(row => row.site_id)).toEqual(["5110", "5109", "5108", "5107", "5106", "5105", "5104", "5103"]);
    // The timer comes by every quarter of an hour.
    for (const soon of [MINUTE, 14 * MINUTE - 1]) expect(await read(later(soon))).toBeNull();
    expect(await read(later(15 * MINUTE))).toEqual({ at: later(15 * MINUTE), ok: true, rows: 11, added: 3, replaced: 0, waiting: 0, refused: {} });
    expect(table()).toHaveLength(11);
    // Nothing waits any more: six hours again, and every recording was asked for once.
    for (const soon of [30 * MINUTE, 6 * HOUR]) expect(await read(later(soon))).toBeNull();
    expect(filesAsked(site)).toHaveLength(11);
    expect(pagesAsked(site)).toEqual(["/lectures/2026", "/lectures/2026"]);
  });

  it("is six hours later when a reading could bring nothing in, whatever is waiting", async () => {
    const many = Array.from({ length: 13 }, (_, index): Lecture => ({ n: 5100 + index, date: `2026-11-${10 + index}` }));
    const { site, read, table } = await setup({ "/lectures/2026": yearPage(many) });
    site.silent = true;
    // Twelve recordings are asked for in one reading; the thirteenth lecture waits.
    expect(await read(T0)).toMatchObject({ ok: true, rows: 13, added: 0, waiting: 1 });
    expect(filesAsked(site)).toHaveLength(12);
    expect(table()).toEqual([]);
    for (const soon of [15 * MINUTE, HOUR, 6 * HOUR - 1]) expect(await read(later(soon))).toBeNull();
    expect(await read(later(6 * HOUR))).toMatchObject({ ok: true, added: 0, waiting: 1 });
    expect(filesAsked(site)).toHaveLength(24);
  });

  it("asks YouTube about six videos at most in one reading", async () => {
    const eight = Array.from({ length: 8 }, (_, index): Lecture => ({ n: 5400 + index, date: `2026-11-${10 + index}`, video: true }));
    const videoOf = (lecture: Lecture) => `v${lecture.n}`.padEnd(11, "x");
    const { site, read, items } = await setup({
      "/lectures/2026": yearPage(eight),
      "/video-lectures/page/1": videoList(eight.map(lecture => ({ lecture, videos: [videoOf(lecture)] }))),
    });
    expect(await read(T0)).toEqual({ at: T0, ok: true, rows: 8, added: 8, replaced: 0, waiting: 2, refused: {} });
    expect(videosAsked(site)).toHaveLength(6);
    expect((await items()).filter(item => item.youtubeId !== undefined)).toHaveLength(6);
    expect(await read(later(15 * MINUTE))).toEqual({ at: later(15 * MINUTE), ok: true, rows: 8, added: 0, replaced: 2, waiting: 0, refused: {} });
    expect(videosAsked(site)).toHaveLength(8);
    expect((await items()).map(item => item.youtubeId)).toEqual([...eight].reverse().map(videoOf));
  });

  it("reads last year's list as well in January and February, and only then", async () => {
    const december: Lecture = { n: 5201, date: "2026-12-25" }, january: Lecture = { n: 5202, date: "2027-01-01" };
    const { site, read, table } = await setup({ "/lectures/2026": yearPage([december]), "/lectures/2027": yearPage([january]) });
    expect(await read("2027-01-10T08:00:00.000Z")).toMatchObject({ ok: true, rows: 2, added: 2 });
    expect(pagesAsked(site)).toEqual(["/lectures/2027", "/lectures/2026"]);
    expect(await read("2027-02-28T23:45:00.000Z")).toMatchObject({ ok: true, rows: 2, added: 0 });
    expect(pagesAsked(site).slice(2)).toEqual(["/lectures/2027", "/lectures/2026"]);
    expect(await read("2027-03-01T06:00:00.000Z")).toMatchObject({ ok: true, rows: 1, added: 0 });
    expect(pagesAsked(site).slice(4)).toEqual(["/lectures/2027"]);
    // The December lecture stays.
    expect(table().map(row => [row.site_id, row.lecture_date])).toEqual([["5202", "2027-01-01T00:00:00Z"], ["5201", "2026-12-25T00:00:00Z"]]);
  });

  it("goes on with the list that answered when the other year's does not", async () => {
    const december: Lecture = { n: 5201, date: "2026-12-25" };
    // The first days of a year: its own list is not there yet, or holds nothing.
    const absent = await setup({ "/lectures/2026": yearPage([december]) });
    expect(await absent.read("2027-01-02T08:00:00.000Z")).toEqual({ at: "2027-01-02T08:00:00.000Z", ok: true, rows: 1, added: 1, replaced: 0, waiting: 0, refused: {}, note: "/lectures/2027 answered 404" });
    const empty = await setup({ "/lectures/2026": yearPage([december]), "/lectures/2027": yearPage([]) });
    expect(await empty.read("2027-01-02T08:00:00.000Z")).toMatchObject({ ok: true, rows: 1, added: 1, note: "/lectures/2027 held no lectures" });
    // Neither answers: the reading failed.
    const neither = await setup({ "/lectures/2026": 500 });
    expect(await neither.read("2027-01-02T08:00:00.000Z")).toEqual({ at: "2027-01-02T08:00:00.000Z", ok: false, error: "/lectures/2027 answered 404; /lectures/2026 answered 500" });
  });
});

// MARK: - The feed

describe("GET /v1/content/media", () => {
  it("is public and whole, newest lecture first, and empty with revision 0 before the first reading", async () => {
    const sameDay: Lecture = { n: 5004, date: "2026-11-27" };
    const { read, feed } = await setup({ "/lectures/2026": yearPage([A, B, sameDay]) });
    const before = await feed();
    expect(before.status).toBe(200);
    expect(before.body).toEqual({ revision: 0, items: [] });

    await read(T0);
    const whole = await feed();
    expect(whole.status).toBe(200);
    expect(whole.headers.get("access-control-allow-origin")).toBe("*");
    expect(whole.headers.get("cache-control")).toBe("public, max-age=60");
    expect(whole.headers.get("content-type")).toBe("application/json; charset=utf-8");
    expect(whole.body.revision).toBe(floorAt(T0) + 1);
    // Newest first; two lectures of one day by their ids, the later first.
    expect(whole.body.items?.map(item => item.id)).toEqual([idOf(sameDay), idOf(B), idOf(A)]);
    expect(whole.body).not.toHaveProperty("unchanged");
  });

  it("answers `unchanged` to an app that holds this revision, and the whole list to any other", async () => {
    const { read, feed } = await setup({ "/lectures/2026": yearPage([A, B]) });
    await read(T0);
    const revision = floorAt(T0) + 1;
    const same = await feed(`?since=${revision}`);
    expect(same.status).toBe(200);
    expect(same.body).toEqual({ revision, unchanged: true });
    expect(same.headers.get("access-control-allow-origin")).toBe("*");
    // Behind, at nothing, and ahead (an app that holds a number this platform never gave): the whole list.
    for (const since of [revision - 1, 0, revision + 1, revision + 1_000_000]) {
      const answer = await feed(`?since=${since}`);
      expect(answer.body.revision, String(since)).toBe(revision);
      expect(answer.body.items?.map(item => item.id), String(since)).toEqual([idOf(B), idOf(A)]);
      expect(answer.body, String(since)).not.toHaveProperty("unchanged");
    }
    for (const bad of ["-1", "1.5", "abc", "1e400"]) {
      const answer = await feed(`?since=${bad}`);
      expect(answer.status, bad).toBe(400);
      expect(answer.body, bad).toEqual({ error: "Invalid revision" });
    }
  });

  it("leaves out a row that is not shown, and a reading does not show it again", async () => {
    const { raw, site, read, items, table } = await setup({ "/lectures/2026": yearPage([A, B]) });
    await read(T0);
    raw.prepare("UPDATE media_feed_items SET shown=0 WHERE site_id='5002'").run();
    expect((await items()).map(item => item.id)).toEqual([idOf(A)]);
    // The lecture changes on the site: its row is replaced where it stands, still out of the feed.
    site.pages["/lectures/2026"] = yearPage([A, { ...B, title: "بیان دوم" }]);
    expect(await read(later(6 * HOUR))).toMatchObject({ rows: 2, added: 0, replaced: 1 });
    expect(table().map(row => [row.site_id, row.shown])).toEqual([["5002", 0], ["5001", 1]]);
    expect((await items()).map(item => item.id)).toEqual([idOf(A)]);
  });

  it("drops a stored row that cannot be read, and gives the rest", async () => {
    const { raw, read, items } = await setup({ "/lectures/2026": yearPage([A, B]) });
    await read(T0);
    raw.prepare("UPDATE media_feed_items SET item_json='{\"title\":' WHERE site_id='5002'").run();
    expect((await items()).map(item => item.id)).toEqual([idOf(A)]);
  });
});

describe("The record of the last reading", () => {
  it("is shown to the staff, and a site that does not answer is not the platform being unwell", async () => {
    const { raw, site, ask, read } = await setup({ "/lectures/2026": yearPage([A]) });
    const health = async () => (await (await ask("/admin/api/health")).json() as { lectures: ReadState }).lectures;
    expect(await health()).toEqual({});
    site.down = true;
    await read(T0);
    expect(await health()).toEqual({ at: T0, ok: false, error: "/lectures/2026 did not answer" });
    expect(raw.prepare("SELECT COUNT(*) AS n FROM source_health WHERE status='degraded'").get()).toEqual({ n: 0 });
    expect((await ask("/health")).status).toBe(200);
    site.down = false;
    await read(later(6 * HOUR));
    expect(await health()).toEqual({ at: later(6 * HOUR), ok: true, rows: 1, added: 1, replaced: 0, waiting: 0, refused: {} });
  });
});
