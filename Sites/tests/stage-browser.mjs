// The live stage on every site, in a real browser, against a mock platform:
// resting, each stage called in turn (the return to the 1st Latifa, a custom
// Muraqaba), Hazrat ji's picture beside Our Sheikh's stage, phone portrait,
// Reduce Motion, the joined screen, another Halqah's stage, and /broadcast at
// 1920x1080. Never contacts the platform, the feed or the relay.
//
//   $env:DARUL_PLAYWRIGHT_MODULE = 'C:/path/to/playwright/index.mjs'
//   $env:DARUL_STAGE_SHOTS = 'C:/path/to/screenshots'   # optional
//   node Sites/tests/stage-browser.mjs
import { createServer } from "node:http";
import { mkdir } from "node:fs/promises";
import { resolve } from "node:path";
import { pathToFileURL } from "node:url";
import assert from "node:assert/strict";
import { loadSites, mockPlatform, TITLES } from "./stage-harness.mjs";

if (!process.env.DARUL_PLAYWRIGHT_MODULE) throw new Error("Set DARUL_PLAYWRIGHT_MODULE to an existing Playwright index.mjs");
const { chromium } = await import(pathToFileURL(resolve(process.env.DARUL_PLAYWRIGHT_MODULE)).href);
const shots = resolve(process.env.DARUL_STAGE_SHOTS ?? "sites-stage-shots");
await mkdir(shots, { recursive: true });
const sites = await loadSites();
const platform = mockPlatform();
const { state, go } = platform;
const errors = [], passed = [];
const check = async (name, run) => { await run(); passed.push(name); console.log("ok -", name); };

// One local server per site, each answering as that site's host.
async function serve(host) {
  const server = createServer(async (req, res) => {
    try {
      const chunks = []; for await (const c of req) chunks.push(c);
      const r = await sites.worker.fetch(new Request(`https://${host}${req.url}`, { method: req.method, headers: req.headers, ...(chunks.length ? { body: Buffer.concat(chunks) } : {}) }), platform.env);
      res.writeHead(r.status, Object.fromEntries(r.headers)); res.end(Buffer.from(await r.arrayBuffer()));
    } catch (error) { res.writeHead(500); res.end(String(error)); }
  });
  await new Promise(ok => server.listen(0, "127.0.0.1", ok));
  return { server, base: `http://127.0.0.1:${server.address().port}` };
}
const oursheikh = await serve("oursheikh.wajidali.us");
// namerica. itself now sends visitors to north-america. (owner 2026-11-17); its page is opened as a preview.
const namerica = await serve("darul-irfan-sites.example.workers.dev");
const browser = await chromium.launch({ ...(process.env.DARUL_BROWSER_CHANNEL ? { channel: process.env.DARUL_BROWSER_CHANNEL } : {}) });

async function open(base, path, { width = 1440, height = 900, reducedMotion = "no-preference" } = {}) {
  const context = await browser.newContext({ viewport: { width, height }, reducedMotion, deviceScaleFactor: 1 });
  const page = await context.newPage();
  page.on("pageerror", e => errors.push(`${path} ${width}: ${e.message}`));
  // The live feed's socket is never opened for real.
  await page.addInitScript(() => { window.WebSocket = class { constructor() { this.readyState = 1; } send() {} close() {} }; });
  await page.goto(base + path, { waitUntil: "load" });
  await page.waitForTimeout(400);
  return page;
}
// The home page asks for the stage every 5 s; a visibility change asks at once.
const refresh = page => page.evaluate(() => document.dispatchEvent(new Event("visibilitychange")));
const said = (page, box, text, timeout = 12000) => page.waitForFunction(([b, t]) => document.querySelector(`#${b} .say`)?.textContent === t, [box, text], { timeout });
const box = (page, selector) => page.locator(selector).boundingBox();
// Joining: listening without a profile where the page offers it (the audit
// branch's entry choice), otherwise with a name and a place.
async function join(page, button, city) {
  await page.locator(button).click();
  if (await page.locator("#anonymous-join").count()) return page.locator("#anonymous-join").click();
  await page.locator("#join-fields [name=name]").fill("Test Visitor"); await page.locator("#join-fields [name=city]").fill(city);
  await page.locator("#join-go").click();
}
async function stageFacts(page, id) {
  return page.evaluate(id => {
    const b = document.getElementById(id), shown = el => !!el && getComputedStyle(el).display !== "none";
    return {
      on: b.classList.contains("on"), duo: b.classList.contains("duo"),
      photo: shown(b.querySelector(".photo")), photoSrc: b.querySelector(".photo img")?.getAttribute("src") ?? null,
      rail: shown(b.querySelector(".rail")), current: b.querySelector('.rail [aria-current="step"]')?.dataset.stage ?? null,
      done: [...b.querySelectorAll(".rail li.past")].map(li => li.dataset.stage),
      groupNow: [...b.querySelectorAll(".rail .grp.here")].map(g => g.dataset.group),
      title: b.querySelector(".card .title").textContent, urdu: b.querySelector(".card .urdu").textContent,
      waiting: shown(b.querySelector(".waiting")), say: b.querySelector(".say").textContent,
      burst: b.querySelector(".card").classList.contains("burst"),
      // How far the stage's own parts reach past the screen's edges (the hero's
      // decorative glow is clipped by the page and is not the stage's).
      overflow: Math.max(0, ...[...b.querySelectorAll(".photo, .card, .rail, .rail .grp")].filter(shown)
        .map(el => { const r = el.getBoundingClientRect(); return Math.max(r.right - innerWidth, -r.left); })),
    };
  }, id);
}
const shot = (page, name, selector) => (selector ? page.locator(selector).first() : page).screenshot({ path: `${shots}/${name}.png` });

try {
  await check("resting: no live Zikr shows the calm emblem, no picture, no stage list", async () => {
    state.live = false;
    const page = await open(oursheikh.base, "/");
    const f = await stageFacts(page, "sheikh-stage");
    assert.equal(f.on, false); assert.equal(f.duo, false); assert.equal(f.photo, false); assert.equal(f.rail, false); assert.equal(f.waiting, true);
    await page.locator("#live").scrollIntoViewIfNeeded(); await page.waitForTimeout(1200);
    await shot(page, "01-desktop-resting", "#live");
    await page.context().close();
  });

  await check("live before the first stage, nothing heard: the Zikr will start soon (never Playing Bayan)", async () => {
    state.live = true; go(null);
    const page = await open(oursheikh.base, "/");
    await page.locator("#live").scrollIntoViewIfNeeded();
    await said(page, "sheikh-stage", "The Zikr is live and will start soon.");
    const f = await stageFacts(page, "sheikh-stage");
    assert.equal(f.on, true); assert.equal(f.title, "Zikr will start soon"); assert.equal(f.urdu, "ذکر جلد شروع ہوگا");
    assert.equal(await page.locator("#sheikh-stage .card .next").textContent(), "");
    assert.equal(await page.locator("#sheikh-stage .card .label").textContent(), "Live");
    await page.context().close();
  });

  await check("a Bayan heard before the Zikr: Playing Bayan, then the Zikr will start soon", async () => {
    state.live = true; go("bayan");
    const page = await open(oursheikh.base, "/");
    await page.locator("#live").scrollIntoViewIfNeeded();
    await said(page, "sheikh-stage", "Now: Playing Bayan");
    const f = await stageFacts(page, "sheikh-stage");
    assert.equal(f.on, true); assert.equal(f.title, "Playing Bayan"); assert.equal(f.urdu, "بیان جاری ہے");
    assert.equal(await page.locator("#sheikh-stage .card .next").textContent(), "Zikr will start soon · ذکر جلد شروع ہوگا");
    assert.equal(await page.locator("#sheikh-stage .card .label").textContent(), "Bayan");
    await page.waitForTimeout(1200);
    await shot(page, "01b-desktop-bayan", "#live");
    const broadcast = await open(oursheikh.base, "/broadcast", { width: 1920, height: 1080 });
    await broadcast.waitForFunction(() => document.querySelector(".card .title")?.textContent === "Playing Bayan", null, { timeout: 12000 });
    await broadcast.waitForTimeout(1200);
    await shot(broadcast, "01c-broadcast-bayan");
    await page.context().close(); await broadcast.context().close();
  });

  await check("the Bayan after the Zikr: Playing Bayan, nothing promised, every stage done", async () => {
    state.live = true; go("bayan-after");
    const page = await open(oursheikh.base, "/");
    await page.locator("#live").scrollIntoViewIfNeeded();
    await said(page, "sheikh-stage", "Now: Playing Bayan");
    assert.equal(await page.locator("#sheikh-stage .card .next").textContent(), "");
    assert.equal(await page.locator("#sheikh-stage .rail li[data-stage]:not(.past)").count(), 0);
    await page.context().close();
  });

  await check("/broadcast?stage= draws a stage ahead of time, still, the Shajra held at ?roll=", async () => {
    const tasbih = await open(oursheikh.base, "/broadcast?stage=tasbih", { width: 1920, height: 1080 });
    await tasbih.waitForFunction(() => /^سُبْحَانَ/.test(document.querySelector(".card .arabic")?.textContent || ""), null, { timeout: 8000 });
    await tasbih.context().close();
    const end = await open(oursheikh.base, "/broadcast?stage=shajra&roll=1", { width: 1920, height: 1080 });
    await end.waitForTimeout(1500);
    const moved = await end.evaluate(() => getComputedStyle(document.querySelector(".lines")).transform);
    assert.notEqual(moved, "none");
    await shot(end, "01e-broadcast-shajra-end");
    await end.context().close();
    const none = await open(oursheikh.base, "/broadcast?stage=none", { width: 1920, height: 1080 });
    await none.waitForFunction(() => document.querySelector(".card .title")?.textContent === "Zikr will start soon", null, { timeout: 8000 });
    await none.context().close();
  });

  await check("the Tasbihat are shown as their whole Arabic text, their name only the label", async () => {
    state.live = true; go("tasbih");
    const page = await open(oursheikh.base, "/");
    await page.locator("#live").scrollIntoViewIfNeeded();
    await said(page, "sheikh-stage", "Now: Tasbihat");
    const card = page.locator("#sheikh-stage .card");
    assert.equal(await card.locator(".label").textContent(), "Tasbihat");
    assert.equal(await card.locator(".title").isVisible(), false);
    assert.match(await card.locator(".arabic").textContent(), /^سُبْحَانَ اللّٰهِ .* الْعَظِيمِ$/);
    await page.waitForTimeout(1200);
    await shot(page, "01d-desktop-tasbihat", "#live");
    const broadcast = await open(oursheikh.base, "/broadcast", { width: 1920, height: 1080 });
    await broadcast.waitForFunction(() => document.querySelector(".card .arabic")?.textContent.startsWith("سُبْحَانَ"), null, { timeout: 12000 });
    await broadcast.waitForTimeout(1500);
    await shot(broadcast, "01e-broadcast-tasbihat");
    await page.context().close(); await broadcast.context().close();
  });

  await check("desktop: each stage in turn, picture beside the card, the order of the Zikr lit", async () => {
    state.live = true; go("tasbih");
    const page = await open(oursheikh.base, "/");
    await page.locator("#live").scrollIntoViewIfNeeded();
    await said(page, "sheikh-stage", "Now: Tasbihat");
    let f = await stageFacts(page, "sheikh-stage");
    assert.ok(f.on && f.duo && f.photo && f.rail, JSON.stringify(f));
    assert.equal(f.current, "tasbih"); assert.deepEqual(f.done, []); assert.deepEqual(f.groupNow, ["opening"]);
    assert.match(f.photoSrc, /maxresdefault/);
    const photo = await box(page, "#sheikh-stage .photo"), card = await box(page, "#sheikh-stage .card");
    assert.ok(photo.x + photo.width <= card.x + 1, "picture at the side of the card");
    for (const [id, name] of [["latifa-3", "02-desktop-latifa-3"], ["latifa-7", null], ["latifa-1", "03-desktop-latifa-1-return"], ["maiyyat", "04-desktop-muraqaba-maiyyat"], ["shajra", "05-desktop-shajra"], ["dua", "06-desktop-dua"]]) {
      go(id); await refresh(page); await said(page, "sheikh-stage", "Now: " + TITLES[id][0]);
      f = await stageFacts(page, "sheikh-stage");
      assert.equal(f.current, id); assert.equal(f.title, TITLES[id][0]); assert.equal(f.urdu, TITLES[id][1]);
      if (id === "latifa-1") {
        // Back to the 1st Latifa for a moment after the 7th: the Lataif done stay done.
        for (const n of [2, 3, 4, 5, 6, 7]) assert.ok(f.done.includes("latifa-" + n), "latifa-" + n + " done");
        assert.ok(!f.done.includes("latifa-1"));
      }
      if (id === "maiyyat") assert.deepEqual(f.groupNow, ["muraqabat"]), assert.ok(f.done.includes("ahadiyat") && f.done.includes("latifa-7"));
      if (name) { await page.waitForTimeout(id === "shajra" ? 4000 : 1500); await shot(page, name, "#live"); }
    }
    // A Muraqaba the admins added themselves lights the Muraqabat without a dot of its own.
    state.stageID = "custom-fana"; TITLES["custom-fana"] = ["Muraqaba Fana", "مراقبہ فنا"]; go("custom-fana");
    await refresh(page); await said(page, "sheikh-stage", "Now: Muraqaba Fana");
    f = await stageFacts(page, "sheikh-stage");
    assert.equal(f.current, null); assert.deepEqual(f.groupNow, ["muraqabat"]);
    // The Zikr ends: the calm emblem again, and it is said once.
    // Three not-live answers in a row: one alone may be a hiccup (audit 2026-11-13).
    state.live = false; await refresh(page);
    assert.equal((await stageFacts(page, "sheikh-stage")).on, true, "one not-live answer keeps the stage");
    await refresh(page); await refresh(page); await said(page, "sheikh-stage", "The Zikr has ended.");
    f = await stageFacts(page, "sheikh-stage");
    assert.ok(!f.on && !f.duo && !f.rail && f.waiting);
    assert.ok(f.overflow <= 0, "no sideways scroll");
    await page.context().close();
  });

  await check("phone portrait: the picture above the stage, the stage list below, nothing wider than the screen", async () => {
    state.live = true; go("latifa-3");
    const page = await open(oursheikh.base, "/", { width: 390, height: 844 });
    await page.locator("#sheikh-stage").scrollIntoViewIfNeeded(); await said(page, "sheikh-stage", "Now: 3rd Latifa");
    const f = await stageFacts(page, "sheikh-stage");
    assert.ok(f.duo && f.rail); assert.ok(f.overflow <= 0, "overflow " + f.overflow);
    const photo = await box(page, "#sheikh-stage .photo"), card = await box(page, "#sheikh-stage .card"), rail = await box(page, "#sheikh-stage .rail");
    assert.ok(photo.y + photo.height <= card.y + 12, "picture above the card"); assert.ok(card.y + card.height <= rail.y + 12, "list below the card");
    assert.ok(rail.x >= 0 && rail.x + rail.width <= 390);
    // The phone's screen as a visitor sees it: the stage just under the sticky navigation.
    await page.evaluate(() => scrollTo(0, document.getElementById("sheikh-stage").getBoundingClientRect().top + scrollY - 84));
    await page.waitForTimeout(1500);
    await shot(page, "07-phone-latifa-3");
    go("maiyyat"); await refresh(page); await said(page, "sheikh-stage", "Now: Muraqaba Ma'iyyat"); await page.waitForTimeout(1500);
    await shot(page, "08-phone-maiyyat", "#live");
    await page.context().close();
  });

  await check("Reduce Motion: the stage changes with no animation at all", async () => {
    state.live = true; go("latifa-5");
    TITLES["latifa-5"] = ["5th Latifa", "پانچواں لطیفہ"];
    const page = await open(oursheikh.base, "/", { reducedMotion: "reduce" });
    await said(page, "sheikh-stage", "Now: 5th Latifa");
    go("shajra"); await refresh(page); await said(page, "sheikh-stage", "Now: Shajra Sharif");
    const facts = await page.evaluate(() => {
      const b = document.getElementById("sheikh-stage");
      return { burst: b.querySelector(".card").classList.contains("burst"), rolling: b.querySelector(".lines").classList.contains("run"),
        running: document.getAnimations().filter(a => b.contains(a.effect?.target)).length };
    });
    assert.deepEqual(facts, { burst: false, rolling: false, running: 0 });
    await shot(page, "09-desktop-reduce-motion-shajra", "#live");
    await page.context().close();
  });

  await check("joined screen: Our Sheikh's stage with Hazrat ji's picture, following the Zikr, then ended", async () => {
    state.live = true; go("ahadiyat");
    for (const [width, height, name] of [[1366, 900, "10-desktop-joined"], [390, 844, "11-phone-joined"]]) {
      const page = await open(oursheikh.base, "/", { width, height });
      await join(page, "#sheikh-join", "New York");
      await page.locator("#player.open").waitFor();
      await said(page, "p-stage", "Now: Muraqaba Ahadiyat");
      const f = await stageFacts(page, "p-stage");
      assert.ok(f.duo && f.photo && f.rail, JSON.stringify(f)); assert.equal(f.current, "ahadiyat");
      if (width < 500) {
        const photo = await box(page, "#p-stage .photo"), card = await box(page, "#p-stage .card");
        assert.ok(photo.y + photo.height <= card.y + 12);
      }
      await page.waitForTimeout(1500);
      await shot(page, name);
      if (width > 500) {
        go("sair-kaaba"); await said(page, "p-stage", "Now: Sair-e-Kaaba");
        assert.equal((await stageFacts(page, "p-stage")).current, "sair-kaaba");
        // The player polls every 3 s and ends on the third not-live answer.
        state.live = false; await said(page, "p-stage", "The Zikr has ended.", 20000);
        assert.equal((await stageFacts(page, "p-stage")).on, false);
        state.live = true; go("ahadiyat");
      }
      await page.context().close();
    }
  });

  await check("another Halqah (North America site): its stage and the order of the Zikr, without Hazrat ji's picture", async () => {
    state.live = true; state.otherLive = "north-america-evening-zikr"; go("latifa-3");
    const page = await open(namerica.base, "/?site=namerica");
    // The North America site lists its own Halqah alone, no Our Sheikh stage (owner 2026-11-17).
    assert.equal(await page.locator("#sheikh-stage").count(), 0);
    await join(page, '[data-join="north-america-evening-zikr"]', "Worcester");
    await said(page, "p-stage", "Now: 3rd Latifa");
    const f = await stageFacts(page, "p-stage");
    assert.ok(f.on && !f.duo && !f.photo && f.rail && f.current === "latifa-3", JSON.stringify(f));
    await page.waitForTimeout(1500);
    await shot(page, "12-namerica-halqah-joined");
    await page.context().close();
    state.otherLive = null;
  });

  await check("/broadcast stays the YouTube picture: 1920x1080, picture at 96px, no stage list", async () => {
    state.live = true; go("maiyyat");
    const page = await open(oursheikh.base, "/broadcast?halqah=our-sheikh", { width: 1920, height: 1080 });
    await page.waitForTimeout(1500);
    const f = await page.evaluate(() => ({ rails: document.querySelectorAll(".rail").length, duo: document.getElementById("b-stage").classList.contains("duo"),
      width: document.scrollingElement.scrollWidth, height: document.scrollingElement.scrollHeight }));
    assert.deepEqual(f, { rails: 0, duo: true, width: 1920, height: 1080 });
    const photo = await box(page, "#b-stage .photo");
    assert.equal(Math.round(photo.x), 96); assert.equal(Math.round(photo.width), 840);
    await shot(page, "13-broadcast-1920x1080");
    await page.context().close();
  });

  await check("Our Sheikh's picture: the Silsila's name on top, the leader under both cards in the centre, nothing touching (owner 2026-12-08)", async () => {
    state.live = true; state.leader = "sheikh"; go("maiyyat");
    const rect = (page, selector) => page.evaluate(s => { const el = document.querySelector(s); if (!el || getComputedStyle(el).display === "none") return null; const b = el.getBoundingClientRect(); return b.width ? { top: b.top, bottom: b.bottom, left: b.left, right: b.right } : null; }, selector);
    // Every stage's tallest and widest cards, each with the longest heading and name.
    for (const [path, who] of [["/broadcast?stage=shajra&roll=0.5&leader=sheikh", "Hazrat Abdul Qadeer Awan"], ["/broadcast?stage=tasbih&leader=ghazi-faiz", "Ghazi Faiz"], ["/broadcast?stage=latifa-1&leader=haleem", "Haleem"], ["/broadcast?leader=live", "Hazrat Abdul Qadeer Awan"]]) {
      const page = await open(oursheikh.base, path, { width: 1920, height: 1080 });
      await page.evaluate(() => document.fonts.ready); await page.waitForTimeout(1500);
      assert.equal(await page.locator(".leader .who").textContent(), who, path);
      const [mast, words, photo, card, rank, name] = await Promise.all([".mast", ".mast .words", "#b-stage .photo", "#b-stage .now .card", ".leader .rank", ".leader .name"].map(s => rect(page, s)));
      assert.ok(mast && words && photo && card && rank && name, path);
      assert.match(await page.locator(".mast b").textContent(), /^Silsila Naqshbandia Owaisiah$/);
      // The top line is in the middle and clear of the cards (which float up to 10 px); the leader's lines are in the middle, under both cards, inside the picture.
      assert.ok(Math.abs((words.left + words.right) / 2 - 960) < 80 && mast.bottom <= Math.min(photo.top, card.top) - 10, `${path}: top line ${JSON.stringify({ mast, photo, card })}`);
      assert.ok(rank.top >= Math.max(photo.bottom, card.bottom) + 10 && name.top >= rank.bottom && name.bottom <= 1080, `${path}: leader ${JSON.stringify({ photo, card, rank, name })}`);
      const middle = await page.evaluate(() => { const r = document.createRange(); r.selectNodeContents(document.querySelector(".leader .name")); const b = r.getBoundingClientRect(); return (b.left + b.right) / 2; });
      assert.ok(Math.abs(middle - 960) < 4, `${path}: the name's middle is at ${middle}`);
      assert.equal(await page.locator("#b-stage .mark").isVisible(), false); assert.equal(await page.locator(".brandline").isVisible(), false);
      assert.deepEqual(await page.evaluate(() => [document.scrollingElement.scrollWidth, document.scrollingElement.scrollHeight]), [1920, 1080]);
      if (path.includes("shajra")) await shot(page, "14-broadcast-leader-shajra");
      if (path.includes("tasbih")) await shot(page, "14b-broadcast-leader-tasbihat");
      await page.context().close();
    }
    // As the relay captures it: no name on the picture; and at rest the emblem with the Silsila's name beneath.
    const plain = await open(oursheikh.base, "/broadcast", { width: 1920, height: 1080 });
    await plain.waitForTimeout(800);
    assert.equal(await plain.locator(".leader").isVisible(), false); assert.equal(await plain.locator(".mast").isVisible(), true);
    await shot(plain, "14c-broadcast-no-leader");
    await plain.context().close();
    state.live = false;
    const resting = await open(oursheikh.base, "/broadcast", { width: 1920, height: 1080 });
    assert.equal(await resting.locator(".mast").isVisible(), false); assert.equal(await resting.locator(".leader").isVisible(), false);
    assert.equal(await resting.locator(".brandline").textContent(), "Silsila Naqshbandia Owaisiah · Our Sheikh");
    await resting.context().close();
    state.live = true; state.leader = null;
  });

  await check("the leader on the websites' own stage: under both cards, above the order of the Zikr, on a desktop and a phone; gone when unknown", async () => {
    state.live = true; state.leader = "sheikh"; go("latifa-3");
    for (const [width, height, name] of [[1440, 900, "desktop"], [390, 844, "phone"], [320, 640, "small-phone"]]) {
      const page = await open(oursheikh.base, "/", { width, height });
      await page.locator("#live").scrollIntoViewIfNeeded(); await page.evaluate(() => document.fonts.ready); await page.waitForTimeout(900);
      const f = await page.evaluate(() => { const b = document.getElementById("sheikh-stage"), r = s => { const x = b.querySelector(s).getBoundingClientRect(); return { top: x.top, bottom: x.bottom, left: x.left, right: x.right }; };
        const n = b.querySelector(".leader .name"); return { photo: r(".photo"), card: r(".now .card"), leader: r(".leader"), rail: r(".rail"), stage: b.getBoundingClientRect().toJSON(), rank: b.querySelector(".leader .rank").textContent, who: b.querySelector(".leader .who").textContent, small: b.querySelector(".leader small").textContent, spill: n.scrollWidth - n.clientWidth }; });
      assert.deepEqual([f.rank, f.who, f.small], ["Sheikh-ul-Mukarram", "Hazrat Abdul Qadeer Awan", "MZA"]);
      assert.ok(f.leader.top >= Math.max(f.photo.bottom, f.card.bottom) && f.leader.bottom <= f.rail.top, `${name}: ${JSON.stringify(f)}`);
      assert.ok(f.leader.left >= f.stage.left && f.leader.right <= f.stage.right && f.spill <= 0, `${name}: the name stays inside the stage ${JSON.stringify(f)}`);
      assert.ok(Math.abs((f.leader.left + f.leader.right) / 2 - (f.stage.left + f.stage.right) / 2) < 2, `${name}: centred`);
      await shot(page, `15-leader-${name}`, "#live");
      if (name === "desktop") {
        // The leader changes while the stage stays, then is no longer known: the line follows, then goes.
        state.leader = "ghazi-faiz"; await refresh(page);
        await page.waitForFunction(() => document.querySelector("#sheikh-stage .leader .who").textContent === "Ghazi Faiz", null, { timeout: 12000 });
        assert.equal(await page.locator("#sheikh-stage .leader .rank").textContent(), "Zikr led by Khalifa-e-Majaz");
        state.leader = null; await refresh(page);
        await page.waitForFunction(() => document.querySelector("#sheikh-stage .leader").hidden, null, { timeout: 12000 });
        assert.equal(await page.locator("#sheikh-stage .leader").isVisible(), false);
        state.leader = "sheikh";
      }
      await page.context().close();
    }
    state.leader = null;
  });

  await check("the apps' stage (72's review, 2026-12-10): the sky holds 1920x1080 dots at most, a late joiner's Shajra is on the room's line, Reduce Motion steps it, the heartbeat reaches the app through ?fit=1", async () => {
    state.live = true; go("shajra");
    // The Shajra's pace, as the page itself has it (stage.js's SHAJRA_PER_LINE).
    const PER_LINE = Number((await (await sites.worker.fetch(new Request("https://oursheikh.wajidali.us/broadcast"), platform.env)).text()).match(/PER_LINE = ([\d.]+);/)[1]);
    assert.ok(PER_LINE > 3 && PER_LINE < 5, String(PER_LINE));
    const roll = page => page.evaluate(() => {
      const lines = document.querySelector("#b-stage .lines"), y = new DOMMatrixReadOnly(getComputedStyle(lines).transform).m42;
      return { delay: lines.style.animationDelay, run: lines.classList.contains("run"), y, line: lines.children[1].offsetTop - lines.children[0].offsetTop };
    });
    // On time: the roll waits its second, as before. Twenty seconds late: it is where the room is.
    state.stageAt = new Date().toISOString();
    const now = await open(oursheikh.base, "/broadcast?halqah=our-sheikh", { width: 1920, height: 1080 });
    const onTime = await roll(now);
    assert.ok(onTime.run && parseFloat(onTime.delay) > 0 && parseFloat(onTime.delay) <= 1, JSON.stringify(onTime));
    assert.ok(onTime.y > -onTime.line, JSON.stringify(onTime));
    await now.context().close();
    state.stageAt = new Date(Date.now() - 20000).toISOString();
    const late = await open(oursheikh.base, "/broadcast?halqah=our-sheikh", { width: 1920, height: 1080 });
    const lateRoll = await roll(late);
    assert.ok(lateRoll.run && parseFloat(lateRoll.delay) <= -18 && parseFloat(lateRoll.delay) > -21, JSON.stringify(lateRoll));
    assert.ok(lateRoll.y <= -3 * lateRoll.line, JSON.stringify(lateRoll));
    // The sky: one dot a pixel at 1920x1080, as the relay captures it.
    assert.deepEqual(await late.evaluate(() => [document.getElementById("sky").width, document.getElementById("sky").height]), [1920, 1080]);
    await late.context().close();
    // Reduce Motion: no animation, the lines step to the room's line and on from there.
    state.stageAt = new Date(Date.now() - (5 * PER_LINE + 1.5) * 1000).toISOString();
    const still = await open(oursheikh.base, "/broadcast?halqah=our-sheikh", { width: 1920, height: 1080, reducedMotion: "reduce" });
    const first = await roll(still);
    assert.ok(!first.run, JSON.stringify(first));
    assert.ok(Math.abs(first.y + 5 * first.line) <= 2, JSON.stringify(first));
    await still.waitForTimeout(PER_LINE * 1000 + 600);
    const next = await roll(still);
    assert.ok(Math.abs(next.y + 6 * next.line) <= 2, JSON.stringify(next));
    await still.context().close();
    // A drawn-ahead picture for the relay is left as it was: held at ?roll=, never moved by the clock.
    const held = await open(oursheikh.base, "/broadcast?stage=shajra&roll=0", { width: 1920, height: 1080 });
    assert.equal((await roll(held)).delay, "");
    await held.context().close();
    // A phone's web view at 3x, the size of a 16:9 box, holding ?fit=1 (the apps): the stage's sky stays
    // 1920x1080 dots, and the page's heartbeat reaches the app through the frame in between.
    state.stageAt = undefined;
    const context = await browser.newContext({ viewport: { width: 390, height: 219 }, deviceScaleFactor: 3 });
    const app = await context.newPage();
    app.on("pageerror", e => errors.push(`app frame: ${e.message}`));
    await app.addInitScript(() => { window.WebSocket = class { constructor() { this.readyState = 1; } send() {} close() {} }; });
    await app.setContent(`<style>html,body{margin:0}iframe{border:0;width:390px;height:219px}</style>
      <script>window.beats = []; addEventListener("message", e => window.beats.push(e.data));</script>
      <iframe src="${oursheikh.base}/broadcast?fit=1&halqah=our-sheikh"></iframe>`);
    await app.waitForFunction(() => window.beats.length >= 2, null, { timeout: 12000 });
    const beats = await app.evaluate(() => window.beats);
    for (const b of beats) { assert.deepEqual(Object.keys(b).sort(), ["at", "ok", "type"]); assert.equal(b.type, "darul-irfan-stage"); assert.equal(b.ok, true); }
    const stage = app.frames().find(f => /\/broadcast\?halqah=/.test(f.url()));
    assert.deepEqual(await stage.evaluate(() => [devicePixelRatio, document.getElementById("sky").width, document.getElementById("sky").height]), [3, 1920, 1080]);
    await context.close();
    // At 1x the sky is one dot a pixel whatever the window (never fewer): a big screen draws it as before.
    const big = await open(oursheikh.base, "/broadcast?halqah=our-sheikh", { width: 2560, height: 1440 });
    assert.deepEqual(await big.evaluate(() => [document.getElementById("sky").width, document.getElementById("sky").height]), [2560, 1440]);
    await big.context().close();
  });

  await check("the tall picture (owner 2026-12-10: \"1 card on top and 2nd down\"): a box taller than wide holds 1080x1920 with the two cards one above the other; a wide box the 1920x1080 picture; turning swaps them", async () => {
    state.live = true; go("latifa-3"); state.leader = "ghazi-faiz";
    // The "live from" box's source, from the live feed as the Worker asks it: faked here, never asked for real.
    const realFetch = globalThis.fetch;
    globalThis.fetch = async (input, init) => String(input instanceof Request ? input.url : input).startsWith("https://feed.invalid/")
      ? Response.json({ active: { source: "app" } }) : realFetch(input, init);
    try {
      const address = `${oursheikh.base}/broadcast?fit=1&halqah=our-sheikh&leader=live&source=live`;
      // A phone's web view at 3x: the box fills the app's window, which the test turns.
      const context = await browser.newContext({ viewport: { width: 390, height: 700 }, deviceScaleFactor: 3 });
      const app = await context.newPage();
      app.on("pageerror", e => errors.push(`tall app: ${e.message}`));
      await app.addInitScript(() => { window.WebSocket = class { constructor() { this.readyState = 1; } send() {} close() {} }; });
      await app.setContent(`<style>html,body{margin:0;height:100%}iframe{border:0;display:block;width:100vw;height:100vh}</style><iframe id="app" src="${address}"></iframe>`);
      const inner = () => app.frames().find(f => /\/broadcast\?(?!.*fit=1)/.test(f.url()));
      await app.waitForTimeout(4200);
      let stage = inner();
      assert.match(stage.url(), /[?&]tall=1(&|$)/, stage.url());
      const facts = await stage.evaluate(() => {
        const r = sel => { const e = document.querySelector(sel); const b = e && e.getBoundingClientRect(); return b && b.width ? { l: b.left, t: b.top, r: b.right, b: b.bottom } : null; };
        return { size: [innerWidth, innerHeight], scroll: [document.scrollingElement.scrollWidth, document.scrollingElement.scrollHeight],
          sky: [document.getElementById("sky").width, document.getElementById("sky").height], dpr: devicePixelRatio,
          mast: r(".mast"), photo: r("#b-stage .photo"), card: r("#b-stage .card"), leader: r("#b-stage .leader"), source: r("#b-source"),
          name: document.querySelector("#b-stage .leader .who").textContent, from: document.getElementById("b-source").textContent };
      });
      assert.deepEqual([facts.size, facts.scroll], [[1080, 1920], [1080, 1920]], JSON.stringify(facts));
      // The sky stays one 1920x1080 picture's worth of dots on a 3x phone.
      assert.deepEqual([facts.dpr, facts.sky], [3, [1080, 1920]]);
      // Top to bottom, nothing touching and nothing outside: the name, the picture, the stage, the leader, the box.
      const order = ["mast", "photo", "card", "leader", "source"].map(k => [k, facts[k]]);
      for (const [k, b] of order) { assert.ok(b, `${k} shown`); assert.ok(b.l >= 0 && b.t >= 0 && b.r <= 1080 && b.b <= 1920, `${k} inside: ${JSON.stringify(b)}`); }
      for (let i = 1; i < order.length; i++) assert.ok(order[i - 1][1].b <= order[i][1].t, `${order[i - 1][0]} above ${order[i][0]}: ${JSON.stringify(facts)}`);
      // The two cards one above the other, on one centre line.
      assert.ok(Math.abs((facts.photo.l + facts.photo.r) / 2 - (facts.card.l + facts.card.r) / 2) <= 1, JSON.stringify(facts));
      assert.equal(facts.name, "Ghazi Faiz"); assert.match(facts.from, /Live from the Darul Irfan/);
      // The frame fills the box: 390 wide, scaled from 1080.
      const held = await app.frames().find(f => /fit=1/.test(f.url())).evaluate(() => { const f = document.getElementById("stage"); return [f.style.width, f.style.height, f.getBoundingClientRect().width]; });
      assert.deepEqual(held.slice(0, 2), ["1080px", "1920px"]); assert.ok(Math.abs(held[2] - 390) < 1, String(held));
      await shot(app, "16-app-tall-390x700");
      // Turned sideways: the 1920x1080 picture, the same page otherwise.
      await app.setViewportSize({ width: 700, height: 390 });
      await app.waitForTimeout(1500);
      stage = inner();
      assert.doesNotMatch(stage.url(), /tall=1/);
      assert.deepEqual(await stage.evaluate(() => [innerWidth, innerHeight, document.getElementById("sky").width]), [1920, 1080, 1920]);
      // And back.
      await app.setViewportSize({ width: 390, height: 700 });
      await app.waitForTimeout(1500);
      assert.match(inner().url(), /tall=1/);
      await context.close();
      // Wide boxes (a phone's 16:9 box, a computer's) keep the 1920x1080 picture.
      for (const [w, h] of [[390, 219], [1440, 810]]) {
        const wide = await browser.newContext({ viewport: { width: w, height: h }, deviceScaleFactor: 1 });
        const page = await wide.newPage();
        await page.addInitScript(() => { window.WebSocket = class { constructor() { this.readyState = 1; } send() {} close() {} }; });
        await page.goto(address); await page.waitForTimeout(1200);
        const f = await page.evaluate(() => { const f = document.getElementById("stage"); return [f.style.width, f.style.height, f.getAttribute("src")]; });
        assert.deepEqual(f.slice(0, 2), ["1920px", "1080px"], `${w}x${h}`); assert.doesNotMatch(f[2], /tall/);
        await wide.close();
      }
    } finally {
      globalThis.fetch = realFetch; state.leader = null;
    }
  });

  assert.deepEqual(errors, []);
  console.log(`\n${passed.length} checks passed; screenshots in ${shots}`);
} finally {
  await browser.close(); oursheikh.server.close(); namerica.server.close(); await sites.close();
}
