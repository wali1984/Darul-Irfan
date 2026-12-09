// Shared by the Markaz console tests: the real platform Worker (bundled from source) behind the
// console, over a stand-in database (Node's SQLite with every migration applied) and a stand-in
// storage that reads a baseline from a folder. So the console is exercised against the platform's
// own rules, not a guess at them. Never contacts the platform, the database or storage.
//
//   DARUL_PLATFORM_SRC   the Server folder to bundle (default: this checkout's ../../Server)
//   DARUL_BASELINE       a folder holding <version>/index.json and the chunk files
//                        (Tools/Content/console_baseline.py writes one); without it a small
//                        baseline made here is used
import { mkdtemp, rm } from "node:fs/promises";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { DatabaseSync } from "node:sqlite";

const serverDir = process.env.DARUL_PLATFORM_SRC ? resolve(process.env.DARUL_PLATFORM_SRC) : fileURLToPath(new URL("../../Server", import.meta.url));
const esbuildPath = process.env.DARUL_ESBUILD ? resolve(process.env.DARUL_ESBUILD) : join(serverDir, "node_modules/esbuild/lib/main.js");

export const OWNER = "0".repeat(31) + "1", APPROVER = "0".repeat(31) + "2", REVIEWER = "0".repeat(31) + "3", OUTSIDER = "0".repeat(31) + "4";
/** Each person's session on their phone (the app), from which a computer is approved. */
export const PHONE = { [OWNER]: "1".repeat(64), [APPROVER]: "2".repeat(64), [REVIEWER]: "3".repeat(64), [OUTSIDER]: "4".repeat(64) };

async function sha256(value) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return [...new Uint8Array(digest)].map(byte => byte.toString(16).padStart(2, "0")).join("");
}

function database() {
  const raw = new DatabaseSync(":memory:");
  const dir = join(serverDir, "migrations");
  for (const file of readdirSync(dir).filter(name => name.endsWith(".sql")).sort()) raw.exec(readFileSync(join(dir, file), "utf8"));
  const clean = values => values.map(value => value === undefined ? null : typeof value === "boolean" ? (value ? 1 : 0) : value);
  const db = {
    prepare(sql) {
      let bound = [];
      const statement = {
        bind(...values) { bound = clean(values); return statement; },
        async first() { return raw.prepare(sql).get(...bound) ?? null; },
        async all() { return { results: raw.prepare(sql).all(...bound), success: true, meta: {} }; },
        async run() { const result = raw.prepare(sql).run(...bound); return { success: true, meta: { changes: Number(result.changes) } }; },
      };
      return statement;
    },
    async batch(statements) {
      raw.exec("BEGIN");
      try { const results = []; for (const statement of statements) results.push(await statement.run()); raw.exec("COMMIT"); return results; }
      catch (error) { raw.exec("ROLLBACK"); throw error; }
    },
  };
  return { db, raw };
}

const PAGE = "ذکرِ الٰہی کی فضیلت\n\nاللہ کریم نے ارشاد فرمایا کہ میرا ذکر کرو میں تمہارا ذکر کروں گا۔ یہ بہت بڑی سعادت ہے جو بندے کو نصیب ہوتی ہے۔\n\nفَاذْكُرُوْنِيْٓ اَذْكُرْكُمْ\n\nحضرت جیؒ فرمایا کرتے تھے کہ ذکر دل کی زندگی ہے۔";

/** A small baseline, for when no built one is given. */
function smallBaseline() {
  const files = new Map();
  const put = (key, value) => files.set(key, JSON.stringify(value));
  put("content/base/current.json", { version: 61 });
  put("content/base/61/index.json", { corrections: 0, works: [
    { id: "translation:akram-ut-tarajum-ur", kind: "translation", group: "Qur'an translations", title: "Akram-ut-Tarajum (Urdu)", titleUrdu: "اکرم التراجم", language: "ur", units: 3,
      chunks: [{ id: "1", label: "1. Al-Faatiha", units: 3 }], fields: [{ name: "text", label: "Translation", script: "urdu" }] },
    { id: "book:test-book", kind: "book", group: "Books", title: "Test Book", titleUrdu: "آزمائشی کتاب", language: "ur", units: 2, print: "https://example.org/test.pdf",
      chunks: [{ id: "1", label: "Pages 1–2", units: 2 }], fields: [{ name: "text", label: "Text", script: "urdu" }] },
    // For the pools: the English of the same surah, and a collection of narrations.
    { id: "translation:akram-ut-tarajum-en", kind: "translation", group: "Qur'an translations", title: "Akram-ut-Tarajum (English)", language: "en", units: 3,
      chunks: [{ id: "1", label: "1. Al-Faatiha", units: 3 }], fields: [{ name: "text", label: "Translation", script: "latin" }] },
    { id: "hadith:muslim", kind: "hadith", group: "Hadith (Urdu)", title: "Sahih Muslim", titleUrdu: "صحیح مسلم", language: "ur", units: 2,
      chunks: [{ id: "137", label: "Nos. 2675–2676", units: 2 }], fields: [{ name: "urduSanad", label: "Chain (Urdu)", script: "urdu" }, { name: "urduText", label: "Text (Urdu)", script: "urdu" }] },
  ] });
  put("content/base/61/translation/akram-ut-tarajum-en/1.json", { units: [
    { key: "1:1", label: "1:1", context: [{ label: "Arabic", text: "بِسْمِ اللهِ الرَّحْمٰنِ الرَّحِيْمِ", script: "quran" }], fields: { text: "Beginning with the Name of Allah, Who is Very Kind, Extremely Merciful." } },
    { key: "1:2", label: "1:2", context: [{ label: "Arabic", text: "اَلْحَمْدُ لِلّٰهِ رَبِّ الْعٰلَمِيْنَ", script: "quran" }], fields: { text: "All Praiseworthy Attributes are for Allah, Who is the Rabb of all the worlds." } },
    { key: "1:3", label: "1:3", context: [{ label: "Arabic", text: "الرَّحْمٰنِ الرَّحِيْمِ", script: "quran" }], fields: { text: "(He is) Very Kind, Extremely Merciful." } },
  ] });
  put("content/base/61/hadith/muslim/137.json", { units: [
    { key: "muslim|6805|6806", label: "No. 2675", context: [{ label: "Arabic", text: "أَنَا عِنْدَ ظَنِّ عَبْدِي بِي", script: "arabic" }, { label: "English", text: "I am near to the thought of My servant as he thinks about Me.", script: "latin" }],
      fields: { urduSanad: "حضرت ابوہریرہ رضی اللہ عنہ سے روایت ہے", urduText: "میں اپنے بندے کے گمان کے ساتھ ہوں۔" } },
    { key: "muslim|6808|6809", label: "No. 2676", context: [{ label: "Arabic", text: "سَبَقَ الْمُفَرِّدُونَ", script: "arabic" }, { label: "English", text: "The Mufarridun have gone ahead.", script: "latin" }],
      fields: { urduSanad: "حضرت ابوہریرہ رضی اللہ عنہ سے روایت ہے", urduText: "مفردون سبقت لے گئے۔" } },
  ] });
  put("content/base/61/translation/akram-ut-tarajum-ur/1.json", { units: [
    { key: "1:1", label: "1:1", context: [{ label: "Arabic", text: "بِسْمِ اللهِ الرَّحْمٰنِ الرَّحِيْمِ", script: "quran" }], fields: { text: "اللہ کے نام سے شروع جو بڑے مہربان نہایت رحم والے ہیں۔" } },
    { key: "1:2", label: "1:2", context: [{ label: "Arabic", text: "اَلْحَمْدُ لِلّٰهِ رَبِّ الْعٰلَمِيْنَ", script: "quran" }], fields: { text: "سب تعریفیں اللہ کے لیے ہیں جو تمام جہانوں کے پروردگار ہے۔" } },
    { key: "1:3", label: "1:3", context: [{ label: "Arabic", text: "الرَّحْمٰنِ الرَّحِيْمِ", script: "quran" }], fields: { text: "بڑے مہربان نہایت رحم والے۔" } },
  ] });
  put("content/base/61/book/test-book/1.json", { units: [
    { key: "1", label: "Page 1", fields: { text: PAGE }, layout: "hpap" },
    { key: "2", label: "Page 2", fields: { text: "دوسرا صفحہ جس میں ایک ہی پیراگراف ہے۔" }, layout: "p" },
  ] });
  return key => files.has(key) ? files.get(key) : null;
}

/** Storage that reads content/base/... from a built baseline folder. */
function diskBaseline(folder) {
  const version = readdirSync(folder).filter(name => /^\d+$/.test(name)).map(Number).sort((a, b) => b - a)[0];
  return key => {
    if (key === "content/base/current.json") return JSON.stringify({ version });
    if (!key.startsWith("content/base/") || key.includes("..")) return null;
    const file = join(folder, key.slice("content/base/".length));
    return existsSync(file) ? readFileSync(file, "utf8") : null;
  };
}

export async function loadConsole() {
  const { build } = await import(pathToFileURL(esbuildPath).href);
  const directory = await mkdtemp(join(tmpdir(), "darul-markaz-"));
  const loader = { ".txt": "text", ".webp": "binary", ".woff2": "binary", ".json": "json" };
  await build({ entryPoints: [fileURLToPath(new URL("../src/index.js", import.meta.url))], outfile: join(directory, "sites.mjs"),
    bundle: true, format: "esm", platform: "neutral", target: "es2022", loader, logLevel: "error" });
  await build({ entryPoints: [join(serverDir, "src/index.ts")], outfile: join(directory, "platform.mjs"),
    bundle: true, format: "esm", platform: "neutral", target: "es2022", mainFields: ["module", "main"], conditions: ["worker", "browser", "import"], logLevel: "error" });
  const sites = (await import(pathToFileURL(join(directory, "sites.mjs")).href)).default;
  const platform = (await import(pathToFileURL(join(directory, "platform.mjs")).href)).default;

  const { db, raw } = database();
  const read = process.env.DARUL_BASELINE ? diskBaseline(resolve(process.env.DARUL_BASELINE)) : smallBaseline();
  const platformEnv = { DB: db, MEDIA: { get: async key => { const body = read(key); return body === null ? null : { body }; } },
    SUPER_ADMIN_EMAILS: "owner@example.com", PUBLIC_BASE_URL: "https://api.example.com", ENVIRONMENT: "test" };
  const now = new Date().toISOString(), later = new Date(Date.now() + 86_400_000).toISOString();
  for (const [id, name, email] of [[OWNER, "Wajid Ali", "owner@example.com"], [APPROVER, "Markaz Sahib", "markaz@example.com"],
    [REVIEWER, "Hafiz Ahmad", "ahmad@example.com"], [OUTSIDER, "Someone Else", null]]) {
    raw.prepare("INSERT INTO members(id,apple_subject,display_name,email,created_at,last_seen_at) VALUES(?,?,?,?,?,?)").run(id, `apple:${id}`, name, email, now, now);
    raw.prepare("INSERT INTO member_sessions(token_hash,member_id,created_at,expires_at,last_seen_at) VALUES(?,?,?,?,?)").run(await sha256(PHONE[id]), id, now, later, now);
  }
  /** A call to the platform as a member's phone would make it. */
  const asPhone = async (member, method, path, body) => {
    const response = await platform.fetch(new Request(`https://api.example.com${path}`, { method,
      headers: { ...(member ? { authorization: `Bearer ${PHONE[member]}` } : {}), "cf-connecting-ip": "9.9.9.9", ...(body ? { "content-type": "application/json" } : {}) },
      body: body ? JSON.stringify(body) : undefined }), platformEnv);
    return { status: response.status, body: await response.json().catch(() => null) };
  };
  const sitesEnv = { CLOSED_DOMAINS: "naqshbandiaowaisiah.us", API: { fetch: request => platform.fetch(request, platformEnv) } };
  return { sites, platform, platformEnv, sitesEnv, raw, asPhone, usesBuiltBaseline: !!process.env.DARUL_BASELINE,
    close: () => rm(directory, { recursive: true, force: true }) };
}
