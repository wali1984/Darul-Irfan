import type { Env } from "./contracts";
import { json } from "./util";
import { revisionFloor } from "./content";
import { SITE, canonicalText, hasClass, keep, page as sitePage, read, setting, siteDate, slugFromURL, textOf, within, type El, type Page } from "./lectures";

// The programmes feed (owner 2026-12-09: "Under Discover->Silsila->Regular
// Programs are not synced with website. Fix it to get these feeds from
// naqshbnadiaowaisiah.org for now"). The apps' programmes were read from the
// seed alone, so what the Silsila's site added reached a reader only inside
// the next build. The platform gathers them from the site itself and every app
// asks it. The contract is pw/PROGRAMMES_FEED_CONTRACT.md.
//
// Three things are gathered: the site's seminars; the notices of the three
// regular programmes (the Monthly Ijtema, the Salana Ijtema, the Ramadan
// Aitekaaf) among its announcements; and the line the home page gives each of
// the three. A dated item is the row the seed tools build for a seminar
// (Tools/ContentIngest/updates.py parse_update), read from the programme's own
// page. Everything is kept in content_settings: there is no table.

const FEED = "programmes:feed", REVISION = "programmes:revision", READ = "programmes:read";

/** Programmes dated before this are the seed's alone: the seed of every build that knows this feed
 *  holds the site's seminars up to 6 September 2026. */
export const GATHER_FROM = "2026-09-07";
/** The site's lists are read at most this often, and its home page at most this often. */
const EVERY_MS = 6 * 3_600_000, HOME_EVERY_MS = 24 * 3_600_000;
/** After a reading that brought programmes in and left others waiting their turn, this soon: the
 *  timer's next visit, a quarter of an hour later (a minute less, not to miss it by a second). */
const WAITING_MS = 14 * 60_000;
/** Programme pages opened in one reading. */
const PAGES_PER_READ = 6;
/** Dated programmes the document holds: the newest. */
const HELD = 120;
/** The longest line a regular programme is given. */
const LINE = 300;

export type Section = "seminar" | "announcement";
export type RegularKind = "monthlyIjtema" | "salanaIjtema" | "ramadanAitekaaf";
/** A dated programme, as a row of the seed's events.json. */
export type Programme = Record<string, string | boolean>;
/** The line the site's home page gives a regular programme. */
export interface Standing { id: string; details: string }
/** One programme of a list's page (the date as YYYY-MM-DD). */
export interface ProgrammeRow { section: Section; number: string; href: string; titleUrdu: string; date: string | null; venue: string | null }
/** What a programme's own page says of it. */
export interface ProgrammePage { title: string; titleUrdu: string | null; date: string | null; venue: string | null }

interface Held { standing: Standing[]; standingAt?: string; items: Programme[]; listed: Record<string, string> }

export interface ProgrammesRead {
  at?: string; ok?: boolean; error?: string;
  /** Programmes the two lists held from GATHER_FROM on; those added and replaced; those still waiting their turn. */
  rows?: number; added?: number; replaced?: number; waiting?: number;
  /** How many of the three regular programmes have their line. */
  standing?: number;
  note?: string;
}

// MARK: - The site's pages

const LISTS: ReadonlyArray<readonly [Section, string]> = [["seminar", "/seminars"], ["announcement", "/announcements"]];
const PLACE = /^\/(seminar|announcement)\/(\d+)\/([^/?#]+)$/;

/** A programme's section, its number on the site and the name of its page, from its address; null for any other address. */
export function placeOf(address: string): { section: Section; number: string; name: string } | null {
  if (!address.startsWith(`${SITE}/`)) return null;
  const parts = PLACE.exec(address.slice(SITE.length));
  if (!parts) return null;
  return { section: parts[1] as Section, number: parts[2] ?? "", name: (parts[3] ?? "").replace(/\.html?$/i, "").toLowerCase() };
}

/** The span that follows the first span of class `icon` among `spans`: the site writes a place and a
 *  day as an empty icon and the words beside it. */
function beside(page: Page, spans: El[], icon: string): string | null {
  const at = spans.findIndex(span => hasClass(span, icon));
  const next = at < 0 ? undefined : spans[at + 1];
  if (!next || next.attrs.get("class")?.includes("icon-")) return null;
  return canonicalText(textOf(page, next)) || null;
}

/** The programmes of one page of /seminars or /announcements, in the page's order. A programme's
 *  place and day are read only from inside its own block. */
export function programmeRows(html: string, section: Section): ProgrammeRow[] {
  const page = read(html);
  const divs = page.all.filter(el => el.name === "div"), spans = page.all.filter(el => el.name === "span");
  const rows: ProgrammeRow[] = [];
  for (const link of page.all) {
    if (link.name !== "a" || link.attrs.get("data-linktype") !== "event-title") continue;
    const href = link.attrs.get("href");
    const place = href === undefined ? null : placeOf(href);
    if (href === undefined || !place || place.section !== section) continue;
    let box: El | undefined;
    for (const div of divs) if (within(link, div) && (!box || div.start > box.start)) box = div;
    const holder = box;
    const inside = holder ? spans.filter(span => within(span, holder)) : [];
    const day = beside(page, inside, "icon-calendar");
    rows.push({
      section, number: place.number, href,
      titleUrdu: canonicalText(link.attrs.get("data-title") || textOf(page, link)),
      date: day === null ? null : siteDate(day),
      venue: beside(page, inside, "icon-pointer"),
    });
  }
  return rows;
}

const PAGE_DATE = /^(\d{1,2})-(\d{1,2})-(\d{4})$/;

/** "04-10-2026" (day, month, year: how a programme's own page writes its day) as 2026-10-04. */
function pageDate(text: string): string | null {
  const parts = PAGE_DATE.exec(text);
  if (!parts) return null;
  const day = Number(parts[1]), month = Number(parts[2]), year = Number(parts[3]);
  const real = new Date(Date.UTC(year, month - 1, day));
  if (year < 1 || real.getUTCFullYear() !== year || real.getUTCMonth() !== month - 1 || real.getUTCDate() !== day) return null;
  return `${parts[3]}-${String(month).padStart(2, "0")}-${String(day).padStart(2, "0")}`;
}

/** updates.parse_update: a programme's own page. Its English heading without the "by" line, its Urdu
 *  heading, its day and its place; null when the page is not laid out as a programme's page. */
export function programmePage(html: string): ProgrammePage | null {
  const page = read(html);
  const main = page.all.find(el => hasClass(el, "c-layout-sidebar-content"));
  if (!main) return null;
  const inside = page.all.filter(el => within(el, main));
  const heading = inside.find(el => el.name === "h1");
  if (!heading) return null;
  const by = inside.find(el => hasClass(el, "by-author") && within(el, heading));
  const title = canonicalText(textOf(page, by ? { ...heading, innerEnd: by.start } : heading));
  const urdu = inside.find(el => hasClass(el, "listing-urdu-heading"));
  const spans = inside.filter(el => el.name === "span");
  const day = beside(page, spans, "icon-calendar");
  return {
    title,
    titleUrdu: urdu ? canonicalText(textOf(page, urdu)) || null : null,
    date: day === null ? null : pageDate(day),
    venue: beside(page, spans, "icon-pointer"),
  };
}

// MARK: - The regular programmes

const MONTHLY = /(?:^|-)(?:mahana|monthly)(?:-[a-z]+)?-ijt[ie]ma+h?(?:-|$)/;
const SALANA = /(?:^|-)(?:salana|annual|yearly)(?:-[a-z]+){0,2}-ijt[ie]ma+h?(?:-|$)/;
const AITEKAAF = /(?:^|-)(?:ai|ae|a|i|e)t[ie]?ka{1,2}f(?:-|$)/;
/** A page named as a notice about a programme (its hours, a change, a postponement), not as the programme. */
const ABOUT = /(?:^|-)(?:itt?i?la+|information|notice|postponed?|cancell?ed|change[ds]?)(?:-|$)/;
/** The same in an Urdu heading: a notice, postponed, cancelled, deferred, a change. */
const ABOUT_URDU = ["اطلاع", "ملتوی", "منسوخ", "موخر", "مؤخر", "تبدیلی"];

/** Which regular programme an announcement is the notice of, from the name of its page and its Urdu
 *  heading; null for every other announcement (a tour, a visit, meeting hours, news), and for a
 *  notice about a programme that is not the programme itself. */
export function regularKind(name: string, titleUrdu = ""): RegularKind | null {
  const words = name.toLowerCase();
  if (ABOUT.test(words) || ABOUT_URDU.some(word => titleUrdu.includes(word))) return null;
  if (MONTHLY.test(words)) return "monthlyIjtema";
  if (SALANA.test(words)) return "salanaIjtema";
  return AITEKAAF.test(words) ? "ramadanAitekaaf" : null;
}

const STANDING_IDS: ReadonlyArray<readonly [RegExp, string]> = [
  [/monthly|mahana/, "event-monthly-ijtema"],
  [/salana|annual|yearly/, "event-salana-ijtema"],
  [/(?:ai|ae|a|i|e)t[ie]?ka{1,2}f/, "event-ramadan-aitekaaf"],
];
const CARD = "small-box-background";

/** The home page's block of standing programmes: each card's heading says which of the three it is,
 *  and its line is that programme's words. In the contract's order, each programme once. */
export function standingLines(html: string): Standing[] {
  const first = html.indexOf(CARD);
  if (first < 0) return [];
  // The home page is large (its pictures are written into it); only the cards' own part is read.
  const from = Math.max(0, html.lastIndexOf("<div", first)), to = Math.min(html.length, html.lastIndexOf(CARD) + 2_000);
  const page = read(html.slice(from, to));
  const found = new Map<string, string>();
  for (const card of page.all) {
    if (card.name !== "div" || !hasClass(card, CARD)) continue;
    const heading = page.all.find(el => el.name === "h3" && within(el, card)), line = page.all.find(el => el.name === "p" && within(el, card));
    if (!heading || !line) continue;
    const name = canonicalText(textOf(page, heading)).toLowerCase(), details = canonicalText(textOf(page, line));
    const id = STANDING_IDS.find(([words]) => words.test(name))?.[1];
    if (id && details && details.length <= LINE && !found.has(id)) found.set(id, details);
  }
  return STANDING_IDS.map(([, id]) => id).filter(id => found.has(id)).map(id => ({ id, details: found.get(id) ?? "" }));
}

// MARK: - An item

/** The programme a row of a list is, built from its own page. `keepID`: the id it was first given.
 *  Null when the page gives it no name or no day can be had. */
export function programme(row: ProgrammeRow, page: ProgrammePage, keepID?: string): Programme | null {
  const date = page.date ?? row.date, titleUrdu = page.titleUrdu ?? (row.titleUrdu || null), venue = page.venue ?? row.venue;
  const place = placeOf(row.href);
  if (!page.title || !date || !place) return null;
  const kind = row.section === "seminar" ? "other" : regularKind(place.name, row.titleUrdu);
  if (!kind) return null;
  return {
    id: keepID ?? slugFromURL(row.href), kind, title: page.title,
    ...(titleUrdu ? { titleUrdu } : {}),
    startDate: `${date}T00:00:00Z`, datesAreApproximate: false,
    ...(venue ? { venue } : {}),
    sourceUrl: row.href,
  };
}

/** A programme's section and number, as one word: what it is known by. */
const keyOf = (address: unknown) => { const place = typeof address === "string" ? placeOf(address) : null; return place ? `${place.section}/${place.number}` : null; };
/** What a list's row says of a programme, as one word: a row that says the same again is not read again. */
const said = (row: ProgrammeRow) => JSON.stringify([row.href, row.titleUrdu, row.date, row.venue]);
const newestFirst = (a: Programme, b: Programme) => {
  const first = String(a.startDate), second = String(b.startDate);
  if (first !== second) return first < second ? 1 : -1;
  return String(a.id) < String(b.id) ? 1 : String(a.id) > String(b.id) ? -1 : 0;
};

// MARK: - What is held

function isProgramme(item: unknown): item is Programme {
  if (!item || typeof item !== "object" || Array.isArray(item)) return false;
  const row = item as Programme;
  return typeof row.id === "string" && typeof row.title === "string" && typeof row.startDate === "string";
}
const isStanding = (entry: unknown): entry is Standing => !!entry && typeof entry === "object"
  && typeof (entry as Standing).id === "string" && typeof (entry as Standing).details === "string";

async function held(env: Env): Promise<Held> {
  try {
    const doc = JSON.parse((await setting(env, FEED)) ?? "{}") as Partial<Held> | null;
    if (!doc || typeof doc !== "object" || Array.isArray(doc)) throw new Error("not a document");
    const listed = doc.listed && typeof doc.listed === "object" && !Array.isArray(doc.listed) ? doc.listed : {};
    return {
      standing: Array.isArray(doc.standing) ? doc.standing.filter(isStanding).map(entry => ({ id: entry.id, details: entry.details })) : [],
      ...(typeof doc.standingAt === "string" ? { standingAt: doc.standingAt } : {}),
      items: Array.isArray(doc.items) ? doc.items.filter(isProgramme) : [],
      listed: Object.fromEntries(Object.entries(listed).filter((entry): entry is [string, string] => typeof entry[1] === "string")),
    };
  } catch { return { standing: [], items: [], listed: {} }; }
}

/** What the last reading did; an empty record before the first. */
export async function programmesRead(env: Env): Promise<ProgrammesRead> {
  try {
    const state: unknown = JSON.parse((await setting(env, READ)) ?? "{}");
    return state && typeof state === "object" && !Array.isArray(state) ? state as ProgrammesRead : {};
  } catch { return {}; }
}

function due(state: ProgrammesRead, now: Date): boolean {
  const last = Date.parse(state.at ?? "");
  if (!Number.isFinite(last)) return true;
  // Sooner only after a reading that itself brought programmes in and left others waiting.
  const moving = state.ok === true && (state.waiting ?? 0) > 0 && (state.added ?? 0) + (state.replaced ?? 0) > 0;
  return now.getTime() - last >= (moving ? WAITING_MS : EVERY_MS);
}

// MARK: - A reading

/** One reading of the site. It only adds and replaces: a programme that has left a list's first page
 *  stays, and a list or a home page that does not answer changes nothing of what it would have given. */
async function gather(env: Env, now: Date): Promise<ProgrammesRead> {
  const at = now.toISOString(), doc = await held(env), notes: string[] = [];
  const wanted: ProgrammeRow[] = [];
  let answered = 0;
  for (const [section, path] of LISTS) {
    const list = await sitePage(path);
    if (list.status !== 200) { notes.push(`${path} answered ${list.status}`); continue; }
    const rows = programmeRows(list.text, section);
    if (!rows.length) { notes.push(`${path} held no programmes`); continue; }
    answered += 1;
    for (const row of rows) {
      if (row.date === null || row.date < GATHER_FROM) continue;
      const place = placeOf(row.href);
      if (section === "announcement" && !(place && regularKind(place.name, row.titleUrdu))) continue;
      wanted.push(row);
    }
  }
  if (!answered) throw new Error(notes.join("; ") || "no list answered");

  const byKey = new Map<string, Programme>();
  for (const item of doc.items) { const key = keyOf(item.sourceUrl); if (key && !byKey.has(key)) byKey.set(key, item); }
  const ids = new Set(doc.items.map(item => String(item.id)));
  let added = 0, replaced = 0, waiting = 0, pages = 0, quiet = false;
  const unread: string[] = [];
  for (const row of [...wanted].sort((a, b) => (a.date ?? "") < (b.date ?? "") ? 1 : (a.date ?? "") > (b.date ?? "") ? -1 : 0)) {
    const key = `${row.section}/${row.number}`, was = byKey.get(key);
    if (was && doc.listed[key] === said(row)) continue;
    if (pages >= PAGES_PER_READ) { waiting += 1; continue; }
    pages += 1;
    const answer = await sitePage(row.href);
    const own = answer.status === 200 ? programmePage(answer.text) : null;
    const item = own ? programme(row, own, was ? String(was.id) : undefined) : null;
    if (!item) { unread.push(row.number); continue; }
    // An id another programme already has is not given twice.
    if (!was && ids.has(String(item.id))) { unread.push(row.number); continue; }
    doc.listed[key] = said(row);
    if (was && JSON.stringify(was) === JSON.stringify(item)) { quiet = true; continue; }
    if (was) { doc.items[doc.items.indexOf(was)] = item; replaced += 1; } else { doc.items.push(item); ids.add(String(item.id)); added += 1; }
    byKey.set(key, item);
  }
  if (unread.length) notes.push(`not read: ${unread.join(", ")}`);

  // The home page's lines, once a day: a page that does not answer, or has no block, leaves them as they were.
  let lines = false;
  const homeRead = Date.parse(doc.standingAt ?? "");
  if (!Number.isFinite(homeRead) || now.getTime() - homeRead >= HOME_EVERY_MS) {
    const home = await sitePage("/");
    const standing = home.status === 200 ? standingLines(home.text) : [];
    if (!standing.length) notes.push(home.status === 200 ? "the home page held no regular programmes" : `the home page answered ${home.status}`);
    else {
      lines = JSON.stringify(standing) !== JSON.stringify(doc.standing);
      doc.standing = standing;
      doc.standingAt = at;
      quiet = true;
    }
  }

  doc.items.sort(newestFirst);
  doc.items = doc.items.slice(0, HELD);
  const kept = new Set(doc.items.map(item => keyOf(item.sourceUrl)));
  doc.listed = Object.fromEntries(Object.entries(doc.listed).filter(([key]) => kept.has(key)));

  const changed = added + replaced > 0 || lines;
  const state: ProgrammesRead = { at, ok: true, rows: wanted.length, added, replaced, waiting, standing: doc.standing.length, ...(notes.length ? { note: notes.join("; ").slice(0, 500) } : {}) };
  const writes: D1PreparedStatement[] = [];
  if (changed || quiet) writes.push(keep(env, FEED, JSON.stringify(doc), at));
  // The revision is raised once, in the batch of the changes it stands for, numbered by the clock as the pools' is.
  if (changed) writes.push(
    env.DB.prepare("INSERT OR IGNORE INTO content_settings(key,value,updated_at) VALUES(?,'0',?)").bind(REVISION, at),
    env.DB.prepare("UPDATE content_settings SET value=CAST(MAX(CAST(value AS INTEGER),?)+1 AS TEXT),updated_at=? WHERE key=?").bind(revisionFloor(now), at, REVISION),
  );
  writes.push(keep(env, READ, JSON.stringify(state), at));
  await env.DB.batch(writes);
  return state;
}

/** The timer's hook. It reads the site only when a reading is due, and never throws: a reading that
 *  fails changes nothing but the record of what happened. */
export async function gatherProgrammesIfDue(env: Env, now = new Date()): Promise<ProgrammesRead | null> {
  try {
    const before = await programmesRead(env);
    if (!due(before, now)) return null;
    const at = now.toISOString();
    // The time is taken first, and nothing is left waiting: a reading that is cut short is not
    // started again at the timer's next visit.
    await keep(env, READ, JSON.stringify({ ...before, at, waiting: 0 }), at).run();
    try {
      return await gather(env, now);
    } catch (error) {
      const message = (error instanceof Error ? error.message : String(error)).slice(0, 300);
      const failed: ProgrammesRead = { at, ok: false, error: message };
      await keep(env, READ, JSON.stringify(failed), at).run();
      console.error(`programmes read failed: ${message}`);
      return failed;
    }
  } catch (error) {
    console.error("programmes read could not start", error instanceof Error ? error.message : "unknown error");
    return null;
  }
}

// MARK: - The public feed

/** GET /v1/content/programmes?since= - public: the regular programmes' lines and every dated programme
 *  held, newest first; or `unchanged` when the app already holds this revision. */
export async function programmesFeed(env: Env, url: URL): Promise<Response> {
  const since = Number(url.searchParams.get("since") ?? 0);
  if (!Number.isInteger(since) || since < 0) return json({ error: "Invalid revision" }, { status: 400 });
  const headers = { "content-type": "application/json; charset=utf-8", "cache-control": "public, max-age=60", "x-content-type-options": "nosniff" };
  // The revision is read before the document: an answer may then hold a change newer than its number
  // (the app asks again and gets it again), never a number newer than what it holds.
  const value = Number((await setting(env, REVISION)) ?? 0);
  const revision = Number.isInteger(value) && value > 0 ? value : 0;
  if (since > 0 && since === revision) return new Response(JSON.stringify({ revision, unchanged: true }), { headers });
  const doc = await held(env);
  return new Response(JSON.stringify({ revision, standing: doc.standing, items: [...doc.items].sort(newestFirst) }), { headers });
}
