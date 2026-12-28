// SPDX-License-Identifier: AGPL-3.0-or-later
/* The trees and the stone, in the way the fox is drawn: few large shapes, each with a side in the light and one in the shade.
   (0,0) is the foot of the thing, y grows downwards. */
let S = 5;
const seed = (s) => {
    S = s;
  },
  R = (a = 1, b = 0) => {
    S = (S * 16807) % 2147483647;
    return b + ((a - b) * S) / 2147483647;
  };
const f = (n, p = 1) => {
    const s = (Math.round(n * 10 ** p) / 10 ** p).toString().replace(/^(-?)0\./, '$1.');
    return s === '-0' ? '0' : s;
  },
  j = (a, p) => a.map((n) => f(n, p)).reduce((s, n) => s + (s && n[0] !== '-' ? ' ' : '') + n, '');
/* the same path in steps from the last point: a third shorter to write */
export const rel = (d, p = 1) => {
  let x = 0,
    y = 0,
    o = '',
    X = 0,
    Y = 0,
    last = '';
  const r = (v) => Math.round(v * 10 ** p) / 10 ** p;
  d.replace(/([MLCQZ])([^MLCQZ]*)/g, (_, c, a) => {
    const n = (a.match(/-?(?:\d+\.?\d*|\.\d+)/g) || []).map(Number);
    if (c === 'Z') {
      o += 'z';
      x = X;
      y = Y;
      last = '';
      return;
    }
    if (c === 'M') {
      o += 'M' + j(n, p);
      x = X = r(n[0]);
      y = Y = r(n[1]);
      last = '';
      return;
    }
    const w = { L: 2, C: 6, Q: 4 }[c];
    for (let i = 0; i < n.length; i += w) {
      const q = n.slice(i, i + w).map((v, k) => r(v - (k % 2 ? y : x))),
        t = j(q, p);
      if (q.every((v) => !v)) continue;
      o += (last === c ? (t[0] === '-' ? '' : ' ') : c.toLowerCase()) + t;
      last = c;
      x = r(x + q.at(-2));
      y = r(y + q.at(-1));
    }
  });
  return o;
};
/* a smooth curve through points; a limb: its middle line and its widths */
export const flow = (P, p = 1, shut = true, t = 0.17) => {
  const n = P.length,
    g = (i) => (shut ? P[(i + n) % n] : P[Math.max(0, Math.min(n - 1, i))]);
  let s = 'M' + j(P[0], p);
  for (let i = 0; i < (shut ? n : n - 1); i++) {
    const a = g(i - 1),
      b = g(i),
      c = g(i + 1),
      d = g(i + 2);
    s +=
      'C' +
      j([b[0] + (c[0] - a[0]) * t, b[1] + (c[1] - a[1]) * t, c[0] - (d[0] - b[0]) * t, c[1] - (d[1] - b[1]) * t, c[0], c[1]], p);
  }
  return s + (shut ? 'Z' : '');
};
const limb = (P, k = [1, 1]) => {
  const L = [],
    Q = [];
  P.forEach((a, i) => {
    const b = P[Math.max(0, i - 1)],
      c = P[Math.min(P.length - 1, i + 1)],
      dx = c[0] - b[0],
      dy = c[1] - b[1],
      l = Math.hypot(dx, dy) || 1,
      w = a[2] / 2;
    L.push([a[0] + (dy / l) * w * k[0], a[1] - (dx / l) * w * k[0]]);
    Q.unshift([a[0] - (dy / l) * w * k[1], a[1] + (dx / l) * w * k[1]]);
  });
  return flow([...L, ...Q]);
};

/* ---- the birch, 300 high: a pale trunk, limbs that strive upwards, and on them the snow of a still night in cushions ---- */
const T = [
  [0, 5, 19],
  [-3, -34, 13.5],
  [2, -84, 11.5],
  [-4, -136, 9],
  [3, -186, 7],
  [-1, -232, 4.6],
  [4, -268, 2.6],
  [6, -292, 1],
];
const LIMBS = [
  [
    [0, -70, 9],
    [-20, -92, 6.5],
    [-42, -118, 4],
    [-62, -126, 1.6],
  ],
  [
    [0, -92, 9],
    [24, -116, 6.5],
    [42, -142, 4],
    [58, -160, 1.6],
  ],
  [
    [-3, -126, 7],
    [-20, -150, 5],
    [-34, -172, 3],
    [-40, -190, 1.2],
  ],
  [
    [2, -156, 6],
    [18, -180, 4.2],
    [30, -206, 2.8],
    [34, -220, 1],
  ],
  [
    [1, -52, 6],
    [20, -68, 4.4],
    [38, -92, 3],
    [52, -106, 1.2],
  ],
];
/* a mass of twigs full of frost and snow: round above, hanging in soft tips below; [x,y,half width,half height,seed,slope] */
const lobe = (x, y, w, h, s, t = 0) => {
  seed(s);
  const at = (u, v) => [x + u * w, y + v * h + u * w * t],
    top = [
      at(-1.02, 0.22),
      at(-0.9, -0.34 - R(0.1)),
      at(-0.5, -0.84 - R(0.1)),
      at(0.02, -1.04),
      at(0.5, -0.82 - R(0.1)),
      at(0.9, -0.32 - R(0.1)),
      at(1.02, 0.26),
    ],
    low = [
      at(0.82, 0.62 + R(0.2)),
      at(0.62, 0.36),
      at(0.3, 0.7 + R(0.3)),
      at(0.04, 0.4),
      at(-0.3, 0.62 + R(0.36)),
      at(-0.6, 0.34),
      at(-0.84, 0.6 + R(0.2)),
    ];
  return {
    all: flow([...top, ...low]),
    b: flow([
      at(0.02, -1.04),
      ...top.slice(4),
      ...low.slice(0, 3),
      at(0.16, 0.4),
      at(0.36, 0.06),
      at(0.16, -0.26),
      at(0.26, -0.62),
    ]),
  };
};
const LOBES = [
  [-54, -122, 29, 18, 3, -0.16],
  [50, -108, 24, 14, 11, 0.12],
  [-12, -146, 24, 15, 15, 0],
  [56, -152, 32, 21, 7, 0.14],
  [-44, -168, 34, 22, 4, -0.12],
  [30, -198, 35, 23, 5, 0.1],
  [-22, -222, 29, 21, 6, -0.12],
  [14, -250, 23, 19, 12, 0.12],
  [2, -276, 17, 19, 9, 0],
];
const cat = (a) => a.join('');
export const birch = () => {
  const L = LOBES.map((p) => lobe(...p));
  let marks = '';
  for (const [x, y, w] of [
    [-8, -22, 9],
    [4, -44, -7],
    [-5, -66, 6],
    [7, -92, -6],
    [-6, -118, 6],
  ])
    marks += `M${x} ${y}h${w}`;
  return {
    wood: rel(cat(LIMBS.map((l) => limb(l)))),
    trunk: rel(limb(T)),
    shade: rel(limb(T, [-0.05, 1])),
    marks,
    rim: rel(cat(LIMBS.slice(0, 5).map((l) => limb(l.map((p, i) => [p[0], p[1] - p[2] * 0.35, p[2] * (i % 3 ? 0.5 : 0.1)]))))),
    lobes: L.map((o) => [rel(o.all), rel(o.b)]),
  };
};

/* ---- a fir under snow, 100 high: tiers like bells, below each a narrow dark edge of needles ---- */
export const fir = (s = 27, h = 100, w = 30, n = 5) => {
  seed(s);
  const T = [];
  let yy = -h;
  for (let i = 0; i < n; i++) {
    const u = (i + 1) / n,
      g = ((h * (0.62 + (0.76 * (i + 0.5)) / n)) / n) * (0.92 + R(0.16)) * 0.97;
    yy += g;
    const hw = w * (0.17 + 0.83 * u) * (0.92 + R(0.16));
    T.push({ y: Math.min(yy, -h * 0.04), l: hw * (0.88 + R(0.24)), r: hw * (0.88 + R(0.24)), g });
  }
  let dark = '',
    a = '',
    b = '';
  T.forEach((t, i) => {
    const up = T[i - 1],
      g = t.g,
      ty = i ? up.y - g * 0.3 : -h,
      ul = i ? up.l * 0.5 : 0.6,
      ur = i ? up.r * 0.5 : 0.6,
      m = t.r * (0.06 + R(0.2)),
      H = t.y - ty,
      W = (u, d) => [(u < 0 ? t.l : t.r) * u, t.y + g * (0.17 * Math.cos(u * 1.5) + d)];
    dark += flow([
      [-ul, ty],
      [-t.l * 0.7, ty + H * 0.62],
      [-t.l, t.y + g * 0.04],
      W(-0.6, 0.22),
      W(-0.2, 0.1),
      W(0.25, 0.24),
      W(0.62, 0.12),
      [t.r, t.y + g * 0.04],
      [t.r * 0.7, ty + H * 0.62],
      [ur, ty],
    ]);
    const spine = [
      [0, ty],
      [m * 0.6, ty + H * 0.5],
      [m, t.y + g * 0.04],
    ];
    a += flow([
      ...spine,
      W(-0.24, -0.12),
      W(-0.5, 0.02),
      W(-0.72, -0.1),
      W(-0.97, -0.03),
      [-t.l * 0.68, ty + H * 0.6],
      [-ul * 0.9, ty + g * 0.03],
    ]);
    b += flow([
      spine[0],
      [ur * 0.9, ty + g * 0.03],
      [t.r * 0.68, ty + H * 0.6],
      W(0.97, -0.03),
      W(0.7, -0.1),
      W(0.44, 0.02),
      spine[2],
      spine[1],
    ]);
  });
  return { dark: rel('M-3 -10L-3 2L3 2L3 -10Z' + dark), a: rel(a), b: rel(b) };
};
/* the hem of a forest, far away */
export const hem = (n, s) => {
  seed(s);
  let d = '',
    x = 0;
  for (let i = 0; i < n; i++) {
    const h = 9 + R(10) * Math.sin(((i + 0.7) / n) * 3.1) + 2,
      w = h * 0.21;
    d += `M${f(x - w)} 0l${f(w)}${f(-h)} ${f(w)} ${f(h)}z`;
    x += w * (1.1 + R(1.1));
  }
  return d;
};

/* ---- the stone in front, 112 wide ---- */
export const STONE = {
  d: 'M-52 5Q-52-10-46-16L-38-28Q-34-32-26-34L-8-40 14-35Q20-33 24-27L34-16 48-11Q56-8 58 5Q34 11 3 11 -40 11-52 5Z',
  face: 'M-2-34L18-34Q28-26 34-16L50-10Q58-6 58 5Q36 10 14 11 12-4 4-10Z',
  cap: rel(
    flow([
      [-51, -9],
      [-40, -29],
      [-20, -41],
      [2, -45],
      [21, -36],
      [35, -18],
      [53, -10],
      [44, -7],
      [32, -10],
      [20, -24],
      [9, -19],
      [-4, -30],
      [-20, -18],
      [-32, -22],
      [-42, -6],
    ]),
  ),
};
