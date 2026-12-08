// Who leads the live Zikr (owner 2026-12-08): the stage shows the Sheikh's
// picture also on the days a Khalifa-e-Majaz leads, so the relay names the
// leader by a key and every screen reads a heading and a name back as
// `live.leader`. The name belongs to the session it was read in: it is gone
// when that session ends and never starts the next one, and naming it changes
// nothing else about the session.
import { afterEach, describe, expect, it, vi } from "vitest";
import worker from "../src/index";
import type { Env } from "../src/contracts";
import { resetAPNSToken } from "../src/apns";
import { endAfterDua, relayLeader, RELAY_AUTHOR } from "../src/groupZikrStages";
import { retireHalqah } from "../src/halqahs";
import { beginSession, endSession } from "../src/session";
import { ZIKR_LEADERS, zikrLeader } from "../src/zikrLeaders";
import { sqliteD1 } from "./sqlite-d1";

async function sha256(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return [...new Uint8Array(digest)].map(byte => byte.toString(16).padStart(2, "0")).join("");
}

async function p256pem(): Promise<string> {
  const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]) as CryptoKeyPair;
  const der = new Uint8Array(await crypto.subtle.exportKey("pkcs8", pair.privateKey) as ArrayBuffer);
  let binary = ""; der.forEach(byte => binary += String.fromCharCode(byte));
  return `-----BEGIN PRIVATE KEY-----${btoa(binary)}-----END PRIVATE KEY-----`;
}

// The texts as the owner gave them: a change here is a change of wording on every screen.
const SHEIKH = { key: "sheikh", heading: "Sheikh-ul-Mukarram", name: "Hazrat Abdul Qadeer Awan", suffix: "MZA" };
const GHAZI_FAIZ = { key: "ghazi-faiz", heading: "Zikr led by Khalifa-e-Majaz", name: "Ghazi Faiz" };
const HALEEM = { key: "haleem", heading: "Zikr led by Khalifa-e-Majaz", name: "Haleem" };

const GROUP = "our-sheikh";
const PHONE = "55555555-5555-4555-8555-555555555555";
const MEMBER = "c".repeat(32), MEMBER_TOKEN = "3".repeat(64);
const ADMIN = "d".repeat(32), ADMIN_TOKEN = "4".repeat(64);
const OWNER = "e".repeat(32);
const RELAY = "relay-secret";
const event = (n: number) => `11111111-2222-4333-8444-${String(n).padStart(12, "0")}`;

async function setup() {
  resetAPNSToken();
  const { db, raw } = sqliteD1();
  const pushes: string[] = [];
  vi.stubGlobal("fetch", async (input: RequestInfo | URL) => {
    const url = String(input instanceof Request ? input.url : input);
    if (url.includes("push.apple.com")) pushes.push(url);
    return new Response("", { status: 200 });
  });
  const now = new Date().toISOString(), later = new Date(Date.now() + 86_400_000).toISOString();
  raw.prepare("INSERT INTO member_groups(id,name,updated_at) VALUES(?,'Our Sheikh',?)").run(GROUP, now);
  for (const [id, name, email, token, role] of [[MEMBER, "Member", null, MEMBER_TOKEN, "member"], [ADMIN, "Admin", null, ADMIN_TOKEN, "admin"],
    [OWNER, "Owner", "owner@example.com", null, null]] as const) {
    raw.prepare("INSERT INTO members(id,apple_subject,display_name,email,created_at,last_seen_at) VALUES(?,?,?,?,?,?)")
      .run(id, `apple:${id}`, name, email, now, now);
    if (token) raw.prepare("INSERT INTO member_sessions(token_hash,member_id,created_at,expires_at,last_seen_at) VALUES(?,?,?,?,?)")
      .run(await sha256(token), id, now, later, now);
    if (role) raw.prepare("INSERT INTO member_group_members(group_id,member_id,added_at,added_by,role) VALUES(?,?,?,'test',?)").run(GROUP, id, now, role);
  }
  const env = {
    DB: db, APNS_TOPIC: "us.naqshbaniaowaisiah", PUBLIC_BASE_URL: "https://api.example.com", RELAY_TOKEN: RELAY,
    APNS_KEY_ID: "KEY", APNS_TEAM_ID: "TEAM", APNS_PRIVATE_KEY: await p256pem(), SUPER_ADMIN_EMAILS: "owner@example.com",
  } as unknown as Env;
  const post = (path: string, body: unknown, token: string | null) => worker.fetch(new Request(`https://api.example.com${path}`, {
    method: "POST", headers: { ...(token ? { authorization: `Bearer ${token}` } : {}), "content-type": "application/json", "cf-connecting-ip": "7.7.7.7" },
    body: JSON.stringify(body) }), env);
  const get = async (path: string, token?: string) => (await worker.fetch(new Request(`https://api.example.com${path}`,
    { headers: token ? { authorization: `Bearer ${token}` } : {} }), env)).json() as Promise<any>;
  // The member's phone, so a notice would be seen if one were sent.
  await worker.fetch(new Request("https://api.example.com/v1/devices", {
    method: "POST", headers: { "content-type": "application/json", "cf-connecting-ip": "6.6.6.6" },
    body: JSON.stringify({ installationID: PHONE, apnsToken: "e".repeat(64), locale: "en", timeZone: "UTC", topics: [],
      environment: "production", appVersion: "1.12", keepTopics: true }) }), env);
  await post("/v1/members/devices", { installationID: PHONE }, MEMBER_TOKEN);
  const live = (body: Record<string, unknown>) => post(`/v1/service/groups/${GROUP}/live`, body, RELAY);
  const leader = (body: unknown, token: string | null = RELAY) => post(`/v1/service/groups/${GROUP}/leader`, body, token);
  const cue = (stageID: string, n: number) => post(`/v1/service/groups/${GROUP}/zikr-cues`, { id: event(n), stageID }, RELAY);
  const row = () => raw.prepare("SELECT * FROM group_live WHERE group_id=?").get(GROUP) as any;
  // The three answers a screen reads the live Zikr from.
  const websites = async () => (await get(`/v1/public/live?ids=${GROUP}`)).halqahs[0].live;
  const stage = async (token = MEMBER_TOKEN) => (await get(`/v1/groups/${GROUP}/stage`, token)).live;
  const sheikhStage = () => get("/v1/public/sheikh-stage");
  return { raw, env, live, leader, cue, row, websites, stage, sheikhStage, post, pushes };
}

afterEach(() => vi.unstubAllGlobals());

describe("who leads the Zikr: the list", () => {
  it("holds the Sheikh and the two Khulafa-e-Majaz, in the owner's words", () => {
    expect(ZIKR_LEADERS).toEqual([SHEIKH, GHAZI_FAIZ, HALEEM]);
    expect(zikrLeader("haleem")).toEqual(HALEEM);
    // Anything that is not one of the keys names nobody.
    for (const other of ["Sheikh", " sheikh", "ghazi faiz", "", null, undefined, 1, true, ["sheikh"], { key: "sheikh" }]) {
      expect(zikrLeader(other)).toBeUndefined();
    }
  });
});

describe("the relay names who leads the Zikr", () => {
  it("only the relay may: no token, a wrong one or a member's own is refused", async () => {
    const { live, leader, row } = await setup();
    await live({ state: "live", title: "Daily Zikr" });
    for (const token of [null, "wrong", "relay-secreT", MEMBER_TOKEN, ADMIN_TOKEN]) {
      const refused = await leader({ leader: "sheikh" }, token);
      expect(refused.status).toBe(401);
      expect(await refused.json()).toEqual({ error: "Not authorized" });
    }
    expect(row().leader).toBeNull();
  });

  it("says so when no Zikr is live, and a meeting is never given a leader", async () => {
    const { env, raw, live, leader, row, post } = await setup();
    const nothing = { error: "No live Zikr in this Halqah." };
    // Never been live: no row at all.
    const never = await leader({ leader: "sheikh" });
    expect(never.status).toBe(409);
    expect(await never.json()).toEqual(nothing);
    expect(row()).toBeUndefined();
    // Live, then ended.
    await live({ state: "live", title: "Daily Zikr" });
    await endSession(env, GROUP, ADMIN);
    const ended = await leader({ leader: "sheikh" });
    expect(ended.status).toBe(409);
    expect(await ended.json()).toEqual(nothing);
    expect(row()).toMatchObject({ state: "offline", leader: null });
    // An admins' meeting.
    const now = new Date().toISOString();
    raw.prepare(`UPDATE group_live SET state='live',kind='meeting',title='Monthly meeting',started_at=?,started_by=?,session_id='session-meeting'
      WHERE group_id=?`).run(now, ADMIN, GROUP);
    const meeting = await leader({ leader: "sheikh" });
    expect(meeting.status).toBe(409);
    expect(await meeting.json()).toEqual(nothing);
    expect(row()).toMatchObject({ state: "live", kind: "meeting", leader: null });
    // A Halqah that does not exist has no live Zikr either.
    const elsewhere = await post("/v1/service/groups/no-such-halqah/leader", { leader: "sheikh" }, RELAY);
    expect(elsewhere.status).toBe(409);
    expect(await elsewhere.json()).toEqual(nothing);
  });

  it("an unknown leader is refused and the name on the stage stays", async () => {
    const { live, leader, row } = await setup();
    await live({ state: "live", title: "Daily Zikr" });
    expect((await leader({ leader: "haleem" })).status).toBe(200);
    // A body with no `leader` is not a request to take the name off: only null is.
    for (const body of [{ leader: "someone-else" }, { leader: "Sheikh" }, { leader: " sheikh" }, { leader: "" }, { leader: 1 }, { leader: true },
      { leader: ["sheikh"] }, { leader: SHEIKH }, {}, { name: "Haleem" }]) {
      const refused = await leader(body);
      expect(refused.status).toBe(400);
      expect(await refused.json()).toEqual({ error: "Unknown leader" });
    }
    // What is not an object at all is refused before it is read, as on the relay's other routes.
    for (const body of ["sheikh", ["sheikh"], null]) {
      const refused = await leader(body);
      expect(refused.status).toBe(400);
      expect(await refused.json()).toEqual({ error: "Invalid request" });
    }
    expect(row().leader).toBe("haleem");
  });

  it("names the leader, changes the name and takes it off again", async () => {
    const { live, leader, row } = await setup();
    await live({ state: "live", title: "Daily Zikr" });
    expect(row().leader).toBeNull();
    for (const [key, answer] of [["sheikh", SHEIKH], ["ghazi-faiz", GHAZI_FAIZ], ["haleem", HALEEM], ["haleem", HALEEM], ["sheikh", SHEIKH]] as const) {
      const named = await leader({ leader: key });
      expect(named.status).toBe(200);
      expect(await named.json()).toEqual({ leader: answer });
      expect(row().leader).toBe(key);
    }
    const cleared = await leader({ leader: null });
    expect(cleared.status).toBe(200);
    expect(await cleared.json()).toEqual({ leader: null });
    expect(row().leader).toBeNull();
    // Taking off a name that is not there is no error.
    expect((await leader({ leader: null })).status).toBe(200);
    expect(row()).toMatchObject({ state: "live", leader: null });
  });

  it("with a session id: the live session's is taken, another is stale and changes nothing", async () => {
    const { live, leader, row } = await setup();
    const started = await (await live({ state: "live", title: "Daily Zikr" })).json() as any;
    const stale = await leader({ leader: "sheikh", sessionID: "session-other" });
    expect(stale.status).toBe(409);
    expect(await stale.json()).toEqual({ error: "stale session" });
    expect(row().leader).toBeNull();
    const named = await leader({ leader: "sheikh", sessionID: started.sessionID });
    expect(named.status).toBe(200);
    expect(await named.json()).toEqual({ leader: SHEIKH });
    // Neither another name nor a removal meant for another session touches this one.
    expect((await leader({ leader: "haleem", sessionID: "session-other" })).status).toBe(409);
    expect((await leader({ leader: null, sessionID: "session-other" })).status).toBe(409);
    expect(row()).toMatchObject({ session_id: started.sessionID, leader: "sheikh" });
    // A null session id is no session id: the call binds to whatever is live.
    expect((await leader({ leader: "ghazi-faiz", sessionID: null })).status).toBe(200);
    expect(row().leader).toBe("ghazi-faiz");
  });

  it("whatever took the session's place between the read and the write is left alone", async () => {
    // The relay has read the live Zikr; before the name is written an admin's new
    // session takes its place, or a meeting does, or the Halqah is retired.
    for (const [change, after] of [
      ["UPDATE group_live SET session_id='session-newer',started_by=? WHERE group_id=?", { state: "live", session_id: "session-newer" }],
      ["UPDATE group_live SET kind='meeting',started_by=? WHERE group_id=?", { state: "live", kind: "meeting" }],
      ["UPDATE group_live SET state='offline',started_by=? WHERE group_id=?", { state: "offline" }],
    ] as const) {
      const { env, raw, live, row } = await setup();
      await live({ state: "live", title: "Daily Zikr" });
      const db = env.DB as any;
      let changed = false;
      (env as any).DB = { ...db, prepare(sql: string) {
        const statement = db.prepare(sql);
        if (!changed && sql.startsWith("SELECT title,video_id,started_at,is_test,session_id,leader FROM group_live")) {
          const first = statement.first.bind(statement);
          statement.first = async () => {
            const result = await first();
            changed = true;
            raw.prepare(change).run(ADMIN, GROUP);
            return result;
          };
        }
        return statement;
      } };
      const late = await relayLeader(env, GROUP, { leader: "haleem" });
      expect(changed).toBe(true);
      expect(late.status).toBe(409);
      expect(await late.json()).toEqual({ error: "stale session" });
      expect(row()).toMatchObject({ ...after, leader: null });
    }
  });

  it("a Test Zikr takes a leader like any other, for those who may see it", async () => {
    const { live, leader, row, websites, stage, sheikhStage, pushes } = await setup();
    const test = await live({ state: "live", title: "Rehearsal", test: true });
    expect(test.status).toBe(201);
    const named = await leader({ leader: "ghazi-faiz" });
    expect(named.status).toBe(200);
    expect(await named.json()).toEqual({ leader: GHAZI_FAIZ });
    expect(row()).toMatchObject({ is_test: 1, leader: "ghazi-faiz" });
    // Admins see the test and who leads it; a member sees no Zikr at all.
    expect(await stage(ADMIN_TOKEN)).toMatchObject({ isTest: true, leader: GHAZI_FAIZ });
    expect(await stage(MEMBER_TOKEN)).toBeNull();
    // The websites show a test Zikr marked as one, with its leader.
    expect(await websites()).toMatchObject({ isTest: true, leader: GHAZI_FAIZ });
    expect((await sheikhStage()).live).toMatchObject({ isTest: true, leader: GHAZI_FAIZ });
    expect(pushes).toEqual([]);
  });
});

describe("every screen reads who leads the Zikr", () => {
  it("the websites' live view, the members' stage and Our Sheikh's public stage carry it; while it is not known it is not there", async () => {
    const { live, leader, websites, stage, sheikhStage, post } = await setup();
    // Nothing live: no leader anywhere, and the list is already there for a website to draw from.
    expect(await websites()).toBeNull();
    expect(await stage()).toBeNull();
    const idle = await sheikhStage();
    expect(idle.live).toBeNull();
    expect(idle.leaders).toEqual([SHEIKH, GHAZI_FAIZ, HALEEM]);
    const started = await (await live({ state: "live", title: "Daily Zikr" })).json() as any;
    // Live, and the relay has not said who leads yet.
    for (const answer of [await websites(), await stage(), (await sheikhStage()).live]) {
      expect(answer).toMatchObject({ title: "Daily Zikr" });
      expect(answer).not.toHaveProperty("leader");
    }
    expect((await leader({ leader: "ghazi-faiz" })).status).toBe(200);
    expect(await websites()).toEqual({ kind: "zikr", title: "Daily Zikr", startedAt: expect.any(String), sessionID: started.sessionID,
      leader: GHAZI_FAIZ });
    expect(await stage()).toEqual({ title: "Daily Zikr", startedAt: expect.any(String), sessionID: started.sessionID, leader: GHAZI_FAIZ });
    const known = await sheikhStage();
    expect(known.live).toEqual({ title: "Daily Zikr", startedAt: expect.any(String), leader: GHAZI_FAIZ });
    expect(known.leaders).toEqual([SHEIKH, GHAZI_FAIZ, HALEEM]);
    // A visitor who joins from a website is told the same.
    const joined = await post(`/v1/public/halqahs/${GROUP}/join`, { name: "Ahmed", city: "Boston", countryCode: "US", guestSecret: "a".repeat(64) }, null);
    expect(joined.status).toBe(200);
    expect(((await joined.json()) as any).live).toMatchObject({ title: "Daily Zikr", leader: GHAZI_FAIZ });
    // The Sheikh's own name carries its small letters.
    await leader({ leader: "sheikh" });
    for (const answer of [await websites(), await stage(), (await sheikhStage()).live]) expect(answer.leader).toEqual(SHEIKH);
    // Taken off again: the field is gone, not empty.
    await leader({ leader: null });
    for (const answer of [await websites(), await stage(), (await sheikhStage()).live]) expect(answer).not.toHaveProperty("leader");
  });

  it("a key that is no longer in the list is shown as nobody, never as a guess", async () => {
    const { raw, live, websites, stage, sheikhStage } = await setup();
    await live({ state: "live", title: "Daily Zikr" });
    raw.prepare("UPDATE group_live SET leader='someone-else' WHERE group_id=?").run(GROUP);
    for (const answer of [await websites(), await stage(), (await sheikhStage()).live]) {
      expect(answer).toMatchObject({ title: "Daily Zikr" });
      expect(answer).not.toHaveProperty("leader");
    }
  });
});

describe("the leader belongs to the session it was read in", () => {
  it("is gone when the dua's end comes, and the next session starts with nobody named", async () => {
    const { env, live, leader, row, websites, stage, sheikhStage } = await setup();
    const first = await (await live({ state: "live", title: "Daily Zikr" })).json() as any;
    await leader({ leader: "haleem" });
    const dua = await (await live({ state: "dua" })).json() as any;
    expect(row()).toMatchObject({ state: "live", leader: "haleem", auto_end_at: dua.endsAt });
    await endAfterDua(env, new Date(Date.parse(dua.endsAt) + 1000));
    expect(row()).toMatchObject({ state: "offline", session_id: null, leader: null });
    expect(await websites()).toBeNull();
    expect((await sheikhStage()).live).toBeNull();
    // The next day's Zikr: a new session, and nobody is named until the relay says so.
    const second = await (await live({ state: "live", title: "Daily Zikr" })).json() as any;
    expect(second.sessionID).not.toBe(first.sessionID);
    expect(row()).toMatchObject({ state: "live", session_id: second.sessionID, leader: null });
    for (const answer of [await websites(), await stage(), (await sheikhStage()).live]) expect(answer).not.toHaveProperty("leader");
    // A name meant for yesterday's session is stale; today's is today's own.
    expect((await leader({ leader: "haleem", sessionID: first.sessionID })).status).toBe(409);
    expect((await leader({ leader: "sheikh", sessionID: second.sessionID })).status).toBe(200);
    expect((await websites()).leader).toEqual(SHEIKH);
  });

  it("is gone when an admin ends the Zikr, and when an admin starts another in its place", async () => {
    const { env, live, leader, row } = await setup();
    await live({ state: "live", title: "Daily Zikr" });
    await leader({ leader: "ghazi-faiz" });
    expect(await endSession(env, GROUP, ADMIN)).toBe(true);
    expect(row()).toMatchObject({ state: "offline", leader: null });
    await live({ state: "live", title: "Daily Zikr" });
    await leader({ leader: "ghazi-faiz" });
    const next = await beginSession(env, GROUP, ADMIN, { kind: "zikr", title: "Halqah Zikr", videoID: null, roomID: null, queue: [] });
    expect(row()).toMatchObject({ state: "live", session_id: next, title: "Halqah Zikr", leader: null });
  });

  it("does not pass from a Test Zikr to the real Zikr that replaces it", async () => {
    const { live, leader, row } = await setup();
    const test = await (await live({ state: "live", title: "Rehearsal", test: true })).json() as any;
    await leader({ leader: "haleem" });
    const real = await live({ state: "live", title: "Daily Zikr" });
    expect(real.status).toBe(201);
    const body = await real.json() as any;
    expect(body).toMatchObject({ started: true, replacedTest: true });
    expect(body.sessionID).not.toBe(test.sessionID);
    expect(row()).toMatchObject({ state: "live", is_test: 0, session_id: body.sessionID, leader: null });
  });

  it("a name left in a row that is not live never starts a session", async () => {
    const { raw, live, row, websites } = await setup();
    await live({ state: "live", title: "Daily Zikr" });
    // A row turned offline by hand, as an old row might be, with a name still in it.
    raw.prepare("UPDATE group_live SET state='offline',leader='haleem' WHERE group_id=?").run(GROUP);
    expect(await websites()).toBeNull();
    const started = await live({ state: "live", title: "Daily Zikr" });
    expect(started.status).toBe(201);
    expect(row()).toMatchObject({ state: "live", leader: null });
  });

  it("is gone when the Halqah is retired", async () => {
    const { env, live, leader, row } = await setup();
    await live({ state: "live", title: "Daily Zikr" });
    await leader({ leader: "sheikh" });
    expect((await retireHalqah(env, OWNER, GROUP)).status).toBe(204);
    expect(row()).toMatchObject({ state: "offline", leader: null });
  });
});

describe("naming the leader changes nothing else about the session", () => {
  it("the dua's end stands, the stage keeps its cards and nobody is notified", async () => {
    const { env, raw, live, leader, cue, row } = await setup();
    const started = await (await live({ state: "live", title: "Daily Zikr" })).json() as any;
    expect((await cue("latifa-1", 1)).status).toBe(201);
    expect((await cue("shajra", 2)).status).toBe(201);
    const dua = await (await live({ state: "dua" })).json() as any;
    const cues = () => raw.prepare("SELECT event_id,stage_id,hidden_at,notification_state FROM group_zikr_cues WHERE group_id=? ORDER BY sequence").all(GROUP);
    const before = { row: row(), cues: cues() };
    expect(before.row).toMatchObject({ session_id: started.sessionID, auto_end_at: dua.endsAt, leader: null });
    expect(before.cues.map((entry: any) => entry.stage_id)).toEqual(["latifa-1", "shajra", "dua"]);
    for (const key of ["sheikh", "haleem", null]) {
      expect((await leader({ leader: key })).status).toBe(200);
      // Only the name moved: the end, the times and the stage are as they were.
      expect(row()).toEqual({ ...before.row, leader: key });
      expect(cues()).toEqual(before.cues);
    }
    // The end the dua set still comes, for the same session.
    await endAfterDua(env, new Date(Date.parse(dua.endsAt) - 1000));
    expect(row()).toMatchObject({ state: "live", session_id: started.sessionID });
    await endAfterDua(env, new Date(Date.parse(dua.endsAt) + 1000));
    expect(row()).toMatchObject({ state: "offline", session_id: null, leader: null });
    expect(raw.prepare("SELECT session_id,ended_by FROM group_live_history WHERE group_id=?").all(GROUP))
      .toEqual([{ session_id: started.sessionID, ended_by: RELAY_AUTHOR }]);
  });

  it("no notice goes out for a name, a change of name or its removal", async () => {
    const { live, leader, cue, pushes } = await setup();
    await live({ state: "live", title: "Daily Zikr" });
    await cue("shajra", 1);
    // The start and the Shajra were announced, so a notice would be seen here.
    const sent = pushes.length;
    expect(sent).toBeGreaterThan(0);
    for (const key of ["sheikh", "ghazi-faiz", "haleem", null]) expect((await leader({ leader: key })).status).toBe(200);
    expect(pushes.length).toBe(sent);
  });
});
