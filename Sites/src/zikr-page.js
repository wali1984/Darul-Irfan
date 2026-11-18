// north-america.wajidali.us: the North America Halqah's Zikr in the owner's own
// interface (owner 2026-11-17, "ziker-mockup"): a landing page, your name, then
// the Zikr itself: whether it is live, a countdown to its time, the live stage
// while it is on, and who has joined. Live only: no recording or video is ever
// played here; the Halqah's sound is in the Darul Irfan app. Everything from the
// API is set with textContent, never as HTML.
import { animatedLogo, esc, STYLE as BASE } from "./layout.js";
import { STAGE_SCRIPT, STAGE_STYLE, stageScreen } from "./stage.js";

const STYLE = `
:root{--z-bg:#f6f3ec;--z-card:#fff;--z-primary:#0f5c4d;--z-primary-dark:#0a4238;--z-accent:#c9a227;--z-text:#1f2a28;--z-muted:#6b7774;
  --z-border:#e4ded1;--z-live:#d93a3a;--z-radius:16px;--z-shadow:0 6px 24px rgba(15,92,77,.10);--z-font:"Segoe UI",system-ui,-apple-system,sans-serif}
body{background:var(--z-bg);color:var(--z-text);font:16px/1.5 var(--z-font);min-height:100vh;overflow-x:hidden}
.screen{display:none;min-height:calc(100vh - 64px)}
.screen.active{display:flex}
.center{align-items:center;justify-content:center;padding:24px}
.z-card{background:var(--z-card);border:1px solid var(--z-border);border-radius:var(--z-radius);box-shadow:var(--z-shadow);padding:32px}
.z-btn{display:inline-block;border:none;border-radius:999px;padding:14px 32px;font:600 16px var(--z-font);cursor:pointer;text-decoration:none;
  transition:background .2s,transform .1s;text-align:center}
.z-btn:active{transform:scale(.98)}
.z-primary{background:var(--z-primary);color:#fff}.z-primary:hover{background:var(--z-primary-dark)}
.z-primary:disabled{opacity:.45;cursor:not-allowed}
.z-ghost{background:transparent;color:var(--z-muted);border:1px solid var(--z-border)}
h1.z,h2.z,h3.z{font-family:var(--z-font);font-weight:700;margin:0}

/* Landing */
.landing{flex-direction:column;text-align:center;position:relative;overflow:hidden;gap:0}
.hero-pattern{position:absolute;inset:0;opacity:.07;pointer-events:none;
  background-image:radial-gradient(circle at 25% 25%,var(--z-primary) 2px,transparent 2px),radial-gradient(circle at 75% 75%,var(--z-accent) 2px,transparent 2px);background-size:40px 40px}
.landing .emblem{margin-bottom:28px}
.landing h1{font-size:44px;color:var(--z-primary);margin-bottom:12px}
.landing p{color:var(--z-muted);font-size:18px;margin:0 0 10px;max-width:480px}
.landing .when{color:var(--z-text);font-weight:600;margin-bottom:28px}
.landing .when small{display:block;color:var(--z-muted);font-weight:400;font-size:15px}
.landing .badge{margin-bottom:18px}
.join-link{font-size:18px}

/* Your name */
.name-card{width:100%;max-width:420px;text-align:center}
.name-card h2{font-size:26px;margin-bottom:8px}
.name-card p{color:var(--z-muted);margin:0 0 24px}
.name-card label{display:block;text-align:left;font-size:14px;font-weight:600;margin-bottom:8px}
.name-card input{width:100%;padding:14px 16px;font:16px var(--z-font);border:1px solid var(--z-border);border-radius:12px;margin-bottom:8px;outline:none;color:var(--z-text);background:#fff}
.name-card input:focus{border-color:var(--z-primary);box-shadow:0 0 0 3px rgba(15,92,77,.15)}
.name-card .z-btn{width:100%;margin-top:12px}
.name-card .err{color:var(--z-live);font-size:14px;min-height:20px;text-align:left}
.name-card .back{display:inline-block;margin-top:16px;color:var(--z-muted);font-size:14px}

/* Joined */
.joined{flex-direction:column;padding:24px;max-width:1100px;margin:0 auto;width:100%;gap:20px}
.topbar{display:flex;flex-direction:column;align-items:center;text-align:center;gap:12px}
.topbar .emblem{margin:0}
.topbar h2{font-size:28px;color:var(--z-primary)}
.badge{display:inline-flex;align-items:center;gap:8px;padding:8px 16px;border-radius:999px;font-weight:700;font-size:14px;border:1px solid var(--z-border);background:var(--z-card);color:var(--z-text)}
.badge .dot{width:10px;height:10px;border-radius:50%;background:var(--z-muted)}
.badge.live{color:var(--z-live);border-color:var(--z-live)}
.badge.live .dot{background:var(--z-live);animation:zpulse 1.2s infinite}
.badge.test{color:#8a6d12;border-color:var(--z-accent)}.badge.test .dot{background:var(--z-accent);animation:zpulse 1.2s infinite}
@keyframes zpulse{0%,100%{opacity:1}50%{opacity:.3}}
.main-grid{display:grid;grid-template-columns:1fr;gap:20px}
.countdown{text-align:center;padding:56px 24px}
.countdown .label{color:var(--z-muted);font-size:18px;margin-bottom:20px}
.countdown .time{display:flex;justify-content:center;gap:16px;margin-bottom:20px}
.countdown .unit{background:var(--z-bg);border-radius:12px;padding:16px 20px;min-width:90px;border:1px solid var(--z-border)}
.countdown .num{font-size:44px;font-weight:700;color:var(--z-primary);line-height:1}
.countdown .unit-label{font-size:12px;color:var(--z-muted);text-transform:uppercase;margin-top:6px;letter-spacing:1px}
.countdown .sentence{font-size:16px}.countdown .sentence strong{color:var(--z-accent)}
.countdown .local{color:var(--z-muted);font-size:14px;margin-top:8px}
.video-card{padding:0;overflow:hidden}
.video-frame{position:relative;width:100%;background:radial-gradient(120% 80% at 50% 0%,#0a3b2c,#03120d 70%);color:var(--ink)}
.video-frame .stage{min-height:max(360px,min(56.25vw,620px));border:0;border-radius:0}
.video-caption{padding:16px 20px;color:var(--z-muted);font-size:14px}
.participants{padding:20px;display:flex;flex-direction:column}
.participants h3{font-size:16px;margin-bottom:14px;display:flex;justify-content:space-between}
.participants h3 span{color:var(--z-muted);font-weight:400}
.participants .none,.participants .more{color:var(--z-muted);font-size:14px;margin:0}
.participants .more{margin-top:12px}
.plist{list-style:none;margin:0;padding:0;display:grid;grid-template-columns:repeat(auto-fill,minmax(220px,1fr));column-gap:24px}
.plist li{display:flex;align-items:center;gap:12px;padding:10px 0;border-bottom:1px solid var(--z-border)}
.avatar{width:36px;height:36px;border-radius:50%;background:var(--z-primary);color:#fff;display:flex;align-items:center;justify-content:center;font-weight:700;font-size:14px;flex-shrink:0}
.avatar.admin-av{background:var(--z-accent)}
.pname{flex:1;font-size:15px;min-width:0;overflow-wrap:anywhere}
.tag{font-size:11px;padding:3px 8px;border-radius:999px;font-weight:700}
.tag.admin{background:rgba(201,162,39,.15);color:#8a6d12}.tag.you{background:rgba(15,92,77,.12);color:var(--z-primary)}
.leave-row{text-align:right}
.z-foot{text-align:center;color:var(--z-muted);font-size:13px;padding:18px 16px 26px}
.z-foot a{color:var(--z-primary);margin:0 8px}
@media (max-width:800px){.leave-row{text-align:center}}
@media (max-width:480px){
  .center{padding:16px}.z-card{padding:20px}.z-card.video-card{padding:0}.landing .badge{width:auto}
  .landing h1{font-size:32px}.landing p{font-size:16px}.join-link{width:100%}
  .joined{padding:16px;gap:14px}.topbar h2{font-size:20px}.badge{width:100%;justify-content:center}
  .countdown{padding:32px 16px}.countdown .time{gap:8px}.countdown .unit{min-width:0;flex:1;padding:12px 6px}
  .countdown .num{font-size:30px}.countdown .unit-label{font-size:10px}
  .participants{padding:16px}.participants h3{font-size:14px;margin-bottom:8px}.plist{grid-template-columns:1fr}
  .plist li{gap:10px;padding:7px 0}.avatar{width:28px;height:28px;font-size:11px}.pname{font-size:13px}.tag{font-size:10px;padding:2px 6px}
  .leave-row .z-btn{width:100%}
}
`;

export function zikrPage(site, initial) {
  // The site's own name for its Halqah (the platform's may be written differently).
  const h = site.halqahs[0];
  const state = JSON.stringify({ ...initial, halqahID: h.id }).replace(/</g, "\\u003c");
  const title = `${h.name} Halqah`;
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${esc(title)} · Naqshbandia Owaisiah</title>
<meta name="description" content="${esc(`Join the Zikr of the ${h.name} Halqah, Naqshbandia Owaisiah. Everyone is welcome.`)}">
<meta name="theme-color" content="#0f5c4d"><link rel="icon" href="/favicon.svg" type="image/svg+xml">
<link href="https://fonts.googleapis.com/css2?family=Cormorant+Garamond:wght@600;700&family=Inter:wght@500;600&family=Amiri:wght@400;700&family=Noto+Nastaliq+Urdu:wght@400;600&display=swap" rel="stylesheet">
<style>${BASE}${STAGE_STYLE}${STYLE}</style></head><body>

<section class="screen landing center active" id="screen-landing" aria-labelledby="landing-title">
  <div class="hero-pattern"></div>
  ${animatedLogo("min(150px,40vw)")}
  <div class="badge" data-badge><span class="dot"></span><span data-badge-text>Zikr Not Started</span></div>
  <h1 class="z" id="landing-title">${esc(title)}</h1>
  <p>Join the Zikr of the Halqah. Everyone is welcome.</p>
  <div class="when" id="landing-when"></div>
  <a href="#name" class="z-btn z-primary join-link" id="landing-join">Join the Zikr →</a>
</section>

<section class="screen center" id="screen-name" aria-labelledby="name-title">
  <form class="z-card name-card" id="name-form" novalidate>
    <h2 class="z" id="name-title">Join the Zikr</h2>
    <p>Enter your name so others can see you joined.</p>
    <label for="nameInput">Your name</label>
    <input id="nameInput" name="name" type="text" placeholder="e.g. Fatima" maxlength="40" autocomplete="name" required>
    <div class="err" id="name-error" role="alert"></div>
    <button class="z-btn z-primary" id="joinBtn" disabled>Join</button>
    <a href="#" class="back" id="name-back">Back</a>
  </form>
</section>

<section class="screen joined" id="screen-joined" aria-labelledby="joined-title">
  <div class="topbar">
    ${animatedLogo("64px", "mini")}
    <h2 class="z" id="joined-title">${esc(title)} Zikr</h2>
    <div class="badge" data-badge role="status"><span class="dot"></span><span data-badge-text>Zikr Not Started</span></div>
  </div>
  <div class="main-grid">
    <div>
      <div class="z-card countdown" id="countdownPanel">
        <div class="label" id="cdLabel">Zikr will start in</div>
        <div class="time" id="cdTime">
          <div class="unit"><div class="num" id="cdH">00</div><div class="unit-label">Hours</div></div>
          <div class="unit"><div class="num" id="cdM">00</div><div class="unit-label">Minutes</div></div>
          <div class="unit"><div class="num" id="cdS">00</div><div class="unit-label">Seconds</div></div>
        </div>
        <div class="sentence" id="cdSentence"></div>
        <div class="local" id="cdLocal"></div>
      </div>
      <div class="z-card video-card" id="videoPanel" hidden>
        <div class="video-frame">${stageScreen("z-stage", "Zikr will start soon")}</div>
        <div class="video-caption" id="videoCaption">Live now. Follow along with the Halqah. The Halqah's live sound is in the Darul Irfan app; its stage follows the Zikr live here.</div>
      </div>
    </div>
    <div class="z-card participants">
      <h3 class="z">Participants <span id="pCount">0</span></h3>
      <p class="none" id="pNone">Participants show here when the Zikr begins.</p>
      <ul class="plist" id="plist"></ul>
      <p class="more" id="pMore" hidden></p>
    </div>
  </div>
  <div class="leave-row"><button class="z-btn z-ghost" id="leaveBtn">Leave Zikr</button></div>
</section>

<footer class="z-foot">Naqshbandia Owaisiah · ${esc(site.region)}<br><a href="/method-of-zikr">Method of Zikr</a><a href="/shajra">Shajra</a></footer>
<script type="application/json" id="initial">${state}</script>
<script>${STAGE_SCRIPT}${CLIENT}</script>
</body></html>`;
}

const CLIENT = `
(() => {
  const $ = id => document.getElementById(id);
  const store = { get(k) { try { return localStorage.getItem(k); } catch { return null; } }, set(k, v) { try { localStorage.setItem(k, v); } catch {} } };
  let data = JSON.parse($("initial").textContent);
  const halqahID = data.halqahID;
  let you = "", registered = null, joining = false, presence = null, shownStage = null, endedAt = 0, screen = "landing";
  const halqah = () => data.halqahs.find(h => h.id === halqahID) || { live: null, stage: null };

  function secret() {
    let s = store.get("zikr.secret");
    if (!s || !/^[0-9a-f]{64}$/.test(s)) { s = [...crypto.getRandomValues(new Uint8Array(32))].map(b => b.toString(16).padStart(2, "0")).join(""); store.set("zikr.secret", s); }
    return s;
  }

  // The screens, with the browser's Back button: #name, #zikr, or the landing page.
  function go(name, push = true) {
    screen = name;
    document.querySelectorAll(".screen").forEach(s => s.classList.toggle("active", s.id === "screen-" + name));
    if (push) history.pushState({ screen: name }, "", name === "landing" ? location.pathname : "#" + (name === "joined" ? "zikr" : name));
    if (name === "name") setTimeout(() => $("nameInput").focus(), 50);
    window.scrollTo(0, 0);
    render();
  }
  addEventListener("popstate", () => {
    const want = location.hash === "#zikr" && you ? "joined" : location.hash === "#name" ? "name" : "landing";
    if (want !== "joined") leaveQuietly();
    go(want, false);
  });

  // Your name: remembered on this browser; shown to the others in the Zikr.
  const input = $("nameInput"), button = $("joinBtn");
  const saved = (() => { try { return JSON.parse(store.get("zikr.visitor") || "{}"); } catch { return {}; } })();
  input.value = saved.name || "";
  const valid = () => { const v = input.value.trim(); return v.length > 0 && !/[<>\\u0000-\\u001f]/.test(v); };
  const check = () => { button.disabled = !valid(); $("name-error").textContent = /[<>]/.test(input.value) ? "Please leave out < and >." : ""; };
  input.addEventListener("input", check); check();
  $("landing-join").addEventListener("click", e => { e.preventDefault(); go("name"); });
  $("name-back").addEventListener("click", e => { e.preventDefault(); history.back(); });
  $("name-form").addEventListener("submit", e => {
    e.preventDefault();
    if (!valid()) return;
    you = input.value.trim().replace(/\\s+/g, " ");
    store.set("zikr.visitor", JSON.stringify({ ...saved, name: you }));
    go("joined");
    register();
  });

  // Counted in the Zikr once it is live (the platform keeps nothing before):
  // on joining, and again for each new session while this screen is open.
  async function register() {
    const h = halqah();
    if (screen !== "joined" || !h.live || joining) return;
    const session = h.live.sessionID || h.live.startedAt;
    if (registered === session) return;
    joining = true;
    try {
      const r = await fetch("/join/" + halqahID, { method: "POST", headers: { "content-type": "application/json" },
        body: JSON.stringify({ name: you, guestSecret: secret(), participants: true }) });
      const body = await r.json().catch(() => ({}));
      if (r.ok) { registered = session; people(body.participants); startPresence(); }
    } catch {} finally { joining = false; }
  }
  function startPresence() {
    clearInterval(presence);
    presence = setInterval(async () => {
      if (screen !== "joined" || !registered) return;
      try {
        const r = await fetch("/presence/" + halqahID, { method: "POST", headers: { "content-type": "application/json" },
          body: JSON.stringify({ guestSecret: secret(), participants: true }) });
        if (r.ok) people((await r.json()).participants);
      } catch {}
    }, 30000);
  }
  function leaveQuietly() { clearInterval(presence); presence = null; registered = null; people(null); }
  $("leaveBtn").addEventListener("click", () => { leaveQuietly(); go("landing"); });

  // Who is in the Zikr: names as they gave them, the admin who started it, and app listeners as a number.
  const initials = n => n.split(/\\s+/).filter(Boolean).map(w => [...w][0]).join("").slice(0, 2).toUpperCase() || "?";
  function people(p) {
    const list = $("plist"); list.textContent = "";
    const all = p && Array.isArray(p.people) ? p.people : [];
    for (const person of all) {
      const li = document.createElement("li");
      const av = document.createElement("div"); av.className = "avatar" + (person.admin ? " admin-av" : ""); av.textContent = initials(String(person.name || ""));
      const nm = document.createElement("div"); nm.className = "pname"; nm.textContent = String(person.name || "");
      li.append(av, nm);
      for (const [on, cls, text] of [[person.admin, "admin", "Admin"], [person.you, "you", "You"]]) {
        if (!on) continue;
        const t = document.createElement("span"); t.className = "tag " + cls; t.textContent = text; li.append(t);
      }
      list.append(li);
    }
    const inApp = p && p.inApp > 0 ? p.inApp : 0;
    $("pCount").textContent = String(p ? Math.max(p.total || 0, all.length) : 0);
    $("pMore").hidden = !inApp;
    $("pMore").textContent = inApp ? "and " + inApp + " listening in the Darul Irfan app" : "";
    $("pNone").hidden = !!p;
    $("pNone").textContent = halqah().live ? "Joining the Zikr…" : "Participants show here when the Zikr begins.";
  }

  // Live is the platform's word alone; the countdown only says when it is due.
  function badge(live) {
    document.querySelectorAll("[data-badge]").forEach(b => {
      b.className = "badge" + (live ? (live.isTest ? " test" : " live") : "");
      b.querySelector("[data-badge-text]").textContent = live ? (live.isTest ? "Test Zikr" : "Zikr Live") : "Zikr Not Started";
    });
  }
  const pad = n => String(n).padStart(2, "0");
  const plural = (n, one) => n + " " + one + (n === 1 ? "" : "s");
  function localTime(iso) {
    try { return new Date(iso).toLocaleString([], { weekday: "long", hour: "numeric", minute: "2-digit" }); } catch { return ""; }
  }
  function tick() {
    const h = halqah(), next = h.next;
    const landing = $("landing-when"); landing.textContent = "";
    if (next) {
      landing.append(next.label);
      const small = document.createElement("small"); small.textContent = "Next: " + localTime(next.startsAt) + " your time"; landing.append(small);
    }
    if (h.live) return;
    const ms = next ? Date.parse(next.startsAt) - Date.now() : NaN;
    const ended = endedAt && Date.now() - endedAt < 30 * 60000;
    $("cdLabel").textContent = ended ? "The Zikr has ended. JazakAllahu khairan." : next && ms > 0 ? "Zikr will start in" : next ? "The Zikr will begin any moment" : "The Zikr will show here as soon as it begins";
    $("cdTime").hidden = !(next && ms > 0);
    $("cdLocal").textContent = next ? next.label + " · " + localTime(next.startsAt) + " your time" : "";
    if (next && ms > 0) {
      const s = Math.floor(ms / 1000), H = Math.floor(s / 3600), M = Math.floor(s % 3600 / 60);
      $("cdH").textContent = pad(H); $("cdM").textContent = pad(M); $("cdS").textContent = pad(s % 60);
      const days = Math.floor(H / 24);
      const sentence = $("cdSentence"); sentence.textContent = "Zikr will start in ";
      const strong = document.createElement("strong");
      strong.textContent = days ? plural(days, "day") + " and " + plural(H % 24, "hour") : plural(H, "hour") + " and " + plural(M, "minute");
      sentence.append(strong);
    } else {
      $("cdSentence").textContent = next ? "Stay on this page: it opens the Zikr as soon as it is live." : "";
    }
  }
  function render() {
    const h = halqah(), live = h.live;
    badge(live);
    $("countdownPanel").hidden = !!live;
    $("videoPanel").hidden = !live;
    if (live) shownStage = showStage($("z-stage"), h.stage, live, { last: shownStage });
    else if (shownStage) { showStage($("z-stage"), null, null, { last: shownStage }); shownStage = null; }
    if (!live && registered) { endedAt = Date.now(); leaveQuietly(); }
    if (!live && !registered) people(null);
    tick();
    register();
  }

  // A Zikr shows as ended only after three not-live answers in a row; a failed answer changes nothing.
  let misses = 0;
  async function refresh() {
    try {
      const r = await fetch("/data.json", { cache: "no-store" });
      const next = r.ok ? await r.json() : null;
      if (!next || next.ok === false || !Array.isArray(next.halqahs)) return;
      const now = next.halqahs.find(x => x.id === halqahID), before = halqah();
      if (now && !now.live && before.live && ++misses < 3) { now.live = before.live; now.stage = before.stage; }
      else if (now && now.live) misses = 0;
      data = { ...next, halqahID };
      render();
    } catch {}
  }
  setInterval(tick, 1000);
  setInterval(() => { if (!document.hidden) refresh(); }, 5000);
  document.addEventListener("visibilitychange", () => { if (!document.hidden) refresh(); });
  // Opened at #name or #zikr (a reload): the name screen, then the Zikr.
  go(location.hash === "#name" || location.hash === "#zikr" ? "name" : "landing", false);
  render();
})();
`;
