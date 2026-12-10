// The leader's heading for the relay's picture, captured from /broadcast?strip=:
// each leader's heading alone, once on black and once on white, 1920x1080, in a
// real browser. Tools/LiveRelay/tools/leader_strips.py makes the relay's strips
// (relay/leader/<key>.png) from the pairs.
//
// By default the pages come from this source and a mock platform (the wording as
// Server/src/zikrLeaders.ts has it); with DARUL_STRIPS_BASE they come from a
// running site, whose wording is the platform's own:
//
//   $env:DARUL_PLAYWRIGHT_MODULE = 'C:/path/to/playwright/index.mjs'
//   $env:DARUL_STRIPS_BASE = 'https://oursheikh.wajidali.us'   # optional
//   node Sites/tests/leader-strips.mjs C:/path/to/out [sheikh ghazi-faiz haleem source-paltalk source-app]
//
// Also written, to check the strips by: <key>-check.png, the same heading on the
// page's own green (#0a3b2c), which neither of the two pictures holds.
import { createServer } from "node:http";
import { mkdir } from "node:fs/promises";
import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { LEADERS, loadSites, mockPlatform } from "./stage-harness.mjs";

if (!process.env.DARUL_PLAYWRIGHT_MODULE) throw new Error("Set DARUL_PLAYWRIGHT_MODULE to an existing Playwright index.mjs");
const [out, ...asked] = process.argv.slice(2);
if (!out) throw new Error("Give the folder the pictures go to");
const keys = asked.length ? asked : LEADERS.map(l => l.key);
const { chromium } = await import(pathToFileURL(resolve(process.env.DARUL_PLAYWRIGHT_MODULE)).href);
await mkdir(out, { recursive: true });

let base = process.env.DARUL_STRIPS_BASE?.replace(/\/+$/, ""), close = async () => {};
if (!base) {
  const sites = await loadSites(), platform = mockPlatform();
  const server = createServer(async (req, res) => {
    try {
      const r = await sites.worker.fetch(new Request(`https://oursheikh.wajidali.us${req.url}`), platform.env);
      res.writeHead(r.status, Object.fromEntries(r.headers)); res.end(Buffer.from(await r.arrayBuffer()));
    } catch (error) { res.writeHead(500); res.end(String(error)); }
  });
  await new Promise(ok => server.listen(0, "127.0.0.1", ok));
  base = `http://127.0.0.1:${server.address().port}`;
  close = async () => { server.close(); await sites.close(); };
}

const browser = await chromium.launch({ ...(process.env.DARUL_BROWSER_CHANNEL ? { channel: process.env.DARUL_BROWSER_CHANNEL } : {}) });
try {
  for (const key of keys) {
    for (const on of ["black", "white", "check"]) {
      const context = await browser.newContext({ viewport: { width: 1920, height: 1080 }, deviceScaleFactor: 1 });
      const page = await context.newPage();
      const reply = await page.goto(`${base}/broadcast?strip=${encodeURIComponent(key)}&on=${on === "white" ? "white" : "black"}`, { waitUntil: "load" });
      if (reply.status() !== 200) throw new Error(`${key}: the strip page answered ${reply.status()}`);
      if (on === "check") await page.addStyleTag({ content: "html,body{background:#0a3b2c!important}" });
      await page.evaluate(() => document.fonts.ready);
      await page.waitForTimeout(800);
      // A source-<source> key is the "live from" box (owner 2026-12-10), not a leader's heading.
      const said = key.startsWith("source-")
        ? await page.evaluate(() => [...document.querySelectorAll(".source span, .source b")].map(el => el.textContent))
        : await page.evaluate(() => [...document.querySelectorAll(".leader .rank, .leader .who, .leader small")].map(el => el.textContent));
      if (!(key.startsWith("source-") ? said[0] : said[1])) throw new Error(`${key}: the page shows no ${key.startsWith("source-") ? "box" : "name"}`);
      await page.screenshot({ path: join(out, `${key}-${on}.png`) });
      if (on === "black") console.log(key, JSON.stringify(said));
      await context.close();
    }
  }
} finally { await browser.close(); await close(); }
