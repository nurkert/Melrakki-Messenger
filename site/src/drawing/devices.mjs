// SPDX-License-Identifier: AGPL-3.0-or-later
// The three versions of the app on laptop, tablet and phone, after the approved draft in docs/design. Runs while the
// site is built; the page gets plain HTML. All people and messages are invented. styles/home/devices.css paints them,
// scripts/home/devices.js tells the story. Every class gets the prefix "mdv-" at the end, so the sources stay short.
import icons from '../../../docs/design/icons.json' with { type: 'json' };
import geometry from '../pictures/devices/geometry.json' with { type: 'json' };
import layout from '../pictures/devices/layout.json' with { type: 'json' };

const NAMES = ['laptop', 'tablet', 'phone'];
const round = (v) => +v.toFixed(4);
/** The words of the page that is being drawn. */
let words = {};
const say = (key) => {
  if (words[key] === undefined) throw new Error(`devices: no text "${key}"`);
  return words[key];
};

function sprite(icons) {
  const line = (n) =>
    `<symbol id="mdv-${n}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round">${icons.line[n]}</symbol>`;
  const net = { wa: 'WhatsApp', si: 'Signal', te: 'Telegram', ma: 'E-Mail' };
  const service = (k) => `<symbol id="mdv-${k}" viewBox="0 0 24 24" fill="currentColor">${icons.service[net[k]]}</symbol>`;
  return `<svg class="mdv-defs" width="0" height="0" aria-hidden="true"><defs>
<linearGradient id="mdv-s1" x2="0" y2="1"><stop stop-color="#33477f"/><stop offset=".5" stop-color="#b98aa6"/><stop offset="1" stop-color="#ffcf9a"/></linearGradient>
<linearGradient id="mdv-s2" x2="0" y2="1"><stop stop-color="#f0c9b4"/><stop offset=".35" stop-color="#a9b4d6"/><stop offset="1" stop-color="#5d76ad"/></linearGradient>
<radialGradient id="mdv-s3"><stop stop-color="#fff0cf"/><stop offset=".25" stop-color="#ffe2ac" stop-opacity=".75"/><stop offset="1" stop-color="#ffd59a" stop-opacity="0"/></radialGradient>
<linearGradient id="mdv-s4" x2="0" y2="1"><stop stop-color="#e2b67c"/><stop offset="1" stop-color="#b87f45"/></linearGradient>
</defs>
<symbol id="mdv-lake" viewBox="0 0 320 200" preserveAspectRatio="xMidYMid slice"><path fill="url(#mdv-s1)" d="M0 0h320v116H0z"/><circle cx="214" cy="94" r="66" fill="url(#mdv-s3)"/><path fill="#8d8cb8" d="M0 92l38-28 26 16 40-36 30 27 28-14 34 25 30-14 40 21 54-24v53H0z"/><path fill="#5a6697" d="M0 106c40-16 70-12 104-6s62-10 96-4 70-8 120-2v24H0z"/><path fill="url(#mdv-s2)" d="M0 114h320v86H0z"/><path fill="#ffe6bf" opacity=".75" d="M186 116h58l-14 9h22l-34 12h20l-46 20 14-20h-22l18-12h-20z"/><path stroke="#eef2fb" stroke-width="1.6" opacity=".55" fill="none" d="M18 150l54-12 36 18 60-10M108 156l-22 30M230 176l44-18 46 8M72 138l-20-14"/><path fill="#eaf0fa" d="M0 176c40-14 74-6 108 4s66 10 92 20H0z"/><g fill="#26304f"><path d="M22 176l10-46 10 46zM46 180l8-36 8 36zM0 174l7-38 9 38zM286 116l6-24 6 24zM300 117l7-31 7 31z"/></g></symbol>
<symbol id="mdv-sledge" viewBox="0 0 200 150"><ellipse cx="102" cy="124" rx="78" ry="8" fill="#1b2a47" opacity=".13"/><path d="M34 104h116c22 0 34-14 34-31 0-12-9-19-18-16-8 3-9 12-3 16" fill="none" stroke="#8d5a2c" stroke-width="6" stroke-linecap="round"/><path d="M20 117h120c30 0 46-18 46-42 0-15-11-24-23-20-10 4-11 16-3 20" fill="none" stroke="#c08a50" stroke-width="8" stroke-linecap="round"/><path d="M54 82v32M122 82v32" stroke="#a06a36" stroke-width="7" stroke-linecap="round"/><path d="M50 72l18-16M118 72l18-16" stroke="#8d5a2c" stroke-width="5" stroke-linecap="round"/><path d="M42 50h118l-6 7H36zM34 61h118l-6 8H27zM24 73h119l-6 9H16z" fill="url(#mdv-s4)"/><path d="M42 50h118M34 61h118M24 73h119" stroke="#f5d9ae" stroke-width="1.6"/><path d="M158 56c16 0 24-10 27-26" fill="none" stroke="#c8452b" stroke-width="3.4" stroke-linecap="round"/></symbol>
<symbol id="mdv-hut" viewBox="0 0 80 80"><path fill="#25386b" d="M0 0h80v80H0z"/><path fill="#4a5f9a" d="M0 52l16-20 12 13 15-25 15 21 9-8 13 14v33H0z"/><path fill="#e6eefb" d="M0 60c20-7 52-7 80 0v20H0z"/><path fill="#5b3b2a" d="M24 46h32v18H24z"/><path fill="#f7fafe" d="M18 48l22-19 22 19-4 2-18-14-18 14z"/><path fill="#ffc864" d="M35 51h10v8H35z"/></symbol>
<symbol id="mdv-rail" viewBox="0 0 132 216" preserveAspectRatio="xMidYMid slice"><path fill="#2c4a86" d="M0 0h132v216H0z"/><path fill="#6c86bf" d="M0 118l30-44 22 27 30-55 28 45 22-23v90H0z"/><path fill="#c5d5f0" d="M72 65l10-19 10 16-7 6-5-4zM24 83l6-9 6 7-5 5z"/><path fill="#dfe8f7" d="M0 138c30-14 78-20 132-10v88H0z"/><path fill="#f7faff" d="M0 176c36-16 86-15 132-2v42H0z"/><path fill="#23365f" d="M12 152l9-30 9 30zM24 157l7-24 7 24zM112 146l8-27 8 27z"/><path fill="#c8452b" d="M-6 148h88c14 0 24 9 28 23H-6z"/><path fill="#f7faff" d="M-6 163h114l2 8H-6z"/><path fill="#ffe2a6" d="M4 153h14v7H4zM24 153h14v7H24zM44 153h14v7H44zM64 153h14v7H64zM84 153c7 0 12 3 15 7H84z"/><path stroke="#8b9fc6" stroke-width="2.500" d="M0 174h132"/></symbol>
<symbol id="mdv-heart" viewBox="0 0 24 24"><path fill="#f0384a" d="M12 20.6C5.6 16 2.8 12.7 2.8 9 2.8 6.200 5 4.200 7.500 4.200c1.900 0 3.500 1 4.500 2.700 1-1.700 2.600-2.700 4.500-2.700 2.500 0 4.700 2 4.700 4.800 0 3.700-2.800 7-9.200 11.600z"/><path fill="#fff" opacity=".35" d="M5.300 8.400c.2-1.300 1.200-2.200 2.500-2.200-1 .7-1.600 1.500-1.700 2.700z"/></symbol>
<symbol id="mdv-mark" viewBox="0 0 24 24"><circle cx="11" cy="13" r="7.500" fill="none" stroke="currentColor" stroke-width="4.500"/><circle cx="19.500" cy="4.500" r="3.500" fill="var(--dot)"/></symbol>
${['find', 'edit', 'lock', 'mode', 'info', 'back', 'plus', 'smile', 'mic', 'up', 'box', 'train', 'bolt', 'news', 'play', 'pause'].map(line).join('')}
<symbol id="mdv-book" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><path d="M12 6.500C9.500 5 7 4.700 4 5v13.500c3-.3 5.500 0 8 1.500 2.500-1.500 5-1.800 8-1.500V5c-3-.3-5.500 0-8 1.500zM12 6.500V20"/></symbol>
${Object.keys(net).map(service).join('')}
<symbol id="mdv-battery" viewBox="0 0 28 14"><rect x=".7" y=".7" width="23" height="12.600" rx="4" fill="none" stroke="currentColor" stroke-width="1.300" opacity=".5"/><rect x="2.700" y="2.700" width="16" height="8.600" rx="2.200" fill="currentColor"/><path d="M25.500 5v4" stroke="currentColor" stroke-width="1.800" stroke-linecap="round" opacity=".5"/></symbol>
<symbol id="mdv-bars" viewBox="0 0 18 14"><g fill="currentColor"><rect y="9" width="3" height="4" rx="1"/><rect x="5" y="6.500" width="3" height="6.500" rx="1"/><rect x="10" y="4" width="3" height="9" rx="1"/><rect x="15" y="1" width="3" height="12" rx="1"/></g></symbol></svg>`;
}
const ic = (n, s = 18) => `<svg class="ic" style="--s:${s}"><use href="#mdv-${n}"/></svg>`;
const av = (who, z, net = '') => {
  const [cls, inner] = {
    lena: ['a1', 'LB'],
    jonas: ['a3', 'JW'],
    mira: ['a5', 'MY'],
    cabin: ['pic', '<svg viewBox="0 0 80 80"><use href="#mdv-hut"/></svg>'],
    shop: ['a4 sq', ic('box', z * 0.54)],
    travel: ['a6 sq', ic('train', z * 0.54)],
    power: ['a7 sq', ic('bolt', z * 0.54)],
    news: ['a8 sq', ic('news', z * 0.54)],
    library: ['a2 sq', ic('book', z * 0.54)],
  }[who];
  return `<span class="av ${cls}" style="--z:${z}"><span>${inner}</span>${net ? `<i class="bd n-${net}">${ic(net, z > 50 ? 13 : 10)}</i>` : ''}</span>`;
};

function side(kind) {
  const pin = (who, net, name, n = '') => `<div>${av(who, 54, net)}${n && `<em>${n}</em>`}<b>${name}</b></div>`;
  const row = (who, net, name, time, last, more = '') =>
    `<div class="row r-${who}">${av(who, 44, net)}<div class="tx"><div><b>${name}</b><time>${time}</time></div><div class="sn"><span class="ls">${last}</span>${more}</div></div></div>`;
  const span = (k, inner) => `<span class="${k}">${inner}</span>`;
  const seg = ['all', 'people', 'post', 'topics']
    .map((k) => (k === (kind === 'tablet' ? 'post' : 'all') ? `<b>${say(k)}</b>` : `<span>${say(k)}</span>`))
    .join('');
  const bar = `<div class="bar">${ic('mark', 23)}<b>${say('app')}</b>${ic('mode')}${ic('lock')}${ic('edit')}</div>`,
    find = `<div class="sf">${ic('find', 15)}${say('search')}${kind === 'phone' ? '' : '<kbd>⌘K</kbd>'}</div>`;
  const pins =
    kind === 'tablet'
      ? ''
      : `<div class="pins">${pin('cabin', 'si', say('cabin'), 2)}${pin('jonas', 'te', 'Jonas')}${pin('mira', 'si', 'Mira')}</div>`;
  const shopRow = row(
    'shop',
    'ma',
    say('shop'),
    '18:02',
    span('p2', say('when')) + span('p0', say('ordered')) + span('p1', say('sent')),
    '<em>1</em>',
  );
  const rows = `<div class="rows">${kind === 'phone' ? '' : '<i class="thumb"></i>'}
${kind === 'tablet' ? '' : row('lena', 'wa', 'Lena Brandt', '18:04', span('p3', say('voiceLast')) + span('p0', say('you') + say('before')) + span('p1', say('invite')) + span('p2', say('you') + say('answer')), kind === 'phone' ? '<em>1</em>' : '')}
${shopRow}${row('travel', 'ma', say('travel'), say('yesterday'), say('travelLast'))}${row('power', 'ma', say('power'), say('monday'), say('powerLast'))}${row('news', 'ma', say('news'), say('sunday'), say('newsLast'))}
${kind === 'tablet' ? row('library', 'ma', say('library'), say('sunday'), say('libraryLast')) : ''}${kind === 'laptop' ? '' : '<i class="tap"></i>'}</div>`;
  return `<div class="side">${bar}${kind === 'phone' ? `${seg && `<div class="seg">${seg}</div>`}${pins}${rows}${find}` : `${find}<div class="seg">${seg}</div>${pins}${rows}`}</div>`;
}

const WAVE = [
  6, 14, 26, 12, 18, 32, 38, 22, 30, 16, 10, 24, 36, 28, 14, 20, 34, 24, 12, 18, 30, 38, 26, 16, 22, 12, 28, 18, 10, 6,
];
const SMALL = { phone: 17 };
function voice(kind) {
  const n = SMALL[kind] ?? 30;
  const bars = `<svg class="wv" viewBox="0 0 ${n * 6 - 3} 40" preserveAspectRatio="none">${WAVE.slice(0, n)
    .map((h, i) => `<rect x="${i * 6}" y="${20 - h / 2}" width="3" height="${h}" rx="1.500"/>`)
    .join('')}</svg>`;
  return `<div class="vo"><i class="pl"><span>${ic('play', 20)}</span><span class="ps">${ic('pause', 20)}</span></i><div class="wave">${bars}<div class="done"><div>${bars}</div></div></div><span class="du"><span>${[4, 0, 1, 2, 3].map((q) => `<i>0:0${q}</i>`).join('')}</span></span><p>${say('voice')}</p></div>`;
}

/** The conversation is one ribbon: what was said yesterday, and below it what is said now. */
function talk(kind, geo) {
  const node = (lane, y) =>
    `<i class="tie n-${geo.net[lane]}" style="--x:${geo.x[lane]};--y:${y}"></i><i class="node n-${geo.net[lane]}" style="--x:${geo.x[lane]};--y:${y}"></i>`;
  return `<div class="col"><div class="half old">
<div class="blk n-ma">${node(2, 34)}<div class="mail"><div class="mt">${ic('ma', 14)}${say('mail')}<time>${say('yesterday')}</time></div><b>${say('list')}</b><p>${say('listText')}</p></div></div>
<div class="blk b2 me n-si">${node(1, 20)}<div class="b">${say('before')}</div></div></div>
<div class="half new"><div class="blk b1 n-wa">${node(0, 34)}<div class="ph"><svg><use href="#mdv-lake"/></svg></div><div class="b">${say('invite')}</div></div>
<div class="blk b2 me n-wa">${node(0, 20)}<div class="b">${say('answer')}</div><span class="rx">${ic('heart', 15)}</span></div>
<div class="blk b3 n-si">${node(1, 34)}${voice(kind)}</div></div></div>`;
}

const head = (who, name, sub, kind) =>
  `<div class="head">${kind === 'phone' ? `<i class="glass bk">${ic('back', 22)}</i>` : ''}<div class="glass who">${av(who, kind === 'phone' ? 36 : 42)}<div><b>${name}</b><span>${sub}</span></div></div>${
    who !== 'lena'
      ? ''
      : kind === 'phone'
        ? `<i class="glass bk">${ic('info', 20)}</i>`
        : `<div class="glass cap">${ic('find')}${ic('info')}</div>`
  }</div>`;

/** Lanes end like a metro map: straight down or with two round corners, the outermost bends first. */
function lanes(geo, W, H, foot) {
  const tab = H - foot,
    ends = geo.x.map((x, i) => {
      const tx = geo.tab[i],
        y = tab - 6 - 11 - (geo.x.length - 1 - i) * 10,
        r = 11;
      return `<path class="n-${geo.net[i]}" stroke-width="${i ? 2 : 4}" d="M${x} 0${tx === x ? '' : `V${y - r}A${r} ${r} 0 0 0 ${x + r} ${y}H${tx - r}A${r} ${r} 0 0 1 ${tx} ${y + r}`}V${tab + 4}"/>`;
    });
  return `<svg class="lines" viewBox="0 0 ${W} ${H}" fill="none">${ends.reverse().join('')}</svg>${geo.x.map((x, i) => `<i class="hd n-${geo.net[i]}" style="--x:${x}">${ic(geo.net[i], 12)}</i>`).join('')}`;
}

const GEO = {
  laptop: { net: ['wa', 'si', 'ma'], x: [17, 41, 65], tab: [17, 135, 223], w: [112, 82, 84], at: [0, 118, 206] },
  tablet: { net: ['wa', 'si', 'ma'], x: [17, 41, 65], tab: [17, 135, 223], w: [112, 82, 84], at: [0, 118, 206] },
  phone: { net: ['wa', 'si', 'ma'], x: [15, 33, 51], tab: [15, 144, 186], w: [122, 36, 36], at: [-3, 126, 168] },
};
function lena(kind, W, H) {
  const g = GEO[kind],
    names = ['WhatsApp', 'Signal', say('mail')];
  return `<div class="conv c-lena"><div class="scroll">${lanes(g, W, H, kind === 'phone' ? 113 : 112)}${talk(kind, g)}</div><i class="fade"></i>${head('lena', 'Lena Brandt', say(kind === 'phone' ? 'three' : 'services'), kind)}
<div class="foot"><div class="tabs">${g.net.map((n, i) => `<span class="tab n-${n}${i ? '' : ' on'}" style="--x:${g.at[i]};--w:${g.w[i]}"><i>${ic(n, 12)}</i>${kind === 'phone' && i ? '' : `<b>${names[i]}</b>`}</span>`).join('')}</div>
<i class="drop n-wa" style="--x:${g.x[0]}"></i><div class="cw glass"><div class="in"><span class="hint">${say(kind === 'laptop' ? 'message' : 'short')}</span>${kind === 'laptop' ? `<span class="typed">${say('answer')}</span><i class="cover"><u></u></i>` : ''}</div>${kind === 'phone' ? '' : ic('plus', 19) + ic('smile', 19) + ic('mic', 19)}<i class="send">${ic('up', 20)}</i></div></div></div>`;
}
function shop(W, H) {
  const mail = (k, title, body, time) =>
    `<div class="mail ${k}"><div class="mt">${ic('ma', 14)}${say('mail')}<time>${time}</time></div><b>${say(title)}</b><p>${say(body)}</p></div>`;
  return `<div class="conv c-shop"><div class="scroll"><svg class="lines" viewBox="0 0 ${W} ${H}" fill="none"><path class="n-ma" stroke-width="3" d="M27 0V${H}"/></svg>
<i class="node n-ma nm" style="--x:27;--y:122"></i><i class="node n-ma nm" style="--x:27;--y:244"></i><i class="node n-ma nc" style="--x:27;--y:122"></i>
<div class="mails">${mail('m1', 'ordered', 'orderedText', '09:12')}${mail('m2', 'sent', 'sentText', '18:02')}</div>
<div class="order"><div class="art"><svg><use href="#mdv-sledge"/></svg></div><div class="oi"><div class="mt">${ic('box', 14)}${say('order')}</div><h4>${say('when')}</h4><p>${say('slot')}</p><div class="stops"><u></u><i></i><i></i><i></i><i class="todo"></i></div><b>${say('item')}</b><span class="mm">${say('mails')}</span></div></div>
</div><i class="fade"></i>${head('shop', say('shop'), say('mail'), 'tablet')}<div class="ro glass">${say('noreply')}</div></div>`;
}

function travel(W, H) {
  return `<div class="conv c-travel"><div class="scroll"><svg class="lines" viewBox="0 0 ${W} ${H}" fill="none"><path class="n-ma" stroke-width="3" d="M27 0V${H}"/></svg><i class="node n-ma" style="--x:27;--y:122"></i><i class="node n-ma" style="--x:27;--y:372"></i>
<div class="order"><div class="art"><svg><use href="#mdv-rail"/></svg></div><div class="oi"><div class="mt">${ic('train', 14)}${say('ticket')}</div><h4>Goslar</h4><p>${say('day')}</p><div class="legs"><b>10:14</b><span>Hannover</span><i></i><b>11:16</b><span>Goslar</span></div><span class="mm">${say('seat')}</span></div></div>
<div class="mail kept"><div class="mt">${ic('ma', 14)}${say('mail')}<time>${say('yesterday')}</time></div><b>${say('booked')}</b><p>${say('bookedText')}</p></div>
</div><i class="fade"></i>${head('travel', say('travel'), say('mail'), 'tablet')}</div>`;
}

function screen(kind, [W, H]) {
  if (kind === 'phone')
    return `${side(kind)}<div class="main">${lena(kind, W, H)}</div><div class="status"><b>18:04</b><i class="isle"></i>${ic('bars', 15)}${ic('battery', 24)}</div><i class="tap"></i>`;
  const w = W - SIDE[kind];
  return `${side(kind)}<div class="main">${kind === 'tablet' ? shop(w, H) + travel(w, H) : lena(kind, w, H)}</div>`;
}
const SIDE = { laptop: 276, tablet: 256 };

/* In centimetres of the picture, from its upper left corner: where the lower edge of the body meets the snow */
const EDGES = {
  laptop: {},
  tablet: {
    lip: [
      [1.9, 19.75],
      [23.5, 17.05],
    ],
    rise: 0.75,
  },
  phone: {
    lip: [
      [0.8, 23.55],
      [11.3, 21.85],
    ],
    rise: 0.8,
  },
};
/* Snow against the lower edge: uneven, thickest at the ends, and it fades into the snow before it */
const lip = (d) => {
  if (!EDGES[d].lip) return ''; // the laptop lies on the snow, its shadow is enough
  const {
      lip: [[ax, ay], [bx, by]],
      rise: r,
    } = EDGES[d],
    R = layout[d].rect,
    W = round(R[2] - R[0]),
    H = round(R[3] - R[1]),
    at = (t, up) => `${(ax + (bx - ax) * t).toFixed(2)} ${(ay + (by - ay) * t - up * r).toFixed(2)}`;
  const top = [
      [-0.09, -1.1],
      [-0.03, -0.35],
      [0.02, 0.75],
      [0.09, 1.05],
      [0.2, 0.62],
      [0.34, 0.22],
      [0.48, 0.4],
      [0.6, 0.16],
      [0.73, 0.34],
      [0.86, 0.72],
      [0.95, 0.95],
      [1.0, 0.55],
      [1.04, -0.4],
      [1.09, -1.2],
    ],
    p = top.map(([t, u]) => at(t, u).split(' ').map(Number));
  let q = `M${p[0].join(' ')}`;
  for (let i = 1; i < p.length - 1; i++)
    q += `Q${p[i].join(' ')} ${[0, 1].map((k) => round((p[i][k] + p[i + 1][k]) / 2)).join(' ')}`;
  const low = [
    [1.0, -2.4],
    [0.7, -3.0],
    [0.3, -3.0],
    [0, -2.4],
  ].map(([t, u]) => at(t, u));
  return `<svg class="lip" viewBox="0 0 ${W} ${H}" preserveAspectRatio="none"><defs><linearGradient id="mdv-l-${d}" gradientUnits="userSpaceOnUse" ${(() => {
    const m = [(ax + bx) / 2, (ay + by) / 2],
      l = Math.hypot(bx - ax, by - ay),
      nx = -(by - ay) / l,
      ny = (bx - ax) / l;
    return `x1="${round(m[0] - nx * r * 0.4)}" y1="${round(m[1] - ny * r * 0.4)}" x2="${round(m[0] + nx * r * 2.3)}" y2="${round(m[1] + ny * r * 2.3)}"`;
  })()}><stop stop-color="var(--lipc,#eef2fb)"/><stop offset=".46" stop-color="var(--lipc,#eef2fb)"/><stop offset="1" stop-color="var(--lipc,#eef2fb)" stop-opacity="0"/></linearGradient><linearGradient id="mdv-m-${d}" gradientUnits="userSpaceOnUse" x1="${round(ax - (bx - ax) * 0.09)}" x2="${round(bx + (bx - ax) * 0.09)}"><stop stop-color="#fff" stop-opacity="0"/><stop offset=".13" stop-color="#fff"/><stop offset=".87" stop-color="#fff"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></linearGradient><mask id="mdv-k-${d}" maskUnits="userSpaceOnUse" x="-5" y="0" width="${W + 10}" height="${H + 8}"><path fill="url(#mdv-m-${d})" d="M-5 0H${W + 5}V${H + 8}H-5z"/></mask></defs><path mask="url(#mdv-k-${d})" fill="url(#mdv-l-${d})" d="${q}C${low[0]} ${low[1]} ${low[2]}S${low[3]} ${p[0].join(' ')}Z"/></svg>`;
};

/** HTML of the whole group. text: the words in one language, app: the short name of the app. */
export function devices(text, app) {
  words = { ...text, app };
  const html = `<div class="mdv" id="devices">${sprite(icons)}<p class="mdv-text">${text.label}</p>
<div class="mdv-stage" aria-hidden="true">${NAMES.map((d) => `<div class="dev ${d}"><i class="shadow"></i><i class="day"></i><i class="night"></i><div class="scr"><div class="app">${screen(d, geometry[d].logical)}</div></div>${lip(d)}</div>`).join('\n')}</div></div>`;
  return html.replace(
    /class="([^"]*)"/g,
    (_, c) =>
      `class="${c
        .trim()
        .split(/\s+/)
        .map((name) => (name.startsWith('mdv') ? name : `mdv-${name}`))
        .join(' ')}"`,
  );
}
