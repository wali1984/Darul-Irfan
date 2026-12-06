import type { Env } from "./contracts";
import { cleanBody, cleanText, json, validHTTPURL } from "./util";
import { baseline, chunkKey, revisionFloor, stored, type Baseline, type Unit, type Who, type Work } from "./content";

// Pools (owner 2026-12-05): lists the Markaz keeps on the platform, of ayat,
// narrations and sayings of the Sheikh. The apps show them (the first, `zikr`,
// at the head of the Zikr page) and the Markaz changes them from the console:
// a change is live at once, with no build. The contract is
// pw/CONTENT_POOLS_CONTRACT.md.
//
// An ayah and a narration are references. Every app shows them from its own
// bundled text, and the console shows them from the baseline with what is
// published laid over, so nothing here is a second copy of the Qur'an's Arabic
// or of a narration. Only a saying's words are kept.

const POOL_ID = /^[a-z0-9][a-z0-9-]{0,39}$/;
const ITEM_ID = /^pi-[0-9a-f]{16}$/;
const CHUNK_ID = /^[A-Za-z0-9._-]{1,40}$/;
const AYAH_REF = /^([1-9]\d{0,2}):([1-9]\d{0,2})(?:-([1-9]\d{0,2}))?$/;
/** The longest run of ayat one item may be. */
const MAX_RUN = 10;
const TARAJUM_UR = "translation:akram-ut-tarajum-ur", TARAJUM_EN = "translation:akram-ut-tarajum-en";
const REVISION = "pools:revision";
const RESERVED = new Set(["lookup"]);
type Kind = "ayah" | "hadith" | "saying";
const KINDS: Kind[] = ["ayah", "hadith", "saying"];

interface PoolRow { id: string; title: string; title_urdu: string | null; note: string | null; position: number }
interface ItemRow {
  id: string; pool_id: string; kind: Kind; ref: string | null; chunk: string | null;
  text_urdu: string | null; text_english: string | null; attribution_urdu: string | null; attribution_english: string | null;
  link: string | null; note: string | null; shown: number; position: number;
  added_by: string; added_at: string; updated_by: string | null; updated_at: string; added_name?: string | null;
}
/** What the console shows for a reference. */
interface Shown { label: string; arabic?: string; urdu?: string; english?: string }

const forbidden = (error = "Changing a pool is for the Markaz and the app's admins.") => json({ error }, { status: 403 });
const notFound = (error = "Not found") => json({ error }, { status: 404 });
const badRequest = (error: string) => json({ error }, { status: 400 });
const conflict = (error: string) => json({ error }, { status: 409 });
const newID = () => `pi-${crypto.randomUUID().replace(/-/g, "").slice(0, 16)}`;

const canEdit = (who: Who) => who.superAdmin || who.role === "approver" || who.role === "manager";
const canCreate = (who: Who) => who.superAdmin || who.role === "manager";

// MARK: - References

/** An ayah reference as it is kept: 'S:A', or 'S:A-B' for a run. Null when it is not one. */
export function ayahRef(value: unknown): { ref: string; surah: number; from: number; to: number } | null {
  if (typeof value !== "string") return null;
  const match = AYAH_REF.exec(value.trim().replace(/\s+/g, "").replace(/[–—]/g, "-"));
  if (!match) return null;
  const surah = Number(match[1]), from = Number(match[2]), to = Number(match[3] ?? match[2]);
  if (surah > 114 || to < from || to - from >= MAX_RUN) return null;
  return { ref: from === to ? `${surah}:${from}` : `${surah}:${from}-${to}`, surah, from, to };
}

// A chunk of the baseline is read for many items of a pool at a time; a few are kept a short while.
const chunks = new Map<string, { at: number; units: Unit[] }>();

/** Tests start from nothing. */
export function forgetPoolTexts(): void { chunks.clear(); }

async function unitsOf(env: Env, base: Baseline, workID: string, chunkID: string): Promise<Unit[] | null> {
  const key = chunkKey(base, workID, chunkID);
  const held = chunks.get(key);
  if (held && Date.now() - held.at < 300_000) return held.units;
  const file = await stored<{ units?: Unit[] }>(env, key);
  if (!file || !Array.isArray(file.units)) return null;
  if (chunks.size >= 16) chunks.delete(chunks.keys().next().value as string);
  chunks.set(key, { at: Date.now(), units: file.units });
  return file.units;
}

const workOf = (base: Baseline, id: string): Work | null => base.works.find(work => work.id === id) ?? null;
const hadithWork = (base: Baseline, ref: string): Work | null => {
  const work = workOf(base, `hadith:${ref.split("|")[0] ?? ""}`);
  return work && work.kind === "hadith" ? work : null;
};

/** What was published over the baseline for these units of one work: `${key}\u0000${field}` -> text. */
async function publishedOver(env: Env, base: Baseline, workID: string, keys: string[]): Promise<Map<string, string>> {
  const over = new Map<string, string>();
  const unique = [...new Set(keys)];
  for (let start = 0; start < unique.length; start += 80) {
    const part = unique.slice(start, start + 80);
    const rows = await env.DB.prepare(`SELECT unit_key,field,text FROM content_published WHERE work_id=? AND rev>? AND unit_key IN (${part.map(() => "?").join(",")})`)
      .bind(workID, base.corrections, ...part).all<{ unit_key: string; field: string; text: string }>();
    for (const row of rows.results ?? []) over.set(`${row.unit_key}\u0000${row.field}`, row.text);
  }
  return over;
}

const arabicOf = (unit: Unit): string => {
  const context = Array.isArray(unit.context) ? unit.context as { label?: string; text?: string }[] : [];
  return context.find(item => item.label === "Arabic")?.text ?? "";
};
const englishOf = (unit: Unit): string => {
  const context = Array.isArray(unit.context) ? unit.context as { label?: string; text?: string }[] : [];
  return context.find(item => item.label === "English")?.text ?? "";
};

/** The text of several references at once, each chunk and each work asked once. Items that are not found are left out. */
async function textsFor(env: Env, base: Baseline, items: { id: string; kind: Kind; ref: string | null; chunk: string | null }[]): Promise<Map<string, Shown>> {
  const wanted = new Map<string, { work: string; chunk: string }>();
  const keysByWork = new Map<string, string[]>();
  const want = (work: string, chunk: string, keys: string[]) => {
    wanted.set(`${work}\u0000${chunk}`, { work, chunk });
    keysByWork.set(work, [...(keysByWork.get(work) ?? []), ...keys]);
  };
  for (const item of items) {
    if (item.kind === "ayah") {
      const at = ayahRef(item.ref);
      if (!at) continue;
      const keys = Array.from({ length: at.to - at.from + 1 }, (_, index) => `${at.surah}:${at.from + index}`);
      for (const work of [TARAJUM_UR, TARAJUM_EN]) if (workOf(base, work)) want(work, String(at.surah), keys);
    } else if (item.kind === "hadith" && item.ref && item.chunk) {
      const work = hadithWork(base, item.ref);
      if (work) want(work.id, item.chunk, [item.ref]);
    }
  }
  const loaded = new Map<string, Map<string, Unit>>();
  await Promise.all([...wanted.entries()].map(async ([name, { work, chunk }]) => {
    const units = await unitsOf(env, base, work, chunk);
    if (units) loaded.set(name, new Map(units.map(unit => [unit.key, unit])));
  }));
  const over = new Map<string, Map<string, string>>();
  await Promise.all([...keysByWork.entries()].map(async ([work, keys]) => { over.set(work, await publishedOver(env, base, work, keys)); }));
  const field = (work: string, unit: Unit, name: string): string | undefined =>
    over.get(work)?.get(`${unit.key}\u0000${name}`) ?? (typeof unit.fields[name] === "string" ? unit.fields[name] : undefined);

  const out = new Map<string, Shown>();
  for (const item of items) {
    if (item.kind === "ayah") {
      const at = ayahRef(item.ref);
      if (!at) continue;
      const keys = Array.from({ length: at.to - at.from + 1 }, (_, index) => `${at.surah}:${at.from + index}`);
      const run = (work: string) => {
        const units = loaded.get(`${work}\u0000${at.surah}`);
        const found = keys.map(key => units?.get(key));
        return found.every((unit): unit is Unit => !!unit) ? found : null;
      };
      const urdu = run(TARAJUM_UR), english = run(TARAJUM_EN);
      const first = urdu ?? english;
      if (!first) continue;
      const surahName = (workOf(base, urdu ? TARAJUM_UR : TARAJUM_EN)?.chunks.find(chunk => chunk.id === String(at.surah))?.label ?? "").replace(/^\d+\.\s*/, "");
      out.set(item.id, {
        label: `${surahName ? `${surahName} ` : "Qur'an "}${at.ref}`,
        arabic: first.map(arabicOf).filter(Boolean).join(" ") || undefined,
        urdu: urdu?.map(unit => field(TARAJUM_UR, unit, "text") ?? "").join(" ") || undefined,
        english: english?.map(unit => field(TARAJUM_EN, unit, "text") ?? "").join(" ") || undefined,
      });
    } else if (item.kind === "hadith" && item.ref && item.chunk) {
      const work = hadithWork(base, item.ref);
      const unit = work ? loaded.get(`${work.id}\u0000${item.chunk}`)?.get(item.ref) : undefined;
      if (!work || !unit) continue;
      out.set(item.id, {
        label: `${work.title} ${unit.label ?? ""}`.trim(),
        arabic: arabicOf(unit) || undefined,
        // The narration's words without its chain where the collection has them apart, as the apps show it.
        urdu: field(work.id, unit, "urduText") ?? field(work.id, unit, "text_ur"),
        english: englishOf(unit) || undefined,
      });
    }
  }
  return out;
}

/** A narration by its collection and the number printed beside it: its reference and chunk, or null. */
async function hadithByNumber(env: Env, base: Baseline, work: Work, number: string): Promise<{ ref: string; chunk: string } | null> {
  const wantedNumber = Number(number);
  const range = (label: string): [string, string] => {
    const match = /^Nos?\.\s*(.+?)(?:–(.+))?$/.exec(label);
    return match ? [match[1]!.trim(), (match[2] ?? match[1]!).trim()] : ["", ""];
  };
  const near = work.chunks.filter(chunk => {
    const [first, last] = range(chunk.label);
    if (first === number || last === number) return true;
    const low = Number(first), high = Number(last);
    return Number.isFinite(wantedNumber) && Number.isFinite(low) && Number.isFinite(high) && low <= wantedNumber && wantedNumber <= high;
  }).slice(0, 4);
  for (const chunk of near) {
    const unit = (await unitsOf(env, base, work.id, chunk.id))?.find(item => item.label === `No. ${number}`);
    if (unit) return { ref: unit.key, chunk: chunk.id };
  }
  return null;
}

// MARK: - The revision

async function revisionNow(env: Env): Promise<number> {
  const row = await env.DB.prepare("SELECT value FROM content_settings WHERE key=?").bind(REVISION).first<{ value: string }>();
  const value = Number(row?.value ?? 0);
  return Number.isInteger(value) && value > 0 ? value : 0;
}

/** Raises the pools' revision, in the same batch as the change it stands for. It is numbered by the
 *  clock like the corrections' revisions, and one statement raises it, so two changes never share one. */
function raised(env: Env, now: Date): D1PreparedStatement[] {
  const at = now.toISOString();
  return [
    env.DB.prepare("INSERT OR IGNORE INTO content_settings(key,value,updated_at) VALUES(?,'0',?)").bind(REVISION, at),
    env.DB.prepare("UPDATE content_settings SET value=CAST(MAX(CAST(value AS INTEGER),?)+1 AS TEXT),updated_at=? WHERE key=?").bind(revisionFloor(now), at, REVISION),
  ];
}

const logged = (env: Env, who: Who, pool: string, item: string | null, action: string, before: unknown, after: unknown, now: Date) =>
  env.DB.prepare("INSERT INTO content_pool_log(pool_id,item_id,action,before_json,after_json,by,at) VALUES(?,?,?,?,?,?,?)")
    .bind(pool, item, action, before === null ? null : JSON.stringify(before), after === null ? null : JSON.stringify(after), who.memberID, now.toISOString());

// MARK: - The public feed

function feedItem(row: ItemRow): Record<string, unknown> | null {
  if (row.kind === "ayah") {
    const at = ayahRef(row.ref);
    return at ? { id: row.id, kind: "ayah", surah: at.surah, from: at.from, to: at.to } : null;
  }
  if (row.kind === "hadith") return row.ref ? { id: row.id, kind: "hadith", ref: row.ref } : null;
  if (!row.text_urdu && !row.text_english) return null;
  return {
    id: row.id, kind: "saying",
    ...(row.text_urdu ? { urdu: row.text_urdu } : {}), ...(row.text_english ? { english: row.text_english } : {}),
    ...(row.attribution_urdu ? { attributionUrdu: row.attribution_urdu } : {}), ...(row.attribution_english ? { attributionEnglish: row.attribution_english } : {}),
    ...(row.link ? { link: row.link } : {}),
  };
}

/** GET /v1/content/pools?since= - public: every pool, whole; or `unchanged` when the app already holds this revision. */
export async function poolsFeed(env: Env, url: URL): Promise<Response> {
  const since = Number(url.searchParams.get("since") ?? 0);
  if (!Number.isInteger(since) || since < 0) return badRequest("Invalid revision");
  const headers = { "content-type": "application/json; charset=utf-8", "cache-control": "public, max-age=60", "x-content-type-options": "nosniff" };
  // The revision is read before the items: an answer may then hold a change newer than its number
  // (the app asks again and gets it again), never a number newer than what it holds.
  const revision = await revisionNow(env);
  if (since > 0 && since === revision) return new Response(JSON.stringify({ revision, unchanged: true }), { headers });
  const [pools, items] = await Promise.all([
    env.DB.prepare("SELECT id,title,title_urdu,note,position FROM content_pools ORDER BY position,id").all<PoolRow>(),
    env.DB.prepare("SELECT * FROM content_pool_items WHERE shown=1 ORDER BY pool_id,position,id").all<ItemRow>(),
  ]);
  const byPool = new Map<string, Record<string, unknown>[]>();
  for (const row of items.results ?? []) {
    const item = feedItem(row);
    if (item) byPool.set(row.pool_id, [...(byPool.get(row.pool_id) ?? []), item]);
  }
  return new Response(JSON.stringify({
    revision,
    pools: (pools.results ?? []).map(pool => ({ id: pool.id, title: pool.title, ...(pool.title_urdu ? { titleUrdu: pool.title_urdu } : {}), items: byPool.get(pool.id) ?? [] })),
  }), { headers });
}

// MARK: - The console

const itemOut = (row: ItemRow) => {
  const at = row.kind === "ayah" ? ayahRef(row.ref) : null;
  return {
    id: row.id, kind: row.kind, ref: row.ref ?? undefined, chunk: row.chunk ?? undefined,
    ...(at ? { surah: at.surah, from: at.from, to: at.to } : {}),
    urdu: row.text_urdu ?? undefined, english: row.text_english ?? undefined,
    attributionUrdu: row.attribution_urdu ?? undefined, attributionEnglish: row.attribution_english ?? undefined,
    link: row.link ?? undefined, note: row.note ?? undefined, shown: row.shown === 1,
    addedBy: row.added_name ?? undefined, addedAt: row.added_at, updatedAt: row.updated_at,
  };
};

const ITEM_NAMES = "(SELECT COALESCE(display_name,email,'Member') FROM members WHERE id=i.added_by) AS added_name";

async function listPools(env: Env, who: Who): Promise<Response> {
  const [revision, pools, counts, base] = await Promise.all([
    revisionNow(env),
    env.DB.prepare("SELECT id,title,title_urdu,note,position FROM content_pools ORDER BY position,id").all<PoolRow>(),
    env.DB.prepare("SELECT pool_id,kind,shown,COUNT(*) AS n FROM content_pool_items GROUP BY pool_id,kind,shown").all<{ pool_id: string; kind: Kind; shown: number; n: number }>(),
    baseline(env),
  ]);
  const count = (pool: string, kind: Kind | null) => (counts.results ?? [])
    .filter(row => row.pool_id === pool && (kind ? row.kind === kind && row.shown === 1 : row.shown === 0)).reduce((sum, row) => sum + Number(row.n), 0);
  return json({
    revision, canEdit: canEdit(who), canCreate: canCreate(who),
    // The collections a narration can be taken from: those the baseline holds.
    collections: (base?.works ?? []).filter(work => work.kind === "hadith").map(work => ({ id: work.id.slice("hadith:".length), title: work.title, titleUrdu: work.titleUrdu })),
    pools: (pools.results ?? []).map(pool => ({ id: pool.id, title: pool.title, titleUrdu: pool.title_urdu ?? undefined, note: pool.note ?? undefined,
      counts: { ayah: count(pool.id, "ayah"), hadith: count(pool.id, "hadith"), saying: count(pool.id, "saying"), hidden: count(pool.id, null) } })),
  });
}

async function createPool(env: Env, who: Who, input: Record<string, unknown>): Promise<Response> {
  if (!canCreate(who)) return forbidden("A new pool is made by a manager or the app's admins.");
  const id = typeof input.id === "string" ? input.id.trim().toLowerCase() : "";
  const title = cleanText(input.title, 80);
  if (!POOL_ID.test(id) || RESERVED.has(id)) return badRequest("A pool's short name is lower-case letters, digits and hyphens.");
  if (!title) return badRequest("Give the pool a title.");
  const now = new Date();
  try {
    await env.DB.batch([
      env.DB.prepare(`INSERT INTO content_pools(id,title,title_urdu,note,position,created_by,created_at,updated_at)
        VALUES(?,?,?,?,(SELECT COALESCE(MAX(position),0)+1 FROM content_pools),?,?,?)`)
        .bind(id, title, cleanText(input.titleUrdu, 80) ?? null, cleanText(input.note, 500) ?? null, who.memberID, now.toISOString(), now.toISOString()),
      logged(env, who, id, null, "pool", null, { id, title }, now),
      ...raised(env, now),
    ]);
  } catch (error) {
    if (String(error).includes("UNIQUE") || String(error).includes("constraint")) return conflict("There is already a pool with that short name.");
    throw error;
  }
  return listPools(env, who);
}

const describe = (row: Pick<ItemRow, "kind" | "ref" | "text_urdu" | "text_english">): string =>
  row.kind === "saying" ? (row.text_urdu ?? row.text_english ?? "").slice(0, 90) : `${row.kind === "ayah" ? "Qur'an" : "Hadith"} ${row.ref ?? ""}`;

async function onePool(env: Env, who: Who, poolID: string): Promise<Response> {
  const pool = await env.DB.prepare("SELECT id,title,title_urdu,note,position FROM content_pools WHERE id=?").bind(poolID).first<PoolRow>();
  if (!pool) return notFound();
  const [revision, items, log] = await Promise.all([
    revisionNow(env),
    env.DB.prepare(`SELECT i.*,${ITEM_NAMES} FROM content_pool_items i WHERE i.pool_id=? ORDER BY i.position,i.id`).bind(poolID).all<ItemRow>(),
    env.DB.prepare(`SELECT l.id,l.item_id,l.action,l.before_json,l.after_json,l.at,
        (SELECT COALESCE(display_name,email,'Member') FROM members WHERE id=l.by) AS name,
        (SELECT 1 FROM content_pool_items i WHERE i.id=l.item_id) AS present
      FROM content_pool_log l WHERE l.pool_id=? ORDER BY l.id DESC LIMIT 60`).bind(poolID)
      .all<{ id: number; item_id: string | null; action: string; before_json: string | null; after_json: string | null; at: string; name: string | null; present: number | null }>(),
  ]);
  const restorable = new Set<string>();
  return json({
    revision, canEdit: canEdit(who),
    pool: { id: pool.id, title: pool.title, titleUrdu: pool.title_urdu ?? undefined, note: pool.note ?? undefined },
    items: (items.results ?? []).map(itemOut),
    log: (log.results ?? []).map(row => {
      let about = "";
      try { about = describe(JSON.parse(row.after_json ?? row.before_json ?? "{}") as ItemRow); } catch { about = ""; }
      // Only the newest removal of an item that is still gone can be undone.
      const canRestore = row.action === "remove" && !!row.item_id && !row.present && !restorable.has(row.item_id);
      if (canRestore && row.item_id) restorable.add(row.item_id);
      return { id: row.id, itemID: row.item_id ?? undefined, action: row.action, about, by: row.name ?? "Member", at: row.at, ...(canRestore ? { canRestore: true } : {}) };
    }),
  });
}

/** GET pools/{pool}/texts?ids= - the text of up to sixteen of a pool's references, for showing them. */
async function poolTexts(env: Env, poolID: string, url: URL): Promise<Response> {
  const ids = (url.searchParams.get("ids") ?? "").split(",").filter(id => ITEM_ID.test(id)).slice(0, 16);
  if (!ids.length) return json({ texts: {} });
  const base = await baseline(env);
  if (!base) return json({ error: "The texts are not loaded yet." }, { status: 503 });
  const rows = await env.DB.prepare(`SELECT id,kind,ref,chunk FROM content_pool_items WHERE pool_id=? AND id IN (${ids.map(() => "?").join(",")})`)
    .bind(poolID, ...ids).all<{ id: string; kind: Kind; ref: string | null; chunk: string | null }>();
  const texts = await textsFor(env, base, rows.results ?? []);
  return json({ texts: Object.fromEntries(texts) }, { headers: { "cache-control": "private, max-age=60" } });
}

/** GET pools/lookup - the text of one reference, before it is added. */
async function lookup(env: Env, url: URL): Promise<Response> {
  const base = await baseline(env);
  if (!base) return json({ error: "The texts are not loaded yet." }, { status: 503 });
  const kind = url.searchParams.get("kind");
  if (kind === "ayah") {
    const at = ayahRef(url.searchParams.get("ref"));
    if (!at) return badRequest(`Write an ayah as 13:28, or a run of at most ${MAX_RUN} as 33:41-42.`);
    const shown = (await textsFor(env, base, [{ id: "x", kind: "ayah", ref: at.ref, chunk: null }])).get("x");
    return shown ? json({ kind, ref: at.ref, ...shown }) : notFound("There is no such ayah.");
  }
  if (kind === "hadith") {
    let ref = url.searchParams.get("ref") ?? "", chunk = url.searchParams.get("chunk") ?? "";
    if (!ref) {
      const work = workOf(base, `hadith:${url.searchParams.get("book") ?? ""}`);
      const number = (url.searchParams.get("number") ?? "").trim();
      if (!work || work.kind !== "hadith" || !number || number.length > 20) return badRequest("Choose the collection and give the narration's number.");
      const found = await hadithByNumber(env, base, work, number);
      if (!found) return notFound("No narration has that number in this collection. It can also be added from the Texts screen.");
      ref = found.ref; chunk = found.chunk;
    }
    if (ref.length > 120 || !CHUNK_ID.test(chunk)) return badRequest("Invalid reference");
    const shown = (await textsFor(env, base, [{ id: "x", kind: "hadith", ref, chunk }])).get("x");
    return shown ? json({ kind, ref, chunk, ...shown }) : notFound("That narration was not found.");
  }
  return badRequest("Invalid kind");
}

/** A saying's fields as given, cleaned; or the reason they cannot be kept. */
function sayingFields(input: Record<string, unknown>): { urdu: string | null; english: string | null; attributionUrdu: string | null; attributionEnglish: string | null; link: string | null } | string {
  const urdu = cleanBody(input.urdu, 3000) ?? null, english = cleanBody(input.english, 3000) ?? null;
  if (!urdu && !english) return "Write the saying, in Urdu or in English.";
  const given = typeof input.link === "string" && input.link.trim() !== "";
  const link = given ? validHTTPURL((input.link as string).trim()) ?? null : null;
  if (given && (!link || link.length > 500)) return "The link must be a complete https address.";
  const attributionUrdu = cleanText(input.attributionUrdu, 300) ?? null, attributionEnglish = cleanText(input.attributionEnglish, 300) ?? null;
  // A saying is shown with whose words it is: the apps set that line under it in the reader's language.
  if ((urdu && !attributionUrdu) || (english && !attributionEnglish)) return "Say whose words they are, in each language the saying is written in.";
  return { urdu, english, attributionUrdu, attributionEnglish, link };
}

async function addItem(env: Env, who: Who, poolID: string, input: Record<string, unknown>): Promise<Response> {
  if (!canEdit(who)) return forbidden();
  const pool = await env.DB.prepare("SELECT id FROM content_pools WHERE id=?").bind(poolID).first<{ id: string }>();
  if (!pool) return notFound();
  const kind = input.kind as Kind;
  if (!KINDS.includes(kind)) return badRequest("Invalid kind");
  let ref: string | null = null, chunk: string | null = null;
  let saying: Exclude<ReturnType<typeof sayingFields>, string> | null = null;
  if (kind === "saying") {
    const fields = sayingFields(input);
    if (typeof fields === "string") return badRequest(fields);
    saying = fields;
  } else {
    // A reference must be to something the apps have: it is looked for in the baseline before it is kept.
    const base = await baseline(env);
    if (!base) return json({ error: "The texts are not loaded yet." }, { status: 503 });
    if (kind === "ayah") {
      const at = ayahRef(input.ref);
      if (!at) return badRequest(`Write an ayah as 13:28, or a run of at most ${MAX_RUN} as 33:41-42.`);
      if (!(await textsFor(env, base, [{ id: "x", kind, ref: at.ref, chunk: null }])).has("x")) return badRequest("There is no such ayah.");
      ref = at.ref;
    } else {
      ref = typeof input.ref === "string" ? input.ref.trim() : "";
      chunk = typeof input.chunk === "string" ? input.chunk.trim() : "";
      if (!ref || ref.length > 120 || !CHUNK_ID.test(chunk)) return badRequest("Invalid reference");
      if (!hadithWork(base, ref)) return badRequest("A narration is taken from a collection the apps have in Urdu and English.");
      if (!(await textsFor(env, base, [{ id: "x", kind, ref, chunk }])).has("x")) return badRequest("That narration was not found.");
    }
  }
  const now = new Date(), id = newID();
  const row = { id, pool_id: poolID, kind, ref, chunk, text_urdu: saying?.urdu ?? null, text_english: saying?.english ?? null,
    attribution_urdu: saying?.attributionUrdu ?? null, attribution_english: saying?.attributionEnglish ?? null, link: saying?.link ?? null,
    note: cleanText(input.note, 500) ?? null, shown: input.shown === false ? 0 : 1 };
  try {
    await env.DB.batch([
      env.DB.prepare(`INSERT INTO content_pool_items(id,pool_id,kind,ref,chunk,text_urdu,text_english,attribution_urdu,attribution_english,link,note,shown,position,added_by,added_at,updated_at)
        VALUES(?,?,?,?,?,?,?,?,?,?,?,?,(SELECT COALESCE(MAX(position),0)+1 FROM content_pool_items WHERE pool_id=?),?,?,?)`)
        .bind(id, poolID, kind, ref, chunk, row.text_urdu, row.text_english, row.attribution_urdu, row.attribution_english, row.link, row.note, row.shown,
          poolID, who.memberID, now.toISOString(), now.toISOString()),
      logged(env, who, poolID, id, "add", null, row, now),
      ...raised(env, now),
    ]);
  } catch (error) {
    if (String(error).includes("UNIQUE") || String(error).includes("constraint")) return conflict("That is already in this pool.");
    throw error;
  }
  return json({ ok: true, id, revision: await revisionNow(env) });
}

const kept = (row: ItemRow) => ({ id: row.id, pool_id: row.pool_id, kind: row.kind, ref: row.ref, chunk: row.chunk, text_urdu: row.text_urdu, text_english: row.text_english,
  attribution_urdu: row.attribution_urdu, attribution_english: row.attribution_english, link: row.link, note: row.note, shown: row.shown,
  position: row.position, added_by: row.added_by, added_at: row.added_at });

async function changeItem(env: Env, who: Who, poolID: string, id: string, input: Record<string, unknown>): Promise<Response> {
  if (!canEdit(who)) return forbidden();
  const action = input.action;
  const now = new Date(), at = now.toISOString();
  const row = await env.DB.prepare("SELECT * FROM content_pool_items WHERE id=? AND pool_id=?").bind(id, poolID).first<ItemRow>();

  if (action === "restore") {
    if (row) return conflict("That item is in the pool.");
    const removed = await env.DB.prepare("SELECT before_json FROM content_pool_log WHERE pool_id=? AND item_id=? AND action='remove' ORDER BY id DESC LIMIT 1")
      .bind(poolID, id).first<{ before_json: string | null }>();
    let was: ReturnType<typeof kept> | null = null;
    try { was = removed?.before_json ? JSON.parse(removed.before_json) as ReturnType<typeof kept> : null; } catch { was = null; }
    if (!was || was.id !== id || !KINDS.includes(was.kind)) return notFound();
    try {
      await env.DB.batch([
        env.DB.prepare(`INSERT INTO content_pool_items(id,pool_id,kind,ref,chunk,text_urdu,text_english,attribution_urdu,attribution_english,link,note,shown,position,added_by,added_at,updated_by,updated_at)
          VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`)
          .bind(id, poolID, was.kind, was.ref, was.chunk, was.text_urdu, was.text_english, was.attribution_urdu, was.attribution_english, was.link, was.note,
            was.shown ? 1 : 0, Number(was.position) || 0, was.added_by, was.added_at, who.memberID, at),
        logged(env, who, poolID, id, "restore", null, was, now),
        ...raised(env, now),
      ]);
    } catch (error) {
      if (String(error).includes("UNIQUE") || String(error).includes("constraint")) return conflict("That is already in this pool.");
      throw error;
    }
    return json({ ok: true, id, revision: await revisionNow(env) });
  }

  if (!row) return notFound();
  if (action === "remove") {
    await env.DB.batch([
      env.DB.prepare("DELETE FROM content_pool_items WHERE id=?").bind(id),
      logged(env, who, poolID, id, "remove", kept(row), null, now),
      ...raised(env, now),
    ]);
  } else if (action === "hide" || action === "show") {
    const shown = action === "show" ? 1 : 0;
    if (row.shown !== shown) await env.DB.batch([
      env.DB.prepare("UPDATE content_pool_items SET shown=?,updated_by=?,updated_at=? WHERE id=?").bind(shown, who.memberID, at, id),
      logged(env, who, poolID, id, action, kept(row), { ...kept(row), shown }, now),
      ...raised(env, now),
    ]);
  } else if (action === "edit") {
    const note = "note" in input ? cleanText(input.note, 500) ?? null : row.note;
    let next = { ...kept(row), note };
    if (row.kind === "saying") {
      // What is not sent stays as it is.
      const fields = sayingFields({ urdu: row.text_urdu, english: row.text_english, attributionUrdu: row.attribution_urdu, attributionEnglish: row.attribution_english, link: row.link, ...input });
      if (typeof fields === "string") return badRequest(fields);
      next = { ...next, text_urdu: fields.urdu, text_english: fields.english, attribution_urdu: fields.attributionUrdu, attribution_english: fields.attributionEnglish, link: fields.link };
    }
    await env.DB.batch([
      env.DB.prepare("UPDATE content_pool_items SET text_urdu=?,text_english=?,attribution_urdu=?,attribution_english=?,link=?,note=?,updated_by=?,updated_at=? WHERE id=?")
        .bind(next.text_urdu, next.text_english, next.attribution_urdu, next.attribution_english, next.link, next.note, who.memberID, at, id),
      logged(env, who, poolID, id, "edit", kept(row), next, now),
      ...raised(env, now),
    ]);
  } else {
    return badRequest("Invalid action");
  }
  return json({ ok: true, id, revision: await revisionNow(env) });
}

/** Everything under /v1/console/pools for someone with a role in the console. `path` is what follows `pools/`. */
export async function poolsRequest(env: Env, who: Who, method: string, path: string[], url: URL, input: Record<string, unknown>): Promise<Response> {
  const [poolID = "", section = "", itemID = ""] = path;
  if (!poolID) {
    if (method === "GET") return listPools(env, who);
    if (method === "POST") return createPool(env, who, input);
    return notFound();
  }
  if (poolID === "lookup") return method === "GET" && !section ? lookup(env, url) : notFound();
  if (!POOL_ID.test(poolID)) return notFound();
  if (method === "GET" && !section) return onePool(env, who, poolID);
  if (method === "GET" && section === "texts" && !itemID) return poolTexts(env, poolID, url);
  if (method === "POST" && section === "items" && !itemID) return addItem(env, who, poolID, input);
  if (method === "POST" && section === "items" && ITEM_ID.test(itemID)) return changeItem(env, who, poolID, itemID, input);
  return notFound();
}
