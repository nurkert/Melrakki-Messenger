// SPDX-License-Identifier: AGPL-3.0-or-later
/* Drawing tools of the country: soft lines, mountains, snow, small things. Used by country.mjs while the page is made; nothing of this reaches the browser.
   All coordinates are those of a window 1440 (wide) or 390 (slim) wide. */
import { rel, flow } from './trees.mjs';
const R = Math.round,
  r1 = (x) => +x.toFixed(1);
export const rnd = (s) => () => (s = (s * 16807) % 2147483647) / 2147483647;
const P0 = (x, y) => R(x) + ' ' + R(y),
  P1 = (x, y) => r1(x) + ' ' + r1(y);
export const soft = (p, first = 'M') => {
  let d = first + P0(...p[0]);
  for (let i = 1; i < p.length - 1; i++) {
    const [a, b, c] = [p[i - 1], p[i], p[i + 1]],
      k = b[2] ?? 0.2,
      q = (o) => {
        const l = Math.hypot(o[0] - b[0], o[1] - b[1]),
          f = Math.min(k * l, l * 0.5, 40) / (l || 1);
        return [b[0] + (o[0] - b[0]) * f, b[1] + (o[1] - b[1]) * f];
      };
    d += 'L' + P0(...q(a)) + 'Q' + P0(b[0], b[1]) + ' ' + P0(...q(c));
  }
  return d + 'L' + P0(...p.at(-1));
};
export const wave = (p, first = 'M') => {
  p = p.map((q) => q.map(R));
  let d = first + P0(...p[0]) + 'C',
    u = 0,
    k = 0;
  for (let i = 0; i < p.length - 1; i++) {
    const a = p[i - 1] || p[i],
      b = p[i],
      c = p[i + 1],
      e = p[i + 2] || c,
      l = (c[0] - b[0]) / 3,
      m = (u, v, w) => ((v[1] - u[1]) * (w[1] - v[1]) <= 0 ? 0 : (w[1] - u[1]) / (w[0] - u[0] || 1));
    /* the curve goes on as far as it came, so that it can be written short; only beside a much shorter piece it starts anew */
    const go = i && u / l < 1.9 && u / l > 0.3,
      c2 = [R(c[0] - l), R(c[1] - l * m(b, c, e))],
      c1 = go ? [2 * b[0] - k[0], 2 * b[1] - k[1]] : [R(b[0] + l), R(b[1] + l * m(a, b, c))];
    d += (i ? ' ' : '') + [...c1, ...c2, ...c].join(' ');
    u = l;
    k = c2;
  }
  return d;
};
const back = (p) => wave([...p].reverse(), 'L');
/* c: a colour of the palette, or a paint made by grad() */
export const fill = (c) => (c.startsWith('url') ? `fill="${c}"` : `class="z${c}"`);
export const path = (c, d, x = '', p = 0) => `<path ${fill(c)}${x && ' ' + x} d="${/^[-MLCQZ\d. ]+$/.test(d) ? rel(d, p) : d}"/>`;
let ids = 0,
  hills = 0;
export const reset = () => {
  ids = hills = 0;
  paints.clear();
};
export const col = (c) =>
  c === 'g'
    ? 'var(--ground)'
    : c === 'sl'
      ? 'var(--slope)'
      : c === 'S'
        ? 'var(--snow)'
        : c === 'Ss'
          ? 'var(--snow-shade)'
          : `var(--c-${c})`;
/* stops: [place 0-1, colour, opacity] from y0 to y1 */
export const grad = (y0, y1, stops, flat) => {
  const i = 'z' + ids++;
  return [
    `<linearGradient id="${i}" gradientUnits="userSpaceOnUse" ${flat ? `x1="${y0}" x2="${y1}"` : `x2="0" y1="${y0}" y2="${y1}"`}>${stops.map(([o, c, a = 1]) => `<stop${o ? ` offset="${o}"` : ''} stop-color="${col(c)}"${a < 1 ? ` stop-opacity="${a}"` : ''}/>`).join('')}</linearGradient>`,
    `url(#${i})`,
  ];
};
/* a hill: its line, filled down to the base; paint: one colour, or [colour, colour below, where it begins] */
export const hill = (p, base, c, c2, y0, rim) => {
  const top = Math.min(...p.map((q) => q[1])),
    k = c2 ? Math.round(Math.max(0, ((y0 ?? top) - top) / (base - top)) * 10) / 10 : 0,
    f = c2
      ? shared([
          [k, c],
          [1, c2],
        ])
      : c,
    d = wave(p) + `L${p.at(-1)[0]} ${base}L${p[0][0]} ${base}Z`;
  if (!rim) return path(f, d);
  /* rim: [colour, dx, dy]: the light on its crest is the same hill, laid a little deeper and away from the moon */
  const i = 'zh' + hills++;
  return `<g class="z${rim[0]}"><path id="${i}" d="${rel(d, 0)}"/></g><use href="#${i}" x="${rim[1]}" y="${rim[2]}" ${fill(f)}/>`;
};
/* a fold in the snow between two lines */
export const fold = (c, a, b, x = '') => path(c, wave(a) + back([a[0], ...b.slice(1, -1), a.at(-1)]) + 'Z', x);
/* a mountain range: silhouette, and from every peak the side turned away from the moon, with a wandering edge. Drawn once, its foot at y=0;
   seen() shows a stretch of it at any size: colours a (light) and b (turned away), mist over its foot. It is never mirrored: the moon stands left */
export const range = (id, p, base, seed, streak) => {
  const q = rnd(seed);
  let s = '',
    l = '';
  p = p.map(([x, y, k]) => [x, y - base, k]);
  for (let k = 1; k < p.length - 1; k++) {
    const [x, y] = p[k];
    if (y >= p[k - 1][1] || y > p[k + 1][1]) continue;
    let e = k + 1;
    while (e < p.length - 1 && p[e + 1][1] >= p[e][1]) e++;
    const h = -y,
      z = [];
    let X = x,
      Y = y,
      j = 0;
    while (Y < -h * 0.14) {
      const g = h * (0.13 + q() * 0.13);
      X += (j++ % 2 ? -1 : 1) * g * (j % 2 ? 0.75 : 0.42) * (0.6 + q() * 0.6);
      Y += g;
      z.push([X, Y]);
    }
    const [vx, vy] = p[e],
      g = -vy;
    s +=
      `M${P0(x, y - 2)}` +
      [
        ...p.slice(k + 1, e + 1).map((o) => [o[0] + 2, o[1] - 2]),
        [vx + g * 0.4, vy + g * 0.36],
        [vx + g * 1.05, 0],
        [Math.min(X, vx), 0],
        ...z.reverse(),
      ]
        .map((o) => 'L' + P0(...o))
        .join('') +
      'Z';
    if (streak && h > streak) {
      const u = q() * 0.5 + 0.5,
        w = h * 0.035,
        A = [x - h * 0.07, y + h * 0.17],
        B = [x - h * (0.17 + 0.08 * u), y + h * (0.42 + 0.12 * u)];
      l += `M${P0(...A)}Q${P0((A[0] + B[0]) / 2 - w, (A[1] + B[1]) / 2)} ${P0(...B)}Q${P0((A[0] + B[0]) / 2 + w, (A[1] + B[1]) / 2 + w)} ${P0(...A)}Z`;
    }
  }
  return `<clipPath id="${id}c"><path id="${id}p" d="${rel(soft([[p[0][0], 0], ...p, [p.at(-1)[0], 0]]) + 'Z', 0)}"/></clipPath><g id="${id}"><use href="#${id}p" fill="var(--a)"/><path clip-path="url(#${id}c)" fill="var(--b)" d="${rel(s, 0)}"/>${l && `<path fill="var(--e,transparent)" d="${rel(l, 0)}"/>`}</g>`;
};
export const seen = (id, x, base, sx, sy, a, b, mist, y0, X0, X1, e) =>
  `<g style="--a:${col(a)};--b:${col(b)}${e ? `;--e:${col(e)}` : ''}"><use href="#${id}" transform="translate(${x} ${base})scale(${sx} ${sy})"/></g>` +
  (mist
    ? `<path fill="${shared([
        [0, mist, 0],
        [0.55, mist, 0.72],
        [1, mist],
      ])}" d="M${X0} ${y0}H${X1}V${base + 1}H${X0}z"/>`
    : '');
/* paints that run from the top to the foot of a shape: each is written once */
const paints = new Map();
export const shared = (st) => {
  const k = JSON.stringify(st);
  if (!paints.has(k)) paints.set(k, 'zg' + paints.size);
  return `url(#${paints.get(k)})`;
};
export const paintdefs = () =>
  [...paints]
    .map(
      ([k, i]) =>
        `<linearGradient id="${i}" x2="0" y2="1">${JSON.parse(k)
          .map(
            ([o, c, a = 1]) => `<stop${o ? ` offset="${o}"` : ''} stop-color="${col(c)}"${a < 1 ? ` stop-opacity="${a}"` : ''}/>`,
          )
          .join('')}</linearGradient>`,
    )
    .join('');
export const use = (id, x, y, s, flip) =>
  `<use href="#${id}" transform="translate(${r1(x)} ${r1(y)})scale(${flip ? -s.toFixed(2) + ' ' : ''}${+s.toFixed(2)})"/>`;
/* heights in the drawing: birch 300, fir 100, stone 112 wide */
export const birch = (x, y, h, f) => use('birch', x, y, h / 300, f),
  fir = (x, y, h, f) => use('fir', x, y, h / 100, f),
  stone = (x, y, w, f) => use('stone', x, y, w / 112, f);
export const shade = (l, c = 'ms', o = 0.5) => {
  const big = l.filter((q) => q[2] > 60),
    small = l.filter((q) => q[2] <= 60);
  return (
    (big.length
      ? path(
          c,
          big.map(([x, y, w, h = w * 0.1]) => `M${x - w} ${y}a${w} ${h} 0 1 0 ${2 * w} 0a${w} ${h} 0 1 0-${2 * w} 0`).join(''),
          `opacity="${o}"`,
        )
      : '') + (small.length ? line(c, small.map(([x, y, w]) => `M${R(x - w + 2)} ${R(y)}h${R(2 * w - 4)}`).join(''), 3.4, o) : '')
  );
};
/* prints in pairs along a line: dots of three sizes on a line drawn twice as high and pressed flat; a pale rim on the near side */
export const tracks = (p, n, s0, s1, c = 't') => {
  const B = (u) =>
      [0, 1].map(
        (c) => (1 - u) ** 3 * p[0][c] + 3 * u * (1 - u) ** 2 * p[1][c] + 3 * u * u * (1 - u) * p[2][c] + u ** 3 * p[3][c],
      ),
    G = n > 18 ? 3 : n > 12 ? 2 : 1;
  let o = '';
  for (let g = 0; g < G; g++) {
    let d = '',
      ox = 0,
      oy = 0,
      w = 0,
      m = 0;
    for (let i = 0; i < n; i++) {
      if (Math.min(G - 1, Math.floor((i / n) * G)) !== g) continue;
      const t = i / (n - 1),
        [x, y] = B(t),
        [X, Y] = B(t + 0.01),
        l = Math.hypot(X - x, Y - y) || 1,
        s = s0 + (s1 - s0) * t,
        o = (i % 2 ? 1 : -1) * s * 0.95,
        px = R(x - ((Y - y) / l) * o),
        py = R((y + ((X - x) / l) * o * 0.6) * 2);
      w += s;
      m++;
      d += d ? `m${px - ox}${py - oy < 0 ? '' : ' '}${py - oy}z` : `M${px} ${py}z`;
      ox = px;
      oy = py;
    }
    o += `<path stroke-width="${r1((w / m) * 2)}" d="${d}"/>`;
  }
  return `<g class="zl y${c}" transform="scale(1 .5)">${o}</g>`;
};
export const grass = (x, y, h, n, s, c = 'k', c2 = 'cs') => {
  const k = rnd(s);
  let d = '',
    e = '';
  for (let i = 0; i < n; i++) {
    const a = (i / (n - 1)) * 1.15 - 0.32 + (k() - 0.5) * 0.3,
      l = h * (0.45 + k() * 0.6),
      bx = x + (i / (n - 1) - 0.5) * h * 0.5 + k() * 2,
      X = bx + Math.sin(a) * l,
      Y = y - Math.cos(a) * l;
    d += `M${P1(bx, y)}Q${P1(bx + Math.sin(a * 0.3) * l * 0.6, y - l * 0.6)} ${P1(X, Y)}`;
    if (i % 2) e += `M${P1(X, Y)}l${P1(Math.sin(a) * h * 0.13, -Math.cos(a) * h * 0.13)}`;
  }
  return line(c, d, 1.3, 0.8) + line(c2, e, 2.2);
};
export const line = (c, d, w, o = 1, x = '') =>
  `<path class="zl y${c}" stroke-width="${w}"${o < 1 ? ` opacity="${o}"` : ''}${x && ' ' + x} d="${/^[-MLCQZ\d. ]+$/.test(d) ? rel(d, 1) : d}"/>`;
/* a lens of bare ice or blown snow on water, seen flat */
export const flat = (l, c, o = 1) =>
  path(
    c,
    l
      .map(([x, y, w, h = w * 0.022]) => `M${x} ${y}q${R(w * 0.3)} ${-r1(h * 1.7)} ${w} 0-${R(w * 0.6)} ${r1(h * 1.7)}-${w} 0`)
      .join(''),
    o < 1 ? `opacity="${o}"` : '',
  );
/* an uneven round shape */
export const blob = (x, y, w, h, s, j = 0.08, n = 7) => {
  const k = rnd(s);
  return rel(
    flow(
      [...Array(n)].map((_, i) => {
        const a = (i / n) * Math.PI * 2,
          f = 1 - j + 2 * j * k();
        return [x + ((Math.cos(a) * w) / 2) * f, y + ((Math.sin(a) * h) / 2) * f];
      }),
    ),
    w > 60 ? 0 : 1,
  );
};
/* light that falls on snow or water */
export const glow = (x, y, w, h, n, o) => `<ellipse class="zr${n}" cx="${x}" cy="${y}" rx="${w}" ry="${h}" opacity="${o}"/>`;
/* the edge of a terrace: snow down to a soft lip; under it groups of basalt columns [x0,x1,length], that dissolve into the air below */
const at = (p, x) => {
  for (let i = 0; i < p.length - 1; i++)
    if (x <= p[i + 1][0]) {
      const t = (x - p[i][0]) / (p[i + 1][0] - p[i][0]);
      return p[i][1] + (p[i + 1][1] - p[i][1]) * t * t * (3 - 2 * t);
    }
  return p.at(-1)[1];
};
/* one group of columns, 200 wide and 100 long, hanging from y=0; it is hung up in different sizes */
export const columns = (s, a, b) => {
  const q = rnd(s);
  let A = '',
    B = '',
    C = '',
    x = 0;
  while (x < 200) {
    const w = 9 + q() * 9,
      t = (x + w / 2) / 200,
      l = 100 * Math.max(0.12, Math.sin(Math.PI * Math.min(1, t))) ** 0.55 * (0.5 + q() * 0.5),
      m = w * (0.5 + q() * 0.2);
    A += `M${P0(x, -8)}L${P0(x, l - 2)}L${P0(x + m * 0.5, l + 1)}L${P0(x + m, l)}L${P0(x + m, -8)}Z`;
    B += `M${P0(x + m, -8)}L${P0(x + m, l)}L${P0(x + w - 1, l - 3)}L${P0(x + w - 1, -8)}Z`;
    if (q() > 0.4) {
      const c = l * (0.2 + q() * 0.5);
      C += `M${P0(x, c)}L${P0(x + m, c + 2)}`;
    }
    x += w;
  }
  const [d1, f1] = grad(0, 96, [
      [0, a],
      [0.4, a, 0.8],
      [1, a, 0],
    ]),
    [d2, f2] = grad(0, 96, [
      [0, b],
      [0.4, b, 0.75],
      [1, b, 0],
    ]);
  return d1 + d2 + path(f1, A) + path(f2, B) + line(b, C, 1, 0.35);
};
export const basalt = (lip, groups) =>
  groups
    .map(
      ([x0, x1, h, f]) =>
        `<use href="#basalt" transform="translate(${f ? x1 : x0} ${R(at(lip, (x0 + x1) / 2))})scale(${f ? -1 : 1}${f ? ' ' : ' '}1)scale(${r1(((x1 - x0) / 200) * 100) / 100} ${r1(h) / 100})"/>`,
    )
    .join('');
export const icicles = (lip, l, c) =>
  path(
    c,
    l
      .map(([x, h, w = 3.4]) => {
        const y = at(lip, x);
        return `M${P1(x - w, y - 6)}L${P1(x + w, y - 6)}Q${P1(x + w * 0.35, y + h * 0.3)} ${P1(x, y + h)}Q${P1(x - w * 0.35, y + h * 0.3)} ${P1(x - w, y - 6)}Z`;
      })
      .join(''),
    '',
    1,
  );
/* a small house, seen from its gable: w wide, h to the eaves, d deep to the right; x,y its left foot */
export const house = (x, y, w, h, d, wall = 'N', win = [0.32, 0.3], c = 'c') => {
  const t = y - h,
    g = t - w * 0.62,
    m = x + w / 2;
  return (
    path('kk', `M${P1(x + w, y)}V${r1(t)}h${d}V${r1(y)}z`) +
    path(wall, `M${P1(x, y)}L${P1(x, t)}L${P1(m, g)}L${P1(x + w, t)}L${P1(x + w, y)}Z`, '', 1) +
    path('cs', `M${P1(m, g - 1.5)}L${P1(m + d, g - 1.5)}L${P1(x + w + d + 1.5, t + 1.5)}L${P1(x + w + 1, t + 1.5)}Z`, '', 1) +
    line(c, `M${P1(x - 1.2, t + 1)}L${P1(m, g - 1)}L${P1(x + w + 1.2, t + 1)}`, r1(Math.max(1.6, w * 0.16))) +
    path('o', `M${P1(x + w * win[0], y - h * 0.35)}v${r1(-h * 0.42)}h${r1(w * win[1])}v${r1(h * 0.42)}z`)
  );
};
/* the hut by the lake: turf roof under snow */
export const hut = (x, y, s, two) =>
  `<g transform="translate(${x} ${y})scale(${s})">` +
  path('N', 'M-15 1V-11L-6-20 3-11V1Z') +
  path('kk', 'M3 1V-11L20-11V1Z') +
  path('c', 'M-19-9.500Q-7-25-6-23.500L15-23.500Q16-23 23-9.500Q15-8 4-9Q-2-17-6-19Q-9-17-15-8.500Q-18-8-19-9.500Z') +
  path('cs', 'M-6-23.500L15-23.500Q16-23 23-9.500Q15-8 4-9Q-1-17-6-23.500Z') +
  path('k', 'M8.500-28h4v6h-4z') +
  path('c', 'M7.500-29.500h6v2.500h-6z') +
  path('o', 'M-9-9h6v6h-6zM7-7.500h4.500v4.500h-4.500z' + (two ? 'M13.500-7.500h4v4.500h-4z' : '')) +
  '</g>';
export const boat = (x, y, s, f = 1) =>
  `<g transform="translate(${x} ${y})scale(${f * s} ${s})">` +
  path('k', 'M-17-6Q-15 1-10 1.500H11Q15 0 19-7.500 10-5.500 0-5.500T-17-6Z') +
  path('b', 'M-9-6v-7.500h11v7.500z') +
  path('cs', 'M-10.500-13h14l-1-2.500h-12z') +
  path('o', 'M-6.500-11.500h3v3h-3zM-1.500-11.500h2v3h-2z') +
  line('k', 'M7-6V-22M7-20L16-7', 1) +
  '</g>';
/* rising steam: two clouds that take turns; 100 wide, 100 high */
export const cloud = (c, v) => {
  const x = 50,
    y = 100,
    w = 100,
    h = 100,
    [d, f] = grad(0, 100, [
      [0, c, 0],
      [0.4, c, 0.2],
      [0.9, c, 0.4],
      [1, c, 0.12],
    ]),
    A = `M${P0(x - w * 0.12, y)}C${P0(x - w * 0.34, y - h * 0.2)} ${P0(x + w * 0.02, y - h * 0.3)} ${P0(x - w * 0.16, y - h * 0.52)}C${P0(x - w * 0.3, y - h * 0.72)} ${P0(x + w * 0.12, y - h * 0.78)} ${P0(x + w * 0.16, y - h)}C${P0(x + w * 0.44, y - h * 0.86)} ${P0(x + w * 0.5, y - h * 0.66)} ${P0(x + w * 0.3, y - h * 0.5)}C${P0(x + w * 0.14, y - h * 0.36)} ${P0(x + w * 0.34, y - h * 0.2)} ${P0(x + w * 0.14, y)}Z`,
    B = `M${P0(x - w * 0.16, y)}C${P0(x - w * 0.02, y - h * 0.18)} ${P0(x - w * 0.36, y - h * 0.32)} ${P0(x - w * 0.1, y - h * 0.5)}C${P0(x + w * 0.1, y - h * 0.64)} ${P0(x - w * 0.06, y - h * 0.8)} ${P0(x + w * 0.3, y - h * 0.94)}C${P0(x + w * 0.36, y - h * 0.74)} ${P0(x + w * 0.24, y - h * 0.62)} ${P0(x + w * 0.26, y - h * 0.44)}C${P0(x + w * 0.28, y - h * 0.28)} ${P0(x + w * 0.06, y - h * 0.2)} ${P0(x + w * 0.18, y)}Z`;
  return d + path(f, v ? B : A);
};
