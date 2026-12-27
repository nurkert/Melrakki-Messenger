// SPDX-License-Identifier: AGPL-3.0-or-later
import { $ } from './dom.js';

/* The fox: a small actor. Every part hangs on a spring and only its goal is set, so whatever it does can be interrupted at any
   moment and still looks like one movement. The eyes go first, the head follows, ears and chest fur come after.
   step(dt,see) moves time, draw() writes only what changed. warp(x,y) and root() say where a place of the body is right now. */
export const pup = (() => {
  const mix = (a, b, k) => a + (b - a) * k,
    sat = (x) => (x < 0 ? 0 : x > 1 ? 1 : x),
    ss = (a, b, x) => {
      x = sat((x - a) / (b - a));
      return x * x * (3 - 2 * x);
    },
    hump = (x, a, b, c, d) => ss(a, b, x) * (1 - ss(c, d, x)),
    RAD = Math.PI / 180;
  const el = $('#fox1'),
    q = (s) => el.querySelector(s),
    all1 = (s) => [...el.querySelectorAll(s)];

  /* ---------- springs: [speed, damping]; damping under 1 swings on a little ---------- */
  const KIND = {
      hx: [6.4, 0.86],
      hy: [6.4, 0.84],
      roll: [5.2, 0.74],
      rise: [6, 0.8],
      ex: [25, 0.95],
      ey: [25, 0.95],
      lean: [4.2, 0.86],
      lift: [8.5, 0.88],
      proud: [4.4, 0.76],
      low: [15, 0.8],
      squint: [7, 1],
      shut: [10, 1],
      e0: [21, 0.42],
      e1: [21, 0.42],
      t0: [12, 0.7],
      t1: [12, 0.7],
      flat: [14, 0.75],
      bx: [10, 0.3],
      by: [11, 0.34],
      press: [13, 0.5],
    },
    N = Object.keys(KIND),
    SLOW = { roll: 1.5, e0: 3, e1: 3, bx: 4, by: 4, lift: 0.1, shut: 0.1, squint: 0.15 },
    S = {},
    V = {},
    g = {};
  const wild = (n, v) => {
    V[n] += v;
  };
  let rnd = Math.random,
    clock,
    phase,
    pace,
    deep,
    ax,
    ay,
    src,
    want,
    since,
    blinks,
    blinkAt,
    ev,
    evAt,
    lastLift,
    flickAt,
    liked,
    mouse = [0, 0, -99],
    was,
    n0;
  function calmDown() {
    for (const n of N) S[n] = V[n] = g[n] = 0;
    clock = 0;
    phase = 0;
    pace = 1 / 3.9;
    deep = 1;
    ax = ay = 0;
    src = want = 'you';
    since = 0;
    blinks = [];
    blinkAt = 1.8 + 2 * rnd();
    ev = null;
    evAt = 3.5 + 3 * rnd();
    lastLift = -12;
    flickAt = 2.5 + 3 * rnd();
    liked = -1;
    was = 0;
    n0 = 0;
  }
  calmDown();

  /* ---------- what it does of its own accord; f gets the seconds since the start and adds to the goals ---------- */
  const DO = {
    glance: {
      w: 3,
      go() {
        const p = [
            [-0.35, -0.95],
            [-0.85, -0.55],
            [0.75, -0.55],
            [-0.95, 0.45],
            [0.55, -0.95],
            [-0.2, 0.55],
          ][(rnd() * 6) | 0],
          d = 1.5 + 1.9 * rnd();
        return { d, look: p };
      },
    },
    nod: {
      w: 1.6,
      go() {
        const s = rnd() < 0.5 ? -1 : 1;
        return {
          d: 2.6,
          f: (a) => {
            g.roll += s * 7 * hump(a, 0, 0.4, 1.9, 2.6);
            g['t' + (s < 0 ? 0 : 1)] += 0.5 * hump(a, 0.1, 0.4, 1.6, 2.4);
          },
        };
      },
    },
    shift: {
      w: 2.2,
      go() {
        const s = rnd() < 0.5 ? -1 : 1;
        return {
          d: 5.2,
          f: (a) => {
            g.lean += s * 0.8 * hump(a, 0, 0.8, 3.8, 5.2);
            g.roll -= s * 2 * hump(a, 0.2, 0.9, 3.6, 5);
          },
        };
      },
    },
    sniff: {
      w: 1.5,
      go() {
        return { d: 1.7, look: [0.1, -0.42], sniff: 1 };
      },
    },
    content: {
      w: 1.4,
      go() {
        return {
          d: 2.9,
          f: (a) => {
            g.squint += hump(a, 0, 0.4, 2.3, 2.9);
            g.shut += hump(a, 0.35, 0.8, 1.6, 2.2);
            g.rise -= 0.35 * hump(a, 0.3, 1, 1.8, 2.8);
          },
        };
      },
    },
    /* the weight goes over first, then the paw is light, comes up, hangs for a moment and is set down again */
    paw: {
      w: 0,
      go() {
        return {
          d: 4.6,
          look: [-0.25, 0.6],
          f: (a) => {
            g.lean += 1.15 * hump(a, 0, 0.65, 3, 4.4);
            g.lift += hump(a, 0.55, 1, 2.2, 2.6);
            g.roll -= 3 * hump(a, 0.4, 1, 2.6, 3.6);
          },
        };
      },
    },
  };
  function next() {
    let pick = 'glance';
    if (clock - lastLift > 34 && rnd() < 0.55) {
      pick = 'paw';
      lastLift = clock;
    } else {
      let r = rnd() * 9.7;
      for (const k in DO)
        if ((r -= DO[k].w) < 0) {
          pick = k;
          break;
        }
    }
    ev = { ...DO[pick].go(), at: clock, k: pick };
    evAt = clock + ev.d + 3.5 + 6.5 * rnd();
  }
  const blink = (at, slow = 1) => blinks.push([at, slow]),
    lid = (a) => (a < 0 ? 0 : a < 0.075 ? ss(0, 0.075, a) : a < 0.115 ? 1 : 1 - ss(0.115, 0.31, a));
  /* an ear flicks: one short push, the spring does the rest */
  const flick = (i, much = 1) => wild('e' + i, (i ? 1 : -1) * 520 * much);

  /* see: t seconds of the show (END: it is over), rest seconds since, spot() the place of the light, drop() [x,y,strength,number] or null, home: the light goes back. */
  function step(dt, see) {
    dt = Math.min(dt, 0.1);
    while (dt > 1e-5) {
      const h = Math.min(dt, 1 / 60);
      one(h, see);
      dt -= h;
    }
  }
  function one(dt, { t, END, rest, spot, drop, home, eye, far, land, note }) {
    clock += dt;
    since += dt;
    for (const n of N) g[n] = 0;
    const on = t < END,
      cross = (x) => was < x && t >= x;
    if (t < was) was = t;
    /* ---- what holds its attention ---- */
    let to = null,
      name = 'you',
      P = null;
    const fresh = clock - mouse[2] < 5 && mouse[2] > 0;
    if (home) {
      P = spot;
      name = 'light';
    } else if (on && t > note && t < END - 0.75) {
      P = spot;
      name = t < land + 0.5 ? 'light' : 'drip';
    } else if (fresh) {
      P = mouse;
      name = 'mouse';
    } else if (!on && drop) {
      if (drop[3] !== n0) {
        n0 = drop[3];
        liked = rnd() < 0.62 ? n0 : -1;
        flick(0, 0.6);
      }
      if (liked === n0 && rest > 4) {
        P = drop;
        name = 'drop';
      }
    }
    if (!P && ev && ev.look && clock - ev.at < ev.d) {
      to = ev.look;
      name = 'own' + ev.at;
    }
    if (P) {
      const x = P[0] - eye[0],
        y = P[1] - eye[1],
        l = Math.hypot(x, y) || 1,
        f = Math.min(1, l / far);
      to = [(x / l) * f, (y / l) * f];
    }
    to ||= [0, 0];
    /* it takes a moment to notice, longer eyes than ears: the ear on that side turns first */
    if (name !== want) {
      want = name;
      since = 0;
      const i = to[0] < 0 ? 0 : 1;
      if (name !== 'you') wild('t' + i, 7);
    }
    if (src !== want && since > (on || home ? 0.09 : 0.16)) {
      src = want;
      const jump = Math.hypot(to[0] - ax, to[1] - ay);
      if (jump > 0.55 && rnd() < 0.6 && !on) blink(clock + 0.03);
    }
    if (src === want) {
      const k = 1 - Math.exp(-dt * (src === 'mouse' ? 9 : 12));
      ax += (to[0] - ax) * k;
      ay += (to[1] - ay) * k;
    }
    const some = src === 'you' ? 0 : 1;
    g.hx = ax * 0.86;
    g.hy = ay * 0.86;
    g.ex = 1.6 * (ax - S.hx) + 0.42 * ax;
    g.ey = 1.6 * (ay - S.hy) + 0.42 * ay;
    g.roll = ax * 3.4 + ax * ay * 2.2;
    g.lean = ax * 0.32;
    g.t0 = ax < 0 ? -ax * 0.55 : -ax * 0.35;
    g.t1 = ax > 0 ? ax * 0.55 : ax * 0.35;
    g.flat = some * Math.max(0, -ay) * 0.18;
    /* ---- the show ---- */
    if (on && !home) {
      const low = hump(t, 0.3, 0.72, 0.93, 1.05);
      g.low += low - 0.42 * hump(t, 1.03, 1.12, 1.25, 1.5);
      g.flat += 0.9 * low;
      g.squint += 0.45 * low;
      g.hy += 0.25 * low;
      /* the light has let go: chest out, chin up */
      const pr = hump(t, 1.25, 1.85, 3.1, 4.2);
      g.proud += pr;
      g.hy -= 0.62 * pr;
      g.rise += 0.9 * pr;
      g.squint += 0.18 * pr;
      g.t0 += 0.25 * pr;
      g.t1 -= 0.25 * pr;
      g.roll -= 3.5 * hump(t, note - 1.9, note - 1.4, note - 0.7, note - 0.1);
      if (cross(note - 0.55)) flick(1, 0.7);
      /* its own tail begins to shine: it turns right round to it */
      {
        const a = hump(t, note + 0.12, note + 0.6, 1.05, 1.5);
        g.hx += 0.42 * a;
        g.roll += 4.5 * a;
        g.rise += 0.35 * a;
      }
      g.lean += 0.55 * hump(t, 1.2, 1.7, 2.1, 3.1) - 0.75 * hump(t, 2.9, 3.9, 5.4, 7.4);
      for (const [x, s] of [
        [note - 1.15, 1],
        [note + 0.02, 1],
        [0.98, 1],
        [2.62, 1],
        [4.35, 1],
        [4.68, 1],
        [6.42, 1],
      ])
        if (cross(x)) blink(clock, s);
      if (cross(3.45)) flick(1);
      if (cross(5.3)) flick(0, 0.8);
    }
    /* contentment: at the end of the show and for a moment after it */
    {
      const a = t - (END - 0.72) + (on ? 0 : rest);
      if (!home && a > 0 && a < 3.6) {
        g.squint += hump(a, 0.1, 0.6, 2.6, 3.4);
        g.shut += hump(a, 0.55, 1.1, 1.9, 2.7);
        g.roll += 6.5 * hump(a, 0.1, 0.8, 2.4, 3.5);
        g.rise -= 0.4 * hump(a, 0.5, 1.2, 2, 3.2);
        g.proud += 0.4 * hump(a, 0.2, 1, 2.4, 3.6);
        evAt = Math.max(evAt, clock + 3.2);
        blinkAt = Math.max(blinkAt, clock + 1.6);
      }
    }
    /* ---- long calm, now and then something small ---- */
    if (!on && !home) {
      if (ev && clock - ev.at > ev.d) ev = null;
      if (ev && src !== 'mouse') {
        const a = clock - ev.at;
        ev.f?.(a);
        if (ev.sniff) {
          const s = Math.sin(a * 19) * hump(a, 0.35, 0.5, 1.2, 1.4);
          g.press += s;
        }
      } else if (ev && ev.k === 'paw') {
        ev = null;
      }
      if (clock > evAt && src === 'you') next();
      if (clock > flickAt) {
        const i = rnd() < 0.5 ? 0 : 1;
        flick(i, 0.6 + 0.5 * rnd());
        if (rnd() < 0.3) wild('e' + i, (i ? 1 : -1) * 90);
        flickAt = clock + 3.5 + 8 * rnd();
      }
      if (clock > blinkAt) {
        blink(clock);
        if (rnd() < 0.22) blink(clock + 0.34);
        blinkAt = clock + 2.2 + 4.6 * rnd();
      }
    }
    /* ---- follow-through: ears and fur lag behind the head ---- */
    g.e0 = -V.hx * 3.2 - V.roll * 0.1 + V.hy * 1.4;
    g.e1 = -V.hx * 3.2 - V.roll * 0.1 - V.hy * 1.4;
    g.bx = -V.hx * 5 - V.lean * 4;
    g.by = -V.hy * 4 - V.low * 1.3 + V.lift * 0.8;
    phase += dt * pace * (on ? 1.25 : 1);
    if (phase >= 1) {
      phase -= 1;
      pace = (on ? 1 / 3.1 : 1 / 3.9) * (0.88 + 0.26 * rnd());
      deep = 0.82 + 0.36 * rnd();
    }
    for (const n of N) {
      const [w, z] = KIND[n];
      V[n] += (w * w * (g[n] - S[n]) - 2 * z * w * V[n]) * dt;
      S[n] += V[n] * dt;
    }
    blinks = blinks.filter((b) => clock - b[0] < 0.7);
    was = t;
  }
  /* in, out, and a rest before the next */
  const breath = () => {
    const p = phase;
    return deep * (p < 0.4 ? ss(0, 0.4, p) : 1 - ss(0.42, 0.9, p));
  };

  /* ---------- the body: one soft bend that every outline goes through ---------- */
  /* Paws and rump stand on the ground, everything else sways between them. leg: this place belongs to the leg that can be lifted. */
  let br = 0;
  const o2 = [0, 0];
  function warp(x, y, leg) {
    const up = Math.max(0, Math.min(1.1, (935 - y) / 520)),
      front = 1 - 0.78 * ss(470, 640, x) * ss(500, 760, y),
      fl = Math.exp(-(((y - 590) / 125) ** 2)),
      lean = S.lean,
      p = S.proud;
    let X = x,
      Y = y;
    X +=
      br * fl * Math.max(-1, Math.min(1.15, (x - 385) / 125)) * 5.5 * front -
      p * 7 * fl * sat((420 - x) / 150) +
      lean * 17 * up ** 1.35 * front;
    Y += (-br * 6 - p * 11) * ss(900, 540, y) * front + ((lean * (x - 385)) / 125) * 4.5 * up * front;
    if (leg) {
      const a = ss(690, 890, y);
      Y -= 46 * S.lift * a;
      X -= 9 * S.lift * a;
    }
    const L = S.low;
    o2[0] = 455 + (X - 455) * (1 + 0.022 * L);
    o2[1] = 944 - (944 - Y) * (1 - 0.05 * L);
    return o2;
  }
  /* the root of the tail, in units of the drawing: place, how far it has turned (degrees), breath 0..1 */
  const root = () => {
    const w = warp(590, 800),
      x = w[0],
      y = w[1],
      a = warp(606, 860),
      ax = a[0],
      ay = a[1],
      b = warp(566, 690);
    return { x, y, a: (Math.atan2(b[0] - ax, ay - b[1]) - Math.atan2(-40, 170)) / RAD, breath: br };
  };

  /* ---------- drawing ---------- */
  const parse = (d) => {
    let x = 0,
      y = 0;
    return [...d.matchAll(/([MLHVCZ])([^MLHVCZ]*)/g)].map((m) => {
      const v = (m[2].match(/-?[\d.]+/g) || []).map(Number);
      let c = m[1],
        p = [];
      if (c === 'H') {
        c = 'L';
        p = [v[0], y];
      } else if (c === 'V') {
        c = 'L';
        p = [x, v[0]];
      } else p = v;
      if (p.length) {
        x = p.at(-2);
        y = p.at(-1);
      }
      return [c, p];
    });
  };
  const had = new Map(),
    set = (e, a, v) => {
      let m = had.get(e);
      if (!m) had.set(e, (m = {}));
      if (m[a] !== v) {
        m[a] = v;
        e.setAttribute(a, v);
      }
    };
  const PATHS = all1('.wp').map((e) => ({
    e,
    bib: e.classList.contains('bib'),
    rim: e.classList.contains('rim'),
    P: parse(e.getAttribute('d')),
  }));
  const trace = ({ P, bib, rim }) => {
    let s = '',
      half = P.length / 2;
    P.forEach(([c, p], n) => {
      s += c;
      for (let i = 0; i < p.length; i += 2) {
        const x = p[i],
          y = p[i + 1],
          w = warp(x, y, x <= 345 && y >= 690);
        let X = w[0],
          Y = w[1];
        if (bib) {
          const k = ss(450, 672, y);
          X += S.bx * k;
          Y += S.by * k + S.proud * 4 * k;
        }
        if (rim && n >= half) {
          X -= 15;
          Y += 9;
        }
        s += (i ? ' ' : '') + X.toFixed(1) + ' ' + Y.toFixed(1);
      }
    });
    return s;
  };
  const neck = q('.neck'),
    face = q('.face'),
    nose = q('.nose'),
    eyes = q('.eyes'),
    lids = all1('.eye'),
    gleam = all1('.gleam'),
    ears = all1('.ear1'),
    pawL = q('.paw.l'),
    pawR = q('.paw.r'),
    cast = q('.under-head'),
    ul = q('.ul'),
    over = q('.over'),
    sole = q('.sole');
  const f2 = (x) => x.toFixed(2),
    K = 0.5523;
  /* an eye between two lids: hu above the middle, hl below; both may bend the same way, then it is closed */
  const eyePath = (a, hu, hl) =>
    `M${f2(-a)} 0C${f2(-a)} ${f2(-hu * K)} ${f2(-a * K)} ${f2(-hu)} 0 ${f2(-hu)}C${f2(a * K)} ${f2(-hu)} ${f2(a)} ${f2(-hu * K)} ${f2(a)} 0C${f2(a)} ${f2(hl * K)} ${f2(a * K)} ${f2(hl)} 0 ${f2(hl)}C${f2(-a * K)} ${f2(hl)} ${f2(-a)} ${f2(hl * K)} ${f2(-a)} 0Z`;
  /* the outlines of the body move slowly: every third picture is enough for them, unless it crouches or lifts a paw. all: draw it now */
  let turn = 0;
  function draw(all = true) {
    br = breath();
    const s = S;
    if (all || !(turn = (turn + 1) % 3) || Math.abs(V.low) > 0.15 || Math.abs(V.lift) > 0.05 || Math.abs(V.lean) > 0.5)
      for (const p of PATHS) set(p.e, 'd', trace(p));
    const n = warp(394, 452),
      dx = n[0] - 394 + s.hx * 10,
      dy = n[1] - 452 + s.hy * 7 - s.rise * 8,
      sx = s.hx,
      sy = s.hy;
    set(neck, 'transform', `translate(${f2(dx)} ${f2(dy)}) rotate(${f2(s.roll + s.lean * 1.6)} 398 486)`);
    /* the shade of the head on the chest: it lies deeper when the chin comes down */
    set(
      cast,
      'transform',
      `translate(${f2(394 + dx * 0.9)} ${f2(328 + dy * 0.7 + sy * 7)}) rotate(${f2(-3 + s.roll * 0.7)}) scale(.61)`,
    );
    /* the head turns: the face moves over the skull, the nose furthest, the ears the other way */
    set(face, 'transform', `translate(${f2(sx * 23)} ${f2(sy * 18)})`);
    set(
      nose,
      'transform',
      `translate(${f2(sx * 38)} ${f2(sy * 30 - s.press * 5)}) translate(0 215) scale(${f2(1 + s.press * 0.05)} ${f2(1 - s.press * 0.05)}) translate(0 -215)`,
    );
    set(
      eyes,
      'transform',
      `translate(${f2(sx * 26 + Math.max(-1, Math.min(1, s.ex)) * 10)} ${f2(sy * 21 + Math.max(-1, Math.min(1, s.ey)) * 8)})`,
    );
    let b = sat(s.shut);
    for (const [at] of blinks) b = Math.max(b, lid(clock - at));
    const sq = sat(s.squint);
    lids.forEach((e, i) => {
      const sd = i ? 1 : -1,
        far = 1 - 0.13 * sat(sx * sd),
        wide = 1 + 0.05 * sat(s.proud);
      let hu = mix(28 * wide * (1 - 0.42 * sq), -9, b),
        hl = mix(28 * (1 - 0.38 * sq), 13, b),
        a = mix(21 + 2.5 * sq, 29, b) * far;
      set(e, 'd', eyePath(a, hu, hl));
      set(e, 'stroke-width', f2(9 * b * b));
      set(
        e,
        'transform',
        `translate(${f2(122 * sd - sx * 4)} ${f2(34 + 6 * b * (1 - sq * 0.4))}) rotate(${f2(sd * mix(20, -11, b))})`,
      );
    });
    const op = ss(0.55, 0.1, b) * (1 - 0.25 * sq);
    gleam.forEach((e) => {
      set(e, 'r', f2(5.5 * op));
      set(e, 'cy', f2(21 + 7 * sq));
    });
    ears.forEach((e, i) => {
      const sd = i ? 1 : -1,
        tw = s['t' + i],
        fl = s.flat,
        x = 160 * sd,
        y = -118;
      set(
        e,
        'transform',
        `translate(${f2(x - sx * 9)} ${f2(y - sy * 8 + fl * 10)}) rotate(${f2(s['e' + i] + sd * (fl * 17 - s.proud * 3) + tw * 5 * sd)}) scale(${f2(1 - 0.16 * Math.abs(tw) + sx * sd * -0.07)} ${f2(1 - 0.12 * fl + 0.03 * s.proud)}) translate(${-x} ${-y})`,
      );
    });
    /* paws: they carry, so they spread a little under the weight */
    const wl = s.lean < 0 ? -s.lean : 0,
      wr = s.lean > 0 ? s.lean : 0,
      li = s.lift,
      lo = Math.max(0, s.low);
    set(
      pawL,
      'transform',
      `translate(${f2(293 - 10 * li)} ${f2(947 - 47 * li)}) rotate(${f2(5 * li)}) scale(${f2(1 + 0.035 * wl + 0.02 * lo - 0.04 * li)} ${f2(1 - 0.04 * wl - 0.03 * lo - 0.035 * wr * (1 - li) + 0.03 * li)}) translate(-293 -947)`,
    );
    set(
      pawR,
      'transform',
      `translate(399 956) scale(${f2(1 + 0.04 * wr + 0.02 * lo)} ${f2(1 - 0.045 * wr - 0.03 * lo)}) translate(-399 -956)`,
    );
    set(sole, 'opacity', f2(sat(li * 2.5)));
    set(over, 'opacity', f2(1 - sat(li * 1.6)));
    set(ul, 'opacity', f2(0.15 * (1 - 0.45 * sat(li))));
    set(ul, 'rx', f2(60 + wl * 3 - 15 * sat(li)));
  }
  calmDown();
  return {
    step,
    draw,
    warp,
    root,
    flick,
    S,
    V,
    /* the pointer, in the page of the section */
    point(x, y) {
      mouse = [x, y, clock + 1e-3];
    },
    leave() {
      mouse[2] = -99;
    },
    /* it is touched: ears up, a blink */
    poke() {
      flick(0, 0.7);
      flick(1, 0.7);
      blink(clock + 0.05);
      ev = null;
    },
    /* paused in the middle of a blink it would stand there with closed eyes */
    hold() {
      blinks = [];
      S.shut = V.shut = 0;
      draw();
    },
    still() {
      calmDown();
      draw();
      if (rnd !== Math.random) rnd = Math.random;
    },
    /* for pictures at an exact time: the same chance every time */
    seed(n) {
      let s = n;
      rnd = () => (s = (s * 16807) % 2147483647) / 2147483647;
      calmDown();
      mouse[2] = -99;
    },
    run: (k) => {
      ev = { ...DO[k].go(), at: clock, k };
      evAt = clock + 99;
    },
    /* does anything move faster than two pixels a second? */
    get live() {
      if (blinks.length) return true;
      for (const n of N) if (Math.abs(V[n]) > (SLOW[n] || 0.3)) return true;
      return false;
    },
  };
})();
