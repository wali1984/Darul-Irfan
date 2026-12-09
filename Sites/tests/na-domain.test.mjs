// northamericazikr.us, the North America Evening Zikr's own domain (owner 2026-12-09): the north-america
// site in full there (Zikr page, Method of Zikr, Shajra, joining, /admin), www. and http go to the bare
// https name, and the old names send their pages there while what an open page still asks for answers.
//   node --test Sites/tests/na-domain.test.mjs
import test, { after } from "node:test";
import assert from "node:assert/strict";
import { loadSites, mockPlatform } from "./stage-harness.mjs";
import { adminPlatform } from "./admin-harness.mjs";

const sites = await loadSites();
after(sites.close);
const NEW = "https://northamericazikr.us", OLD = "https://north-america.wajidali.us";
const HOME = { NORTH_AMERICA_HOME: "northamericazikr.us" };
const get = (env, address, init = {}) => sites.worker.fetch(new Request(address, { redirect: "manual", ...init }), env);
const text = async (env, address) => { const r = await get(env, address); assert.equal(r.status, 200, address); return r.text(); };
// The live data a page carries in id="initial" changes with every call; everything else of a page must match.
const page = body => body.replace(/<script id="initial"[^>]*>[\s\S]*?<\/script>/, "");

test("the new domain is the north-america site in full: the same pages, data and joining as its old name", async () => {
  const platform = mockPlatform();
  platform.state.live = false;
  for (const path of ["/", "/method-of-zikr", "/shajra"]) {
    assert.equal(page(await text(platform.env, NEW + path)), page(await text(platform.env, OLD + path)), path);
  }
  const home = await text(platform.env, `${NEW}/`);
  assert.match(home, /id="screen-name"/, "the Zikr interface, not another site's page");
  assert.doesNotMatch(home, /wajidali\.us/, "the page names no other address of ours");
  const data = await get(platform.env, `${NEW}/data.json`);
  assert.equal(data.status, 200);
  const json = await data.json();
  assert.deepEqual(json.halqahs.map(h => h.id), ["north-america-evening-zikr"]);
  assert.ok("next" in json.halqahs[0] && "schedule" in json.halqahs[0], "the Zikr page's times");
  // Joining: the Zikr page sends a name; the place comes from where Cloudflare puts the visitor.
  const join = await sites.worker.fetch(Object.assign(new Request(`${NEW}/join/north-america-evening-zikr`, {
    method: "POST", headers: { "content-type": "application/json", "cf-connecting-ip": "203.0.113.9" }, body: JSON.stringify({ name: "Visitor", guestSecret: "s".repeat(64) }) }),
  { cf: { country: "CA", city: "Toronto" } }), platform.env);
  assert.equal(join.status, 200);
  assert.equal(platform.state.lastVisit.path, "/v1/public/halqahs/north-america-evening-zikr/join");
  assert.equal(platform.state.lastVisit.body.city, "Toronto"); assert.equal(platform.state.lastVisit.body.countryCode, "CA");
  // Only the North America Halqah is joined here.
  assert.equal((await get(platform.env, `${NEW}/join/our-sheikh`, { method: "POST", body: "{}" })).status, 404);
  const robots = await text(platform.env, `${NEW}/robots.txt`);
  assert.match(robots, /Disallow: \/admin/);
  for (const file of ["/seal.webp", "/logo.webp", "/favicon.svg", "/fonts/indopak-quran.woff2"]) assert.equal((await get(platform.env, NEW + file)).status, 200, file);
});

test("www. and http go to the bare https name, keeping the path", async () => {
  const { env } = mockPlatform();
  for (const [asked, to] of [
    ["https://www.northamericazikr.us/", `${NEW}/`],
    ["https://www.northamericazikr.us/shajra?x=1", `${NEW}/shajra?x=1`],
    ["http://northamericazikr.us/admin", `${NEW}/admin`],
    ["http://www.northamericazikr.us/", `${NEW}/`],
  ]) {
    const r = await get(env, asked);
    assert.equal(r.status, 302, asked); assert.equal(r.headers.get("location"), to, asked);
  }
});

test("the old names send their pages to the new domain; what an open page still asks for keeps answering there", async () => {
  const platform = mockPlatform();
  const env = { ...platform.env, ...HOME };
  for (const [asked, to] of [
    [`${OLD}/`, `${NEW}/`], [`${OLD}/index.html`, `${NEW}/index.html`], [`${OLD}/method-of-zikr`, `${NEW}/method-of-zikr`],
    [`${OLD}/shajra`, `${NEW}/shajra`], [`${OLD}/?utm=1`, `${NEW}/?utm=1`], [`${OLD}/nothing`, `${NEW}/nothing`],
    // namerica. goes straight to the new domain (it used to go to north-america.).
    ["https://namerica.wajidali.us/", `${NEW}/`], ["https://namerica.wajidali.us/shajra", `${NEW}/shajra`],
  ]) {
    const r = await get(env, asked);
    assert.equal(r.status, 302, asked); assert.equal(r.headers.get("location"), to, asked);
    assert.equal(r.headers.get("cache-control"), "no-store", asked);
  }
  // A page already open on an old name is never cut off mid-Zikr.
  for (const address of [`${OLD}/data.json`, "https://namerica.wajidali.us/data.json", `${OLD}/seal.webp`, `${OLD}/robots.txt`]) {
    assert.equal((await get(env, address)).status, 200, address);
  }
  const join = await get(env, `${OLD}/join/north-america-evening-zikr`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ name: "Visitor" }) });
  assert.equal(join.status, 200);
  const presence = await get(env, `${OLD}/presence/north-america-evening-zikr`, { method: "POST", headers: { "content-type": "application/json" }, body: "{}" });
  assert.equal(presence.status, 200);
  // The new domain itself is never sent anywhere.
  assert.equal((await get(env, `${NEW}/`)).status, 200);
  // Every other site is as it was.
  for (const host of ["oursheikh.wajidali.us", "uk.wajidali.us"]) {
    const before = await text(platform.env, `https://${host}/`), now = await text(env, `https://${host}/`);
    assert.equal(page(now), page(before), host);
  }
  assert.equal((await get(env, "https://north-america.naqshbandiaowaisiah.us/")).status, 404, "a closed domain stays closed");
  // Without the setting, the old names serve the site as before (the way back).
  assert.equal((await get(platform.env, `${OLD}/`)).status, 200);
  assert.equal((await get(platform.env, "https://namerica.wajidali.us/")).headers.get("location"), `${OLD}/`);
});

test("/admin on the new domain: Approve from the app at once; Google and Apple only once the address is registered with them", async () => {
  const { env: platformEnv, state } = adminPlatform();
  const env = { ...platformEnv, ...HOME };
  const admin = await get(env, `${NEW}/admin`);
  assert.equal(admin.status, 200);
  const body = await admin.text();
  assert.match(body, /data-google=""/); assert.match(body, /data-apple=""/);
  assert.match(body, /data-apple-redirect="https:\/\/northamericazikr\.us\/admin"/);
  assert.equal(admin.headers.get("referrer-policy"), "no-referrer");
  assert.doesNotMatch(admin.headers.get("content-security-policy"), /accounts\.google|appleid/);
  assert.equal(admin.headers.get("x-robots-tag"), "noindex, nofollow");
  for (const path of ["/Admin", "/admin/"]) {
    const r = await get(env, NEW + path);
    assert.equal(r.status, 302); assert.equal(r.headers.get("location"), `${NEW}/admin`, path);
  }
  for (const file of ["/admin/app.js", "/admin/app.css"]) assert.equal((await get(env, NEW + file)).status, 200, file);
  // Approve from the app works on any address.
  const start = await get(env, `${NEW}/admin/auth/start`, { method: "POST", headers: { "x-admin": "1", origin: NEW, "content-type": "application/json" }, body: "{}" });
  assert.equal(start.status, 200);
  assert.ok((await start.json()).code);
  assert.ok(state.calls.some(c => String(c.path ?? c).includes("/v1/members/computer-link")), "the platform was asked for a code");
  // Not registered with Google or Apple yet: those two sign-ins are refused here.
  assert.equal((await get(env, `${NEW}/admin/auth/google`, { method: "POST", headers: { "x-admin": "1", origin: NEW, "content-type": "application/json" }, body: JSON.stringify({ credential: "x" }) })).status, 404);
  assert.equal((await get(env, `${NEW}/admin/auth/apple`, { method: "POST", headers: { "x-admin": "1", origin: NEW, "content-type": "application/json" }, body: JSON.stringify({ credential: "x" }) })).status, 404);
  // A request from another site is refused, as on the old name.
  assert.equal((await get(env, `${NEW}/admin/auth/start`, { method: "POST", headers: { "x-admin": "1", origin: OLD, "content-type": "application/json" }, body: "{}" })).status, 403);

  // The old name keeps its console, with all three ways, while the new one lacks Google and Apple.
  const old = await get(env, `${OLD}/admin`);
  assert.equal(old.status, 200);
  const oldBody = await old.text();
  assert.match(oldBody, /data-google="361266757599-/); assert.match(oldBody, /data-apple="us\.naqshbaniaowaisiah\.web"/);
  assert.match(oldBody, /data-apple-redirect="https:\/\/north-america\.wajidali\.us\/admin"/);

  // Registered with Google only: still not every way, so the old console stays.
  const google = { ...env, ADMIN_GOOGLE_ORIGINS: `${OLD}, ${NEW}` };
  assert.match(await (await get(google, `${NEW}/admin`)).text(), /data-google="361266757599-/);
  assert.equal((await get(google, `${OLD}/admin`)).status, 200);
  // Registered with both: the new console offers all three and the old one moves to it.
  const both = { ...google, ADMIN_APPLE_ORIGINS: `${OLD},${NEW}/` };
  const now = await get(both, `${NEW}/admin`);
  const nowBody = await now.text();
  assert.match(nowBody, /data-google="361266757599-/); assert.match(nowBody, /data-apple="us\.naqshbaniaowaisiah\.web"/);
  assert.equal(now.headers.get("referrer-policy"), "strict-origin");
  for (const path of ["/admin", "/Admin", "/admin/"]) {
    const r = await get(both, OLD + path);
    assert.equal(r.status, 302, path); assert.equal(r.headers.get("location"), `${NEW}/admin`, path);
  }
  // The old console's own calls keep answering (a console open there is not cut off).
  assert.equal((await get(both, `${OLD}/admin/api/session`)).status, 401);
  assert.equal((await get(both, `${OLD}/admin/app.js`)).status, 200);
  // Without NORTH_AMERICA_HOME the old console never moves.
  const { NORTH_AMERICA_HOME, ...unmoved } = both;
  assert.equal((await get(unmoved, `${OLD}/admin`)).status, 200);
});
