// north-america.wajidali.us/admin in a real browser, against a fake platform: sign-in (approve
// from the app, Google, Apple), the refusal for someone who is not this Halqah's admin, starting
// the Zikr with clip times (the exact request), the live view and End session, adding, changing
// and removing zikr times (the exact requests), People, and the daily and monthly reports; with
// screenshots at desktop and phone width. The site's requests are answered by the Worker itself
// (Playwright routes https://north-america.wajidali.us to it), so cookies are real HTTPS cookies.
// Google's and Apple's scripts are stand-ins. Never contacts the platform.
//
//   $env:DARUL_PLAYWRIGHT_MODULE = 'C:/path/to/playwright/index.mjs'
//   $env:DARUL_ADMIN_SHOTS = 'C:/path/to/screenshots'   # optional
//   node Sites/tests/admin-browser.mjs
import { mkdir } from "node:fs/promises";
import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import assert from "node:assert/strict";
import { loadSites } from "./stage-harness.mjs";
import { adminPlatform, PAST, VIDEO } from "./admin-harness.mjs";

if (!process.env.DARUL_PLAYWRIGHT_MODULE) throw new Error("Set DARUL_PLAYWRIGHT_MODULE to an existing Playwright index.mjs");
const { chromium } = await import(pathToFileURL(resolve(process.env.DARUL_PLAYWRIGHT_MODULE)).href);
const shots = resolve(process.env.DARUL_ADMIN_SHOTS ?? "admin-shots");
await mkdir(shots, { recursive: true });
const sites = await loadSites();
const platform = adminPlatform();
const { state } = platform;
const ORIGIN = "https://north-america.wajidali.us";
const problems = [];
const check = async (name, run) => { await run(); console.log("ok -", name); };

// Stand-ins for Google's and Apple's sign-in scripts: a button that hands back a token.
const FAKE_GOOGLE = `window.google = { accounts: { id: {
  initialize(o) { window.__g = o; },
  renderButton(el) { const b = document.createElement("button"); b.type = "button"; b.className = "btn btn-ghost choice"; b.id = "fake-google";
    b.textContent = "Sign in with Google"; b.onclick = () => window.__g.callback({ credential: "google-id-token" }); el.append(b); } } } };`;
const FAKE_APPLE = `window.AppleID = { auth: { init(o) { window.__a = o; }, async signIn() { return { authorization: { id_token: "apple-id-token" }, user: { name: { firstName: "Bilal", lastName: "Hussain" } } }; } } };`;

const FAKE_EMBED = `<!doctype html><body><script>
window.received = [];
const report = (t, s = 1) => parent.postMessage(JSON.stringify({ event: "infoDelivery", info: { playerState: s, currentTime: t, muted: false } }), "*");
window.report = report;
addEventListener("message", e => { try { const m = JSON.parse(e.data); window.received.push(m.event === "command" ? m.func : m.event);
  if (m.event === "listening") report(Number(new URL(location.href).searchParams.get("start"))); } catch {} });
</script></body>`;
const browser = await chromium.launch({ ...(process.env.DARUL_BROWSER_CHANNEL ? { channel: process.env.DARUL_BROWSER_CHANNEL } : {}) });
async function open({ width = 1440, height = 900, path = "/admin" } = {}) {
  const context = await browser.newContext({ viewport: { width, height }, deviceScaleFactor: 1, timezoneId: "America/New_York", locale: "en-US" });
  await context.route("**/*", async route => {
    const request = route.request(), url = new URL(request.url());
    if (url.origin === ORIGIN) {
      const body = request.postDataBuffer();
      const response = await sites.worker.fetch(new Request(url, { method: request.method(), headers: await request.allHeaders(), ...(body ? { body } : {}) }), platform.env);
      const headers = {};
      response.headers.forEach((value, key) => { headers[key] = value; });
      return route.fulfill({ status: response.status, headers, body: Buffer.from(await response.arrayBuffer()) });
    }
    // A stand-in for YouTube's embed: it keeps every command the page sends, and reports where it plays.
    if (url.hostname === "www.youtube-nocookie.com" && url.pathname.startsWith("/embed/")) return route.fulfill({ status: 200, contentType: "text/html", body: FAKE_EMBED });
    if (url.href.startsWith("https://accounts.google.com/gsi/client")) return route.fulfill({ status: 200, contentType: "text/javascript", body: FAKE_GOOGLE });
    if (url.hostname === "appleid.cdn-apple.com") return route.fulfill({ status: 200, contentType: "text/javascript", body: FAKE_APPLE });
    // The fonts and YouTube's thumbnails load when the network allows; nothing else leaves the machine.
    if (["fonts.googleapis.com", "fonts.gstatic.com", "i.ytimg.com"].includes(url.hostname)) return route.continue().catch(() => route.abort());
    return route.abort();
  });
  const page = await context.newPage();
  page.on("pageerror", e => problems.push(`${width}: ${e.message}`));
  page.on("console", m => { if (/Content Security Policy|Refused to/i.test(m.text())) problems.push(`${width} CSP: ${m.text()}`); });
  await page.goto(ORIGIN + path, { waitUntil: "load" });
  return { page, context };
}
const shot = (page, name) => page.screenshot({ path: join(shots, `${name}.png`), fullPage: true });
const lastCall = (method, pathEnd) => [...state.calls].reverse().find(c => c.method === method && c.path.endsWith(pathEnd));
async function signInFromApp(page, as = "admin") {
  await page.getByRole("button", { name: "Approve from the app" }).click();
  await page.locator(".code", { hasText: "KQ7M-3XPA" }).waitFor();
  platform.approve(as);
}

// MARK: - Desktop
const { page, context } = await open();
await check("sign-in screen: approve from the app, Google and Apple", async () => {
  await page.getByRole("heading", { name: "North America - Evening Zikr" }).waitFor();
  await page.locator("#fake-google").waitFor();
  await page.getByRole("button", { name: "Sign in with Apple" }).waitFor();
  await page.waitForTimeout(300);
  await shot(page, "01-signin-desktop");
});
await check("approve from the app as a member who is not an admin: refused politely", async () => {
  await page.getByRole("button", { name: "Approve from the app" }).click();
  await page.locator(".code", { hasText: "KQ7M-3XPA" }).waitFor();
  await page.getByText("Approve a computer").waitFor();
  await shot(page, "02-code-desktop");
  platform.approve("member");
  await page.getByRole("heading", { name: "Only this Halqah's admins" }).waitFor({ timeout: 10000 });
  await page.getByText("You are signed in as Hamza Qureshi.", { exact: false }).waitFor();
  await shot(page, "03-not-admin-desktop");
  const cookies = await context.cookies(ORIGIN);
  const cookie = cookies.find(c => c.name === "__Host-di_na_admin");
  assert.ok(cookie && cookie.httpOnly && cookie.secure && cookie.sameSite === "Strict", "HttpOnly Secure Strict cookie");
  assert.equal(await page.evaluate(() => document.cookie), "", "the page's script never sees the session");
  await page.getByRole("button", { name: "Sign out" }).click();
  await page.getByRole("button", { name: "Approve from the app" }).waitFor();
  assert.equal((await context.cookies(ORIGIN)).some(c => c.name === "__Host-di_na_admin"), false);
  assert.equal(lastCall("POST", "/v1/members/signout").auth.length, 64);
});

await check("an admin signs in: the start form, filled in from the saved zikr time", async () => {
  await signInFromApp(page, "admin");
  await page.getByRole("heading", { name: "Start Daily North America Nightly Zikr" }).waitFor({ timeout: 10000 });
  assert.equal(await page.getByLabel("YouTube link").inputValue(), `https://youtu.be/${VIDEO}`);
  assert.equal(await page.getByLabel("Start at").inputValue(), "3:41");
  assert.equal(await page.getByLabel("End at").inputValue(), "44:02");
  await page.getByText("Signed in as").waitFor();
  await page.locator("details.more summary").click();
  await page.locator(".past button").first().waitFor();
  await shot(page, "04-start-desktop");
});

await check("Start at / End at: t= in a link fills Start, a bad time or an end before the start is refused", async () => {
  const link = page.getByLabel("YouTube link"), start = page.getByLabel("Start at"), end = page.getByLabel("End at");
  const go = page.getByRole("button", { name: "Start Daily North America Nightly Zikr" });
  await link.fill(`https://www.youtube.com/watch?v=${PAST}&t=3m41s`);
  assert.equal(await start.inputValue(), "3:41");
  await end.fill("2:00");
  await page.getByText("End must be after the start.").waitFor();
  assert.equal(await go.isDisabled(), true);
  await end.fill("44:7");
  await page.getByText("Enter a time such as 3:41.", { exact: true }).waitFor();
  await end.fill("1:02:03");
  assert.equal(await go.isDisabled(), false);
  await link.fill("https://example.com/watch");
  assert.equal(await go.isDisabled(), true);
  await link.fill(`https://youtu.be/${PAST}?t=221`);
  assert.equal(await start.inputValue(), "3:41");
  // A pick from the channel's list fills the link.
  await page.locator(".past button").nth(1).click();
  assert.equal(await link.inputValue(), `https://youtu.be/${PAST}`);
  assert.equal(await start.inputValue(), "");
});

await check("Start: the exact request, then the live view", async () => {
  await page.getByLabel("YouTube link").fill(`https://youtu.be/${VIDEO}`);
  await page.getByLabel("Start at").fill("3:41");
  await page.getByLabel("End at").fill("44:02");
  await page.getByRole("button", { name: "Start Daily North America Nightly Zikr" }).click();
  await page.getByText("Zikr live", { exact: true }).waitFor();
  assert.deepEqual(lastCall("POST", "/live").body, { state: "live", kind: "zikr", title: "Daily North America Nightly Zikr", videoID: VIDEO,
    videoStartSeconds: 221, videoEndSeconds: 2642, room: false, test: false });
  await page.locator("#live-at", { hasText: "of 44:02" }).waitFor();
});

await check("live: where the group is in the video (start + place), and End session with a confirmation", async () => {
  platform.goLive();
  await page.reload();
  await page.locator("#live-at", { hasText: "The group is at 13:4" }).waitFor({ timeout: 10000 });
  assert.match(await page.locator("#live-at").textContent(), /The group is at 13:4\d of 44:02/);
  assert.match(await page.locator("#live-youtube").getAttribute("href"), new RegExp(`watch\\?v=${VIDEO}&t=82\\ds`));
  await page.getByText("Guest from Chicago · Chicago (web)").waitFor();
  await shot(page, "05-live-desktop");
  await page.getByRole("button", { name: "End session" }).click();
  await page.getByRole("dialog", { name: "End the session for everyone?" }).waitFor();
  await shot(page, "06-end-confirm-desktop");
  await page.getByRole("dialog").getByRole("button", { name: "Cancel" }).click();
  assert.equal(state.live?.sessionID, "session-1", "Cancel ends nothing");
  await page.getByRole("button", { name: "End session" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "End session" }).click();
  await page.getByText("Zikr not live").waitFor();
  assert.deepEqual(lastCall("POST", "/live").body, { state: "offline", sessionID: "session-1" });
});

await check("a test start sends test:true", async () => {
  await page.getByLabel("Test only").check();
  await page.getByRole("button", { name: "Start Daily North America Nightly Zikr" }).click();
  await page.getByText("Test Zikr live").waitFor();
  assert.equal(lastCall("POST", "/live").body.test, true);
  state.live = null;
});

await check("zikr times: the list in your zone and the time's own, Plays by itself with the clip", async () => {
  await page.getByRole("tab", { name: "Zikr times" }).click();
  await page.getByRole("heading", { name: "Weekend Zikr" }).waitFor();
  await page.getByText("Plays by itself: Daily Zikr · 18 November 2026 · 3:41 - 44:02").waitFor();
  // 10:30 AM in Los Angeles is 1:30 PM for this browser (New York).
  await page.getByText(/Sun · Sat at 1:30 PM E[SD]T your time · 10:30 AM P[SD]T \(America\/Los Angeles\)/).waitFor();
  await shot(page, "07-times-desktop");
});

await check("Add a zikr time: the exact request (a new id, the link's own start)", async () => {
  await page.getByRole("button", { name: "Add a zikr time" }).click();
  const dialog = page.getByRole("dialog", { name: "Add a zikr time" });
  await dialog.getByLabel("Title").fill("Friday Zikr");
  await dialog.getByLabel("Time", { exact: true }).fill("20:30");
  await dialog.getByLabel("Time zone").selectOption("America/Chicago");
  for (const day of ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Saturday"]) await dialog.getByLabel(day).uncheck({ force: true });
  await dialog.getByLabel("Duration (minutes)").fill("40");
  await dialog.getByLabel("YouTube link").fill(`https://www.youtube.com/watch?v=${PAST}&t=2m5s`);
  assert.equal(await dialog.getByLabel("Start at").inputValue(), "2:05");
  await dialog.getByLabel("End at").fill("30:00");
  await shot(page, "08-add-time-desktop");
  await dialog.getByRole("button", { name: "Save" }).click();
  await page.getByRole("heading", { name: "Friday Zikr" }).waitFor();
  const put = lastCall("PUT", "");
  assert.match(put.path, /\/zikr\/zikr-[0-9a-f]{8}$/);
  assert.deepEqual(put.body, { title: "Friday Zikr", weekdays: [6], startHour: 20, startMinute: 30, timeZoneIdentifier: "America/Chicago", durationMinutes: 40,
    autoplay: [{ videoID: PAST, startSeconds: 125, endSeconds: 1800 }] });
});

await check("Change video: the same id, every field kept, the new clip", async () => {
  await page.locator(".row", { has: page.getByRole("heading", { name: "Daily North America Nightly Zikr" }) }).getByRole("button", { name: "Change video" }).click();
  const dialog = page.getByRole("dialog", { name: "Change zikr time" });
  assert.equal(await dialog.getByLabel("YouTube link").inputValue(), `https://youtu.be/${VIDEO}`);
  assert.equal(await dialog.getByLabel("Start at").inputValue(), "3:41");
  await dialog.getByLabel("YouTube link").fill(`https://youtu.be/${PAST}`);
  await dialog.getByLabel("Start at").fill("3:36");
  await dialog.getByLabel("End at").fill("45:00");
  await shot(page, "09-change-video-desktop");
  await dialog.getByRole("button", { name: "Save" }).click();
  await page.getByText("Plays by itself: Daily Zikr · 12 November 2026 · 3:36 - 45:00").waitFor();
  const put = lastCall("PUT", "/zikr/zikr-evening");
  assert.deepEqual(put.body, { title: "Daily North America Nightly Zikr", weekdays: [1, 2, 3, 4, 5, 6, 7], startHour: 21, startMinute: 0,
    timeZoneIdentifier: "America/New_York", durationMinutes: 45, autoplay: [{ videoID: PAST, startSeconds: 216, endSeconds: 2700 }] });
});

await check("Remove this time: confirmed, then DELETE", async () => {
  await page.locator(".row", { has: page.getByRole("heading", { name: "Weekend Zikr" }) }).getByRole("button", { name: "Remove this time" }).click();
  await page.getByRole("dialog", { name: "Remove this time?" }).getByRole("button", { name: "Remove this time" }).click();
  await page.getByRole("heading", { name: "Weekend Zikr" }).waitFor({ state: "detached" });
  assert.ok(lastCall("DELETE", "/zikr/zikr-weekend"));
});

await check("the start form fills in from the first saved time by its clock (as the app: 20:30 before 21:00)", async () => {
  await page.getByRole("tab", { name: "Live" }).click();
  await page.getByRole("heading", { name: "Start Daily North America Nightly Zikr" }).waitFor();
  assert.equal(await page.getByLabel("YouTube link").inputValue(), `https://youtu.be/${PAST}`);
  assert.equal(await page.getByLabel("Start at").inputValue(), "2:05");
  assert.equal(await page.getByLabel("End at").inputValue(), "30:00");
});

await check("People: sections, roles, change a role, a code with its message, withdraw an invitation", async () => {
  await page.getByRole("tab", { name: "People" }).click();
  await page.getByText("Maryam Siddiqui").waitFor();
  await page.getByText("Invitations not used yet").waitFor();
  await shot(page, "10-people-desktop");
  assert.equal(await page.getByRole("button", { name: "Change Bilal Hussain" }).count(), 0, "nobody changes their own place");
  await page.getByRole("button", { name: "Change Omar Farooq" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "Make an Admin of this Halqah" }).click();
  await page.getByRole("button", { name: "Change Omar Farooq" }).waitFor();
  assert.deepEqual([lastCall("PUT", "/people/m-3").body], [{ role: "admin" }]);
  await page.getByRole("button", { name: "Change Maryam Siddiqui" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "Remove from the group" }).click();
  await page.getByRole("dialog", { name: "Remove Maryam Siddiqui?" }).getByRole("button", { name: "Remove Maryam Siddiqui" }).click();
  await page.getByText("Maryam Siddiqui").waitFor({ state: "detached" });
  assert.ok(lastCall("DELETE", "/people/m-4"));
  await page.locator(".row", { hasText: "+14165550199" }).getByRole("button", { name: "Withdraw" }).click();
  await page.getByText("+14165550199").waitFor({ state: "detached" });
  assert.ok(lastCall("DELETE", "/invitations/code-12"));
  await page.getByRole("button", { name: "Add people" }).click();
  const dialog = page.getByRole("dialog", { name: "Add people" });
  await dialog.getByRole("radio", { name: "Phone" }).check();
  await dialog.getByLabel("Phone number, with country code").fill("+1 416 555 0123");
  await dialog.getByLabel("Role").selectOption("admin");
  await dialog.getByRole("button", { name: "Make the code" }).click();
  await dialog.getByText("HALQA-7KD2").waitFor();
  assert.deepEqual(lastCall("POST", "/people").body, { role: "admin", expiresInDays: 14, phone: "+1 416 555 0123" });
  assert.match(await dialog.getByRole("link", { name: "Send on WhatsApp" }).getAttribute("href"), /^https:\/\/wa\.me\/14165550123\?text=Assalamu/);
  await shot(page, "11-add-people-code-desktop");
  await dialog.getByRole("button", { name: "Done" }).click();
});

await check("Reports: daily with each session's attendees, monthly with days and people", async () => {
  await page.getByRole("tab", { name: "Reports" }).click();
  await page.getByText("Guest from Chicago").waitFor();
  const asked = lastCall("GET", "/activity/daily");
  assert.match(asked.search, /^\?date=\d{4}-\d{2}-\d{2}&tz=America%2FNew_York$/);
  await page.getByText("Toronto, Canada").first().waitFor();
  await page.getByText("Started by itself").waitFor();
  await shot(page, "12-report-daily-desktop");
  await page.getByRole("button", { name: "Previous day" }).click();
  await page.waitForFunction(() => document.querySelector("#report input[type=date]"));
  assert.notEqual(lastCall("GET", "/activity/daily").search, asked.search);
  await page.getByRole("tab", { name: "Monthly" }).click();
  await page.getByText("Attendance by person").waitFor();
  assert.match(lastCall("GET", "/activity/monthly").search, /^\?month=\d{4}-\d{2}&tz=America%2FNew_York$/);
  await page.getByText(/Last month: 10 sessions, 49 attendance, 11 people/).waitFor();
  await shot(page, "13-report-monthly-desktop");
  state.emptyReports = true;
  await page.getByRole("button", { name: "Previous month" }).click();
  await page.getByText("No Zikr held this month.").waitFor();
  await page.getByRole("tab", { name: "Daily" }).click();
  await page.getByText("No Zikr held on this day.").waitFor();
  state.emptyReports = false;
});
await context.close();

// MARK: - Google and Apple
await check("Google: the button's ID token signs in through the site", async () => {
  // (/Admin redirecting to /admin is checked in admin.test.mjs: a browser follows a fulfilled redirect outside the route.)
  const { page, context } = await open();
  await page.locator("#fake-google").click();
  await page.getByRole("tab", { name: "Live" }).waitFor({ timeout: 10000 });
  assert.deepEqual(lastCall("POST", "/v1/members/session").body, { provider: "google", idToken: "google-id-token" });
  assert.equal(await page.evaluate(() => window.__g.client_id), "361266757599-qe8lut74c1nh5fgul0gsup9o9muve5hh.apps.googleusercontent.com");
  await context.close();
});
await check("Apple: popup mode with the Services ID and the exact return URL", async () => {
  const { page, context } = await open();
  await page.getByRole("button", { name: "Sign in with Apple" }).click();
  await page.getByRole("tab", { name: "Live" }).waitFor({ timeout: 10000 });
  assert.deepEqual(await page.evaluate(() => window.__a), { clientId: "us.naqshbaniaowaisiah.web", scope: "name email", redirectURI: "https://north-america.wajidali.us/admin", usePopup: true });
  assert.deepEqual(lastCall("POST", "/v1/members/session").body, { provider: "apple", identityToken: "apple-id-token", displayName: "Bilal Hussain" });
  await context.close();
});

// MARK: - The public page plays the new Halqah's clip, from Start at to End at
async function publicPlayer(playing) {
  state.publicPlaying = { videoID: VIDEO, title: "Daily Zikr · 18 November 2026", paused: false, at: new Date().toISOString(), mark: `0|0|${Math.random()}|0`, ...playing };
  const { page, context } = await open({ path: "/" });
  await page.locator("#nameInput").fill("Test Visitor");
  await page.locator("#joinBtn").click();
  const frame = page.locator("#zVideo iframe");
  await frame.waitFor();
  return { page, context, src: new URL(await frame.getAttribute("src")), embed: () => page.frames().find(f => f.url().includes("/embed/")) };
}
await check("public page: joins north-america-evening-zikr; a clip starts at the video's own time and the player gets its end", async () => {
  const { page, context, src, embed } = await publicPlayer({ positionSeconds: 1000, startSeconds: 221, endSeconds: 2642 });
  assert.equal(src.pathname, `/embed/${VIDEO}`);
  assert.ok(Number(src.searchParams.get("start")) >= 1000 && Number(src.searchParams.get("start")) <= 1006, src.search);
  assert.equal(src.searchParams.get("end"), "2642");
  assert.match(await page.locator("#joined-title").textContent(), /North America Evening Zikr/);
  assert.ok(lastCall("POST", "/v1/public/halqahs/north-america-evening-zikr/join"), "joined the new Halqah");
  // The player reaches End at: the page pauses it there.
  await embed().evaluate(() => window.report(2642.1));
  await page.waitForTimeout(300);
  assert.ok((await embed().evaluate(() => window.received)).includes("pauseVideo"), "paused at End at");
  await context.close();
});
await check("public page: never before the clip's start; past its end the video holds under the schedule", async () => {
  let { page, context, src } = await publicPlayer({ positionSeconds: 100, startSeconds: 221, endSeconds: 2642 });
  assert.equal(src.searchParams.get("start"), "221");
  await context.close();
  ({ page, context, src } = await publicPlayer({ positionSeconds: 2650, startSeconds: 221, endSeconds: 2642 }));
  assert.equal(src.searchParams.get("start"), "2642");
  await page.waitForTimeout(5000);
  assert.equal(await page.locator("#zSoon").isHidden(), false, "the schedule covers a clip that has ended");
  await context.close();
  // A whole video: no end, as before.
  ({ page, context, src } = await publicPlayer({ positionSeconds: 1000, startSeconds: undefined, endSeconds: undefined }));
  assert.ok(Number(src.searchParams.get("start")) >= 1000 && Number(src.searchParams.get("start")) <= 1006, src.search);
  assert.equal(src.searchParams.has("end"), false);
  await context.close();
  state.publicPlaying = null;
});

// MARK: - Phone
await check("phone width: every screen fits with no sideways scrolling", async () => {
  const { page, context } = await open({ width: 390, height: 844 });
  const fits = async name => {
    const wide = await page.evaluate(() => document.documentElement.scrollWidth - innerWidth);
    assert.ok(wide <= 1, `${name}: ${wide}px too wide`);
    await shot(page, name);
  };
  await page.locator("#fake-google").waitFor();
  await fits("21-signin-phone");
  await signInFromApp(page, "admin");
  await page.getByRole("heading", { name: "Start Daily North America Nightly Zikr" }).waitFor({ timeout: 10000 });
  await fits("22-start-phone");
  platform.goLive();
  await page.reload();
  await page.locator("#live-at", { hasText: "The group is at" }).waitFor({ timeout: 10000 });
  await fits("23-live-phone");
  state.live = null;
  await page.getByRole("tab", { name: "Zikr times" }).click();
  await page.getByText(/Plays by itself/).first().waitFor();
  await fits("24-times-phone");
  await page.getByRole("button", { name: "Change video" }).first().click();
  await page.getByRole("dialog").waitFor();
  await fits("25-change-video-phone");
  await page.getByRole("dialog").getByRole("button", { name: "Cancel" }).click();
  await page.getByRole("tab", { name: "People" }).click();
  await page.getByText("Omar Farooq").waitFor();
  await fits("26-people-phone");
  await page.getByRole("tab", { name: "Reports" }).click();
  await page.getByText("Guest from Chicago").waitFor();
  await fits("27-report-daily-phone");
  await page.getByRole("tab", { name: "Monthly" }).click();
  await page.getByText("Attendance by person").waitFor();
  await fits("28-report-monthly-phone");
  await context.close();
});

await browser.close();
await sites.close();
assert.deepEqual(problems, [], "no page errors or refused content");
console.log(`all passed; screenshots in ${shots}`);
