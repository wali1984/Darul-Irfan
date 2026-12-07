// The app's two faces (owner 2026-12-07): everyone has the Phase 1 app; the
// full app is a switch offered only to the app's admins and to the people they
// put on a list in the console. The app learns it from GET /v1/members/me.
import { afterEach, describe, expect, it, vi } from "vitest";
import worker from "../src/index";
import type { Env } from "../src/contracts";
import { sqliteD1 } from "./sqlite-d1";

async function sha256(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return [...new Uint8Array(digest)].map(byte => byte.toString(16).padStart(2, "0")).join("");
}

const OWNER = "5".repeat(32), MANAGER = "a".repeat(32), MEMBER = "b".repeat(32), LATE = "c".repeat(32), VISITOR = "d".repeat(32);
const TOKENS: Record<string, string> = { [OWNER]: "1".repeat(64), [MANAGER]: "2".repeat(64), [MEMBER]: "3".repeat(64), [LATE]: "4".repeat(64), [VISITOR]: "6".repeat(64) };

async function setup() {
  const { db, raw } = sqliteD1();
  vi.stubGlobal("fetch", async () => new Response("", { status: 200 }));
  const now = new Date().toISOString(), later = new Date(Date.now() + 86_400_000).toISOString();
  const people: [string, string, string, string | null][] = [[OWNER, "apple", "Owner", "boss@example.com"], [MANAGER, "apple", "Markaz Sahib", "markaz@example.com"],
    [MEMBER, "apple", "Hafiz Ahmad", "ahmad@example.com"], [LATE, "apple", "Newcomer", null], [VISITOR, "sheikh-guest", "Visitor", null]];
  for (const [id, kind, name, email] of people) {
    raw.prepare("INSERT INTO members(id,apple_subject,display_name,email,created_at,last_seen_at) VALUES(?,?,?,?,?,?)").run(id, `${kind}:${id}`, name, email, now, now);
    raw.prepare("INSERT INTO member_sessions(token_hash,member_id,created_at,expires_at,last_seen_at) VALUES(?,?,?,?,?)").run(await sha256(TOKENS[id]!), id, now, later, now);
  }
  const env = { DB: db, SUPER_ADMIN_EMAILS: "boss@example.com", PUBLIC_BASE_URL: "https://api.example.com" } as unknown as Env;
  const call = async (who: string | null, method: string, path: string, body?: unknown) => {
    const response = await worker.fetch(new Request(`https://api.example.com${path}`, {
      method, headers: { ...(who ? { authorization: `Bearer ${TOKENS[who]}` } : {}), "cf-connecting-ip": "7.7.7.7", ...(body ? { "content-type": "application/json" } : {}) },
      body: body ? JSON.stringify(body) : undefined,
    }), env);
    return { status: response.status, body: await response.json().catch(() => null) as Record<string, any> };
  };
  const offered = async (who: string) => (await call(who, "GET", "/v1/members/me")).body.fullApp;
  return { raw, call, offered };
}

afterEach(() => vi.unstubAllGlobals());

describe("The full app beside the Phase 1 app", () => {
  it("is offered to the app's admins and to nobody else until they are chosen", async () => {
    const { call, offered } = await setup();
    expect(await offered(OWNER)).toBe(true);
    expect(await offered(MEMBER)).toBe(false);
    expect(await offered(VISITOR)).toBe(false);
    expect((await call(null, "GET", "/v1/members/me")).status).toBe(401);
    // The answer the released apps read keeps what it had.
    expect((await call(MEMBER, "GET", "/v1/members/me")).body).toMatchObject({ memberID: MEMBER, role: "member", displayName: "Hafiz Ahmad", isVisitor: false });
  });

  it("is given and taken away by the app's admins, and the member's app is told", async () => {
    const { call, offered, raw } = await setup();
    const given = await call(OWNER, "POST", "/v1/console/full-app", { memberID: MEMBER });
    expect(given.status).toBe(200);
    expect(given.body.appAdmins).toEqual(["Owner"]);
    expect(given.body.people).toHaveLength(1);
    expect(given.body.people[0]).toMatchObject({ memberID: MEMBER, name: "Hafiz Ahmad", email: "ahmad@example.com", signedIn: true, grantedBy: "Owner" });
    expect(await offered(MEMBER)).toBe(true);
    // The answer to a change of name says the same, so an app that keeps it does not lose the switch.
    expect((await call(MEMBER, "PUT", "/v1/members/me", { displayName: "Hafiz Ahmad" })).body).toMatchObject({ fullApp: true });
    // Chosen twice is on the list once.
    expect((await call(OWNER, "POST", "/v1/console/full-app", { email: "Ahmad@Example.com" })).body.people).toHaveLength(1);
    const id = given.body.people[0].id;
    expect(id).toMatch(/^fa-[0-9a-f]{16}$/);
    const taken = await call(OWNER, "DELETE", `/v1/console/full-app/${id}`);
    expect(taken.status).toBe(200);
    expect(taken.body.people).toEqual([]);
    expect(await offered(MEMBER)).toBe(false);
    expect((await call(OWNER, "DELETE", `/v1/console/full-app/${id}`)).status).toBe(404);
    expect(raw.prepare("SELECT action,entity_type,entity_id FROM audit_log WHERE entity_type='full-app-access' ORDER BY id").all())
      .toMatchObject([{ action: "grant", entity_id: MEMBER }, { action: "revoke", entity_id: MEMBER }]);
  });

  it("is the app's admins' list alone: the console's other roles neither read nor change it", async () => {
    const { call, offered } = await setup();
    expect((await call(OWNER, "POST", "/v1/console/people", { memberID: MANAGER, role: "manager" })).status).toBe(200);
    expect((await call(MANAGER, "GET", "/v1/console/full-app")).status).toBe(403);
    expect((await call(MANAGER, "POST", "/v1/console/full-app", { memberID: MANAGER })).status).toBe(403);
    expect((await call(MEMBER, "GET", "/v1/console/full-app")).status).toBe(403);
    expect((await call(MEMBER, "POST", "/v1/console/full-app", { memberID: MEMBER })).status).toBe(403);
    expect((await call(null, "GET", "/v1/console/full-app")).status).toBe(401);
    expect(await offered(MANAGER)).toBe(false);
    expect(await offered(MEMBER)).toBe(false);
  });

  it("keeps a place for an address until its owner first signs in", async () => {
    const { call, offered, raw } = await setup();
    const waiting = await call(OWNER, "POST", "/v1/console/full-app", { email: " Late@Example.com ", name: "Brother Late" });
    expect(waiting.body.people[0]).toMatchObject({ name: "Brother Late", email: "late@example.com", signedIn: false });
    expect(waiting.body.people[0].memberID).toBeUndefined();
    expect(await offered(LATE)).toBe(false);
    // They sign in with Google under that address: the place is their account's from then on.
    raw.prepare("UPDATE members SET google_email='Late@example.com' WHERE id=?").run(LATE);
    expect(await offered(LATE)).toBe(true);
    const list = (await call(OWNER, "GET", "/v1/console/full-app")).body.people;
    expect(list).toHaveLength(1);
    expect(list[0]).toMatchObject({ memberID: LATE, name: "Newcomer", signedIn: true });
    // Taken off the list, the address no longer brings them back.
    expect((await call(OWNER, "DELETE", `/v1/console/full-app/${list[0].id}`)).body.people).toEqual([]);
    expect(await offered(LATE)).toBe(false);
  });

  it("leaves one place when a person is chosen by address and again by account", async () => {
    const { call, offered, raw } = await setup();
    await call(OWNER, "POST", "/v1/console/full-app", { email: "soon@example.com" });
    raw.prepare("UPDATE members SET email='soon@example.com' WHERE id=?").run(LATE);
    const both = await call(OWNER, "POST", "/v1/console/full-app", { memberID: LATE });
    expect(both.body.people).toHaveLength(1);
    expect(both.body.people[0]).toMatchObject({ memberID: LATE, signedIn: true });
    expect((await call(OWNER, "DELETE", `/v1/console/full-app/${both.body.people[0].id}`)).body.people).toEqual([]);
    expect(await offered(LATE)).toBe(false);
  });

  it("refuses what is not a person's account or address", async () => {
    const { call } = await setup();
    expect((await call(OWNER, "POST", "/v1/console/full-app", { email: "not an address" })).status).toBe(400);
    expect((await call(OWNER, "POST", "/v1/console/full-app", {})).status).toBe(400);
    expect((await call(OWNER, "POST", "/v1/console/full-app", { memberID: "e".repeat(32) })).status).toBe(404);
    expect((await call(OWNER, "POST", "/v1/console/full-app", { memberID: VISITOR })).status).toBe(400);
    expect((await call(OWNER, "DELETE", "/v1/console/full-app/fa-zz")).status).toBe(404);
    expect((await call(OWNER, "PUT", "/v1/console/full-app", { memberID: MEMBER })).status).toBe(404);
    expect((await call(OWNER, "GET", "/v1/console/full-app")).body).toEqual({ people: [], appAdmins: ["Owner"] });
  });

  it("forgets a person whose account is deleted", async () => {
    const { call } = await setup();
    await call(OWNER, "POST", "/v1/console/full-app", { memberID: MEMBER });
    expect((await call(MEMBER, "DELETE", "/v1/members/me")).status).toBe(204);
    expect((await call(OWNER, "GET", "/v1/console/full-app")).body.people).toEqual([]);
  });
});
