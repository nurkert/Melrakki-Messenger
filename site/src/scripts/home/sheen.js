// SPDX-License-Identifier: AGPL-3.0-or-later
import { $, calm } from './dom.js';
import { G, lanes } from './lanes.js';
import { pointAt } from './route.js';
import { sky } from './sky.js';

/* Now and then a gleam travels down a lane, as light does over silk. Two layers that slip past each other give it depth: a light core, soft
   to both edges, and around it the colour of the neighbour. Every straight piece and every bend of a lane is a small window; in it the
   gleam is only shifted or turned, never painted again. Each lane has a measure of its own, no two set off together, and scrolling
   pushes the light along. Between two gleams nothing runs but a timer. */
export const sheen = (() => {
  const el = $('#sheen'),
    sat = (x) => (x < 0 ? 0 : x > 1 ? 1 : x),
    ss = (a, b, x) => {
      x = sat((x - a) / (b - a));
      return x * x * (3 - 2 * x);
    },
    HALF = [
      [62, 96],
      [84, 94],
      [70, 97],
      [92, 90],
    ],
    PACE = [1, 0.86, 1.12, 0.94],
    MAX = 5;
  let w = 0,
    on = [],
    wins = [],
    raf = 0,
    timer = 0,
    last = 0,
    born = 0,
    oy = 0,
    push = 0,
    seed = 11,
    way = 1,
    lastC = -1;
  const rnd = () => (seed = (seed * 16807) % 2147483647) / 2147483647,
    bell = (x) => (Math.abs(x) < 1 ? Math.cos((x * Math.PI) / 2) ** 2 : 0);
  /* the two layers: colour, strength in the middle */
  const LAY = (c) => [
    [`var(--nb-${c})`, 0.85],
    [`color-mix(in srgb,var(--lane-${c}) 22%,var(--on))`, 0.92],
  ];
  const ramp = (col, a, at) =>
    [...Array(13)]
      .map((_, i) => {
        const x = i / 6 - 1;
        return `color-mix(in srgb,${col} ${(100 * a * bell(x)).toFixed(1)}%,transparent) ${at(x)}`;
      })
      .join();
  /* The weave of the silk: fine folds of uneven length that lie still in the lane, a little aslant. The passing gleam makes them light up one
   after the other, so the light seems to come from the material. A mask on the still window, painted once. */
  const FOLD = [9, 5, 14, 7, 4, 17, 6, 11, 5, 20, 8, 13, 6, 10],
    SUM = FOLD.reduce((a, b) => a + b),
    HEIGHT = [0.6, 1, 0.74, 0.93, 0.56, 1, 0.7, 0.88, 0.62, 1, 0.8, 0.96, 0.54, 0.86];
  const weave = (unit) => {
    let u = 0;
    return FOLD.map((f, i) => {
      const o = `color-mix(in srgb,black ${100 * HEIGHT[i]}%,transparent) ${(u * unit).toFixed(2)}`;
      u += f;
      return o;
    }).concat(`color-mix(in srgb,black ${100 * HEIGHT[0]}%,transparent) ${(SUM * unit).toFixed(2)}`);
  };
  function win(to) {
    const q = document.createElement('div');
    q.innerHTML = '<b><i></i></b>';
    to.append(q);
    return { q, b: q.firstChild, i: q.firstChild.firstChild, free: true, part: null };
  }
  /* one window over one piece of a lane */
  function dress(o, p, c, k) {
    const h = HALF[c - 1][k ? 0 : 1],
      [col, a] = LAY(c)[k];
    o.part = p;
    o.free = false;
    o.k = k;
    const q = o.q.style,
      b = o.b.style,
      i = o.i.style,
      cross = k ? 'transparent,black 46% 54%,transparent' : 'black,black';
    let x, y, W, H, bw, bh;
    if (!p.r) {
      W = p.down ? w : p.len;
      H = p.down ? p.len : w;
      x = p.down ? p.x - w / 2 : Math.min(p.x, p.x1);
      y = p.down ? Math.min(p.y, p.y1) : p.y - w / 2;
      bw = p.down ? w : 2 * h;
      bh = p.down ? 2 * h : w;
      i.background = `linear-gradient(${p.down ? '180deg' : '90deg'},${ramp(col, a, (x) => (50 + 50 * x).toFixed(1) + '%')})`;
      i.webkitMask = i.mask = k ? `linear-gradient(${p.down ? '90deg' : '180deg'},${cross})` : 'none';
      o.kind = 0;
    } else {
      const R = p.r + w / 2,
        hx = Math.sign(p.x1 - p.x),
        hy = Math.sign(p.y1 - p.y),
        cx = p.vert ? p.x1 : p.x,
        cy = p.vert ? p.y : p.y1,
        ox = p.vert ? p.x : p.x1,
        oy2 = p.vert ? p.y1 : p.y,
        qx = Math.sign(ox - cx),
        qy = Math.sign(oy2 - cy);
      W = H = R;
      x = qx > 0 ? cx : cx - R;
      y = qy > 0 ? cy : cy - R;
      bw = bh = 2 * R;
      o.bx = cx - R - x;
      o.by = cy - R - y;
      o.dir = (p.vert ? -1 : 1) * hx * hy;
      /* angle at which the piece begins, clockwise from above */ o.a0 = p.vert ? (hx > 0 ? 270 : 90) : hy > 0 ? 0 : 180;
      const r0 = p.r - w / 2,
        m = (r0 + R) / 2;
      o.kind = p.r < 30 ? 2 : 1;
      i.background =
        o.kind === 2
          ? `color-mix(in srgb,${col} ${a * 100}%,transparent)`
          : `conic-gradient(${ramp(col, a, (x) => (180 + (((x * h) / p.r) * 180) / Math.PI).toFixed(1) + 'deg')})`;
      i.webkitMask = i.mask = k
        ? `radial-gradient(circle,transparent ${r0}px,black ${m - 0.3}px ${m + 0.3}px,transparent ${R}px)`
        : `radial-gradient(circle,transparent ${r0 - 0.4}px,black ${r0 + 0.4}px ${R - 0.4}px,transparent ${R + 0.4}px)`;
    }
    /* each lane has folds of another length; in a bend they stand like spokes */
    const sc = [1.45, 1.2, 1.65, 1.3][c - 1];
    q.webkitMask = q.mask =
      !k || o.kind === 2
        ? 'none'
        : o.kind === 1
          ? `repeating-conic-gradient(from 0deg at ${o.bx + R0(p)}px ${o.by + R0(p)}px,${weave(
              (sc * 90) / (SUM * sc * Math.max(1, Math.round(p.len / (SUM * sc)))),
            )
              .map((t) => t + 'deg')
              .join()})`
          : `repeating-linear-gradient(${p.down ? 142 : 128}deg,${weave(sc)
              .map((t) => t + 'px')
              .join()})`;
    q.left = x + 'px';
    q.top = y + 'px';
    q.width = W + 'px';
    q.height = H + 'px';
    q.display = 'block';
    b.width = bw + 'px';
    b.height = bh + 'px';
  }
  const R0 = (p) => p.r + w / 2;
  const clear = (o) => {
    o.free = true;
    o.part = null;
    o.q.style.display = 'none';
  };
  function show(g) {
    const { L, s } = g,
      c = L.c,
      n = L.len,
      amp = g.a * ss(0, 0.5, g.t) * (1 - ss(g.life - 0.7, g.life, g.t)) * (0.8 + 0.2 * Math.sin(s * 0.011 + c));
    for (let k = 0; k < 2; k++) {
      const h = HALF[c - 1][k ? 0 : 1],
        m = s + (k ? 0 : g.slip),
        use = g.wins[k],
        lim = amp * (k ? 1 : 0.9) * ss(20, 130, L.cur - m) * ss(20, 150, n - m) * ss(20, 120, m - (L.start || 0));
      for (const p of L.parts) {
        if (p.len < 0.5) continue;
        const hit = p.s < m + h && p.s + p.len > m - h && lim > 0.004;
        let o = use.find((o) => o.part === p);
        if (!hit) {
          if (o) {
            clear(o);
            use.splice(use.indexOf(o), 1);
          }
          continue;
        }
        if (!o) {
          if (use.length >= MAX) continue;
          o = wins.find((o) => o.free);
          if (!o) continue;
          dress(o, p, c, k);
          use.push(o);
        }
        const d = m - p.s,
          b = o.b.style;
        let a = lim;
        if (!o.kind) {
          const f = p.down ? Math.sign(p.y1 - p.y) : Math.sign(p.x1 - p.x),
            t = (f > 0 ? d : p.len - d) - h;
          b.transform = p.down ? `translate3d(0,${t.toFixed(2)}px,0)` : `translate3d(${t.toFixed(2)}px,0,0)`;
        } else {
          b.transform = `translate3d(${o.bx}px,${o.by}px,0) rotate(${o.kind === 2 ? 0 : (o.a0 + (((o.dir * d) / p.r) * 180) / Math.PI - 180).toFixed(2)}deg)`;
          if (o.kind === 2) a *= bell((p.len / 2 - d) / h);
        }
        b.opacity = a.toFixed(3);
      }
    }
  }
  const drop = (g) => {
    g.wins.flat().forEach(clear);
    on.splice(on.indexOf(g), 1);
  };
  /* the longest stretch of a lane that can be seen */
  function seen(L) {
    const y0 = scrollY - 20,
      y1 = scrollY + G.vh + 20;
    let a = -1,
      b = -1,
      best = null;
    const end = () => {
      if (a >= 0 && (!best || b - a > best[1] - best[0])) best = [a, b];
      a = -1;
    };
    for (const p of L.parts) {
      let u, v;
      if (p.down && !p.r) {
        u = p.s + Math.max(0, y0 - p.y);
        v = p.s + Math.min(p.len, y1 - p.y);
      } else {
        const m = (p.y + p.y1) / 2;
        u = p.s;
        v = m > y0 && m < y1 ? p.s + p.len : u - 1;
      }
      v = Math.min(v, L.cur);
      if (v < u) {
        end();
        continue;
      }
      if (a < 0) a = u;
      b = v;
    }
    end();
    return best;
  }
  function spawn() {
    const c = [];
    lanes.forEach((L) => {
      if (on.some((g) => g.L === L || g.L.c === L.c) || L.c === lastC) return;
      const r = seen(L);
      if (r && r[1] - r[0] > 220) c.push([L, r]);
    });
    if (!c.length) return false;
    const [L, r] = c[(rnd() * c.length) | 0],
      d = way,
      run = r[1] - r[0];
    lastC = L.c;
    born = performance.now();
    on.push({
      L,
      s: d > 0 ? Math.max(r[0] - 60, (L.start || 0) + 20) : Math.min(r[1] + 20, L.cur - 20),
      v: d * Math.min(430, Math.max(210, run / 3.4)) * PACE[L.c - 1] * (0.88 + 0.24 * rnd()),
      t: 0,
      a: 0.75 + 0.25 * rnd(),
      life: 7,
      ph: rnd() * 6,
      r,
      slip: 0,
      sl: rnd() < 0.5 ? 1 : -1,
      wins: [[], []],
    });
    return true;
  }
  function step(dt) {
    for (const g of on.slice()) {
      g.t += dt;
      const f = 0.86 + 0.3 * Math.sin(g.t * 1.5 + g.ph);
      g.s += (g.v * f + push * 0.55) * dt;
      g.slip = g.sl * (34 - 26 * g.t);
      g.slip = Math.max(-46, Math.min(46, g.slip));
      const out = g.s > g.L.len || g.s < (g.L.start || 0) - 20 || g.t > g.life;
      if (out) {
        drop(g);
        continue;
      }
      /* it left the screen, or the lane is drawn back under it */ if (g.t > 0.6) {
        const [, y] = pointAt(g.L, g.s);
        if (y < scrollY - 160 || y > scrollY + G.vh + 160) {
          drop(g);
          continue;
        }
      }
      show(g);
    }
  }
  const idle = () => calm.matches || document.hidden || sky.held;
  function tick(now) {
    raf = 0;
    if (idle()) {
      stop();
      return;
    }
    const dt = Math.min(0.05, (now - last) / 1000 || 0.016);
    last = now;
    push *= Math.exp(-dt * 4);
    step(dt);
    if (on.length) raf = requestAnimationFrame(tick);
  }
  const go = () => {
    if (!raf && on.length) {
      last = performance.now();
      raf = requestAnimationFrame(tick);
    }
  };
  function plan() {
    clearTimeout(timer);
    if (calm.matches) return;
    timer = setTimeout(
      () => {
        if (!idle() && on.length < (rnd() < 0.3 ? 2 : 1) && performance.now() - born > 1200) {
          spawn();
          go();
        }
        plan();
      },
      2400 + 6800 * rnd() ** 1.3,
    );
  }
  const stop = () => {
    on.slice().forEach(drop);
  };
  let far = 0;
  addEventListener(
    'scroll',
    () => {
      const y = scrollY,
        d = y - oy;
      oy = y;
      if (Math.abs(d) > G.vh) return;
      push = Math.max(-900, Math.min(900, push + d * 6));
      way = d < 0 ? -1 : 1;
      far += Math.abs(d);
      if (far > 300 && on.length < 2 && performance.now() - born > 1100 && !idle()) {
        far = 0;
        spawn();
        go();
      }
    },
    { passive: true },
  );
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) stop();
  });
  /* All windows are made at once and before anything moves: a new element makes the browser work out the style of the whole page anew */
  return {
    layout(o) {
      w = o.w;
      stop();
      if (!wins.length && !calm.matches) {
        const f = document.createDocumentFragment();
        for (let i = 0; i < 30; i++) wins.push(win(f));
        el.append(f);
      }
      oy = scrollY;
      el.style.width = '100%';
      plan();
    },
    stop,
    test: {
      put(i, s, t = 1, slip = 20) {
        const g = { L: lanes[i], s, v: 0, t, a: 1, life: 9, ph: 0, slip, wins: [[], []] };
        on.push(g);
        show(g);
      },
      clear() {
        clearTimeout(timer);
        cancelAnimationFrame(raf);
        raf = 0;
        stop();
      },
      on: () => on,
    },
  };
})();
