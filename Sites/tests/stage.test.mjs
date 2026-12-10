// The live stage's markup on every site and on /broadcast, without a browser.
//   node --test Sites/tests/stage.test.mjs
import test, { after } from "node:test";
import assert from "node:assert/strict";
import { KEPT_ADDRESS, KEPT_PICTURE, PICTURE, loadSites, mockPlatform } from "./stage-harness.mjs";

const sites = await loadSites();
after(sites.close);
const platform = mockPlatform();
const get = async (host, path = "/") => (await sites.worker.fetch(new Request(`https://${host}${path}`), platform.env)).text();
const PREVIEW = "darul-irfan-sites.example.workers.dev";
const scripts = body => [...body.matchAll(/<script(?:\s[^>]*)?>([\s\S]*?)<\/script>/g)].filter(m => !/^<script[^>]*application\/json/.test(m[0])).map(m => m[1]);

test("the order of the Zikr in its parts is exactly the app's stage order", async () => {
  const body = await get("oursheikh.wajidali.us");
  const live = body.slice(body.indexOf("id=\"sheikh-stage\""), body.indexOf("id=\"sheikh-side\""));
  const rail = [...live.matchAll(/<li data-stage="([a-z0-9-]+)" title=/g)].map(m => m[1]);
  // The side list (resting) is built from the same STAGES; the client script orders by it too.
  const track = [...body.matchAll(/<li data-stage="([a-z0-9-]+)"><span class="dot">/g)].map(m => m[1]);
  const order = JSON.parse(/const STAGE_ORDER = (\[[^\]]*\]);/.exec(body)[1]);
  assert.equal(rail.length, 20); assert.deepEqual(rail, track); assert.deepEqual(rail, order);
  assert.deepEqual([...live.matchAll(/<span class="gname"><span class="en">([^<]+)</g)].map(m => m[1]), ["Tasbihat", "Lataif", "Muraqabat", "Shajra", "Dua"]);
});

test("every live site shows its stage with the picture slot, the order of the Zikr and a polite announcement", async () => {
  // Our Sheikh's stage shows where a site lists Our Sheikh; namerica lists the North America Halqah only (owner 2026-11-17).
  for (const [name, withSheikh] of [["oursheikh", true], ["namerica", false], ["uk", true]]) {
    // namerica. now sends visitors to north-america. (owner 2026-11-17); its page is still drawn for previews.
    const body = name === "namerica" ? await get(PREVIEW, "/?site=namerica") : await get(`${name}.wajidali.us`);
    assert.equal(body.includes('id="sheikh-stage"'), withSheikh, `${name}: Our Sheikh's stage`);
    assert.equal(body.includes('data-join="our-sheikh"'), withSheikh, `${name}: Our Sheikh's Join button`);
    if (name === "namerica") assert.match(body, /data-join="north-america-evening-zikr"/);
    for (const id of withSheikh ? ["sheikh-stage", "p-stage"] : ["p-stage"]) {
      const screen = body.slice(body.indexOf(`id="${id}"`));
      assert.match(screen, /class="photo"><img alt="Hazrat Ameer Abdul Qadeer Awan \(MZA\)"/, `${name} ${id} picture`);
      assert.match(screen, /<ol class="rail" aria-label="The order of the Zikr">/, `${name} ${id} rail`);
      assert.match(screen, /class="say sr" role="status" aria-live="polite"/, `${name} ${id} announcement`);
    }
    assert.equal((body.match(/data-stage="latifa-7" title="7th Latifa"/g) ?? []).length, withSheikh ? 2 : 1);
    assert.match(body, /<span class="ur" lang="ur">مراقبات<\/span>/);
    for (const code of scripts(body)) assert.doesNotThrow(() => new Function(code), `${name}: an inline script does not parse`);
    assert.doesNotMatch(body, /naqshbandiaowaisiah\.us/);
  }
});

test("/broadcast keeps its 1920x1080 picture: Hazrat ji's picture and the card, no stage list", async () => {
  const body = await get("oursheikh.wajidali.us", "/broadcast?halqah=our-sheikh");
  assert.match(body, /<meta name="viewport" content="width=1920,height=1080">/);
  assert.match(body, /id="b-stage"[\s\S]*class="photo"/);
  assert.doesNotMatch(body, /class="rail"/);
  for (const code of scripts(body)) assert.doesNotThrow(() => new Function(code));
});

test("Our Sheikh's picture carries the Silsila's name on top and keeps a place for the leader under both cards; no name of its own (owner 2026-12-08)", async () => {
  const body = await get("oursheikh.wajidali.us", "/broadcast");
  assert.match(body, /<body class="sheikh">/);
  assert.match(body, /<header class="mast">[\s\S]*<b>Silsila Naqshbandia Owaisiah<\/b><span class="bar"><\/span><small>Our Sheikh<\/small>/);
  assert.match(body, /<div class="brandline">Silsila Naqshbandia Owaisiah · Our Sheikh<\/div>/);
  // The leader's place comes after the stage's card, inside the stage, and is empty and hidden as sent.
  assert.match(body, /class="now"[\s\S]*<div class="leader" hidden><span class="rank"><\/span><b class="name"><span class="who"><\/span><small><\/small><\/b><\/div>/);
  // The relay lays the leader's heading on the picture itself: the page draws none unless asked.
  assert.match(body, /const leader = null;/);
  platform.state.leader = "haleem";
  try {
    assert.match(await get("oursheikh.wajidali.us", "/broadcast"), /const leader = null;/);
    assert.match(await get("oursheikh.wajidali.us", "/broadcast?leader=live"), /const leader = undefined;/);
    const data = await (await sites.worker.fetch(new Request("https://oursheikh.wajidali.us/data.json"), platform.env)).json();
    assert.deepEqual(data.halqahs[0].live.leader, { key: "haleem", heading: "Zikr led by Khalifa-e-Majaz", name: "Haleem" });
    assert.equal("leaders" in data, false);
  } finally { platform.state.leader = null; }
  // A named leader, to look at one: the platform's own wording, never the page's.
  const named = await get("oursheikh.wajidali.us", "/broadcast?stage=latifa-1&leader=sheikh");
  assert.match(named, /const leader = \{"heading":"Sheikh-ul-Mukarram","name":"Hazrat Abdul Qadeer Awan","suffix":"MZA"\};/);
  for (const code of scripts(named)) assert.doesNotThrow(() => new Function(code));
  for (const path of ["/broadcast?leader=someone", "/broadcast?strip=someone", "/broadcast?stage=latifa-1&leader="]) {
    const reply = await sites.worker.fetch(new Request(`https://oursheikh.wajidali.us${path}`), platform.env);
    assert.equal(reply.status, 404, path); assert.equal(await reply.text(), "Unknown leader");
  }
  // A platform that lists no leaders (an older one) names nobody.
  platform.state.noLeaders = true;
  try {
    assert.equal((await sites.worker.fetch(new Request("https://oursheikh.wajidali.us/broadcast?leader=sheikh"), platform.env)).status, 404);
    assert.match(await get("oursheikh.wajidali.us", "/broadcast"), /const leader = null;/);
  } finally { platform.state.noLeaders = false; }
});

test("/broadcast?strip= is the leader's heading alone on black or white, for the relay's strips", async () => {
  for (const [on, colour] of [["black", "#000"], ["white", "#fff"], ["", "#000"]]) {
    const reply = await sites.worker.fetch(new Request(`https://oursheikh.wajidali.us/broadcast?strip=ghazi-faiz${on ? `&on=${on}` : ""}`), platform.env);
    assert.equal(reply.status, 200);
    const body = await reply.text();
    assert.ok(body.includes(`html,body{background:${colour}}</style>`), on);
    assert.match(body, /showLeader\(document\.getElementById\("b-stage"\), \{"heading":"Zikr led by Khalifa-e-Majaz","name":"Ghazi Faiz","suffix":""\}\);/);
    // Nothing else is on the page: no picture, no card, no top line, no sky.
    assert.doesNotMatch(body, /class="photo"|class="now"|class="mast"|id="sky"|class="aurora"|class="brandline"/);
    for (const code of scripts(body)) assert.doesNotThrow(() => new Function(code));
  }
});

test("the \"live from\" box at the foot of Our Sheikh's picture: drawn only when asked, its strips alone on black or white (owner 2026-12-10)", async () => {
  const BOX = '<div class="source"><i></i><span>Live from the Paltalk room</span><span>·</span><b>Our Sheikh</b></div>';
  // The relay lays it on, as the leader's heading: the picture itself carries none unless asked.
  for (const path of ["/broadcast", "/broadcast?stage=latifa-2", "/broadcast?stage=latifa-2&leader=sheikh", "/broadcast?source=nowhere"]) {
    assert.doesNotMatch(await get("oursheikh.wajidali.us", path), /class="source"/, path);
  }
  const looked = await get("oursheikh.wajidali.us", "/broadcast?stage=latifa-2&leader=ghazi-faiz&source=paltalk");
  assert.ok(looked.includes(BOX));
  assert.match(looked, /const leader = \{"heading":"Zikr led by Khalifa-e-Majaz","name":"Ghazi Faiz","suffix":""\};/);
  assert.ok((await get("oursheikh.wajidali.us", "/broadcast?source=app")).includes('<div class="source"><i></i><span>Live from the Darul Irfan</span><span>·</span><b>Our Sheikh</b></div>'));
  // The band and the leader's line stand 30 dots higher for it; the box sits at the foot.
  assert.match(looked, /\.sheikh \.stage\.on\{padding-top:130px;padding-bottom:204px\}/);
  assert.match(looked, /\.stage \.leader\{position:fixed;left:0;right:0;top:888px;/);
  assert.match(looked, /\.source\{position:fixed;z-index:4;left:50%;bottom:14px;/);
  for (const [on, colour] of [["black", "#000"], ["white", "#fff"], ["", "#000"]]) {
    const reply = await sites.worker.fetch(new Request(`https://oursheikh.wajidali.us/broadcast?strip=source-paltalk${on ? `&on=${on}` : ""}`), platform.env);
    assert.equal(reply.status, 200);
    const body = await reply.text();
    assert.ok(body.includes(`html,body{background:${colour}}</style>`), on);
    assert.ok(body.includes(BOX));
    assert.doesNotMatch(body, /class="photo"|class="now"|class="mast"|class="leader"|id="sky"|class="aurora"|class="brandline"|<script/);
  }
  const unknown = await sites.worker.fetch(new Request("https://oursheikh.wajidali.us/broadcast?strip=source-nowhere"), platform.env);
  assert.equal(unknown.status, 404); assert.equal(await unknown.text(), "Unknown source");
  // Another Halqah's picture never carries it.
  platform.state.otherLive = "north-america-evening-zikr";
  try {
    assert.doesNotMatch(await get(PREVIEW, "/broadcast?site=namerica&halqah=north-america-evening-zikr&source=paltalk"), /class="source"/);
  } finally { platform.state.otherLive = null; }
});

test("the apps' stage: ?source=live follows the live feed's source, ?fit=1 holds the page at 1920x1080 in a frame of any size (owner 2026-12-10)", async () => {
  // The live feed's state, as the listener key reads it: what the box follows.
  const real = globalThis.fetch, realNow = Date.now, asked = [];
  // The answer is kept 3 s: each step below is 3 s after the last.
  let clock = 2_000_000_000_000;
  Date.now = () => clock;
  const later = () => { clock += 3000; };
  let feed = { active: { source: "app" } };
  globalThis.fetch = async (input, init) => {
    const address = String(input instanceof Request ? input.url : input);
    if (!address.startsWith("https://feed.invalid/")) return real(input, init);
    asked.push({ address, key: new Headers(init?.headers).get("x-live-key") });
    if (feed instanceof Error) throw feed;
    return Response.json(feed);
  };
  try {
    const json = async (host, path) => (await sites.worker.fetch(new Request(`https://${host}${path}`), platform.env)).json();
    assert.equal((await json("oursheikh.wajidali.us", "/data.json?source=1")).source, "app");
    assert.deepEqual(asked, [{ address: "https://feed.invalid/api/state", key: "fixture-only" }]);
    // Within 3 s every viewer gets the same answer, the feed asked once; then it is asked again.
    feed = { active: { source: "paltalk" } };
    clock += 2999;
    const together = await Promise.all([1, 2, 3].map(() => json("oursheikh.wajidali.us", "/data.json?source=1")));
    assert.deepEqual(together.map(now => now.source), ["app", "app", "app"]);
    assert.equal(asked.length, 1);
    clock += 1;
    assert.equal((await json("oursheikh.wajidali.us", "/data.json?source=1")).source, "paltalk");
    assert.equal(asked.length, 2);
    for (const [answer, why] of [[{ active: { source: null } }, "nothing on air"], [{ active: { source: "elsewhere" } }, "a source with no box"],
      [{}, "no state"], [new Error("feed down"), "the feed unreachable"]]) {
      feed = answer;
      later();
      const now = await json("oursheikh.wajidali.us", "/data.json?source=1");
      assert.equal(now.source, null, why); assert.equal(now.ok, true, why);
    }
    // Only when asked, and only where Our Sheikh is listed: the other pages never call the feed.
    asked.length = 0;
    assert.equal("source" in await json("oursheikh.wajidali.us", "/data.json"), false);
    assert.equal("source" in await json("north-america.wajidali.us", "/data.json?source=1"), false);
    assert.deepEqual(asked, []);

    // The page: an empty box, filled by its script from data.json's source; the other boxes are unchanged.
    const page = await get("oursheikh.wajidali.us", "/broadcast?leader=live&source=live");
    assert.ok(page.includes('<div class="source" id="b-source" hidden></div>'));
    assert.match(page, /\.source\[hidden\]\{display:none\}/);
    assert.ok(page.includes('const sources = {"paltalk":["Live from the Paltalk room","Our Sheikh"],"app":["Live from the Darul Irfan","Our Sheikh"]};'));
    assert.ok(page.includes('fetch(sources ? "/data.json?source=1" : "/data.json"'));
    assert.ok(page.includes("const leader = undefined;"));
    for (const code of scripts(page)) assert.doesNotThrow(() => new Function(code));
    const plain = await get("oursheikh.wajidali.us", "/broadcast");
    assert.ok(plain.includes("const sources = null;")); assert.doesNotMatch(plain, /id="b-source"/);
    assert.doesNotMatch(await get("oursheikh.wajidali.us", "/broadcast?stage=latifa-2&source=live"), /class="source"><i>/);

    // ?fit=1: a frame holding the page itself, at its own size, scaled to fit; its own address alone may be framed.
    const reply = await sites.worker.fetch(new Request("https://oursheikh.wajidali.us/broadcast?fit=1&leader=live&source=live"), platform.env);
    assert.equal(reply.status, 200);
    const fit = await reply.text();
    // The frame's two addresses, the page's own: the 1920x1080 picture and the tall one (owner 2026-12-10);
    // its script sets the one its box wants.
    const frameTag = '<iframe id="stage" data-wide="/broadcast?leader=live&amp;source=live&amp;halqah=our-sheikh" data-tall="/broadcast?leader=live&amp;source=live&amp;halqah=our-sheikh&amp;tall=1" title="The Zikr';
    assert.ok(fit.includes(frameTag), fit.slice(fit.indexOf("<iframe"), fit.indexOf("</iframe>")));
    assert.doesNotMatch(fit.slice(fit.indexOf("<iframe"), fit.indexOf("</iframe>")), / src=/);
    assert.match(fit, /iframe\{position:absolute;left:0;top:0;width:1920px;height:1080px;border:0;transform-origin:0 0\}/);
    assert.match(fit, /<meta name="viewport" content="width=device-width,initial-scale=1">/);
    // The frame sits in a box fixed to the view that clips it, and is scaled to that box: a phone's web
    // view the size of a 16:9 box must not widen to the frame's 1920 dots (it zoomed in on a corner).
    assert.match(fit, /#fit\{position:fixed;left:0;top:0;right:0;bottom:0;overflow:hidden\}/);
    assert.match(fit, /<div id="fit"><iframe id="stage" /);
    assert.match(fit, /const w = box\.clientWidth, h = box\.clientHeight, tall = h > w;/);
    assert.match(fit, /const W = tall \? 1080 : 1920, H = tall \? 1920 : 1080, s = Math\.min\(w \/ W, h \/ H\);/);
    assert.doesNotMatch(fit, /fonts\.googleapis|class="stage"|<audio|<video/);
    for (const code of scripts(fit)) assert.doesNotThrow(() => new Function(code));
    const policy = reply.headers.get("content-security-policy");
    assert.match(policy, /frame-src 'self' https:\/\/www\.youtube-nocookie\.com https:\/\/www\.youtube\.com/);
    assert.match(policy, /default-src 'self'/);
    // Every other page keeps the policy it had: no frame of the site's own.
    const home = await sites.worker.fetch(new Request("https://oursheikh.wajidali.us/broadcast"), platform.env);
    assert.match(home.headers.get("content-security-policy"), /frame-src https:\/\/www\.youtube-nocookie\.com/);
    // A frame's address is the page's own: a strange Halqah goes back to the plain page, a stage is never framed.
    const stray = await sites.worker.fetch(new Request("https://oursheikh.wajidali.us/broadcast?fit=1&halqah=elsewhere"), platform.env, { redirect: "manual" });
    assert.equal(stray.status, 302);
    assert.doesNotMatch(await get("oursheikh.wajidali.us", "/broadcast?fit=1&stage=latifa-2"), /<iframe/);
    const quoted = await get("oursheikh.wajidali.us", '/broadcast?fit=1&leader=live&x="><script>');
    assert.doesNotMatch(quoted, /"><script>/);
  } finally {
    globalThis.fetch = real;
    Date.now = realNow;
  }
});

test("the apps' stage after 72's review (2026-12-10): a sky of 1920x1080 dots at most, the Shajra from the stage's own start, a heartbeat for the frame", async () => {
  const page = await get("oursheikh.wajidali.us", "/broadcast?leader=live&source=live");
  // The sky: no more dots than 1920x1080 whatever the screen (a phone at 3x drew 5760x3240); every other page's sky is as it was.
  assert.ok(page.includes("const r = Math.min(devicePixelRatio || 1, Math.max(1, Math.sqrt(2073600 / Math.max(1, innerWidth * innerHeight))));"));
  assert.ok(!page.includes("const r = devicePixelRatio || 1;"));
  assert.ok((await get("oursheikh.wajidali.us")).includes("const r = devicePixelRatio || 1;"));
  // The Shajra follows the stage's "at", at the page's own pace, and never on a picture drawn ahead of time.
  assert.match(page, /PER_LINE = 3\.8;/);
  assert.ok(page.includes("if (shown !== before && !preview) requestAnimationFrame(() => requestAnimationFrame(() => followShajra(h && h.stage)));"));
  assert.ok(page.includes("const began = Date.parse(s && s.at), from = Number.isFinite(began) && began <= Date.now() ? began : Date.now();"));
  // preview is read by show(), so it is there before show() first runs.
  assert.ok(page.indexOf("const preview = null;") > 0 && page.indexOf("const preview = null;") < page.indexOf("\n  show();\n"));
  // The heartbeat: only to a frame's holder, only the time, after each good answer.
  assert.ok(page.includes('function beat() { if (parent !== window) parent.postMessage({ type: "darul-irfan-stage", ok: true, at: Date.now() }, "*"); }'));
  assert.ok(page.includes("show(); beat(); }"));
  for (const code of scripts(page)) assert.doesNotThrow(() => new Function(code));
  // ?fit=1 passes on its own frame's heartbeat, and nothing else.
  const fit = await get("oursheikh.wajidali.us", "/broadcast?fit=1&leader=live&source=live");
  assert.ok(fit.includes('if (e.source === frame.contentWindow && e.data && e.data.type === "darul-irfan-stage" && parent !== window) parent.postMessage(e.data, "*");'));
  for (const code of scripts(fit)) assert.doesNotThrow(() => new Function(code));
});

test("the tall picture for a phone (owner 2026-12-10: \"1 card on top and 2nd down\"): 1080x1920, chosen by the frame's box, the 1920x1080 picture untouched", async () => {
  const wide = await get("oursheikh.wajidali.us", "/broadcast?halqah=our-sheikh&leader=live&source=live");
  const tall = await get("oursheikh.wajidali.us", "/broadcast?halqah=our-sheikh&leader=live&source=live&tall=1");
  // The tall page: its own size and class, its style added to the picture's own; the rest is the same page.
  assert.match(tall, /<meta name="viewport" content="width=1080,height=1920">/);
  assert.match(tall, /<body class="sheikh tall">/);
  assert.match(tall, /html,body\{width:1080px;height:1920px\}/);
  assert.match(tall, /\.tall\.sheikh \.stage \.photo\{left:60px;top:300px;translate:none;width:960px\}/);
  assert.match(tall, /\.tall \.mast\{top:48px;height:auto;flex-direction:column;gap:18px\}/);
  assert.ok(tall.includes('<div class="source" id="b-source" hidden></div>') && tall.includes('<div class="leader" hidden>'));
  for (const code of scripts(tall)) assert.doesNotThrow(() => new Function(code));
  // The 1920x1080 picture (YouTube's, the relay's, ?stage=, ?strip=) carries none of it.
  for (const page of [wide, await get("oursheikh.wajidali.us", "/broadcast?stage=latifa-2"), await get("oursheikh.wajidali.us", "/broadcast?strip=source-app&on=black")]) {
    assert.doesNotMatch(page, /\.tall|class="[^"]*tall|width=1080,height=1920/);
  }
  assert.match(wide, /<meta name="viewport" content="width=1920,height=1080">/);
  assert.match(wide, /<body class="sheikh">/);
  // Apart from its size, its class and its added style, the tall page is the wide page itself.
  assert.equal(tall.replace('<meta name="viewport" content="width=1080,height=1920">', "").replace(/\nhtml,body\{width:1080px;height:1920px\}[\s\S]*?<\/style>/, "</style>").replace(' class="sheikh tall"', ' class="sheikh"'),
    wide.replace('<meta name="viewport" content="width=1920,height=1080">', ""));
  // Another Halqah's tall page: its own class alone.
  assert.match(await get("north-america.wajidali.us", "/broadcast?halqah=north-america-evening-zikr&tall=1"), /<body class="tall">/);
  // The frame picks the shape from its box: taller than wide holds the tall page at 1080x1920, any other the
  // 1920x1080 one; a box that turns swaps the address and the size. The address itself names neither.
  const fit = await get("oursheikh.wajidali.us", "/broadcast?fit=1&leader=live&source=live&tall=1");
  assert.ok(fit.includes('data-wide="/broadcast?leader=live&amp;source=live&amp;halqah=our-sheikh" data-tall="/broadcast?leader=live&amp;source=live&amp;halqah=our-sheikh&amp;tall=1"'));
  assert.ok(fit.includes('if (shape !== (tall ? "tall" : "wide")) {'));
  assert.ok(fit.includes('frame.style.width = W + "px"; frame.style.height = H + "px";'));
  assert.ok(fit.includes("frame.src = frame.dataset[shape];"));
  // The heartbeat still passes through whichever page the frame holds.
  assert.ok(fit.includes('e.source === frame.contentWindow && e.data && e.data.type === "darul-irfan-stage"'));
  for (const code of scripts(fit)) assert.doesNotThrow(() => new Function(code));
});

test("the stage picture's faces come from the site itself, Google's own files and rules: nothing from a third party (owner's apps, 2026-12-10)", async () => {
  const { readFile } = await import("node:fs/promises");
  const pages = ["/broadcast", "/broadcast?leader=live&source=live", "/broadcast?stage=latifa-2", "/broadcast?strip=sheikh", "/broadcast?strip=source-app"];
  const faces = new Set();
  for (const path of pages) {
    const body = await get("oursheikh.wajidali.us", path);
    assert.doesNotMatch(body, /fonts\.googleapis|fonts\.gstatic|https:\/\/[^"' )]*\.woff2/, path);
    assert.match(body, /<style>\/\* The stage picture's faces, from the site itself \*\//, path);
    for (const family of ["Cormorant Garamond", "Inter", "Amiri", "Noto Nastaliq Urdu"]) assert.ok(body.includes(`font-family:'${family}'`), `${path} ${family}`);
    for (const m of body.matchAll(/src:url\(\/fonts\/([a-z0-9-]+\.woff2)\) format\('woff2'\)/g)) faces.add(m[1]);
  }
  // Its policy lets in no font host either (the fit frame's too); the other pages keep Google's.
  for (const path of [...pages, "/broadcast?fit=1&leader=live&source=live"]) {
    const policy = (await sites.worker.fetch(new Request(`https://oursheikh.wajidali.us${path}`), platform.env)).headers.get("content-security-policy");
    assert.doesNotMatch(policy, /fonts\.googleapis|fonts\.gstatic/, path);
    assert.match(policy, /font-src 'self' data:/, path);
    assert.match(policy, /default-src 'self'/, path);
  }
  const home = (await sites.worker.fetch(new Request("https://oursheikh.wajidali.us/method-of-zikr"), platform.env)).headers.get("content-security-policy");
  assert.match(home, /style-src 'self' 'unsafe-inline' https:\/\/fonts\.googleapis\.com/);
  assert.match(home, /font-src 'self' https:\/\/fonts\.gstatic\.com data:/);
  assert.equal(faces.size, 13);
  for (const name of faces) {
    const reply = await sites.worker.fetch(new Request(`https://oursheikh.wajidali.us/fonts/${name}`), platform.env);
    assert.equal(reply.status, 200, name);
    assert.equal(reply.headers.get("content-type"), "font/woff2");
    assert.equal(reply.headers.get("cache-control"), "public, max-age=31536000, immutable");
    const bytes = new Uint8Array(await reply.arrayBuffer());
    assert.deepEqual(bytes, new Uint8Array(await readFile(new URL(`../assets/faces/${name}`, import.meta.url))), name);
    assert.equal(String.fromCharCode(...bytes.slice(0, 4)), "wOF2", name);
  }
  // Each family's license goes with its files.
  for (const family of ["cormorantgaramond", "inter", "amiri", "notonastaliqurdu"]) {
    assert.match(await readFile(new URL(`../assets/faces/OFL-${family}.txt`, import.meta.url), "utf8"), /SIL OPEN FONT LICENSE Version 1\.1/);
  }
  // No other name is a face; the Qur'an face keeps its own address.
  const stray = await sites.worker.fetch(new Request("https://oursheikh.wajidali.us/fonts/other.woff2"), platform.env, { redirect: "manual" });
  assert.notEqual(stray.status, 200);
  assert.equal((await sites.worker.fetch(new Request("https://oursheikh.wajidali.us/fonts/indopak-quran.woff2"), platform.env)).status, 200);
});

test("the websites' own stage keeps the leader's place under both cards, before the order of the Zikr; another Halqah's picture is as it was", async () => {
  const body = await get("oursheikh.wajidali.us");
  for (const id of ["sheikh-stage", "p-stage"]) {
    const screen = body.slice(body.indexOf(`id="${id}"`));
    assert.ok(screen.indexOf('class="now"') < screen.indexOf('class="leader" hidden') && screen.indexOf('class="leader" hidden') < screen.indexOf('class="rail"'), id);
  }
  assert.match(body, /showLeader\(box, live \? \(o\.leader !== undefined \? o\.leader : live\.leader\) : null\);/);
  platform.state.otherLive = "north-america-evening-zikr";
  try {
    const other = await get(PREVIEW, "/broadcast?site=namerica&halqah=north-america-evening-zikr&leader=sheikh");
    assert.doesNotMatch(other, /<body class="sheikh">|<header class="mast">/);
    assert.match(other, /const leader = null;/);
    assert.match(other, /<div class="brandline">Naqshbandia Owaisiah · /);
  } finally { platform.state.otherLive = null; }
});

test("the platform's own stage picture is handed out from the site's own address; YouTube's is passed on as it is (owner 2026-12-08)", async () => {
  const ask = async path => sites.worker.fetch(new Request(`https://oursheikh.wajidali.us${path}`), platform.env);
  // YouTube's picture: its own address, as before.
  assert.equal((await (await ask("/data.json")).json()).picture, PICTURE);
  platform.state.picture = KEPT_ADDRESS;
  try {
    const data = await (await ask("/data.json")).json();
    assert.equal(data.picture, `/pictures/${KEPT_PICTURE}`); assert.equal(data.pictureFallback, `/pictures/${KEPT_PICTURE}`);
    // No page names the platform's address: not the home page, not the stream's picture.
    for (const path of ["/", "/broadcast", "/broadcast?stage=latifa-1"]) {
      const body = await (await ask(path)).text();
      assert.ok(body.includes(`/pictures/${KEPT_PICTURE}`), path); assert.ok(!body.includes("darul-irfan-platform"), path);
    }
    const picture = await ask(`/pictures/${KEPT_PICTURE}`);
    assert.equal(picture.status, 200); assert.equal(picture.headers.get("content-type"), "image/jpeg");
    assert.equal(picture.headers.get("cache-control"), "public,max-age=31536000,immutable"); assert.equal(picture.headers.get("x-content-type-options"), "nosniff");
    assert.deepEqual([...new Uint8Array(await picture.arrayBuffer())], [0xff, 0xd8, 0xff, 0xd9]);
    const head = await sites.worker.fetch(new Request(`https://oursheikh.wajidali.us/pictures/${KEPT_PICTURE}`, { method: "HEAD" }), platform.env);
    assert.equal(head.status, 200); assert.equal(head.headers.get("content-length"), "4"); assert.equal((await head.arrayBuffer()).byteLength, 0);
  } finally { platform.state.picture = PICTURE; }
  // A name the platform does not keep, and a path that is no picture's name.
  assert.equal((await ask("/pictures/our-sheikh-hd-00000000.jpg")).status, 404);
  const other = await sites.worker.fetch(new Request("https://oursheikh.wajidali.us/pictures/..%2Fv1%2Flive", { redirect: "manual" }), platform.env);
  assert.equal(other.status, 302);
});

test("a stage title can never close the script it travels in, on /broadcast or the home page", async () => {
  const title = "</script><script>alert(1)</script>";
  const env = { ...platform.env, API: { fetch: async request => {
    if (new URL(request.url).pathname === "/v1/public/live") return Response.json({ halqahs: [{ id: "our-sheikh", name: "Our Sheikh", live: { kind: "zikr" }, stage: { stageID: "maiyyat", title, at: "x" } }] });
    return Response.json({});
  } } };
  for (const path of ["/broadcast", "/"]) {
    const body = await (await sites.worker.fetch(new Request(`https://oursheikh.wajidali.us${path}`), env)).text();
    assert.doesNotMatch(body, /<script>alert\(1\)/, path);
    assert.match(body, /\\u003c\/script>\\u003cscript>alert/, path);
  }
});

test("data.json tells a platform failure from 'not live': a 503 with ok:false, never live:null as an answer", async () => {
  const fetchOf = live => ({ ...platform.env, API: { fetch: async request => {
    if (new URL(request.url).pathname === "/v1/public/live") return live();
    return Response.json({});
  } } });
  const ask = async env => sites.worker.fetch(new Request("https://oursheikh.wajidali.us/data.json"), env);
  for (const failing of [() => new Response("D1 error", { status: 500 }), () => { throw new Error("binding down"); }, () => Response.json({})]) {
    const reply = await ask(fetchOf(failing));
    assert.equal(reply.status, 503);
    assert.equal((await reply.json()).ok, false);
  }
  const fine = await ask(platform.env);
  assert.equal(fine.status, 200);
  assert.equal((await fine.json()).ok, true);
});

test("the return to the 1st Latifa is the 1st Latifa on the stage, and the Shajra rolls at the measured pace", async () => {
  const body = await get("oursheikh.wajidali.us");
  assert.doesNotMatch(body, /data-stage="raabta"/);
  assert.match(body, /const STAGE_ALIASES = \{"raabta":"latifa-1"\};/);
  assert.match(body, /SHAJRA_LINES\.length \* 3\.8\)/);
  // The relay's ready pictures still resolve an old "raabta" name, as the 1st Latifa.
  const reply = await sites.worker.fetch(new Request("https://oursheikh.wajidali.us/broadcast?stage=raabta"), platform.env);
  assert.equal(reply.status, 200);
  assert.match(await reply.text(), /"stageID":"latifa-1"/);
  // The room closed before a dua was shown: the platform's "ended" card.
  const ended = await sites.worker.fetch(new Request("https://oursheikh.wajidali.us/broadcast?stage=ended"), platform.env);
  assert.equal(ended.status, 200);
  assert.match(await ended.text(), /"title":"The Zikr has ended"/);
});

test("north-america. is the North America Halqah in the owner's Zikr interface (owner 2026-11-17)", async () => {
  platform.state.times = [{ title: "Halqah Zikr", weekdays: [1, 2, 3, 4, 5, 6, 7], hour: 19, minute: 0, timeZone: "America/Los_Angeles", durationMinutes: 30 }];
  const body = await get("north-america.wajidali.us");
  for (const id of ["screen-name", "screen-joined", "videoPanel", "zVideo", "zSoon", "zChip", "plist", "nameInput", "joined-name"]) {
    assert.match(body, new RegExp(`id="${id}"`), id);
  }
  // The owner's trimmed page (2026-11-18): the name first, then the Zikr's name, who joined, live or not, the video, participants.
  assert.match(body, /<section class="screen active" id="screen-name"/);
  assert.match(body, /id="joined-title">North America Evening Zikr<\/h1>/);
  assert.match(body, /Joined as <b id="joined-name"><\/b> - <a href="#name" data-change-name>Change name<\/a>/);
  assert.match(body, /class="zchip off" id="zChip" role="status">Zikr not live</);
  assert.match(body, /\.zchip\.on\{color:#bbf7d0/);
  // The Halqah's schedule where the video plays, while nothing plays (owner 2026-11-18), and Leave Zikr.
  assert.match(body, /<div class="soon" id="zSoon"><div class="eyebrow">North America Schedule<\/div>/);
  assert.match(body, /id="leaveBtn">Leave Zikr</);
  for (const gone of ["<nav", "<footer", "screen-landing", "countdownPanel", "z-stage", "/method-of-zikr", "/shajra", "Follow along with the Halqah", "Muraqabat"]) {
    assert.ok(!body.includes(gone), gone);
  }
  assert.match(body, /\.participants\{padding:0/);
  // The screen stays on while a visitor is in the Zikr (owner 2026-11-18).
  assert.match(body, /navigator\.wakeLock\.request\("screen"\)/);
  // "Unmute Audio" under the video, only while it plays with no sound; no mute toggle (owner 2026-11-18).
  assert.match(body, /<\/div><\/div>\s*<div class="sound-row" id="zSoundRow" hidden><button type="button" class="btn btn-gold" id="zSound" hidden>Unmute Audio<\/button>/);
  assert.doesNotMatch(body, /Mute Audio"/);
  assert.doesNotMatch(body, /Tap for sound/);
  // The sites' own dark theme with its motion: aurora, rising motes, pattern, shining gold.
  for (const part of ['<div class="aurora">', '<canvas id="sky"', '<svg class="pattern"', 'class="shine"']) assert.ok(body.includes(part), part);
  // No emblem on the page for now (owner 2026-11-18).
  assert.doesNotMatch(body, /seal\.webp"|class="emblem/);
  // The other sites keep their header.
  assert.match(await get("uk.wajidali.us"), /<nav class="top">/);
  // The Sheikh's saying in the Method of Zikr is an upright card, not an italic quotation.
  const method = await get("north-america.wajidali.us", "/method-of-zikr");
  assert.doesNotMatch(method, /<blockquote|font-style:italic/);
  assert.match(method, /class="entry saying"/);
  for (const path of ["/method-of-zikr", "/shajra"]) assert.doesNotMatch(await get("north-america.wajidali.us", path), /<footer/, path);
  assert.match(await get("uk.wajidali.us", "/shajra"), /<footer/);
  // Live only: no video is ever embedded (the word appears only in comments).
  // No player in the markup itself: the page adds one only while the Halqah plays a YouTube video.
  assert.doesNotMatch(body, /our-sheikh|sheikh-stage|<iframe|naqshbandiaowaisiah\.us/i);
  for (const code of scripts(body)) assert.doesNotThrow(() => new Function(code), "an inline script does not parse");
  const initial = JSON.parse(/<script type="application\/json" id="initial">([^<]*)<\/script>/.exec(body)[1]);
  assert.equal(initial.halqahID, "north-america-evening-zikr");
  assert.match(initial.halqahs[0].next.label, /^Every day at 7:00 PM P[SD]T$/);
  assert.deepEqual(initial.halqahs[0].schedule.map(l => l.replace(/P[SD]T/, "PT")), ["Every day at 7:00 PM PT"]);
  // namerica.'s own page (a preview now: the name itself sends visitors to north-america.).
  const namerica = await get(PREVIEW, "/?site=namerica");
  assert.match(namerica, /data-join="north-america-evening-zikr"/);
  assert.doesNotMatch(namerica, /screen-landing/);
  // data.json carries the next Zikr there only.
  const json = JSON.parse(await get("north-america.wajidali.us", "/data.json"));
  assert.ok(json.halqahs[0].next.startsAt);
  assert.equal(JSON.parse(await get("namerica.wajidali.us", "/data.json")).halqahs[0].next, undefined);
});

test("the Zikr page joins with a name alone: the place comes from Cloudflare", async () => {
  const join = (host, body, cf) => sites.worker.fetch(Object.assign(new Request(`https://${host}/join/north-america-evening-zikr`,
    { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) }), {}), platform.env);
  const request = new Request("https://north-america.wajidali.us/join/north-america-evening-zikr",
    { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ name: "Fatima", guestSecret: "a".repeat(64), participants: true }) });
  Object.defineProperty(request, "cf", { value: { country: "CA", city: "Toronto" } });
  assert.equal((await sites.worker.fetch(request, platform.env)).status, 200);
  assert.deepEqual(platform.state.lastVisit.body, { name: "Fatima", guestSecret: "a".repeat(64), participants: true, city: "Toronto", countryCode: "CA" });
  // namerica.'s own form still sends its own place, untouched.
  await join("namerica.wajidali.us", { name: "Omar", city: "Boston", countryCode: "US", guestSecret: "a".repeat(64) });
  assert.deepEqual(platform.state.lastVisit.body, { name: "Omar", city: "Boston", countryCode: "US", guestSecret: "a".repeat(64) });
});

test("the Tasbihat are set in the app's Quran face on the Method of Zikr and the live stage, not on /broadcast (owner 2026-11-17)", async () => {
  const font = await sites.worker.fetch(new Request("https://north-america.wajidali.us/fonts/indopak-quran.woff2"), platform.env);
  assert.equal(font.status, 200);
  assert.equal(font.headers.get("content-type"), "font/woff2");
  assert.ok((await font.arrayBuffer()).byteLength > 50000);
  for (const [host, path] of [["north-america.wajidali.us", "/method-of-zikr"], ["oursheikh.wajidali.us", "/method-of-zikr"], ["oursheikh.wajidali.us", "/"]]) {
    assert.match(await get(host, path), /@font-face\{font-family:IndoPakQuran;src:url\(\/fonts\/indopak-quran\.woff2\)/, host + path);
  }
  assert.match(await get("oursheikh.wajidali.us", "/method-of-zikr"), /\.entry\.arabic-line\{[^}]*font-family:IndoPakQuran/);
  assert.doesNotMatch(await get("oursheikh.wajidali.us", "/broadcast"), /IndoPakQuran/);
  const response = await sites.worker.fetch(new Request("https://oursheikh.wajidali.us/method-of-zikr"), platform.env);
  assert.match(response.headers.get("content-security-policy"), /font-src 'self'/);
});

test("north-america. alone is told the YouTube video its Halqah plays, and may let that player start (owner 2026-11-17)", async () => {
  platform.state.playing = { videoID: "yuQSH_D2iMo", title: "Online Zikr", positionSeconds: 125, paused: false, at: new Date().toISOString(), mark: "0|0||0" };
  const json = JSON.parse(await get("north-america.wajidali.us", "/data.json"));
  assert.equal(json.halqahs[0].playing.videoID, "yuQSH_D2iMo");
  assert.equal(JSON.parse(await get("namerica.wajidali.us", "/data.json")).halqahs[0].playing, undefined);
  assert.doesNotMatch(await get(PREVIEW, "/?site=namerica"), /youtube-nocookie\.com\/embed/);
  const page = await sites.worker.fetch(new Request("https://north-america.wajidali.us/"), platform.env);
  assert.match(page.headers.get("permissions-policy"), /autoplay=\(self "https:\/\/www\.youtube-nocookie\.com"\)/);
  const other = await sites.worker.fetch(new Request("https://uk.wajidali.us/"), platform.env);
  assert.match(other.headers.get("permissions-policy"), /autoplay=\(self\)$/);
  platform.state.playing = null;
});

test("namerica. sends its visitors to north-america., keeping what an open page still asks for (owner 2026-11-17)", async () => {
  const at = (url, init) => sites.worker.fetch(new Request(url, init), platform.env);
  for (const [from, to] of [["https://namerica.wajidali.us/", "https://north-america.wajidali.us/"],
    ["https://namerica.wajidali.us/shajra", "https://north-america.wajidali.us/shajra"],
    ["https://namerica.wajidali.us/method-of-zikr?x=1", "https://north-america.wajidali.us/method-of-zikr?x=1"]]) {
    const r = await at(from, { redirect: "manual" });
    assert.equal(r.status, 302, from);
    assert.equal(r.headers.get("location"), to);
  }
  assert.equal((await at("https://namerica.wajidali.us/data.json")).status, 200);
  const joined = await at("https://namerica.wajidali.us/join/north-america-evening-zikr", { method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify({ name: "Omar", city: "Boston", countryCode: "US", guestSecret: "a".repeat(64) }) });
  assert.equal(joined.status, 200);
  // The app's showcase links north-america. itself; the Zikr sites link no Halqah's page (owner 2026-12-07).
  const demo = await get("app-demo.wajidali.us");
  assert.match(demo, /https:\/\/north-america\.wajidali\.us/);
  assert.doesNotMatch(demo, /https:\/\/namerica\./);
  assert.doesNotMatch(await get("uk.wajidali.us"), /north-america\.|namerica\./);
  // The closed domain stays closed.
  assert.equal((await at("https://namerica.naqshbandiaowaisiah.us/", { redirect: "manual" })).status, 404);
});

test("oursheikh. and uk. show Our Sheikh's Zikr alone: no Halqah is listed, linked or joined (owner 2026-12-07)", async () => {
  // Even while a Halqah's own Zikr is live on the platform.
  platform.state.otherLive = "united-kingdom";
  const seen = body => body.replace(/<script\b[\s\S]*?<\/script>/g, "").replace(/<style\b[\s\S]*?<\/style>/g, "").replace(/<[^>]+>/g, " ");
  for (const name of ["oursheikh", "uk"]) {
    const host = `${name}.wajidali.us`;
    const body = await get(host);
    assert.deepEqual([...body.matchAll(/data-join="([^"]+)"/g)].map(m => m[1]), ["our-sheikh"], `${name}: the only Zikr to join is Our Sheikh's`);
    assert.doesNotMatch(body, /<section id="halqahs"|<article class="halqah|href="\/?#halqahs"/, `${name}: Halqah cards, section or link`);
    for (const path of ["/", "/method-of-zikr", "/shajra"]) {
      const page = path === "/" ? body : await get(host, path);
      assert.doesNotMatch(seen(page), /Halqah/i, `${name}${path} names a Halqah`);
      // No link to another site: the footer keeps the Method of Zikr and the Shajra only.
      assert.doesNotMatch(page, /href="https:\/\/(?:oursheikh|uk|namerica|north-america)\./, `${name}${path} links another site`);
      assert.match(page, /<footer>[\s\S]*href="\/method-of-zikr"[\s\S]*href="\/shajra"[\s\S]*<\/footer>/, `${name}${path} footer`);
    }
    const json = JSON.parse(await get(host, "/data.json"));
    assert.deepEqual(json.halqahs.map(h => h.id), ["our-sheikh"], `${name}: data.json`);
    // A Halqah is not joined from these sites, and its stage is not offered for the stream's picture.
    for (const id of ["united-kingdom", "north-america-evening-zikr", "usa"]) {
      for (const kind of ["join", "presence"]) {
        const reply = await sites.worker.fetch(new Request(`https://${host}/${kind}/${id}`, { method: "POST", headers: { "content-type": "application/json" },
          body: JSON.stringify({ name: "Omar", city: "Leeds", countryCode: "GB", guestSecret: "a".repeat(64) }) }), platform.env);
        assert.equal(reply.status, 404, `${name} ${kind} ${id}`);
      }
      const stream = await sites.worker.fetch(new Request(`https://${host}/broadcast?halqah=${id}`, { redirect: "manual" }), platform.env);
      assert.equal(stream.status, 302, `${name} broadcast ${id}`);
    }
  }
  // The United Kingdom site reads as Our Sheikh's Zikr, under its own name.
  const uk = await get("uk.wajidali.us");
  assert.match(uk, /<title>United Kingdom · Naqshbandia Owaisiah<\/title>/);
  assert.match(uk, /Live Zikr with Hazrat Ameer Abdul Qadeer Awan \(MZA\)/);
  assert.match(uk, /href="\/method-of-zikr">Method of Zikr<\/a>/);
  platform.state.otherLive = undefined;
});
