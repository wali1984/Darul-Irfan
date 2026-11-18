// north-america.wajidali.us: the North America Halqah's Zikr in the owner's own
// flow (owner 2026-11-17, "ziker-mockup"): a landing page, your name, then the
// Zikr itself: whether it is live, a countdown to the time the Halqah's admin
// set in the app, the live stage while it is on, and who has joined. Drawn in
// the sites' own dark theme with all its motion (owner, same day): the aurora,
// the rising motes, the turning pattern, the living logo, gold that shines.
// Live only: no recording or video is ever played here; the Halqah's sound is in
// the Darul Irfan app. Everything from the API is set with textContent.
import { animatedLogo, esc, QURAN_FONT, shell } from "./layout.js";
import { portrait } from "./home.js";
import { STAGE_SCRIPT, STAGE_STYLE, stageScreen } from "./stage.js";

const STYLE = `${QURAN_FONT}
.now .arabic{font-family:IndoPakQuran,Amiri,serif}
.screen{display:none}.screen.active{display:block}
main{min-height:calc(100svh - 260px)}
/* Landing: the hero, the living logo beside it */
/* A compact banner (owner 2026-11-17: "the banner is too big"): Hazrat ji's picture beside the words, as on the other sites. */
.screen.active{padding:clamp(22px,4vw,44px) 0 clamp(40px,6vw,72px)}
.z-hero{display:grid;grid-template-columns:1.1fr .9fr;gap:clamp(22px,4vw,48px);align-items:center}
.z-hero .logo .portrait{width:min(460px,100%)}
.z-hero>*{min-width:0}
@media (max-width:900px){.z-hero{grid-template-columns:1fr;text-align:center}.z-hero .lead{margin-inline:auto}.cta{justify-content:center}.z-hero .logo{order:-1}.z-hero .logo .portrait{width:min(380px,100%)}}
#nav-status{white-space:nowrap}
.z-hero h1{font-size:clamp(36px,4.6vw,62px);line-height:1.06;margin:12px 0 12px}
.cta{display:flex;gap:14px;flex-wrap:wrap;margin-top:30px}
.when{margin-top:18px;font:600 clamp(20px,2.2vw,26px)/1.3 var(--serif);color:var(--gold2)}
.when small{display:block;font:400 15px/1.5 var(--sans);color:var(--muted);margin-top:4px}
.when:empty{display:none}
.status{margin-top:4px}
/* The name this device remembers, with a way to change it (owner 2026-11-17). */
.as{margin-top:14px;color:var(--muted);font-size:14px}.as b{color:var(--gold2);font-weight:600}
.as a{color:var(--gold);text-decoration:none;border-bottom:1px solid rgba(217,181,106,.4)}.as a:hover{color:var(--gold2)}
/* Your name */
.name-wrap{display:grid;place-items:center;min-height:calc(100svh - 300px)}
.name-card{width:min(460px,100%);padding:clamp(26px,4vw,40px);text-align:center;display:grid;gap:14px}
.name-card h2{margin:6px 0 0}
.name-card .field{display:grid;gap:8px;text-align:left;font-size:14px;color:var(--muted)}
.name-card input{font:17px var(--sans);padding:14px 16px;border-radius:14px;border:1px solid var(--line);background:#031510;color:var(--ink);outline:none;transition:border-color .25s,box-shadow .25s}
.name-card input:focus{border-color:var(--gold);box-shadow:0 0 0 4px rgba(217,181,106,.14)}
.name-card .err{color:#fca5a5;font-size:14px;min-height:20px;text-align:left}
.name-card .btn{width:100%}
.name-card .back{color:var(--muted);font-size:14px;text-decoration:none}.name-card .back:hover{color:var(--gold2)}
/* The Zikr */
.z-top{display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:16px;margin-bottom:26px}
.z-top h2{margin:10px 0 0}
.z-grid{display:grid;gap:24px}
.countdown{padding:clamp(32px,5vw,56px) clamp(18px,3vw,32px);text-align:center;display:grid;gap:18px;justify-items:center}
.countdown .eyebrow{letter-spacing:.24em}
.countdown .label{font:600 clamp(24px,3vw,34px)/1.2 var(--serif);color:var(--ink)}
.time{display:flex;justify-content:center;gap:clamp(8px,2vw,18px)}
.unit{position:relative;min-width:clamp(84px,14vw,130px);padding:18px 10px 14px;border-radius:18px;border:1px solid rgba(243,220,157,.35);
  background:radial-gradient(120% 100% at 50% 0%,rgba(16,185,129,.22),transparent 70%),rgba(2,12,9,.55);box-shadow:0 0 40px -12px rgba(243,220,157,.35),inset 0 0 30px rgba(16,185,129,.12)}
.unit .num{display:block;font:700 clamp(40px,7vw,76px)/1 var(--serif);background:linear-gradient(100deg,var(--gold2),#fff6dc 30%,var(--gold) 55%,var(--gold2) 80%);background-size:220% 100%;
  -webkit-background-clip:text;background-clip:text;color:transparent;animation:shine 6s linear infinite;filter:drop-shadow(0 0 18px rgba(243,220,157,.3))}
.unit .num.tick{animation:shine 6s linear infinite,tick .6s cubic-bezier(.2,.8,.2,1)}
@keyframes tick{0%{transform:translateY(-8px) scale(1.06);opacity:.4}100%{transform:none;opacity:1}}
.unit .unit-label{display:block;margin-top:8px;color:var(--gold);font:600 11px/1 var(--sans);letter-spacing:.22em;text-transform:uppercase}
.sentence{color:var(--muted);font-size:17px}.sentence strong{color:var(--gold2);font-weight:600}
.local{color:var(--muted);font-size:14px}
.local:empty,.sentence:empty{display:none}
/* The Method of Zikr and the Shajra beside the stage, not in a footer (owner 2026-11-17). */
.z-video{position:relative;aspect-ratio:16/9;background:#000}
.z-video iframe{position:absolute;inset:0;width:100%;height:100%;border:0}
/* Nothing on the stream can be tapped: no play, no pause, no seeking. */
.z-video .shield{position:absolute;inset:0;z-index:1;background:transparent}
.z-video .sound{position:absolute;z-index:2;left:50%;bottom:16px;translate:-50% 0}
.z-links{display:flex;flex-wrap:wrap;gap:12px;justify-content:center}
@media (max-width:600px){.z-links .btn{flex:1}}
.participants{padding:clamp(20px,3vw,28px)}
.participants h3{display:flex;justify-content:space-between;align-items:baseline;font-size:28px;margin-bottom:14px}
.participants h3 span{font:600 15px var(--sans);color:var(--gold)}
.participants .none,.participants .more{color:var(--muted);font-size:15px;margin:0}
.participants .more{margin-top:14px}
.plist{list-style:none;margin:0;padding:0;display:grid;grid-template-columns:repeat(auto-fill,minmax(230px,1fr));column-gap:26px}
.plist li{display:flex;align-items:center;gap:12px;padding:11px 0;border-bottom:1px solid var(--line);animation:arrive .7s cubic-bezier(.2,.8,.2,1) both}
@keyframes arrive{from{opacity:0;transform:translateY(10px)}}
.avatar{width:38px;height:38px;border-radius:50%;flex:none;display:grid;place-items:center;font:700 14px var(--sans);color:#04150f;
  background:linear-gradient(135deg,var(--emerald2),#0f766e);box-shadow:0 0 16px -4px rgba(52,211,153,.6)}
.avatar.admin-av{background:linear-gradient(135deg,var(--gold2),var(--gold));box-shadow:0 0 18px -4px rgba(243,220,157,.75)}
.pname{flex:1;min-width:0;overflow-wrap:anywhere}
.tag{font:600 10px/1 var(--sans);letter-spacing:.12em;text-transform:uppercase;padding:5px 9px;border-radius:999px;border:1px solid var(--line);color:var(--gold)}
.tag.you{color:var(--emerald2);border-color:rgba(52,211,153,.45)}
.leave-row{display:flex;justify-content:flex-end;margin-top:6px}
@media (max-width:600px){.leave-row .btn{width:100%}.z-top{justify-content:center;text-align:center}.plist{grid-template-columns:1fr}.unit{min-width:0;flex:1}}
`;

export function zikrPage(site, others, initial) {
  // The site's own name for its Halqah (the platform's may be written differently).
  const h = site.halqahs[0];
  const state = JSON.stringify({ ...initial, halqahID: h.id }).replace(/</g, "\\u003c");
  const title = `${h.name} Halqah`;
  const body = `
  <section class="screen active" id="screen-landing" aria-labelledby="landing-title"><div class="wrap z-hero">
    <div>
      <div class="eyebrow reveal">${esc(site.region)}</div>
      <h1 class="reveal shine" style="--d:80ms" id="landing-title">${esc(title)}</h1>
      <p class="lead reveal" style="--d:160ms">Join the Zikr of the Halqah. Everyone is welcome.</p>
      <div class="status reveal" style="--d:200ms"><span class="chip off" data-chip>Zikr Not Started</span></div>
      <div class="when reveal" style="--d:220ms" id="landing-when"></div>
      <div class="cta reveal" style="--d:260ms">
        <a href="#name" class="btn btn-gold" id="landing-join">Join the Zikr →</a>
      </div>
      <div class="as reveal" style="--d:280ms" id="landing-as" hidden>Joining as <b id="landing-name"></b> · <a href="#name" data-change-name>Change name</a></div>
    </div>
    <div class="logo reveal" style="--d:200ms">${portrait(initial.picture || initial.pictureFallback)}</div>
  </div></section>

  <section class="screen" id="screen-name" aria-labelledby="name-title"><div class="wrap name-wrap">
    <form class="panel name-card reveal" id="name-form" novalidate>
      ${animatedLogo("72px", "mini")}
      <div class="eyebrow">${esc(title)}</div>
      <h2 id="name-title">Join the Zikr</h2>
      <p class="quiet">Enter your name so others can see you joined. This device remembers it for next time.</p>
      <label class="field">Your name<input id="nameInput" name="name" type="text" placeholder="e.g. Fatima" maxlength="40" autocomplete="name" required></label>
      <div class="err" id="name-error" role="alert"></div>
      <button class="btn btn-gold" id="joinBtn" disabled>Join</button>
      <a href="#" class="back" id="name-back">← Back</a>
    </form>
  </div></section>

  <section class="screen" id="screen-joined" aria-labelledby="joined-title"><div class="wrap">
    <div class="z-top reveal">
      <div><div class="eyebrow">${esc(site.region)} · Live Zikr</div><h2 id="joined-title">${esc(title)} Zikr</h2>
        <div class="as" id="joined-as" hidden>Joined as <b id="joined-name"></b> · <a href="#name" data-change-name>Change name</a></div></div>
      <span class="chip off" data-chip role="status">Zikr Not Started</span>
    </div>
    <div class="z-grid">
      <div class="panel countdown reveal" id="countdownPanel">
        <div class="eyebrow" id="cdEyebrow">Next Zikr</div>
        <div class="label" id="cdLabel">Zikr will start in</div>
        <div class="time" id="cdTime">
          <div class="unit"><span class="num" id="cdH">00</span><span class="unit-label">Hours</span></div>
          <div class="unit"><span class="num" id="cdM">00</span><span class="unit-label">Minutes</span></div>
          <div class="unit"><span class="num" id="cdS">00</span><span class="unit-label">Seconds</span></div>
        </div>
        <div class="sentence" id="cdSentence"></div>
        <div class="local" id="cdLocal"></div>
      </div>
      <div class="panel reveal" id="videoPanel" hidden>
        <div class="z-video" id="zVideo" hidden><div class="shield" aria-hidden="true"></div><button class="btn btn-gold sound" id="zSound" hidden>Tap for sound</button></div>
        ${stageScreen("z-stage", "Zikr will start soon")}
      </div>
      <div class="z-links reveal"><a class="btn btn-gold" href="/method-of-zikr">Method of Zikr</a><a class="btn btn-gold" href="/shajra">Shajra</a></div>
      <div class="panel participants reveal" style="--d:120ms">
        <h3>Participants <span id="pCount">0</span></h3>
        <p class="none" id="pNone">Participants show here when the Zikr begins.</p>
        <ul class="plist" id="plist"></ul>
        <p class="more" id="pMore" hidden></p>
      </div>
      <div class="leave-row"><button class="btn btn-ghost" id="leaveBtn">Leave Zikr</button></div>
    </div>
  </div></section>`;
  return shell({
    site, others, title: `${title} · Naqshbandia Owaisiah`, description: `Join the Zikr of the ${h.name} Halqah, Naqshbandia Owaisiah. Everyone is welcome.`,
    active: "halqahs", extraStyle: STAGE_STYLE + STYLE, body, footer: false,
    script: `<script type="application/json" id="initial">${state}</script><script>${STAGE_SCRIPT}${CLIENT}</script>`,
  });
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
  const validName = v => typeof v === "string" && v.trim().length > 0 && v.length <= 40 && !/[<>\\u0000-\\u001f]/.test(v);
  const valid = () => validName(input.value);
  const check = () => { button.disabled = !valid(); $("name-error").textContent = /[<>]/.test(input.value) ? "Please leave out < and >." : ""; };
  input.addEventListener("input", check); check();
  // A remembered name joins straight away; "Change name" opens the name screen with it filled in.
  function showName() {
    const has = validName(saved.name);
    $("landing-as").hidden = !has; $("landing-name").textContent = has ? saved.name : "";
    $("landing-join").textContent = has ? "Join as " + saved.name + " →" : "Join the Zikr →";
    $("joined-as").hidden = !you; $("joined-name").textContent = you;
  }
  function askName() {
    input.value = you || (validName(saved.name) ? saved.name : ""); check();
    const has = validName(saved.name);
    $("name-title").textContent = has ? "Update your name" : "Join the Zikr";
    button.textContent = has ? "Save and join" : "Join";
    go("name");
  }
  $("landing-join").addEventListener("click", e => {
    e.preventDefault();
    if (!validName(saved.name)) return askName();
    you = saved.name.trim(); showName(); go("joined"); register();
  });
  document.querySelectorAll("[data-change-name]").forEach(a => a.addEventListener("click", e => { e.preventDefault(); askName(); }));
  $("name-back").addEventListener("click", e => { e.preventDefault(); history.back(); });
  $("name-form").addEventListener("submit", e => {
    e.preventDefault();
    if (!valid()) return;
    const name = input.value.trim().replace(/\\s+/g, " ");
    // A changed name is sent again, so the others see the new one.
    if (name !== you) registered = null;
    you = name; saved.name = name;
    store.set("zikr.visitor", JSON.stringify(saved));
    showName(); go("joined"); register();
  });

  // Counted in the Zikr once it is live (the platform keeps nothing before):
  // on joining, and again for each new session while this screen is open.
  // Before the Zikr is live the visitor waits in the Halqah's waiting list, shown to
  // everyone waiting (owner 2026-11-17); once it is live they join the session itself.
  async function register() {
    const h = halqah();
    if (screen !== "joined" || joining) return;
    const key = h.live ? (h.live.sessionID || h.live.startedAt) : "waiting";
    if (registered === key) return;
    joining = true;
    try {
      const r = await fetch("/join/" + halqahID, { method: "POST", headers: { "content-type": "application/json" },
        body: JSON.stringify({ name: you, guestSecret: secret(), participants: true, waiting: !h.live }) });
      const body = await r.json().catch(() => ({}));
      if (r.ok) { registered = key; people(body.participants); startPresence(); }
    } catch {} finally { joining = false; }
  }
  function startPresence() {
    clearInterval(presence);
    presence = setInterval(async () => {
      if (screen !== "joined" || !registered) return;
      try {
        const r = await fetch("/presence/" + halqahID, { method: "POST", headers: { "content-type": "application/json" },
          body: JSON.stringify({ guestSecret: secret(), participants: true, waiting: registered === "waiting" }) });
        if (r.ok) people((await r.json()).participants);
      } catch {}
    }, 20000);
  }
  function leaveQuietly() { clearInterval(presence); presence = null; registered = null; people(null); playVideo(null); }

  // The YouTube video the Halqah's session is playing, shown as a stream (owner
  // 2026-11-17): it starts where the session is, has no controls, cannot be paused,
  // sought or tapped, and keeps itself at the session's moment. It follows the
  // session alone: an admin's pause, seek or next item in the app (the platform's
  // mark); a phone putting the app away pauses only that phone, never the session.
  // Driven through YouTube's embed messages (enablejsapi), no outside script.
  const YT = "https://www.youtube-nocookie.com";
  let player = null;
  function command(func, args) {
    try { player && player.frame.contentWindow.postMessage(JSON.stringify({ event: "command", func: func, args: args || [], id: 1, channel: "widget" }), YT); } catch {}
  }
  addEventListener("message", e => {
    if (e.origin !== YT || !player || e.source !== player.frame.contentWindow) return;
    let m; try { m = typeof e.data === "string" ? JSON.parse(e.data) : e.data; } catch { return; }
    const info = m && (m.info || null);
    if (m && m.event === "onReady") player.ready = true;
    if (m && m.event === "onStateChange" && typeof m.info === "number") player.state = m.info;
    if (info && typeof info === "object") {
      if (typeof info.playerState === "number") player.state = info.playerState;
      if (typeof info.currentTime === "number") player.time = info.currentTime;
      if (typeof info.muted === "boolean") player.muted = info.muted;
    }
  });
  // Where the session is now, in seconds into the video.
  function sessionAt(p) {
    const since = p.at && !p.paused ? Math.max(0, (Date.now() - Date.parse(p.at)) / 1000) : 0;
    return Math.max(0, (p.positionSeconds || 0) + since);
  }
  function soundButton(show) {
    const b = $("zSound"); if (b) b.hidden = !show;
  }
  function playVideo(p) {
    const box = $("zVideo");
    if (!p || !p.videoID) {
      if (player) { player.frame.remove(); player = null; }
      soundButton(false);
      box.hidden = true;
      return;
    }
    box.hidden = false;
    if (!player || player.videoID !== p.videoID) {
      if (player) player.frame.remove();
      const frame = document.createElement("iframe");
      frame.src = YT + "/embed/" + encodeURIComponent(p.videoID) + "?enablejsapi=1&autoplay=1&controls=0&disablekb=1&fs=0&rel=0&playsinline=1&iv_load_policy=3&cc_load_policy=0" +
        "&start=" + Math.floor(p.live ? 0 : sessionAt(p)) + "&origin=" + encodeURIComponent(location.origin);
      frame.title = p.title || "Halqah Zikr";
      frame.allow = "autoplay; encrypted-media";
      frame.tabIndex = -1;
      player = { frame: frame, videoID: p.videoID, mark: p.mark, state: -1, time: 0, muted: false, ready: false, born: Date.now(), p: p };
      frame.addEventListener("load", () => {
        try { frame.contentWindow.postMessage(JSON.stringify({ event: "listening", id: 1, channel: "widget" }), YT); } catch {}
        command("playVideo");
      });
      box.prepend(frame);
      return;
    }
    player.p = p;
    keepStreaming(p.mark !== player.mark);
    player.mark = p.mark;
  }
  // Every few seconds: the session's moment, playing (or held where an admin
  // paused it). A browser that will not start sound by itself plays silently
  // with a "Tap for sound" button over it.
  function keepStreaming(moved) {
    if (!player) return;
    const p = player.p;
    if (p.paused) { command("pauseVideo"); if (moved) command("seekTo", [sessionAt(p), true]); return; }
    if (!p.live && (moved || (player.ready && player.state === 1 && Math.abs(player.time - sessionAt(p)) > 8))) command("seekTo", [sessionAt(p), true]);
    // Stopped: started again. Only when starting with sound keeps failing is it muted.
    if (player.state !== 1 && player.state !== 3) {
      player.tries = (player.tries || 0) + 1;
      if (player.tries >= 2 && Date.now() - player.born > 3000) { command("mute"); soundButton(true); }
      command("playVideo");
    } else player.tries = 0;
    if (player.state === 1) soundButton(!!player.muted);
  }
  setInterval(() => { if (player && !document.hidden) keepStreaming(false); }, 4000);
  $("zSound").addEventListener("click", () => { command("unMute"); command("setVolume", [100]); command("playVideo"); soundButton(false); });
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
    $("pNone").textContent = screen === "joined" ? "Joining…" : "Participants show here once you join.";
  }

  // Live is the platform's word alone; the countdown only says when it is due.
  function badge(live) {
    document.querySelectorAll("[data-chip]").forEach(b => {
      b.className = "chip " + (live ? (live.isTest ? "test" : "live") : "off");
      b.textContent = live ? (live.isTest ? "Test Zikr" : "Zikr Live") : "Zikr Not Started";
    });
    const nav = $("nav-status");
    if (nav) { nav.className = "chip " + (live ? "live" : "off"); nav.textContent = live ? "Live now" : "Offline"; }
    $("landing-join").classList.toggle("live", !!live);
  }
  // A number that changes arrives with a small drop of light.
  function set(id, text) {
    const n = $(id);
    if (n.textContent === text) return;
    n.textContent = text; n.classList.remove("tick"); void n.offsetWidth; n.classList.add("tick");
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
      const small = document.createElement("small"); small.textContent = (Date.parse(next.startsAt) <= Date.now() ? "Due now · " : "Next: ") + localTime(next.startsAt) + " your time"; landing.append(small);
    }
    if (h.live) return;
    const ms = next ? Date.parse(next.startsAt) - Date.now() : NaN;
    const ended = endedAt && Date.now() - endedAt < 30 * 60000;
    $("cdEyebrow").textContent = next ? next.title || "Next Zikr" : "Halqah Zikr";
    $("cdLabel").textContent = ended ? "The Zikr has ended. JazakAllahu khairan." : next && ms > 0 ? "Zikr will start in" : next ? "The Zikr will begin any moment" : "The Zikr will show here as soon as it begins";
    $("cdTime").hidden = !(next && ms > 0);
    $("cdLocal").textContent = next ? next.label + " · " + localTime(next.startsAt) + " your time" : "";
    if (next && ms > 0) {
      const s = Math.floor(ms / 1000), H = Math.floor(s / 3600), M = Math.floor(s % 3600 / 60);
      set("cdH", pad(H)); set("cdM", pad(M)); set("cdS", pad(s % 60));
      const days = Math.floor(H / 24);
      const sentence = $("cdSentence"); sentence.textContent = "Zikr will start in ";
      const strong = document.createElement("strong");
      strong.textContent = days ? plural(days, "day") + " and " + plural(H % 24, "hour")
        : H ? plural(H, "hour") + " and " + plural(M, "minute") : M ? plural(M, "minute") : plural(s % 60, "second");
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
    // A video playing takes the stage's place, unless an admin is also calling the stages.
    const video = live && screen === "joined" ? h.playing : null;
    playVideo(video);
    $("z-stage").hidden = !!(video && !h.stage);
    if (live) shownStage = showStage($("z-stage"), h.stage, live, { last: shownStage, picture: data.picture || data.pictureFallback, fallback: data.pictureFallback });
    else if (shownStage) { showStage($("z-stage"), null, null, { last: shownStage }); shownStage = null; }
    // The Zikr ended: out of the session, and (still on this screen) back into the waiting list.
    if (!live && registered && registered !== "waiting") { endedAt = Date.now(); leaveQuietly(); }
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
  // Hazrat ji's picture on the banner: the HD picture, else the smaller one.
  const photo = $("photo");
  if (photo) photo.onerror = () => { if (data.pictureFallback && photo.getAttribute("src") !== data.pictureFallback) photo.src = data.pictureFallback; };
  showName();
  // Opened at #name (a reload): the name screen; at #zikr: straight back in with the remembered name.
  if (location.hash === "#zikr" && validName(saved.name)) { you = saved.name.trim(); showName(); go("joined", false); }
  else if (location.hash === "#name" || location.hash === "#zikr") askName();
  else go("landing", false);
  render();
})();
`;
