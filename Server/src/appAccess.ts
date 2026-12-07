import type { Env } from "./contracts";
import { isSuperAdmin } from "./community";
import { cleanText, json } from "./util";

// The app's two faces (owner 2026-12-07): the apps open as the Phase 1 app for
// everyone. The full app, with its Halqah section, is a switch in the app's
// Settings, and only these people are offered it: the app's admins, and the
// people the admins put on this list. Nobody else is told the switch exists.
//
// The list is kept in the Markaz console (People), by the app's admins only.
// An app learns whether its signed-in member is on it from GET /v1/members/me
// (`fullApp`), so a person must be signed in to the app with the chosen account.

interface Row {
  id: string; member_id: string | null; email: string | null; name: string | null; granted_at: string;
  display_name: string | null; member_email: string | null; google_email: string | null; last_seen_at: string | null; granter: string | null;
}

const forbidden = () => json({ error: "This list is kept by the app's admins." }, { status: 403 });
const notFound = () => json({ error: "Not found" }, { status: 404 });
const badRequest = (error: string) => json({ error }, { status: 400 });
const newID = () => `fa-${crypto.randomUUID().replace(/-/g, "").slice(0, 16)}`;

/** The addresses an account signed in with (Apple's and Google's), in lower case. */
const addressesOf = (member: { email: string | null; google_email: string | null }): string[] =>
  [...new Set([member.email, member.google_email].filter((value): value is string => !!value).map(value => value.trim().toLowerCase()))];

/** A place kept for an address is one place: once the account itself is on the list, or off it, the waiting one goes. */
async function dropWaiting(env: Env, memberID: string): Promise<void> {
  const member = await env.DB.prepare("SELECT email,google_email FROM members WHERE id=?").bind(memberID)
    .first<{ email: string | null; google_email: string | null }>();
  for (const address of member ? addressesOf(member) : []) {
    await env.DB.prepare("DELETE FROM full_app_access WHERE email=? AND member_id IS NULL").bind(address).run();
  }
}

/** Whether this member is offered the full app: an app admin, or someone on the list. */
export async function mayUseFullApp(env: Env, memberID: string): Promise<boolean> {
  const member = await env.DB.prepare("SELECT id,email,google_email FROM members WHERE id=?").bind(memberID)
    .first<{ id: string; email: string | null; google_email: string | null }>();
  if (!member) return false;
  if (isSuperAdmin(env, member)) return true;
  if (await env.DB.prepare("SELECT 1 AS ok FROM full_app_access WHERE member_id=?").bind(memberID).first()) return true;
  // Chosen by address before their first sign-in: the place becomes their account's now.
  for (const address of addressesOf(member)) {
    const waiting = await env.DB.prepare("SELECT id FROM full_app_access WHERE email=? AND member_id IS NULL").bind(address).first<{ id: string }>();
    if (!waiting) continue;
    await env.DB.prepare("UPDATE full_app_access SET member_id=? WHERE id=? AND member_id IS NULL").bind(memberID, waiting.id).run();
    return true;
  }
  return false;
}

async function list(env: Env): Promise<Response> {
  const rows = await env.DB.prepare(`SELECT a.id,a.member_id,a.email,a.name,a.granted_at,m.display_name,m.email AS member_email,m.google_email,m.last_seen_at,
      (SELECT COALESCE(display_name,email,'Member') FROM members WHERE 'member:' || id=a.granted_by) AS granter
    FROM full_app_access a LEFT JOIN members m ON m.id=a.member_id ORDER BY a.granted_at DESC, a.id`).all<Row>();
  const emails = (env.SUPER_ADMIN_EMAILS ?? "").split(",").map(value => value.trim().toLowerCase()).filter(Boolean);
  const admins = emails.length ? await env.DB.prepare(`SELECT COALESCE(display_name,email) AS name FROM members WHERE lower(email) IN (${emails.map(() => "?").join(",")})`)
    .bind(...emails).all<{ name: string }>() : null;
  return json({
    people: (rows.results ?? []).map(row => ({ id: row.id, memberID: row.member_id ?? undefined, name: row.display_name ?? row.name ?? row.email ?? "Member",
      email: row.email ?? row.member_email ?? row.google_email ?? undefined, grantedAt: row.granted_at, grantedBy: row.granter ?? undefined,
      signedIn: row.member_id !== null, lastSeenAt: row.last_seen_at ?? undefined })),
    appAdmins: (admins?.results ?? []).map(row => row.name),
  });
}

async function log(env: Env, actor: string, action: string, id: string): Promise<void> {
  await env.DB.prepare("INSERT INTO audit_log(actor_email,action,entity_type,entity_id,before_json,after_json,created_at) VALUES(?,?,?,?,?,?,?)")
    .bind(`member:${actor}`, action, "full-app-access", id, null, null, new Date().toISOString()).run();
}

/** POST {memberID | email, name?} - puts a person on the list. Someone already on it stays once. */
async function add(env: Env, actor: string, input: Record<string, unknown>): Promise<Response> {
  const now = new Date().toISOString();
  const memberID = typeof input.memberID === "string" && /^[0-9a-f]{32}$/.test(input.memberID) ? input.memberID : null;
  const email = typeof input.email === "string" ? input.email.trim().toLowerCase() : "";
  const name = cleanText(input.name, 120) ?? null;
  if (memberID) {
    const member = await env.DB.prepare("SELECT id,apple_subject FROM members WHERE id=?").bind(memberID).first<{ id: string; apple_subject: string }>();
    if (!member) return notFound();
    // A visitor's place on the stage is not an account anyone signs in to again.
    if (/^(web|sheikh)-guest:/.test(member.apple_subject)) return badRequest("This is a visitor, not a signed-in account.");
    const added = await env.DB.prepare(`INSERT INTO full_app_access(id,member_id,email,name,granted_by,granted_at) VALUES(?,?,?,?,?,?)
        ON CONFLICT(member_id) WHERE member_id IS NOT NULL DO NOTHING`)
      .bind(newID(), memberID, null, name, `member:${actor}`, now).run();
    await dropWaiting(env, memberID);
    if (added.meta.changes) await log(env, actor, "grant", memberID);
  } else {
    if (!/^[^\s@]{1,64}@[^\s@]{1,190}\.[^\s@]{2,}$/.test(email)) return badRequest("Enter the person's email address.");
    // Someone who has signed in with that address already gets it on their account.
    const member = await env.DB.prepare("SELECT id FROM members WHERE lower(email)=? OR lower(google_email)=? LIMIT 1").bind(email, email).first<{ id: string }>();
    if (member) return add(env, actor, { memberID: member.id, name: input.name });
    const added = await env.DB.prepare(`INSERT INTO full_app_access(id,member_id,email,name,granted_by,granted_at) VALUES(?,?,?,?,?,?)
        ON CONFLICT(email) WHERE email IS NOT NULL DO NOTHING`)
      .bind(newID(), null, email, name, `member:${actor}`, now).run();
    if (added.meta.changes) await log(env, actor, "grant", email);
    // Asked for again with a name: the name it is listed under until the person signs in.
    else if (name) await env.DB.prepare("UPDATE full_app_access SET name=? WHERE email=? AND member_id IS NULL").bind(name, email).run();
  }
  return list(env);
}

async function remove(env: Env, actor: string, id: string): Promise<Response> {
  const row = await env.DB.prepare("SELECT member_id,email FROM full_app_access WHERE id=?").bind(id).first<{ member_id: string | null; email: string | null }>();
  if (!row) return notFound();
  await env.DB.prepare("DELETE FROM full_app_access WHERE id=?").bind(id).run();
  if (row.member_id) await dropWaiting(env, row.member_id);
  await log(env, actor, "revoke", row.member_id ?? row.email ?? id);
  return list(env);
}

/** The console's routes: GET full-app, POST full-app, DELETE full-app/<id>. The app's admins only. */
export async function fullAppRequest(env: Env, who: { memberID: string; superAdmin: boolean }, method: string, entity: string, input: Record<string, unknown>): Promise<Response> {
  if (!who.superAdmin) return forbidden();
  if (method === "GET" && !entity) return list(env);
  if (method === "POST" && !entity) return add(env, who.memberID, input);
  if (method === "DELETE" && /^fa-[0-9a-f]{16}$/.test(entity)) return remove(env, who.memberID, entity);
  return notFound();
}
