// The public websites. Each subdomain is a site: Our Sheikh, North America, the
// United Kingdom. A site shows the live Zikr with the stage being followed, and
// lets anyone join it with a name and a place, to listen with no controls (owner
// 2026-11-04). It also carries the Method of Zikr and the Shajra, word for word
// from the app's data.
//
// Owner 2026-12-07: the Zikr pages show Our Sheikh's Zikr alone. No Halqah is
// listed, linked or joined on them (no Halqah card, no Join button for a Halqah,
// no link to another site); a Halqah's own Zikr is in the app. north-america. is
// the one page that is a Halqah's own (owner 2026-11-17), reached only by its
// own address.
import { SOURCES, broadcastPage, fitPage, homePage, leaderStripPage, sourceStripPage } from "./home.js";
import { previewStage } from "./stage.js";
import { FACE_FILES } from "./faces.js";
import { nextZikr, schedule } from "./times.js";
import { zikrPage } from "./zikr-page.js";
import { methodPage, shajraPage } from "./content.js";
import { demoFile, demoPage, SHOWCASE } from "./demo.js";
import { reportingRequest } from "./reporting/server.js";
import { adminRequest } from "./admin/server.js";
import { markazRequest } from "./markaz/server.js";
import LOGO from "../assets/logo.webp";
// The seal uncut, as the main website serves it: the pages draw the logo's badge around it.
import SEAL from "../assets/seal.webp";
// The app's Quran face for the Tasbihat (layout.js QURAN_FONT).
import QURAN_FACE from "../assets/indopak-quran.woff2";

// Every site answers on both domains under the same name (oursheikh., namerica.,
// uk., app-demo., reporting.). wajidali.us is the one shared for now; the
// naqshbandiaowaisiah.us names stay unannounced until production (owner
// 2026-11-05). Links between the sites stay on the domain the visitor came in on.
export const DOMAINS = ["wajidali.us", "naqshbandiaowaisiah.us"];
export const SHARED_DOMAIN = DOMAINS[0];

/** The subdomain name and the domain a request came in on (workers.dev: no name, the shared domain). */
function place(url) {
  const [name, ...rest] = url.hostname.split(".");
  const domain = rest.join(".");
  return DOMAINS.includes(domain) ? { name, domain } : { name: null, domain: SHARED_DOMAIN };
}

export const SITES = {
  oursheikh: {
    region: "Our Sheikh",
    title: "Our Sheikh · Naqshbandia Owaisiah",
    tagline: "Live Zikr with Hazrat Ameer Abdul Qadeer Awan (MZA)",
    intro: "Join Daily Zikr live from anywhere: follow each Latifa and Muraqaba as it is called.",
    halqahs: [{ id: "our-sheikh", name: "Our Sheikh", description: "Hazrat Ameer Abdul Qadeer Awan (MZA)" }],
  },
  namerica: {
    region: "North America",
    title: "North America · Naqshbandia Owaisiah",
    tagline: "The North America Halqah",
    intro: "Join the Zikr of the North America Halqah live, whenever it is held.",
    // Owner 2026-11-17: the North America Halqah only, no Our Sheikh Zikr on this site.
    // Owner 2026-11-19: the North America Evening Zikr Halqah (north-america-evening-zikr), the one its
    // admin console (/admin) runs; it replaced the old "north-america" Halqah on this site.
    halqahs: [{ id: "north-america-evening-zikr", name: "North America", description: "Naqshbandia Owaisiah | North America" }],
  },
  uk: {
    region: "United Kingdom",
    title: "United Kingdom · Naqshbandia Owaisiah",
    tagline: "Live Zikr with Hazrat Ameer Abdul Qadeer Awan (MZA)",
    intro: "Join Daily Zikr live from anywhere: follow each Latifa and Muraqaba as it is called.",
    // Owner 2026-12-07: Our Sheikh's Zikr alone; the United Kingdom Halqah is no longer listed or joined here.
    halqahs: [{ id: "our-sheikh", name: "Our Sheikh", description: "Hazrat Ameer Abdul Qadeer Awan (MZA)" }],
  },
};

// Further names a site answers on (owner 2026-11-17: north-america.wajidali.us = the North America site,
// in the owner's own Zikr interface, zikr-page.js; ?site=north-america previews it on workers.dev).
export const ALIASES = { "north-america": "namerica" };
const ZIKR_PAGE = new Set(["north-america"]);
// Owner 2026-11-17: namerica. sends its visitors to north-america. (the North America site's one
// address). A temporary redirect, so it can be undone; the other sites link north-america. directly.
export const MOVED = { namerica: "north-america" };

function siteFor(url) {
  const { name } = place(url);
  if (name && SITES[name]) return name;
  if (name && ALIASES[name]) return ALIASES[name];
  // The workers.dev address previews any site with ?site=.
  const asked = url.searchParams.get("site");
  return asked && SITES[asked] ? asked : asked && ALIASES[asked] ? ALIASES[asked] : "oursheikh";
}

async function api(env, path, init) {
  try {
    const response = await env.API.fetch(new Request(`https://platform${path}`,
      { ...init, headers: { accept: "application/json", "content-type": "application/json", ...(init?.headers ?? {}) } }));
    return { status: response.status, body: await response.json().catch(() => null) };
  } catch {
    return { status: 502, body: null };
  }
}

// Hazrat ji's stage picture as the platform itself keeps it (its /v1/pictures/<name>.jpg, the picture with
// the Silsila's logo: owner 2026-12-08). The websites hand it out from their own address (/pictures/<name>),
// so a page never names the platform's; any other picture address (YouTube's) is passed on as it is.
const PICTURE_NAME = "[a-z0-9-]{1,80}[.]jpg";
const KEPT_PICTURE = new RegExp(`/v1/pictures/(${PICTURE_NAME})$`), OWN_PICTURE = new RegExp(`^/pictures/(${PICTURE_NAME})$`);
const ownPicture = address => {
  const kept = typeof address === "string" ? KEPT_PICTURE.exec(address) : null;
  return kept ? `/pictures/${kept[1]}` : address ?? null;
};
async function keptPicture(env, request, name) {
  const missing = status => new Response("Not found", { status, headers: { "cache-control": "no-store" } });
  try {
    const picture = await env.API.fetch(new Request(`https://platform/v1/pictures/${name}`, { method: request.method }));
    const type = picture.headers.get("content-type") ?? "";
    if (picture.status !== 200 || !type.startsWith("image/")) { await picture.body?.cancel(); return missing(404); }
    const headers = { "content-type": type, "cache-control": picture.headers.get("cache-control") ?? "public, max-age=86400", "x-content-type-options": "nosniff" };
    for (const name of ["content-length", "etag"]) if (picture.headers.get(name)) headers[name] = picture.headers.get(name);
    return new Response(request.method === "HEAD" ? null : picture.body, { headers });
  } catch {
    return missing(502);
  }
}

/** What the page refreshes every few seconds: each Halqah, what is live in it
 *  and its stage. ok:false when the platform could not be asked: one Worker or
 *  D1 error mid-Zikr used to read as "not live" and ended every joined
 *  visitor's listening for good (audit 2026-11-13). The pages keep what they
 *  show on a failed answer; data.json answers it with a 503. */
// withTimes: the Zikr page's extras (north-america.): the next Zikr from the Halqah's times, and the
// YouTube video its session is playing (owner 2026-11-17: the one exception to live-only).
async function data(env, key, withTimes = false, withSource = false) {
  const site = SITES[key];
  const [halqahs, room, sheikh, source] = await Promise.all([
    api(env, `/v1/public/live?ids=${site.halqahs.map(h => h.id).join(",")}${withTimes ? "&times=1&playback=1" : ""}`),
    api(env, "/v1/live"),
    api(env, "/v1/public/sheikh-stage"),
    withSource ? keptLiveSource(env) : null,
  ]);
  const ok = halqahs.status === 200 && Array.isArray(halqahs.body?.halqahs);
  const found = new Map((ok ? halqahs.body.halqahs : []).map(h => [h.id, h]));
  return {
    ok,
    halqahs: site.halqahs.map(h => {
      const live = found.get(h.id);
      return { id: h.id, name: live?.name ?? h.name, description: h.description, live: live?.live ?? null, stage: live?.stage ?? null,
        // The Zikr now on or next to come, from the Halqah's Zikr times (the Zikr page's countdown).
        // The schedule: one line per Zikr time ("Every day at 7:00 PM PST"), shown while nothing plays (owner 2026-11-18).
        ...(withTimes ? { next: nextZikr(live?.times), schedule: schedule(live?.times), playing: live?.playing ?? null } : {}) };
    }),
    // Hazrat ji's picture, as the app shows it on Our Sheikh's stage.
    picture: ownPicture(sheikh.body?.pictureHDURL ?? sheikh.body?.pictureURL),
    pictureFallback: ownPicture(sheikh.body?.pictureURL),
    // The Tahajjud Zikr is joined in the Silsila's Paltalk room while it is open.
    tahajjud: room.body?.room ? { listeners: room.body.room.listeners ?? 0, url: room.body.room.url ?? null } : null,
    // Where Our Sheikh's sound comes from now, asked for by /broadcast?source=live alone.
    ...(withSource ? { source } : {}),
  };
}

// Every viewer of /broadcast?source=live asks for the source every 3 s; the live feed is asked once
// in SOURCE_KEPT_MS by each running copy of this Worker, whoever asks (owner of the feed's cost:
// automation-65's review, 10 December). A question on its way is shared, not asked again.
const SOURCE_KEPT_MS = 3000;
let sourceKept = null;
function keptLiveSource(env) {
  const now = Date.now();
  if (!sourceKept || now - sourceKept.at >= SOURCE_KEPT_MS || now < sourceKept.at) sourceKept = { at: now, answer: liveSource(env) };
  return sourceKept.answer;
}

/** Where Our Sheikh's live sound comes from now: "paltalk" (the relay carries the Paltalk room), "app"
 *  (a host broadcasts from the app), or null - as the live feed's own state says, read with the
 *  listener-only key. It names the "live from" box of /broadcast?source=live, so a page in the apps
 *  shows the box the relay lays on the YouTube picture (owner 2026-12-10). Anything amiss: null. */
async function liveSource(env) {
  if (!env.LIVE_FEED_BASE || !env.LIVE_FEED_KEY) return null;
  try {
    const answer = await fetch(`${env.LIVE_FEED_BASE}/api/state`, {
      headers: { accept: "application/json", "x-live-key": env.LIVE_FEED_KEY }, signal: AbortSignal.timeout(2500) });
    const state = answer.ok ? await answer.json() : null;
    const name = state?.active?.source;
    return typeof name === "string" && Object.hasOwn(SOURCES, name) ? name : null;
  } catch {
    return null;
  }
}

/** The keeper of the firewall's home_vpn list (see followHomeVPN). */
async function followHomeVPN(env) {
  if (!env.HOME_VPN_LIST_TOKEN) return;
  const dns = await fetch(`https://cloudflare-dns.com/dns-query?name=${env.HOME_VPN_HOST}&type=A`,
    { headers: { accept: "application/dns-json" } }).then(r => r.json());
  const ips = (dns.Answer ?? []).filter(a => a.type === 1).map(a => a.data);
  // One ordinary public IPv4 address, or nothing changes.
  const ip = ips.length === 1 && /^\d{1,3}(\.\d{1,3}){3}$/.test(ips[0]) &&
    !/^(10|127|0)\.|^192\.168\.|^172\.(1[6-9]|2\d|3[01])\.|^169\.254\./.test(ips[0]) ? ips[0] : null;
  if (!ip) return console.log("home VPN: unexpected DNS answer", JSON.stringify(ips));
  const call = (path, init = {}) => fetch(`https://api.cloudflare.com/client/v4/accounts/${env.ACCOUNT_ID}/rules/lists/${env.HOME_VPN_LIST_ID}${path}`,
    { ...init, headers: { authorization: `Bearer ${env.HOME_VPN_LIST_TOKEN}`, "content-type": "application/json" } }).then(r => r.json());
  const current = (await call("/items")).result?.map(item => item.ip) ?? [];
  if (current.length === 1 && current[0] === ip) return;
  const done = await call("/items", { method: "PUT", body: JSON.stringify([{ ip, comment: env.HOME_VPN_HOST }]) });
  console.log("home VPN list", JSON.stringify(current), "->", ip, done.success ? "ok" : JSON.stringify(done.errors));
}

// The eight-pointed star of the brand mark, gold on deep green.
const FAVICON = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 40 40"><rect width="40" height="40" rx="9" fill="#04150f"/>
<path d="M20 4 25 15 36 20 25 25 20 36 15 25 4 20 15 15Z" fill="none" stroke="#d9b56a" stroke-width="2.2"/><circle cx="20" cy="20" r="5" fill="#d9b56a"/></svg>`;

const SECURITY = {
  "x-content-type-options": "nosniff",
  "referrer-policy": "strict-origin-when-cross-origin",
  "permissions-policy": "camera=(), microphone=(), geolocation=(), autoplay=(self)",
  "content-security-policy": [
    "default-src 'self'",
    "script-src 'self' 'unsafe-inline'",
    "style-src 'self' 'unsafe-inline' https://fonts.googleapis.com",
    "font-src 'self' https://fonts.gstatic.com data:",
    "img-src 'self' data: blob: https:",
    "media-src 'self' blob: https:",
    "frame-src https://www.youtube-nocookie.com https://www.youtube.com",
    "connect-src 'self' https://darul-irfan-live-staging.wajidmahmoodali1984-e23.workers.dev wss://darul-irfan-live-staging.wajidmahmoodali1984-e23.workers.dev https://*.cloudflare.com",
  ].join("; "),
};

const html = (body, maxAge = 60, headers = {}) => new Response(body, {
  headers: { "content-type": "text/html; charset=utf-8", "cache-control": `public, max-age=${maxAge}`, ...SECURITY, ...headers },
});
// The stage picture (/broadcast, its strips and ?fit=1) draws its faces from the site itself
// (src/faces.js), so its policy lets in no font host; every other page keeps Google's.
const STAGE_POLICY = SECURITY["content-security-policy"]
  .replace(" https://fonts.googleapis.com", "").replace(" https://fonts.gstatic.com", "");
const STAGE = { "content-security-policy": STAGE_POLICY };
// /broadcast?fit=1 holds the stage page itself in a frame (its own address, nothing else).
const FIT_FRAME = { "content-security-policy": STAGE_POLICY.replace("frame-src ", "frame-src 'self' ") };
// The Zikr page plays its Halqah's YouTube video, so that player may start by itself.
const VIDEO_PERMISSIONS = { "permissions-policy": 'camera=(), microphone=(), geolocation=(), autoplay=(self "https://www.youtube-nocookie.com")' };
const jsonResponse = (status, body) => new Response(JSON.stringify(body), {
  status, headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store", ...SECURITY },
});

export default {
  async scheduled(event, env, ctx) {
    ctx.waitUntil(followHomeVPN(env));
  },

  async fetch(request, env) {
    const url = new URL(request.url);
    const { name, domain } = place(url);
    // A closed domain (CLOSED_DOMAINS) keeps its routes and data but opens nothing
    // (owner 2026-11-05: naqshbandiaowaisiah.us until production; the live relay
    // captures oursheikh.wajidali.us/broadcast).
    if (name !== null && (env.CLOSED_DOMAINS ?? "").split(",").map(d => d.trim()).includes(domain)) {
      return new Response("Not found", { status: 404, headers: { "content-type": "text/plain; charset=utf-8", "cache-control": "no-store", "x-robots-tag": "noindex" } });
    }
    const hostOf = key => `${MOVED[key] ?? key}.${domain}`;
    // markaz.: the Silsila Markaz's console (its text review), signed in from the app, with Google or Apple.
    // ONLY_SITE=markaz serves it on any host, for a local preview.
    if (name === "markaz" || env.ONLY_SITE === "markaz") return markazRequest(request, env, { logo: LOGO, seal: SEAL, quranFace: QURAN_FACE });
    // reporting.: the Silsila Markaz's reports, signed in from the app (and ?site=reporting on workers.dev).
    if (name === "reporting" || url.searchParams.get("site") === "reporting") return reportingRequest(request, env, LOGO);
    // app-demo.: the app's showcase for an audience (and ?site=demo on workers.dev).
    if (name === "app-demo" || url.searchParams.get("site") === "demo") {
      const all = Object.entries(SITES).map(([k, s]) => ({ host: hostOf(k), region: s.region }));
      const file = /^\/demo\/files\/([A-Za-z0-9.-]+)$/.exec(url.pathname);
      if (file) return demoFile(env, file[1], request);
      if (url.pathname === "/demo/showcase") return demoFile(env, SHOWCASE, request);
      if (url.pathname === "/seal.webp") {
        return new Response(SEAL, { headers: { "content-type": "image/webp", "cache-control": "public, max-age=604800" } });
      }
      if (url.pathname === "/logo.webp") {
        return new Response(LOGO, { headers: { "content-type": "image/webp", "cache-control": "public, max-age=604800" } });
      }
      if (url.pathname === "/favicon.ico" || url.pathname === "/favicon.svg") {
        return new Response(FAVICON, { headers: { "content-type": "image/svg+xml", "cache-control": "public, max-age=86400" } });
      }
      if (url.pathname !== "/" && url.pathname !== "/index.html") return new Response("Not found", { status: 404 });
      return html(demoPage({ region: "App showcase" }, all, domain), 300);
    }
    // north-america./admin (and /Admin): the North America - Evening Zikr Halqah's admin console,
    // signed in from the app, with Google or (once set up) Apple (owner 2026-11-19).
    if (name === "north-america" && /^\/admin(\/|$)/i.test(url.pathname)) return adminRequest(request, env);
    // A page opened on a moved name goes to its new one. Its data.json, joining and staying
    // counted keep answering, so a page already open there is never cut off mid-Zikr.
    if (name && MOVED[name] && (request.method === "GET" || request.method === "HEAD") && url.pathname !== "/data.json" && url.pathname !== "/broadcast") {
      const to = new URL(url); to.hostname = `${MOVED[name]}.${domain}`;
      return new Response(null, { status: 302, headers: { location: to.toString(), "cache-control": "no-store" } });
    }
    const key = siteFor(url);
    const site = SITES[key];
    const zikrInterface = ZIKR_PAGE.has(name) || (name === null && ZIKR_PAGE.has(url.searchParams.get("site")));
    // No site links another from its Zikr pages (owner 2026-12-07: no Halqah links): the footer keeps the
    // Method of Zikr and the Shajra only. The app's showcase (app-demo.) keeps its own list, above.
    const others = [];
    // Joining and staying counted: passed to the platform as they are; the visitor's
    // own IP travels with it for the platform's rate limit.
    const visit = /^\/(join|presence)\/([a-z0-9-]{1,40})$/.exec(url.pathname);
    if (visit && request.method === "POST") {
      // A preview on workers.dev (no site name) joins whichever site lists that Halqah.
      const listed = name === null ? Object.values(SITES).some(s => s.halqahs.some(h => h.id === visit[2])) : site.halqahs.some(h => h.id === visit[2]);
      if (!listed) return jsonResponse(404, { error: "Not found" });
      let body = await request.text();
      if (body.length > 4096) return jsonResponse(413, { error: "Too large" });
      // The Zikr page asks only for a name (the owner's design); the place the
      // platform keeps for the admins is where Cloudflare puts the visitor.
      if (zikrInterface && visit[1] === "join") {
        let input; try { input = JSON.parse(body); } catch { return jsonResponse(400, { error: "Invalid request" }); }
        if (!input || typeof input !== "object" || Array.isArray(input)) return jsonResponse(400, { error: "Invalid request" });
        const cf = request.cf ?? {};
        const country = typeof cf.country === "string" && /^[A-Z]{2}$/.test(cf.country) ? cf.country : "US";
        const city = typeof cf.city === "string" && cf.city.trim() ? cf.city.trim().slice(0, 100) : (cf.region || site.region);
        body = JSON.stringify({ ...input, city: String(city).replace(/[<>\u0000-\u001f]/g, ""), countryCode: country });
      }
      const result = await api(env, `/v1/public/halqahs/${visit[2]}/${visit[1]}`, {
        method: "POST", body, headers: { "cf-connecting-ip": request.headers.get("cf-connecting-ip") ?? "" } });
      return jsonResponse(result.status, result.body ?? { error: "Please try again." });
    }
    if (request.method !== "GET" && request.method !== "HEAD") return new Response("Method not allowed", { status: 405 });
    const kept = OWN_PICTURE.exec(url.pathname);
    if (kept) return keptPicture(env, request, kept[1]);
    if (url.pathname === "/data.json") {
      const withSource = url.searchParams.get("source") === "1" && site.halqahs.some(h => h.id === "our-sheikh");
      const now = await data(env, key, zikrInterface, withSource);
      return jsonResponse(now.ok ? 200 : 503, now);
    }
    if (url.pathname === "/seal.webp") {
      return new Response(SEAL, { headers: { "content-type": "image/webp", "cache-control": "public, max-age=604800" } });
    }
    if (url.pathname === "/logo.webp") {
      return new Response(LOGO, { headers: { "content-type": "image/webp", "cache-control": "public, max-age=604800" } });
    }
    // The stage picture's own faces (src/faces.js): the files never change under a name.
    const face = /^\/fonts\/([a-z0-9-]+\.woff2)$/.exec(url.pathname);
    if (face && Object.hasOwn(FACE_FILES, face[1])) {
      return new Response(FACE_FILES[face[1]], { headers: { "content-type": "font/woff2", "cache-control": "public, max-age=31536000, immutable" } });
    }
    if (url.pathname === "/fonts/indopak-quran.woff2") {
      return new Response(QURAN_FACE, { headers: { "content-type": "font/woff2", "cache-control": "public, max-age=31536000, immutable" } });
    }
    if (url.pathname === "/favicon.ico" || url.pathname === "/favicon.svg") {
      return new Response(FAVICON, { headers: { "content-type": "image/svg+xml", "cache-control": "public, max-age=86400" } });
    }
    // north-america.'s admin console is never indexed (it also answers noindex itself).
    if (url.pathname === "/robots.txt") return new Response(`User-agent: *\n${name === "north-america" ? "Disallow: /admin\nDisallow: /Admin\n" : ""}Allow: /\n`, { headers: { "content-type": "text/plain" } });
    // The stage alone for the YouTube/Facebook stream's picture (?halqah=, default Our Sheikh).
    if (url.pathname === "/broadcast") {
      const halqah = url.searchParams.get("halqah") ?? "our-sheikh";
      if (!site.halqahs.some(h => h.id === halqah)) return Response.redirect(new URL("/broadcast", url).toString(), 302);
      // Who leads the Zikr, under the two cards of Our Sheikh's picture (owner 2026-12-08). The
      // picture itself carries no name: the relay lays the leader's heading on every picture it
      // shows, those drawn ahead of the Zikr too, from strips made of
      // ?strip=<leader>&on=black|white (the heading alone, where the picture carries it).
      // ?leader=<leader> draws the picture with that heading, to look at one; ?leader=live
      // follows the session's own. The texts are the platform's (its sheikh-stage answer).
      let leader = null;
      const strip = url.searchParams.get("strip"), named = url.searchParams.get("leader");
      // The "live from" box at the foot of Our Sheikh's picture (owner 2026-12-10): laid on by the
      // relay as the leader's heading is, from ?strip=source-<source>&on=black|white;
      // ?source=<source> draws a picture with it, to look at one.
      if (halqah === "our-sheikh" && strip !== null && strip.startsWith("source-")) {
        const from = strip.slice("source-".length);
        if (!Object.hasOwn(SOURCES, from)) return new Response("Unknown source", { status: 404, headers: { "cache-control": "no-store" } });
        return html(sourceStripPage(from, url.searchParams.get("on") === "white" ? "white" : "black"), 0, STAGE);
      }
      // ?source=live follows the live feed (data.json's source), as the relay's box does.
      const askedSource = url.searchParams.get("source");
      const source = halqah === "our-sheikh" && askedSource !== null && (askedSource === "live" || Object.hasOwn(SOURCES, askedSource)) ? askedSource : null;
      if (halqah === "our-sheikh" && named === "live" && strip === null) leader = "live";
      else if (halqah === "our-sheikh" && (strip !== null || named !== null)) {
        const sheikh = await api(env, "/v1/public/sheikh-stage");
        const known = (Array.isArray(sheikh.body?.leaders) ? sheikh.body.leaders : [])
          .find(l => l && l.key === (strip ?? named) && typeof l.name === "string" && l.name);
        if (!known) return new Response("Unknown leader", { status: 404, headers: { "cache-control": "no-store" } });
        leader = { heading: String(known.heading ?? ""), name: known.name, suffix: String(known.suffix ?? "") };
        if (strip !== null) return html(leaderStripPage(leader, url.searchParams.get("on") === "white" ? "white" : "black"), 0, STAGE);
      }
      // ?stage=<id> (&roll=0..1 for the Shajra): that stage drawn ahead of
      // time, so the relay has every picture ready and swaps it the moment
      // the stage changes (owner 2026-11-11: the stream's picture lagged).
      const want = url.searchParams.get("stage");
      // ?tall=1: the tall picture, 1080x1920, the two cards one above the other (owner 2026-12-10, phones).
      const tall = url.searchParams.get("tall") === "1";
      // ?fit=1: the live picture for a frame of any size (the apps, owner 2026-12-10: everyone sees the
      // stage YouTube shows). The page itself, at its own 1920x1080 in a frame scaled to fit, so it is
      // drawn exactly as the relay captures it; the rest of the address is the page's.
      if (url.searchParams.get("fit") === "1" && want === null) {
        const inner = new URLSearchParams(url.searchParams);
        inner.delete("fit");
        // The frame picks the shape from its box (owner 2026-12-10): the address names neither.
        inner.delete("tall");
        inner.set("halqah", halqah);
        return html(fitPage(site, `/broadcast?${inner}`), 0, FIT_FRAME);
      }
      if (want !== null) {
        const stage = previewStage(want);
        if (stage === undefined) return new Response("Unknown stage", { status: 404, headers: { "cache-control": "no-store" } });
        const now = await data(env, key);
        now.halqahs = now.halqahs.map(h => h.id === halqah ? { ...h, live: { kind: "zikr", title: "Preview", startedAt: "preview" }, stage } : h);
        const roll = Math.min(1, Math.max(0, Number(url.searchParams.get("roll")) || 0));
        return html(broadcastPage(site, now, halqah, { roll }, leader, source, tall), 0, STAGE);
      }
      return html(broadcastPage(site, await data(env, key), halqah, null, leader, source, tall), 0, STAGE);
    }
    if (url.pathname === "/method-of-zikr") return html(methodPage(site, others, { footer: !zikrInterface }), 3600);
    if (url.pathname === "/shajra") return html(shajraPage(site, others, { footer: !zikrInterface }), 3600);
    if (url.pathname !== "/" && url.pathname !== "/index.html") return Response.redirect(new URL("/", url).toString(), 302);
    if (zikrInterface) return html(zikrPage(site, others, await data(env, key, true)), 30, VIDEO_PERMISSIONS);
    const feed = env.LIVE_FEED_BASE ? { base: env.LIVE_FEED_BASE, key: env.LIVE_FEED_KEY ?? "" } : null;
    return html(homePage(site, others, await data(env, key), feed), 30);
  },
};
