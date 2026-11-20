// north-america.wajidali.us: the North America Halqah's Zikr (owner 2026-11-17,
// "ziker-mockup"; trimmed by the owner 2026-11-18). The first screen asks the
// visitor's name (remembered on this device, filled in next time) and goes straight
// to the Zikr: its name, "Joined as ... - Change name", whether it is live (green)
// or not (red), the Halqah's YouTube video as a stream with sound (or, while nothing
// plays or an admin has paused it, the Halqah's schedule), who has joined, and
// Leave Zikr. No header, footer, countdown, stage text, Method of Zikr or Shajra
// here. Drawn in the sites' own dark theme with its motion. Everything from the
// API is set with textContent.
import { esc, shell } from "./layout.js";

const STYLE = `
.screen{display:none}.screen.active{display:block}
.screen.active{padding:clamp(18px,3vw,36px) 0 clamp(32px,5vw,56px)}
/* Your name */
.name-wrap{display:grid;place-items:center;min-height:calc(100svh - 80px)}
.name-card{width:min(460px,100%);padding:clamp(26px,4vw,40px);text-align:center;display:grid;gap:14px}
.name-card h1{font-size:clamp(28px,3.6vw,40px);line-height:1.1;margin:6px 0 0}
.name-card .field{display:grid;gap:8px;text-align:left;font-size:14px;color:var(--muted)}
.name-card input{font:17px var(--sans);padding:14px 16px;border-radius:14px;border:1px solid var(--line);background:#031510;color:var(--ink);outline:none;transition:border-color .25s,box-shadow .25s}
.name-card input:focus{border-color:var(--gold);box-shadow:0 0 0 4px rgba(217,181,106,.14)}
.name-card .err{color:#fca5a5;font-size:14px;min-height:20px;text-align:left}
.name-card .btn{width:100%}
/* The Zikr */
.z-top{display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:12px 16px;margin-bottom:20px}
.z-top h1{font-size:clamp(28px,4vw,48px);line-height:1.08;margin:0}
.as{margin-top:8px;color:var(--muted);font-size:14px}.as b{color:var(--gold2);font-weight:600}
.as a{color:var(--gold);text-decoration:none;border-bottom:1px solid rgba(217,181,106,.4)}.as a:hover{color:var(--gold2)}
/* Live is green, not live is red (owner 2026-11-18). */
.zchip{display:inline-flex;align-items:center;gap:8px;padding:7px 14px;border-radius:999px;font:600 12px/1 var(--sans);letter-spacing:.12em;text-transform:uppercase;white-space:nowrap}
.zchip::before{content:"";width:8px;height:8px;border-radius:50%;background:currentColor}
.zchip.on{color:#bbf7d0;border:1px solid rgba(74,222,128,.6);background:rgba(34,197,94,.14)}
.zchip.on::before{box-shadow:0 0 0 0 rgba(74,222,128,.7);animation:pulse 1.8s ease-out infinite}
.zchip.off{color:#fecaca;border:1px solid rgba(248,113,113,.6);background:rgba(239,68,68,.12)}
@keyframes pulse{to{box-shadow:0 0 0 10px rgba(74,222,128,0)}}
.z-grid{display:grid;gap:20px}
.z-video{position:relative;aspect-ratio:16/9;background:#000}
.z-video iframe{position:absolute;inset:0;width:100%;height:100%;border:0}
/* Nothing on the stream can be tapped: no play, no pause, no seeking. */
.z-video .shield{position:absolute;inset:0;z-index:1;background:transparent}
/* Covers the player while nothing plays, an admin has paused it, or it has not begun. */
.soon{position:absolute;inset:0;z-index:2;display:grid;place-content:center;justify-items:center;gap:14px;text-align:center;
  background:radial-gradient(90% 90% at 50% 40%,rgba(16,185,129,.18),transparent 70%),#03130d;transition:opacity .5s}
.soon[hidden]{display:grid;opacity:0;pointer-events:none}
/* Under the video, only while it plays with no sound: "Unmute Audio" (owner 2026-11-18). */
.sound-row{display:grid;justify-items:center;gap:6px;padding:12px 0 2px}
.sound-row .btn{min-width:190px}
.sound-row[hidden],.sound-row .btn[hidden]{display:none}
.sound-row .btn{box-shadow:0 10px 30px -10px rgba(217,181,106,.7);animation:beckon 2.4s ease-in-out infinite}
.sound-hint{margin:0;color:var(--muted);font-size:13px;text-align:center}.sound-hint[hidden]{display:none}
.z-video.open .shield{display:none}
.soon .eyebrow{letter-spacing:.24em}
.soon .lines{display:grid;gap:6px}
.soon .local{color:var(--muted);font-size:clamp(13px,1.6vw,16px)}.soon .local:empty{display:none}
.soon b{display:block;padding-inline:16px;font:600 clamp(22px,3.6vw,42px)/1.15 var(--serif);background:linear-gradient(100deg,var(--gold2),#fff6dc 30%,var(--gold) 55%,var(--gold2) 80%);background-size:220% 100%;
  -webkit-background-clip:text;background-clip:text;color:transparent;animation:shine 6s linear infinite}
/* Participants: small type, no padding (owner 2026-11-18). */
.participants{padding:0}
.participants h3{display:flex;align-items:center;gap:8px;font-size:18px;margin:0 0 6px}
.participants h3 span{font:600 11px/1 var(--sans);color:var(--gold);padding:4px 8px;border-radius:999px;border:1px solid var(--line)}
.participants .none,.participants .more{color:var(--muted);font-size:13px;margin:0}
.plist{list-style:none;margin:0;padding:0;display:grid;grid-template-columns:repeat(auto-fill,minmax(220px,1fr));column-gap:24px}
.plist li{display:flex;align-items:center;gap:8px;padding:0;font-size:13px;line-height:1.9;border-bottom:1px solid var(--line);animation:arrive .7s cubic-bezier(.2,.8,.2,1) both}
@keyframes arrive{from{opacity:0;transform:translateY(6px)}}
.avatar{width:20px;height:20px;border-radius:50%;flex:none;display:grid;place-items:center;font:700 9px var(--sans);color:#04150f;
  background:linear-gradient(135deg,var(--emerald2),#0f766e)}
.avatar.admin-av{background:linear-gradient(135deg,var(--gold2),var(--gold))}
.pname{min-width:0;overflow-wrap:anywhere}
.tag{font:600 9px/1 var(--sans);letter-spacing:.1em;text-transform:uppercase;padding:3px 6px;border-radius:999px;border:1px solid var(--line);color:var(--gold)}
.tag.you{color:var(--emerald2);border-color:rgba(52,211,153,.45)}
.leave-row{display:flex;justify-content:flex-end}
@media (max-width:600px){.z-top{justify-content:center;text-align:center}.plist{grid-template-columns:1fr}.leave-row .btn{width:100%}}
`;

export function zikrPage(site, others, initial) {
  const h = site.halqahs[0];
  const state = JSON.stringify({ ...initial, halqahID: h.id }).replace(/</g, "\\u003c");
  const name = `${h.name} Evening Zikr`;
  const body = `
  <section class="screen active" id="screen-name" aria-labelledby="name-title"><div class="wrap name-wrap">
    <form class="panel name-card reveal" id="name-form" novalidate>
      <h1 class="shine" id="name-title">${esc(name)}</h1>
      <label class="field">Your name<input id="nameInput" name="name" type="text" placeholder="e.g. Fatima" maxlength="40" autocomplete="name" required></label>
      <div class="err" id="name-error" role="alert"></div>
      <button class="btn btn-gold" id="joinBtn" disabled>Join the Zikr</button>
    </form>
  </div></section>

  <section class="screen" id="screen-joined" aria-labelledby="joined-title"><div class="wrap">
    <div class="z-top reveal">
      <div><h1 class="shine" id="joined-title">${esc(name)}</h1>
        <div class="as" id="joined-as">Joined as <b id="joined-name"></b> - <a href="#name" data-change-name>Change name</a></div></div>
      <span class="zchip off" id="zChip" role="status">Zikr not live</span>
    </div>
    <div class="z-grid">
      <div class="panel reveal" id="videoPanel">
        <div class="z-video" id="zVideo"><div class="shield" aria-hidden="true"></div><div class="soon" id="zSoon"><div class="eyebrow">${esc(h.name)} Schedule</div><div class="lines" id="zLines"><b>Starting soon</b></div><div class="local" id="zLocal"></div></div></div>
        <div class="sound-row" id="zSoundRow" hidden><button type="button" class="btn btn-gold" id="zSound" hidden>Unmute Audio</button><p class="sound-hint" id="zHint" hidden>Tap the video to turn the sound on</p></div>
      </div>
      <div class="participants reveal" style="--d:120ms">
        <h3>Participants <span id="pCount">0</span></h3>
        <p class="none" id="pNone">Joining…</p>
        <ul class="plist" id="plist"></ul>
        <p class="more" id="pMore" hidden></p>
      </div>
      <div class="leave-row"><button class="btn btn-ghost" id="leaveBtn">Leave Zikr</button></div>
    </div>
  </div></section>`;
  return shell({
    site, others, title: `${name} · Naqshbandia Owaisiah`, description: `Join the ${name} of the ${h.name} Halqah, Naqshbandia Owaisiah. Everyone is welcome.`,
    active: "halqahs", extraStyle: STYLE, body, footer: false, nav: false,
    script: `<script type="application/json" id="initial">${state}</script><script>${CLIENT}</script>`,
  });
}

const CLIENT = `
(() => {
  const $ = id => document.getElementById(id);
  const store = { get(k) { try { return localStorage.getItem(k); } catch { return null; } }, set(k, v) { try { localStorage.setItem(k, v); } catch {} } };
  let data = JSON.parse($("initial").textContent);
  const halqahID = data.halqahID;
  let you = "", registered = null, joining = false, presence = null, screen = "name";
  const halqah = () => data.halqahs.find(h => h.id === halqahID) || { live: null };

  function secret() {
    let s = store.get("zikr.secret");
    if (!s || !/^[0-9a-f]{64}$/.test(s)) { s = [...crypto.getRandomValues(new Uint8Array(32))].map(b => b.toString(16).padStart(2, "0")).join(""); store.set("zikr.secret", s); }
    return s;
  }

  // Two screens, with the browser's Back button: your name, then #zikr.
  // The screen stays on the whole time a visitor is on the Zikr screen (owner
  // 2026-11-18: "if any one in the session on app or browser the phone should
  // stay awake"): the browser's Screen Wake Lock, asked again whenever the page
  // comes back, since the browser lets it go when the page is hidden.
  let wake = null;
  async function stayAwake() {
    if (screen !== "joined" || document.hidden || wake || !("wakeLock" in navigator)) return;
    try {
      wake = await navigator.wakeLock.request("screen");
      wake.addEventListener("release", () => { wake = null; });
      if (screen !== "joined") { wake.release().catch(() => {}); wake = null; }
    } catch { wake = null; }
  }
  function sleepAllowed() { if (wake) { wake.release().catch(() => {}); wake = null; } }
  function go(name, push = true) {
    screen = name;
    if (name === "joined") stayAwake(); else sleepAllowed();
    document.querySelectorAll(".screen").forEach(s => s.classList.toggle("active", s.id === "screen-" + name));
    if (push) history.pushState({ screen: name }, "", name === "joined" ? "#zikr" : location.pathname);
    if (name === "name") setTimeout(() => $("nameInput").focus(), 50);
    window.scrollTo(0, 0);
    render();
  }
  addEventListener("popstate", () => {
    const want = location.hash === "#zikr" && you ? "joined" : "name";
    if (want !== "joined") leaveQuietly();
    go(want, false);
  });

  // Your name: remembered on this browser and filled in next time; shown to the others in the Zikr.
  // The first screen always asks (filled in): its button is the tap that lets the Zikr's sound start by itself.
  const input = $("nameInput"), button = $("joinBtn");
  const saved = (() => { try { return JSON.parse(store.get("zikr.visitor") || "{}"); } catch { return {}; } })();
  const validName = v => typeof v === "string" && v.trim().length > 0 && v.length <= 40 && !/[<>\\u0000-\\u001f]/.test(v);
  const valid = () => validName(input.value);
  const check = () => { button.disabled = !valid(); $("name-error").textContent = /[<>]/.test(input.value) ? "Please leave out < and >." : ""; };
  input.addEventListener("input", () => { check(); button.textContent = "Join the Zikr"; });
  function askName(push) {
    input.value = you || (validName(saved.name) ? saved.name : ""); check();
    button.textContent = valid() ? "Join the Zikr as " + input.value.trim() : "Join the Zikr";
    go("name", push);
  }
  document.querySelectorAll("[data-change-name]").forEach(a => a.addEventListener("click", e => { e.preventDefault(); leaveQuietly(); askName(true); }));
  $("name-form").addEventListener("submit", e => {
    e.preventDefault();
    if (!valid()) return;
    const name = input.value.trim().replace(/\\s+/g, " ");
    // A changed name is sent again, so the others see the new one.
    if (name !== you) registered = null;
    you = name; saved.name = name;
    store.set("zikr.visitor", JSON.stringify(saved));
    $("joined-name").textContent = you;
    go("joined"); register();
  });

  // Counted in the Zikr once it is live; before that the visitor waits in the Halqah's
  // waiting list, shown to everyone waiting (owner 2026-11-17).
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

  // The YouTube video the Halqah's session is playing, shown as a stream: it starts
  // where the session is, with sound, has no controls, cannot be paused, sought or
  // tapped, and keeps itself at the session's moment. While nothing plays, an admin
  // has paused it, or it has not begun, the Halqah's schedule covers it (owner 2026-11-18).
  // Driven through YouTube's embed messages (enablejsapi), no outside script.
  const YT = "https://www.youtube-nocookie.com";
  let player = null;
  // Phones (and Safari) start every video MUTED on purpose (owner 2026-11-18: on an iPhone
  // the video played silent while YouTube said the sound was on, and nothing showed it).
  // Muted by us means the page knows the sound is off, so "Unmute Audio" shows.
  const ua = navigator.userAgent || "";
  const startMuted = /iPhone|iPad|iPod|Android|Mobi/i.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1) ||
    (/Safari/.test(ua) && !/Chrome|Chromium|CriOS|FxiOS|Edg|OPR/.test(ua));
  function command(func, args) {
    try { player && player.frame.contentWindow.postMessage(JSON.stringify({ event: "command", func: func, args: args || [], id: 1, channel: "widget" }), YT); } catch {}
  }
  addEventListener("message", e => {
    if (e.origin !== YT || !player || e.source !== player.frame.contentWindow) return;
    let m; try { m = typeof e.data === "string" ? JSON.parse(e.data) : e.data; } catch { return; }
    player.heard = true;
    const info = m && (m.info || null);
    if (m && m.event === "onReady") player.ready = true;
    if (m && m.event === "onStateChange" && typeof m.info === "number") player.state = m.info;
    if (info && typeof info === "object") {
      if (typeof info.playerState === "number") player.state = info.playerState;
      if (typeof info.currentTime === "number") player.time = info.currentTime;
      if (typeof info.muted === "boolean") player.muted = info.muted;
    }
    if (player.state === 1) { player.played = true; if (!player.since) player.since = Date.now(); }
    else if (player.state !== 3) player.since = 0;
    // A clip stops at its End at: the player is never let run past it.
    const end = player.p.endSeconds;
    if (!player.p.live && typeof end === "number" && player.state === 1 && player.time >= end - 0.25) command("pauseVideo");
    cover(); soundButton();
  });
  function cover() {
    if (!$("zHint").hidden && player && !held(player.p)) { $("zSoon").hidden = true; return; }
    // YouTube draws its title and a play sign over the first moments: the cover stays 6 s more.
    const showing = !!player && !held(player.p) && (((player.state === 1 || (player.state === 3 && player.played)) && player.since && Date.now() - player.since > 6000) ||
      (!player.heard && Date.now() - player.born > 8000));
    $("zSoon").hidden = showing;
  }
  // Where the session is now, in seconds into the video (the platform sends the video's own
  // time). A clip (owner 2026-11-19: Start at / End at) is never sought before its start or past its end.
  function clockAt(p) {
    const since = p.at && !p.paused ? Math.max(0, (Date.now() - Date.parse(p.at)) / 1000) : 0;
    return Math.max(0, (p.positionSeconds || 0) + since);
  }
  function sessionAt(p) {
    let at = clockAt(p);
    if (typeof p.startSeconds === "number") at = Math.max(p.startSeconds, at);
    if (typeof p.endSeconds === "number") at = Math.min(p.endSeconds, at);
    return at;
  }
  // The clip has reached its End at: the video holds there under the schedule, as when paused.
  function ended(p) { return !p.live && typeof p.endSeconds === "number" && clockAt(p) >= p.endSeconds - 0.5; }
  function held(p) { return !!p.paused || ended(p); }
  function playVideo(p) {
    if (!p || !p.videoID) {
      if (player) { player.frame.remove(); player = null; }
      hint(false); cover(); soundButton();
      return;
    }
    if (!player || player.videoID !== p.videoID) {
      if (player) player.frame.remove();
      const frame = document.createElement("iframe");
      frame.src = YT + "/embed/" + encodeURIComponent(p.videoID) + "?enablejsapi=1&autoplay=1&controls=0&disablekb=1&fs=0&rel=0&playsinline=1&iv_load_policy=3&cc_load_policy=0" +
        "&start=" + Math.floor(p.live ? 0 : sessionAt(p)) + (!p.live && typeof p.endSeconds === "number" ? "&end=" + Math.ceil(p.endSeconds) : "") + (startMuted ? "&mute=1" : "") + "&origin=" + encodeURIComponent(location.origin);
      frame.title = p.title || "Halqah Zikr";
      frame.allow = "autoplay; encrypted-media";
      frame.tabIndex = -1;
      player = { frame: frame, videoID: p.videoID, mark: p.mark, state: -1, time: 0, muted: false, ready: false, heard: false, played: false, born: Date.now(), p: p,
        silenced: startMuted };
      frame.addEventListener("load", () => {
        try { frame.contentWindow.postMessage(JSON.stringify({ event: "listening", id: 1, channel: "widget" }), YT); } catch {}
        if (!player.silenced) { command("unMute"); command("setVolume", [100]); } else command("mute");
        command("playVideo");
      });
      $("zVideo").prepend(frame);
      cover(); soundButton();
      return;
    }
    player.p = p;
    keepStreaming(p.mark !== player.mark);
    player.mark = p.mark;
  }
  // Every few seconds: the session's moment, playing (or held where an admin paused it).
  // Sound starts by itself where the browser allows it (the Join tap); a browser that
  // refuses (iPhone Safari mostly) plays silently and the button under the video says
  // "Unmute Audio".
  function keepStreaming(moved) {
    if (!player) return;
    const p = player.p;
    if (held(p)) { command("pauseVideo"); if (moved) command("seekTo", [sessionAt(p), true]); cover(); soundButton(); return; }
    if (!p.live && (moved || (player.ready && player.state === 1 && Math.abs(player.time - sessionAt(p)) > 8))) command("seekTo", [sessionAt(p), true]);
    if (player.state !== 1 && player.state !== 3) {
      player.tries = (player.tries || 0) + 1;
      if (!player.silenced && $("zHint").hidden && player.tries >= 2 && Date.now() - player.born > 3000) { command("mute"); player.silenced = true; player.asked = 0; soundButton(); }
      command("playVideo");
    } else player.tries = 0;
    cover();
  }
  setInterval(() => { if (player && !document.hidden) keepStreaming(false); }, 4000);
  // "Unmute Audio" under the video shows ONLY while a video plays with no sound (owner
  // 2026-11-18: no mute/unmute toggle): muted by us (phones, or after the browser refused
  // to start it with sound) or reported muted by the player. Once the sound is on it goes.
  // A device's own volume or silent switch cannot be seen.
  const soundOff = () => !!player && !held(player.p) && !(player.asked && Date.now() - player.asked < 2500) &&
    (player.silenced || (player.muted && (player.state === 1 || player.state === 3)));
  function soundButton() {
    const off = soundOff();
    $("zSound").hidden = !off;
    $("zSoundRow").hidden = !off && $("zHint").hidden;
    if (!off && !$("zHint").hidden && player && !player.asked && !player.muted && player.state === 1) hint(false);
  }
  let hintTimer = 0;
  function hint(show) {
    clearTimeout(hintTimer);
    $("zVideo").classList.toggle("open", show); $("zHint").hidden = !show;
    if (show) hintTimer = setTimeout(() => hint(false), 15000);
    cover(); soundButton();
  }
  function soundOn() {
    if (!player) return;
    player.silenced = false; player.asked = Date.now();
    command("unMute"); command("setVolume", [100]); command("playVideo");
    soundButton();
    // A browser that will not let the page turn the sound on (iPhone Safari can refuse a
    // tap outside the video) gets the video itself for a moment: a tap on it starts the sound.
    setTimeout(() => {
      if (!player) return;
      player.asked = 0; soundButton();
      if (!held(player.p) && (player.muted || player.state !== 1)) hint(true);
    }, 2500);
  }
  $("zSound").addEventListener("click", soundOn);
  soundButton();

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
  }

  // The Halqah's schedule on the video's place while nothing plays (owner 2026-11-18): its Zikr
  // times as the admin set them in the app, and the next one in the visitor's own time.
  function localTime(iso) {
    try { return new Date(iso).toLocaleString([], { weekday: "long", hour: "numeric", minute: "2-digit" }); } catch { return ""; }
  }
  function scheduleCard() {
    const h = halqah(), lines = Array.isArray(h.schedule) ? h.schedule : [];
    const box = $("zLines"); box.textContent = "";
    for (const line of lines.length ? lines : ["Starting soon"]) { const b = document.createElement("b"); b.textContent = line; box.append(b); }
    const next = h.next;
    $("zLocal").textContent = next && next.startsAt ? (Date.parse(next.startsAt) <= Date.now() ? "Due now · " : "Next: ") + localTime(next.startsAt) + " your time" : "";
  }
  setInterval(scheduleCard, 30000);

  // Live is the platform's word alone: green while live, red while not (owner 2026-11-18).
  function badge(live) {
    const chip = $("zChip");
    chip.className = "zchip " + (live ? "on" : "off");
    chip.textContent = live ? (live.isTest ? "Test Zikr live" : "Zikr live") : "Zikr not live";
  }
  function render() {
    const h = halqah(), live = h.live;
    badge(live);
    scheduleCard();
    playVideo(live && screen === "joined" ? h.playing : null);
    // The Zikr ended: out of the session, and (still on this screen) back into the waiting list.
    if (!live && registered && registered !== "waiting") leaveQuietly();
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
      if (now && !now.live && before.live && ++misses < 3) { now.live = before.live; now.playing = before.playing; }
      else if (now && now.live) misses = 0;
      data = { ...next, halqahID };
      render();
    } catch {}
  }
  $("leaveBtn").addEventListener("click", () => { leaveQuietly(); askName(true); });
  setInterval(() => { if (!document.hidden) refresh(); }, 5000);
  document.addEventListener("visibilitychange", () => { if (!document.hidden) { refresh(); stayAwake(); } });
  // Every visit opens on the name screen (filled in when this device remembers it).
  if (location.hash) history.replaceState(null, "", location.pathname);
  askName(false);
})();
`;
