// Pools (owner 2026-12-05): the Markaz keeps lists of ayat, narrations and
// sayings on the platform; the apps are sent them whole, and a change in the
// console is live at once. pw/CONTENT_POOLS_CONTRACT.md.
import { afterEach, describe, expect, it, vi } from "vitest";
import worker from "../src/index";
import type { Env } from "../src/contracts";
import { forgetBaseline, revisionFloor } from "../src/content";
import { ayahRef, forgetPoolTexts } from "../src/pools";
import { sqliteD1 } from "./sqlite-d1";

async function sha256(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return [...new Uint8Array(digest)].map(byte => byte.toString(16).padStart(2, "0")).join("");
}

const SUPER = "5".repeat(32), MARKAZ = "a".repeat(32), READER = "b".repeat(32), MANAGER = "c".repeat(32), OUTSIDER = "d".repeat(32);
const TOKENS: Record<string, string> = { [SUPER]: "1".repeat(64), [MARKAZ]: "2".repeat(64), [READER]: "3".repeat(64), [MANAGER]: "4".repeat(64), [OUTSIDER]: "6".repeat(64) };
const UR = "translation:akram-ut-tarajum-ur", EN = "translation:akram-ut-tarajum-en", MUSLIM = "hadith:muslim";
const REF = "muslim|6847|6848";

function storage() {
  const files = new Map<string, string>();
  const put = (key: string, value: unknown) => files.set(key, JSON.stringify(value));
  const surah = (title: string, language: string, id: string) => ({ id, kind: "translation", group: "Qur'an translations", title, language, units: 4,
    chunks: [{ id: "13", label: "13. Ar-Ra'd", units: 2 }, { id: "33", label: "33. Al-Ahzab", units: 2 }], fields: [{ name: "text", label: "Translation", script: language === "ur" ? "urdu" : "latin" }] });
  put("content/base/current.json", { version: 61 });
  put("content/base/61/index.json", { corrections: 0, works: [
    surah("Akram-ut-Tarajum (Urdu)", "ur", UR), surah("Akram-ut-Tarajum (English)", "en", EN),
    { id: MUSLIM, kind: "hadith", group: "Hadith (Urdu)", title: "Sahih Muslim", titleUrdu: "صحیح مسلم", language: "ur", units: 3,
      chunks: [{ id: "137", label: "Nos. 6801–6850", units: 2 }, { id: "138", label: "No. 6851", units: 1 }], fields: [{ name: "urduText", label: "Urdu", script: "urdu" }] },
  ] });
  const ayat = (language: string, texts: Record<string, string>) => ({ units: Object.entries(texts).map(([key, text]) => (
    { key, label: key, context: [{ label: "Arabic", text: `عربی ${key}`, script: "quran" }], fields: { text: `${text} (${language})` } })) });
  put("content/base/61/translation/akram-ut-tarajum-ur/13.json", ayat("ur", { "13:27": "ستائیس", "13:28": "اللہ کے ذکر سے ہی دل اطمینان پاتے ہیں" }));
  put("content/base/61/translation/akram-ut-tarajum-en/13.json", ayat("en", { "13:27": "twenty-seven", "13:28": "Only in Allah's Zikr do hearts find satisfaction" }));
  put("content/base/61/translation/akram-ut-tarajum-ur/33.json", ayat("ur", { "33:41": "اللہ کا ذکر کثرت سے کرو", "33:42": "صبح و شام اس کی تسبیح کرو" }));
  put("content/base/61/translation/akram-ut-tarajum-en/33.json", ayat("en", { "33:41": "remember Allah much", "33:42": "glorify Him morning and evening" }));
  put("content/base/61/hadith/muslim/137.json", { units: [
    { key: "muslim|6800|6801", label: "No. 6801", context: [{ label: "Arabic", text: "حدیث ایک" }, { label: "English", text: "First narration" }], fields: { text_ur: "پہلی حدیث" } },
    { key: REF, label: "No. 6848", context: [{ label: "Arabic", text: "سَبَقَ الْمُفَرِّدُونَ" }, { label: "English", text: "The mufarridun have gone ahead." }],
      fields: { urduSanad: "ہم سے بیان کیا", urduText: "مفردون سبقت لے گئے" } },
  ] });
  put("content/base/61/hadith/muslim/138.json", { units: [
    { key: "muslim|6850|6851", label: "No. 6851", context: [{ label: "Arabic", text: "حدیث تین" }], fields: { text_ur: "تیسری حدیث" } },
  ] });
  return { files, bucket: { get: async (key: string) => files.has(key) ? { body: files.get(key) } : null } };
}

async function setup() {
  forgetBaseline(); forgetPoolTexts();
  const { db, raw } = sqliteD1();
  vi.stubGlobal("fetch", async () => new Response("", { status: 200 }));
  const now = new Date().toISOString(), later = new Date(Date.now() + 86_400_000).toISOString();
  const people: [string, string, string | null][] = [[SUPER, "Owner", "boss@example.com"], [MARKAZ, "Markaz Sahib", null], [READER, "Reader", null], [MANAGER, "Manager", null], [OUTSIDER, "Nobody", null]];
  for (const [id, name, email] of people) {
    raw.prepare("INSERT INTO members(id,apple_subject,display_name,email,created_at,last_seen_at) VALUES(?,?,?,?,?,?)").run(id, `apple:${id}`, name, email, now, now);
    raw.prepare("INSERT INTO member_sessions(token_hash,member_id,created_at,expires_at,last_seen_at) VALUES(?,?,?,?,?)").run(await sha256(TOKENS[id]!), id, now, later, now);
  }
  const store = storage();
  const env = { DB: db, MEDIA: store.bucket, SUPER_ADMIN_EMAILS: "boss@example.com", PUBLIC_BASE_URL: "https://api.example.com" } as unknown as Env;
  const call = async (who: string | null, method: string, path: string, body?: unknown) => {
    const response = await worker.fetch(new Request(`https://api.example.com${path}`, {
      method, headers: { ...(who ? { authorization: `Bearer ${TOKENS[who]}` } : {}), "cf-connecting-ip": "7.7.7.7", ...(body ? { "content-type": "application/json" } : {}) },
      body: body ? JSON.stringify(body) : undefined,
    }), env);
    return { status: response.status, headers: response.headers, body: await response.json().catch(() => null) as Record<string, any> };
  };
  for (const [who, role] of [[MARKAZ, "approver"], [READER, "reviewer"], [MANAGER, "manager"]] as const) {
    expect((await call(SUPER, "POST", "/v1/console/people", { memberID: who, role })).status).toBe(200);
  }
  const add = (who: string, body: Record<string, unknown>, pool = "zikr") => call(who, "POST", `/v1/console/pools/${pool}/items`, body);
  const feed = async (since?: number) => (await call(null, "GET", `/v1/content/pools${since === undefined ? "" : `?since=${since}`}`)).body;
  return { raw, call, add, feed };
}

afterEach(() => vi.unstubAllGlobals());

describe("An ayah reference", () => {
  it("is one ayah or a short run in one surah, kept in one spelling", () => {
    expect(ayahRef("13:28")).toEqual({ ref: "13:28", surah: 13, from: 28, to: 28 });
    expect(ayahRef(" 33 : 41 – 42 ")).toEqual({ ref: "33:41-42", surah: 33, from: 41, to: 42 });
    expect(ayahRef("2:152-152")?.ref).toBe("2:152");
    for (const bad of ["115:1", "0:1", "2:0", "2:5-4", "2:1-11", "2", "two:one", "2:1-", 28, null]) expect(ayahRef(bad)).toBeNull();
    expect(ayahRef("2:1-10")?.to).toBe(10);
  });
});

describe("The pools feed", () => {
  it("is public, whole, and starts with the Zikr pool empty", async () => {
    const { call } = await setup();
    const answer = await call(null, "GET", "/v1/content/pools");
    expect(answer.status).toBe(200);
    expect(answer.headers.get("access-control-allow-origin")).toBe("*");
    expect(answer.headers.get("cache-control")).toBe("public, max-age=60");
    expect(answer.body).toEqual({ revision: 0, pools: [{ id: "zikr", title: "Zikr", titleUrdu: "ذکر", items: [] }] });
    expect((await call(null, "GET", "/v1/content/pools?since=-1")).status).toBe(400);
  });

  it("carries references for ayat and narrations, and words only for sayings", async () => {
    const { add, feed } = await setup();
    const ayah = await add(MARKAZ, { kind: "ayah", ref: "33:41 - 42" });
    const hadith = await add(MARKAZ, { kind: "hadith", ref: REF, chunk: "137" });
    const saying = await add(MARKAZ, { kind: "saying", urdu: "ذکر دل کی زندگی ہے۔", english: "Zikr is the life of the heart.",
      attributionUrdu: "حضرت امیر محمد اکرم اعوان رحمۃ اللہ علیہ", attributionEnglish: "Hazrat Ameer Muhammad Akram Awan (RA)", link: "https://www.youtube.com/watch?v=abc" });
    expect([ayah.status, hadith.status, saying.status]).toEqual([200, 200, 200]);
    const answer = await feed();
    expect(answer.pools[0].items).toEqual([
      { id: ayah.body.id, kind: "ayah", surah: 33, from: 41, to: 42 },
      { id: hadith.body.id, kind: "hadith", ref: REF },
      { id: saying.body.id, kind: "saying", urdu: "ذکر دل کی زندگی ہے۔", english: "Zikr is the life of the heart.",
        attributionUrdu: "حضرت امیر محمد اکرم اعوان رحمۃ اللہ علیہ", attributionEnglish: "Hazrat Ameer Muhammad Akram Awan (RA)", link: "https://www.youtube.com/watch?v=abc" },
    ]);
    // Nothing of the Qur'an's Arabic or of a narration's text is in the feed.
    expect(JSON.stringify(answer)).not.toMatch(/عربی|سَبَقَ|مفردون/);
  });

  it("numbers every change by the clock, and answers `unchanged` to an app that holds the newest", async () => {
    const { add, feed, call } = await setup();
    const floor = revisionFloor(new Date());
    const first = await add(MARKAZ, { kind: "ayah", ref: "13:28" });
    expect(first.body.revision).toBeGreaterThan(floor);
    const second = await add(MARKAZ, { kind: "ayah", ref: "33:41" });
    expect(second.body.revision).toBe(first.body.revision + 1);
    expect(await feed(second.body.revision)).toEqual({ revision: second.body.revision, unchanged: true });
    // An older revision, and a newer one than the platform has (its records were restored), both get everything.
    expect((await feed(first.body.revision)).pools[0].items).toHaveLength(2);
    expect((await feed(second.body.revision + 50)).pools[0].items).toHaveLength(2);
    const hidden = await call(MARKAZ, "POST", `/v1/console/pools/zikr/items/${first.body.id}`, { action: "hide" });
    expect(hidden.body.revision).toBe(second.body.revision + 1);
    expect((await feed()).pools[0].items.map((item: any) => item.id)).toEqual([second.body.id]);
  });
});

describe("Changing a pool", () => {
  it("is for the Markaz, managers and the app's admins; a reviewer reads; others see nothing", async () => {
    const { call, add } = await setup();
    expect((await call(null, "GET", "/v1/console/pools")).status).toBe(401);
    expect((await call(OUTSIDER, "GET", "/v1/console/pools")).status).toBe(403);
    expect((await call(READER, "GET", "/v1/console/pools")).body).toMatchObject({ canEdit: false, canCreate: false, pools: [{ id: "zikr", counts: { ayah: 0, hadith: 0, saying: 0, hidden: 0 } }],
      collections: [{ id: "muslim", title: "Sahih Muslim", titleUrdu: "صحیح مسلم" }] });
    expect((await add(READER, { kind: "ayah", ref: "13:28" })).status).toBe(403);
    for (const who of [MARKAZ, MANAGER, SUPER]) expect((await call(who, "GET", "/v1/console/pools")).body.canEdit).toBe(true);
    const added = await add(MARKAZ, { kind: "ayah", ref: "13:28" });
    expect((await call(READER, "POST", `/v1/console/pools/zikr/items/${added.body.id}`, { action: "remove" })).status).toBe(403);
    expect((await call(READER, "GET", "/v1/console/pools/zikr")).body.items).toHaveLength(1);
  });

  it("keeps only references the apps have, each once", async () => {
    const { add } = await setup();
    expect((await add(MARKAZ, { kind: "ayah", ref: "13:28" })).status).toBe(200);
    expect((await add(MARKAZ, { kind: "ayah", ref: "13 : 28" })).status).toBe(409);
    expect((await add(MARKAZ, { kind: "ayah", ref: "13:29" })).body.error).toMatch(/no such ayah/);
    expect((await add(MARKAZ, { kind: "ayah", ref: "13:28-29" })).status).toBe(400);
    expect((await add(MARKAZ, { kind: "ayah", ref: "2:1-11" })).status).toBe(400);
    expect((await add(MARKAZ, { kind: "hadith", ref: REF, chunk: "137" })).status).toBe(200);
    expect((await add(MARKAZ, { kind: "hadith", ref: REF, chunk: "137" })).status).toBe(409);
    expect((await add(MARKAZ, { kind: "hadith", ref: REF, chunk: "138" })).status).toBe(400);
    expect((await add(MARKAZ, { kind: "hadith", ref: "riyadussalihin|1|1", chunk: "1" })).body.error).toMatch(/collection the apps have/);
    expect((await add(MARKAZ, { kind: "hadith", ref: REF })).status).toBe(400);
    expect((await add(MARKAZ, { kind: "verse", ref: "13:28" })).status).toBe(400);
    expect((await add(MARKAZ, { kind: "ayah", ref: "13:28" }, "nowhere")).status).toBe(404);
  });

  it("shows a reference's text from the baseline, with what is published laid over", async () => {
    const { call, add, raw } = await setup();
    const ayah = await call(MARKAZ, "GET", "/v1/console/pools/lookup?kind=ayah&ref=33:41-42");
    expect(ayah.body).toEqual({ kind: "ayah", ref: "33:41-42", label: "Al-Ahzab 33:41-42", arabic: "عربی 33:41 عربی 33:42",
      urdu: "اللہ کا ذکر کثرت سے کرو (ur) صبح و شام اس کی تسبیح کرو (ur)", english: "remember Allah much (en) glorify Him morning and evening (en)" });
    expect((await call(MARKAZ, "GET", "/v1/console/pools/lookup?kind=ayah&ref=13:99")).status).toBe(404);
    // A narration is found by its collection and printed number, and shown without its chain.
    const hadith = await call(MARKAZ, "GET", "/v1/console/pools/lookup?kind=hadith&book=muslim&number=6848");
    expect(hadith.body).toEqual({ kind: "hadith", ref: REF, chunk: "137", label: "Sahih Muslim No. 6848", arabic: "سَبَقَ الْمُفَرِّدُونَ",
      urdu: "مفردون سبقت لے گئے", english: "The mufarridun have gone ahead." });
    expect((await call(MARKAZ, "GET", "/v1/console/pools/lookup?kind=hadith&book=muslim&number=6851")).body).toMatchObject({ ref: "muslim|6850|6851", chunk: "138", urdu: "تیسری حدیث" });
    expect((await call(MARKAZ, "GET", "/v1/console/pools/lookup?kind=hadith&book=muslim&number=9999")).status).toBe(404);
    expect((await call(MARKAZ, "GET", "/v1/console/pools/lookup?kind=hadith&book=riyadussalihin&number=1")).status).toBe(400);

    const one = await add(MARKAZ, { kind: "ayah", ref: "13:28" }), two = await add(MARKAZ, { kind: "hadith", ref: REF, chunk: "137" });
    raw.prepare("INSERT INTO content_published(work_id,chunk_id,unit_key,field,text,layout,rev,edit_id,published_at) VALUES(?,?,?,?,?,?,?,?,?)")
      .run(UR, "13", "13:28", "text", "یاد رکھو! اللہ کے ذکر سے ہی دل اطمینان پاتے ہیں۔", null, 5, "ce-0000000000000001", "2026-12-05T00:00:00Z");
    const texts = await call(READER, "GET", `/v1/console/pools/zikr/texts?ids=${one.body.id},${two.body.id},pi-ffffffffffffffff,nonsense`);
    expect(texts.body.texts).toEqual({
      [one.body.id]: { label: "Ar-Ra'd 13:28", arabic: "عربی 13:28", urdu: "یاد رکھو! اللہ کے ذکر سے ہی دل اطمینان پاتے ہیں۔", english: "Only in Allah's Zikr do hearts find satisfaction (en)" },
      [two.body.id]: { label: "Sahih Muslim No. 6848", arabic: "سَبَقَ الْمُفَرِّدُونَ", urdu: "مفردون سبقت لے گئے", english: "The mufarridun have gone ahead." },
    });
  });

  it("keeps a saying's words, edits them, hides, removes and brings back", async () => {
    const { call, add, feed } = await setup();
    expect((await add(MARKAZ, { kind: "saying", urdu: "  " })).body.error).toMatch(/Write the saying/);
    expect((await add(MARKAZ, { kind: "saying", urdu: "قول", attributionUrdu: "حضرت جی", link: "http://example.com/a" })).body.error).toMatch(/https/);
    // Whose words they are is asked for in each language the saying is written in.
    expect((await add(MARKAZ, { kind: "saying", urdu: "قول" })).body.error).toMatch(/whose words/);
    expect((await add(MARKAZ, { kind: "saying", urdu: "قول", english: "A saying", attributionUrdu: "حضرت جی" })).body.error).toMatch(/whose words/);
    const added = await add(MARKAZ, { kind: "saying", urdu: "پہلی سطر\r\n\r\n\r\n\r\nدوسری   سطر", attributionUrdu: "حضرت جی", note: "From the Markaz" });
    expect(added.status).toBe(200);
    const id = added.body.id, act = (body: Record<string, unknown>) => call(MARKAZ, "POST", `/v1/console/pools/zikr/items/${id}`, body);
    expect((await feed()).pools[0].items).toEqual([{ id, kind: "saying", urdu: "پہلی سطر\n\nدوسری سطر", attributionUrdu: "حضرت جی" }]);

    // An edit changes what is sent and leaves the rest.
    expect((await act({ action: "edit", english: "First line", attributionEnglish: "Hazrat Ji" })).status).toBe(200);
    expect((await feed()).pools[0].items[0]).toEqual({ id, kind: "saying", urdu: "پہلی سطر\n\nدوسری سطر", english: "First line", attributionUrdu: "حضرت جی", attributionEnglish: "Hazrat Ji" });
    expect((await act({ action: "edit", urdu: "", english: "" })).status).toBe(400);
    expect((await act({ action: "edit", attributionEnglish: "" })).body.error).toMatch(/whose words/);
    expect((await act({ action: "dance" })).status).toBe(400);

    expect((await act({ action: "hide" })).status).toBe(200);
    expect((await feed()).pools[0].items).toEqual([]);
    expect((await call(MARKAZ, "GET", "/v1/console/pools")).body.pools[0].counts).toEqual({ ayah: 0, hadith: 0, saying: 0, hidden: 1 });
    expect((await act({ action: "show" })).status).toBe(200);
    expect((await act({ action: "restore" })).status).toBe(409);

    expect((await act({ action: "remove" })).status).toBe(200);
    expect((await feed()).pools[0].items).toEqual([]);
    const pool = (await call(MARKAZ, "GET", "/v1/console/pools/zikr")).body;
    expect(pool.items).toEqual([]);
    expect(pool.log.map((entry: any) => entry.action)).toEqual(["remove", "show", "hide", "edit", "add"]);
    expect(pool.log[0]).toMatchObject({ itemID: id, by: "Markaz Sahib", canRestore: true, about: "پہلی سطر\n\nدوسری سطر" });
    expect((await act({ action: "restore" })).status).toBe(200);
    const back = (await call(MARKAZ, "GET", "/v1/console/pools/zikr")).body;
    expect(back.items[0]).toMatchObject({ id, kind: "saying", english: "First line", note: "From the Markaz", shown: true, addedBy: "Markaz Sahib" });
    expect(back.log.some((entry: any) => entry.canRestore)).toBe(false);
    expect((await call(MARKAZ, "POST", "/v1/console/pools/zikr/items/pi-0000000000000000", { action: "restore" })).status).toBe(404);
  });

  it("lets a manager or an app admin make another pool, which the feed then carries", async () => {
    const { call, add, feed } = await setup();
    expect((await call(MARKAZ, "POST", "/v1/console/pools", { id: "salah", title: "Salah" })).status).toBe(403);
    for (const id of ["Lookup", "has space", "", "-lead"]) expect((await call(MANAGER, "POST", "/v1/console/pools", { id, title: "Bad" })).status).toBe(400);
    expect((await call(MANAGER, "POST", "/v1/console/pools", { id: "salah" })).status).toBe(400);
    const made = await call(MANAGER, "POST", "/v1/console/pools", { id: "salah", title: "Salah", titleUrdu: "نماز" });
    expect(made.body.pools.map((pool: any) => pool.id)).toEqual(["zikr", "salah"]);
    expect((await call(SUPER, "POST", "/v1/console/pools", { id: "salah", title: "Again" })).status).toBe(409);
    await add(MARKAZ, { kind: "ayah", ref: "13:28" }, "salah");
    // The same ayah may stand in two pools.
    expect((await add(MARKAZ, { kind: "ayah", ref: "13:28" })).status).toBe(200);
    const answer = await feed();
    expect(answer.pools.map((pool: any) => [pool.id, pool.items.length])).toEqual([["zikr", 1], ["salah", 1]]);
  });
});
