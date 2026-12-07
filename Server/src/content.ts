import type { Env } from "./contracts";
import { isSuperAdmin } from "./community";
import { sendPushToInstallations } from "./apns";
import { cleanText, json, sha256 } from "./util";
import { poolsRequest } from "./pools";
import { fullAppRequest } from "./appAccess";

// The Markaz console's text review (owner 2026-12-04): the Silsila's texts are
// read on the web by reviewers, their corrections are decided by the Markaz's
// approvers, and what is approved is published to the apps and the websites
// without a build. The contract is pw/CONTENT_CONSOLE_CONTRACT.md.
//
// The texts themselves are not in the database. The baseline (exactly what the
// apps ship) sits in storage under content/base/<version>/, one small file per
// chunk of a work; the tables of migration 0029 hold who may do what, the
// corrections and what is published. A unit's text is therefore
//   an approved correction waiting to be published
//   > the published correction (newer than the baseline's own)
//   > the baseline.
//
// Never editable here: the Qur'an's Arabic. It is shown beside a translation as
// context only, and is no field of any unit.

const ROOT = "content/base";
const WORK_ID = /^[a-z]+:[A-Za-z0-9._-]{1,90}$/;
const CHUNK_ID = /^[A-Za-z0-9._-]{1,40}$/;
const FIELD = /^[A-Za-z_]{1,40}$/;
const LAYOUT = /^[hpvaftc]*$/;
const MAX_TEXT = 120_000;
const OPEN = ["submitted", "returned", "awaiting-admin", "approved"] as const;
const NOTICE_MINUTES = 20;

export type ContentRole = "reviewer" | "approver" | "manager";
const ROLES: ContentRole[] = ["reviewer", "approver", "manager"];

export interface WorkChunk { id: string; label: string; units: number }
interface WorkField { name: string; label: string; script: string }
export interface Work {
  id: string; kind: string; group: string; title: string; titleUrdu?: string; language: string;
  units: number; chunks: WorkChunk[]; fields: WorkField[]; print?: string;
}
export interface Baseline { version: number; corrections: number; generatedAt?: string; works: Work[] }
export interface Unit { key: string; label?: string; context?: unknown; fields: Record<string, string>; layout?: string | null }
interface Scope { kinds?: string[]; languages?: string[]; works?: string[] }
export interface Who { memberID: string; name: string; superAdmin: boolean; role: ContentRole | null; scope: Scope }
interface Settings { markazPublishes: boolean; arabicNeedsAppAdmin: boolean }
interface EditRow {
  id: string; work_id: string; chunk_id: string; unit_key: string; field: string; base_text: string; base_layout: string | null;
  text: string; layout: string | null; note: string | null; status: string; arabic_changed: number; author_id: string;
  created_at: string; updated_at: string; reviewer_id: string | null; reviewed_at: string | null; review_note: string | null;
  admin_id: string | null; admin_at: string | null; published_rev: number | null;
  author_name?: string | null; reviewer_name?: string | null;
}

const forbidden = (error = "You do not have this access in the console.") => json({ error }, { status: 403 });
const notFound = () => json({ error: "Not found" }, { status: 404 });
const badRequest = (error: string) => json({ error }, { status: 400 });
const conflict = (error: string, extra: Record<string, unknown> = {}) => json({ error, ...extra }, { status: 409 });
const newID = (prefix: string) => `${prefix}-${crypto.randomUUID().replace(/-/g, "").slice(0, 16)}`;

// MARK: - The baseline in storage

let kept: { at: number; base: Baseline } | null = null;

/** Tests start from nothing. */
export function forgetBaseline(): void { kept = null; }

export async function stored<T>(env: Env, key: string): Promise<T | null> {
  const object = await env.MEDIA?.get(key).catch(() => null);
  if (!object) return null;
  try { return JSON.parse(await new Response((object as R2ObjectBody).body).text()) as T; } catch { return null; }
}

/** The list of works of the baseline in use, read at most once a minute. */
export async function baseline(env: Env): Promise<Baseline | null> {
  if (kept && Date.now() - kept.at < 60_000) return kept.base;
  const pointer = await stored<{ version?: unknown }>(env, `${ROOT}/current.json`);
  const version = Number(pointer?.version);
  if (!Number.isInteger(version) || version < 1) return null;
  const index = await stored<Partial<Baseline>>(env, `${ROOT}/${version}/index.json`);
  if (!index || !Array.isArray(index.works)) return null;
  const corrections = Number(index.corrections ?? 0);
  kept = { at: Date.now(), base: { version, corrections: Number.isInteger(corrections) && corrections > 0 ? corrections : 0,
    generatedAt: typeof index.generatedAt === "string" ? index.generatedAt : undefined, works: index.works } };
  return kept.base;
}

export const chunkKey = (base: Baseline, workID: string, chunkID: string) => `${ROOT}/${base.version}/${workID.replace(":", "/")}/${chunkID}.json`;

async function unitOf(env: Env, base: Baseline, work: Work, chunkID: string, key: string): Promise<Unit | null> {
  if (!work.chunks.some(item => item.id === chunkID)) return null;
  const file = await stored<{ units?: Unit[] }>(env, chunkKey(base, work.id, chunkID));
  return file?.units?.find(unit => unit.key === key) ?? null;
}

// MARK: - Who may do what

async function setting(env: Env, key: string): Promise<string | null> {
  const row = await env.DB.prepare("SELECT value FROM content_settings WHERE key=?").bind(key).first<{ value: string }>();
  return row?.value ?? null;
}

async function settings(env: Env): Promise<Settings> {
  const [publishes, arabic] = await Promise.all([setting(env, "markazPublishes"), setting(env, "arabicNeedsAppAdmin")]);
  // Until the app's admins say otherwise: they publish, and they decide a change to Arabic.
  return { markazPublishes: publishes === "1", arabicNeedsAppAdmin: arabic !== "0" };
}

function scopeOf(value: string | null): Scope {
  try {
    const raw = JSON.parse(value ?? "{}") as Record<string, unknown>;
    const list = (item: unknown) => Array.isArray(item) ? item.filter((entry): entry is string => typeof entry === "string").slice(0, 400) : [];
    return { kinds: list(raw.kinds), languages: list(raw.languages), works: list(raw.works) };
  } catch { return {}; }
}

async function whoIs(env: Env, memberID: string): Promise<Who | null> {
  const member = await env.DB.prepare("SELECT id,display_name,email,google_email FROM members WHERE id=?").bind(memberID)
    .first<{ id: string; display_name: string | null; email: string | null; google_email: string | null }>();
  if (!member) return null;
  let grant = await env.DB.prepare("SELECT id,role,scope_json FROM content_roles WHERE member_id=?").bind(memberID)
    .first<{ id: string; role: string; scope_json: string }>();
  if (!grant) {
    // A role given to an address before its owner first signed in becomes theirs now.
    const addresses = [...new Set([member.email, member.google_email].filter((value): value is string => !!value).map(value => value.trim().toLowerCase()))];
    for (const address of addresses) {
      const waiting = await env.DB.prepare("SELECT id,role,scope_json FROM content_roles WHERE email=? AND member_id IS NULL").bind(address)
        .first<{ id: string; role: string; scope_json: string }>();
      if (!waiting) continue;
      await env.DB.prepare("UPDATE content_roles SET member_id=? WHERE id=? AND member_id IS NULL").bind(memberID, waiting.id).run();
      grant = waiting;
      break;
    }
  }
  const role = grant && (ROLES as string[]).includes(grant.role) ? grant.role as ContentRole : null;
  return { memberID, name: member.display_name ?? member.email ?? "Member", superAdmin: isSuperAdmin(env, member), role, scope: scopeOf(grant?.scope_json ?? null) };
}

function can(who: Who, rules: Settings) {
  const decides = who.superAdmin || who.role === "approver" || who.role === "manager";
  return {
    review: who.superAdmin || who.role !== null,
    approve: decides,
    approveArabic: who.superAdmin || (decides && !rules.arabicNeedsAppAdmin),
    publish: who.superAdmin || (decides && rules.markazPublishes),
    managePeople: who.superAdmin || who.role === "manager",
    settings: who.superAdmin,
  };
}

function inScope(who: Who, work: Work): boolean {
  if (who.superAdmin) return true;
  if (who.role === null) return false;
  const { kinds = [], languages = [], works = [] } = who.scope;
  if (works.includes(work.id)) return true;
  if (works.length && !kinds.length && !languages.length) return false;
  return (!kinds.length || kinds.includes(work.kind)) && (!languages.length || languages.includes(work.language));
}

// MARK: - Text

/** A page's parts: cut at every blank line, as the apps' readers cut it. */
const parts = (text: string): string[] => text.split("\n\n");

const MARKS = /[ً-ٰٕۖ-ۭ]/g;
const ARABIC_LETTERS = /[ةكىيٱ]/;

/** Words that can only be Arabic: vowelled, or written with Arabic's own letter forms. */
function arabicWords(text: string): string[] {
  return text.split(/[\s،۔؛؟!.,:()[\]«»"'“”﴿﴾]+/u)
    .filter(word => (word.match(MARKS)?.length ?? 0) >= 2 || ARABIC_LETTERS.test(word));
}

/** Whether a correction touches Arabic: a part the page sets as an Arabic quotation, or a word that is plainly Arabic. */
export function arabicTouched(before: string, beforeLayout: string | null, after: string, afterLayout: string | null): boolean {
  const quoted = (text: string, layout: string | null) => layout ? parts(text).filter((_, index) => layout[index] === "a") : [];
  if (JSON.stringify(quoted(before, beforeLayout)) !== JSON.stringify(quoted(after, afterLayout))) return true;
  return arabicWords(before).join(" ") !== arabicWords(after).join(" ");
}

function cleanUnitText(value: unknown): string | null {
  if (typeof value !== "string") return null;
  const text = value.replace(/\r\n?/g, "\n");
  // Nothing but text: no control characters other than the line break and the tab.
  if (text.length > MAX_TEXT || /[\u0000-\u0008\u000B\u000C\u000E-\u001F￾￿]/.test(text)) return null;
  return text;
}

// MARK: - Reading

async function access(env: Env, who: Who): Promise<Response> {
  const rules = await settings(env);
  const rights = can(who, rules);
  const base = await baseline(env);
  const counts = rights.review ? await env.DB.prepare(`SELECT
      SUM(CASE WHEN status='submitted' THEN 1 ELSE 0 END) AS submitted,
      SUM(CASE WHEN status='awaiting-admin' THEN 1 ELSE 0 END) AS awaitingAdmin,
      SUM(CASE WHEN status='approved' THEN 1 ELSE 0 END) AS approved,
      SUM(CASE WHEN status='returned' AND author_id=? THEN 1 ELSE 0 END) AS returned
    FROM content_edits WHERE status IN ('submitted','awaiting-admin','approved','returned')`).bind(who.memberID)
    .first<{ submitted: number | null; awaitingAdmin: number | null; approved: number | null; returned: number | null }>() : null;
  const head = await env.DB.prepare("SELECT COALESCE(MAX(rev),0) AS rev FROM content_revisions WHERE changes>=0").first<{ rev: number }>();
  return json({
    member: { id: who.memberID, name: who.name },
    role: who.superAdmin ? "appadmin" : who.role, isSuperAdmin: who.superAdmin, scope: who.scope,
    can: rights, settings: rules,
    baseline: base ? { version: base.version, corrections: base.corrections } : null,
    revision: Number(head?.rev ?? 0),
    counts: { submitted: Number(counts?.submitted ?? 0), awaitingAdmin: Number(counts?.awaitingAdmin ?? 0),
      approved: Number(counts?.approved ?? 0), returned: Number(counts?.returned ?? 0) },
  });
}

async function works(env: Env, who: Who, base: Baseline): Promise<Response> {
  const [checks, edits, published] = await Promise.all([
    env.DB.prepare(`SELECT work_id,SUM(CASE WHEN checked_at IS NOT NULL OR approved_at IS NOT NULL THEN 1 ELSE 0 END) AS checked,
        SUM(CASE WHEN approved_at IS NOT NULL THEN 1 ELSE 0 END) AS approved FROM content_checks GROUP BY work_id`)
      .all<{ work_id: string; checked: number; approved: number }>(),
    env.DB.prepare(`SELECT work_id,COUNT(*) AS n FROM content_edits WHERE status IN ('submitted','returned','awaiting-admin','approved') GROUP BY work_id`)
      .all<{ work_id: string; n: number }>(),
    env.DB.prepare("SELECT work_id,COUNT(*) AS n FROM content_published WHERE rev>? GROUP BY work_id").bind(base.corrections)
      .all<{ work_id: string; n: number }>(),
  ]);
  const checked = new Map((checks.results ?? []).map(row => [row.work_id, row]));
  const waiting = new Map((edits.results ?? []).map(row => [row.work_id, Number(row.n)]));
  const live = new Map((published.results ?? []).map(row => [row.work_id, Number(row.n)]));
  return json({
    baseline: { version: base.version, corrections: base.corrections },
    works: base.works.filter(work => inScope(who, work)).map(work => ({
      id: work.id, kind: work.kind, group: work.group, title: work.title, titleUrdu: work.titleUrdu, language: work.language,
      units: work.units, chunks: work.chunks, fields: work.fields, print: work.print,
      checked: Number(checked.get(work.id)?.checked ?? 0), approved: Number(checked.get(work.id)?.approved ?? 0),
      open: waiting.get(work.id) ?? 0, published: live.get(work.id) ?? 0,
    })),
  });
}

/** GET chunk?work=&chunk= - the baseline's own file for that chunk, as stored. */
async function chunkFile(env: Env, who: Who, base: Baseline, url: URL): Promise<Response> {
  const work = workFor(base, who, url.searchParams.get("work"));
  const chunkID = url.searchParams.get("chunk") ?? "";
  if (!work || !work.chunks.some(item => item.id === chunkID)) return notFound();
  const object = await env.MEDIA?.get(chunkKey(base, work.id, chunkID)).catch(() => null);
  if (!object) return notFound();
  return new Response((object as R2ObjectBody).body, { headers: { "content-type": "application/json; charset=utf-8",
    "cache-control": "private, max-age=300", "x-content-type-options": "nosniff" } });
}

function workFor(base: Baseline, who: Who, id: unknown): Work | null {
  if (typeof id !== "string" || !WORK_ID.test(id)) return null;
  const work = base.works.find(item => item.id === id);
  return work && inScope(who, work) ? work : null;
}

const NAMES = `(SELECT COALESCE(display_name,email,'Member') FROM members WHERE id=e.author_id) AS author_name,
  (SELECT COALESCE(display_name,email,'Member') FROM members WHERE id=e.reviewer_id) AS reviewer_name`;

function editOut(row: EditRow, titles?: Map<string, string>) {
  return {
    id: row.id, work: row.work_id, workTitle: titles?.get(row.work_id), chunk: row.chunk_id, key: row.unit_key, field: row.field,
    status: row.status, baseText: row.base_text, baseLayout: row.base_layout, text: row.text, layout: row.layout,
    note: row.note ?? undefined, arabicChanged: row.arabic_changed === 1,
    author: { id: row.author_id, name: row.author_name ?? "Member" }, createdAt: row.created_at, updatedAt: row.updated_at,
    reviewer: row.reviewer_id ? { id: row.reviewer_id, name: row.reviewer_name ?? "Member" } : undefined,
    reviewedAt: row.reviewed_at ?? undefined, reviewNote: row.review_note ?? undefined, publishedRev: row.published_rev ?? undefined,
  };
}

/** GET state?work=&chunk= - what lies over the baseline in one chunk: published corrections, corrections under way, and what was read. */
async function state(env: Env, who: Who, base: Baseline, url: URL): Promise<Response> {
  const work = workFor(base, who, url.searchParams.get("work"));
  const chunkID = url.searchParams.get("chunk") ?? "";
  if (!work || !CHUNK_ID.test(chunkID)) return notFound();
  const [published, edits, checks] = await Promise.all([
    env.DB.prepare("SELECT unit_key,field,text,layout,rev FROM content_published WHERE work_id=? AND chunk_id=? AND rev>?")
      .bind(work.id, chunkID, base.corrections).all<{ unit_key: string; field: string; text: string; layout: string | null; rev: number }>(),
    env.DB.prepare(`SELECT e.*,${NAMES} FROM content_edits e WHERE e.work_id=? AND e.chunk_id=? AND e.status IN ('submitted','returned','awaiting-admin','approved')`)
      .bind(work.id, chunkID).all<EditRow>(),
    env.DB.prepare(`SELECT c.unit_key,c.checked_at,c.approved_at,
        (SELECT COALESCE(display_name,email,'Member') FROM members WHERE id=c.checked_by) AS checked_name,
        (SELECT COALESCE(display_name,email,'Member') FROM members WHERE id=c.approved_by) AS approved_name
      FROM content_checks c WHERE c.work_id=? AND c.chunk_id=?`).bind(work.id, chunkID)
      .all<{ unit_key: string; checked_at: string | null; approved_at: string | null; checked_name: string | null; approved_name: string | null }>(),
  ]);
  return json({
    published: (published.results ?? []).map(row => ({ key: row.unit_key, field: row.field, text: row.text, layout: row.layout, rev: row.rev })),
    edits: (edits.results ?? []).map(row => editOut(row)),
    checks: (checks.results ?? []).map(row => ({ key: row.unit_key, checkedAt: row.checked_at ?? undefined, checkedBy: row.checked_name ?? undefined,
      approvedAt: row.approved_at ?? undefined, approvedBy: row.approved_name ?? undefined })),
  });
}

/** GET progress?work= - per chunk: how many units were read, signed off, and have a correction under way. */
async function progress(env: Env, who: Who, base: Baseline, url: URL): Promise<Response> {
  const work = workFor(base, who, url.searchParams.get("work"));
  if (!work) return notFound();
  const [checks, edits] = await Promise.all([
    env.DB.prepare(`SELECT chunk_id,SUM(CASE WHEN checked_at IS NOT NULL OR approved_at IS NOT NULL THEN 1 ELSE 0 END) AS checked,
        SUM(CASE WHEN approved_at IS NOT NULL THEN 1 ELSE 0 END) AS approved FROM content_checks WHERE work_id=? GROUP BY chunk_id`)
      .bind(work.id).all<{ chunk_id: string; checked: number; approved: number }>(),
    env.DB.prepare(`SELECT chunk_id,COUNT(*) AS n FROM content_edits WHERE work_id=? AND status IN ('submitted','returned','awaiting-admin','approved') GROUP BY chunk_id`)
      .bind(work.id).all<{ chunk_id: string; n: number }>(),
  ]);
  const waiting = new Map((edits.results ?? []).map(row => [row.chunk_id, Number(row.n)]));
  const read = new Map((checks.results ?? []).map(row => [row.chunk_id, row]));
  return json({ chunks: work.chunks.map(item => ({ id: item.id, checked: Number(read.get(item.id)?.checked ?? 0),
    approved: Number(read.get(item.id)?.approved ?? 0), open: waiting.get(item.id) ?? 0 })) });
}

/** GET edits?status=&work=&mine=1&before= - corrections, newest first, for the queues. */
async function listEdits(env: Env, who: Who, base: Baseline, url: URL): Promise<Response> {
  const status = url.searchParams.get("status") ?? "submitted";
  const allowed = ["submitted", "returned", "awaiting-admin", "approved", "published", "rejected", "withdrawn"];
  if (!allowed.includes(status)) return badRequest("Choose a valid list.");
  const mine = url.searchParams.get("mine") === "1";
  const workID = url.searchParams.get("work");
  const before = url.searchParams.get("before");
  const where = ["e.status=?"]; const values: unknown[] = [status];
  if (mine) { where.push("e.author_id=?"); values.push(who.memberID); }
  if (workID) { where.push("e.work_id=?"); values.push(workID); }
  if (before) { where.push("e.updated_at<?"); values.push(before); }
  const rows = await env.DB.prepare(`SELECT e.*,${NAMES} FROM content_edits e WHERE ${where.join(" AND ")} ORDER BY e.updated_at DESC LIMIT 61`)
    .bind(...values).all<EditRow>();
  const visible = new Map(base.works.filter(work => inScope(who, work)).map(work => [work.id, work.title]));
  const list = (rows.results ?? []).filter(row => visible.has(row.work_id));
  const page = list.slice(0, 60);
  return json({ edits: page.map(row => editOut(row, visible)), next: list.length > 60 ? page[page.length - 1]?.updated_at : undefined });
}

/** GET history?work=&key= - everything that was ever proposed for one unit. */
async function history(env: Env, who: Who, base: Baseline, url: URL): Promise<Response> {
  const work = workFor(base, who, url.searchParams.get("work"));
  const key = url.searchParams.get("key") ?? "";
  if (!work || !key || key.length > 120) return notFound();
  const rows = await env.DB.prepare(`SELECT e.*,${NAMES} FROM content_edits e WHERE e.work_id=? AND e.unit_key=? ORDER BY e.created_at DESC LIMIT 100`)
    .bind(work.id, key).all<EditRow>();
  return json({ edits: (rows.results ?? []).map(row => editOut(row)) });
}

// MARK: - Proposing

async function audit(env: Env, who: Who, action: string, type: string, id: string, after: unknown = null): Promise<void> {
  await env.DB.prepare("INSERT INTO audit_log(actor_email,action,entity_type,entity_id,before_json,after_json,created_at) VALUES(?,?,?,?,?,?,?)")
    .bind(`member:${who.memberID}`, action, type, id, null, after === null ? null : JSON.stringify(after), new Date().toISOString()).run();
}

/** What a newly approved correction's status is: Arabic may need the app's admins too. */
const decided = (touchesArabic: boolean, rights: ReturnType<typeof can>) => touchesArabic && !rights.approveArabic ? "awaiting-admin" : "approved";

async function markRead(env: Env, edit: { work_id: string; chunk_id: string; unit_key: string }, memberID: string, approved: boolean, now: string): Promise<void> {
  // Whoever corrects a unit has read it; whoever approves the correction signs the unit off.
  await env.DB.prepare(approved
    ? `INSERT INTO content_checks(work_id,chunk_id,unit_key,approved_by,approved_at) VALUES(?,?,?,?,?)
       ON CONFLICT(work_id,unit_key) DO UPDATE SET approved_by=excluded.approved_by,approved_at=excluded.approved_at`
    : `INSERT INTO content_checks(work_id,chunk_id,unit_key,checked_by,checked_at) VALUES(?,?,?,?,?)
       ON CONFLICT(work_id,unit_key) DO UPDATE SET checked_by=excluded.checked_by,checked_at=excluded.checked_at,approved_by=NULL,approved_at=NULL`)
    .bind(edit.work_id, edit.chunk_id, edit.unit_key, memberID, now).run();
}

/** POST edits {work, chunk, key, field, text, layout?, note?, baseHash} - a correction to one field of one unit. */
async function propose(env: Env, who: Who, base: Baseline, input: Record<string, unknown>): Promise<Response> {
  const rules = await settings(env); const rights = can(who, rules);
  const work = workFor(base, who, input.work);
  const chunkID = typeof input.chunk === "string" ? input.chunk : "";
  const key = typeof input.key === "string" ? input.key : "";
  const field = typeof input.field === "string" ? input.field : "";
  if (!work || !CHUNK_ID.test(chunkID) || !key || key.length > 120 || !FIELD.test(field)) return notFound();
  if (!work.fields.some(item => item.name === field)) return notFound();
  const unit = await unitOf(env, base, work, chunkID, key);
  if (!unit || typeof unit.fields?.[field] !== "string") return notFound();
  const text = cleanUnitText(input.text);
  if (text === null) return badRequest("That text cannot be saved.");
  if (!text.trim()) return badRequest("The text cannot be left empty.");
  const note = cleanText(input.note, 2_000) ?? null;

  const live = await env.DB.prepare("SELECT text,layout FROM content_published WHERE work_id=? AND unit_key=? AND field=? AND rev>?")
    .bind(work.id, key, field, base.corrections).first<{ text: string; layout: string | null }>();
  const current = live ?? { text: unit.fields[field]!, layout: field === "text" ? unit.layout ?? null : null };

  // What each part of a page is. A page that had a layout keeps one that fits its parts.
  let layout: string | null = null;
  if (work.kind === "book" && field === "text") {
    const given = typeof input.layout === "string" ? input.layout : null;
    if (given !== null && !LAYOUT.test(given)) return badRequest("That layout is not valid.");
    layout = given !== null && given !== "" ? given : current.layout;
    if (layout && parts(text).length !== layout.length) {
      if (given) return badRequest("The page's parts and their kinds do not match.");
      return badRequest("The number of parts on the page changed. Say what each part is.");
    }
  }

  const open = await env.DB.prepare(`SELECT * FROM content_edits WHERE work_id=? AND unit_key=? AND field=? AND status IN ('submitted','returned','awaiting-admin','approved')
      ORDER BY created_at DESC LIMIT 1`).bind(work.id, key, field).first<EditRow>();
  const now = new Date().toISOString();
  const same = text === current.text && (layout ?? null) === (current.layout ?? null);

  if (open) {
    const mine = open.author_id === who.memberID;
    if (!mine && !rights.approve) return conflict("A correction to this text is already waiting for a decision.", { edit: editOut(open) });
    if (same) {
      // Back to the text as it stands: the correction is taken back.
      if (!mine && !rights.approve) return forbidden();
      await env.DB.prepare("UPDATE content_edits SET status=?,updated_at=?,reviewer_id=?,reviewed_at=? WHERE id=?")
        .bind(mine ? "withdrawn" : "rejected", now, mine ? open.reviewer_id : who.memberID, mine ? open.reviewed_at : now, open.id).run();
      return json({ ok: true, edit: null });
    }
    const touches = arabicTouched(open.base_text, open.base_layout, text, layout);
    const status = rights.approve ? decided(touches, rights) : "submitted";
    await env.DB.prepare(`UPDATE content_edits SET text=?,layout=?,note=COALESCE(?,note),status=?,arabic_changed=?,updated_at=?,
        reviewer_id=?,reviewed_at=?,admin_id=?,admin_at=? WHERE id=?`)
      .bind(text, layout, note, status, touches ? 1 : 0, now, rights.approve ? who.memberID : null, rights.approve ? now : null,
        status === "approved" && touches ? who.memberID : null, status === "approved" && touches ? now : null, open.id).run();
    const saved = { ...open, text, layout, status };
    await markRead(env, saved, who.memberID, rights.approve, now);
    await afterChange(env, who, status);
    return json({ ok: true, edit: await editByID(env, open.id) });
  }

  if (same) return badRequest("Nothing was changed.");
  // The text must still be what the reviewer was looking at.
  const seen = typeof input.baseHash === "string" ? input.baseHash : "";
  if (seen !== await sha256(current.text)) return conflict("This text was changed while you were working. Open it again to see it as it is now.", { current });

  const touches = arabicTouched(current.text, current.layout, text, layout);
  const status = rights.approve ? decided(touches, rights) : "submitted";
  const id = newID("ce");
  await env.DB.prepare(`INSERT INTO content_edits(id,work_id,chunk_id,unit_key,field,base_text,base_layout,text,layout,note,status,arabic_changed,
      author_id,created_at,updated_at,reviewer_id,reviewed_at,admin_id,admin_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`)
    .bind(id, work.id, chunkID, key, field, current.text, current.layout, text, layout, note, status, touches ? 1 : 0,
      who.memberID, now, now, rights.approve ? who.memberID : null, rights.approve ? now : null,
      status === "approved" && touches ? who.memberID : null, status === "approved" && touches ? now : null).run();
  await markRead(env, { work_id: work.id, chunk_id: chunkID, unit_key: key }, who.memberID, rights.approve, now);
  await afterChange(env, who, status);
  return json({ ok: true, edit: await editByID(env, id) }, { status: 201 });
}

async function editByID(env: Env, id: string) {
  const row = await env.DB.prepare(`SELECT e.*,${NAMES} FROM content_edits e WHERE e.id=?`).bind(id).first<EditRow>();
  return row ? editOut(row) : null;
}

// MARK: - Deciding

/** POST edits/{id} {action: approve|return|reject|withdraw|reopen, note?, text?, layout?} */
async function decide(env: Env, who: Who, base: Baseline, id: string, input: Record<string, unknown>): Promise<Response> {
  const rules = await settings(env); const rights = can(who, rules);
  const edit = await env.DB.prepare("SELECT * FROM content_edits WHERE id=?").bind(id).first<EditRow>();
  const work = edit ? workFor(base, who, edit.work_id) : null;
  if (!edit || !work) return notFound();
  const action = typeof input.action === "string" ? input.action : "";
  const note = cleanText(input.note, 2_000) ?? null;
  const now = new Date().toISOString();
  const refused = () => conflict("This correction was already decided. Refresh the list.");

  if (action === "withdraw") {
    if (edit.author_id !== who.memberID) return forbidden();
    const done = await env.DB.prepare("UPDATE content_edits SET status='withdrawn',updated_at=? WHERE id=? AND status IN ('submitted','returned')").bind(now, id).run();
    return (done.meta?.changes ?? 0) ? json({ ok: true }) : refused();
  }
  if (!rights.approve) return forbidden();

  if (action === "approve") {
    // The approver may mend the correction itself before approving it.
    let text = edit.text, layout = edit.layout;
    if (input.text !== undefined) {
      const mended = cleanUnitText(input.text);
      if (mended === null || !mended.trim()) return badRequest("That text cannot be saved.");
      text = mended;
      if (work.kind === "book" && edit.field === "text") {
        const given = typeof input.layout === "string" && input.layout ? input.layout : layout;
        if (given !== null && !LAYOUT.test(given)) return badRequest("That layout is not valid.");
        if (given && parts(text).length !== given.length) return badRequest("The page's parts and their kinds do not match.");
        layout = given;
      }
    }
    const touches = arabicTouched(edit.base_text, edit.base_layout, text, layout);
    if (edit.status === "awaiting-admin") {
      if (!rights.approveArabic) return forbidden("A change to Arabic is decided by the app's admins.");
    } else if (edit.status !== "submitted" && edit.status !== "returned") return refused();
    const status = decided(touches, rights);
    const done = await env.DB.prepare(`UPDATE content_edits SET text=?,layout=?,arabic_changed=?,status=?,updated_at=?,
        reviewer_id=CASE WHEN status='awaiting-admin' THEN reviewer_id ELSE ? END,reviewed_at=CASE WHEN status='awaiting-admin' THEN reviewed_at ELSE ? END,
        review_note=COALESCE(?,review_note),admin_id=?,admin_at=? WHERE id=? AND status=?`)
      .bind(text, layout, touches ? 1 : 0, status, now, who.memberID, now, note,
        status === "approved" && touches ? who.memberID : null, status === "approved" && touches ? now : null, id, edit.status).run();
    if ((done.meta?.changes ?? 0) === 0) return refused();
    await markRead(env, edit, who.memberID, true, now);
    await audit(env, who, "approve", "content-edit", id, { work: edit.work_id, key: edit.unit_key, field: edit.field, status });
    await afterChange(env, who, status);
    return json({ ok: true, edit: await editByID(env, id) });
  }
  if (action === "return" || action === "reject") {
    if (!note) return badRequest(action === "return" ? "Say what should be changed." : "Say why it is not accepted.");
    const done = await env.DB.prepare(`UPDATE content_edits SET status=?,updated_at=?,reviewer_id=?,reviewed_at=?,review_note=? WHERE id=?
        AND status IN ('submitted','awaiting-admin','approved')`).bind(action === "return" ? "returned" : "rejected", now, who.memberID, now, note, id).run();
    if ((done.meta?.changes ?? 0) === 0) return refused();
    await audit(env, who, action, "content-edit", id, { work: edit.work_id, key: edit.unit_key, field: edit.field });
    return json({ ok: true, edit: await editByID(env, id) });
  }
  if (action === "reopen") {
    // An approval taken back before it was published.
    const done = await env.DB.prepare("UPDATE content_edits SET status='submitted',updated_at=?,admin_id=NULL,admin_at=NULL WHERE id=? AND status IN ('approved','awaiting-admin')")
      .bind(now, id).run();
    return (done.meta?.changes ?? 0) ? json({ ok: true, edit: await editByID(env, id) }) : refused();
  }
  return badRequest("Choose what to do with this correction.");
}

/** POST checks {work, chunk, keys, mark: checked|approved|clear} - units read through with nothing to correct, or signed off. */
async function check(env: Env, who: Who, base: Baseline, input: Record<string, unknown>): Promise<Response> {
  const rights = can(who, await settings(env));
  const work = workFor(base, who, input.work);
  const chunkID = typeof input.chunk === "string" ? input.chunk : "";
  if (!work || !work.chunks.some(item => item.id === chunkID)) return notFound();
  const keys = Array.isArray(input.keys) ? [...new Set(input.keys.filter((key): key is string => typeof key === "string" && key.length > 0 && key.length <= 120))].slice(0, 400) : [];
  if (!keys.length) return badRequest("Choose what was read.");
  const mark = input.mark === "approved" ? "approved" : input.mark === "clear" ? "clear" : "checked";
  if (mark !== "checked" && !rights.approve) return forbidden();
  const inChunk = await unitKeys(env, base, work, chunkID);
  const known = keys.filter(key => inChunk.has(key));
  if (!known.length) return notFound();
  const now = new Date().toISOString();
  for (let start = 0; start < known.length; start += 40) {
    await env.DB.batch(known.slice(start, start + 40).map(key => mark === "clear"
      ? env.DB.prepare("DELETE FROM content_checks WHERE work_id=? AND unit_key=?").bind(work.id, key)
      : mark === "approved"
        ? env.DB.prepare(`INSERT INTO content_checks(work_id,chunk_id,unit_key,approved_by,approved_at) VALUES(?,?,?,?,?)
            ON CONFLICT(work_id,unit_key) DO UPDATE SET approved_by=excluded.approved_by,approved_at=excluded.approved_at`).bind(work.id, chunkID, key, who.memberID, now)
        : env.DB.prepare(`INSERT INTO content_checks(work_id,chunk_id,unit_key,checked_by,checked_at) VALUES(?,?,?,?,?)
            ON CONFLICT(work_id,unit_key) DO UPDATE SET checked_by=excluded.checked_by,checked_at=excluded.checked_at`).bind(work.id, chunkID, key, who.memberID, now)));
  }
  if (mark === "approved") await wholeWorkApproved(env, who, work);
  return json({ ok: true, marked: known.length });
}

async function unitKeys(env: Env, base: Baseline, work: Work, chunkID: string): Promise<Set<string>> {
  const file = await stored<{ units?: Unit[] }>(env, chunkKey(base, work.id, chunkID));
  return new Set((file?.units ?? []).map(unit => unit.key));
}

// MARK: - Publishing

/** Revisions are numbered by the clock (minutes since 2026 began), so a number is never given
 *  twice: not even after the platform's records are restored to an earlier state, when counting
 *  1, 2, 3 would hand an app a new text under a number it already holds an older text for. */
export function revisionFloor(now: Date): number {
  return Math.max(0, Math.floor((now.getTime() - Date.UTC(2026, 0, 1)) / 60_000));
}

/** POST publish {ids?, note?} - every approved correction (or the chosen ones) goes out as one revision. */
async function publish(env: Env, who: Who, base: Baseline, input: Record<string, unknown>): Promise<Response> {
  const rights = can(who, await settings(env));
  if (!rights.publish) return forbidden("Publishing is for the app's admins.");
  const chosen = Array.isArray(input.ids) ? new Set(input.ids.filter((id): id is string => typeof id === "string")) : null;
  const rows = await env.DB.prepare("SELECT * FROM content_edits WHERE status='approved' ORDER BY updated_at LIMIT 2000").all<EditRow>();
  const visible = new Set(base.works.filter(work => inScope(who, work)).map(work => work.id));
  const edits = (rows.results ?? []).filter(row => visible.has(row.work_id) && (!chosen || chosen.has(row.id)));
  if (!edits.length) return badRequest("Nothing approved is waiting to be published.");
  const now = new Date().toISOString();
  const note = cleanText(input.note, 500) ?? null;
  const head = await env.DB.prepare("SELECT COALESCE(MAX(rev),0) AS rev FROM content_revisions").first<{ rev: number }>();
  const rev = Math.max(Number(head?.rev ?? 0), base.corrections, revisionFloor(new Date())) + 1;
  // The revision's number is taken first: two people publishing at once cannot share one. It
  // is marked unfinished (changes -1) until every correction in it is written, and the apps
  // are sent nothing of a revision that is not finished.
  try {
    await env.DB.prepare("INSERT INTO content_revisions(rev,published_by,published_at,changes,note) VALUES(?,?,?,-1,?)")
      .bind(rev, who.memberID, now, note).run();
  } catch { return conflict("Someone else is publishing. Try again in a moment."); }
  let published = 0;
  for (let start = 0; start < edits.length; start += 25) {
    const group = edits.slice(start, start + 25);
    await env.DB.batch(group.flatMap(edit => [
      env.DB.prepare(`INSERT INTO content_published(work_id,chunk_id,unit_key,field,text,layout,rev,edit_id,published_at) VALUES(?,?,?,?,?,?,?,?,?)
          ON CONFLICT(work_id,unit_key,field) DO UPDATE SET chunk_id=excluded.chunk_id,text=excluded.text,layout=excluded.layout,rev=excluded.rev,
          edit_id=excluded.edit_id,published_at=excluded.published_at`)
        .bind(edit.work_id, edit.chunk_id, edit.unit_key, edit.field, edit.text, edit.layout, rev, edit.id, now),
      env.DB.prepare("UPDATE content_edits SET status='published',published_rev=?,updated_at=? WHERE id=? AND status='approved'").bind(rev, now, edit.id),
    ]));
    published += group.length;
  }
  await env.DB.prepare("UPDATE content_revisions SET changes=? WHERE rev=?").bind(published, rev).run();
  await audit(env, who, "publish", "content-revision", String(rev), { changes: published });
  return json({ ok: true, revision: rev, published });
}

async function revisions(env: Env): Promise<Response> {
  const rows = await env.DB.prepare(`SELECT r.rev,r.published_at,r.changes,r.note,
      (SELECT COALESCE(display_name,email,'Member') FROM members WHERE id=r.published_by) AS name FROM content_revisions r WHERE r.changes>=0 ORDER BY r.rev DESC LIMIT 200`)
    .all<{ rev: number; published_at: string; changes: number; note: string | null; name: string | null }>();
  return json({ revisions: (rows.results ?? []).map(row => ({ revision: row.rev, publishedAt: row.published_at, changes: row.changes,
    note: row.note ?? undefined, publishedBy: row.name ?? "Member" })) });
}

/** GET /v1/content/updates?since=&after= - public: every published correction newer than the revision an app holds. */
export async function contentUpdates(env: Env, url: URL): Promise<Response> {
  const since = Number(url.searchParams.get("since") ?? 0);
  if (!Number.isInteger(since) || since < 0) return badRequest("Invalid revision");
  let position: [number, string, string, string] = [since, "￿", "", ""];
  const after = url.searchParams.get("after");
  if (after) {
    try {
      const [rev, work, key, field] = JSON.parse(atob(after.replace(/-/g, "+").replace(/_/g, "/"))) as [number, string, string, string];
      if (!Number.isInteger(rev) || typeof work !== "string" || typeof key !== "string" || typeof field !== "string") throw new Error("cursor");
      position = [rev, work, key, field];
    } catch { return badRequest("Invalid cursor"); }
  }
  const LIMIT = 150;
  // The newest finished revision is read first, and nothing newer than it is sent: an app that
  // records a revision has been given every correction up to it, whatever is being published
  // at that moment.
  const head = await env.DB.prepare("SELECT COALESCE(MAX(rev),0) AS rev FROM content_revisions WHERE changes>=0").first<{ rev: number }>();
  const newest = Number(head?.rev ?? 0);
  const rows = await env.DB.prepare(`SELECT work_id,unit_key,field,text,layout,rev FROM content_published
      WHERE rev>? AND rev<=? AND (rev,work_id,unit_key,field)>(?,?,?,?) ORDER BY rev,work_id,unit_key,field LIMIT ?`)
    .bind(since, newest, ...position, LIMIT + 1).all<{ work_id: string; unit_key: string; field: string; text: string; layout: string | null; rev: number }>();
  const list = rows.results ?? [];
  const page = list.slice(0, LIMIT);
  const last = page[page.length - 1];
  const next = list.length > LIMIT && last
    ? btoa(JSON.stringify([last.rev, last.work_id, last.unit_key, last.field])).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "") : undefined;
  const body = JSON.stringify({
    revision: newest,
    updates: page.map(row => ({ work: row.work_id, key: row.unit_key, field: row.field, text: row.text, ...(row.layout !== null ? { layout: row.layout } : {}), rev: row.rev })),
    ...(next ? { next } : {}),
  });
  return new Response(body, { headers: { "content-type": "application/json; charset=utf-8", "cache-control": "public, max-age=60", "x-content-type-options": "nosniff" } });
}

// MARK: - Notices

async function installations(env: Env, memberIDs: string[]): Promise<string[]> {
  if (!memberIDs.length) return [];
  const rows = await env.DB.prepare(`SELECT DISTINCT installation_id FROM member_devices WHERE member_id IN (${memberIDs.map(() => "?").join(",")})`)
    .bind(...memberIDs.slice(0, 90)).all<{ installation_id: string }>();
  return (rows.results ?? []).map(row => row.installation_id);
}

async function superAdminIDs(env: Env): Promise<string[]> {
  const emails = (env.SUPER_ADMIN_EMAILS ?? "").split(",").map(value => value.trim().toLowerCase()).filter(Boolean);
  if (!emails.length) return [];
  const rows = await env.DB.prepare(`SELECT id FROM members WHERE lower(email) IN (${emails.map(() => "?").join(",")})`).bind(...emails).all<{ id: string }>();
  return (rows.results ?? []).map(row => row.id);
}

/** One notice of a kind at most every twenty minutes, however many corrections arrive in between. */
async function noticeDue(env: Env, kind: string, now: Date): Promise<boolean> {
  const before = new Date(now.getTime() - NOTICE_MINUTES * 60_000).toISOString();
  const claimed = await env.DB.prepare(`INSERT INTO content_settings(key,value,updated_at) VALUES(?,?,?)
      ON CONFLICT(key) DO UPDATE SET value=excluded.value,updated_at=excluded.updated_at WHERE content_settings.updated_at<?`)
    .bind(`notice:${kind}`, now.toISOString(), now.toISOString(), before).run();
  return (claimed.meta?.changes ?? 0) > 0;
}

/** After a correction is sent in or approved: the people who act on it next are told on their phones. */
async function afterChange(env: Env, who: Who, status: string): Promise<void> {
  try {
    const now = new Date();
    if (status === "submitted") {
      if (!await noticeDue(env, "submitted", now)) return;
      const approvers = await env.DB.prepare("SELECT member_id FROM content_roles WHERE role IN ('approver','manager') AND member_id IS NOT NULL").all<{ member_id: string }>();
      const people = [...new Set([...(approvers.results ?? []).map(row => row.member_id), ...await superAdminIDs(env)])].filter(id => id !== who.memberID);
      await sendPushToInstallations(env, `content-submitted-${now.getTime()}`, "markaz", await installations(env, people),
        "Text corrections to decide", "Corrections are waiting for the Markaz's decision in the console.", "darulirfan://markaz");
    } else if (status === "approved" || status === "awaiting-admin") {
      if (!await noticeDue(env, status, now)) return;
      const people = (await superAdminIDs(env)).filter(id => id !== who.memberID);
      await sendPushToInstallations(env, `content-${status}-${now.getTime()}`, "markaz", await installations(env, people),
        status === "approved" ? "Approved text corrections" : "A change to Arabic to decide",
        status === "approved" ? "The Markaz approved corrections. They are ready to be published from the console."
          : "The Markaz approved a correction that touches Arabic. It waits for your decision in the console.", "darulirfan://markaz");
    }
  } catch {
    // A notice that cannot be sent never undoes the work it tells of.
  }
}

async function wholeWorkApproved(env: Env, who: Who, work: Work): Promise<void> {
  try {
    const done = await env.DB.prepare("SELECT COUNT(*) AS n FROM content_checks WHERE work_id=? AND approved_at IS NOT NULL").bind(work.id).first<{ n: number }>();
    if (Number(done?.n ?? 0) < work.units) return;
    const claimed = await env.DB.prepare("INSERT OR IGNORE INTO content_settings(key,value,updated_at) VALUES(?,?,?)")
      .bind(`approved:${work.id}`, who.memberID, new Date().toISOString()).run();
    if ((claimed.meta?.changes ?? 0) === 0) return;
    const people = (await superAdminIDs(env)).filter(id => id !== who.memberID);
    await sendPushToInstallations(env, `content-work-${work.id}`, "markaz", await installations(env, people),
      "A text is approved in full", `${work.title}: every part was read and approved by the Markaz.`, "darulirfan://markaz");
  } catch {
    // As above.
  }
}

// MARK: - People and settings

async function people(env: Env): Promise<Response> {
  const rows = await env.DB.prepare(`SELECT r.id,r.member_id,r.email,r.name,r.role,r.scope_json,r.granted_at,m.display_name,m.email AS member_email,m.last_seen_at,
      (SELECT COALESCE(display_name,email,'Member') FROM members WHERE 'member:' || id=r.granted_by) AS granter
    FROM content_roles r LEFT JOIN members m ON m.id=r.member_id ORDER BY r.granted_at DESC`)
    .all<{ id: string; member_id: string | null; email: string | null; name: string | null; role: string; scope_json: string; granted_at: string;
      display_name: string | null; member_email: string | null; last_seen_at: string | null; granter: string | null }>();
  const emails = (env.SUPER_ADMIN_EMAILS ?? "").split(",").map(value => value.trim().toLowerCase()).filter(Boolean);
  const admins = emails.length ? await env.DB.prepare(`SELECT COALESCE(display_name,email) AS name FROM members WHERE lower(email) IN (${emails.map(() => "?").join(",")})`)
    .bind(...emails).all<{ name: string }>() : null;
  return json({
    people: (rows.results ?? []).map(row => ({ id: row.id, memberID: row.member_id ?? undefined, name: row.display_name ?? row.name ?? row.email ?? "Member",
      email: row.email ?? row.member_email ?? undefined, role: row.role, scope: scopeOf(row.scope_json), grantedAt: row.granted_at,
      grantedBy: row.granter ?? undefined, signedIn: row.member_id !== null, lastSeenAt: row.last_seen_at ?? undefined })),
    appAdmins: (admins?.results ?? []).map(row => row.name),
  });
}

/** POST people {memberID | email, name?, role, scope?} - gives a role, or changes the one a person has. */
async function grant(env: Env, who: Who, rights: ReturnType<typeof can>, input: Record<string, unknown>): Promise<Response> {
  if (!rights.managePeople) return forbidden();
  const role = (ROLES as unknown[]).includes(input.role) ? input.role as ContentRole : null;
  if (!role) return badRequest("Choose a role.");
  // The people who give roles are themselves chosen by the app's admins.
  if (role === "manager" && !who.superAdmin) return forbidden("Only the app's admins make a manager.");
  const scope = JSON.stringify(scopeOf(JSON.stringify(input.scope ?? {})));
  const now = new Date().toISOString();
  const memberID = typeof input.memberID === "string" && /^[0-9a-f]{32}$/.test(input.memberID) ? input.memberID : null;
  const email = typeof input.email === "string" ? input.email.trim().toLowerCase() : "";
  const name = cleanText(input.name, 120) ?? null;
  if (memberID) {
    const member = await env.DB.prepare("SELECT id,email FROM members WHERE id=?").bind(memberID).first<{ id: string; email: string | null }>();
    if (!member) return notFound();
    const had = await env.DB.prepare("SELECT role FROM content_roles WHERE member_id=?").bind(memberID).first<{ role: string }>();
    if (had?.role === "manager" && !who.superAdmin) return forbidden("Only the app's admins change a manager.");
    await env.DB.prepare(`INSERT INTO content_roles(id,member_id,email,name,role,scope_json,granted_by,granted_at) VALUES(?,?,?,?,?,?,?,?)
        ON CONFLICT(member_id) WHERE member_id IS NOT NULL DO UPDATE SET role=excluded.role,scope_json=excluded.scope_json,granted_by=excluded.granted_by,granted_at=excluded.granted_at`)
      .bind(newID("cr"), memberID, null, name, role, scope, `member:${who.memberID}`, now).run();
  } else {
    if (!/^[^\s@]{1,64}@[^\s@]{1,190}\.[^\s@]{2,}$/.test(email)) return badRequest("Enter the person's email address.");
    // Someone who has signed in with that address already gets the role on their account.
    const member = await env.DB.prepare("SELECT id FROM members WHERE lower(email)=? OR lower(google_email)=? LIMIT 1").bind(email, email).first<{ id: string }>();
    if (member) return grant(env, who, rights, { ...input, memberID: member.id, email: undefined });
    const had = await env.DB.prepare("SELECT role FROM content_roles WHERE email=?").bind(email).first<{ role: string }>();
    if (had?.role === "manager" && !who.superAdmin) return forbidden("Only the app's admins change a manager.");
    await env.DB.prepare(`INSERT INTO content_roles(id,member_id,email,name,role,scope_json,granted_by,granted_at) VALUES(?,?,?,?,?,?,?,?)
        ON CONFLICT(email) WHERE email IS NOT NULL DO UPDATE SET role=excluded.role,scope_json=excluded.scope_json,name=COALESCE(excluded.name,content_roles.name),
        granted_by=excluded.granted_by,granted_at=excluded.granted_at`)
      .bind(newID("cr"), null, email, name, role, scope, `member:${who.memberID}`, now).run();
  }
  await audit(env, who, "grant", "content-role", memberID ?? email, { role });
  return people(env);
}

async function revoke(env: Env, who: Who, rights: ReturnType<typeof can>, id: string): Promise<Response> {
  if (!rights.managePeople) return forbidden();
  const row = await env.DB.prepare("SELECT role,member_id,email FROM content_roles WHERE id=?").bind(id).first<{ role: string; member_id: string | null; email: string | null }>();
  if (!row) return notFound();
  if (row.role === "manager" && !who.superAdmin) return forbidden("Only the app's admins remove a manager.");
  await env.DB.prepare("DELETE FROM content_roles WHERE id=?").bind(id).run();
  await audit(env, who, "revoke", "content-role", row.member_id ?? row.email ?? id, { role: row.role });
  return people(env);
}

/** GET people/search?q= - members by name or address, to give a role to someone who has signed in. */
async function searchPeople(env: Env, rights: ReturnType<typeof can>, url: URL): Promise<Response> {
  if (!rights.managePeople) return forbidden();
  const q = (url.searchParams.get("q") ?? "").trim().toLowerCase().replace(/[%_\\]/g, "");
  if (q.length < 2) return json({ members: [] });
  const rows = await env.DB.prepare(`SELECT id,display_name,email FROM members WHERE apple_subject NOT LIKE 'web-guest:%' AND apple_subject NOT LIKE 'sheikh-guest:%'
      AND (lower(display_name) LIKE ? OR lower(email) LIKE ?) ORDER BY last_seen_at DESC LIMIT 20`).bind(`%${q}%`, `%${q}%`)
    .all<{ id: string; display_name: string | null; email: string | null }>();
  return json({ members: (rows.results ?? []).map(row => ({ id: row.id, name: row.display_name ?? undefined, email: row.email ?? undefined })) });
}

async function saveSettings(env: Env, who: Who, rights: ReturnType<typeof can>, input: Record<string, unknown>): Promise<Response> {
  if (!rights.settings) return forbidden("These settings are for the app's admins.");
  const now = new Date().toISOString();
  for (const key of ["markazPublishes", "arabicNeedsAppAdmin"] as const) {
    if (typeof input[key] !== "boolean") continue;
    await env.DB.prepare("INSERT INTO content_settings(key,value,updated_at) VALUES(?,?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value,updated_at=excluded.updated_at")
      .bind(key, input[key] ? "1" : "0", now).run();
    await audit(env, who, "setting", "content-setting", key, { value: input[key] });
  }
  return json({ ok: true, settings: await settings(env) });
}

// MARK: - Routes

/** Everything under /v1/console/ for a signed-in member. `rest` is the path after it. */
export async function consoleRequest(request: Request, env: Env, memberID: string, rest: string, url: URL, withinLimit: () => Promise<boolean>): Promise<Response> {
  const who = await whoIs(env, memberID);
  if (!who) return json({ error: "Member sign-in required" }, { status: 401 });
  const method = request.method;
  if (method === "GET" && rest === "access") return access(env, who);
  const rights = can(who, await settings(env));
  // Someone with no role sees that they have none, and nothing else.
  if (!rights.review) return forbidden("You have no role in the console yet. Ask the Markaz to add you.");

  let input: Record<string, unknown> = {};
  if (method === "POST" || method === "PUT") {
    if (!await withinLimit()) return json({ error: "Too many requests" }, { status: 429 });
    const text = await request.text();
    if (text.trim()) {
      const parsed: unknown = JSON.parse(text);
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return badRequest("Invalid request");
      input = parsed as Record<string, unknown>;
    }
  }
  const [section = "", entity = ""] = rest.split("/");

  if (section === "people") {
    if (method === "GET" && entity === "search") return searchPeople(env, rights, url);
    if (method === "GET" && !entity) return rights.managePeople ? people(env) : forbidden();
    if (method === "POST" && !entity) return grant(env, who, rights, input);
    if (method === "DELETE" && /^cr-[0-9a-f]{16}$/.test(entity)) return revoke(env, who, rights, entity);
    return notFound();
  }
  // The pools (pw/CONTENT_POOLS_CONTRACT.md): lists of ayat, narrations and sayings the Markaz keeps.
  if (section === "pools") return poolsRequest(env, who, method, rest.split("/").slice(1), url, input);
  // Who is offered the full app beside the Phase 1 app (appAccess.ts): the app's admins keep this list.
  if (section === "full-app") return fullAppRequest(env, who, method, entity, input);
  if (section === "settings" && method === "PUT") return saveSettings(env, who, rights, input);
  if (section === "revisions" && method === "GET") return revisions(env);

  const base = await baseline(env);
  if (!base) return json({ error: "The texts are not loaded yet." }, { status: 503 });
  if (method === "GET") {
    if (section === "works") return works(env, who, base);
    if (section === "chunk") return chunkFile(env, who, base, url);
    if (section === "state") return state(env, who, base, url);
    if (section === "progress") return progress(env, who, base, url);
    if (section === "edits" && !entity) return listEdits(env, who, base, url);
    if (section === "history") return history(env, who, base, url);
  }
  if (method === "POST") {
    if (section === "edits" && !entity) return propose(env, who, base, input);
    if (section === "edits" && /^ce-[0-9a-f]{16}$/.test(entity)) return decide(env, who, base, entity, input);
    if (section === "checks") return check(env, who, base, input);
    if (section === "publish") return publish(env, who, base, input);
  }
  return notFound();
}
