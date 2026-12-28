// SPDX-License-Identifier: AGPL-3.0-or-later
/* The landscape of the first section: a wide valley. Drawn here once, joined by scenery.mjs as still SVG; trees and stone come from trees.mjs.
   One unit of the drawing is 1/360 of the height of the fox; (0,0) is the point on the snow where it sits, y grows downwards.
   So every hill keeps its place beside the fox, at every size of window. Wide windows only see more of the valley.
   How light touches it: every element of class tint is a second picture in the colours of the lights, laid over the first. sky.js finds
   them all and sets their opacity to (strength of the light) x --much; nothing is painted again. data-at says over which place of the
   valley the northern lights have to stand before it is lit, so the colours wander over the snow with the light above. RUN says which colour falls where. */
import { rel, birch, fir, hem, STONE } from './trees.mjs';
const R = Math.round,
  r1 = (x) => +x.toFixed(1),
  rnd = (s) => () => (s = (s * 16807) % 2147483647) / 2147483647,
  P = (x, y) => R(x) + ' ' + R(y);
/* a line through corner points with soft corners, for mountains; [x,y,softness 0-1] */
const soft = (p, first = 'M') => {
  let d = first + P(...p[0]);
  for (let i = 1; i < p.length - 1; i++) {
    const [a, b, c] = [p[i - 1], p[i], p[i + 1]],
      k = b[2] ?? 0.22,
      q = (o, l = Math.hypot(o[0] - b[0], o[1] - b[1]), f = Math.min(k * l, l * 0.5, 46) / (l || 1)) => [
        b[0] + (o[0] - b[0]) * f,
        b[1] + (o[1] - b[1]) * f,
      ];
    d += 'L' + P(...q(a)) + 'Q' + P(b[0], b[1]) + ' ' + P(...q(c));
  }
  return d + 'L' + P(...p.at(-1));
};
/* a smooth line through points, for hills and snow */
const wave = (p, first = 'M') => {
  let d = first + P(...p[0]) + 'C';
  for (let i = 0; i < p.length - 1; i++) {
    const a = p[i - 1] || p[i],
      b = p[i],
      c = p[i + 1],
      e = p[i + 2] || c,
      s = (c[0] - b[0]) / 3,
      m = (u, v, w) => {
        const x = (w[1] - u[1]) / (w[0] - u[0] || 1);
        return (v[1] - u[1]) * (w[1] - v[1]) <= 0 ? 0 : x;
      };
    d += (i ? ' ' : '') + P(b[0] + s, b[1] + s * m(a, b, c)) + ' ' + P(c[0] - s, c[1] - s * m(b, c, e)) + ' ' + P(c[0], c[1]);
  }
  return d;
};
const path = (c, d, x = '') => `<path class="${c}"${x} d="${/^[-MLCQZ\d. ]+$/.test(d) ? rel(d, 0) : d}"/>`;
let ids = 0;

/* ---- a mountain range: silhouette, then the side turned away from the light of each peak ---- */
/* pts: skyline. peaks: [index of the peak, index where its shade ends, the wandering edge between light and shade as [dx,dy]…] */
const range = (n, pts, base, peaks, gullies = [], folds = []) => {
  const id = 'lg' + ids++;
  const shade = peaks
    .map(([a, b, ...z]) => {
      const top = pts[a];
      let x = top[0],
        y = top[1];
      const down = z.map(([u, v]) => [(x += u), (y += v), 0.16]);
      const up = pts.slice(a, b + 1).map((p) => [p[0], p[1] - 1, p[2]]),
        [vx, vy] = pts[b],
        g = base - vy;
      /* its foot runs on in front of the next mountain */ return (
        soft([...up, [vx + g * 0.42, vy + g * 0.34], [vx + g * 1.15, base], [Math.min(x, vx), base], ...down.reverse(), up[0]]) +
        'Z'
      );
    })
    .join('');
  return {
    id,
    def: `<path id="${id}" d="${rel(soft([[pts[0][0], base], ...pts, [pts.at(-1)[0], base]]) + 'Z', 0)}"/><path id="${id}s" d="${rel(shade + folds.join(''), 0)}"/><clipPath id="${id}c"><use href="#${id}"/></clipPath>`,
    art:
      `<use href="#${id}" class="${n}a"/><use href="#${id}s" class="${n}b" clip-path="url(#${id}c)"/>` +
      (gullies.length ? path(n + 'c', gullies.join('')) : ''),
  };
};
/* a drop of shade or light on a slope */
const lens = (x, y, X, Y, b) => {
  const mx = (x + X) / 2,
    my = (y + Y) / 2,
    l = Math.hypot(X - x, Y - y),
    nx = -(Y - y) / l,
    ny = (X - x) / l;
  return `M${P(x, y)}Q${P(mx + nx * b, my + ny * b)} ${P(X, Y)}Q${P(mx - nx * b * 0.25, my - ny * b * 0.25)} ${P(x, y)}Z`;
};

const P2 = (x, y) => r1(x) + ' ' + r1(y);
/* the hut, 34 units wide: turf roof under snow, one window */
const hut = (x, y, s = 1) =>
  `<g transform="translate(${x} ${y}) scale(${s})"><path class="ha" d="M-15 1V-11L-6-20L3-11V1Z"/><path class="hb" d="M3 1V-11L20-11V1Z"/><path class="hc" d="M-19-9.500Q-7-25-6-23.500L15-23.500Q16-23 23-9.500Q15-8 4-9Q-2-17-6-19Q-9-17-15-8.500Q-18-8-19-9.500Z"/><path class="hd" d="M-6-23.500L15-23.500Q16-23 23-9.500Q15-8 4-9Q-1-17-6-23.500Z"/><path class="ha" d="M8.500-28h4v6h-4z"/><path class="hc" d="M7.500-29.500h6v2.500h-6z"/><rect class="hw" x="-9" y="-9" width="6" height="6"/><rect class="hw" x="9" y="-7.500" width="5" height="4.500"/></g>`;

/* dry grass through the snow */
const grass = (x, y, h, n, s) => {
  const k = rnd(s);
  let d = '',
    e = '';
  for (let i = 0; i < n; i++) {
    const a = (i / (n - 1)) * 1.15 - 0.32 + (k() - 0.5) * 0.3,
      l = h * (0.45 + k() * 0.6),
      bx = x + (i / (n - 1) - 0.5) * h * 0.5 + k() * 2,
      X = bx + Math.sin(a) * l,
      Y = y - Math.cos(a) * l;
    d += `M${P2(bx, y)}Q${P2(bx + Math.sin(a * 0.3) * l * 0.6, y - l * 0.6)} ${P2(X, Y)}`;
    if (i % 2) e += `M${P2(X, Y)}l${P2(Math.sin(a) * h * 0.11, -Math.cos(a) * h * 0.11)}`;
  }
  return `<path class="gr" d="${d}"/><path class="gs" d="${e}"/>`;
};

/* the way of the fox: prints in pairs, small far away and larger where it sits */
const tracks = (p, n, s0, s1) => {
  let a = '',
    b = '';
  for (let i = 0; i < n; i++) {
    const t = (i / (n - 1)) ** 0.8,
      B = (u) =>
        [0, 1].map(
          (c) => (1 - u) ** 3 * p[0][c] + 3 * u * (1 - u) ** 2 * p[1][c] + 3 * u * u * (1 - u) * p[2][c] + u ** 3 * p[3][c],
        ),
      [x, y] = B(t),
      [X, Y] = B(Math.min(1, t + 0.01)),
      l = Math.hypot(X - x, Y - y) || 1,
      s = s0 + (s1 - s0) * t,
      o = (i % 2 ? 1 : -1) * s * 0.75,
      px = x - ((Y - y) / l) * o * 1.2,
      py = y + ((X - x) / l) * o * 0.55;
    a += `M${P2(px - s, py)}a${r1(s)} ${r1(s * 0.42)} 0 1 0 ${r1(2 * s)} 0a${r1(s)} ${r1(s * 0.42)} 0 1 0 ${r1(-2 * s)} 0`;
    b += `M${P2(px - s * 0.9, py + s * 0.42)}q${P2(s * 0.9, s * 0.42)} ${P2(s * 1.8, 0)}`;
  }
  return path('pa', a) + path('pb', b);
};

/* ---- light of the sky on the snow ---- */
const HUE = ['var(--light-1)', 'var(--light-2)', 'var(--light-3)', 'var(--light-4)'];
/* where which colour falls: over the middle lies the green hem, on the right rises the tail. The colours of the lanes are not here:
   the lanes keep to the page and not to the fox, so they have a light of their own, POOL */
const RUN = {
  w: [
    [-900, 1],
    [-620, 0],
    [-330, 1],
    [-60, 1],
    [120, 0],
    [250, 1],
    [340, 2],
    [450, 3],
  ],
  p: [
    [-250, 1],
    [-120, 0],
    [-20, 1],
    [90, 0],
    [200, 1],
    [290, 2],
    [390, 3],
  ],
};
const run = (id, k, v) => {
  const r = RUN[k],
    a = r[0][0],
    b = r.at(-1)[0];
  return `<linearGradient id="${id}" gradientUnits="userSpaceOnUse" x1="${a}" x2="${b}">${r.map(([x, c]) => `<stop offset="${r1(((x - a) / (b - a)) * 100)}%" ${v ? `class="q${c}"` : `stop-color="${HUE[c]}"`}/>`).join('')}</linearGradient>`;
};
/* the light of the four lanes on ice and snow where they come down; it hangs on the lanes, see .vpool */
const POOL = '<i class="tint pool" data-at="lanes" style="--much:.62"></i>';
const fade = (id, y0, y1, c = 'white', a = 1, b = 0) =>
  `<linearGradient id="${id}" gradientUnits="userSpaceOnUse" x2="0" y1="${y0}" y2="${y1}"><stop stop-color="${c}" stop-opacity="${a}"/><stop offset="1" stop-color="${c}" stop-opacity="${b}"/></linearGradient>`;

/* a picture: box in units of the drawing */
const svg = (cls, [x, y, w, h], body, st = '', at) =>
  `<svg class="${cls}"${at === undefined ? '' : ` data-at="${at}"`} viewBox="${x} ${y} ${w} ${h}" style="--x:${x};--y:${y};--w:${w}${st}">${body}</svg>`;
/* the same picture as it takes the light: any shape again in the colours of the lights, stronger above */
/* side: [from, full from, full to, to]: a part of the width, its ends pass into the next one */
const tint = (k, box, much, y0, y1, body, less = '', g = 'soft', at = 0, side) => {
  const i = ids++;
  if (side) box = [side[0], box[1], side[3] - side[0], box[3]];
  const q = (x) => r1(((x - side[0]) / box[2]) * 100) + '%';
  return svg(
    'tint',
    box,
    `<defs>${side ? `<linearGradient id="le${i}" gradientUnits="userSpaceOnUse" x1="${side[0]}" x2="${side[3]}"><stop stop-color="white" stop-opacity="${side[1] > side[0] ? 0 : 1}"/><stop offset="${q(side[1])}" stop-color="white"/><stop offset="${q(side[2])}" stop-color="white"/><stop offset="1" stop-color="white" stop-opacity="${side[2] < side[3] ? 0 : 1}"/></linearGradient><mask id="ls${i}" maskUnits="userSpaceOnUse" x="${box[0]}" y="${box[1]}" width="${box[2]}" height="${box[3]}"><rect x="${box[0]}" y="${box[1]}" width="${box[2]}" height="${box[3]}" fill="url(#le${i})"/></mask>` : ''}${fade('lf' + i, y0, y1)}<mask id="lm${i}" maskUnits="userSpaceOnUse" x="${box[0]}" y="${box[1]}" width="${box[2]}" height="${box[3]}"><rect x="${box[0]}" y="${box[1]}" width="${box[2]}" height="${box[3]}" fill="url(#lf${i})"/>${less && `<use href="#${less}s" opacity=".72"/>`}</mask></defs>${side ? `<g mask="url(#ls${i})">` : ''}<g fill="url(#${g}-${k})" stroke="none" mask="url(#lm${i})">${body}</g>${side ? '</g>' : ''}`,
    ';--much:' + much,
    at,
  );
};
const shadows = (l) =>
  l.map(([x, y, w]) => `<ellipse class="ts" cx="${x}" cy="${y}" rx="${w}" ry="${r1(Math.max(1.6, w * 0.1))}"/>`).join('');
/* a thing in front and the light on its snow. foot: the point where it stands; s: its size; clamp: css that keeps it in the window */
const B = birch(),
  F = fir(),
  pic = (cls, ref, [x0, y0, w, h], x, y, s, more = '', flip = '', at) =>
    `<svg class="${cls}"${at === undefined ? '' : ` data-at="${at}"`} viewBox="${x0} ${y0} ${w} ${h}" style="--x:${r1(x + x0 * s)};--b:${r1(-y - (y0 + h) * s)};--w:${r1(w * s)}${more}"><use href="#${ref}"${flip}/></svg>`;
const BB = [-86, -302, 178, 310],
  FB = [-36, -102, 72, 107],
  KB = [-54, -47, 114, 57];
const thing = (ref, box, x, y, s, c, cls = '', sway = 0, flip = '', much = 0.28) =>
  pic('th ' + cls, ref, box, x, y, s, sway ? `;--sway:${sway}deg` : '', flip) +
  pic('tint th ' + cls, ref + 's', box, x, y, s, `${sway ? `;--sway:${sway}deg` : ''};--much:${much};--k:${HUE[c]}`, flip, x);
const drawn =
  () => `<g id="birch"><path class="bw" d="${B.wood}"/><path class="cp" d="${B.rim}"/><path class="bt" d="${B.trunk}"/><path class="bu" d="${B.shade}"/><path class="bm" d="${B.marks}"/><path class="cs" d="M-31 8Q-19-6-3-6Q17-6 33 8Z"/><path id="heap" class="cp" d="M-31 8Q-19-6-3-6Q8-5 13 0Q1 0-6 8Z"/>${B.lobes.map(([, b], i) => `<use href="#o${i}" class="bw" x="1" y="4.5"/><use href="#o${i}" class="cp"/><path class="cs" d="${b}"/>`).join('')}</g><g id="birchs" class="cp"><use href="#heap"/>${B.lobes.map(([a], i) => `<path id="o${i}" d="${a}"/>`).join('')}</g>
<g id="fir"><path class="fd" d="${F.dark}"/><path id="fa" class="cp" d="${F.a}"/><path id="fb" class="cs" d="${F.b}"/></g><g id="firs"><use href="#fa"/><use href="#fb"/></g><g id="stone"><path class="ra" d="${STONE.d}"/><path class="rb" d="${STONE.face}"/><path id="sc" class="cp" d="${STONE.cap}"/></g><g id="stones"><use href="#sc"/></g><path id="hem" d="${hem(15, 7)}"/>`;
const firs = (l) => l.map(([x, y, s]) => `<use href="#fir" transform="translate(${x} ${y})scale(${s})"/>`).join(''),
  lit = (k, box, l, m, c = 1) =>
    svg(
      'tint',
      box,
      `<g style="--k:${HUE[c]}">${l.map(([x, y, s]) => `<use href="#firs" transform="translate(${x} ${y})scale(${s})"/>`).join('')}</g>`,
      ';--much:' + m,
      l[0][0],
    );
const hems = (l) =>
  `<g class="hm">${l.map(([x, y, a, b = 1]) => `<use href="#hem" transform="translate(${x} ${y})scale(${a} ${b})"/>`).join('')}</g>`;
const layer = (depth, name, body) => `<div class="lay ${name}"${depth ? ` data-depth="${depth}"` : ''}>${body}</div>`;
const mist = (x, w, y0, y1, c) => {
  const i = ids++;
  return `<defs><linearGradient id="ln${i}" x2="0" y2="1"><stop class="${c}" stop-opacity="0"/><stop offset=".25" class="${c}" stop-opacity=".2"/><stop offset=".62" class="${c}" stop-opacity=".85"/><stop offset="1" class="${c}"/></linearGradient></defs><rect x="${x}" y="${y0}" width="${w}" height="${y1 - y0}" fill="url(#ln${i})"/>`;
};

export const WIDE = { x: -3300, w: 4900 };
function wide() {
  const k = 'w',
    X = -3300,
    W = 4900,
    E = X + W;
  /* far: at the left one big mountain that only wide windows see, then a table mountain under the text, flat and low so that no line runs through letters; then the peak behind the hut */
  const far = range(
    'f',
    [
      [X, -190],
      [-2700, -150],
      [-2350, -250],
      [-2120, -172],
      [-1800, -150],
      [-1500, -268],
      [-1420, -250],
      [-1240, -156],
      [-1040, -118],
      [-940, -122],
      [-880, -137],
      [-640, -141],
      [-560, -124],
      [-440, -128],
      /* low and flat under the text, the peak stands between text and fox */ [-250, -132],
      [-196, -142],
      [-128, -240],
      [-104, -206],
      [-70, -226],
      [30, -330],
      [190, -280],
      [330, -250],
      [430, -330],
      [560, -262],
      [760, -330],
      [980, -240],
      [1250, -310],
      [E, -230],
    ],
    -90,
    [
      [2, 3, [16, 18], [-14, 30], [24, 40]],
      [5, 7, [20, 26], [-16, 34], [44, 44], [-10, 30]],
      [11, 12, [14, 10], [-6, 14], [20, 14]],
      [16, 18, [12, 22], [-16, 30], [26, 36], [-10, 34]],
      [19, 20, [18, 28], [-20, 34], [30, 40]],
      [22, 23, [16, 28], [-22, 32], [32, 40], [-12, 40]],
      [24, 25, [18, 28], [-20, 34], [30, 40]],
      [26, 27, [18, 24], [-20, 34], [30, 40]],
    ],
    [],
    [lens(-148, -198, -164, -160, 4)],
  );
  const mid = range(
    'm',
    [
      [X, -150],
      [-2500, -190],
      [-2000, -140],
      [-1700, -134],
      [-1240, -138],
      [-900, -116],
      [-600, -110],
      [-300, -108],
      [-205, -126],
      [-150, -150],
      [-88, -214],
      [-52, -222],
      [10, -292],
      [62, -318],
      [96, -364],
      [128, -396],
      [172, -352],
      [214, -338],
      [270, -268],
      [322, -250],
      [380, -292],
      [440, -248],
      [560, -190],
      [760, -262],
      [1000, -180],
      [1300, -250],
      [E, -180],
    ],
    -84,
    [
      [1, 2, [20, 24], [-18, 30], [28, 34]],
      [15, 19, [20, 38], [-26, 34], [40, 46], [-24, 40], [34, 46]],
      [20, 22, [16, 30], [-20, 34], [34, 42]],
      [23, 24, [16, 24], [-20, 34], [30, 40]],
      [25, 26, [16, 24], [-20, 34], [30, 40]],
    ],
    [lens(104, -340, 86, -236, 8)],
    [lens(56, -306, 4, -190, 9), lens(4, -274, -52, -168, 7), lens(-64, -208, -116, -146, 5), lens(372, -276, 338, -196, 6)],
  );
  const shore = [
    [X, -150],
    [-2400, -128],
    [-1700, -142],
    [-1200, -124],
    [-820, -116],
    [-640, -112],
    [-420, -109],
    [-300, -113],
    [-200, -124],
    [-90, -120],
    [60, -140],
    [240, -168],
    [420, -160],
    [700, -186],
    [1100, -150],
    [E, -170],
  ];
  const land =
    wave(shore) +
    `L${E} -101L300 -102C120 -103 20 -103 -60 -104C-180 -105 -280 -103 -420 -104C-600 -105 -760 -103 -900 -105C-1300 -108 -2400 -102 ${X} -104Z`;
  const slope = [
    [X, -20],
    [-2600, -52],
    [-1900, -24],
    [-1500, -50],
    [-1180, -34],
    [-960, -58],
    [-800, -66],
    [-640, -58],
    [-430, -38],
    [-240, -27],
    [-60, -29],
    [120, -38],
    [280, -52],
    [450, -74],
    [640, -70],
    [900, -100],
    [1250, -60],
    [E, -90],
  ];
  const ground = wave(slope) + `L${E} 290L${X} 290Z`;
  const bf = [X, -420, W, 360],
    bm = [X, -420, W, 360],
    bl = [X, -240, W, 270],
    bg = [X, -130, W, 420],
    bs = [-212, -180, 90, 80],
    br = [480, -200, 190, 140];
  const S = [
      /* right of the hut, clear of the small text */ [-184, -107, 0.4],
      [-168, -107, 0.29],
      [-198, -107, 0.22],
    ],
    G = [
      [602, -70, 0.72],
      [652, -68, 1.02],
      [514, -72, 0.9],
    ];
  return (
    layer(
      0.2,
      'l1',
      svg('art', bf, `<defs>${far.def}</defs>${far.art}${mist(X, W, -148, -90, 'mi1')}`) +
        tint(k, bf, 0.13, -350, -150, `<use href="#${far.id}"/>`, far.id, 'soft', -120),
    ) +
    layer(
      0.12,
      'l2',
      svg('art', bm, `<defs>${mid.def}</defs>${mid.art}${mist(X, W, -148, -84, 'mi2')}`) +
        tint(k, bm, 0.36, -400, -150, `<use href="#${mid.id}"/>`, mid.id, 'soft', 90),
    ) +
    layer(
      0.05,
      'l3',
      svg(
        'art',
        bl,
        LAKE(
          X,
          W,
          'M-1180 -108L-1060 -90L-960 -86L-640 -84L-560 -108L-330 -106L-226 -66L-160 -84L-88 -70L62 -40L128 -14L214 -40L322 -70L440 -80L700 -110Z',
          [
            [-560, -72, 210, 2.4],
            [-420, -88, 170, 1.6],
            [-250, -58, 200, 2.6],
            [-700, -90, 150, 1.4],
            [-130, -84, 90, 1.6],
          ],
          [
            [-380, -66, 130, 2.6],
            [-620, -82, 90, 1.8],
            [-200, -74, 80, 2],
            [-470, -52, 120, 3],
          ],
        ) +
          hems([
            [-1340, -124, 1.3],
            [-940, -117, 1],
            [-700, -112, 0.8],
            [-640, -111, -0.7],
            [-344, -110, 0.66],
            [-160, -120, 0.9],
            [-104, -119, -0.6],
            [300, -160, 1],
            [900, -160, 1.3],
          ]) +
          path('sa', land) +
          path(
            'sb',
            wave([
              [-200, -124],
              [-90, -121],
              [60, -141],
              [240, -169],
              [420, -161],
              [700, -187],
              [1100, -151],
              [E, -171],
            ]) + `L${E} -101L300 -102C240 -128 90 -112 -60 -106C-110 -107 -160 -116 -200 -123Z`,
          ) +
          firs(S) +
          hut(-226, -112, 1.05),
      ) +
        lit(k, bs, S, 0.28) +
        LITS(
          [-660, -180],
          [
            [-1240, 0, 150],
            [-1000, 1, 150],
            [-740, 0, 130],
            [-560, 1, 140],
            [-400, 0, 150],
            [-250, 1, 130],
            [-120, 0, 120],
            [170, 0, 110],
            [300, 2, 120],
            [430, 3, 110],
          ],
          [
            [-960, -70, 130, 0],
            [-760, -84, 90, 0],
            [-640, -74, 130, 1],
            [-540, -94, 110, 0],
            [-500, -62, 120, 0],
            [-400, -78, 150, 0],
            [-350, -96, 100, 1],
            [-300, -66, 110, 1],
            [-250, -50, 90, 0],
            [-190, -88, 90, 0],
            [-150, -62, 70, 1],
          ],
        ) +
        SMOKE(-215, -143) +
        WARM(-232, -118, 1),
    ) +
    layer(
      0,
      'l5',
      svg('art gr2', br, firs(G)) +
        lit(k, br, G, 0.28, 3).replace('"tint', '"tint gr2') +
        svg(
          'art',
          bg,
          `<path class="sn" d="${rel(ground, 0)}"/>` +
            path(
              'sd',
              `M-960 -40C-800 -66 -640 -46 -470 -20C-330 0 -200 -6 -120 14C-300 30 -520 10 -640 -6C-760 -20 -860 -34 -960 -40Z` +
                `M130 -24C260 -36 380 -58 470 -64L${E} -40L${E} 10C800 -30 560 10 420 6C300 2 220 -10 130 -24Z`,
            ) +
            path('se', 'M-820 62C-600 30 -420 40 -240 60C-60 80 160 70 300 48C200 96 -60 108 -260 96C-460 84 -640 66 -820 62Z') +
            tracks(
              [
                [-730, -52],
                [-560, -14],
                [-380, 62],
                [-88, 14],
              ],
              23,
              2.6,
              8,
            ) +
            shadows([
              [-586, -38, 30],
              [-664, -45, 13],
              [418, -34, 52],
              [-466, 63, 54],
            ]) +
            grass(-552, -28, 24, 5, 9) +
            grass(-226, 58, 32, 7, 4),
        ) +
        [
          [X, X, -640, -400, -560],
          [-640, -400, -160, 80, -240],
          [-160, 80, E, E, 180],
        ]
          .map(([a, b, c, d, at]) => tint(k, bg, 0.5, -80, 90, `<path d="${rel(ground, 0)}"/>`, '', 'run', at, [a, b, c, d]))
          .join('') +
        POOL +
        thing('fir', FB, -664, -43, 0.66, 1, 'gt1') +
        thing('birch', BB, -598, -38, 0.42, 1, 't2', 1) +
        thing('stone', KB, -508, 60, 0.8, 0, 'gst') +
        thing('birch', BB, 394, -32, 0.94, 3, 't4', 0.55) +
        '<i class="slip"></i>',
    )
  );
}

/* the frozen lake: the valley stands in it upside down, long bright lenses are bare ice, pale ones wind-blown snow */
const LAKE = (X, W, m, ice, snow) =>
  `<defs><linearGradient id="ll${X}" x2="0" y2="1"><stop class="lb"/><stop offset=".62" class="la"/></linearGradient></defs><path fill="url(#ll${X})" d="M${X} -108H${X + W}V20H${X}Z"/>` +
  path('lm', m) +
  path('li', ice.map((a) => flat(...a)).join('')) +
  path('ls', snow.map((a) => flat(...a)).join(''));
const flat = (x, y, w, h) =>
  `M${P2(x, y)}Q${P2(x + w * 0.3, y - h)} ${P2(x + w * 0.62, y - h * 0.5)}T${P2(x + w, y)}Q${P2(x + w * 0.6, y + h)} ${P2(x + w * 0.35, y + h * 0.6)}T${P2(x, y)}Z`;
/* the lights in the lake: each colour hangs down in the ice as a soft pillar, and breaks into streaks */
const LIT = (pillars, streaks, at) => {
  const id = ids++,
    x0 = Math.min(...pillars.map((p) => p[0] - p[2])),
    x1 = Math.max(...pillars.map((p) => p[0] + p[2])),
    box = [x0, -103, x1 - x0, 95];
  const grad = HUE.map(
    (c, i) =>
      `<radialGradient id="lg${id}h${i}" cy=".06" r=".5"><stop class="q${i}" stop-opacity=".9"/><stop offset=".5" class="q${i}" stop-opacity=".42"/><stop offset="1" class="q${i}" stop-opacity="0"/></radialGradient>`,
  ).join('');
  return (
    svg(
      'tint',
      box,
      `<defs>${grad}</defs>` +
        pillars
          .map(([x, c, w, h = 150]) => `<rect x="${x - w}" y="-103" width="${2 * w}" height="${h}" fill="url(#lg${id}h${c})"/>`)
          .join(''),
      ';--much:.8',
      at,
    ) +
    svg(
      'tint shim',
      box,
      streaks.map(([x, y, w, c]) => `<path class="k${c}" d="${flat(x, y, w, 1.5)}"/>`).join(''),
      ';--much:.75',
      at,
    )
  );
};
/* the same in parts, from cut to cut, each lit when the light stands over it */
const LITS = (cuts, P, Q) =>
  [-1e9, ...cuts]
    .map((a, i) => {
      const b = cuts[i] ?? 1e9,
        p = P.filter((o) => o[0] >= a && o[0] < b),
        x0 = Math.min(...p.map((o) => o[0] - o[2])),
        x1 = Math.max(...p.map((o) => o[0] + o[2]));
      return LIT(
        p,
        Q.filter((o) => {
          const c = o[0] + o[2] / 2;
          return c >= a && c < b;
        }).map(([x, y, w, c]) => {
          x = Math.max(x0, x);
          return [x, y, Math.min(w, x1 - x), c];
        }),
        R(p.reduce((s, o) => s + o[0], 0) / p.length),
      );
    })
    .join('');
/* a thread of smoke: two pictures of it that take turns while they rise */
const SMOKE = (x, y) => {
  const b = [x - 14, y - 62, 44, 64],
    p = `<path class="sm" d="M${x} ${y}C${x - 3} ${y - 10} ${x + 6} ${y - 16} ${x + 3} ${y - 26}C${x} ${y - 36} ${x + 10} ${y - 42} ${x + 9} ${y - 58}C${x + 14} ${y - 42} ${x + 6} ${y - 36} ${x + 8} ${y - 26}C${x + 10} ${y - 16} ${x + 2} ${y - 10} ${x + 2.4} ${y}Z"/>`;
  return svg('smoke', b, p) + svg('smoke two', b, p);
};
/* the light of the hut: a glow that breathes, and its thin image in the ice */
const WARM = (x, y, s) =>
  `<i class="warm" style="--x:${x - 26 * s};--y:${y - 31 * s};--w:${52 * s}"></i><i class="warm low" style="--x:${x - 9 * s};--y:${y + 7};--w:${18 * s}"></i>`;

/* ---- the phone: the text stands in the middle, so the valley is narrow and everything lies at the sides and below ---- */
function phone() {
  const k = 'p',
    X = -720,
    W = 1720,
    E = X + W;
  const far = range(
    'f',
    [
      [X, -250],
      [-560, -300],
      [-470, -240],
      [-370, -320],
      [-290, -262],
      [-228, -346],
      [-172, -296],
      [-128, -322],
      [-60, -250],
      [40, -330],
      [104, -284],
      [170, -368],
      [236, -300],
      [296, -334],
      [372, -262],
      [470, -330],
      [600, -250],
      [760, -320],
      [E, -250],
    ],
    -90,
    [
      [1, 2, [14, 20], [-16, 28], [24, 34]],
      [3, 4, [14, 22], [-18, 28], [26, 34]],
      [5, 6, [14, 26], [-20, 30], [28, 36], [-8, 30]],
      [7, 8, [12, 16], [-12, 24], [20, 30]],
      [11, 12, [14, 24], [-18, 30], [28, 36]],
      [13, 14, [12, 18], [-14, 26], [24, 34]],
      [15, 16, [14, 22], [-16, 30], [26, 36]],
      [17, 18, [14, 22], [-16, 30], [26, 36]],
    ],
    [],
    [lens(156, -344, 128, -256, 6), lens(-240, -324, -268, -236, 5)],
  );
  const mid = range(
    'm',
    [
      [X, -170],
      [-560, -222],
      [-420, -190],
      [-318, -246],
      [-262, -214],
      [-206, -196],
      [-150, -146],
      [-96, -116],
      [20, -112],
      [70, -150],
      [128, -168],
      [192, -226],
      [232, -214],
      [292, -286],
      [346, -246],
      [398, -262],
      [470, -190],
      [620, -250],
      [780, -180],
      [E, -210],
    ],
    -84,
    [
      [1, 2, [14, 18], [-14, 26], [22, 30]],
      [3, 6, [16, 22], [-18, 28], [30, 34], [-8, 24]],
      [11, 12, [12, 14], [-10, 20], [20, 28]],
      [13, 16, [18, 26], [-22, 34], [32, 40], [-12, 34]],
      [17, 18, [14, 20], [-18, 28], [26, 36]],
    ],
    [],
    [lens(-334, -226, -366, -156, 6)],
  );
  const shore = [
      [X, -140],
      [-420, -152],
      [-250, -136],
      [-170, -118],
      [-60, -113],
      [80, -117],
      [170, -128],
      [300, -150],
      [430, -142],
      [640, -160],
      [E, -140],
    ],
    land = wave(shore) + `L${E} -101L330 -102C180 -104 0 -103 -80 -104C-200 -105 -300 -104 -420 -106L${X} -105Z`;
  const slope = [
      [X, -60],
      [-420, -46],
      [-250, -58],
      [-120, -40],
      [40, -32],
      [180, -42],
      [330, -60],
      [480, -58],
      [700, -70],
      [E, -50],
    ],
    ground = wave(slope) + `L${E} 420L${X} 420Z`,
    bm = [X, -400, W, 340],
    bl = [X, -240, W, 270],
    bg = [X, -130, W, 550];
  return (
    layer(
      0.18,
      'l1',
      svg('art', bm, `<defs>${far.def}</defs>${far.art}${mist(X, W, -230, -90, 'mi1')}`) +
        tint(k, bm, 0.3, -370, -150, `<use href="#${far.id}"/>`, far.id, 'soft', 40),
    ) +
    layer(
      0.11,
      'l2',
      svg('art', bm, `<defs>${mid.def}</defs>${mid.art}${mist(X, W, -174, -84, 'mi2')}`) +
        tint(k, bm, 0.36, -290, -140, `<use href="#${mid.id}"/>`, mid.id, 'soft', 90),
    ) +
    layer(
      0.045,
      'l3',
      svg(
        'art',
        bl,
        LAKE(
          X,
          W,
          'M-420 -112L-318 -84L-206 -100L-100 -108L80 -110L192 -86L292 -62L398 -76L560 -110Z',
          [
            [-236, -66, 120, 2],
            [130, -78, 120, 2.4],
            [-60, -94, 150, 1.6],
          ],
          [
            [-150, -84, 90, 2.4],
            [200, -60, 150, 3],
          ],
        ) +
          hems([
            [-250, -128, 1],
            [90, -117, 1],
            [300, -148, 1.1],
          ]) +
          path('sa', land) +
          path(
            'sb',
            wave([
              [80, -116],
              [170, -127],
              [300, -149],
              [430, -141],
              [640, -159],
              [E, -139],
            ]) + `L${E} -101L330 -102C260 -122 160 -112 80 -116Z`,
          ) +
          hut(-106, -111, 1),
      ) +
        LITS(
          [40],
          [
            [-215, 0, 60],
            [-150, 1, 80],
            [-20, 1, 110],
            [110, 0, 80],
            [210, 2, 80],
            [330, 3, 90],
          ],
          [
            [-240, -88, 60, 1],
            [-190, -74, 80, 0],
            [-120, -92, 70, 0],
            [-90, -62, 60, 1],
            [60, -86, 70, 0],
            [110, -70, 60, 0],
            [190, -90, 70, 2],
            [250, -76, 90, 3],
          ],
        ) +
        SMOKE(-95, -141) +
        WARM(-112, -117, 1),
    ) +
    layer(
      0,
      'l5',
      svg(
        'art',
        bg,
        `<path class="sn" d="${rel(ground, 0)}"/>` +
          path(
            'sd',
            `M-260 -10C-190 -36 -60 -22 20 20C-60 34 -190 20 -260 -10ZM150 -30C230 -46 330 -54 480 -50L${E} -40L${E} 8L480 -6C360 -20 240 -10 150 -30Z`,
          ) +
          tracks(
            [
              [216, 86],
              [170, 58],
              [90, 70],
              [-14, 16],
            ],
            10,
            8.4,
            5.6,
          ) +
          shadows([[352, -31, 40]]) +
          grass(244, 30, 24, 5, 12) +
          grass(-46, 62, 28, 6, 4),
      ) +
        [
          [X, X, -60, 120, -90],
          [-60, 120, E, E, 160],
        ]
          .map(([a, b, c, d, at]) => tint(k, bg, 0.5, -70, 90, `<path d="${rel(ground, 0)}"/>`, '', 'run', at, [a, b, c, d]))
          .join('') +
        POOL +
        thing('birch', BB, 350, -30, 0.86, 3, 't4', 0.6),
    )
  );
}
/* snow: a few flakes, each a small picture of its own. [place in the width %, size, seconds to fall, begin, drift] */
const FLAKES = [
  [3, 3, 23, 0, 30],
  [9, 4, 19, 7, -24],
  [49, 3, 25, 11, 30],
  [54, 4, 18, 14, 26],
  [65, 3, 28, 5, 20],
  [72, 3.5, 22, 17, 30],
  [87, 4, 20, 1, -34],
  [92, 2.5, 26, 20, 24],
  [97, 3, 26, 13, -20],
];
const flakes = () =>
  '<div class="flakes">' +
  FLAKES.map(
    ([x, s, t, b, d]) => `<i style="left:${x}%;width:${s}px;animation-duration:${t}s;animation-delay:-${b}s;--d:${d}px"></i>`,
  ).join('') +
  '</div>';
/* every class carries a v, so that none meets a class of the page; tint is the one the lights know */
const own = (h) =>
  h
    .replace(/class="([^"]*)"/g, (_, c) =>
      c.trim()
        ? `class="${c
            .trim()
            .split(' ')
            .map((x) => (x === 'tint' ? x : 'v' + x))
            .join(' ')}"`
        : '',
    )
    .replace(/ (?= |d=)/g, ' ');
/* what the drawings share, then the valley for wide windows and the one for phones */
export const valley = () => {
  ids = 0;
  return own(`<svg width="0" height="0"><defs>${drawn()}${run('run-w', 'w')}${run('run-p', 'p')}${run('soft-w', 'w', 1)}${run('soft-p', 'p', 1)}</defs><linearGradient id="dawn" x2="0" y2="1"><stop offset=".12" stop-color="var(--l-snow)"/><stop offset=".45" stop-color="var(--l-dawn)"/></linearGradient></svg>
    <div class="wide">${wide()}</div>
    <div class="slim">${phone()}</div>
    ${flakes()}`).replace(/<path  d/g, '<path d');
};
