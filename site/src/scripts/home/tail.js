// SPDX-License-Identifier: AGPL-3.0-or-later
/* The tail of the fox: one flexible spine with a width along it, in the units of the fox drawing. Outline, shade and strands
   are computed from it. q runs from the root behind the body (0) to the tip (1), v across from the inner side (-1) to the outer (1).
   The way it moves is a chain with weight: every joint follows the one before it a little later and swings a little past it. */
export const TAIL = (() => {
  const N = 64,
    LEN = 850,
    ROOT = [560, 842],
    RAD = Math.PI / 180,
    sat = (x) => (x < 0 ? 0 : x > 1 ? 1 : x),
    ss = (a, b, x) => {
      x = sat((x - a) / (b - a));
      return x * x * (3 - 2 * x);
    };
  /* smooth line through given points, without swinging past them */
  const line = (K) => {
    const n = K.length,
      d = K.slice(1).map((b, i) => (b[1] - K[i][1]) / (b[0] - K[i][0])),
      m = K.map((_, i) =>
        i && i < n - 1 ? (d[i - 1] * d[i] > 0 ? (2 * d[i - 1] * d[i]) / (d[i - 1] + d[i]) : 0) : i ? d[n - 2] : d[0],
      );
    return (x) => {
      let i = 0;
      while (i < n - 2 && x > K[i + 1][0]) i++;
      const h = K[i + 1][0] - K[i][0],
        t = sat((x - K[i][0]) / h),
        u = t * t,
        w = u * t;
      return K[i][1] * (2 * w - 3 * u + 1) + m[i] * h * (w - 2 * u + t) + K[i + 1][1] * (3 * u - 2 * w) + m[i + 1] * h * (w - u);
    };
  };
  /* the pose: heading along the way (0 right, -90 up), and half the thickness */
  const head = line([
      [0, 12],
      [0.12, 6],
      [0.26, -14],
      [0.42, -52],
      [0.56, -84],
      [0.7, -101],
      [0.82, -98],
      [1, -68],
    ]),
    thick = line([
      [0, 34],
      [0.1, 48],
      [0.22, 80],
      [0.38, 116],
      [0.52, 131],
      [0.66, 128],
      [0.8, 112],
      [0.92, 92],
      [1, 76],
    ]);
  const Q = Array.from({ length: N + 1 }, (_, j) => 1 - (1 - j / N) ** 1.75),
    even =
      (f, w = 0.11) =>
      (q) => {
        let a = 0,
          b = 0;
        for (let i = -6; i <= 6; i++) {
          const x = q + (i * w) / 4,
            g = Math.exp((-i * i) / 9);
          a += f(x) * g;
          b += g;
        }
        return a / b;
      },
    HEAD = Q.map(even(head)),
    fat = even(thick),
    WIDE = Q.map((q) => fat(q) * (q < 0.7 ? 1 : sat(1 - ((q - 0.7) / 0.3) ** 2.35) ** 0.6));
  /* how much of a turn arrives at each place: the root gives the direction, the tip has the way */
  const TURN = Q.map((q) => 0.16 + 1.02 * q ** 1.15),
    GAP = Q.map((q, j) => (j ? (q - Q[j - 1]) * LEN : 0)),
    CURL = Q.map((q) => ss(0.45, 1, q) * q);

  /* ---- the chain ---- */
  const J = 7,
    FREQ = [30, 25, 21, 18.5, 16.5, 15, 13.5],
    DAMP = [0.85, 0.76, 0.68, 0.62, 0.56, 0.52, 0.48],
    HZ = 240,
    PAST = 300;
  /* turn: the joints; tip: a flick of the end alone; push: from pointer and page. past: the last second and a quarter, for all that trails behind */
  const chain = () => {
    const y = new Float64Array(J),
      s = new Float64Array(J),
      past = new Float32Array(PAST * (J + 1));
    let tip = 0,
      ts = 0,
      n = 0,
      acc = 0,
      kick = 0;
    const one = (D, F) => {
      const h = 1 / HZ;
      kick *= 1 - h * 7;
      for (let i = 0; i < J; i++) {
        const w = FREQ[i],
          to = i ? y[i - 1] : D + kick;
        s[i] += (w * w * (to - y[i]) - 2 * DAMP[i] * w * s[i]) * h;
      }
      for (let i = 0; i < J; i++) y[i] += s[i] * h;
      ts += (121 * (F - tip) - 2 * 0.42 * 11 * ts) * h;
      tip += ts * h;
      n = (n + 1) % PAST;
      past.set(y, n * (J + 1));
      past[n * (J + 1) + J] = tip;
    };
    return {
      step(dt, drive, flick) {
        acc += dt * HZ;
        const m = Math.floor(acc);
        acc -= m;
        for (let i = 0; i < m; i++) {
          const x = -(m - 1 - i) / HZ;
          one(drive(x), flick(x));
        }
      },
      push(v) {
        kick = Math.max(-60, Math.min(60, kick + v));
      },
      still() {
        y.fill(0);
        s.fill(0);
        past.fill(0);
        tip = ts = kick = acc = 0;
      },
      get speed() {
        return s[J - 1];
      },
      get busy() {
        return Math.abs(s[J - 1]) + Math.abs(ts);
      },
      /* the joints ago seconds back, into o */
      was(ago, o) {
        const a = Math.min(PAST - 2, ago * HZ),
          k = a | 0,
          f = a - k,
          A = ((n - k + PAST) % PAST) * (J + 1),
          B = ((n - k - 1 + PAST) % PAST) * (J + 1);
        for (let i = 0; i < J; i++) o[i] = past[A + i] * (1 - f) + past[B + i] * f;
        return o;
      },
      tip(ago) {
        const k = Math.min(PAST - 1, Math.round(ago * HZ));
        return past[((n - k + PAST) % PAST) * (J + 1) + J];
      },
    };
  };

  /* a spline through the joints: the bend has no corners either. How much each row takes from which joints */
  const SI = new Uint8Array(4 * (N + 1)),
    SW = new Float32Array(4 * (N + 1)),
    Y = new Float32Array(J);
  Q.forEach((q, j) => {
    const x = Math.min(J - 1.001, q * (J - 1)),
      i = x | 0,
      g = x - i,
      h = 1 - g;
    [h * h * h, 3 * g * g * g - 6 * g * g + 4, -3 * g * g * g + 3 * g * g + 3 * g + 1, g * g * g].forEach((w, c) => {
      SI[4 * j + c] = Math.max(0, Math.min(J - 1, i + c - 1));
      SW[4 * j + c] = (w / 6) * TURN[j] * RAD;
    });
  });
  /* the turn at row j, from joints y */
  const turn = (y, j) => (
    (j *= 4),
    y[SI[j]] * SW[j] + y[SI[j + 1]] * SW[j + 1] + y[SI[j + 2]] * SW[j + 2] + y[SI[j + 3]] * SW[j + 3]
  );
  /* ---- the shape ---- */
  /* spine: x y, heading, half thickness, for every row. c: a chain or nothing for the pose at rest; ago: that long ago */
  /* sit: how far the body has carried the root away, and turned it (degrees) */
  let BX = 0,
    BY = 0,
    BA = 0;
  const sit = (x, y, a) => {
    BX = x;
    BY = y;
    BA = a;
  };
  const spine = (o, c, ago = 0) => {
    const ta = c ? BA * RAD : 0;
    let x = ROOT[0] + (c ? BX - ta * 42 : 0),
      y = ROOT[1] + (c ? BY - ta * 30 : 0),
      l = 0;
    /* it stretches a little when it is thrown and keeps its volume */ const long = c
        ? 1 + 0.05 * Math.min(1, Math.abs(c.speed) / 260)
        : 1,
      F = c ? c.tip(ago) * RAD : 0,
      thin = 1 / Math.sqrt(long);
    if (c) c.was(ago, Y);
    for (let j = 0; j <= N; j++) {
      const a = HEAD[j] * RAD + ta * (1 - Q[j]) + (c ? turn(Y, j) + F * CURL[j] : 0);
      if (j) {
        const m = (a + l) / 2,
          d = GAP[j] * long;
        x += Math.cos(m) * d;
        y += Math.sin(m) * d;
      }
      l = a;
      o[4 * j] = x;
      o[4 * j + 1] = y;
      o[4 * j + 2] = a;
      o[4 * j + 3] = WIDE[j] * thin;
    }
    return o;
  };
  const rest = spine(new Float32Array(4 * (N + 1)));
  const row = (q) => {
    q = sat(q);
    const u = (1 - (1 - q) ** (1 / 1.75)) * N,
      a = Math.min(N - 1, u | 0);
    return [a, (q - Q[a]) / (Q[a + 1] - Q[a])];
  };
  /* the place q, v on a spine; v outside -1..1 lies beside the tail, b units further out */
  const on = (o, q, v, b = 0, r = [0, 0]) => {
    const [a, f] = row(q),
      i = 4 * a,
      m = (x) => o[i + x] + (o[i + 4 + x] - o[i + x]) * f,
      h = m(2),
      w = v * m(3) + b;
    r[0] = m(0) - Math.sin(h) * w;
    r[1] = m(1) + Math.cos(h) * w;
    return r;
  };
  /* The shades of the fur, few and large like those of the body. Two sweeps along the outer side, and in front of each some soft
   locks that run out in a point: [from q, to q, middle there, middle here, half width]. The light draws the same numbers. */
  const SOFT = [
      [0.1, 0.6, 0.36, -0.2, 0.3],
      [0.42, 0.87, 0.5, 0.12, 0.3],
    ],
    DEEP = [[0.18, 0.66, 0.74, 0.34, 0.26]],
    sweep = (q, k) => (k ? 0.5 + 0.62 * ss(0.4, 0.8, q) : 0.14 + 0.95 * ss(0.52, 0.97, q));
  const lock = ([a, b, m, n, w], q) => {
    const x = sat((q - a) / (b - a)),
      c = m + (n - m) * x * x;
    return [c, w * Math.sin(Math.PI * Math.min(1, 0.16 + 0.84 * x) ** 1.25) ** 0.9 * (1 - x * 0.25)];
  };
  /* the four strands in the fur: the inner one green, the outer one violet */
  const LANE = [-0.6, -0.2, 0.2, 0.6],
    strand = (i, q) => LANE[i] * (0.45 + 0.55 * ss(0.08, 0.55, q)) + 0.055 * Math.sin(q * 8.5 + i * 1.9);
  /* the same as on() for a row and fraction already known */
  const put = (o, a, f, w, r) => {
    const i = 4 * a,
      h = o[i + 2] + (o[i + 6] - o[i + 2]) * f;
    w *= o[i + 3] + (o[i + 7] - o[i + 3]) * f;
    r[0] = o[i] + (o[i + 4] - o[i]) * f - Math.sin(h) * w;
    r[1] = o[i + 1] + (o[i + 5] - o[i + 1]) * f + Math.cos(h) * w;
    return r;
  };
  /* the picture for the first moment, before any light is computed */
  const outline = (o, f = () => -1, g = () => 1, a = 0, b = 1) => {
    let s = '',
      e = '';
    for (let j = 0; j <= N; j++) {
      const q = Q[j];
      if (q < a || q > b) continue;
      const u = on(o, q, Math.max(-1, Math.min(1, f(q)))),
        w = on(o, q, Math.max(-1, Math.min(1, g(q))));
      s += (s ? 'L' : 'M') + u.map((x) => x.toFixed(1)).join(' ');
      e = 'L' + w.map((x) => x.toFixed(1)).join(' ') + e;
    }
    return s + e + 'Z';
  };
  const svg = () => {
    const one = (c, k, L) =>
      `<path fill="var(--fur-${c})" d="${
        outline(rest, (q) => sweep(q, k)) +
        L.map((l) =>
          outline(
            rest,
            (q) => lock(l, q)[0] - lock(l, q)[1],
            (q) => lock(l, q)[0] + lock(l, q)[1],
            l[0],
            l[1],
          ),
        ).join('')
      }"/>`;
    return `<path fill="var(--fur-white)" d="${outline(rest)}"/>` + one('soft', 0, SOFT) + one('deep', 1, DEEP);
  };
  return { sit, sweep, lock, N, LEN, Q, put, turn, SOFT, DEEP, LANE, chain, spine, rest, on, row, strand, outline, svg, HZ };
})();
