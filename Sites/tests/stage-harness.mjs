// Shared by the stage tests: bundles the Sites Worker from source (esbuild from
// the Server package, or DARUL_ESBUILD) and gives it a mock platform whose live
// state and stage the test can change. Never contacts the platform or the feed.
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const esbuildPath = process.env.DARUL_ESBUILD
  ? resolve(process.env.DARUL_ESBUILD)
  : fileURLToPath(new URL("../../Server/node_modules/esbuild/lib/main.js", import.meta.url));

export async function loadSites() {
  const { build } = await import(pathToFileURL(esbuildPath).href);
  const directory = await mkdtemp(join(tmpdir(), "darul-sites-stage-"));
  const output = join(directory, "worker.mjs");
  await build({ entryPoints: [fileURLToPath(new URL("../src/index.js", import.meta.url))], outfile: output,
    bundle: true, format: "esm", platform: "neutral", target: "es2022", loader: { ".txt": "text", ".webp": "binary", ".woff2": "binary", ".json": "json" }, logLevel: "error" });
  const worker = (await import(pathToFileURL(output).href)).default;
  return { worker, close: () => rm(directory, { recursive: true, force: true }) };
}

export const PICTURE = "https://i.ytimg.com/vi/OIMsVhzqQ-g/maxresdefault.jpg";

// The stage titles as the platform sends them (Server DEFAULT_ZIKR_STAGES).
// The platform's own Arabic for the opening recitations (Server/src/groupZikrStages.ts RECITATIONS).
export const ARABIC = { tasbih: "سُبْحَانَ اللّٰهِ وَالْحَمْدُ لِلّٰهِ وَلَا إِلٰهَ إِلَّا اللّٰهُ وَاللّٰهُ أَكْبَرُ وَلَا حَوْلَ وَلَا قُوَّةَ إِلَّا بِاللّٰهِ الْعَلِيِّ الْعَظِيمِ" };
export const TITLES = {
  tasbih: ["Tasbihat", "تسبیحات"], "latifa-1": ["1st Latifa", "پہلا لطیفہ"], "latifa-3": ["3rd Latifa", "تیسرا لطیفہ"],
  "latifa-7": ["7th Latifa", "ساتواں لطیفہ"], raabta: ["Raabta", "رابطہ"], ahadiyat: ["Muraqaba Ahadiyat", "مراقبہ احدیت"],
  maiyyat: ["Muraqaba Ma'iyyat", "مراقبہ معیت"], "sair-kaaba": ["Sair-e-Kaaba", "سیرِ کعبہ"], "masjid-nabawi": ["Masjid-e-Nabawi", "مسجدِ نبوی"],
  shajra: ["Shajra Sharif", "شجرہ شریف"], dua: ["Dua", "دعا"],
  waiting: ["Zikr will start soon", "ذکر جلد شروع ہوگا"], bayan: ["Playing Bayan", "بیان جاری ہے"], "bayan-after": ["Playing Bayan", "بیان جاری ہے"],
};

// The platform's own stage picture, as its sheikh-stage answer names it (a test sets state.picture to KEPT_ADDRESS).
export const KEPT_PICTURE = "our-sheikh-hd-2fc90954.jpg";
export const KEPT_ADDRESS = `https://darul-irfan-platform.example.workers.dev/v1/pictures/${KEPT_PICTURE}`;

// Who can lead the Zikr, as the platform's sheikh-stage answer lists them (Server/src/zikrLeaders.ts).
export const LEADERS = [
  { key: "sheikh", heading: "Sheikh-ul-Mukarram", name: "Hazrat Abdul Qadeer Awan", suffix: "MZA" },
  { key: "ghazi-faiz", heading: "Zikr led by Khalifa-e-Majaz", name: "Ghazi Faiz" },
  { key: "haleem", heading: "Zikr led by Khalifa-e-Majaz", name: "Haleem" },
];

/** A platform whose state the test sets: live or not, the stage now, and who leads (state.leader: a key, or none known).
 *  state.stageAt, when set, is the stage's own start (an ISO time) in place of the fixed one. */
export function mockPlatform() {
  const state = { live: true, stageID: "maiyyat", isTest: false, picture: PICTURE, startedAt: "2026-11-09T23:23:19.305Z", calls: 0, leader: null };
  let at = 0;
  const stage = () => state.stageID
    ? { stageID: state.stageID, title: TITLES[state.stageID]?.[0] ?? state.stageID, titleUr: TITLES[state.stageID]?.[1] ?? "", ...(ARABIC[state.stageID] ? { arabic: ARABIC[state.stageID] } : {}), at: state.stageAt ?? new Date(Date.UTC(2026, 10, 10, 0, 0, at)).toISOString() }
    : null;
  const env = {
    CLOSED_DOMAINS: "naqshbandiaowaisiah.us",
    LIVE_FEED_BASE: "https://feed.invalid", LIVE_FEED_KEY: "fixture-only",
    API: { fetch: async request => {
      state.calls += 1;
      const url = new URL(request.url);
      if (url.pathname === "/v1/public/live") {
        const ids = (url.searchParams.get("ids") ?? "our-sheikh").split(",");
        return Response.json({ halqahs: ids.map(id => ({ id, name: id === "our-sheikh" ? "Our Sheikh" : id,
          live: state.live && (id === "our-sheikh" || id === state.otherLive) ? { kind: "zikr", title: "Daily Zikr", startedAt: state.startedAt, sessionID: "session-fixture", ...(state.isTest ? { isTest: true } : {}),
            ...(id === "our-sheikh" && LEADERS.some(l => l.key === state.leader) ? { leader: LEADERS.find(l => l.key === state.leader) } : {}) } : null,
          stage: state.live && (id === "our-sheikh" || id === state.otherLive) ? stage() : null,
          ...(url.searchParams.get("times") === "1" ? { times: state.times ?? [] } : {}),
          ...(url.searchParams.get("playback") === "1" ? { playing: state.playing ?? null } : {}) })) });
      }
      if (url.pathname === "/v1/public/sheikh-stage") return Response.json({ ...(state.picture ? { pictureHDURL: state.picture, pictureURL: state.picture } : {}), ...(state.noLeaders ? {} : { leaders: LEADERS }) });
      // The platform's own stage picture (the picture with the Silsila's logo): one kept file, by its name.
      if (url.pathname.startsWith("/v1/pictures/")) {
        return url.pathname === `/v1/pictures/${KEPT_PICTURE}`
          ? new Response(request.method === "HEAD" ? null : new Uint8Array([0xff, 0xd8, 0xff, 0xd9]), { headers: { "content-type": "image/jpeg", "content-length": "4", "cache-control": "public,max-age=31536000,immutable", etag: '"kept"' } })
          : Response.json({ error: "Not found" }, { status: 404 });
      }
      if (url.pathname === "/v1/live") return Response.json({ room: null });
      if (/\/v1\/public\/halqahs\/[a-z0-9-]+\/(join|presence)$/.test(url.pathname)) {
        state.lastVisit = { path: url.pathname, body: await request.json() };
        return Response.json({ id: url.pathname.split("/")[4], live: state.live ? { kind: "zikr", startedAt: state.startedAt } : null, stage: state.live ? stage() : null });
      }
      return Response.json({});
    } },
  };
  /** Moves the Zikr to a stage (each call is a new calling of it, as the platform's `at`). */
  const go = stageID => { state.stageID = stageID; at += 7; };
  return { state, env, go };
}
