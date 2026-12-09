/// <reference types="node" />
// The programmes feed (owner 2026-12-09: "Under Discover->Silsila->Regular
// Programs are not synced with website. Fix it to get these feeds from
// naqshbnadiaowaisiah.org for now"). The platform gathers the Silsila's
// programmes from its site and every app asks it. pw/PROGRAMMES_FEED_CONTRACT.md.
//
// fixtures/programmes-*.html are the site's own pages of 2026-12-09, whole: the
// first pages of /seminars and /announcements, the pages of two seminars and of
// one notice, and the home page with its pictures' bytes cut out.
// fixtures/programmes-announcements.json lists all 140 announcements the site
// had that day, each with the regular programme it is the notice of as read by
// hand, and the seed's rows for the seminars of the saved first page.
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import worker from "../src/index";
import type { Env } from "../src/contracts";
import { revisionFloor } from "../src/content";
import { slugFromURL } from "../src/lectures";
import { GATHER_FROM, gatherProgrammesIfDue, placeOf, programme, programmePage, programmeRows, programmesRead, regularKind, standingLines,
  type Programme, type ProgrammesRead, type Section, type Standing } from "../src/programmes";
import { sqliteD1 } from "./sqlite-d1";

// Cloudflare Access is verified in access.test.ts; here it answers with a staff address.
vi.mock("../src/access", () => ({ authenticatedActor: async () => "editor@example.com" }));

// MARK: - The saved pages

const SITE = "https://www.naqshbandiaowaisiah.org";
const FIXTURES = join(__dirname, "fixtures");
const fixture = (name: string) => new TextDecoder("utf-8").decode(readFileSync(join(FIXTURES, name)));
const SEMINARS = fixture("programmes-seminars-1.html"), ANNOUNCEMENTS = fixture("programmes-announcements-1.html"), HOME = fixture("programmes-home.html");
const SEMINAR_4319 = fixture("programmes-seminar-4319.html"), SEMINAR_4283 = fixture("programmes-seminar-4283.html"), NOTICE_4325 = fixture("programmes-announcement-4325.html");
const PATH_4319 = "/seminar/4319/2026-10-04-aqalmand-log-kon-hain-mahana-ijtima-darulirfan-munarah-in-munara-chakwal-punjab.html";
const PATH_4325 = "/announcement/4325/2026-11-07-mahana-ijtima-dar-ul-irfan-munarah.html";
interface Announced { number: string; name: string; day: string | null; titleUrdu: string; kind: string | null }
const RECORD = JSON.parse(fixture("programmes-announcements.json")) as { announcements: Announced[]; seed: Programme[] };
const SEED = new Map(RECORD.seed.map(row => [/\/seminar\/(\d+)\//.exec(String(row.sourceUrl))?.[1] ?? "", row]));
const LINES: Standing[] = [
  { id: "event-monthly-ijtema", details: "Monthly Ijtema starts from Asr Prayer on First Saturday of every month" },
  { id: "event-salana-ijtema", details: "Yearly 40 days Ijtema during summer holidays" },
  { id: "event-ramadan-aitekaaf", details: "Ramadan Aitekaaf held on last 10 days of Holy month of Ramadan" },
];

describe("The site's own pages", () => {
  it("reads the ten seminars of the saved first page, each with its number, day and place", () => {
    const rows = programmeRows(SEMINARS, "seminar");
    expect(rows).toHaveLength(10);
    expect(rows.map(row => row.number)).toEqual(["4319", "4283", "4274", "4273", "4272", "4271", "4275", "4254", "4009", "3834"]);
    expect(rows[0]).toMatchObject({ section: "seminar", href: `${SITE}${PATH_4319}`, date: "2026-10-04", venue: "Munara, Chakwal, Pakistan" });
    expect(rows.every(row => row.date !== null && row.venue !== null && row.titleUrdu !== "")).toBe(true);
  });

  it("reads them as the seed holds them: the same id, address, day and place for every one the seed has", () => {
    const differ: string[] = [];
    for (const row of programmeRows(SEMINARS, "seminar")) {
      const held = SEED.get(row.number);
      if (!held) { differ.push(`${row.number}: not in the seed`); continue; }
      expect([slugFromURL(row.href), row.href, `${row.date}T00:00:00Z`, row.venue]).toEqual([held.id, held.sourceUrl, held.startDate, held.venue]);
      if (held.titleUrdu !== row.titleUrdu) differ.push(`${row.number}: titleUrdu`);
    }
    // The seminar of 4 October is the one the seed does not have; the seed's Urdu heading of 4254 is put right in its spacing.
    expect(differ).toEqual(["4319: not in the seed", "4254: titleUrdu"]);
  });

  it("reads the ten announcements of the saved first page", () => {
    const rows = programmeRows(ANNOUNCEMENTS, "announcement");
    expect(rows.map(row => [row.number, row.date])).toEqual([["4325", "2026-11-07"], ["4294", "2026-10-09"], ["4293", "2026-10-08"], ["4276", "2026-09-05"],
      ["4268", "2026-08-16"], ["4190", "2026-06-06"], ["3992", "2026-04-06"], ["3749", "2026-01-03"], ["3605", "2025-12-11"], ["3602", "2025-12-06"]]);
    // A list gives only the programmes of its own section.
    expect(programmeRows(ANNOUNCEMENTS, "seminar")).toEqual([]);
  });

  it("reads a programme's own page: its English heading without the by line, its Urdu heading, its day and its place", () => {
    expect(programmePage(SEMINAR_4319)).toEqual({ title: "Aqalmand Log Kon Hain (Mahana Ijtima Darulirfan Munarah)",
      titleUrdu: programmeRows(SEMINARS, "seminar")[0]?.titleUrdu, date: "2026-10-04", venue: "Munara, Chakwal, Pakistan" });
    expect(programmePage(NOTICE_4325)).toMatchObject({ title: "Mahana Ijtima Dar Ul Irfan Munarah", date: "2026-11-07", venue: "Munara, Chakwal, Pakistan" });
    expect(programmePage("<html><body><h1>Not found</h1></body></html>")).toBeNull();
  });

  it("builds a seminar's item as the seed's row, key for key but the title the seed spells its own way, and with no checksum", () => {
    const row = programmeRows(SEMINARS, "seminar").find(each => each.number === "4283");
    const own = programmePage(SEMINAR_4283), held = SEED.get("4283");
    if (!row || !own || !held) throw new Error("the saved pages do not hold seminar 4283");
    const item = programme(row, own);
    expect(item).toEqual({ ...held, title: "Baisat Rehmat Alam SAW Conference Darul Irfan Munarah", checksum: undefined });
    expect(Object.keys(item ?? {}).sort()).toEqual(["datesAreApproximate", "id", "kind", "sourceUrl", "startDate", "title", "titleUrdu", "venue"]);
  });

  it("reads the home page's three lines of the regular programmes, and not the centre's card", () => {
    expect(standingLines(HOME)).toEqual(LINES);
    expect(standingLines("<html><body><p>Nothing of the kind</p></body></html>")).toEqual([]);
  });
});

describe("Which announcements are the notice of a regular programme", () => {
  it("agrees with a reading by hand of all 140 announcements of the site", () => {
    expect(RECORD.announcements).toHaveLength(140);
    const wrong = RECORD.announcements.filter(row => regularKind(row.name, row.titleUrdu) !== row.kind).map(row => row.number);
    expect(wrong).toEqual([]);
    const count = (kind: string | null) => RECORD.announcements.filter(row => row.kind === kind).length;
    expect([count("monthlyIjtema"), count("salanaIjtema"), count("ramadanAitekaaf"), count(null)]).toEqual([31, 8, 2, 99]);
  });

  it("takes no tour, visit, conference or notice of meeting hours", () => {
    for (const name of ["2026-10-09-salana-tour-america", "2026-08-16-salana-baisat-e-rehmat-e-alam-saw-conferences-2026", "2026-04-06-uk-visit-april-2026",
      "2020-11-20-itla-bara-e-mulaqat", "2019-05-06-timing-online-zikr-with-hazrat-jee-during-ramzan-ul-mubarak", "2019-11-03"]) expect(regularKind(name)).toBeNull();
  });

  it("takes no notice about a programme for the programme itself", () => {
    expect(regularKind("2023-01-01-itla-barae-mahana-ijtima")).toBeNull();
    expect(regularKind("2026-12-05-mahana-ijtima-postponed")).toBeNull();
    // The page is named as the programme, and its Urdu heading says it is a notice.
    const notice = RECORD.announcements.find(row => row.number === "1040");
    expect(notice?.name).toBe("2020-04-05-mahana-ijtima");
    expect(regularKind(notice?.name ?? "", notice?.titleUrdu)).toBeNull();
    expect(regularKind("2020-04-05-mahana-ijtima")).toBe("monthlyIjtema");
  });

  it("knows the spellings the site has used", () => {
    expect(["2026-11-07-mahana-ijtima-dar-ul-irfan-munarah", "2021-12-04-mahana-rohani-ijtima-dar-ul-irfan-munarah", "2020-03-07-monthly-ijtimah", "2020-08-06-online-mahana-ijtima"]
      .map(name => regularKind(name))).toEqual(["monthlyIjtema", "monthlyIjtema", "monthlyIjtema", "monthlyIjtema"]);
    expect(["2026-06-06-40-roza-salana-ijtima-2026", "2025-06-13-salana-rohani-tarbiati-ijtima-2025", "2019-06-29-annual-ijtima-2019"].map(name => regularKind(name)))
      .toEqual(["salanaIjtema", "salanaIjtema", "salanaIjtema"]);
    expect(["2019-05-26-ijtmai-aitkaaf-markz-dar-ul-irfan-munara", "2027-03-01-ramadan-aitekaaf", "2027-03-01-itikaf-2027"].map(name => regularKind(name)))
      .toEqual(["ramadanAitekaaf", "ramadanAitekaaf", "ramadanAitekaaf"]);
  });
});

// MARK: - A site of the tests' own

const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
/** 2026-10-04 as a list writes a day (04-Oct-2026) and as a programme's own page does (04-10-2026). */
const listDay = (date: string) => `${date.slice(8, 10)}-${MONTHS[Number(date.slice(5, 7)) - 1]}-${date.slice(0, 4)}`;
const pageDay = (date: string) => `${date.slice(8, 10)}-${date.slice(5, 7)}-${date.slice(0, 4)}`;

/** A programme as the tests' own pages show it: a seminar unless `section` says a notice. */
interface Shown { n: number; date: string; section?: Section; name?: string; title?: string; urdu?: string; venue?: string }
const sectionOf = (shown: Shown) => shown.section ?? "seminar";
const nameOf = (shown: Shown) => shown.name ?? `${shown.date}-${sectionOf(shown) === "seminar" ? "jalsa" : "mahana-ijtima"}-${shown.n}`;
const pathOf = (shown: Shown) => `/${sectionOf(shown)}/${shown.n}/${nameOf(shown)}.html`;
const idOf = (shown: Shown) => `${sectionOf(shown)}-${shown.n}-${nameOf(shown)}`;
const titleOf = (shown: Shown) => shown.title ?? `Programme ${shown.n}`;
const urduOf = (shown: Shown) => shown.urdu ?? `پروگرام ${shown.n}`;
const venueOf = (shown: Shown) => shown.venue ?? "Munara, Chakwal, Pakistan";
const SHEIKH = "By Sheikh-e-Silsila Naqshbandia Owaisiah Hazrat Ameer Abdul Qadeer Awan (MZA)";

/** A list's page in the site's own markup (the shape of fixtures/programmes-seminars-1.html). */
function listPage(shown: Shown[]): string {
  const block = (each: Shown) => `<hr>
 <div>
 <h2 class="listing-urdu-heading" ><a data-source="event-listing-page" data-linktype="event-title" data-title="${urduOf(each)}" data-id="${each.n}" href="${SITE}${pathOf(each)}">${urduOf(each)}</a></h2>
 <p><span class="icon-user theme-color hidden-xs hidden-sm"></span><span class="margin-left-5 hidden-xs hidden-sm">${SHEIKH}</span></p>
 <p><span class="icon-pointer theme-color hidden-xs hidden-sm"></span><span class="margin-left-5 hidden-xs hidden-sm">${venueOf(each)}</span></p>
 <p><span class="icon-calendar theme-color hidden-xs hidden-sm margin-left-5"></span><span class="margin-left-5 hidden-xs hidden-sm">${listDay(each.date)}</span></p>
 <div class='margin-25'></div></div>`;
  return `<!DOCTYPE html><html><body>${shown.map(block).join("\n")}</body></html>`;
}

/** A programme's own page (the shape of fixtures/programmes-seminar-4319.html). `day: false` leaves its day out. */
function ownPage(each: Shown, day = true): string {
  return `<!DOCTYPE html><html><body><div class="c-layout-sidebar-content"><h1 class="hidden-sm hidden-xs" >${titleOf(each)}<span class="by-author">${SHEIKH.slice(3)}</span></h1>`
    + `<div><span class='icon-pointer theme-color'></span><span class='margin-left-5'>${venueOf(each)}</span></div>`
    + (day ? `<div><span class='icon-calendar theme-color'></span><span class='margin-left-5'>${pageDay(each.date)}</span></div>` : "")
    + `<h2 class="hidden-sm hidden-xs listing-urdu-heading">${urduOf(each)}</h2></div></body></html>`;
}

/** A home page with the block of standing programmes: each card a heading and a line. */
function homePage(cards: Array<[string, string]>): string {
  const card = ([heading, line]: [string, string]) => `<li> <div class="c-bg-opacity-1 c-card small-box-background" data-height="height"> <h3 class="c-font-uppercase c-font-bold">${heading}</h3> <p>${line}</p> </div> </li>`;
  return `<!DOCTYPE html><html><body><div class="container"><ul class="c-grid-row">${cards.map(card).join(" ")}</ul></div></body></html>`;
}
const HOME_CARDS: Array<[string, string]> = [["MONTHLY IJTEMA", LINES[0]?.details ?? ""], ["SALANA IJTEMA", LINES[1]?.details ?? ""],
  ["RAMZAN AITEKAAF", LINES[2]?.details ?? ""], ["DAR-UL-IRFAN", "Dar-ul-Irfan Munara, Chakwal, Pakistan"]];

/** The pages of a site that lists these seminars and notices, each with its own page, and the home page. */
function pagesOf(seminars: Shown[], notices: Shown[] = []): Record<string, string | number> {
  return { "/seminars": listPage(seminars), "/announcements": listPage(notices), "/": homePage(HOME_CARDS),
    ...Object.fromEntries([...seminars, ...notices].map(each => [pathOf(each), ownPage(each)])) };
}

interface World {
  /** A path of the site to its page, or to the status it answers with. A path not named answers 404. */
  pages: Record<string, string | number>;
  /** The site does not answer at all. */
  down: boolean;
  asked: Array<{ url: string; agent: string | null }>;
}

function world(pages: World["pages"]): World {
  const site: World = { pages, down: false, asked: [] };
  vi.stubGlobal("fetch", async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = typeof input === "string" ? input : input instanceof URL ? input.href : input.url;
    site.asked.push({ url, agent: new Headers(init?.headers).get("user-agent") });
    if (!url.startsWith(`${SITE}/`)) throw new Error(`not an address the platform asks: ${url}`);
    if (site.down) throw new TypeError("fetch failed");
    const answer = site.pages[url.slice(SITE.length)];
    if (answer === undefined) return new Response("Not found", { status: 404 });
    return typeof answer === "number" ? new Response("", { status: answer }) : new Response(answer, { status: 200, headers: { "content-type": "text/html; charset=UTF-8" } });
  });
  return site;
}

interface Feed { revision: number; unchanged?: boolean; standing?: Standing[]; items?: Programme[]; error?: string }

async function setup(pages: World["pages"] = {}) {
  const { db, raw } = sqliteD1();
  const site = world(pages);
  const env = { DB: db, ENVIRONMENT: "test", ADMIN_EDITOR_EMAILS: "editor@example.com", PUBLIC_BASE_URL: "https://api.example.com" } as unknown as Env;
  const ask = (path: string, init?: RequestInit) => worker.fetch(new Request(`https://api.example.com${path}`, { ...init, headers: { "cf-connecting-ip": "7.7.7.7" } }), env);
  const feed = async (query = "") => {
    const response = await ask(`/v1/content/programmes${query}`);
    return { status: response.status, headers: response.headers, body: await response.json() as Feed };
  };
  const items = async () => (await feed()).body.items ?? [];
  const ids = async () => (await items()).map(item => item.id);
  /** The timer's hook, at a time of the test's choosing. */
  const read = (at: string) => gatherProgrammesIfDue(env, new Date(at));
  const kept = (key: string) => (raw.prepare("SELECT value FROM content_settings WHERE key=?").get(key) as { value: string } | undefined)?.value;
  const revision = () => Number(kept("programmes:revision") ?? 0);
  /** The paths of the site asked for since the last call. */
  const asked = () => site.asked.splice(0).map(each => each.url.slice(SITE.length));
  return { raw, env, site, ask, feed, items, ids, read, kept, revision, asked };
}

// A reading that fails says so in the log. That is what these tests ask of it, so it is kept off the test run's own output.
beforeEach(() => { vi.spyOn(console, "error").mockImplementation(() => undefined); });
afterEach(() => { vi.unstubAllGlobals(); vi.restoreAllMocks(); });

const T0 = "2026-12-09T12:12:00.000Z";
const MINUTE = 60_000, HOUR = 60 * MINUTE;
/** The time so long after T0. */
const later = (ms: number) => new Date(Date.parse(T0) + ms).toISOString();

const A: Shown = { n: 5001, date: "2026-11-20" };
const B: Shown = { n: 5002, date: "2026-11-27" };
const NOTICE: Shown = { n: 5003, date: "2027-01-02", section: "announcement" };

// MARK: - Gathering

describe("Gathering the site's own pages", () => {
  it("brings in the seminar of 4 October and the Monthly Ijtema's notice of 7 November, and the three lines", async () => {
    const { read, feed, asked } = await setup({ "/seminars": SEMINARS, "/announcements": ANNOUNCEMENTS, "/": HOME, [PATH_4319]: SEMINAR_4319, [PATH_4325]: NOTICE_4325 });
    expect(await read(T0)).toEqual({ at: T0, ok: true, rows: 2, added: 2, replaced: 0, waiting: 0, standing: 3 });
    // The two lists, the two programmes' own pages (the newest first), the home page: nothing else.
    expect(asked()).toEqual(["/seminars", "/announcements", PATH_4325, PATH_4319, "/"]);
    const { body } = await feed();
    expect(body.revision).toBe(revisionFloor(new Date(T0)) + 1);
    expect(body.standing).toEqual(LINES);
    expect(body.items).toEqual([
      { id: "announcement-4325-2026-11-07-mahana-ijtima-dar-ul-irfan-munarah", kind: "monthlyIjtema", title: "Mahana Ijtima Dar Ul Irfan Munarah",
        titleUrdu: programmeRows(ANNOUNCEMENTS, "announcement")[0]?.titleUrdu, startDate: "2026-11-07T00:00:00Z", datesAreApproximate: false,
        venue: "Munara, Chakwal, Pakistan", sourceUrl: `${SITE}${PATH_4325}` },
      { id: "seminar-4319-2026-10-04-aqalmand-log-kon-hain-mahana-ijtima-darulirfan-munarah-in-munara-chakwal-punjab", kind: "other",
        title: "Aqalmand Log Kon Hain (Mahana Ijtima Darulirfan Munarah)", titleUrdu: programmeRows(SEMINARS, "seminar")[0]?.titleUrdu,
        startDate: "2026-10-04T00:00:00Z", datesAreApproximate: false, venue: "Munara, Chakwal, Pakistan", sourceUrl: `${SITE}${PATH_4319}` },
    ]);
  });

  it("leaves what is dated before 7 September to the seed, and every announcement that is not a regular programme's notice where it is", async () => {
    expect(GATHER_FROM).toBe("2026-09-07");
    const early: Shown = { n: 4990, date: "2026-09-06" }, first: Shown = { n: 4991, date: "2026-09-07" };
    const tour: Shown = { n: 4992, date: "2026-12-20", section: "announcement", name: "2026-12-20-salana-tour-america" };
    const hours: Shown = { n: 4993, date: "2026-12-21", section: "announcement", name: "2026-12-21-itla-barae-mahana-ijtima" };
    const before: Shown = { n: 4994, date: "2026-09-05", section: "announcement" };
    const { read, ids, asked } = await setup(pagesOf([first, early], [tour, hours, before, NOTICE]));
    expect(await read(T0)).toMatchObject({ ok: true, rows: 2, added: 2 });
    expect(await ids()).toEqual([idOf(NOTICE), idOf(first)]);
    // Not one of the others' pages was opened.
    expect(asked()).toEqual(["/seminars", "/announcements", pathOf(NOTICE), pathOf(first), "/"]);
  });

  it("gives a notice the kind of the programme it announces", async () => {
    const salana: Shown = { n: 5010, date: "2027-06-05", section: "announcement", name: "2027-06-05-40-roza-salana-ijtima-2027" };
    const aitekaaf: Shown = { n: 5011, date: "2027-02-28", section: "announcement", name: "2027-02-28-ijtmai-aitkaaf" };
    const { read, items } = await setup(pagesOf([A], [salana, aitekaaf, NOTICE]));
    await read(T0);
    expect((await items()).map(item => [item.id, item.kind])).toEqual([[idOf(salana), "salanaIjtema"], [idOf(aitekaaf), "ramadanAitekaaf"], [idOf(NOTICE), "monthlyIjtema"], [idOf(A), "other"]]);
  });

  it("only adds and replaces: a programme that leaves a list's first page stays in the feed", async () => {
    const { read, ids, site } = await setup(pagesOf([A, B]));
    await read(T0);
    Object.assign(site.pages, pagesOf([B]));
    expect(await read(later(6 * HOUR))).toMatchObject({ ok: true, added: 0, replaced: 0 });
    expect(await ids()).toEqual([idOf(B), idOf(A)]);
  });

  it("changes nothing when the site does not answer, answers with an error, or sends lists with no programmes on them", async () => {
    const { read, feed, site, revision } = await setup(pagesOf([A]));
    await read(T0);
    const before = (await feed()).body, number = revision();
    site.down = true;
    expect(await read(later(6 * HOUR))).toMatchObject({ ok: false });
    site.down = false;
    Object.assign(site.pages, { "/seminars": 500, "/announcements": 503 });
    expect(await read(later(12 * HOUR))).toEqual({ at: later(12 * HOUR), ok: false, error: "/seminars answered 500; /announcements answered 503" });
    Object.assign(site.pages, { "/seminars": "<html><body>Maintenance</body></html>", "/announcements": "<html><body></body></html>" });
    expect(await read(later(18 * HOUR))).toMatchObject({ ok: false, error: "/seminars held no programmes; /announcements held no programmes" });
    expect((await feed()).body).toEqual(before);
    expect(revision()).toBe(number);
  });

  it("leaves the feed empty and its revision at nothing when the first reading fails", async () => {
    const { read, feed, site } = await setup({});
    site.down = true;
    expect(await read(T0)).toMatchObject({ ok: false });
    expect((await feed()).body).toEqual({ revision: 0, standing: [], items: [] });
  });

  it("goes on with the list that answered when the other does not", async () => {
    const { read, ids } = await setup({ ...pagesOf([A], [NOTICE]), "/announcements": 502 });
    expect(await read(T0)).toMatchObject({ ok: true, added: 1, note: "/announcements answered 502" });
    expect(await ids()).toEqual([idOf(A)]);
  });

  it("raises the revision once for a reading that changed programmes, and not at all for one that changed nothing", async () => {
    const { read, revision, site, asked } = await setup(pagesOf([A]));
    await read(T0);
    const first = revision();
    expect(first).toBe(revisionFloor(new Date(T0)) + 1);
    asked();
    expect(await read(later(6 * HOUR))).toMatchObject({ ok: true, added: 0, replaced: 0 });
    expect(revision()).toBe(first);
    // A programme whose row says the same again is not opened again; the home page waits for the day.
    expect(asked()).toEqual(["/seminars", "/announcements"]);
    Object.assign(site.pages, pagesOf([A, B], [NOTICE]));
    expect(await read(later(12 * HOUR))).toMatchObject({ ok: true, added: 2 });
    expect(revision()).toBe(revisionFloor(new Date(later(12 * HOUR))) + 1);
  });

  it("reads a programme again when its row on the list changes, and replaces it", async () => {
    const { read, items, site, revision } = await setup(pagesOf([A]));
    await read(T0);
    const first = revision(), moved: Shown = { ...A, venue: "Lahore, Pakistan", title: "Programme 5001, in Lahore" };
    Object.assign(site.pages, pagesOf([moved]));
    expect(await read(later(6 * HOUR))).toMatchObject({ ok: true, added: 0, replaced: 1 });
    expect(await items()).toEqual([{ id: idOf(A), kind: "other", title: "Programme 5001, in Lahore", titleUrdu: urduOf(A), startDate: "2026-11-20T00:00:00Z",
      datesAreApproximate: false, venue: "Lahore, Pakistan", sourceUrl: `${SITE}${pathOf(A)}` }]);
    expect(revision()).toBeGreaterThan(first);
  });

  it("knows a programme by its number on the site: a page the site renames keeps the id it was first given", async () => {
    const { read, items, site } = await setup(pagesOf([A]));
    await read(T0);
    const renamed: Shown = { ...A, name: "2026-11-20-jalsa-lahore" };
    Object.assign(site.pages, pagesOf([renamed]));
    expect(await read(later(6 * HOUR))).toMatchObject({ added: 0, replaced: 1 });
    expect((await items()).map(item => [item.id, item.sourceUrl])).toEqual([[idOf(A), `${SITE}${pathOf(renamed)}`]]);
  });

  it("keeps a seminar and a notice of the same number apart", async () => {
    const notice: Shown = { n: A.n, date: "2026-12-05", section: "announcement" };
    const { read, ids } = await setup(pagesOf([A], [notice]));
    expect(await read(T0)).toMatchObject({ added: 2 });
    expect(await ids()).toEqual([idOf(notice), idOf(A)]);
    expect(placeOf(`${SITE}${pathOf(notice)}`)).toEqual({ section: "announcement", number: "5001", name: nameOf(notice) });
  });

  it("asks no address but the site's own, and names itself as the seed tools do", async () => {
    const away = listPage([A]).replace(`${SITE}${pathOf(A)}`, `https://example.org${pathOf(A)}`);
    const { read, ids, site } = await setup({ ...pagesOf([B]), "/seminars": `${away}${listPage([B])}` });
    expect(await read(T0)).toMatchObject({ ok: true, rows: 1, added: 1 });
    expect(await ids()).toEqual([idOf(B)]);
    expect(site.asked.every(each => each.url.startsWith(`${SITE}/`) && each.agent === "Mozilla/5.0 (DarulIrfanAudit/1.0)")).toBe(true);
  });

  it("takes the list's day when the programme's own page gives none, and no programme without a name", async () => {
    const nameless: Shown = { ...B, title: "" };
    const { read, items, site } = await setup({ ...pagesOf([A, nameless], [NOTICE]), [pathOf(A)]: ownPage(A, false) });
    expect(await read(T0)).toMatchObject({ ok: true, rows: 3, added: 2, note: "not read: 5002" });
    expect((await items()).map(item => [item.id, item.startDate])).toEqual([[idOf(NOTICE), "2027-01-02T00:00:00Z"], [idOf(A), "2026-11-20T00:00:00Z"]]);
    // It is asked for again at the next reading, and taken once its page has a name.
    Object.assign(site.pages, { [pathOf(B)]: ownPage(B) });
    expect(await read(later(6 * HOUR))).toMatchObject({ added: 1 });
  });

  it("holds the 120 newest programmes", async () => {
    const { read, items, raw } = await setup(pagesOf([B]));
    const old = Array.from({ length: 120 }, (_, index): Programme => ({ id: `seminar-${1000 + index}-old`, kind: "other", title: `Old ${index}`,
      startDate: `2026-10-${String(1 + (index % 28)).padStart(2, "0")}T00:00:00Z`, datesAreApproximate: false, sourceUrl: `${SITE}/seminar/${1000 + index}/old.html` }));
    raw.prepare("INSERT INTO content_settings(key,value,updated_at) VALUES('programmes:feed',?,?)").run(JSON.stringify({ standing: [], items: old, listed: {} }), T0);
    expect(await read(T0)).toMatchObject({ added: 1 });
    const now = await items();
    expect(now).toHaveLength(120);
    expect(now[0]?.id).toBe(idOf(B));
    // The oldest day's lowest id is the one that went.
    expect(now.some(item => item.id === "seminar-1000-old")).toBe(false);
  });
});

describe("The regular programmes' lines", () => {
  it("are read from the home page once a day, and a changed line raises the revision", async () => {
    const { read, feed, site, revision, asked } = await setup(pagesOf([A]));
    await read(T0);
    const first = revision();
    asked();
    for (const hours of [6, 12, 18]) await read(later(hours * HOUR));
    expect(asked().filter(path => path === "/")).toEqual([]);
    site.pages["/"] = homePage([["MONTHLY IJTEMA", "Monthly Ijtema starts after Asr on the first Saturday"], HOME_CARDS[1] ?? ["", ""], HOME_CARDS[2] ?? ["", ""]]);
    expect(await read(later(24 * HOUR))).toMatchObject({ ok: true, added: 0, replaced: 0, standing: 3 });
    expect(asked()).toContain("/");
    expect((await feed()).body.standing?.[0]).toEqual({ id: "event-monthly-ijtema", details: "Monthly Ijtema starts after Asr on the first Saturday" });
    expect(revision()).toBeGreaterThan(first);
  });

  it("stay as they were when the home page does not answer or has no such block, and are asked for again at the next reading", async () => {
    const { read, feed, site, revision, asked } = await setup(pagesOf([A], [NOTICE]));
    await read(T0);
    const first = revision();
    site.pages["/"] = 500;
    expect(await read(later(24 * HOUR))).toMatchObject({ ok: true, standing: 3, note: "the home page answered 500" });
    site.pages["/"] = "<html><body><h3>Welcome</h3></body></html>";
    asked();
    expect(await read(later(30 * HOUR))).toMatchObject({ ok: true, standing: 3, note: "the home page held no regular programmes" });
    expect(asked()).toContain("/");
    expect((await feed()).body.standing).toEqual(LINES);
    expect(revision()).toBe(first);
  });

  it("are only the three programmes': a card that is none of them, or a line too long to be one, is left out", async () => {
    const { read, feed } = await setup({ ...pagesOf([A]), "/": homePage([["ONLINE ZIKR", "Every day"], ["SALANA IJTEMA", "x".repeat(301)], ["Ramadan Aitekaf", "The last ten days"]]) });
    expect(await read(T0)).toMatchObject({ ok: true, standing: 1 });
    expect((await feed()).body.standing).toEqual([{ id: "event-ramadan-aitekaaf", details: "The last ten days" }]);
  });
});

describe("How often the site is read", () => {
  it("is at most once in six hours, whatever the last reading did", async () => {
    const { read, site, asked } = await setup(pagesOf([A]));
    expect(await read(T0)).not.toBeNull();
    asked();
    expect(await read(later(6 * HOUR - MINUTE))).toBeNull();
    expect(asked()).toEqual([]);
    expect(await read(later(6 * HOUR))).not.toBeNull();
    site.down = true;
    expect(await read(later(12 * HOUR))).toMatchObject({ ok: false });
    expect(await read(later(12 * HOUR + 15 * MINUTE))).toBeNull();
  });

  it("opens six programmes' pages at most in one reading; the rest wait a quarter of an hour, while programmes are coming in", async () => {
    const many = Array.from({ length: 8 }, (_, index): Shown => ({ n: 5100 + index, date: `2026-11-${String(10 + index).padStart(2, "0")}` }));
    const { read, ids, asked } = await setup(pagesOf(many));
    expect(await read(T0)).toMatchObject({ ok: true, rows: 8, added: 6, waiting: 2 });
    expect(asked().filter(path => path.startsWith("/seminar/"))).toHaveLength(6);
    expect(await read(later(14 * MINUTE))).toMatchObject({ ok: true, added: 2, waiting: 0 });
    expect(await ids()).toEqual([...many].reverse().map(idOf));
    expect(await read(later(29 * MINUTE))).toBeNull();
  });
});

// MARK: - The feed and the record

describe("GET /v1/content/programmes", () => {
  it("is public and whole, newest programme first, and empty with revision 0 before the first reading", async () => {
    const { read, feed, ask } = await setup(pagesOf([A, B], [NOTICE]));
    const empty = await feed();
    expect([empty.status, empty.body]).toEqual([200, { revision: 0, standing: [], items: [] }]);
    await read(T0);
    const whole = await feed();
    expect(whole.headers.get("access-control-allow-origin")).toBe("*");
    expect(whole.headers.get("cache-control")).toBe("public, max-age=60");
    expect(whole.body.items?.map(item => item.id)).toEqual([idOf(NOTICE), idOf(B), idOf(A)]);
    expect((await ask("/v1/content/programmes", { method: "HEAD" })).status).toBe(200);
    expect((await ask("/v1/content/programmes", { method: "POST" })).status).not.toBe(200);
  });

  it("answers `unchanged` to an app that holds this revision, and the whole feed to any other", async () => {
    const { read, feed, revision } = await setup(pagesOf([A]));
    await read(T0);
    const number = revision();
    expect((await feed(`?since=${number}`)).body).toEqual({ revision: number, unchanged: true });
    for (const since of [0, number - 1, number + 5]) expect((await feed(`?since=${since}`)).body.items).toHaveLength(1);
    for (const bad of ["-1", "1.5", "abc"]) expect((await feed(`?since=${bad}`)).status).toBe(400);
  });

  it("gives what can be read of a stored document that is damaged, and nothing of one that cannot be read at all", async () => {
    const { feed, raw } = await setup({});
    const good: Programme = { id: "seminar-1-a", kind: "other", title: "A", startDate: "2026-10-01T00:00:00Z", datesAreApproximate: false, sourceUrl: `${SITE}/seminar/1/a.html` };
    raw.prepare("INSERT INTO content_settings(key,value,updated_at) VALUES('programmes:revision','7',?)").run(T0);
    raw.prepare("INSERT INTO content_settings(key,value,updated_at) VALUES('programmes:feed',?,?)").run(JSON.stringify({ standing: [LINES[0], { id: 4 }, "x"], items: [good, { id: "no-title" }, null] }), T0);
    expect((await feed()).body).toEqual({ revision: 7, standing: [LINES[0]], items: [good] });
    raw.prepare("UPDATE content_settings SET value='{not json' WHERE key='programmes:feed'").run();
    expect((await feed()).body).toEqual({ revision: 7, standing: [], items: [] });
  });
});

describe("The record of the last reading", () => {
  it("is shown to the staff, and a site that does not answer is not the platform being unwell", async () => {
    const { read, ask, env, site } = await setup(pagesOf([A]));
    site.down = true;
    await read(T0);
    const record: ProgrammesRead = await programmesRead(env);
    expect(record).toMatchObject({ at: T0, ok: false });
    const health = await (await ask("/admin/api/health")).json() as { ok: boolean; programmes: ProgrammesRead };
    expect(health.programmes).toEqual(record);
    expect(health.ok).toBe(true);
    expect((await ask("/health")).status).toBe(200);
  });
});
