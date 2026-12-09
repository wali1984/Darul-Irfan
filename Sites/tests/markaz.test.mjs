// markaz.wajidali.us without a browser: the page's headers, the sign-in by a code approved from
// the app, the cookie, the routes the console may reach on the platform and those it may not.
// The real platform Worker answers (markaz-harness.mjs), so needs DARUL_PLATFORM_SRC when this
// checkout's own Server has no /v1/console yet. Never contacts the platform.
//
//   node --test Sites/tests/markaz.test.mjs
import assert from "node:assert/strict";
import { after, before, test } from "node:test";
import { loadConsole, OUTSIDER, OWNER, REVIEWER } from "./markaz-harness.mjs";

const ORIGIN = "https://markaz.wajidali.us";
let rig;
before(async () => { rig = await loadConsole(); });
after(async () => { await rig.close(); });

const site = (path, init = {}) => rig.sites.fetch(new Request(ORIGIN + path, init), rig.sitesEnv);
const write = (path, cookie, body, method = "POST") => site(path, { method, headers: { "x-markaz": "1", origin: ORIGIN, "content-type": "application/json", ...(cookie ? { cookie } : {}) }, body: JSON.stringify(body ?? {}) });

/** Signs in as a member: the code is approved from their phone; returns the cookie. */
async function signIn(member) {
  const started = await (await write("/auth/start")).json();
  assert.match(started.code, /^[A-Z0-9]{4}-[A-Z0-9]{4}$/);
  assert.equal((await (await write("/auth/poll", null, { pollToken: started.pollToken })).json()).status, "pending");
  assert.equal((await rig.asPhone(member, "POST", "/v1/members/computer-link/approve", { code: started.code })).status, 200);
  const polled = await write("/auth/poll", null, { pollToken: started.pollToken });
  const body = await polled.json();
  assert.deepEqual(body, { status: "approved" }, "the session's token never reaches the page");
  const cookie = polled.headers.get("set-cookie");
  assert.match(cookie, /^__Host-di_markaz=[0-9a-f]{64}; Path=\/; Max-Age=\d+; HttpOnly; Secure; SameSite=Strict$/);
  return cookie.split(";")[0];
}

test("the page is private, unindexed and loads nothing from elsewhere but its fonts", async () => {
  const response = await site("/");
  assert.equal(response.status, 200);
  const policy = response.headers.get("content-security-policy");
  assert.match(policy, /default-src 'none'/);
  assert.match(policy, /script-src 'self'(;|$)/);
  assert.match(policy, /frame-ancestors 'none'/);
  assert.equal(response.headers.get("cache-control"), "no-store");
  assert.equal(response.headers.get("referrer-policy"), "no-referrer");
  assert.match(response.headers.get("x-robots-tag"), /noindex/);
  const html = await response.text();
  assert.match(html, /Silsila Markaz · Console/);
  // Google's and Apple's buttons appear only once this address is registered with them.
  assert.match(html, /data-google="" data-apple=""/);
  assert.equal((await site("/auth/google", { method: "POST", headers: { "x-markaz": "1" }, body: "{}" })).status, 404);
  assert.match(await (await site("/robots.txt")).text(), /Disallow: \//);
  assert.equal((await site("/app.js")).headers.get("content-type"), "text/javascript; charset=utf-8");
  assert.equal((await site("/fonts/indopak-quran.woff2")).headers.get("content-type"), "font/woff2");
  assert.equal((await site("/admin")).status, 404);
});

test("with a client id set, the page offers Google and lets its script in", async () => {
  const response = await rig.sites.fetch(new Request(ORIGIN + "/"), { ...rig.sitesEnv, MARKAZ_GOOGLE_CLIENT_ID: "123-abc.apps.googleusercontent.com" });
  assert.match(await response.text(), /data-google="123-abc\.apps\.googleusercontent\.com"/);
  assert.match(response.headers.get("content-security-policy"), /script-src 'self' https:\/\/accounts\.google\.com\/gsi\/client/);
  // Google draws its button only for a page that says where it is: the origin goes with the request, the path never.
  assert.equal(response.headers.get("referrer-policy"), "strict-origin");
});

test("with a Services ID set, the page offers Apple, lets its script and its window in, and has the route", async () => {
  const env = { ...rig.sitesEnv, MARKAZ_APPLE_SERVICES_ID: "us.example.web", MARKAZ_APPLE_REDIRECT_URI: "https://markaz.wajidali.us/auth/apple" };
  const response = await rig.sites.fetch(new Request(ORIGIN + "/"), env);
  assert.match(await response.text(), /data-google="" data-apple="us\.example\.web" data-apple-redirect="https:\/\/markaz\.wajidali\.us\/auth\/apple"/);
  const policy = response.headers.get("content-security-policy");
  assert.match(policy, /script-src 'self' https:\/\/appleid\.cdn-apple\.com(;|$)/);
  assert.match(policy, /frame-src https:\/\/appleid\.apple\.com(;|$)/);
  assert.equal(response.headers.get("cross-origin-opener-policy"), "same-origin-allow-popups");
  const send = (path, settings) => rig.sites.fetch(new Request(ORIGIN + path, { method: "POST", headers: { "x-markaz": "1", origin: ORIGIN, "content-type": "application/json" }, body: "{}" }), settings);
  assert.equal((await send("/auth/apple", env)).status, 400, "the route is there and asks for Apple's token");
  assert.equal((await send("/auth/apple", rig.sitesEnv)).status, 404);
  assert.equal((await send("/auth/google", env)).status, 404, "one way switched on does not switch the other on");
  assert.equal((await send("/auth/apple", { ...env, MARKAZ_APPLE_SERVICES_ID: "off" })).status, 404);
});

test("nothing is read or changed without a session, and changes need the page's own header", async () => {
  assert.equal((await site("/api/works")).status, 401);
  assert.equal((await site("/api/access")).status, 401);
  const forged = await site("/api/publish", { method: "POST", headers: { cookie: `__Host-di_markaz=${"a".repeat(64)}` }, body: "{}" });
  assert.equal(forged.status, 403);
  const elsewhere = await site("/api/publish", { method: "POST", headers: { cookie: `__Host-di_markaz=${"a".repeat(64)}`, "x-markaz": "1", origin: "https://evil.example" }, body: "{}" });
  assert.equal(elsewhere.status, 403);
  // A session the platform does not know signs the page out.
  const stale = await site("/api/access", { headers: { cookie: `__Host-di_markaz=${"a".repeat(64)}` } });
  assert.equal(stale.status, 401);
  assert.match(stale.headers.get("set-cookie"), /Max-Age=0/);
});

test("a member signs in by a code approved from the app, and reaches the console's routes only", async () => {
  await rig.asPhone(OWNER, "POST", "/v1/console/people", { memberID: REVIEWER, role: "reviewer" });
  const cookie = await signIn(REVIEWER);
  const access = await (await site("/api/access", { headers: { cookie } })).json();
  assert.equal(access.role, "reviewer");
  assert.equal(access.member.name, "Hafiz Ahmad");
  const works = await (await site("/api/works", { headers: { cookie } })).json();
  assert.ok(works.works.length >= 2);
  const work = works.works[0];
  const chunk = await (await site(`/api/chunk?work=${encodeURIComponent(work.id)}&chunk=${work.chunks[0].id}`, { headers: { cookie } })).json();
  assert.ok(chunk.units.length > 0);
  // Only the console's own routes: nothing else of the platform is reachable through this site.
  for (const path of ["/api/members", "/api/groups", "/api/markaz", "/api/edits/../../members/me", "/api/people/cr-zz"]) {
    assert.equal((await site(path, { headers: { cookie } })).status, 404, path);
  }
  assert.equal((await site("/api/works", { method: "DELETE", headers: { cookie, "x-markaz": "1" } })).status, 405);
  // A reviewer's limits are the platform's, whatever the page asks.
  assert.equal((await site("/api/people", { headers: { cookie } })).status, 403);
  assert.equal((await write("/api/publish", cookie, {})).status, 403);
  assert.equal((await write("/api/settings", cookie, { markazPublishes: true }, "PUT")).status, 403);
  const marked = await write("/api/checks", cookie, { work: work.id, chunk: work.chunks[0].id, keys: [chunk.units[0].key], mark: "checked" });
  assert.equal(marked.status, 200);
  // The pools: a reviewer reads them through the site; changing one is refused by the platform.
  const pools = await (await site("/api/pools", { headers: { cookie } })).json();
  assert.deepEqual(pools.pools.map(pool => pool.id), ["zikr"]);
  assert.equal(pools.canEdit, false);
  assert.equal((await (await site("/api/pools/lookup?kind=ayah&ref=1:1", { headers: { cookie } })).json()).label, "Al-Faatiha 1:1");
  assert.equal((await site("/api/pools/zikr", { headers: { cookie } })).status, 200);
  assert.equal((await site("/api/pools/zikr/texts?ids=pi-0000000000000000", { headers: { cookie } })).status, 200);
  assert.equal((await write("/api/pools/zikr/items", cookie, { kind: "ayah", ref: "1:1" })).status, 403);
  for (const path of ["/api/pools/ZIKR", "/api/pools/zikr/items/pi-zz", "/api/pools/zikr/log", "/api/pools/zikr/../access"]) {
    assert.equal((await site(path, { headers: { cookie } })).status, 404, path);
  }
  // Signing out ends the session on the platform too.
  const out = await write("/auth/signout", cookie, {});
  assert.match(out.headers.get("set-cookie"), /Max-Age=0/);
  assert.equal((await site("/api/access", { headers: { cookie } })).status, 401);
});

test("a member with no role signs in and is shown nothing", async () => {
  const cookie = await signIn(OUTSIDER);
  const access = await (await site("/api/access", { headers: { cookie } })).json();
  assert.equal(access.role, null);
  assert.equal(access.can.review, false);
  assert.equal((await site("/api/works", { headers: { cookie } })).status, 403);
});

test("the list of who is offered the full app is the app's admins' alone", async () => {
  const offered = async member => (await rig.asPhone(member, "GET", "/v1/members/me")).body.fullApp;
  const owner = await signIn(OWNER);
  assert.deepEqual(await (await site("/api/full-app", { headers: { cookie: owner } })).json(), { people: [], appAdmins: ["Wajid Ali"] });
  assert.equal(await offered(OWNER), true);
  assert.equal(await offered(REVIEWER), false);
  // The admin finds a member by name and puts them on the list; that member's app is told.
  const members = (await (await site("/api/people/search?q=hafiz", { headers: { cookie: owner } })).json()).members;
  assert.deepEqual(members.map(member => member.id), [REVIEWER]);
  const given = await (await write("/api/full-app", owner, { memberID: REVIEWER })).json();
  assert.equal(given.people.length, 1);
  assert.equal(given.people[0].name, "Hafiz Ahmad");
  assert.equal(await offered(REVIEWER), true);
  // An address nobody has signed in with yet waits for its owner.
  const waiting = await (await write("/api/full-app", owner, { email: "sister@example.com" })).json();
  assert.deepEqual(waiting.people.map(person => person.signedIn).sort(), [false, true]);
  // A reviewer of the texts, and a member with no role, do not reach the list through the site.
  await rig.asPhone(OWNER, "POST", "/v1/console/people", { memberID: REVIEWER, role: "reviewer" });
  const reviewer = await signIn(REVIEWER);
  assert.equal((await site("/api/full-app", { headers: { cookie: reviewer } })).status, 403);
  assert.equal((await write("/api/full-app", reviewer, { memberID: REVIEWER })).status, 403);
  assert.equal((await site("/api/full-app", { headers: { cookie: await signIn(OUTSIDER) } })).status, 403);
  // Only the list's own routes.
  for (const path of ["/api/full-app/fa-zz", "/api/full-app/search", "/api/full-app/people", "/api/fullapp"]) {
    assert.equal((await site(path, { headers: { cookie: owner } })).status, 404, path);
  }
  assert.equal((await write("/api/full-app", owner, { memberID: REVIEWER }, "PUT")).status, 405);
  for (const person of waiting.people) {
    assert.equal((await site(`/api/full-app/${person.id}`, { method: "DELETE", headers: { cookie: owner, "x-markaz": "1", origin: ORIGIN } })).status, 200);
  }
  assert.deepEqual((await (await site("/api/full-app", { headers: { cookie: owner } })).json()).people, []);
  assert.equal(await offered(REVIEWER), false);
});

test("the other sites are as they were", async () => {
  const home = await rig.sites.fetch(new Request("https://oursheikh.wajidali.us/method-of-zikr"), rig.sitesEnv);
  assert.equal(home.status, 200);
  assert.equal((await rig.sites.fetch(new Request("https://markaz.naqshbandiaowaisiah.us/"), rig.sitesEnv)).status, 404);
});
