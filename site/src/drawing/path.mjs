// SPDX-License-Identifier: AGPL-3.0-or-later
/* The same line in fewer letters: steps instead of places, no needless spaces, s where a curve goes on smoothly. Shapes stay as they are, to a tenth of a unit. */
const N = { M: 2, L: 2, H: 1, V: 1, C: 6, S: 4, Q: 4, T: 2, A: 7, Z: 0 },
  r = (v, p) => Math.round(v * p) / p,
  num = (v) => String(v === 0 ? 0 : v).replace(/^(-?)0\./, '$1.');
const tight = (o, s) => (s[0] === '-' || (s[0] === '.' && /\.\d+$/.test(o)) ? '' : ' '),
  join = (a) => a.map(num).reduce((o, s) => (o ? o + tight(o, s) + s : s), '');
export const pack = (d, p = 10) => {
  const T = d.match(/[a-zA-Z]|-?(?:\d+\.?\d*|\.\d+)(?:e-?\d+)?/g);
  let i = 0,
    c = '',
    x = 0,
    y = 0,
    X = 0,
    Y = 0,
    cx = 0,
    cy = 0,
    o = '',
    last = '';
  const put = (k, a) => {
    const t = join(a);
    if ((k === last && k !== 'm') || (k === 'l' && last === 'm')) o += tight(o, t) + t;
    else {
      o += k + t;
      last = k;
    }
  };
  while (i < T.length) {
    if (/[a-zA-Z]/.test(T[i])) c = T[i++];
    else if (c === 'M') c = 'L';
    else if (c === 'm') c = 'l';
    const U = c.toUpperCase(),
      rel = c !== U,
      n = N[U];
    if (U === 'Z') {
      o += 'z';
      last = 'z';
      x = cx = X;
      y = cy = Y;
      continue;
    }
    const a = T.slice(i, i + n).map(Number);
    i += n;
    let P;
    if (U === 'H') P = [a[0] + (rel ? x : 0), y];
    else if (U === 'V') P = [x, a[0] + (rel ? y : 0)];
    else if (U === 'A') P = [a[5] + (rel ? x : 0), a[6] + (rel ? y : 0)];
    else P = a.map((v, k) => v + (rel ? (k % 2 ? y : x) : 0));
    P = P.map((v) => r(v, p));
    const ex = P.at(-2),
      ey = P.at(-1),
      R = P.map((v, k) => r(v - (k % 2 ? y : x), p)),
      dx = r(ex - x, p),
      dy = r(ey - y, p);
    if (U === 'M') {
      put('m', [dx, dy]);
      X = ex;
      Y = ey;
    } else if (U === 'L' || U === 'H' || U === 'V') {
      if (!dy) put('h', [dx]);
      else if (!dx) put('v', [dy]);
      else put('l', [dx, dy]);
    } else if (U === 'A') {
      const s = join([r(a[0], p), r(a[1], p), a[2]]) + ' ' + a[3] + a[4] + num(dx) + tight(num(dx), num(dy)) + num(dy);
      o += (last === 'a' ? ' ' : 'a') + s;
      last = 'a';
    } else if (U === 'C') {
      const e = 0.35;
      if ((cx !== x || cy !== y) && Math.abs(P[0] - 2 * x + cx) < e && Math.abs(P[1] - 2 * y + cy) < e) put('s', R.slice(2));
      else put('c', R);
    } else put(U.toLowerCase(), R);
    if (U === 'C') {
      cx = P[2];
      cy = P[3];
    } else if (U === 'S') {
      cx = P[0];
      cy = P[1];
    } else {
      cx = ex;
      cy = ey;
    }
    x = ex;
    y = ey;
  }
  return o;
};
