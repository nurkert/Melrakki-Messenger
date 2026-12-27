// SPDX-License-Identifier: AGPL-3.0-or-later
import { TAIL } from './tail.js';

/* The last tail of the page: the same white brush as the first one, seen the other way round. There the light left the tail, here
   the four lanes come home into it: they bend over to its tip, become strands in the fur and fade towards the root. The tail hangs
   a little low before, rises to meet them and settles. Drawn as plain paths; FoxTail.Motion says how far the light has come. */
export const LAST = (() => {
  const { N, Q } = TAIL,
    mix = (a, b, k) => a + (b - a) * k,
    sat = (x) => (x < 0 ? 0 : x > 1 ? 1 : x),
    ss = (a, b, x) => {
      x = sat((x - a) / (b - a));
      return x * x * (3 - 2 * x);
    };
  const IN = [0.84, 0.9, 0.88, 0.8],
    OUT = [0.2, 0.13, 0.15, 0.22],
    AIR = 18,
    FUR = 26,
    n = AIR + FUR + 1,
    LAYER = [
      [4.4, 0.06],
      [3.6, 0.08],
      [2.9, 0.1],
      [2.3, 0.13],
      [1.75, 0.17],
      [1.35, 0.24],
      [1, 1],
    ],
    /* in the fur the colours of the page become light */ LIT = ['#3ddc97', '#22c3e6', '#5b8cff', '#b07cff'],
    f1 = (x) => x.toFixed(1);
  /* the empty picture: fur, strands, the shadow of the body. cast: a clip path in the shape of the body */
  const html = (id, cast) =>
    `<defs>${[1, 2, 3, 4].map((i) => `<linearGradient id="${id}l${i}" gradientUnits="userSpaceOnUse" x1="0" x2="0" y1="0" y2="1"><stop stop-color="var(--lane-${i})"/><stop offset=".28" stop-color="${LIT[i - 1]}"/><stop offset=".55" stop-color="${LIT[i - 1]}" stop-opacity=".8"/><stop offset="1" stop-color="${LIT[i - 1]}" stop-opacity="0"/></linearGradient>`).join('')}</defs>` +
    ['white', 'soft', 'deep'].map((c) => `<path fill="var(--fur-${c})"/>`).join('') +
    LAYER.map(([, o]) => [1, 2, 3, 4].map((i) => `<path fill="url(#${id}l${i})" opacity="${o}"/>`).join('')).join('') +
    `<g clip-path="url(#${cast})"><path fill="#1a264d" opacity=".2"/></g>`;
  /* x: middles of the lanes, y: where they stop being straight, w: their width, fox: where the drawing of the fox lies */
  function make({ x, y, w, fox }) {
    const { k } = fox,
      X = (u) => fox.x + u * k,
      Y = (u) => fox.y + u * k,
      o = new Float32Array(4 * (N + 1)),
      p = [0, 0],
      CX = x.map(() => new Float32Array(n)),
      CY = x.map(() => new Float32Array(n)),
      S = new Float32Array(n);
    const pose = (a) => {
      TAIL.sit(0, 0, 0);
      TAIL.spine(o, { speed: 0, tip: () => a * 0.5, was: (_, q) => q.fill(a) });
      for (let i = 0; i < 4; i++) {
        TAIL.on(o, IN[i], TAIL.strand(i, IN[i]) * 0.8, 0, p);
        const h = ((j) => o[4 * j + 2])(TAIL.row(IN[i])[0]),
          ex = X(p[0]),
          ey = Y(p[1]),
          l = ey - y,
          P = [
            [x[i], y],
            [x[i], y + l * 0.5],
            [ex + Math.cos(h) * l * 0.46, ey + Math.sin(h) * l * 0.46],
            [ex, ey],
          ];
        for (let j = 0; j <= AIR; j++) {
          const t = j / AIR,
            v = 1 - t;
          CX[i][j] = v * v * v * P[0][0] + 3 * v * v * t * P[1][0] + 3 * v * t * t * P[2][0] + t * t * t * P[3][0];
          CY[i][j] = v * v * v * P[0][1] + 3 * v * v * t * P[1][1] + 3 * v * t * t * P[2][1] + t * t * t * P[3][1];
        }
        for (let j = 1; j <= FUR; j++) {
          const q = mix(IN[i], OUT[i], j / FUR);
          TAIL.on(o, q, TAIL.strand(i, q) * mix(0.8, 1, ss(0, 0.3, j / FUR)), 0, p);
          CX[i][AIR + j] = X(p[0]);
          CY[i][AIR + j] = Y(p[1]);
        }
        /* where air and fur meet the way is rounded off */
        for (let r = 0; r < 14; r++)
          for (const C of [CX[i], CY[i]]) {
            let a = C[0];
            for (let j = 1; j < n - 1; j++) {
              const b = C[j];
              C[j] = mix(b, (a + 2 * b + C[j + 1]) / 4, ss(3, 11, j));
              a = b;
            }
          }
      }
    };
    pose(0);
    const mid = [...Array(n)].map((_, j) => ({ x: (CX[1][j] + CX[2][j]) / 2, y: (CY[1][j] + CY[2][j]) / 2 })),
      L = [0];
    for (let j = 1; j < n; j++) L.push(L[j - 1] + Math.hypot(mid[j].x - mid[j - 1].x, mid[j].y - mid[j - 1].y));
    const len = L[n - 1];
    /* the strands fade from the middle of the brush to its root */
    const top = TAIL.on(TAIL.rest, 1, 0),
      low = TAIL.on(TAIL.rest, 0.22, 0.4);
    const shape = (f) => {
      let s = '',
        e = '';
      for (let j = 0; j <= N; j++) {
        const [u, v] = f(Q[j]);
        TAIL.on(o, Q[j], u, 0, p);
        s += (s ? 'L' : 'M') + f1(X(p[0])) + ' ' + f1(Y(p[1]));
        TAIL.on(o, Q[j], v, 0, p);
        e = 'L' + f1(X(p[0])) + ' ' + f1(Y(p[1])) + e;
      }
      return s + e + 'Z';
    };
    const some = (f, a, b) => {
      let s = '',
        e = '';
      for (let j = 0; j <= 24; j++) {
        const q = mix(a, b, j / 24),
          [u, v] = f(q);
        TAIL.on(o, q, Math.max(-1, Math.min(1, u)), 0, p);
        s += (s ? 'L' : 'M') + f1(X(p[0])) + ' ' + f1(Y(p[1]));
        TAIL.on(o, q, Math.max(-1, Math.min(1, v)), 0, p);
        e = 'L' + f1(X(p[0])) + ' ' + f1(Y(p[1])) + e;
      }
      return s + e + 'Z';
    };
    const tone = (d, T) =>
      shape((q) => [Math.min(1, TAIL.sweep(q, d)), 1]) +
      T.map((l) =>
        some(
          (q) => {
            const [c, h] = TAIL.lock(l, q);
            return [c - h, c + h];
          },
          l[0],
          l[1],
        ),
      ).join('');
    /* way 0 to 1: how far the light has come. sag: the weight of what arrives */
    const draw = (way, over = 0, sag = 0) => {
      pose(11 * (1 - ss(0.05, 0.8, way)) - Math.max(-9, Math.min(9, sag / (k / 0.42 || 1))) * 1.1);
      const d = shape(() => [-1, 1]),
        out = [d, tone(0, TAIL.SOFT), tone(1, TAIL.DEEP)];
      for (const [g] of LAYER)
        for (let i = 0; i < 4; i++) {
          const front = way * (len * 1.12) - [0, 0.05, 0.02, 0.07][i] * len * (way < 1 ? 1 : 0),
            cap = w * (0.5 + 2.1 * ss(0.1, 0.6, way));
          if (front <= 1) {
            out.push('');
            continue;
          }
          let s = '',
            e = '';
          const put = (j, f, z) => {
            const J = Math.min(n - 1, j + 1),
              a = Math.max(0, j - 1),
              cx = mix(CX[i][j], CX[i][J], f),
              cy = mix(CY[i][j], CY[i][J], f),
              dx = z <= 0 ? 0 : mix(CX[i][J] - CX[i][a], CX[i][Math.min(n - 1, j + 2)] - CX[i][j], f),
              dy = mix(CY[i][J] - CY[i][a], CY[i][Math.min(n - 1, j + 2)] - CY[i][j], f),
              l = Math.hypot(dx, dy) || 1,
              u = (j + f) / (n - 1),
              fur = ss((AIR - 7) / (n - 1), (AIR + 5) / (n - 1), u);
            if (g > 1 && fur <= 0) return;
            const q = mix(w / 2, 7.5 * k + w * 0.12, ss(0.02, 0.44, u)) * (1 - 0.8 * ss(0.55, 1, u)),
              h =
                g === 1
                  ? q * Math.sqrt(1 - (1 - sat((front - z) / cap)) ** 2)
                  : q * (1 + (g - 1) * fur) * fur * sat((front - z) / (cap * 3));
            s += (s ? 'L' : 'M') + f1(cx - (dy / l) * h) + ' ' + f1(cy + (dx / l) * h);
            e = 'L' + f1(cx + (dy / l) * h) + ' ' + f1(cy - (dx / l) * h) + e;
          };
          let j = 0;
          for (; j < n && L[j] < front - cap; j++) put(j, 0, L[j]);
          /* the round end */ if (j < n)
            for (let c = 0, m = Math.max(0, j - 1); c <= 8; c++) {
              const z = Math.min(len, Math.max(0, front - cap * (1 - Math.sin((c * Math.PI) / 16))));
              while (m < n - 2 && L[m + 1] < z) m++;
              put(m, (z - L[m]) / (L[m + 1] - L[m]), z);
            }
          out.push(s ? s + e + 'Z' : '');
        }
      out.push(d);
      return out;
    };
    return { draw, len, k, mid, y0: y, fade: [Y(top[1]), Y(low[1])] };
  }
  /* where the lanes stop being straight: high enough to come over to the tip in peace */
  const startY = (fox, x, w) => {
    const t = TAIL.on(TAIL.rest, 1, 0);
    return Math.round(
      fox.y + t[1] * fox.k - Math.max(Math.abs((x[0] + x[3]) / 2 - fox.x - t[0] * fox.k) * 1.5 + 40, 150 * fox.k + 50),
    );
  };
  return { html, make, startY };
})();
