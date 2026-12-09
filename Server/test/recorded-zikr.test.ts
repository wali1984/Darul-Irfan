// The daily online Zikr's recordings are for the app's admins only (owner 2026-12-08: "for Zikr recordings this is
// only accessible to admins. general public shouldnt have access to recorded zikr Youtube"). The public feed, which
// every app reads (those already in people's hands too), leaves them out; the people offered the full app read them
// from GET /v1/members/recorded-zikr. A Halqah admin's own list of past zikr to play is not changed.
import { afterEach, describe, expect, it, vi } from "vitest";
import worker from "../src/index";
import type { Env } from "../src/contracts";
import { feed } from "../src/repository";
import { sqliteD1 } from "./sqlite-d1";

async function sha256(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return [...new Uint8Array(digest)].map(byte => byte.toString(16).padStart(2, "0")).join("");
}

const OWNER = "5".repeat(32), MEMBER = "b".repeat(32), CHOSEN = "c".repeat(32);
const TOKENS: Record<string, string> = { [OWNER]: "1".repeat(64), [MEMBER]: "3".repeat(64), [CHOSEN]: "4".repeat(64) };
const RECORDING = "Online Zikr with Sheikhul Mukarram Hazrat Ameer Abdul Qadeer Awan MZA";

async function setup() {
  const { db, raw } = sqliteD1();
  vi.stubGlobal("fetch", async () => new Response("", { status: 200 }));
  const now = new Date().toISOString(), later = new Date(Date.now() + 86_400_000).toISOString();
  const people: [string, string, string | null][] = [[OWNER, "Owner", "boss@example.com"], [MEMBER, "Hafiz Ahmad", "ahmad@example.com"], [CHOSEN, "Chosen", "chosen@example.com"]];
  for (const [id, name, email] of people) {
    raw.prepare("INSERT INTO members(id,apple_subject,display_name,email,created_at,last_seen_at) VALUES(?,?,?,?,?,?)").run(id, `apple:${id}`, name, email, now, now);
    raw.prepare("INSERT INTO member_sessions(token_hash,member_id,created_at,expires_at,last_seen_at) VALUES(?,?,?,?,?)").run(await sha256(TOKENS[id]!), id, now, later, now);
  }
  raw.prepare("INSERT INTO full_app_access(id,member_id,email,name,granted_by,granted_at) VALUES(?,?,?,?,?,?)")
    .run("fa-0000000000000001", CHOSEN, "chosen@example.com", "Chosen", `member:${OWNER}`, now);
  const add = (id: string, title: string, published: string, videoID: string | null, source = "youtube") =>
    raw.prepare(`INSERT INTO feed_items(id,source,kind,title,source_url,published_at,is_featured,is_hidden,publication_status,video_id,updated_at)
      VALUES(?,?,?,?,?,?,0,0,'published',?,?)`).run(id, source, videoID ? "video" : "post", title, `https://example.com/${id}`, published, videoID, now);
  // Newest first: a recording, a bayan about Zikr, another recording, an older bayan, a post that only names the Zikr.
  add("yt:rec-3", RECORDING, "2026-12-08T22:00:00Z", "rec3");
  add("yt:bayan-zikr", "Zikrullah Ki Fazeelat | Surah Al Imran Ayat 135 Tafseer", "2026-12-08T12:00:00Z", "bay1");
  add("yt:rec-2", "ONLINE ZIKR with Sheikhul Mukarram", "2026-12-07T22:00:00Z", "rec2");
  add("yt:bayan-old", "Islah e Qalb | Surah Al Imran Ayat 154 Tafseer", "2026-12-06T12:00:00Z", "bay2");
  add("website:online-zikr-times", "Online Zikr times for December", "2026-12-05T12:00:00Z", null, "website");
  add("yt:rec-1", RECORDING, "2026-12-04T22:00:00Z", "rec1");
  const env = { DB: db, SUPER_ADMIN_EMAILS: "boss@example.com", PUBLIC_BASE_URL: "https://api.example.com" } as unknown as Env;
  const call = async (who: string | null, path: string) => {
    const response = await worker.fetch(new Request(`https://api.example.com${path}`, {
      headers: { ...(who ? { authorization: `Bearer ${TOKENS[who]}` } : {}), "cf-connecting-ip": "7.7.7.7" },
    }), env);
    return { status: response.status, body: await response.json().catch(() => null) as Record<string, any> };
  };
  return { env, raw, call };
}

afterEach(() => vi.unstubAllGlobals());

describe("recorded Zikr leaves the public feed", () => {
  it("sends every other item, the bayans about Zikr and a post that only names it included", async () => {
    const { call } = await setup();
    const page = await call(null, "/v1/feed?limit=50");
    expect(page.status).toBe(200);
    expect(page.body.items.map((item: any) => item.id)).toEqual(["yt:bayan-zikr", "yt:bayan-old", "website:online-zikr-times"]);
  });

  it("pages on past the recordings without losing an item", async () => {
    const { env } = await setup();
    const seen: string[] = [];
    let cursor: string | undefined;
    for (let page = 0; page < 5; page += 1) {
      const answer = await feed(env, 1, cursor);
      seen.push(...answer.items.map(item => item.id));
      cursor = answer.nextCursor;
      if (!cursor) break;
    }
    expect(seen).toEqual(["yt:bayan-zikr", "yt:bayan-old", "website:online-zikr-times"]);
  });
});

describe("GET /v1/members/recorded-zikr", () => {
  it("lists the recordings, newest first, to the app's admins and the people chosen for the full app", async () => {
    const { call } = await setup();
    for (const who of [OWNER, CHOSEN]) {
      const answer = await call(who, "/v1/members/recorded-zikr");
      expect(answer.status).toBe(200);
      expect(answer.body.items.map((item: any) => item.id)).toEqual(["yt:rec-3", "yt:rec-2", "yt:rec-1"]);
      expect(answer.body.items[0]).toMatchObject({ source: "youtube", title: RECORDING, videoID: "rec3", publishedAt: "2026-12-08T22:00:00Z" });
    }
  });

  it("is refused to everyone else", async () => {
    const { call } = await setup();
    expect((await call(MEMBER, "/v1/members/recorded-zikr")).status).toBe(403);
    expect((await call(null, "/v1/members/recorded-zikr")).status).toBe(401);
  });

  it("leaves out a recording someone hid", async () => {
    const { call, raw } = await setup();
    raw.prepare("UPDATE feed_items SET is_hidden=1 WHERE id='yt:rec-2'").run();
    expect((await call(OWNER, "/v1/members/recorded-zikr")).body.items.map((item: any) => item.id)).toEqual(["yt:rec-3", "yt:rec-1"]);
  });
});
