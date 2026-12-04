// The Markaz console's text review (owner 2026-12-04): reviewers propose
// corrections, the Markaz's approvers decide them, the app's admins (or, when
// they allow it, the Markaz) publish them, and the apps are sent what is
// published. The texts' baseline lives in storage; a stand-in holds it here.
import { afterEach, describe, expect, it, vi } from "vitest";
import worker from "../src/index";
import type { Env } from "../src/contracts";
import { arabicTouched, forgetBaseline, revisionFloor } from "../src/content";
import { sqliteD1 } from "./sqlite-d1";

async function sha256(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return [...new Uint8Array(digest)].map(byte => byte.toString(16).padStart(2, "0")).join("");
}

const SUPER = "5".repeat(32), APPROVER = "a".repeat(32), REVIEWER = "b".repeat(32), SECOND = "c".repeat(32), OUTSIDER = "d".repeat(32);
const TOKENS: Record<string, string> = { [SUPER]: "1".repeat(64), [APPROVER]: "2".repeat(64), [REVIEWER]: "3".repeat(64), [SECOND]: "4".repeat(64), [OUTSIDER]: "6".repeat(64) };

const PAGE_ONE = "سرخی\n\nپہلا پیراگراف ہے۔\n\nقُلْ هُوَ اللّٰهُ اَحَدٌ";
const BOOK = "book:test-book", TARAJUM = "translation:akram-ut-tarajum-ur";

function storage(corrections = 0) {
  const files = new Map<string, string>();
  const put = (key: string, value: unknown) => files.set(key, JSON.stringify(value));
  put("content/base/current.json", { version: 61 });
  put("content/base/61/index.json", { corrections, works: [
    { id: BOOK, kind: "book", group: "Books", title: "Test Book", language: "ur", units: 2,
      chunks: [{ id: "1", label: "Pages 1-25", units: 2 }], fields: [{ name: "text", label: "Text", script: "urdu" }] },
    { id: TARAJUM, kind: "translation", group: "Qur'an", title: "Akram-ut-Tarajum", language: "ur", units: 2,
      chunks: [{ id: "1", label: "Al-Fatihah", units: 2 }], fields: [{ name: "text", label: "Translation", script: "urdu" }] },
  ] });
  put("content/base/61/book/test-book/1.json", { units: [
    { key: "1", label: "Page 1", fields: { text: PAGE_ONE }, layout: "hpa" },
    { key: "2", label: "Page 2", fields: { text: "دوسرا صفحہ" }, layout: "p" },
  ] });
  put("content/base/61/translation/akram-ut-tarajum-ur/1.json", { units: [
    { key: "1:1", label: "1:1", fields: { text: "اللہ کے نام سے شروع" } },
    { key: "1:2", label: "1:2", fields: { text: "سب تعریفیں اللہ کے لیے ہیں" } },
  ] });
  return { files, bucket: { get: async (key: string) => files.has(key) ? { body: files.get(key) } : null } };
}

async function setup(corrections = 0) {
  forgetBaseline();
  const { db, raw } = sqliteD1();
  vi.stubGlobal("fetch", async () => new Response("", { status: 200 }));
  const now = new Date().toISOString(), later = new Date(Date.now() + 86_400_000).toISOString();
  const people: [string, string, string | null][] = [[SUPER, "Owner", "boss@example.com"], [APPROVER, "Markaz Sahib", "markaz@example.com"],
    [REVIEWER, "Reader One", "one@example.com"], [SECOND, "Reader Two", null], [OUTSIDER, "Nobody", null]];
  for (const [id, name, email] of people) {
    raw.prepare("INSERT INTO members(id,apple_subject,display_name,email,created_at,last_seen_at) VALUES(?,?,?,?,?,?)").run(id, `apple:${id}`, name, email, now, now);
    raw.prepare("INSERT INTO member_sessions(token_hash,member_id,created_at,expires_at,last_seen_at) VALUES(?,?,?,?,?)").run(await sha256(TOKENS[id]!), id, now, later, now);
  }
  const store = storage(corrections);
  const env = { DB: db, MEDIA: store.bucket, SUPER_ADMIN_EMAILS: "boss@example.com", PUBLIC_BASE_URL: "https://api.example.com" } as unknown as Env;
  const call = async (who: string | null, method: string, path: string, body?: unknown) => {
    const response = await worker.fetch(new Request(`https://api.example.com${path}`, {
      method, headers: { ...(who ? { authorization: `Bearer ${TOKENS[who]}` } : {}), "cf-connecting-ip": "7.7.7.7", ...(body ? { "content-type": "application/json" } : {}) },
      body: body ? JSON.stringify(body) : undefined,
    }), env);
    return { status: response.status, body: await response.json().catch(() => null) as Record<string, any> };
  };
  const give = (who: string, role: string, scope: unknown = {}) => call(SUPER, "POST", "/v1/console/people", { memberID: who, role, scope });
  const propose = async (who: string, work: string, key: string, text: string, current: string, extra: Record<string, unknown> = {}) =>
    call(who, "POST", "/v1/console/edits", { work, chunk: "1", key, field: "text", text, baseHash: await sha256(current), ...extra });
  return { raw, env, call, give, propose, store };
}

afterEach(() => vi.unstubAllGlobals());

describe("Console access", () => {
  it("needs a sign-in, and shows nothing to a member without a role", async () => {
    const { call } = await setup();
    expect((await call(null, "GET", "/v1/console/access")).status).toBe(401);
    const none = await call(OUTSIDER, "GET", "/v1/console/access");
    expect(none.body).toMatchObject({ role: null, can: { review: false, approve: false, publish: false } });
    for (const path of ["works", `chunk?work=${BOOK}&chunk=1`, "edits", "people", "revisions"]) {
      expect((await call(OUTSIDER, "GET", `/v1/console/${path}`)).status).toBe(403);
    }
  });

  it("gives the app's admins everything, and each role its own part", async () => {
    const { call, give } = await setup();
    expect((await call(SUPER, "GET", "/v1/console/access")).body).toMatchObject({ role: "appadmin",
      can: { review: true, approve: true, approveArabic: true, publish: true, managePeople: true, settings: true }, baseline: { version: 61 } });
    await give(REVIEWER, "reviewer"); await give(APPROVER, "approver");
    expect((await call(REVIEWER, "GET", "/v1/console/access")).body).toMatchObject({ role: "reviewer", can: { review: true, approve: false, publish: false, managePeople: false } });
    // Until the app's admins allow it, the Markaz approves and the admins publish; Arabic is the admins' to decide.
    expect((await call(APPROVER, "GET", "/v1/console/access")).body).toMatchObject({ role: "approver", can: { approve: true, approveArabic: false, publish: false } });
    expect((await call(REVIEWER, "GET", "/v1/console/people")).status).toBe(403);
    expect((await call(REVIEWER, "PUT", "/v1/console/settings", { markazPublishes: true })).status).toBe(403);
  });

  it("keeps a role given to an address for that person's first sign-in", async () => {
    const { call, raw } = await setup();
    raw.prepare("UPDATE members SET email='late@example.com' WHERE id=?").run(SECOND);
    raw.prepare("INSERT INTO content_roles(id,email,role,scope_json,granted_by,granted_at) VALUES('cr-0000000000000001','late@example.com','reviewer','{}','test','2026-12-01')").run();
    expect((await call(SECOND, "GET", "/v1/console/access")).body).toMatchObject({ role: "reviewer" });
    expect(raw.prepare("SELECT member_id FROM content_roles WHERE email='late@example.com'").get()).toMatchObject({ member_id: SECOND });
    // An address that has already signed in gets the role on the account at once.
    const granted = await call(SUPER, "POST", "/v1/console/people", { email: "One@Example.com", role: "approver" });
    expect(granted.body.people.find((person: any) => person.memberID === REVIEWER)).toMatchObject({ role: "approver", signedIn: true });
  });

  it("lets a manager give roles, but only the app's admins make a manager", async () => {
    const { call, give } = await setup();
    await give(APPROVER, "manager");
    expect((await call(APPROVER, "POST", "/v1/console/people", { email: "new@example.com", role: "reviewer", name: "New Reader" })).status).toBe(200);
    expect((await call(APPROVER, "POST", "/v1/console/people", { memberID: REVIEWER, role: "manager" })).status).toBe(403);
    const list = (await call(SUPER, "GET", "/v1/console/people")).body;
    expect(list.people.map((person: any) => person.role).sort()).toEqual(["manager", "reviewer"]);
    const waiting = list.people.find((person: any) => person.email === "new@example.com");
    expect(waiting).toMatchObject({ signedIn: false, name: "New Reader" });
    expect((await call(APPROVER, "DELETE", `/v1/console/people/${waiting.id}`)).status).toBe(200);
  });

  it("limits a role to the kinds of text it was given", async () => {
    const { call, give, propose } = await setup();
    await give(REVIEWER, "reviewer", { kinds: ["translation"] });
    const seen = (await call(REVIEWER, "GET", "/v1/console/works")).body.works.map((work: any) => work.id);
    expect(seen).toEqual([TARAJUM]);
    expect((await call(REVIEWER, "GET", `/v1/console/chunk?work=${BOOK}&chunk=1`)).status).toBe(404);
    expect((await propose(REVIEWER, BOOK, "2", "دوسرا صفحہ ہے", "دوسرا صفحہ")).status).toBe(404);
    expect((await call(REVIEWER, "GET", `/v1/console/chunk?work=${TARAJUM}&chunk=1`)).body.units).toHaveLength(2);
  });
});

describe("A correction", () => {
  it("goes from a reviewer to the Markaz to the app's admins to the apps", async () => {
    const { call, give, propose } = await setup();
    await give(REVIEWER, "reviewer"); await give(SECOND, "reviewer"); await give(APPROVER, "approver");
    const made = await propose(REVIEWER, TARAJUM, "1:1", "شروع اللہ کے نام سے", "اللہ کے نام سے شروع", { note: "printed order" });
    expect(made.status).toBe(201);
    expect(made.body.edit).toMatchObject({ status: "submitted", arabicChanged: false, baseText: "اللہ کے نام سے شروع", author: { name: "Reader One" } });
    // Nobody else's correction lands on top of one that is waiting.
    expect((await propose(SECOND, TARAJUM, "1:1", "اللہ کے نام کے ساتھ", "اللہ کے نام سے شروع")).status).toBe(409);
    expect((await call(APPROVER, "GET", "/v1/console/access")).body.counts).toMatchObject({ submitted: 1 });
    const queue = (await call(APPROVER, "GET", "/v1/console/edits?status=submitted")).body.edits;
    expect(queue).toHaveLength(1);
    expect(queue[0]).toMatchObject({ workTitle: "Akram-ut-Tarajum", key: "1:1", note: "printed order" });
    // A reviewer does not decide.
    expect((await call(SECOND, "POST", `/v1/console/edits/${queue[0].id}`, { action: "approve" })).status).toBe(403);
    expect((await call(APPROVER, "POST", `/v1/console/edits/${queue[0].id}`, { action: "approve" })).body.edit).toMatchObject({ status: "approved", reviewer: { name: "Markaz Sahib" } });
    // Nothing reaches the apps before it is published, and the Markaz does not publish until allowed to.
    expect((await call(null, "GET", "/v1/content/updates?since=0")).body).toEqual({ revision: 0, updates: [] });
    expect((await call(APPROVER, "POST", "/v1/console/publish", {})).status).toBe(403);
    const floor = revisionFloor(new Date());
    const out = (await call(SUPER, "POST", "/v1/console/publish", {})).body;
    expect(out).toMatchObject({ published: 1 });
    // Revisions are numbered by the clock, so a number is never given twice.
    const rev: number = out.revision;
    expect(rev).toBeGreaterThan(floor);
    expect(rev).toBeLessThanOrEqual(floor + 2);
    const feed = await call(null, "GET", "/v1/content/updates?since=0");
    expect(feed.body).toEqual({ revision: rev, updates: [{ work: TARAJUM, key: "1:1", field: "text", text: "شروع اللہ کے نام سے", rev }] });
    expect((await call(null, "GET", `/v1/content/updates?since=${rev}`)).body).toEqual({ revision: rev, updates: [] });
    // The console now shows the published text over the baseline, and the unit as signed off.
    const state = (await call(REVIEWER, "GET", `/v1/console/state?work=${TARAJUM}&chunk=1`)).body;
    expect(state.published).toEqual([{ key: "1:1", field: "text", text: "شروع اللہ کے نام سے", layout: null, rev }]);
    expect(state.edits).toEqual([]);
    expect(state.checks).toEqual([expect.objectContaining({ key: "1:1", approvedBy: "Markaz Sahib" })]);
    expect((await call(SUPER, "GET", "/v1/console/revisions")).body.revisions).toEqual([expect.objectContaining({ revision: rev, changes: 1, publishedBy: "Owner" })]);
    expect((await call(SUPER, "POST", "/v1/console/publish", {})).status).toBe(400);
  });

  it("is refused when the text moved on, and builds on what is published", async () => {
    const { call, give, propose } = await setup();
    await give(REVIEWER, "reviewer");
    await propose(SUPER, TARAJUM, "1:2", "تمام تعریفیں اللہ کے لیے ہیں", "سب تعریفیں اللہ کے لیے ہیں");
    await call(SUPER, "POST", "/v1/console/publish", {});
    // A reviewer still looking at the old text is told, and given the text as it is now.
    const stale = await propose(REVIEWER, TARAJUM, "1:2", "سب خوبیاں اللہ کے لیے ہیں", "سب تعریفیں اللہ کے لیے ہیں");
    expect(stale.status).toBe(409);
    expect(stale.body.current.text).toBe("تمام تعریفیں اللہ کے لیے ہیں");
    const fresh = await propose(REVIEWER, TARAJUM, "1:2", "تمام خوبیاں اللہ کے لیے ہیں", "تمام تعریفیں اللہ کے لیے ہیں");
    expect(fresh.body.edit).toMatchObject({ status: "submitted", baseText: "تمام تعریفیں اللہ کے لیے ہیں" });
    expect((await propose(REVIEWER, TARAJUM, "1:1", "اللہ کے نام سے شروع", "اللہ کے نام سے شروع")).status).toBe(400);
  });

  it("can be changed or taken back by its author, returned or refused by the Markaz", async () => {
    const { call, give, propose } = await setup();
    await give(REVIEWER, "reviewer"); await give(APPROVER, "approver");
    const first = (await propose(REVIEWER, BOOK, "2", "دوسرا صفحہ ہے", "دوسرا صفحہ")).body.edit;
    // The author's second thought replaces the first; it is still one correction.
    const again = (await propose(REVIEWER, BOOK, "2", "دوسرا صفحہ ہے۔", "دوسرا صفحہ")).body.edit;
    expect(again).toMatchObject({ id: first.id, text: "دوسرا صفحہ ہے۔", status: "submitted" });
    expect((await call(APPROVER, "POST", `/v1/console/edits/${first.id}`, { action: "return" })).status).toBe(400);
    expect((await call(APPROVER, "POST", `/v1/console/edits/${first.id}`, { action: "return", note: "check the print" })).body.edit)
      .toMatchObject({ status: "returned", reviewNote: "check the print" });
    expect((await call(REVIEWER, "GET", "/v1/console/access")).body.counts).toMatchObject({ returned: 1 });
    expect((await call(APPROVER, "POST", `/v1/console/edits/${first.id}`, { action: "withdraw" })).status).toBe(403);
    expect((await call(REVIEWER, "POST", `/v1/console/edits/${first.id}`, { action: "withdraw" })).status).toBe(200);
    expect((await call(REVIEWER, "POST", `/v1/console/edits/${first.id}`, { action: "withdraw" })).status).toBe(409);
    const second = (await propose(REVIEWER, BOOK, "2", "دوسرا صفحہ تھا", "دوسرا صفحہ")).body.edit;
    expect(second.id).not.toBe(first.id);
    expect((await call(APPROVER, "POST", `/v1/console/edits/${second.id}`, { action: "reject", note: "the print reads as the app" })).body.edit.status).toBe("rejected");
    expect((await call(REVIEWER, "GET", `/v1/console/history?work=${BOOK}&key=2`)).body.edits.map((edit: any) => edit.status)).toEqual(["rejected", "withdrawn"]);
    expect((await call(SUPER, "POST", "/v1/console/publish", {})).status).toBe(400);
  });

  it("made by an approver is approved as it is saved, and can be mended while approving", async () => {
    const { call, give, propose } = await setup();
    await give(REVIEWER, "reviewer"); await give(APPROVER, "approver");
    expect((await propose(APPROVER, BOOK, "2", "دوسرا صفحہ ہے", "دوسرا صفحہ")).body.edit).toMatchObject({ status: "approved" });
    const edit = (await propose(REVIEWER, TARAJUM, "1:1", "شروع اللہ کے نام سے", "اللہ کے نام سے شروع")).body.edit;
    const mended = await call(APPROVER, "POST", `/v1/console/edits/${edit.id}`, { action: "approve", text: "شروع اللہ کے نام سے۔" });
    expect(mended.body.edit).toMatchObject({ status: "approved", text: "شروع اللہ کے نام سے۔", author: { name: "Reader One" } });
    // An approval can be taken back until it is published.
    expect((await call(APPROVER, "POST", `/v1/console/edits/${edit.id}`, { action: "reopen" })).body.edit.status).toBe("submitted");
    expect((await call(SUPER, "POST", "/v1/console/publish", {})).body).toMatchObject({ published: 1 });
  });

  it("is published by the Markaz once the app's admins allow it", async () => {
    const { call, give, propose } = await setup();
    await give(APPROVER, "approver");
    await propose(APPROVER, BOOK, "2", "دوسرا صفحہ ہے", "دوسرا صفحہ");
    expect((await call(APPROVER, "POST", "/v1/console/publish", {})).status).toBe(403);
    expect((await call(SUPER, "PUT", "/v1/console/settings", { markazPublishes: true })).body.settings).toMatchObject({ markazPublishes: true, arabicNeedsAppAdmin: true });
    expect((await call(APPROVER, "POST", "/v1/console/publish", { note: "first" })).body).toMatchObject({ published: 1 });
  });
});

describe("Pages and Arabic", () => {
  it("keeps a page's layout, and refuses parts that no longer match it", async () => {
    const { call, give, propose } = await setup();
    await give(REVIEWER, "reviewer");
    const split = PAGE_ONE.replace("پہلا پیراگراف ہے۔", "پہلا پیراگراف\n\nہے۔");
    expect((await propose(REVIEWER, BOOK, "1", split, PAGE_ONE)).status).toBe(400);
    expect((await propose(REVIEWER, BOOK, "1", split, PAGE_ONE, { layout: "hpx" })).status).toBe(400);
    const made = await propose(REVIEWER, BOOK, "1", split, PAGE_ONE, { layout: "hppa" });
    expect(made.body.edit).toMatchObject({ status: "submitted", layout: "hppa", baseLayout: "hpa", arabicChanged: false });
    await call(SUPER, "POST", `/v1/console/edits/${made.body.edit.id}`, { action: "approve" });
    const { revision } = (await call(SUPER, "POST", "/v1/console/publish", {})).body;
    expect((await call(null, "GET", "/v1/content/updates?since=0")).body.updates).toEqual([{ work: BOOK, key: "1", field: "text", text: split, layout: "hppa", rev: revision }]);
  });

  it("sends a change to Arabic on to the app's admins", async () => {
    const { call, give, propose } = await setup();
    await give(REVIEWER, "reviewer"); await give(APPROVER, "approver");
    const changed = PAGE_ONE.replace("اَحَدٌ", "اَحَدٌۚ");
    const made = (await propose(REVIEWER, BOOK, "1", changed, PAGE_ONE)).body.edit;
    expect(made).toMatchObject({ status: "submitted", arabicChanged: true });
    expect((await call(APPROVER, "POST", `/v1/console/edits/${made.id}`, { action: "approve" })).body.edit.status).toBe("awaiting-admin");
    expect((await call(APPROVER, "POST", `/v1/console/edits/${made.id}`, { action: "approve" })).status).toBe(403);
    expect((await call(SUPER, "GET", "/v1/console/access")).body.counts).toMatchObject({ awaitingAdmin: 1 });
    expect((await call(SUPER, "POST", "/v1/console/publish", {})).status).toBe(400);
    expect((await call(SUPER, "POST", `/v1/console/edits/${made.id}`, { action: "approve" })).body.edit.status).toBe("approved");
    // With the switch off, the Markaz decides Arabic too.
    await call(SUPER, "PUT", "/v1/console/settings", { arabicNeedsAppAdmin: false });
    const other = (await propose(APPROVER, TARAJUM, "1:2", "سب تعریفیں اللّٰہِ کے لیے ہیں", "سب تعریفیں اللہ کے لیے ہیں")).body.edit;
    expect(other).toMatchObject({ status: "approved", arabicChanged: true });
  });

  it("knows Arabic by its quotation parts, its vowels and its own letters", () => {
    expect(arabicTouched("متن\n\nالحمد للہ", "pa", "متن ہے\n\nالحمد للہ", "pa")).toBe(false);
    expect(arabicTouched("متن\n\nالحمد للہ", "pa", "متن\n\nالحمد لله", "pa")).toBe(true);
    expect(arabicTouched("فرمایا بِسْمِ اللہ پڑھو", null, "فرمایا بِسْمِ اللہ پڑھا کرو", null)).toBe(false);
    expect(arabicTouched("فرمایا بِسْمِ اللہ پڑھو", null, "فرمایا بِسِمْ اللہ پڑھو", null)).toBe(true);
    expect(arabicTouched("صلوٰۃ قائم کرو", null, "صلاة قائم کرو", null)).toBe(true);
  });
});

describe("Reading through", () => {
  it("counts what was read and what the Markaz signed off", async () => {
    const { call, give } = await setup();
    await give(REVIEWER, "reviewer"); await give(APPROVER, "approver");
    expect((await call(REVIEWER, "POST", "/v1/console/checks", { work: BOOK, chunk: "1", keys: ["1", "2", "99"], mark: "checked" })).body).toMatchObject({ marked: 2 });
    expect((await call(REVIEWER, "POST", "/v1/console/checks", { work: BOOK, chunk: "1", keys: ["1"], mark: "approved" })).status).toBe(403);
    expect((await call(APPROVER, "POST", "/v1/console/checks", { work: BOOK, chunk: "1", keys: ["1"], mark: "approved" })).status).toBe(200);
    const works = (await call(REVIEWER, "GET", "/v1/console/works")).body.works;
    expect(works.find((work: any) => work.id === BOOK)).toMatchObject({ units: 2, checked: 2, approved: 1, open: 0 });
    expect((await call(REVIEWER, "GET", `/v1/console/progress?work=${BOOK}`)).body.chunks).toEqual([{ id: "1", checked: 2, approved: 1, open: 0 }]);
    const state = (await call(REVIEWER, "GET", `/v1/console/state?work=${BOOK}&chunk=1`)).body;
    expect(state.checks.find((item: any) => item.key === "1")).toMatchObject({ checkedBy: "Reader One", approvedBy: "Markaz Sahib" });
    expect((await call(APPROVER, "POST", "/v1/console/checks", { work: BOOK, chunk: "1", keys: ["2"], mark: "clear" })).status).toBe(200);
    expect((await call(REVIEWER, "GET", `/v1/console/progress?work=${BOOK}`)).body.chunks[0]).toMatchObject({ checked: 1 });
  });
});

describe("The apps' updates", () => {
  it("come in pages, each revision whole, and only after the baseline's own", async () => {
    const { call, raw } = await setup(2);
    raw.prepare("INSERT INTO content_revisions(rev,published_by,published_at,changes) VALUES(3,'x','2026-12-01',400)").run();
    const insert = raw.prepare("INSERT INTO content_published(work_id,chunk_id,unit_key,field,text,rev,published_at) VALUES(?,?,?,?,?,?,?)");
    for (let page = 1; page <= 400; page += 1) insert.run(BOOK, "1", String(page).padStart(3, "0"), "text", `page ${page}`, page <= 100 ? 2 : 3, "2026-12-01");
    const seen: string[] = []; let next: string | undefined; let rounds = 0;
    do {
      const answer: Record<string, any> = (await call(null, "GET", `/v1/content/updates?since=2${next ? `&after=${next}` : ""}`)).body;
      expect(answer.revision).toBe(3);
      seen.push(...answer.updates.map((update: any) => update.key));
      next = answer.next; rounds += 1;
    } while (next && rounds < 10);
    expect(rounds).toBe(2);
    expect(seen).toHaveLength(300);
    expect(new Set(seen).size).toBe(300);
    expect((await call(null, "GET", "/v1/content/updates?since=-1")).status).toBe(400);
    expect((await call(null, "GET", "/v1/content/updates?since=0&after=nonsense")).status).toBe(400);
    // A revision still being written is not sent, nor counted, until all of it is there.
    raw.prepare("INSERT INTO content_revisions(rev,published_by,published_at,changes) VALUES(4,'x','2026-12-02',-1)").run();
    insert.run(BOOK, "1", "999", "text", "half written", 4, "2026-12-02");
    expect((await call(null, "GET", "/v1/content/updates?since=3")).body).toEqual({ revision: 3, updates: [] });
    expect((await call(SUPER, "GET", "/v1/console/access")).body.revision).toBe(3);
    expect((await call(SUPER, "GET", "/v1/console/revisions")).body.revisions.map((item: any) => item.revision)).toEqual([3]);
    raw.prepare("UPDATE content_revisions SET changes=1 WHERE rev=4").run();
    expect((await call(null, "GET", "/v1/content/updates?since=3")).body).toEqual({ revision: 4, updates: [{ work: BOOK, key: "999", field: "text", text: "half written", rev: 4 }] });
    // The next revision is numbered after both what was published and what the baseline already carries.
    const { call: fresh, propose } = await setup(90_000_000);
    await propose(SUPER, BOOK, "2", "دوسرا صفحہ ہے", "دوسرا صفحہ");
    expect((await fresh(SUPER, "POST", "/v1/console/publish", {})).body).toMatchObject({ revision: 90_000_001 });
    // And a second publish in the same minute still gets a number of its own.
    await propose(SUPER, TARAJUM, "1:1", "شروع اللہ کے نام سے", "اللہ کے نام سے شروع");
    expect((await fresh(SUPER, "POST", "/v1/console/publish", {})).body).toMatchObject({ revision: 90_000_002 });
    expect((await propose(SUPER, TARAJUM, "1:2", "   ", "سب تعریفیں اللہ کے لیے ہیں")).status).toBe(400);
  });
});
