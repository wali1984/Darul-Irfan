// markaz.wajidali.us in a real browser, with the real platform Worker behind it (see
// markaz-harness.mjs): sign-in by a code approved from the app, a member with no role, a reviewer
// reading, marking and correcting (a translation and a page part by part), the Markaz returning
// and approving, a change to Arabic going on to the app's admins, publishing, what the apps are
// then sent, People and Settings; with screenshots at desktop and phone width. The site's
// requests are answered by the Worker itself (Playwright routes https://markaz.wajidali.us to
// it), so cookies are real HTTPS cookies. Never contacts the platform.
//
//   $env:DARUL_PLAYWRIGHT_MODULE = 'C:/path/to/playwright/index.mjs'
//   $env:DARUL_PLATFORM_SRC = 'C:/path/to/Server'        # the platform source with /v1/console
//   $env:DARUL_MARKAZ_SHOTS = 'C:/path/to/screenshots'   # optional
//   node Sites/tests/markaz-browser.mjs
import { mkdir } from "node:fs/promises";
import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import assert from "node:assert/strict";
import { APPROVER, loadConsole, OUTSIDER, OWNER, REVIEWER } from "./markaz-harness.mjs";

if (!process.env.DARUL_PLAYWRIGHT_MODULE) throw new Error("Set DARUL_PLAYWRIGHT_MODULE to an existing Playwright index.mjs");
const { chromium } = await import(pathToFileURL(resolve(process.env.DARUL_PLAYWRIGHT_MODULE)).href);
const shots = resolve(process.env.DARUL_MARKAZ_SHOTS ?? "markaz-shots");
await mkdir(shots, { recursive: true });
const rig = await loadConsole();
const ORIGIN = "https://markaz.wajidali.us";
const problems = [];
const check = async (name, run) => { await run(); console.log("ok -", name); };
const TARAJUM = "translation:akram-ut-tarajum-ur", BOOK = "book:test-book";

const browser = await chromium.launch({ ...(process.env.DARUL_BROWSER_CHANNEL ? { channel: process.env.DARUL_BROWSER_CHANNEL } : {}) });
async function open({ width = 1440, height = 900 } = {}) {
  const context = await browser.newContext({ viewport: { width, height }, deviceScaleFactor: 1, timezoneId: "Asia/Karachi", locale: "en-GB" });
  await context.route("**/*", async route => {
    const request = route.request(), url = new URL(request.url());
    if (url.origin === ORIGIN) {
      const body = request.postDataBuffer();
      const response = await rig.sites.fetch(new Request(url, { method: request.method(), headers: await request.allHeaders(), ...(body ? { body } : {}) }), rig.sitesEnv);
      const headers = {};
      response.headers.forEach((value, key) => { headers[key] = value; });
      return route.fulfill({ status: response.status, headers, body: Buffer.from(await response.arrayBuffer()) });
    }
    // The fonts load when the network allows; nothing else leaves the machine.
    if (url.hostname === "fonts.googleapis.com" || url.hostname === "fonts.gstatic.com") return route.continue().catch(() => route.abort());
    return route.abort();
  });
  const page = await context.newPage();
  page.on("console", message => { if (message.type() === "error" && !/Failed to load resource|ERR_FAILED|net::/.test(message.text())) problems.push(`console: ${message.text()}`); });
  page.on("pageerror", error => problems.push(`page error: ${error.message}`));
  return { context, page };
}
/** Signs a browser in as a member: the page shows a code, the member approves it on their phone. */
async function signIn(page, member) {
  await page.goto(ORIGIN + "/");
  await page.getByRole("button", { name: "Approve from the app" }).click();
  await page.waitForFunction(() => /^[A-Z0-9]{4}-[A-Z0-9]{4}$/.test(document.querySelector(".code")?.textContent ?? ""));
  const code = await page.locator(".code").textContent();
  const approved = await rig.asPhone(member, "POST", "/v1/members/computer-link/approve", { code });
  assert.equal(approved.status, 200, JSON.stringify(approved.body));
}
const shot = (page, name) => page.screenshot({ path: join(shots, `${name}.png`), fullPage: false });

try {
  await check("the page is closed to other sites and keeps its session from scripts", async () => {
    const response = await rig.sites.fetch(new Request(ORIGIN + "/"), rig.sitesEnv);
    assert.equal(response.status, 200);
    assert.match(response.headers.get("content-security-policy"), /default-src 'none'/);
    assert.match(response.headers.get("x-robots-tag"), /noindex/);
    assert.equal((await rig.sites.fetch(new Request(ORIGIN + "/api/works"), rig.sitesEnv)).status, 401);
    const forged = await rig.sites.fetch(new Request(ORIGIN + "/api/publish", { method: "POST", headers: { cookie: `__Host-di_markaz=${"a".repeat(64)}` }, body: "{}" }), rig.sitesEnv);
    assert.equal(forged.status, 403);
    assert.equal((await rig.sites.fetch(new Request(ORIGIN + "/api/members"), rig.sitesEnv)).status, 401);
  });

  // The app's admin gives the roles first (from the console itself, below, the owner adds one more).
  assert.equal((await rig.asPhone(OWNER, "POST", "/v1/console/people", { memberID: REVIEWER, role: "reviewer" })).status, 200);
  assert.equal((await rig.asPhone(OWNER, "POST", "/v1/console/people", { memberID: APPROVER, role: "approver" })).status, 200);

  await check("a member without a role is told so and sees no text", async () => {
    const { context, page } = await open();
    await page.goto(ORIGIN + "/");
    await shot(page, "01-sign-in");
    await signIn(page, OUTSIDER);
    await page.getByRole("heading", { name: "No role yet" }).waitFor();
    assert.equal(await page.locator(".work").count(), 0);
    await shot(page, "02-no-role");
    await context.close();
  });

  const reviewer = await open();
  await check("a reviewer signs in and finds the texts by group", async () => {
    await signIn(reviewer.page, REVIEWER);
    await reviewer.page.getByRole("heading", { name: "The Silsila's texts" }).waitFor();
    await reviewer.page.locator(".work").first().waitFor();
    const cookies = await reviewer.context.cookies(ORIGIN);
    const session = cookies.find(cookie => cookie.name === "__Host-di_markaz");
    assert.ok(session && session.httpOnly && session.secure && session.sameSite === "Strict");
    assert.equal(await reviewer.page.getByRole("link", { name: "People" }).count(), 0);
    assert.equal(await reviewer.page.getByRole("link", { name: "Settings" }).count(), 0);
    await shot(reviewer.page, "03-texts");
  });

  if (!rig.usesBuiltBaseline) {
    await check("a reviewer marks an ayah read and corrects another", async () => {
      const page = reviewer.page;
      await page.goto(`${ORIGIN}/#/text/${encodeURIComponent(TARAJUM)}`);
      const first = page.locator(".unit").filter({ has: page.getByRole("heading", { name: "1:1", exact: true }) });
      await first.waitFor();
      assert.match(await first.locator(".text.quran").textContent(), /بِسْمِ/);
      await first.getByRole("button", { name: "Mark as read" }).click();
      await first.locator(".state.read").waitFor();
      const second = page.locator(".unit").filter({ has: page.getByRole("heading", { name: "1:2", exact: true }) });
      await second.getByRole("button", { name: "Correct" }).click();
      const area = second.locator("textarea.text");
      assert.equal(await area.inputValue(), "سب تعریفیں اللہ کے لیے ہیں جو تمام جہانوں کے پروردگار ہے۔");
      await area.fill("سب تعریفیں اللہ کے لیے ہیں جو تمام جہانوں کے پروردگار ہیں۔");
      await second.getByPlaceholder(/A note for the Markaz/).fill("ہے کی جگہ ہیں، مطبوعہ نسخے کے مطابق");
      await shot(page, "04-correcting-a-translation");
      await second.getByRole("button", { name: "Send to the Markaz" }).click();
      await second.locator(".state.wait").filter({ hasText: "Waiting for the Markaz" }).first().waitFor();
      assert.equal(await second.locator(".diff ins").textContent(), "ہیں۔");
      assert.equal(await second.locator(".diff del").textContent(), "ہے۔");
      await shot(page, "05-correction-waiting");
    });

    await check("a reviewer corrects a page part by part, and the Arabic stays locked", async () => {
      const page = reviewer.page;
      await page.goto(`${ORIGIN}/#/text/${encodeURIComponent(BOOK)}`);
      const first = page.locator(".unit").filter({ has: page.getByRole("heading", { name: "Page 1", exact: true }) });
      await first.waitFor();
      assert.equal(await first.locator(".part").count(), 4);
      assert.equal(await first.getByRole("link", { name: /Printed page/ }).getAttribute("href"), "https://example.org/test.pdf#page=1");
      await first.getByRole("button", { name: "Correct" }).click();
      const rows = first.locator(".prow");
      assert.equal(await rows.count(), 4);
      assert.equal(await rows.nth(2).locator("textarea").getAttribute("readonly"), "");
      // A blank line in the second part makes it two parts of the same kind.
      await rows.nth(1).locator("textarea").fill("اللہ کریم نے ارشاد فرمایا کہ میرا ذکر کرو میں تمہارا ذکر کروں گا۔\n\nیہ بہت بڑی سعادت ہے جو بندے کو نصیب ہوتی ہے۔");
      await shot(page, "06-correcting-a-page");
      await first.getByRole("button", { name: "Send to the Markaz" }).click();
      await first.locator(".state").filter({ hasText: "Parts changed" }).waitFor();
      const sent = await rig.asPhone(REVIEWER, "GET", `/v1/console/state?work=${BOOK}&chunk=1`);
      assert.equal(sent.body.edits[0].layout, "hppap");
      assert.equal(sent.body.edits[0].arabicChanged, false);
    });

    await check("a second correction by the reviewer touches the Arabic and says so", async () => {
      const page = reviewer.page;
      const second = page.locator(".unit").filter({ has: page.getByRole("heading", { name: "Page 2", exact: true }) });
      await second.getByRole("button", { name: "Correct" }).click();
      await second.locator(".prow textarea").fill("دوسرا صفحہ جس میں ایک ہی پیراگراف ہے اور بِسْمِ اللّٰہِ بھی۔");
      await second.getByRole("button", { name: "Send to the Markaz" }).click();
      await second.locator(".state.bad").filter({ hasText: "Touches Arabic" }).waitFor();
    });

    const approver = await open();
    await check("the Markaz sees what waits, returns one and approves the rest", async () => {
      const page = approver.page;
      await signIn(page, APPROVER);
      await page.getByRole("link", { name: /To decide/ }).click();
      await page.locator(".qitem").nth(2).waitFor();
      assert.equal(await page.locator(".qitem").count(), 3);
      assert.match(await page.locator("#nav .count").first().textContent(), /3/);
      await shot(page, "07-to-decide");
      const ayah = page.locator(".qitem").filter({ has: page.locator(".place", { hasText: "Akram-ut-Tarajum" }) });
      await ayah.getByRole("button", { name: "Return" }).click();
      await page.locator("dialog textarea").fill("مطبوعہ نسخہ دوبارہ دیکھ لیں");
      await page.locator("dialog").getByRole("button", { name: "Return" }).click();
      await page.locator(".qitem").nth(1).waitFor();
      await page.waitForFunction(() => document.querySelectorAll(".qitem").length === 2);
      const pageOne = page.locator(".qitem").filter({ has: page.locator(".place", { hasText: "Page 1" }) });
      await pageOne.getByRole("button", { name: "Approve" }).click();
      await page.waitForFunction(() => document.querySelectorAll(".qitem").length === 1);
      // The change to Arabic is approved by the Markaz, and then waits for the app's admins.
      await page.locator(".qitem").getByRole("button", { name: "Approve" }).click();
      await page.getByText("Nothing here.").waitFor();
      const state = await rig.asPhone(APPROVER, "GET", "/v1/console/access");
      assert.deepEqual({ approved: state.body.counts.approved, admin: state.body.counts.awaitingAdmin }, { approved: 1, admin: 1 });
      await page.getByRole("link", { name: /Publish/ }).click();
      await page.getByText("The app's admins publish.").waitFor();
      assert.equal(await page.getByRole("button", { name: /^Publish/ }).count(), 0);
      await shot(page, "08-markaz-publish-waits");
    });

    await check("the reviewer finds the returned correction, changes it and sends it again", async () => {
      const page = reviewer.page;
      await page.goto(`${ORIGIN}/#/decide`);
      const returned = page.locator(".qitem").filter({ hasText: "Returned" });
      await returned.waitFor();
      assert.match(await returned.textContent(), /مطبوعہ نسخہ دوبارہ دیکھ لیں/);
      await returned.locator(".place").click();
      const unit = page.locator(".unit.lit");
      await unit.waitFor();
      await unit.getByRole("button", { name: "Change the correction" }).click();
      await unit.locator("textarea.text").fill("سب تعریفیں اللہ ہی کے لیے ہیں جو تمام جہانوں کے پروردگار ہیں۔");
      await unit.getByRole("button", { name: "Send to the Markaz" }).click();
      await unit.locator(".state.wait").filter({ hasText: "Waiting for the Markaz" }).first().waitFor();
    });

    await check("the Markaz approves it; the app's admin decides the Arabic and publishes", async () => {
      await approver.page.goto(`${ORIGIN}/#/decide/submitted`);
      await approver.page.locator(".qitem").getByRole("button", { name: "Approve" }).click();
      await approver.page.getByText("Nothing here.").waitFor();
      await approver.context.close();

      const owner = await open();
      const page = owner.page;
      await signIn(page, OWNER);
      await page.getByRole("link", { name: /To decide/ }).click();
      await page.getByRole("link", { name: /Arabic, for the app's admins \(1\)/ }).click();
      await page.locator(".qitem").getByRole("button", { name: "Approve" }).click();
      await page.getByText("Nothing here.").waitFor();
      await page.getByRole("link", { name: /Publish/ }).click();
      await page.getByRole("button", { name: "Publish 3" }).waitFor();
      await shot(page, "09-publish");
      await page.getByRole("button", { name: "Publish 3" }).click();
      await page.locator("dialog").getByRole("button", { name: "Publish" }).click();
      await page.getByRole("cell", { name: "Wajid Ali" }).waitFor();
      const feed = await rig.asPhone(null, "GET", "/v1/content/updates?since=0");
      assert.ok(feed.body.revision > 400_000, "revisions are numbered by the clock");
      assert.deepEqual(feed.body.updates.map(update => `${update.work}|${update.key}|${update.layout ?? ""}`).sort(),
        [`${BOOK}|1|hppap`, `${BOOK}|2|p`, `${TARAJUM}|1:2|`]);
      assert.equal(feed.body.updates.find(update => update.key === "1:2").text, "سب تعریفیں اللہ ہی کے لیے ہیں جو تمام جہانوں کے پروردگار ہیں۔");

      // The text in the console is now the published one, signed off, with its history kept.
      await page.goto(`${ORIGIN}/#/text/${encodeURIComponent(TARAJUM)}`);
      const unit = page.locator(".unit").filter({ has: page.getByRole("heading", { name: "1:2", exact: true }) });
      await unit.locator(".state.tag").filter({ hasText: "Corrected" }).waitFor();
      assert.match(await unit.locator(".fieldbox .text").first().textContent(), /اللہ ہی کے لیے/);
      await unit.getByRole("button", { name: "History" }).click();
      await page.locator("dialog .edit").first().waitFor();
      await shot(page, "10-history");
      await page.locator("dialog").getByRole("button", { name: "Close" }).click();

      await check("the app's admin gives a role by email and sets who publishes", async () => {
        await page.getByRole("link", { name: "People" }).click();
        await page.getByPlaceholder(/Email address/).fill("new.reader@example.com");
        await page.getByPlaceholder("Name", { exact: true }).fill("Qari Sahib");
        await page.getByLabel("Urdu").check();
        await page.getByRole("button", { name: "Give the role" }).click();
        await page.getByRole("cell", { name: "new.reader@example.com" }).waitFor();
        assert.match(await page.locator("tbody tr").filter({ hasText: "Qari Sahib" }).textContent(), /Reviewer.*Urdu.*Not yet/);
        await shot(page, "11-people");
        await page.getByRole("link", { name: "Settings" }).click();
        await page.getByText("The Markaz publishes").waitFor();
        await shot(page, "12-settings");
        await page.locator(".switch input").first().check();
        await page.waitForFunction(() => document.querySelector(".toast")?.textContent === "Saved");
        assert.equal((await rig.asPhone(APPROVER, "GET", "/v1/console/access")).body.can.publish, true);
      });

      await check("the app's admin chooses who is offered the full app, and that member's app is told", async () => {
        const offered = async member => (await rig.asPhone(member, "GET", "/v1/members/me")).body.fullApp;
        assert.equal(await offered(REVIEWER), false);
        await page.getByRole("link", { name: "People" }).click();
        const panel = page.locator(".fullapp");
        await panel.getByRole("heading", { name: "The full app" }).waitFor();
        await panel.getByText("Nobody else has been chosen yet.").waitFor();
        // By name, for someone who has signed in.
        await panel.getByLabel("Name or email address of the person").fill("hafiz");
        await panel.locator(".found-row").filter({ hasText: "Hafiz Ahmad" }).getByRole("button", { name: "Give the full app" }).click();
        await panel.locator("tbody tr").filter({ hasText: "Hafiz Ahmad" }).waitFor();
        assert.equal(await offered(REVIEWER), true);
        // Found again, they are shown as on the list, with nothing to press.
        await panel.getByLabel("Name or email address of the person").fill("hafiz");
        await panel.locator(".found-row").filter({ hasText: "On the list" }).waitFor();
        assert.equal(await panel.locator(".found-row").getByRole("button").count(), 0);
        // By address, for someone who has not signed in yet.
        await panel.getByLabel("Name or email address of the person").fill("sister@example.com");
        await panel.getByRole("button", { name: "Add this address" }).click();
        assert.match(await panel.locator("tbody tr").filter({ hasText: "sister@example.com" }).textContent(), /Not yet/);
        await shot(page, "12b-full-app");
        await panel.getByRole("button", { name: "Remove Hafiz Ahmad" }).click();
        await page.locator("dialog").getByRole("button", { name: "Remove" }).click();
        await panel.locator("tbody tr").filter({ hasText: "Hafiz Ahmad" }).waitFor({ state: "detached" });
        assert.equal(await offered(REVIEWER), false);
      });

      await check("a pool is kept from the console: an ayah, a narration and a saying reach the apps at once", async () => {
        const pools = async () => (await rig.asPhone(null, "GET", "/v1/content/pools")).body;
        assert.deepEqual((await pools()).pools.map(pool => [pool.id, pool.items.length]), [["zikr", 0]]);
        await page.getByRole("link", { name: "Pools" }).click();
        await page.getByRole("heading", { name: /Zikr/, level: 1 }).waitFor();
        // An ayah is shown before it is added: the mushaf's Arabic with the translation as it is published now.
        await page.getByPlaceholder(/Surah and ayah/).fill("1:2");
        await page.getByRole("button", { name: "Show it" }).click();
        const preview = page.locator("form .unit");
        await preview.getByRole("heading", { name: "Al-Faatiha 1:2" }).waitFor();
        assert.match(await preview.locator(".text.quran").textContent(), /اَلْحَمْدُ لِلّٰهِ/);
        assert.match(await preview.locator(".text.urdu").textContent(), /اللہ ہی کے لیے/, "the published correction shows in the pool");
        assert.match(await preview.locator(".text.latin").textContent(), /Rabb of all the worlds/);
        await preview.getByRole("button", { name: "Add to Zikr" }).click();
        const ayah = page.locator(".pool-items > .unit").filter({ has: page.getByRole("heading", { name: "Al-Faatiha 1:2" }) });
        await ayah.locator(".text.quran").waitFor();
        let feed = await pools();
        assert.ok(feed.revision > 400_000, "a pool's changes are numbered by the clock");
        assert.deepEqual(feed.pools[0].items.map(({ id, ...item }) => item), [{ kind: "ayah", surah: 1, from: 2, to: 2 }]);
        await page.getByPlaceholder(/Surah and ayah/).fill("1:2");
        await page.getByRole("button", { name: "Show it" }).click();
        await preview.getByRole("button", { name: "Add to Zikr" }).click();
        await page.getByText("That is already in this pool.").waitFor();
        await page.getByPlaceholder(/Surah and ayah/).fill("1:9");
        await page.getByRole("button", { name: "Show it" }).click();
        await page.getByText("There is no such ayah.").waitFor();
        await shot(page, "15-pool-quran");

        // A narration, by its collection and number.
        await page.getByRole("tab", { name: /Hadith/ }).click();
        await page.getByLabel("Collection").selectOption("muslim");
        await page.getByLabel("Number").fill("2676");
        await page.getByRole("button", { name: "Show it" }).click();
        await preview.getByRole("heading", { name: "Sahih Muslim No. 2676" }).waitFor();
        assert.match(await preview.locator(".text.urdu").textContent(), /^مفردون سبقت لے گئے۔$/, "a narration is shown without its chain");
        await preview.getByRole("button", { name: "Add to Zikr" }).click();
        const narration = page.locator(".pool-items > .unit").filter({ has: page.getByRole("heading", { name: "Sahih Muslim No. 2676" }) });
        await narration.locator(".text.urdu").waitFor();
        // A topic keeps a growing pool in order: set on an item, then the list is shown by it. The apps are not sent it.
        await narration.getByRole("button", { name: "Add a topic" }).click();
        await page.locator("dialog").getByLabel("Topic").fill("Zikr");
        await page.locator("dialog").getByRole("button", { name: "Save" }).click();
        await narration.locator(".state.tag").filter({ hasText: "Zikr" }).waitFor();
        await page.getByLabel("Show a topic").selectOption("Zikr");
        assert.equal(await page.locator(".pool-items > .unit").count(), 1);
        assert.ok((await pools()).pools[0].items.every(item => !("note" in item)), "the apps are not sent an item's topic");
        await shot(page, "16-pool-hadith");

        // A saying is typed, with who said it.
        await page.getByRole("tab", { name: /Aqwal-e-Sheikh/ }).click();
        await page.getByLabel("The saying in Urdu, in the Sheikh's own words").fill("ذکرِ الٰہی دل کی حیات ہے۔");
        await page.getByLabel("Who said it and where, in Urdu").fill("حضرت امیر محمد اکرم اعوان رحمۃ اللہ علیہ");
        await page.getByLabel("The saying in English").fill("The zikr of Allah is the life of the heart.");
        // Whose words they are is asked for in each language the saying is written in.
        await page.getByRole("button", { name: "Add to Zikr" }).click();
        await page.getByText("Say whose words they are, in each language the saying is written in.").waitFor();
        await page.getByLabel("Who said it and where, in English").fill("Hazrat Ameer Muhammad Akram Awan (RA)");
        await page.getByRole("button", { name: "Add to Zikr" }).click();
        const saying = page.locator(".pool-items > .unit").filter({ hasText: "ذکرِ الٰہی دل کی حیات ہے۔" });
        await saying.waitFor();
        feed = await pools();
        assert.deepEqual(feed.pools[0].items.map(item => item.kind), ["ayah", "hadith", "saying"]);
        assert.deepEqual(feed.pools[0].items[1].ref, "muslim|6808|6809");
        assert.equal(feed.pools[0].items[2].english, "The zikr of Allah is the life of the heart.");
        assert.doesNotMatch(JSON.stringify(feed), /اَلْحَمْدُ|الْمُفَرِّدُونَ|مفردون/, "the feed carries no Qur'an Arabic and no narration text");
        await shot(page, "17-pool-sayings");

        // Hidden: kept here, gone from the apps. Changed, removed and brought back.
        await saying.getByRole("button", { name: "Hide" }).click();
        await saying.locator(".state.wait").filter({ hasText: "Hidden" }).waitFor();
        assert.deepEqual((await pools()).pools[0].items.map(item => item.kind), ["ayah", "hadith"]);
        await saying.getByRole("button", { name: "Show" }).click();
        await saying.getByRole("button", { name: "Hide" }).waitFor();
        await saying.getByRole("button", { name: "Change" }).click();
        await page.locator("dialog").getByLabel("The saying in English").fill("Zikr of Allah is the heart's life.");
        await page.locator("dialog").getByRole("button", { name: "Save" }).click();
        await page.locator(".pool-items > .unit").filter({ hasText: "Zikr of Allah is the heart's life." }).waitFor();
        await saying.getByRole("button", { name: "Remove" }).click();
        await page.locator("dialog").getByRole("button", { name: "Remove" }).click();
        await page.getByText("The pool has none of these yet.").waitFor();
        await page.getByRole("tab", { name: "History" }).click();
        const removed = page.locator("tbody tr").filter({ hasText: "Removed" });
        assert.match(await removed.textContent(), /Wajid Ali.*ذکرِ الٰہی دل کی حیات ہے۔/);
        await shot(page, "18-pool-history");
        await removed.getByRole("button", { name: "Bring back" }).click();
        await page.locator("tbody tr").filter({ hasText: "Brought back" }).waitFor();
        assert.equal((await pools()).pools[0].items.find(item => item.kind === "saying").english, "Zikr of Allah is the heart's life.");

        // From the Texts screen, an ayah goes into the pool where it is read.
        await page.goto(`${ORIGIN}/#/text/${encodeURIComponent(TARAJUM)}`);
        const third = page.locator(".unit").filter({ has: page.getByRole("heading", { name: "1:3", exact: true }) });
        await third.getByRole("button", { name: "Add to a pool" }).click();
        await page.locator("dialog").getByRole("button", { name: "Add" }).click();
        await page.waitForFunction(() => document.querySelector(".toast")?.textContent === "Added to the pool");
        assert.deepEqual((await pools()).pools[0].items.filter(item => item.kind === "ayah").map(item => `${item.surah}:${item.from}`), ["1:2", "1:3"]);
        // A reviewer reads the pool and changes nothing.
        assert.equal(await reviewer.page.getByRole("link", { name: "Pools" }).count(), 1);
        await reviewer.page.goto(`${ORIGIN}/#/pools`);
        await reviewer.page.getByText("You can read the pools.").waitFor();
        await reviewer.page.locator(".pool-items > .unit").first().locator(".text.quran").waitFor();
        assert.equal(await reviewer.page.getByRole("button", { name: "Remove" }).count(), 0);
        assert.equal(await reviewer.page.getByPlaceholder(/Surah and ayah/).count(), 0);
        assert.equal((await rig.asPhone(REVIEWER, "POST", "/v1/console/pools/zikr/items", { kind: "ayah", ref: "1:1" })).status, 403);

        // A second pool (Today's cards draw from their own): made by an app admin, chosen from the list, kept apart.
        await page.goto(`${ORIGIN}/#/pools`);
        await page.getByRole("button", { name: "New pool" }).click();
        await page.locator("dialog").getByLabel("Short name").fill("today");
        await page.locator("dialog").getByLabel("Title", { exact: true }).fill("Today");
        await page.locator("dialog").getByRole("button", { name: "Make the pool" }).click();
        await page.getByRole("heading", { name: /Today/, level: 1 }).waitFor();
        await page.getByText("The pool has none of these yet.").waitFor();
        await page.getByPlaceholder(/Surah and ayah/).fill("1:1");
        await page.getByRole("button", { name: "Show it" }).click();
        await page.locator("form .unit").getByRole("button", { name: "Add to Today" }).click();
        await page.locator(".pool-items > .unit").filter({ has: page.getByRole("heading", { name: "Al-Faatiha 1:1" }) }).waitFor();
        await shot(page, "19-pool-today");
        await page.getByLabel("Pool", { exact: true }).selectOption("zikr");
        await page.getByRole("heading", { name: /Zikr/, level: 1 }).waitFor();
        await page.locator(".pool-items > .unit").nth(1).waitFor();
        assert.deepEqual((await pools()).pools.map(pool => [pool.id, pool.items.length]), [["zikr", 4], ["today", 1]]);
      });

      await check("the texts fit a phone", async () => {
        const phone = await open({ width: 390, height: 844 });
        await signIn(phone.page, REVIEWER);
        await phone.page.locator(".work").first().waitFor();
        assert.ok(await phone.page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1), "the texts list scrolls sideways on a phone");
        await shot(phone.page, "13-phone-texts");
        await phone.page.goto(`${ORIGIN}/#/text/${encodeURIComponent(BOOK)}`);
        await phone.page.locator(".unit").first().waitFor();
        assert.ok(await phone.page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1), "a page scrolls sideways on a phone");
        await shot(phone.page, "14-phone-page");
        await phone.context.close();
      });
      await owner.context.close();
    });
  } else {
    // With the built baseline: the real texts, for looking at.
    await check("the real texts open: a surah, a tafsir page, a narration, and words are found", async () => {
      const page = reviewer.page;
      await page.locator(".group summary").first().waitFor();
      await shot(page, "20-real-texts");
      await page.goto(`${ORIGIN}/#/text/${encodeURIComponent(TARAJUM)}/2`);
      await page.locator(".unit").nth(5).waitFor();
      await shot(page, "21-real-al-baqara");
      await page.goto(`${ORIGIN}/#/text/${encodeURIComponent("book:tafaseer-parah-1")}/2`);
      await page.locator(".unit").nth(3).waitFor();
      await shot(page, "22-real-tafsir-page");
      await page.locator(".unit").nth(1).getByRole("button", { name: "Correct" }).click();
      await page.locator(".unit").nth(1).locator(".prow").first().waitFor();
      await page.locator(".unit").nth(1).scrollIntoViewIfNeeded();
      await shot(page, "23-real-tafsir-editor");
      await page.goto(`${ORIGIN}/#/text/${encodeURIComponent("hadith:bukhari")}`);
      await page.locator(".unit").nth(2).waitFor();
      await shot(page, "24-real-hadith");
      await page.goto(`${ORIGIN}/#/text/${encodeURIComponent("book:book-dalael-us-salook-urdu")}`);
      await page.locator(".unit").first().waitFor();
      await page.getByPlaceholder("Find words in this text").fill("تصوف");
      await page.getByRole("button", { name: "Find" }).click();
      await page.locator(".result").first().waitFor({ timeout: 120_000 });
      await shot(page, "25-real-find");
    });
  }
  await reviewer.context.close();
} finally {
  await browser.close();
  await rig.close();
}
if (problems.length) { console.error(problems.join("\n")); process.exit(1); }
console.log(`all checks passed; screenshots in ${shots}`);
