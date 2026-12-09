// north-america.wajidali.us/admin (also /Admin): the North America - Evening Zikr Halqah's
// admin console on the website (owner 2026-11-19: "same theme but instead of enter name, use
// google or apple sign in or approve from computer ... similar controls like we have in Halqa
// ... daily and monthly reporting"). The app's simple Halqah page for admins, in the sites' own
// dark theme: start (and end) the Zikr, the Zikr times and what each plays by itself, People,
// and the Halqah's daily and monthly reports.
//
// Sign-in, never a password:
//   - Approve from the app: the page shows a code, the member approves it in the app (Halqah >
//     Approve a computer), and this Worker receives a session for that same account
//     (/v1/members/computer-link, the desktop app's sign-in).
//   - Google: Google Identity Services gives the page an ID token for the Web client
//     (GOOGLE_WEB_CLIENT_ID); the platform verifies it (/v1/members/session provider google).
//     https://north-america.wajidali.us is an Authorized JavaScript origin of it (owner 2026-11-19).
//   - Apple: Sign in with Apple JS in a popup for the Apple Services ID (APPLE_SERVICES_ID, domain
//     north-america.wajidali.us, return URL APPLE_REDIRECT_URI); its identity token goes to the
//     platform (/v1/members/session provider apple), which accepts that audience (APPLE_WEB_CLIENT_IDS).
// The session lives in an HttpOnly, Secure, SameSite=Strict cookie that the page's script never
// sees; every read and change goes through /admin/api/ to the platform with it, and the platform
// checks the member's role in the Halqah on every request.
import APP from "./app.client.txt";
import ADMIN_STYLE from "./app.css.txt";
import { esc, SKY_SCRIPT, STYLE } from "../layout.js";

/** The Halqah this console runs. */
export const HALQAH_ID = "north-america-evening-zikr";
const HALQAH_NAME = "North America - Evening Zikr";
/** The platform's Web OAuth client (GOOGLE_CLIENT_IDS); GOOGLE_WEB_CLIENT_ID overrides, "off" hides the button. */
export const GOOGLE_WEB_CLIENT_ID = "361266757599-qe8lut74c1nh5fgul0gsup9o9muve5hh.apps.googleusercontent.com";
const COOKIE = "__Host-di_na_admin";
/** The longest a browser keeps the cookie, whatever the platform's session allows. */
const COOKIE_MAX_SECONDS = 30 * 86_400;
const DEVICE_NAME = "North America admin website";

const GOOGLE_HOST = "https://accounts.google.com";
/** The Apple Services ID for Sign in with Apple on this page (owner 2026-11-19), and its return URL as
 *  registered with it: the console answers only at exactly this address (/Admin, /admin/ redirect here).
 *  APPLE_SERVICES_ID / APPLE_REDIRECT_URI override them; APPLE_SERVICES_ID "off" hides the button. */
export const APPLE_SERVICES_ID = "us.naqshbaniaowaisiah.web";
export const APPLE_REDIRECT_URI = "https://north-america.wajidali.us/admin";
/** The addresses the console is registered at with Google (an authorised JavaScript origin of the Web
 *  client) and with Apple (a domain and return URL of the Services ID). Elsewhere (northamericazikr.us
 *  until the owner registers it) that button is not offered: Google would draw nothing and Apple would
 *  refuse. ADMIN_GOOGLE_ORIGINS / ADMIN_APPLE_ORIGINS (comma-separated) name more. */
export const REGISTERED_ORIGINS = "https://north-america.wajidali.us";

const origins = value => String(value || REGISTERED_ORIGINS).split(",").map(o => o.trim().replace(/\/+$/, "").toLowerCase()).filter(Boolean);

function config(env, origin) {
  const here = String(origin).toLowerCase();
  const googleID = env.GOOGLE_WEB_CLIENT_ID === "off" ? "" : (env.GOOGLE_WEB_CLIENT_ID || GOOGLE_WEB_CLIENT_ID);
  const appleID = env.APPLE_SERVICES_ID === "off" ? "" : String(env.APPLE_SERVICES_ID || APPLE_SERVICES_ID).trim();
  const google = googleID && origins(env.ADMIN_GOOGLE_ORIGINS).includes(here) ? googleID : "";
  const apple = appleID && origins(env.ADMIN_APPLE_ORIGINS).includes(here) ? appleID : "";
  // Apple returns to the console at this very address (each address is registered with its own return URL).
  let appleRedirect = `${origin}/admin`;
  try { if (env.APPLE_REDIRECT_URI && new URL(env.APPLE_REDIRECT_URI).origin.toLowerCase() === here) appleRedirect = String(env.APPLE_REDIRECT_URI).trim(); } catch { /* keep this address */ }
  return { google, apple, appleRedirect };
}

/** True when the console at `to` offers every way of signing in that it offers at `from`. */
export function sameSignIn(env, from, to) {
  const a = config(env, from), b = config(env, to);
  return (!a.google || !!b.google) && (!a.apple || !!b.apple);
}

function headers({ google, apple }) {
  // Google's sign-in button and Apple's are the page's only outside scripts.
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
    // Google's and Apple's sign-in windows talk back to this page.
    "cross-origin-opener-policy": google || apple ? "same-origin-allow-popups" : "same-origin",
    "x-robots-tag": "noindex, nofollow",
    "content-security-policy": [
      "default-src 'none'", `script-src ${scripts.join(" ")}`,
      `style-src 'self' https://fonts.googleapis.com${google ? ` ${GOOGLE_HOST}/gsi/style` : ""}`,
      // Google's button sizes its own frame.
      "style-src-attr 'unsafe-inline'",
      "font-src https://fonts.gstatic.com", "img-src 'self' data: https://i.ytimg.com", `connect-src ${connect.join(" ")}`,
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

/** The routes the console may reach, all within this one Halqah (and the member's own name). */
const ROUTES = [
  { path: /^me$/, methods: ["GET"], to: () => "/v1/members/me" },
  { path: /^group$/, methods: ["GET"], to: () => `/v1/groups/${HALQAH_ID}` },
  { path: /^live$/, methods: ["POST"], to: () => `/v1/groups/${HALQAH_ID}/live` },
  { path: /^recordings$/, methods: ["GET"], to: () => `/v1/groups/${HALQAH_ID}/recordings` },
  { path: /^zikr\/([A-Za-z0-9:_-]{1,80})$/, methods: ["PUT", "DELETE"], to: m => `/v1/groups/${HALQAH_ID}/zikr/${m[1]}` },
  { path: /^people$/, methods: ["GET", "POST"], to: () => `/v1/groups/${HALQAH_ID}/people` },
  { path: /^people\/([A-Za-z0-9:_-]{1,80})$/, methods: ["PUT", "DELETE"], to: m => `/v1/groups/${HALQAH_ID}/people/${m[1]}` },
  { path: /^invitations\/([A-Za-z0-9:_-]{1,80})$/, methods: ["DELETE"], to: m => `/v1/groups/${HALQAH_ID}/invitations/${m[1]}` },
  { path: /^activity\/(daily|monthly)$/, methods: ["GET"], to: m => `/v1/groups/${HALQAH_ID}/activity/${m[1]}`, query: ["date", "month", "tz"] },
];

const page = ({ google, apple, appleRedirect }) => `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>Admin · ${HALQAH_NAME}</title><meta name="robots" content="noindex,nofollow"><meta name="theme-color" content="#04150f">
<link rel="icon" href="/logo.webp" type="image/webp">
<link rel="preconnect" href="https://fonts.googleapis.com"><link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Cormorant+Garamond:wght@500;600;700&family=Inter:wght@400;500;600&display=swap">
<link rel="stylesheet" href="/admin/app.css"></head>
<body>
<div class="aurora"></div><canvas id="sky" aria-hidden="true"></canvas>
<svg class="pattern" viewBox="0 0 640 640" aria-hidden="true"><defs><pattern id="p" width="40" height="40" patternUnits="userSpaceOnUse">
<path d="M20 2 26 14 38 20 26 26 20 38 14 26 2 20 14 14Z" fill="none" stroke="#d9b56a" stroke-width=".8"/>
<rect x="11" y="11" width="18" height="18" fill="none" stroke="#d9b56a" stroke-width=".6" transform="rotate(45 20 20)"/></pattern></defs>
<rect width="640" height="640" fill="url(#p)"/></svg>
<a class="skip" href="#main">Skip to the console</a>
<div id="app" data-halqah="${HALQAH_NAME}" data-google="${esc(google)}" data-apple="${esc(apple)}" data-apple-redirect="${esc(appleRedirect)}">
<main id="main" class="wrap boot" tabindex="-1"><div class="emblem big"><span></span><img src="/seal.webp" alt="" width="560" height="560"></div><p class="quiet">Opening the admin console…</p></main></div>
<script src="/admin/app.js" defer></script>
</body></html>`;

/** Every request to /admin on north-america. */
export async function adminRequest(request, env) {
  const url = new URL(request.url);
  const path = url.pathname;
  const cfg = config(env, url.origin);
  const head = headers(cfg);
  const json = (status, body, extra = {}) => respond(JSON.stringify(body), "application/json; charset=utf-8", status, head, extra);

  if (/^\/admin\/?$/i.test(path)) {
    if (request.method !== "GET" && request.method !== "HEAD") return respond("Method not allowed", "text/plain; charset=utf-8", 405, head);
    // One address for the console (Sign in with Apple returns to exactly it): /Admin, /ADMIN and /admin/ come here.
    if (path !== "/admin") {
      const to = new URL(url); to.pathname = "/admin";
      return new Response(null, { status: 302, headers: { location: to.toString(), "cache-control": "no-store", "x-robots-tag": "noindex, nofollow" } });
    }
    return respond(page(cfg), "text/html; charset=utf-8", 200, head);
  }
  if (path === "/admin/app.js") return respond(SKY_SCRIPT + "\n" + APP, "text/javascript; charset=utf-8", 200, head, { "cache-control": "no-cache" });
  if (path === "/admin/app.css") return respond(STYLE + "\n" + ADMIN_STYLE, "text/css; charset=utf-8", 200, head, { "cache-control": "no-cache" });

  const isAuth = path.startsWith("/admin/auth/"), isAPI = path.startsWith("/admin/api/");
  if (!isAuth && !isAPI) return respond("Not found", "text/plain; charset=utf-8", 404, head);

  // Changes come only from this page's own script: a header no other site can send without
  // asking first, and (with SameSite=Strict) a second guard against forged requests.
  if (request.method !== "GET") {
    const origin = request.headers.get("origin");
    if (request.headers.get("x-admin") !== "1" || (origin && origin !== url.origin)) return json(403, { error: "Not allowed" });
  }

  if (isAuth) {
    if (request.method !== "POST") return json(405, { error: "Not allowed" });
    const step = path.slice("/admin/auth/".length);
    const text = await request.text();
    if (text.length > 8_000) return json(413, { error: "Too large" });
    let input = {};
    try { input = text ? JSON.parse(text) : {}; } catch { return json(400, { error: "Invalid request" }); }
    if (!input || typeof input !== "object" || Array.isArray(input)) return json(400, { error: "Invalid request" });

    // Approve from the app: a code to show, then waiting for the member to approve it.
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
    // Google and Apple: the platform verifies the identity token.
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

  // /admin/api/: the Halqah's own routes on the platform, with the cookie's session.
  const token = tokenOf(request);
  if (!token) return json(401, { error: "Sign in" });
  const rest = path.slice("/admin/api/".length);
  const auth = { authorization: `Bearer ${token}` };
  // Who is signed in, and whether they run this Halqah.
  if (rest === "session" && request.method === "GET") {
    const [me, group] = await Promise.all([
      platform(env, request, "/v1/members/me", { headers: auth }),
      platform(env, request, `/v1/groups/${HALQAH_ID}`, { headers: auth }),
    ]);
    if (me.status === 401 || group.status === 401) return json(401, { error: "Sign in" }, { "set-cookie": clearCookie() });
    const who = await readJSON(me) ?? {}, detail = group.ok ? await readJSON(group) : null;
    if (!group.ok && group.status !== 404 && group.status !== 403) return json(503, { error: "Please try again." });
    return json(200, { name: typeof who.displayName === "string" ? who.displayName : null, admin: detail?.canManage === true,
      halqah: detail?.group?.name ?? HALQAH_NAME });
  }
  const route = ROUTES.map(r => ({ r, m: r.path.exec(rest) })).find(x => x.m);
  if (!route) return json(404, { error: "Not found" });
  if (!route.r.methods.includes(request.method)) return json(405, { error: "Not allowed" });
  const query = new URLSearchParams();
  for (const key of route.r.query ?? []) {
    const value = url.searchParams.get(key);
    if (value !== null && value.length <= 64) query.set(key, value);
  }
  const init = { method: request.method, headers: { ...auth } };
  if (request.method === "PUT" || request.method === "POST") {
    const text = await request.text();
    if (text.length > 20_000) return json(413, { error: "Too large" });
    init.headers["content-type"] = "application/json";
    init.body = text || "{}";
  }
  const search = query.toString();
  const target = route.r.to(route.m) + (search ? `?${search}` : "");
  let answer;
  try { answer = await platform(env, request, target, init); } catch { return json(502, { error: "Please try again." }); }
  // A session that ended or lost its access signs the page out.
  const extra = answer.status === 401 ? { "set-cookie": clearCookie() } : {};
  if (answer.status === 204) return new Response(null, { status: 204, headers: { "cache-control": "no-store", ...head, ...extra } });
  const body = await answer.text();
  return respond(body, answer.headers.get("content-type") ?? "application/json; charset=utf-8", answer.status, head, extra);
}
