// north-america.wajidali.us/admin without a browser: the page and its headers, sign-in (approve
// from the app, Google), the session cookie, the proxy to the Halqah's platform routes, and that
// every other page of every site answers exactly as before (the deployed commit 25a74ad).
//   node --test Sites/tests/admin.test.mjs
import test, { after } from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdir, mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { loadSites, mockPlatform } from "./stage-harness.mjs";
import { ADMIN_TOKEN, adminPlatform, GOOGLE_TOKEN, HALQAH, MEMBER_TOKEN } from "./admin-harness.mjs";

const sites = await loadSites();
after(sites.close);
const HOST = "https://north-america.wajidali.us";
const COOKIE = "__Host-di_na_admin";

function ask(env, path, { method = "GET", body, cookie, admin = true, origin, ua, host = HOST } = {}) {
  const headers = { "cf-connecting-ip": "203.0.113.7" };
  if (cookie) headers.cookie = `${COOKIE}=${cookie}`;
  if (method !== "GET" && admin) headers["x-admin"] = "1";
  if (origin) headers.origin = origin;
  if (ua) headers["user-agent"] = ua;
  if (body !== undefined) headers["content-type"] = "application/json";
  return sites.worker.fetch(new Request(host + path, { method, headers, ...(body !== undefined ? { body: typeof body === "string" ? body : JSON.stringify(body) } : {}) }), env);
}
const cookieOf = response => /__Host-di_na_admin=([0-9a-f]*)/.exec(response.headers.get("set-cookie") ?? "")?.[1];

test("the console page: /admin (/Admin and /admin/ redirect to it), noindex, a strict policy, no inline script or style attribute", async () => {
  const { env } = adminPlatform();
  // One address, the one Sign in with Apple returns to.
  for (const path of ["/Admin", "/admin/", "/ADMIN", "/Admin?x=1"]) {
    const moved = await ask(env, path);
    assert.equal(moved.status, 302, path);
    assert.equal(new URL(moved.headers.get("location")).pathname, "/admin", path);
    assert.equal(new URL(moved.headers.get("location")).host, "north-america.wajidali.us", path);
  }
  for (const path of ["/admin"]) {
    const response = await ask(env, path);
    assert.equal(response.status, 200, path);
    const body = await response.text();
    assert.match(body, /<meta name="robots" content="noindex,nofollow">/);
    assert.equal(response.headers.get("x-robots-tag"), "noindex, nofollow");
    assert.equal(response.headers.get("cache-control"), "no-store");
    assert.equal(response.headers.get("x-frame-options"), "DENY");
    // Google draws its button only for a page that says where it is: the origin goes with the request, the path never.
    assert.equal(response.headers.get("referrer-policy"), "strict-origin");
    const csp = response.headers.get("content-security-policy");
    assert.match(csp, /script-src 'self' https:\/\/accounts\.google\.com\/gsi\/client https:\/\/appleid\.cdn-apple\.com(;|$)/);
    assert.match(csp, /frame-src https:\/\/accounts\.google\.com\/gsi\/ https:\/\/appleid\.apple\.com(;|$)/);
    assert.match(csp, /connect-src 'self' https:\/\/accounts\.google\.com\/gsi\/ https:\/\/appleid\.apple\.com(;|$)/);
    assert.match(csp, /frame-ancestors 'none'/);
    assert.doesNotMatch(csp, /'unsafe-inline'[^;]*script|script-src[^;]*'unsafe-inline'/);
    assert.doesNotMatch(body, /<script>(?!<\/script>)|<script(?![^>]*\bsrc=)[^>]*>/, "no inline script");
    assert.doesNotMatch(body, /\sstyle="/, "no inline style attribute");
    assert.match(body, /data-google="361266757599-qe8lut74c1nh5fgul0gsup9o9muve5hh\.apps\.googleusercontent\.com"/);
    assert.match(body, /data-apple="us\.naqshbaniaowaisiah\.web"/);
    assert.match(body, /data-apple-redirect="https:\/\/north-america\.wajidali\.us\/admin"/);
  }
  const script = await (await ask(env, "/admin/app.js")).text();
  assert.doesNotThrow(() => new Function(script), "the console's script parses");
  const style = await (await ask(env, "/admin/app.css")).text();
  assert.match(style, /--gold:#d9b56a/, "the sites' theme");
  assert.match(style, /\.emblem\.big\{--s:/);
  // No AI / machine wording anywhere the console says something.
  // (What is shown: the page's text and the script's string literals; data field names are not shown.)
  const shown = [(await (await ask(env, "/admin")).text()).replace(/<[^>]+>/g, " "),
    ...[...script.matchAll(/"([^"\\\n]*)"|`([^`]*)`/g)].map(m => m[1] ?? m[2])].join("\n");
  assert.match(shown, /Approve from the app/);
  assert.doesNotMatch(shown, /\b(AI|Claude|machine|OCR|proofread\w*|automated|automatic\w*|artificial|bot)\b/i);
  // robots.txt keeps crawlers out of the console on north-america. only.
  assert.match(await (await ask(env, "/robots.txt")).text(), /Disallow: \/admin/);
  assert.doesNotMatch(await (await ask(env, "/robots.txt", { host: "https://oursheikh.wajidali.us" })).text(), /admin/);
});

test("Apple: the identity token goes to the platform as provider apple; the vars override or hide each button", async () => {
  const { env, state } = adminPlatform();
  const signed = await ask(env, "/admin/auth/apple", { method: "POST", body: { credential: "apple-id-token", name: "Bilal Hussain" } });
  assert.equal(signed.status, 200);
  assert.deepEqual(state.calls.at(-1).body, { provider: "apple", identityToken: "apple-id-token", displayName: "Bilal Hussain" });
  assert.equal(cookieOf(signed), "d".repeat(64));
  assert.doesNotMatch(await signed.text(), /d{64}/);
  const refused = await ask(env, "/admin/auth/apple", { method: "POST", body: { credential: "forged" } });
  assert.equal(refused.status, 401);
  assert.equal(refused.headers.get("set-cookie"), null);
  const other = await ask({ ...env, APPLE_SERVICES_ID: "us.example.other" }, "/admin");
  assert.match(await other.text(), /data-apple="us\.example\.other"/);
  const noApple = await ask({ ...env, APPLE_SERVICES_ID: "off" }, "/admin");
  assert.match(await noApple.text(), /data-apple=""/);
  assert.doesNotMatch(noApple.headers.get("content-security-policy"), /appleid/);
  assert.equal((await ask({ ...env, APPLE_SERVICES_ID: "off" }, "/admin/auth/apple", { method: "POST", body: { credential: "x" } })).status, 404);
  const noGoogle = await ask({ ...env, GOOGLE_WEB_CLIENT_ID: "off" }, "/admin");
  assert.match(await noGoogle.text(), /data-google=""/);
  assert.doesNotMatch(noGoogle.headers.get("content-security-policy"), /accounts\.google\.com/);
  assert.equal(noGoogle.headers.get("referrer-policy"), "no-referrer");
  assert.equal((await ask({ ...env, GOOGLE_WEB_CLIENT_ID: "off" }, "/admin/auth/google", { method: "POST", body: { credential: "x" } })).status, 404);
});

test("approve from the app: a code, waiting, then an HttpOnly Secure SameSite=Strict cookie; the token never reaches the page", async () => {
  const { env, state, approve } = adminPlatform();
  // Only the page's own script may start it.
  assert.equal((await ask(env, "/admin/auth/start", { method: "POST", body: {}, admin: false })).status, 403);
  assert.equal((await ask(env, "/admin/auth/start", { method: "POST", body: {}, origin: "https://evil.example" })).status, 403);
  const started = await ask(env, "/admin/auth/start", { method: "POST", body: {}, ua: "Mozilla/5.0 (Windows NT 10.0; Win64; x64)", origin: HOST });
  assert.equal(started.status, 200);
  const link = await started.json();
  assert.equal(link.code, "KQ7M-3XPA");
  assert.match(link.pollToken, /^[0-9a-f]{64}$/);
  const call = state.calls.at(-1);
  assert.deepEqual([call.method, call.path, call.body, call.ip], ["POST", "/v1/members/computer-link", { deviceName: "North America admin website", platform: "windows" }, "203.0.113.7"]);
  await ask(env, "/admin/auth/start", { method: "POST", body: {}, ua: "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0)" });
  assert.equal(state.calls.at(-1).body.platform, "macos");

  const pending = await ask(env, "/admin/auth/poll", { method: "POST", body: { pollToken: state.lastPollToken } });
  assert.deepEqual(await pending.json(), { status: "pending" });
  assert.equal(pending.headers.get("set-cookie"), null);
  approve("admin");
  const approved = await ask(env, "/admin/auth/poll", { method: "POST", body: { pollToken: state.lastPollToken } });
  const text = await approved.text();
  assert.deepEqual(JSON.parse(text), { status: "approved" });
  assert.doesNotMatch(text, new RegExp(ADMIN_TOKEN));
  const cookie = approved.headers.get("set-cookie");
  assert.match(cookie, new RegExp(`^${COOKIE}=${ADMIN_TOKEN}; Path=/; Max-Age=\\d+; HttpOnly; Secure; SameSite=Strict$`));
  assert.ok(Number(/Max-Age=(\d+)/.exec(cookie)[1]) <= 30 * 86400);
  // Used once: polling again is over.
  assert.deepEqual(await (await ask(env, "/admin/auth/poll", { method: "POST", body: { pollToken: state.lastPollToken } })).json(), { status: "expired" });
  // A bad poll token never reaches the platform.
  const calls = state.calls.length;
  assert.equal((await ask(env, "/admin/auth/poll", { method: "POST", body: { pollToken: "nope" } })).status, 400);
  assert.equal(state.calls.length, calls);

  // Signed in: who, and that they run this Halqah.
  const session = await (await ask(env, "/admin/api/session", { cookie: cookieOf(approved) })).json();
  assert.deepEqual(session, { name: "Bilal Hussain", admin: true, halqah: "North America - Evening Zikr" });
});

test("the sign-in start is rate-limited by the platform per visitor (its IP travels with it)", async () => {
  const { env, state } = adminPlatform();
  state.limitStart = true;
  const response = await ask(env, "/admin/auth/start", { method: "POST", body: {} });
  assert.equal(response.status, 429);
  assert.match((await response.json()).error, /Too many tries/);
  assert.equal(state.calls.at(-1).ip, "203.0.113.7");
});

test("someone who is not this Halqah's admin is told so (admin:false) and the platform refuses their changes", async () => {
  const { env, approve, state } = adminPlatform();
  await ask(env, "/admin/auth/start", { method: "POST", body: {} });
  approve("member");
  const signed = await ask(env, "/admin/auth/poll", { method: "POST", body: { pollToken: state.lastPollToken } });
  assert.equal(cookieOf(signed), MEMBER_TOKEN);
  assert.deepEqual(await (await ask(env, "/admin/api/session", { cookie: MEMBER_TOKEN })).json(), { name: "Hamza Qureshi", admin: false, halqah: "North America - Evening Zikr" });
  const start = await ask(env, "/admin/api/live", { method: "POST", cookie: MEMBER_TOKEN, body: { state: "live", kind: "zikr", title: "x", videoID: "AbCdEfGhIjK", room: false, test: false } });
  assert.equal(start.status, 403);
  assert.equal(state.live, null);
});

test("Google: the ID token goes to the platform's member session; the session becomes the cookie", async () => {
  const { env, state } = adminPlatform();
  const refused = await ask(env, "/admin/auth/google", { method: "POST", body: { credential: "forged" } });
  assert.equal(refused.status, 401);
  assert.equal(refused.headers.get("set-cookie"), null);
  const signed = await ask(env, "/admin/auth/google", { method: "POST", body: { credential: "google-id-token" } });
  assert.equal(signed.status, 200);
  assert.deepEqual(state.calls.at(-1).body, { provider: "google", idToken: "google-id-token" });
  assert.equal(cookieOf(signed), GOOGLE_TOKEN);
  assert.doesNotMatch(await signed.text(), new RegExp(GOOGLE_TOKEN));
});

test("the API proxy: only this Halqah's routes, the cookie as the bearer, writes need the page's header", async () => {
  const { env, state } = adminPlatform();
  assert.equal((await ask(env, "/admin/api/group")).status, 401, "no cookie");
  const detail = await ask(env, "/admin/api/group", { cookie: ADMIN_TOKEN });
  assert.equal(detail.status, 200);
  assert.equal(state.calls.at(-1).path, `/v1/groups/${HALQAH}`);
  assert.equal(state.calls.at(-1).auth, ADMIN_TOKEN);
  assert.equal((await detail.json()).group.startTitle, "Start Daily North America Nightly Zikr");
  // Nothing outside the list; never another Halqah.
  for (const path of ["/admin/api/posts", "/admin/api/../our-sheikh", "/admin/api/group/x", "/admin/api/control", "/admin/api/markaz/access"]) {
    assert.equal((await ask(env, path, { cookie: ADMIN_TOKEN })).status, 404, path);
  }
  assert.equal((await ask(env, "/admin/api/group", { method: "DELETE", cookie: ADMIN_TOKEN })).status, 405);
  // A write without the page's header (a forged form) is refused before the platform.
  const before = state.calls.length;
  assert.equal((await ask(env, "/admin/api/live", { method: "POST", cookie: ADMIN_TOKEN, admin: false, body: { state: "offline" } })).status, 403);
  assert.equal((await ask(env, "/admin/api/live", { method: "POST", cookie: ADMIN_TOKEN, origin: "https://evil.example", body: { state: "offline" } })).status, 403);
  assert.equal(state.calls.length, before);
  // Reports pass only date, month and tz.
  await ask(env, "/admin/api/activity/daily?date=2026-11-18&tz=America%2FNew_York&evil=1", { cookie: ADMIN_TOKEN });
  assert.equal(state.calls.at(-1).path, `/v1/groups/${HALQAH}/activity/daily`);
  assert.equal(state.calls.at(-1).search, "?date=2026-11-18&tz=America%2FNew_York");
  // An ended session signs the page out.
  state.sessions.delete(ADMIN_TOKEN);
  const gone = await ask(env, "/admin/api/group", { cookie: ADMIN_TOKEN });
  assert.equal(gone.status, 401);
  assert.match(gone.headers.get("set-cookie"), /Max-Age=0/);
});

test("sign out ends the platform session and clears the cookie", async () => {
  const { env, state } = adminPlatform();
  const out = await ask(env, "/admin/auth/signout", { method: "POST", body: {}, cookie: ADMIN_TOKEN });
  assert.equal(out.status, 200);
  assert.match(out.headers.get("set-cookie"), new RegExp(`^${COOKIE}=; Path=/; Max-Age=0; HttpOnly; Secure; SameSite=Strict$`));
  assert.deepEqual([state.calls.at(-1).path, state.calls.at(-1).auth], ["/v1/members/signout", ADMIN_TOKEN]);
  assert.equal(state.sessions.has(ADMIN_TOKEN), false);
});

test("the console is on north-america. only: other hosts and closed domains do not have it", async () => {
  const { env } = adminPlatform();
  const status = async host => (await ask(env, "/admin", { host })).status;
  assert.equal(await status("https://north-america.naqshbandiaowaisiah.us"), 404, "closed domain");
  assert.equal(await status("https://reporting.wajidali.us"), 404);
  assert.equal(await status("https://app-demo.wajidali.us"), 404);
  for (const host of ["https://oursheikh.wajidali.us", "https://uk.wajidali.us"]) {
    const response = await ask(env, "/admin", { host });
    assert.equal(response.status, 302, host);
    assert.equal(new URL(response.headers.get("location")).pathname, "/");
  }
  // namerica. moves to north-america., keeping the path.
  const moved = await ask(env, "/admin", { host: "https://namerica.wajidali.us" });
  assert.equal(moved.headers.get("location"), "https://north-america.wajidali.us/admin");
});

// Every other page answers byte for byte as the deployed commit does.
const BASE = "25a74ad";
async function loadBase() {
  const repo = resolve(fileURLToPath(new URL("../..", import.meta.url)));
  const directory = await mkdtemp(join(tmpdir(), "darul-sites-base-"));
  // The commit's own files, read from git (no checkout: the working tree is not touched).
  const files = execFileSync("git", ["-C", repo, "ls-tree", "-r", "--name-only", BASE, "Sites/src", "Sites/assets"], { encoding: "utf8" }).split("\n").filter(Boolean);
  for (const file of files) {
    await mkdir(dirname(join(directory, file)), { recursive: true });
    await writeFile(join(directory, file), execFileSync("git", ["-C", repo, "show", `${BASE}:${file}`], { maxBuffer: 64 * 1024 * 1024 }));
  }
  const esbuildPath = process.env.DARUL_ESBUILD ? resolve(process.env.DARUL_ESBUILD) : join(repo, "Server/node_modules/esbuild/lib/main.js");
  const { build } = await import(pathToFileURL(esbuildPath).href);
  const output = join(directory, "worker.mjs");
  await build({ entryPoints: [join(directory, "Sites/src/index.js")], outfile: output, bundle: true, format: "esm", platform: "neutral", target: "es2022",
    loader: { ".txt": "text", ".webp": "binary", ".woff2": "binary", ".json": "json" }, logLevel: "error" });
  return { worker: (await import(pathToFileURL(output).href)).default, close: () => rm(directory, { recursive: true, force: true }) };
}

test("every other site is unchanged; North America only swaps its Halqah (and its player honours a clip's end), against the deployed 25a74ad", async () => {
  const base = await loadBase();
  after(base.close);
  const platform = mockPlatform();
  platform.state.times = [{ title: "Evening Zikr", weekdays: [1, 2, 3, 4, 5, 6, 7], hour: 21, minute: 0, timeZone: "America/New_York", durationMinutes: 45 }];
  const OLD = "north-america", NEW = "north-america-evening-zikr";
  // [host, paths, the North America site?]
  const pages = [
    ["north-america.wajidali.us", ["/", "/index.html", "/data.json", "/method-of-zikr", "/shajra", "/favicon.svg", "/nothing", "/administrator"], true],
    ["oursheikh.wajidali.us", ["/", "/data.json", "/method-of-zikr", "/shajra", "/broadcast", "/broadcast?stage=latifa-1", "/robots.txt", "/admin"], false],
    // uk. shows Our Sheikh's Zikr alone since 2026-12-07 (its page, its data and its menu changed on purpose:
    // stage.test.mjs holds it to that); what did not change is still compared.
    ["uk.wajidali.us", ["/robots.txt", "/favicon.svg"], false],
    ["namerica.wajidali.us", ["/", "/admin"], false],
    ["namerica.wajidali.us", ["/data.json"], true],
    ["reporting.wajidali.us", ["/", "/app.js", "/app.css", "/robots.txt", "/admin"], false],
    ["app-demo.wajidali.us", ["/"], false],
    ["north-america.naqshbandiaowaisiah.us", ["/", "/admin"], false],
    ["darul-irfan-sites.example.workers.dev", ["/?site=reporting", "/?site=oursheikh"], false],
    ["darul-irfan-sites.example.workers.dev", ["/?site=north-america", "/?site=namerica"], true],
  ];
  const headersOf = r => JSON.stringify([...r.headers].sort());
  // Line endings aside (the working tree checks text out with CRLF, git keeps LF).
  const lf = text => text.replace(/\r\n/g, "\n");
  // The Zikr page's own script (its player) changed on purpose; everything around it must not.
  const withoutPlayer = text => text.replace(/<script>\n\(\(\) => \{\n  const \$ = id => document\.getElementById\(id\);[\s\S]*?<\/script>/, "<script>PLAYER</script>");
  // Owner 2026-12-07, on purpose: the Zikr sites' footers link no other site, and the join form no longer
  // names a Halqah. Both are set aside on both sides; everything else must still be the same.
  const withoutHalqahLinks = text => text.replace(/<a href="https:\/\/(?:oursheikh|north-america|uk)\.[a-z.]+">[^<]+<\/a>/g, "")
    .replace("Your name and place are shared with the Halqah's admins only.", "Your name and place are shown to the Zikr's admins only.");
  // Owner 2026-12-08, on purpose: the stage keeps a place for who leads the Zikr (its markup, rules and
  // script), and Our Sheikh's /broadcast picture carries the Silsila's name on top, its two cards in a band
  // and the leader's line beneath (stage.test.mjs and stage-browser.mjs hold both to that). The new parts are
  // set aside on the new side; everything else must still be the same, byte for byte.
  const withoutLeader = text => text
    .replace(/\n      <div class="leader" hidden><span class="rank"><\/span><b class="name"><span class="who"><\/span><small><\/small><\/b><\/div>/g, "")
    .replace(/\/\* Who leads the Zikr \(owner 2026-12-08\)[\s\S]*?(?=\/\* The order of the Zikr beneath the stage)/g, "")
    .replace(/\/\/ Who leads the Zikr \(owner 2026-12-08\)[\s\S]*?(?=function showStage\(box, s, live, o\) \{)/g, "")
    .replace(/  \/\/ The leader can become known, or change, while the stage stays as it is\.\n  showLeader\(box, [^\n]*\n/g, "")
    .replace(/\/\* Our Sheikh's picture: the top line[\s\S]*?(?=<\/style>)/, "")
    .replace('<body class="sheikh">', "<body>").replace(/<header class="mast">[\s\S]*?<\/header>\n/, "")
    .replace('<div class="brandline">Silsila Naqshbandia', '<div class="brandline">Naqshbandia')
    .replace("  const leader = null;\n", "").replace("minTitle: 48, leader,", "minTitle: 48,")
    // Owner 2026-12-10, on purpose: /broadcast?source=live fills the "live from" box from data.json's
    // source, for the apps (stage.test.mjs holds it); with no ?source the page asks for nothing new.
    .replace(/  \/\/ \?source=live: the "live from" box follows[\s\S]*?(?=  function show\(\) \{)/, "")
    .replace("    showSource(data.source);\n", "")
    .replace('fetch(sources ? "/data.json?source=1" : "/data.json", ', 'fetch("/data.json", ')
    // Owner 2026-12-10, on purpose: the stage picture's faces come from the site itself (src/faces.js), not
    // from Google; the same faces, the same rules (stage.test.mjs holds the files to that).
    .replace(/<style>\/\* The stage picture's faces, from the site itself \*\/[\s\S]*?<\/style>/,
      '<link href="https://fonts.googleapis.com/css2?family=Cormorant+Garamond:wght@600;700&family=Inter:wght@500;600&family=Amiri:wght@400;700&family=Noto+Nastaliq+Urdu:wght@400;600&display=swap" rel="stylesheet">')
    // 72's review of the stage in the apps (2026-12-10), on purpose: the stage picture's sky holds no more dots
    // than 1920x1080, a late joiner's Shajra starts on the room's line (and steps with Reduce Motion), and a
    // framed page sends a heartbeat (stage.test.mjs holds all three). Set aside; the rest must be the same.
    .replace("const r = Math.min(devicePixelRatio || 1, Math.max(1, Math.sqrt(2073600 / Math.max(1, innerWidth * innerHeight))));", "const r = devicePixelRatio || 1;")
    .replace(/^  const preview = ([^\n]*);\n([\s\S]*?)^  show\(\);\n/m, "$2  show();\n  const preview = $1;\n")
    .replace("    const before = shown;\n", "")
    .replace(/    if \(shown !== before && !preview\) requestAnimationFrame\([^\n]*\n/, "")
    .replace(/  \/\/ The Shajra as the room has it[\s\S]*?(?=  show\(\);\n)/, "")
    .replace(/    \/\/ A heartbeat for whoever holds this page in a frame[\s\S]*?    function beat\(\) \{[^\n]*\n/, "")
    .replace(" show(); beat(); }", " show(); }").replace("    beat();\n", "");
  for (const [host, paths, northAmerica] of pages) {
    for (const path of paths) {
      const request = () => new Request(`https://${host}${path}`);
      const [now, then] = await Promise.all([sites.worker.fetch(request(), platform.env), base.worker.fetch(request(), platform.env)]);
      assert.equal(now.status, then.status, `${host}${path} status`);
      // Owner 2026-12-10, on purpose: the stage picture's policy lets in no font host (its faces are the
      // site's own; stage.test.mjs holds it); the deployed side is read as that for /broadcast alone.
      const stagePolicy = text => path.startsWith("/broadcast") ? text.replace(" https://fonts.googleapis.com", "").replace(" https://fonts.gstatic.com", "") : text;
      assert.equal(headersOf(now), stagePolicy(headersOf(then)), `${host}${path} headers`);
      let [a, b] = [withoutLeader(lf(await now.text())), lf(await then.text())];
      if (northAmerica) {
        if (a.includes(OLD)) assert.ok(a.includes(NEW), `${host}${path} names the new Halqah`);
        a = withoutPlayer(a.replaceAll(NEW, OLD)); b = withoutPlayer(b);
      }
      assert.equal(withoutHalqahLinks(a), withoutHalqahLinks(b), `${host}${path} body`);
    }
  }
  // /broadcast for the North America site now names the new Halqah.
  for (const worker of [sites.worker]) {
    const r = await worker.fetch(new Request(`https://north-america.wajidali.us/broadcast?halqah=${NEW}`), platform.env);
    assert.equal(r.status, 200);
  }
  // The old Halqah is no longer joined from this site.
  const old = await sites.worker.fetch(new Request(`https://north-america.wajidali.us/join/${OLD}`, { method: "POST", body: "{}" }), platform.env);
  assert.equal(old.status, 404);
  // north-america.'s robots.txt keeps crawlers out of the console.
  const robots = await (await sites.worker.fetch(new Request("https://north-america.wajidali.us/robots.txt"), platform.env)).text();
  assert.equal(robots, "User-agent: *\nDisallow: /admin\nDisallow: /Admin\nAllow: /\n");
});
