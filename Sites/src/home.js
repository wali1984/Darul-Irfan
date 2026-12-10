// The home page of a site: Our Sheikh's live Zikr and stage, and joining it.
// Owner 2026-12-07: Our Sheikh's Zikr alone on oursheikh. and uk.; no Halqah is
// listed there (the cards below are drawn only for a site whose list holds a
// Halqah: namerica.'s preview). Live only
// (owner 2026-11-04): no recording and no past video is ever played here; the
// sound comes only from the Silsila's live feed. Everything from the API is set
// with textContent or attributes, never as HTML.
import { FACES_CSS } from "./faces.js";
import { animatedLogo, esc, QURAN_FONT, shell, SKY_SCRIPT, STYLE as STAGE_BASE } from "./layout.js";
import SHAJRA from "./content/shajra.json";

import { SHAJRA_PER_LINE, STAGES, STAGE_SCRIPT, STAGE_STYLE, stageScreen } from "./stage.js";

const STYLE = `${QURAN_FONT}
.now .arabic{font-family:IndoPakQuran,Amiri,serif}
.hero{display:grid;grid-template-columns:1fr 1.05fr;gap:clamp(24px,5vw,64px);align-items:center;min-height:min(calc(100svh - 74px),860px);padding-top:30px}
.hero>*{min-width:0}
@media (max-width:900px){.hero{grid-template-columns:1fr;text-align:center}.hero .lead{margin-inline:auto}.cta{justify-content:center}}
.hero h1{font-size:clamp(40px,5.8vw,78px);line-height:1.04;margin:18px 0 20px}
.cta{display:flex;gap:14px;flex-wrap:wrap;margin-top:30px}
.stage-grid{display:grid;grid-template-columns:1.25fr .75fr;gap:24px;margin-top:34px;align-items:start}
.stage-grid>*{min-width:0}
@media (max-width:960px){.stage-grid{grid-template-columns:1fr}}

/* The live page: once Our Sheikh is live, the stage (Hazrat ji's picture beside it) takes the
   whole width and the Join button lies beneath it; the joined screen scrolls on a small phone. */
.stage-grid:has(.stage.on){grid-template-columns:1fr}
.stage-grid:has(.stage.on) .side{grid-template-columns:auto auto minmax(0,1fr);align-items:center}
@media (max-width:640px){.stage-grid:has(.stage.on) .side{grid-template-columns:1fr;justify-items:center;text-align:center}}
#player{overflow-x:hidden;overflow-y:auto}#player .stage.on{flex:1 0 auto;overflow:visible}

.side{padding:24px;display:grid;gap:16px}
.join-note{font-size:14px;color:var(--muted)}
.track{list-style:none;margin:0;padding:0;display:grid;gap:4px;width:100%}
.track li{display:grid;grid-template-columns:18px 1fr auto;align-items:center;gap:12px;padding:5px 10px;border-radius:10px;color:var(--muted);font-size:14px}
.track .ur{font-size:13px;line-height:1.6}.track .dot{width:10px;height:10px;border-radius:50%;border:1px solid var(--line)}
.side.on .track{display:none}
.room{display:none;align-items:center;gap:14px;padding:16px;border-radius:14px;border:1px solid rgba(52,211,153,.35);background:rgba(16,185,129,.08)}
.room.show{display:flex}
.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(270px,1fr));gap:20px;margin-top:36px}
.halqah{position:relative;padding:24px;border-radius:var(--radius);border:1px solid var(--line);background:linear-gradient(160deg,rgba(16,64,48,.55),rgba(4,21,15,.7));
  overflow:hidden;transition:transform .35s cubic-bezier(.2,.8,.2,1),border-color .35s;display:flex;flex-direction:column;gap:10px}
.halqah:hover{border-color:rgba(243,220,157,.55);transform:translateY(-4px)}
.halqah.is-live{border-color:rgba(243,220,157,.6);box-shadow:0 0 40px -10px rgba(243,220,157,.5)}
.halqah h3{font-size:27px}.halqah p{color:var(--muted);margin:0;font-size:14px}
.halqah [data-now]{min-height:24px;color:var(--gold2);font-weight:600;font-size:15px}
.halqah .btn{margin-top:auto;align-self:flex-start;padding:11px 20px;font-size:14px}
dialog{border:1px solid var(--line);border-radius:22px;background:#06221a;color:var(--ink);padding:28px;width:min(440px,92vw);box-shadow:0 30px 90px rgba(0,0,0,.6)}
dialog::backdrop{background:rgba(2,10,7,.7);backdrop-filter:blur(4px)}
dialog h3{font-size:28px;margin-bottom:6px}
.field{display:grid;gap:6px;margin-top:14px;font-size:14px;color:var(--muted)}
.field input,.field select{font:16px var(--sans);padding:12px 14px;border-radius:12px;border:1px solid var(--line);background:#031510;color:var(--ink)}
.row2{display:flex;gap:12px;justify-content:flex-end;margin-top:22px}
.err{color:#fca5a5;font-size:14px;min-height:20px;margin-top:10px}
#player{position:fixed;inset:0;z-index:50;display:none;flex-direction:column;background:radial-gradient(120% 80% at 50% 0%,#0a3b2c,#03120d 70%)}
#player.open{display:flex}
#player header{display:flex;align-items:center;gap:14px;padding:14px clamp(14px,3vw,30px);border-bottom:1px solid var(--line)}
#player header b{font:600 22px var(--serif)}
#player .stage{flex:1;border-radius:0;border:0;background:transparent;min-height:0}
#p-sound{font-size:14px;color:var(--muted);text-align:center;padding:10px 16px 18px}
`;

// Our Sheikh's /broadcast picture, in its 1920x1080 dots: the top line, the band the two cards stand in
// (the Shajra's card is the tallest: its window of rolling lines is as tall as the band allows), and
// where the leader's line begins under them.
const MAST = { top: 24, height: 88, logo: 84 };
// The band and the leader's line stand 30 dots higher than on 8 December, for the "live from" box at
// the foot of the picture (owner, 10 December: "a small box at the bottom middle").
const BAND = { top: 130, bottom: 876, roll: 370 };
const LEADER_TOP = 888;
const SOURCE_BOTTOM = 14;
/** Where the stream's Zikr comes from, in the box at the foot of Our Sheikh's picture (owner,
 *  10 December: "Live Zikr feed from Paltalk room Our Sheikh (or something similar but better)";
 *  run from the app: "LIVE FROM THE DARUL IRFAN · OUR SHEIKH", the owner's own words). */
export const SOURCES = {
  paltalk: ["Live from the Paltalk room", "Our Sheikh"],
  app: ["Live from the Darul Irfan", "Our Sheikh"],
};

const COUNTRIES = "US,CA,GB,PK,IN,AE,SA,QA,KW,BH,OM,AU,NZ,DE,FR,NL,BE,NO,SE,DK,IE,IT,ES,TR,MY,SG,ZA,KE,NG,EG,BD,AF,IR,IQ,JO,MA,DZ,TN,LY,SD,ID,JP,CN,HK,BR,MX,AR,CH,AT,PL,PT,GR,FI,RU,UA";

export function portrait(picture) {
  const sparks = [[6, 12], [92, 18], [4, 78], [95, 72], [50, -3], [30, 101], [74, 99]]
    .map(([x, y], i) => `<i class="spark" style="left:${x}%;top:${y}%;animation-delay:${i * 0.45}s"></i>`).join("");
  return picture
    ? `<div class="portrait"><div class="glow"></div><div class="frame"><img id="photo" src="${esc(picture)}" alt="Hazrat Ameer Abdul Qadeer Awan (MZA)"><div class="sweep"></div></div><div class="edge"></div>${sparks}</div>`
    : animatedLogo();
}

/** /broadcast: the stage alone, 1920x1080, for the relay to capture as the
 *  picture of the YouTube and Facebook streams (sound comes from the live feed).
 *  Our Sheikh's stage carries Hazrat ji's picture beside the stage, as in the app
 *  (owner 2026-11-05).
 *
 *  Our Sheikh's picture as the owner approved it on 8 December 2026: the
 *  Silsila's name with its logo across the top, the two cards in a band beneath
 *  it, and under both cards, in the centre, who leads the Zikr (a small heading
 *  over the name). The stage's card itself is as it was. Another Halqah's
 *  picture is unchanged. */
const BROADCAST_STYLE = `${STAGE_BASE}${STAGE_STYLE}
html,body{margin:0;width:1920px;height:1080px;overflow:hidden;background:#04150f}
.stage{position:fixed;inset:0;min-height:0;padding:80px}
.stage .mark .emblem{--s:520px}
.stage.on .mark{transform:scale(.3);top:40px;left:40px}
.now .title{font-size:150px}.now .urdu{font-size:84px}.now .arabic{font-size:72px}
.now .card{width:1400px;padding:70px 40px}
.brandline{position:fixed;bottom:36px;left:0;right:0;text-align:center;color:#d9b56a;font:600 22px Inter,sans-serif;letter-spacing:.32em;text-transform:uppercase}
.stage .photo{position:fixed;left:96px;top:50%;translate:0 -50%;width:840px;border-radius:30px;box-shadow:0 0 90px -10px rgba(243,220,157,.45)}
.stage.duo{grid-template-columns:minmax(0,1fr);padding:80px 80px 80px 1000px}
.stage.duo .mark{opacity:1;visibility:visible}
.stage.duo .now .card{width:820px;padding:60px 36px}
.stage.duo .now .title{font-size:112px}.stage.duo .now .urdu{font-size:68px}.stage.duo .now .arabic{font-size:54px}
.stage .now .card.kind-recite .urdu{font-size:44px}.stage .now .card.kind-recite .arabic{font-size:84px}
.stage.duo .now .card.kind-recite .urdu{font-size:38px}.stage.duo .now .card.kind-recite .arabic{font-size:64px}
.now .medal{width:150px;height:150px}.now .medal b{font-size:60px}
.now .roll{max-height:470px}.now .line{font-size:34px}
.now .card.kind-shajra .title{font-size:84px}.now .card.kind-shajra .urdu{font-size:52px}
/* Our Sheikh's picture: the top line, the band the two cards stand in and the leader's line under it. */
.mast{display:none;position:fixed;z-index:3;left:0;right:0;top:${MAST.top}px;height:${MAST.height}px;align-items:center;justify-content:center;gap:30px}
.sheikh .stage.on~.mast{display:flex}
.mast .emblem{margin:0}
.mast .words{display:flex;align-items:center;gap:26px}
.mast b{display:block;font:600 46px/1 var(--serif);letter-spacing:.1em;text-transform:uppercase;white-space:nowrap;
  background:linear-gradient(100deg,var(--gold2),#fff6dc 30%,var(--gold) 55%,var(--gold2) 80%);-webkit-background-clip:text;background-clip:text;color:transparent;
  filter:drop-shadow(0 0 22px rgba(243,220,157,.3))}
.mast small{color:var(--gold);font:600 22px/1 var(--sans);letter-spacing:.44em;text-transform:uppercase;white-space:nowrap}
.mast .bar{flex:none;width:1px;height:32px;background:rgba(217,181,106,.75)}
.mast .rule{flex:0 1 200px;min-width:40px;height:1px;background:linear-gradient(90deg,rgba(217,181,106,0),rgba(217,181,106,.7))}
.mast .rule.r{transform:scaleX(-1)}
.sheikh .stage.on{padding-top:${BAND.top}px;padding-bottom:${1080 - BAND.bottom}px}
.sheikh .stage.on .mark{display:none}
.sheikh .stage.on~.brandline{display:none}
.sheikh .stage .photo{top:${(BAND.top + BAND.bottom) / 2}px}
.sheikh .now .roll{max-height:${BAND.roll}px}
.stage .leader{position:fixed;left:0;right:0;top:${LEADER_TOP}px;width:auto;padding:0 96px}
.leader .rank{font-size:24px;line-height:1;letter-spacing:.4em;gap:24px;white-space:nowrap}
.leader .rank::before,.leader .rank::after{width:120px}
.leader .name{font-size:68px;line-height:1.12;margin-top:14px;filter:drop-shadow(0 0 22px rgba(243,220,157,.3))}
.source{position:fixed;z-index:4;left:50%;bottom:${SOURCE_BOTTOM}px;translate:-50% 0;display:flex;align-items:center;gap:16px;
  padding:9px 26px 9px 22px;border:1px solid rgba(217,181,106,.55);border-radius:999px;background:rgba(4,21,15,.78);
  color:var(--gold);font:600 19px/1 var(--sans);letter-spacing:.3em;text-transform:uppercase;white-space:nowrap}
.source i{flex:none;width:11px;height:11px;border-radius:50%;background:#e24a3b;box-shadow:0 0 10px rgba(226,74,59,.9)}
.source b{font-weight:600;color:#f3dc9d}
.source[hidden]{display:none}
`;

// The tall picture (owner 2026-12-10, of the apps on a phone: "half of the screen empty. We can put 1 card on
// top and 2nd down"): 1080x1920, for a frame taller than wide (?fit=1 picks it, or ?tall=1). Top to bottom:
// the Silsila's name, Hazrat ji's picture, the stage's card, the leader's line and the "live from" box.
// The 1920x1080 picture (YouTube's, the relay's) is untouched: this is added only to the tall page.
const TALL = { mast: 48, photo: 300, card: 870, cardEnd: 1600, leader: 1636, source: 48, roll: 370 };
const TALL_STYLE = `
html,body{width:1080px;height:1920px}
.tall .stage{padding:80px 60px;align-content:center}
.tall .stage.duo,.tall.sheikh .stage.on{grid-template-columns:minmax(0,1fr);padding:${TALL.card}px 60px ${1920 - TALL.cardEnd}px}
.tall .now .card,.tall .stage.duo .now .card{width:960px;padding:52px 36px}
.tall .now .title{font-size:120px}
.tall.sheikh .stage .photo{left:60px;top:${TALL.photo}px;translate:none;width:960px}
.tall.sheikh .now .roll{max-height:${TALL.roll}px}
.tall .mast{top:${TALL.mast}px;height:auto;flex-direction:column;gap:18px}
.tall .mast .emblem{--s:96px!important}
.tall .mast .words{flex-direction:column;gap:18px}
.tall .mast .bar,.tall .mast .rule{display:none}
.tall .mast small{display:flex;align-items:center;gap:24px;padding-left:.44em}
.tall .mast small::before,.tall .mast small::after{content:"";width:110px;height:1px;background:linear-gradient(90deg,rgba(217,181,106,0),rgba(217,181,106,.8))}
.tall .mast small::after{transform:scaleX(-1)}
.tall .stage .leader{top:${TALL.leader}px;padding:0 60px}
.tall .leader .rank::before,.tall .leader .rank::after{width:80px}
.tall .source{bottom:${TALL.source}px}
.tall .brandline{bottom:64px;padding:0 60px;line-height:1.7}
`;

/** The "live from" box itself (SOURCES), or "" for a source with no box. */
function sourceBox(source) {
  const words = SOURCES[source];
  if (!words) return "";
  return `<div class="source"><i></i><span>${esc(words[0])}</span>${words[1] ? `<span>·</span><b>${esc(words[1])}</b>` : ""}</div>`;
}
// The stage picture's faces from the site itself (src/faces.js): the apps show this page, with nothing from a third party.
const FACES = `<style>${FACES_CSS}</style>`;
// The stage picture's sky holds no more dots than a 1920x1080 picture: the apps draw the page at
// 1920x1080 in a frame, and a phone's 3x screen made the canvas 5760x3240 (above what WebKit allows).
// Never fewer than one dot a pixel: at 1x (the relay's 1920x1080 capture, a desktop) it is drawn exactly as before.
const SKY_DOTS = "const r = devicePixelRatio || 1;";
if (SKY_SCRIPT.split(SKY_DOTS).length !== 2) throw new Error("the sky's dots are not where they were");
const STAGE_SKY = SKY_SCRIPT.replace(SKY_DOTS, "const r = Math.min(devicePixelRatio || 1, Math.max(1, Math.sqrt(2073600 / Math.max(1, innerWidth * innerHeight))));");

export function broadcastPage(site, initial, halqahID, preview = null, leader = null, source = null, tall = false) {
  const sheikh = halqahID === "our-sheikh";
  // "\\u003c" as on the home page: a title can never close the script tag it travels in.
  const state = JSON.stringify({ ...initial, halqahID }).replace(/</g, "\\u003c");
  // Whose name stands under the cards: nobody's (the relay lays the heading on the picture itself, so
  // every picture it drew ahead of the Zikr carries it), a named leader (?leader=<key>, to look at
  // one), or the session's own as the platform tells it (?leader=live).
  const who = JSON.stringify(leader === "live" ? undefined : leader ?? null)?.replace(/</g, "\\u003c") ?? "undefined";
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="${tall ? "width=1080,height=1920" : "width=1920,height=1080"}">
<title>Stage · ${esc(site.region)}</title><meta name="robots" content="noindex">
${sheikh && (initial.picture || initial.pictureFallback) ? `<link rel="preload" as="image" href="${esc(initial.picture || initial.pictureFallback)}" fetchpriority="high">` : ""}
${FACES}
<style>${BROADCAST_STYLE}${tall ? TALL_STYLE : ""}</style></head><body${sheikh || tall ? ` class="${sheikh ? "sheikh" : ""}${sheikh && tall ? " " : ""}${tall ? "tall" : ""}"` : ""}>
<div class="aurora"></div><canvas id="sky"></canvas>
${stageScreen("b-stage", "", { rail: false })}
${sheikh ? `<header class="mast"><i class="rule"></i>${animatedLogo(`${MAST.logo}px`)}<div class="words"><b>Silsila Naqshbandia Owaisiah</b><span class="bar"></span><small>${esc(site.region)}</small></div><i class="rule r"></i></header>` : ""}
<div class="brandline">${sheikh ? "Silsila " : ""}Naqshbandia Owaisiah · ${esc(site.region)}</div>${sheikh && source === "live" ? `\n<div class="source" id="b-source" hidden></div>` : sheikh && sourceBox(source) ? `\n${sourceBox(source)}` : ""}
<script type="application/json" id="initial">${state}</script>
<script>${STAGE_SKY}${STAGE_SCRIPT}
(() => {
  const $ = id => document.getElementById(id);
  let data = JSON.parse($("initial").textContent), shown = null;
  const leader = ${who};
  const preview = ${JSON.stringify(preview)};
  // ?source=live: the "live from" box follows where the sound comes from (data.json's source).
  const sources = ${sheikh && source === "live" ? JSON.stringify(SOURCES).replace(/</g, "\\u003c") : "null"};
  function showSource(name) {
    const box = $("b-source"), words = sources && sources[name];
    if (!box || box.dataset.name === (words ? name : "")) return;
    box.dataset.name = words ? name : "";
    box.hidden = !words;
    box.replaceChildren();
    if (!words) return;
    const said = document.createElement("span");
    said.textContent = words[0];
    box.append(document.createElement("i"), said);
    if (words[1]) {
      const dot = document.createElement("span"), where = document.createElement("b");
      dot.textContent = "·";
      where.textContent = words[1];
      box.append(dot, where);
    }
  }
  function show() {
    showSource(data.source);
    const h = data.halqahs.find(x => x.id === data.halqahID) || data.halqahs[0];
    // Hazrat ji's picture beside Our Sheikh's stage only.
    const before = shown;
    shown = showStage($("b-stage"), h && h.stage, h && h.live, { last: shown, waiting: "", minTitle: 48, leader,
      picture: ${sheikh} ? data.picture || data.pictureFallback : null, fallback: data.pictureFallback });
    if (shown !== before && !preview) requestAnimationFrame(() => requestAnimationFrame(() => followShajra(h && h.stage)));
  }
  // The Shajra as the room has it (72's review, 10 December): someone who joins late sees the line the
  // room is on, from the stage's own start (its "at"), not the first line; with Reduce Motion its lines
  // step one at a time (they used to stay on the first lines for good).
  const still = matchMedia("(prefers-reduced-motion: reduce)").matches, PER_LINE = ${SHAJRA_PER_LINE};
  let stepper = null;
  function followShajra(s) {
    clearInterval(stepper); stepper = null;
    const roll = document.querySelector("#b-stage .roll"), lines = roll && roll.querySelector(".lines");
    if (!lines || roll.hidden || !lines.children.length) return;
    const began = Date.parse(s && s.at), from = Number.isFinite(began) && began <= Date.now() ? began : Date.now();
    if (!still) { lines.style.animationDelay = (1 - (Date.now() - from) / 1000) + "s"; return; }
    const dist = Math.max(0, lines.scrollHeight - roll.clientHeight);
    const step = () => {
      const line = Math.min(lines.children.length - 1, Math.max(0, Math.floor(((Date.now() - from) / 1000 - 1) / PER_LINE)));
      const y = Math.min(dist, lines.children[line].offsetTop - lines.children[0].offsetTop);
      lines.style.transform = "translateY(" + -y + "px)";
      if (y >= dist) { clearInterval(stepper); stepper = null; }
    };
    step();
    stepper = setInterval(step, 500);
  }
  show();
  if (preview) {
    // A stage drawn ahead of time for the relay (?stage=): still, never
    // followed; the Shajra's lines held where ?roll= (0 to 1) puts them.
    setTimeout(() => {
      const roll = document.querySelector(".roll"), lines = roll && roll.querySelector(".lines");
      if (!lines || roll.hidden) return;
      lines.classList.remove("run");
      lines.style.transform = "translateY(" + (-Math.max(0, lines.scrollHeight - roll.clientHeight) * preview.roll) + "px)";
    }, 100);
  } else {
    // A heartbeat for whoever holds this page in a frame (the apps, 72's review): after each good look
    // at the stage, so a frame that stops beating can be loaded again. Nothing in it but the time.
    function beat() { if (parent !== window) parent.postMessage({ type: "darul-irfan-stage", ok: true, at: Date.now() }, "*"); }
    setInterval(async () => { try { const r = await fetch(sources ? "/data.json?source=1" : "/data.json", { cache: "no-store" }); const next = r.ok ? await r.json() : null; if (next && next.ok !== false) { data = { ...next, halqahID: data.halqahID }; show(); beat(); } } catch {} }, 3000);
    beat();
  }
})();
</script></body></html>`;
}

/** /broadcast?fit=1: the live stage page (`inner`, its own address) in a frame at its own size,
 *  scaled to fit whatever holds it and centred on the stage's dark green - for the apps, which show
 *  the stage YouTube shows (owner 2026-12-10). Inside the frame the page is drawn exactly as the
 *  relay captures it; its viewport meta alone would not do, as phones stop shrinking at a quarter.
 *  A box taller than wide holds the tall picture (1080x1920, `inner` + &tall=1: the two cards one
 *  above the other, owner 2026-12-10); any other box the 1920x1080 one. A box that turns swaps them. */
export function fitPage(site, inner) {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Stage · ${esc(site.region)}</title><meta name="robots" content="noindex">
<style>html,body{margin:0;width:100%;height:100%;overflow:hidden;background:#04150f}
#fit{position:fixed;left:0;top:0;right:0;bottom:0;overflow:hidden}
iframe{position:absolute;left:0;top:0;width:1920px;height:1080px;border:0;transform-origin:0 0}</style></head>
<body><div id="fit"><iframe id="stage" data-wide="${esc(inner)}" data-tall="${esc(`${inner}&tall=1`)}" title="The Zikr's stage" scrolling="no"></iframe></div>
<script>(() => {
  // The page held in a box that clips it (#fit, fixed to the view): a phone's web view the size of
  // a 16:9 box never widens its page to the frame's own 1920 dots and zooms in on a corner.
  const box = document.getElementById("fit"), frame = document.getElementById("stage");
  let shape = "";
  function fit() {
    const w = box.clientWidth, h = box.clientHeight, tall = h > w;
    const W = tall ? 1080 : 1920, H = tall ? 1920 : 1080, s = Math.min(w / W, h / H);
    if (shape !== (tall ? "tall" : "wide")) {
      shape = tall ? "tall" : "wide";
      frame.style.width = W + "px"; frame.style.height = H + "px";
      frame.src = frame.dataset[shape];
    }
    frame.style.transform = "translate(" + (w - W * s) / 2 + "px," + (h - H * s) / 2 + "px) scale(" + s + ")";
  }
  fit();
  addEventListener("resize", fit);
  // The page's heartbeat (darul-irfan-stage), passed on to whatever holds this one in a frame in turn.
  addEventListener("message", e => {
    if (e.source === frame.contentWindow && e.data && e.data.type === "darul-irfan-stage" && parent !== window) parent.postMessage(e.data, "*");
  });
})();
</script></body></html>`;
}

/** /broadcast?strip=<leader>&on=black|white: the leader's heading alone, where
 *  the picture carries it, on plain black or plain white and with nothing else.
 *  From the two the relay's strips are made (Tools/LiveRelay/tools/leader_strips.py):
 *  what differs between them is how much of each dot the heading covers, so the
 *  heading can be laid on any picture exactly as the page itself would draw it. */
/** /broadcast?strip=source-<source>&on=black|white: the "live from" box alone, where the picture
 *  carries it, for the relay's source strips (as leaderStripPage for the leader's heading). */
export function sourceStripPage(source, on) {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=1920,height=1080">
<title>Source</title><meta name="robots" content="noindex">
${FACES}
<style>${BROADCAST_STYLE}html,body{background:${on === "white" ? "#fff" : "#000"}}</style></head><body class="sheikh">
${sourceBox(source)}
</body></html>`;
}

export function leaderStripPage(leader, on) {
  const who = JSON.stringify(leader).replace(/</g, "\\u003c");
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=1920,height=1080">
<title>Leader</title><meta name="robots" content="noindex">
${FACES}
<style>${BROADCAST_STYLE}html,body{background:${on === "white" ? "#fff" : "#000"}}</style></head><body class="sheikh">
<div class="stage on" id="b-stage"><div class="leader" hidden><span class="rank"></span><b class="name"><span class="who"></span><small></small></b></div></div>
<script>${STAGE_SCRIPT}
showLeader(document.getElementById("b-stage"), ${who});
</script></body></html>`;
}

export function homePage(site, others, initial, feed) {
  const state = JSON.stringify({ ...initial, feed }).replace(/</g, "\\u003c");
  // A site lists Our Sheikh's Daily Zikr only when its Halqahs include Our Sheikh.
  const hasSheikh = site.halqahs.some(h => h.id === "our-sheikh");
  const sheikhSite = hasSheikh && site.halqahs.length === 1;
  const cards = initial.halqahs.filter(h => !sheikhSite || h.id !== "our-sheikh").map((h, i) => `
    <article class="halqah reveal" style="--d:${i * 60}ms" data-id="${esc(h.id)}">
      <div><span class="chip off" data-chip>Not live</span></div>
      <h3 data-name>${esc(h.name)}</h3>
      <p>${esc(h.description ?? "")}</p>
      <div data-now></div>
      <button class="btn btn-gold" data-join="${esc(h.id)}" disabled>Join Live Zikr</button>
    </article>`).join("");
  const track = STAGES.map(([id, en, ur]) => `<li data-stage="${id}"><span class="dot"></span><span class="en">${esc(en)}</span><span class="ur" lang="ur">${esc(ur)}</span></li>`).join("");
  const body = `
  <div class="wrap hero">
    <div>
      <div class="eyebrow reveal">${esc(site.region)}</div>
      <h1 class="reveal shine" style="--d:80ms">${esc(site.tagline)}</h1>
      <p class="lead reveal" style="--d:160ms">${esc(site.intro)}</p>
      <div class="cta reveal" style="--d:240ms">
        ${hasSheikh ? `<a class="btn btn-gold" href="#live">Our Sheikh's live Zikr</a>` : `<a class="btn btn-gold" href="#halqahs">Live Zikr</a>`}
        ${sheikhSite || !hasSheikh ? `<a class="btn btn-ghost" href="/method-of-zikr">Method of Zikr</a>` : `<a class="btn btn-ghost" href="#halqahs">Halqahs</a>`}
      </div>
    </div>
    <div class="reveal" style="--d:200ms">${portrait(initial.picture)}</div>
  </div>

  ${hasSheikh ? `<section id="live"><div class="wrap">
    <div class="eyebrow reveal">Our Sheikh · Live Zikr</div>
    <h2 class="reveal">Join Daily Zikr</h2>
    <p class="lead reveal">When Our Sheikh's Zikr is live, its stage shows here as it happens: the opening Tasbihat, each Latifa, each Muraqaba, the Shajra and the Dua.</p>
    <div class="stage-grid">
      <div class="panel reveal">${stageScreen("sheikh-stage", "The stage appears here when Our Sheikh's Zikr is live.")}</div>
      <div class="panel side reveal" id="sheikh-side" style="--d:120ms">
        <div><span class="chip off" id="sheikh-chip">Not live</span></div>
        <button class="btn btn-gold" id="sheikh-join" data-join="our-sheikh" disabled>Join Live Zikr</button>
        <div class="join-note" id="sheikh-note">The button opens when Our Sheikh's Zikr is live.</div>
        <ol class="track">${track}</ol>
      </div>
    </div>
  </div></section>` : ""}

  ${cards ? `<section id="halqahs"><div class="wrap">
    <div class="eyebrow reveal">Halqahs</div>
    <h2 class="reveal">Halqahs in ${esc(site.region)}</h2>
    <p class="lead reveal">Each Halqah's Zikr shows here whenever it is live. Anyone may join.</p>
    <div class="grid">${cards}</div>
  </div></section>` : ""}

  <dialog id="join-form">
    <form method="dialog" id="join-fields">
      <h3 id="join-title">Join the Zikr</h3>
      <div class="quiet">Your name and place are shown to the Zikr's admins only.</div>
      <label class="field">Your name<input name="name" maxlength="80" required autocomplete="name"></label>
      <label class="field">City<input name="city" maxlength="100" required autocomplete="address-level2"></label>
      <label class="field">Country<select name="country" required></select></label>
      <div class="err" id="join-error"></div>
      <div class="row2"><button class="btn btn-ghost" value="cancel" formnovalidate>Cancel</button><button class="btn btn-gold" id="join-go" value="join">Join</button></div>
    </form>
  </dialog>

  <div id="player" role="dialog" aria-modal="true" aria-label="Live Zikr">
    <header><b id="p-name"></b><span class="chip live" id="p-chip">Live</span>
      <button class="btn btn-ghost" id="p-leave" style="margin-left:auto;padding:10px 18px">Leave</button></header>
    ${stageScreen("p-stage", "Zikr will start soon")}
    <div id="p-sound"></div><audio id="p-audio" autoplay playsinline></audio>
  </div>`;
  return shell({
    site, others, title: site.title, description: `${site.tagline}. ${site.intro}`, active: "live", extraStyle: STAGE_STYLE + STYLE, body,
    script: `<script type="application/json" id="initial">${state}</script><script>${STAGE_SCRIPT}${CLIENT.replace("__COUNTRIES__", COUNTRIES)}</script>`,
  });
}

const CLIENT = `
(() => {
  const $ = id => document.getElementById(id);
  const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const el = (tag, cls, text) => { const n = document.createElement(tag); if (cls) n.className = cls; if (text != null) n.textContent = text; return n; };
  const store = { get(k) { try { return localStorage.getItem(k); } catch { return null; } }, set(k, v) { try { localStorage.setItem(k, v); } catch {} } };
  let data = JSON.parse($("initial").textContent), joined = null, poll = null, presence = null, shown = {};

  // A stage screen, as the YouTube picture shows it (stage.js showStage): live,
  // the stage being done, the order of the Zikr beneath it and, for Our Sheikh,
  // Hazrat ji's picture beside it.
  function stage(box, s, live) {
    const sheikh = box.id === "sheikh-stage" || (box.id === "p-stage" && !!joined && joined.id === "our-sheikh");
    shown[box.id] = showStage(box, s, live, { last: shown[box.id],
      picture: sheikh ? data.picture || data.pictureFallback : null, fallback: data.pictureFallback });
  }
  function chip(node, live) {
    node.className = "chip " + (live ? (live.isTest ? "test" : "live") : "off");
    node.textContent = live ? (live.isTest ? "Test Zikr" : "Live now") : "Not live";
  }
  // Our Sheikh's live sound: the Silsila's SFU feed, listen only (Tools/LiveRelay client).
  const feed = data.feed;
  let feedState = null, onAir = false, pc = null, wantSound = false, pulled = null;
  // Each pull belongs to a generation: leaving, the end of the Zikr or a change of
  // source moves on, and a pull still in flight is cancelled (or discarded if it
  // had already finished), so stale sound is never attached.
  let generation = 0, inflight = null;
  // No call to the feed may hang: 15 s each, 20 s for the first audio to arrive.
  const CALL_MS = 15000, TRACK_MS = 20000;
  async function call(method, path, body, headers, signal) {
    const control = new AbortController();
    const timer = setTimeout(() => control.abort(), CALL_MS);
    const onAbort = () => control.abort();
    if (signal) signal.addEventListener("abort", onAbort, { once: true });
    try {
      const r = await fetch(feed.base + path, { method, headers: { "content-type": "application/json", "x-live-key": feed.key, ...(headers || {}) },
        body: body === undefined ? undefined : JSON.stringify(body), signal: control.signal });
      const d = await r.json().catch(() => ({}));
      if (!r.ok || d.errorCode) throw new Error(d.error || d.errorDescription || ("HTTP " + r.status));
      return d;
    } finally { clearTimeout(timer); if (signal) signal.removeEventListener("abort", onAbort); }
  }
  function watchFeed() {
    if (!feed || !feed.base) return;
    let socket;
    const open = () => {
      socket = new WebSocket(feed.base.replace(/^http/, "ws") + "/api/ws?key=" + encodeURIComponent(feed.key));
      socket.onmessage = e => {
        try { const m = JSON.parse(e.data); if (m.type === "state") { feedState = m.state; onFeed(); } } catch {}
      };
      socket.onclose = () => setTimeout(open, 2000);
    };
    open();
    setInterval(() => { try { socket.readyState === 1 && socket.send("ping"); } catch {} }, 25000);
  }
  function onFeed() {
    const a = feedState && feedState.active;
    onAir = !!(feedState && feedState.session && feedState.session.state === "live" && a && a.source);
    render();
    if (wantSound) follow();
  }
  function drop() {
    generation += 1;
    if (inflight) { inflight.abort(); inflight = null; }
    try { pc && pc.close(); } catch {} pc = null;
  }
  function sound(text) { $("p-sound").textContent = text; }
  // Pull the track on air; pull again when it changes (app <-> Paltalk, a new device) or fails.
  async function follow() {
    if (!wantSound) return;
    const a = onAir ? feedState.active : null;
    const id = a ? a.sessionId + "/" + a.trackName : null;
    if (inflight && inflight.id === id) return;
    if (id === pulled && pc) return;
    drop(); pulled = null;
    if (!a) { sound("Waiting for the live sound…"); return; }
    const mine = ++generation;
    const control = new AbortController(), signal = control.signal;
    const me = { id, abort: () => control.abort() };
    inflight = me;
    const peer = new RTCPeerConnection({ iceServers: [{ urls: "stun:stun.cloudflare.com:3478" }], bundlePolicy: "max-bundle" });
    let trackTimer = null;
    const stream = new Promise((ok, fail) => {
      trackTimer = setTimeout(() => fail(new Error("no audio arrived in " + TRACK_MS / 1000 + " s")), TRACK_MS);
      signal.addEventListener("abort", () => fail(new Error("stopped")), { once: true });
      peer.ontrack = e => { clearTimeout(trackTimer); ok(e.streams[0] || new MediaStream([e.track])); };
    });
    stream.catch(() => {});
    try {
      const session = await call("POST", "/api/sfu/sessions/new", undefined, undefined, signal);
      // The Worker's token names this session and our role; every later call on the session carries it.
      const headers = session.sessionToken ? { "x-live-session": session.sessionToken } : {};
      const result = await call("POST", "/api/sfu/sessions/" + session.sessionId + "/tracks/new",
        { tracks: [{ location: "remote", sessionId: a.sessionId, trackName: a.trackName }] }, headers, signal);
      if (result.tracks && result.tracks[0] && result.tracks[0].errorCode) throw new Error(result.tracks[0].errorDescription);
      await peer.setRemoteDescription(result.sessionDescription);
      await peer.setLocalDescription(await peer.createAnswer());
      await call("PUT", "/api/sfu/sessions/" + session.sessionId + "/renegotiate", { sessionDescription: { type: "answer", sdp: peer.localDescription.sdp } }, headers, signal);
      const media = await stream;
      if (mine !== generation || !wantSound) throw new Error("stopped");
      pc = peer; pulled = id;
      peer.onconnectionstatechange = () => { if (pc === peer && peer.connectionState === "failed") { drop(); pulled = null; setTimeout(follow, 1000); } };
      const audio = $("p-audio"); audio.srcObject = media;
      audio.play().then(() => sound("Live sound of the Zikr")).catch(() => sound("Tap anywhere to hear the Zikr."));
    } catch (e) {
      clearTimeout(trackTimer);
      try { peer.close(); } catch {}
      if (mine !== generation || signal.aborted) return;
      sound("The live sound could not be reached (" + ((e && e.message) || "error") + "). Trying again…");
      setTimeout(follow, 3000);
    } finally { if (inflight === me) inflight = null; }
  }
  document.addEventListener("click", () => { const a = $("p-audio"); if (wantSound && a.paused && a.srcObject) a.play().then(() => sound("Live sound of the Zikr")).catch(() => {}); });
  watchFeed();

  function render() {
    const sheikh = data.halqahs.find(h => h.id === "our-sheikh");
    // Live is the platform's word alone; the feed only says whether sound is on air.
    if (sheikh) {
      chip($("sheikh-chip"), sheikh.live);
      stage($("sheikh-stage"), sheikh.stage, sheikh.live);
      $("sheikh-side").classList.toggle("on", !!sheikh.live);
      const button = $("sheikh-join");
      button.disabled = !sheikh.live; button.classList.toggle("live", !!sheikh.live);
      $("sheikh-note").textContent = sheikh.live ? "Our Sheikh's Zikr is live now." : "The button opens when Our Sheikh's Zikr is live.";
    }
    for (const h of data.halqahs) {
      const card = document.querySelector('.halqah[data-id="' + CSS.escape(h.id) + '"]');
      if (!card) continue;
      card.querySelector("[data-name]").textContent = h.name;
      chip(card.querySelector("[data-chip]"), h.live);
      card.classList.toggle("is-live", !!h.live);
      card.querySelector("[data-now]").textContent = h.live ? (h.stage ? "Now: " + h.stage.title : "Zikr is live") : "";
      const b = card.querySelector("[data-join]"); b.disabled = !h.live; b.classList.toggle("live", !!h.live);
    }
    const photo = $("photo");
    if (photo) {
      if (data.picture && photo.getAttribute("src") !== data.picture) photo.src = data.picture;
      photo.onerror = () => { if (data.pictureFallback && photo.src !== data.pictureFallback) photo.src = data.pictureFallback; };
    }
    const any = data.halqahs.some(h => h.live);
    const s = $("nav-status"); s.className = "chip " + (any ? "live" : "off"); s.textContent = any ? "Live now" : "Offline";
  }
  // A Halqah shows as ended only after three not-live answers in a row: one
  // answer can be a hiccup, and the platform's real end (after the dua) still
  // shows within seconds. A failed answer (503, ok:false) changes nothing.
  const misses = {};
  function steady(next) {
    if (!next || next.ok === false || !Array.isArray(next.halqahs)) return null;
    for (const h of next.halqahs) {
      if (h.live) { misses[h.id] = 0; continue; }
      misses[h.id] = (misses[h.id] || 0) + 1;
      const before = data.halqahs.find(x => x.id === h.id);
      if (before && before.live && misses[h.id] < 3) { h.live = before.live; h.stage = before.stage; }
    }
    return next;
  }
  async function refresh() {
    try { const r = await fetch("/data.json", { cache: "no-store" }); const next = r.ok ? steady(await r.json()) : null; if (next) { data = next; render(); } } catch {}
  }
  render();
  // Every 5 seconds, so a stage called shows here within moments.
  setInterval(() => { if (!document.hidden && !joined) refresh(); }, 5000);
  document.addEventListener("visibilitychange", () => { if (!document.hidden && !joined) refresh(); });

  // Joining: a name and a place, remembered on this browser with a random secret that is the visitor's identity.
  const form = $("join-form"), fields = $("join-fields");
  const names = new Intl.DisplayNames([navigator.language || "en"], { type: "region" });
  const select = fields.country;
  for (const code of "__COUNTRIES__".split(",").sort((a, b) => names.of(a).localeCompare(names.of(b)))) {
    const o = el("option", "", names.of(code)); o.value = code; select.append(o);
  }
  const saved = JSON.parse(store.get("zikr.visitor") || "{}");
  fields.name.value = saved.name || ""; fields.city.value = saved.city || ""; select.value = saved.country || "US";
  function secret() {
    let s = store.get("zikr.secret");
    if (!s || !/^[0-9a-f]{64}$/.test(s)) { s = [...crypto.getRandomValues(new Uint8Array(32))].map(b => b.toString(16).padStart(2, "0")).join(""); store.set("zikr.secret", s); }
    return s;
  }
  let joining = null;
  document.addEventListener("click", e => {
    const b = e.target.closest("[data-join]");
    if (!b || b.disabled) return;
    joining = data.halqahs.find(h => h.id === b.dataset.join);
    $("join-title").textContent = "Join " + (joining ? joining.name : "the Zikr");
    $("join-error").textContent = "";
    form.showModal();
  });
  $("join-go").addEventListener("click", async e => {
    e.preventDefault();
    if (!fields.reportValidity() || !joining) return;
    const visitor = { name: fields.name.value.trim(), city: fields.city.value.trim(), country: select.value };
    store.set("zikr.visitor", JSON.stringify(visitor));
    $("join-go").disabled = true; $("join-error").textContent = "";
    try {
      const r = await fetch("/join/" + joining.id, { method: "POST", headers: { "content-type": "application/json" },
        body: JSON.stringify({ name: visitor.name, city: visitor.city, countryCode: visitor.country, guestSecret: secret() }) });
      const body = await r.json().catch(() => ({}));
      if (!r.ok) { $("join-error").textContent = body.error || "Could not join. Please try again."; return; }
      form.close(); openPlayer(joining, body);
    } catch { $("join-error").textContent = "Could not join. Check your connection and try again."; }
    finally { $("join-go").disabled = false; }
  });

  // The joined screen: the stage live, full screen, with no controls. Its sound
  // comes only from the Silsila's live feed (never a recording).
  function openPlayer(h, session) {
    joined = h; shown["p-stage"] = null;
    // Sound is unlocked inside the tap that joined; Our Sheikh's feed is pulled.
    wantSound = h.id === "our-sheikh" && !!(feed && feed.base);
    if (wantSound) { $("p-audio").play().catch(() => {}); follow(); }
    $("p-name").textContent = h.name;
    $("player").classList.add("open"); document.body.style.overflow = "hidden";
    apply(session);
    // The stage every 3 seconds from the page's data (5 put it seconds behind the
    // sound, owner 2026-11-11); still here every 30 for the admins' attendance.
    poll = setInterval(async () => {
      try {
        const r = await fetch("/data.json", { cache: "no-store" });
        const next = r.ok ? steady(await r.json()) : null;
        if (!next) return;
        data = next;
        const now = data.halqahs.find(x => x.id === h.id);
        // The platform's end ends the player, whatever the feed still carries;
        // steady() has already waited for three not-live answers in a row.
        if (!now || !now.live) return ended();
        apply(now);
      } catch {}
    }, 3000);
    presence = setInterval(() => {
      fetch("/presence/" + h.id, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ guestSecret: secret() }) }).catch(() => {});
    }, 30000);
  }
  function apply(session) {
    chip($("p-chip"), session.live);
    stage($("p-stage"), session.stage, session.live);
    if (!wantSound) sound("This Halqah's live sound is in the Darul Irfan app. Its stage follows the Zikr live here.");
  }
  function ended() {
    clearInterval(poll); clearInterval(presence); wantSound = false; drop(); pulled = null;
    stage($("p-stage"), null, null);
    $("p-stage").querySelector(".waiting .quiet").textContent = "The Zikr has ended. JazakAllahu khairan.";
    $("p-sound").textContent = "";
  }
  $("p-leave").addEventListener("click", () => {
    clearInterval(poll); clearInterval(presence); joined = null; wantSound = false; drop(); pulled = null; $("p-audio").srcObject = null;
    $("player").classList.remove("open"); document.body.style.overflow = ""; refresh();
  });
})();
`;
