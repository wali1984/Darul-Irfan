// markaz.wajidali.us: the Silsila Markaz's console (owner 2026-12-04). Its first part is the
// review of the Silsila's texts: reviewers read them and propose corrections, the Markaz's
// approvers decide, and what is approved is published to the apps. Nothing here is public.
//
// Sign-in, never a password (the same three ways as north-america./admin):
//   - Approve from the app: the page shows a code, the member approves it in the app (Halqah >
//     Approve a computer), and this Worker receives a session for that same account.
//   - Google and Apple, once this address is registered with them: MARKAZ_GOOGLE_CLIENT_ID (the
//     platform's Web OAuth client, with https://markaz.wajidali.us as an authorised JavaScript
//     origin) and MARKAZ_APPLE_SERVICES_ID + MARKAZ_APPLE_REDIRECT_URI. Unset, their buttons are
//     not shown.
// The session lives in an HttpOnly, Secure, SameSite=Strict cookie the page's script never sees.
// Every read and change goes through /api/ to the platform's /v1/console/ routes with it, and
// the platform checks the member's role on every request.
import APP from "./app.client.txt";
import CONSOLE_STYLE from "./app.css.txt";
import { esc, STYLE } from "../layout.js";

const COOKIE = "__Host-di_markaz";
const COOKIE_MAX_SECONDS = 30 * 86_400;
const DEVICE_NAME = "Markaz console";
const GOOGLE_HOST = "https://accounts.google.com";
/** Where the Markaz's reports live (their own sign-in, for now). */
const REPORTS = "https://reporting.wajidali.us";

function config(env) {
  const google = String(env.MARKAZ_GOOGLE_CLIENT_ID ?? "").trim();
  const apple = String(env.MARKAZ_APPLE_SERVICES_ID ?? "").trim();
  return { google: google === "off" ? "" : google, apple: apple === "off" ? "" : apple, appleRedirect: String(env.MARKAZ_APPLE_REDIRECT_URI ?? "").trim() };
}

function headers({ google, apple }) {
  const scripts = ["'self'", google ? `${GOOGLE_HOST}/gsi/client` : "", apple ? "https://appleid.cdn-apple.com" : ""].filter(Boolean);
  const frames = [google ? `${GOOGLE_HOST}/gsi/` : "", apple ? "https://appleid.apple.com" : ""].filter(Boolean);
  const connect = ["'self'", google ? `${GOOGLE_HOST}/gsi/` : "", apple ? "https://appleid.apple.com" : ""].filter(Boolean);
  return {
    "x-content-type-options": "nosniff",
    "x-frame-options": "DENY",
    // Google draws its button only when the frame is asked for from a registered address, which it reads
    // from the referrer: so with Google on, this page's origin (never its path) goes with outside requests.
    "referrer-policy": google ? "strict-origin" : "no-referrer",
    "strict-transport-security": "max-age=31536000; includeSubDomains",
    "permissions-policy": "camera=(), microphone=(), geolocation=(), payment=(), usb=()",
    "cross-origin-opener-policy": google || apple ? "same-origin-allow-popups" : "same-origin",
    "x-robots-tag": "noindex, nofollow",
    "content-security-policy": [
      "default-src 'none'", `script-src ${scripts.join(" ")}`,
      `style-src 'self' https://fonts.googleapis.com${google ? ` ${GOOGLE_HOST}/gsi/style` : ""}`,
      "style-src-attr 'unsafe-inline'",
      "font-src 'self' https://fonts.gstatic.com", "img-src 'self' data:", `connect-src ${connect.join(" ")}`,
      ...(frames.length ? [`frame-src ${frames.join(" ")}`] : []),
      "base-uri 'none'", "form-action 'self'", "frame-ancestors 'none'",
    ].join("; "),
  };
}

const respond = (body, type, status, head, extra = {}) =>
  new Response(body, { status, headers: { "content-type": type, "cache-control": "no-store", ...head, ...extra } });

function tokenOf(request) {
  const match = new RegExp(`(?:^|;\\s*)${COOKIE}=([0-9a-f]{64})`).exec(request.headers.get("cookie") ?? "");
  return match ? match[1] : null;
}
const setCookie = (token, seconds) => `${COOKIE}=${token}; Path=/; Max-Age=${seconds}; HttpOnly; Secure; SameSite=Strict`;
const clearCookie = () => `${COOKIE}=; Path=/; Max-Age=0; HttpOnly; Secure; SameSite=Strict`;
function cookieSeconds(expiresAt) {
  const left = Math.floor((Date.parse(expiresAt) - Date.now()) / 1000);
  return Number.isFinite(left) ? Math.min(COOKIE_MAX_SECONDS, Math.max(60, left)) : 86_400;
}

async function platform(env, request, path, init = {}) {
  const head = new Headers({ accept: "application/json", ...(init.headers ?? {}) });
  // The platform's rate limits count each person, not this Worker.
  const ip = request.headers.get("cf-connecting-ip");
  if (ip) head.set("cf-connecting-ip", ip);
  return env.API.fetch(new Request(`https://platform${path}`, { ...init, headers: head }));
}
const readJSON = response => response.json().catch(() => null);

/** The console's routes on the platform: /api/<route> is /v1/console/<route>. */
const ROUTES = [
  { path: /^(access|works|chunk|state|progress|history|revisions)$/, methods: ["GET"] },
  { path: /^edits$/, methods: ["GET", "POST"] },
  { path: /^edits\/ce-[0-9a-f]{16}$/, methods: ["POST"] },
  { path: /^(checks|publish)$/, methods: ["POST"] },
  { path: /^people$/, methods: ["GET", "POST"] },
  { path: /^people\/search$/, methods: ["GET"] },
  { path: /^people\/cr-[0-9a-f]{16}$/, methods: ["DELETE"] },
  { path: /^settings$/, methods: ["PUT"] },
  // Who is offered the full app beside the Phase 1 app (the app's admins' list).
  { path: /^full-app$/, methods: ["GET", "POST"] },
  { path: /^full-app\/fa-[0-9a-f]{16}$/, methods: ["DELETE"] },
  // The pools (lists of ayat, narrations and sayings the apps show).
  { path: /^pools$/, methods: ["GET", "POST"] },
  { path: /^pools\/lookup$/, methods: ["GET"] },
  { path: /^pools\/[a-z0-9][a-z0-9-]{0,39}$/, methods: ["GET"] },
  { path: /^pools\/[a-z0-9][a-z0-9-]{0,39}\/texts$/, methods: ["GET"] },
  { path: /^pools\/[a-z0-9][a-z0-9-]{0,39}\/items$/, methods: ["POST"] },
  { path: /^pools\/[a-z0-9][a-z0-9-]{0,39}\/items\/pi-[0-9a-f]{16}$/, methods: ["POST"] },
];
const QUERY = ["work", "chunk", "key", "status", "mine", "before", "q", "kind", "ref", "book", "number", "ids"];

const page = ({ google, apple, appleRedirect }) => `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>Silsila Markaz · Console</title><meta name="robots" content="noindex,nofollow"><meta name="theme-color" content="#04150f">
<link rel="icon" href="/logo.webp" type="image/webp">
<link rel="preconnect" href="https://fonts.googleapis.com"><link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Cormorant+Garamond:wght@500;600;700&family=Inter:wght@400;500;600&family=Noto+Nastaliq+Urdu:wght@400;600&family=Noto+Naskh+Arabic:wght@400;600&display=swap">
<link rel="stylesheet" href="/app.css"></head>
<body>
<div class="aurora"></div>
<a class="skip" href="#main">Skip to the console</a>
<div id="app" data-google="${esc(google)}" data-apple="${esc(apple)}" data-apple-redirect="${esc(appleRedirect)}" data-reports="${esc(REPORTS)}">
<main id="main" class="wrap boot" tabindex="-1"><div class="emblem big"><span></span><img src="/seal.webp" alt="" width="560" height="560"></div><p class="quiet">Opening the console…</p></main></div>
<script src="/app.js" defer></script>
</body></html>`;

/** Every request to the console's host. `assets` = { logo, seal, quranFace }. */
export async function markazRequest(request, env, assets) {
  const url = new URL(request.url);
  const path = url.pathname;
  const cfg = config(env);
  const head = headers(cfg);
  const json = (status, body, extra = {}) => respond(JSON.stringify(body), "application/json; charset=utf-8", status, head, extra);
  const file = (body, type, age) => new Response(body, { headers: { "content-type": type, "cache-control": `public, max-age=${age}`, "x-content-type-options": "nosniff" } });

  if (path === "/" || path === "/index.html") {
    if (request.method !== "GET" && request.method !== "HEAD") return respond("Method not allowed", "text/plain; charset=utf-8", 405, head);
    return respond(page(cfg), "text/html; charset=utf-8", 200, head);
  }
  if (path === "/app.js") return respond(APP, "text/javascript; charset=utf-8", 200, head, { "cache-control": "no-cache" });
  if (path === "/app.css") return respond(STYLE + "\n" + CONSOLE_STYLE, "text/css; charset=utf-8", 200, head, { "cache-control": "no-cache" });
  if (path === "/logo.webp") return file(assets.logo, "image/webp", 604800);
  if (path === "/seal.webp") return file(assets.seal, "image/webp", 604800);
  if (path === "/fonts/indopak-quran.woff2") return file(assets.quranFace, "font/woff2", 31536000);
  if (path === "/robots.txt") return respond("User-agent: *\nDisallow: /\n", "text/plain; charset=utf-8", 200, head);

  const isAuth = path.startsWith("/auth/"), isAPI = path.startsWith("/api/");
  if (!isAuth && !isAPI) return respond("Not found", "text/plain; charset=utf-8", 404, head);

  // Changes come only from this page's own script: a header no other site can send without
  // asking first, and (with SameSite=Strict) a second guard against forged requests.
  if (request.method !== "GET") {
    const origin = request.headers.get("origin");
    if (request.headers.get("x-markaz") !== "1" || (origin && origin !== url.origin)) return json(403, { error: "Not allowed" });
  }

  if (isAuth) {
    if (request.method !== "POST") return json(405, { error: "Not allowed" });
    const step = path.slice("/auth/".length);
    const text = await request.text();
    if (text.length > 8_000) return json(413, { error: "Too large" });
    let input = {};
    try { input = text ? JSON.parse(text) : {}; } catch { return json(400, { error: "Invalid request" }); }
    if (!input || typeof input !== "object" || Array.isArray(input)) return json(400, { error: "Invalid request" });

    if (step === "start") {
      const ua = request.headers.get("user-agent") ?? "";
      const answer = await platform(env, request, "/v1/members/computer-link", { method: "POST", headers: { "content-type": "application/json" },
        body: JSON.stringify({ deviceName: DEVICE_NAME, platform: /Mac|iPhone|iPad|iPod/.test(ua) ? "macos" : "windows" }) });
      const body = await readJSON(answer);
      if (answer.status !== 201 || !body?.code) return json(answer.status === 429 ? 429 : 503, { error: answer.status === 429 ? "Too many tries. Wait a little and try again." : "Sign-in is unavailable. Try again in a moment." });
      return json(200, { code: body.code, pollToken: body.pollToken, expiresAt: body.expiresAt, pollInterval: body.pollInterval ?? 3 });
    }
    if (step === "poll") {
      const pollToken = typeof input.pollToken === "string" && /^[0-9a-f]{64}$/.test(input.pollToken) ? input.pollToken : "";
      if (!pollToken) return json(400, { error: "Invalid request" });
      const answer = await platform(env, request, "/v1/members/computer-link/poll",
        { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ pollToken }) });
      const body = await readJSON(answer) ?? {};
      if (body.status === "approved" && /^[0-9a-f]{64}$/.test(body.token ?? "")) {
        // The token never reaches the page's script.
        return json(200, { status: "approved" }, { "set-cookie": setCookie(body.token, cookieSeconds(body.expiresAt)) });
      }
      if (answer.status === 429) return json(429, { status: "pending" });
      return json(200, { status: body.status === "pending" ? "pending" : "expired" });
    }
    if (step === "google" || step === "apple") {
      if (step === "google" && !cfg.google) return json(404, { error: "Not found" });
      if (step === "apple" && !cfg.apple) return json(404, { error: "Not found" });
      const token = typeof input.credential === "string" ? input.credential.trim() : "";
      if (!token || token.length > 4_000) return json(400, { error: "Invalid request" });
      const name = typeof input.name === "string" ? input.name.replace(/[<>\u0000-\u001f]/g, "").trim().slice(0, 80) : "";
      const session = step === "google" ? { provider: "google", idToken: token } : { provider: "apple", identityToken: token, ...(name ? { displayName: name } : {}) };
      const answer = await platform(env, request, "/v1/members/session",
        { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(session) });
      const body = await readJSON(answer) ?? {};
      if (answer.status === 201 && /^[0-9a-f]{64}$/.test(body.token ?? "")) {
        return json(200, { ok: true }, { "set-cookie": setCookie(body.token, cookieSeconds(body.expiresAt)) });
      }
      return json(answer.status === 429 ? 429 : answer.status === 503 ? 503 : 401,
        { error: answer.status === 429 ? "Too many tries. Wait a little and try again." : typeof body.error === "string" ? body.error : "Sign-in failed. Try again." });
    }
    if (step === "signout") {
      const token = tokenOf(request);
      if (token) {
        await platform(env, request, "/v1/members/signout", { method: "POST", headers: { authorization: `Bearer ${token}`, "content-type": "application/json" }, body: "{}" })
          .catch(() => null);
      }
      return json(200, { ok: true }, { "set-cookie": clearCookie() });
    }
    return json(404, { error: "Not found" });
  }

  const token = tokenOf(request);
  if (!token) return json(401, { error: "Sign in" });
  const rest = path.slice("/api/".length);
  const route = ROUTES.find(item => item.path.test(rest));
  if (!route) return json(404, { error: "Not found" });
  if (!route.methods.includes(request.method)) return json(405, { error: "Not allowed" });
  const query = new URLSearchParams();
  for (const key of QUERY) {
    const value = url.searchParams.get(key);
    if (value !== null && value.length <= 200) query.set(key, value);
  }
  const init = { method: request.method, headers: { authorization: `Bearer ${token}` } };
  if (request.method === "PUT" || request.method === "POST") {
    const text = await request.text();
    if (text.length > 250_000) return json(413, { error: "Too large" });
    init.headers["content-type"] = "application/json";
    init.body = text || "{}";
  }
  const search = query.toString();
  let answer;
  try { answer = await platform(env, request, `/v1/console/${rest}${search ? `?${search}` : ""}`, init); } catch { return json(502, { error: "Please try again." }); }
  // A session that ended signs the page out.
  const extra = answer.status === 401 ? { "set-cookie": clearCookie() } : {};
  if (answer.status === 204) return new Response(null, { status: 204, headers: { "cache-control": "no-store", ...head, ...extra } });
  return respond(answer.body, answer.headers.get("content-type") ?? "application/json; charset=utf-8", answer.status, head, extra);
}
