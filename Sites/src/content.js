// The Method of Zikr and the Shajra, word for word from the app's own data
// (DarulIrfanApp/Resources/SeedData/method_of_zikr.json and
// parity-spec/redesign/shajra.json): never retyped or corrected here.
import { esc, QURAN_FONT, shell } from "./layout.js";
import METHOD from "./content/method_of_zikr.json";
import SHAJRA from "./content/shajra.json";

const STYLE = `${QURAN_FONT}
.page{padding:clamp(40px,7vw,80px) 0}
.page h1{font-size:clamp(40px,5.6vw,70px);line-height:1.05;margin:14px 0 10px}
.tabs{display:flex;gap:10px;margin:26px 0}
.tabs button{font:600 14px var(--sans);padding:10px 18px;border-radius:999px;border:1px solid var(--line);background:transparent;color:var(--muted);cursor:pointer}
.tabs button[aria-selected=true]{background:linear-gradient(135deg,var(--gold2),var(--gold));color:#1d1406;border-color:transparent}
.cols{display:grid;grid-template-columns:1fr 340px;gap:30px;align-items:start}
.cols>*{min-width:0}
@media (max-width:900px){.cols{grid-template-columns:1fr}}
.entry{padding:22px 24px;margin-bottom:16px;border-radius:18px;border:1px solid var(--line);background:rgba(10,40,30,.5)}
.entry h3{font-size:26px;color:var(--gold2);margin-bottom:6px}
.entry p{margin:0}
.entry.arabic-line{text-align:center;font-family:IndoPakQuran,Amiri,serif;font-size:clamp(28px,3.1vw,40px);line-height:2.1;color:#fff8e6;text-shadow:0 0 20px rgba(243,220,157,.35)}
.entry.saying{margin:0 0 16px;padding:26px 28px;border-color:rgba(243,220,157,.55);
  background:radial-gradient(120% 100% at 50% 0%,rgba(16,185,129,.2),transparent 70%),rgba(6,34,26,.85);box-shadow:0 0 44px -14px rgba(243,220,157,.5)}
.entry.saying .by{display:block;margin-top:14px;padding-top:12px;border-top:1px solid rgba(224,183,95,.3);color:var(--gold);font-size:.9em}
[data-lang=ur] .entry{font-size:20px}
.diagram{position:sticky;top:90px;padding:20px;text-align:center}
.diagram svg{width:100%;max-width:300px}
.diagram .cap{font-size:14px;color:var(--muted);margin-top:8px}
/* The Shajra as the app draws it: one centred heading, a gold trunk with gold discs, each card
   with the Urdu at the right and the English at the left beneath a gold rule (owner 2026-11-17). */
.shajra-head{display:flex;flex-direction:column;align-items:center;gap:4px;text-align:center}
.page h1.shajra-title{margin:0 0 6px;font:400 clamp(30px,4.4vw,52px)/2.1 "Noto Nastaliq Urdu",serif;direction:rtl;color:#ffe3a0;text-shadow:0 0 18px rgba(251,206,84,.45)}
.shajra-en{font:600 12px/1.4 var(--sans);letter-spacing:.16em;text-transform:uppercase;color:rgba(238,246,241,.78)}
.chain{position:relative;list-style:none;margin:34px auto 0;padding:0;width:min(900px,100%);display:flex;flex-direction:column;gap:14px}
.chain::before{content:"";position:absolute;inset-inline-start:17px;width:3px;top:30px;bottom:30px;border-radius:2px;
  background:linear-gradient(#ffe9a8,#e0b75f 40%,#c6a253 70%,#b48a2c);box-shadow:0 0 10px rgba(251,206,84,.5);transform-origin:top;animation:trunk 2.6s cubic-bezier(.3,.6,.2,1) .25s both}
@keyframes trunk{from{transform:scaleY(0)}}
.link{position:relative;display:flex;align-items:flex-start;gap:12px}
.link .node{position:relative;z-index:1;flex:none;width:36px;height:36px;margin-top:14px;display:grid;place-items:center;border-radius:50%;
  font:800 13px/1 var(--sans);font-variant-numeric:tabular-nums;color:#064b34;background:radial-gradient(circle at 32% 26%,#ffe9a8,#e0b75f 55%,#b48a2c);
  box-shadow:0 0 14px rgba(251,206,84,.6);animation:pop .5s cubic-bezier(.3,1.4,.5,1) backwards;animation-delay:calc(.35s + var(--i,0) * .08s)}
.link.prophet .node{font-size:17px}
@keyframes pop{from{transform:scale(0)}}
.link .card{flex:1;min-width:0;display:flex;flex-direction:column;gap:10px;padding:14px 18px;border-radius:20px;border:1px solid var(--line);background:rgba(6,34,26,.85);
  animation:rise .45s ease-out backwards;animation-delay:calc(.35s + var(--i,0) * .08s)}
@keyframes rise{from{opacity:0;transform:translateY(10px)}}
.link .ur{margin:0;font:400 clamp(19px,2vw,22px)/2.1 "Noto Nastaliq Urdu",serif;direction:rtl;text-align:right;color:var(--ink)}
.link .rule{height:1px;background:linear-gradient(90deg,rgba(224,183,95,.15),rgba(224,183,95,.8),rgba(224,183,95,.15))}
.link .en{margin:0;font:500 14px/1.5 var(--sans);color:var(--muted);direction:ltr;text-align:left}
.link.prophet .card{color:#064b34;background:linear-gradient(135deg,#ffe9a8,#e0b75f);border-color:rgba(255,255,255,.45);box-shadow:0 6px 18px rgba(251,206,84,.35)}
.link.prophet .ur{color:#064b34}.link.prophet .en{color:rgba(6,75,52,.8)}.link.prophet .rule{background:rgba(6,75,52,.35)}
.link.present .card{border-color:rgba(243,220,157,.6);box-shadow:0 0 40px -12px rgba(243,220,157,.55)}
.link.present .ur{color:#ffe3a0}.link.present .en{color:rgba(238,246,241,.85)}
@media (max-width:600px){.link .card{padding:12px 14px}.link .ur{font-size:19px}}
@media (prefers-reduced-motion:reduce){.chain::before,.link .node,.link .card{animation:none}}
.closing{text-align:center;font:400 clamp(24px,2.8vw,32px)/2 Amiri,serif;color:#fff8e6;margin-top:26px}
`;

const TAB_SCRIPT = `<script>
document.querySelectorAll(".tabs button").forEach(b => b.addEventListener("click", () => {
  document.querySelectorAll(".tabs button").forEach(x => x.setAttribute("aria-selected", x === b));
  document.querySelectorAll("[data-lang]").forEach(p => p.hidden = p.dataset.lang !== b.dataset.show);
}));
</script>`;

function entries(list, urdu) {
  return list.map(e => {
    if (e.kind === "arabic") return `<div class="entry arabic-line" lang="ar">${esc(e.text)}</div>`;
    // A saying of the Sheikh: a card of its own, upright, its attribution beneath.
    if (e.kind === "quote") return `<div class="entry saying"${urdu ? ' lang="ur"' : ""}><p>${esc(e.text)}</p>${e.attribution ? `<span class="by">${esc(e.attribution)}</span>` : ""}</div>`;
    return `<div class="entry"${urdu ? ' lang="ur"' : ""}>${e.title ? `<h3>${esc(e.title)}</h3>` : ""}<p>${esc(e.text)}</p></div>`;
  }).join("");
}

/** The Lataif on the body, numbered as the Method's own diagram, with the 7th a circle round the whole body. */
function diagram() {
  // The app's positions (MethodLatifaDiagram), the body drawn at 78% inside the circle of the 7th.
  const at = (x, y) => [50 + (x - .5) * 78, 53 + (y - .53) * 78];
  const points = [[.70, .77], [.30, .77], [.70, .53], [.30, .53], [.50, .65], [.50, .24]].map(([x, y]) => at(x, y));
  const p = (x, y) => at(x, y).map(v => v.toFixed(1)).join(" ");
  const body = `M${p(.12, .94)} L${p(.12, .48)} Q${p(.12, .36)} ${p(.30, .36)} C${p(.30, .10)} ${p(.70, .10)} ${p(.70, .36)} Q${p(.88, .36)} ${p(.88, .48)} L${p(.88, .94)}`;
  return `<svg viewBox="0 0 100 100" role="img" aria-label="Numbered diagram, viewed from the front: 1 lower right, 2 lower left, 3 middle right, 4 middle left, 5 centre, 6 upper centre, 7 a circle around the whole body.">
    <circle cx="50" cy="53" r="45" fill="none" stroke="#d9b56a" stroke-width="1.4" stroke-dasharray="3 2"><animate attributeName="stroke-opacity" values=".5;1;.5" dur="4s" repeatCount="indefinite"/></circle>
    <circle cx="50" cy="8" r="5" fill="#d9b56a"/><text x="50" y="10.2" text-anchor="middle" font-size="6" font-weight="700" fill="#1d1406">7</text>
    <path d="${body}" fill="none" stroke="rgba(238,246,241,.5)" stroke-width="1.2"/>
    ${points.map(([x, y], i) => `<circle cx="${x.toFixed(1)}" cy="${y.toFixed(1)}" r="4.2" fill="rgba(243,220,157,.18)" stroke="#d9b56a" stroke-width=".6"/><text x="${x.toFixed(1)}" y="${(y + 1.7).toFixed(1)}" text-anchor="middle" font-size="4.6" font-weight="700" fill="#f3dc9d">${i + 1}</text>`).join("")}
  </svg>`;
}

export function methodPage(site, others, { footer = true } = {}) {
  const body = `<div class="wrap page">
    <div class="eyebrow">Silsila Naqshbandia Owaisiah</div>
    <h1 class="shine">Method of Zikr</h1>
    <div class="tabs" role="tablist"><button data-show="ur" aria-selected="true">اردو</button><button data-show="en" aria-selected="false">English</button></div>
    <div class="cols">
      <div><div data-lang="ur">${entries(METHOD.ur, true)}</div><div data-lang="en" hidden>${entries(METHOD.en, false)}</div></div>
      <aside class="panel diagram">${diagram()}
        <div class="cap" data-lang="ur" lang="ur">${esc(METHOD.diagramCaptionUr)}</div>
        <div class="cap" data-lang="en" hidden>${esc(METHOD.diagramCaptionEn)}</div></aside>
    </div>
  </div>`;
  return shell({ site, others, title: `Method of Zikr · ${site.title}`, description: "The Method of Zikr of Silsila Naqshbandia Owaisiah.",
    active: "method", extraStyle: STYLE, body, script: TAB_SCRIPT, footer });
}

export function shajraPage(site, others, { footer = true } = {}) {
  // Each link: its star on the gold trunk down the side (as in the app), then its card. The trunk
  // runs between the stars only, never through the text.
  const links = SHAJRA.entries.map((e, i) => {
    const kind = e.kind === "prophet" ? "prophet" : e.kind === "presentSheikh" ? "present" : "";
    const mark = e.kind === "prophet" ? "ﷺ" : String(e.index);
    return `<li class="link ${kind}" style="--i:${Math.min(i, 20)}"><span class="node" aria-hidden="true">${esc(mark)}</span>
      <div class="card"><p class="ur" lang="ur" dir="rtl">${esc(e.urdu)}</p><span class="rule" aria-hidden="true"></span><p class="en" lang="en" dir="ltr">${esc(e.english)}</p></div></li>`;
  }).join("");
  const body = `<div class="wrap page">
    <div class="shajra-head">
      <div class="eyebrow">The chain of transmission</div>
      <h1 class="shajra-title" lang="ur" dir="rtl">${esc(SHAJRA.title.ur)}</h1>
      <span class="shajra-en">${esc(SHAJRA.title.en)}</span>
    </div>
    <ol class="chain">${links}</ol>
    <div class="closing arabic" lang="ar">${esc(SHAJRA.closingArabic)}</div>
  </div>`;
  return shell({ site, others, title: `Shajra · ${site.title}`, description: SHAJRA.title.en, active: "shajra", extraStyle: STYLE, body, footer });
}
