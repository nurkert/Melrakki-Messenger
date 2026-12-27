// SPDX-License-Identifier: AGPL-3.0-or-later
import { $, calm, root } from './dom.js';
import { drip } from './drip.js';
import { pup } from './fox.js';
import { build, update, wake } from './lanes.js';
import { headAt } from './route.js';
import { LIPS, SCENE } from './scene.js';
import { TAIL } from './tail.js';
import { WAVES } from './waves.js';

/* First section. The fox has a white tail. Light wakes in its fur, runs along four strands, lifts off from the upper brush in shining
   locks, and the locks become the northern lights; where they come down again, they are the lanes. Three things are drawn, all on one
   canvas and from the same numbers: the fur, the locks on it, and the ribbon of light above. The locks begin on the spine of the
   tail and end on the edges of the ribbon, and the ribbon hangs on the tip of the tail, a moment later the further up. So nothing
   can come apart, however the tail moves. m says how much of a place is light: 0 flat colour, 1 northern lights.
   A frame is a function of the time t and of the chain of the tail; after END only the breath goes on. */
export const sky = (() => {
  const NS = 'http://www.w3.org/2000/svg',
    mix = (a, b, k) => a + (b - a) * k,
    sat = (x) => (x < 0 ? 0 : x > 1 ? 1 : x),
    ss = (a, b, x) => {
      x = sat((x - a) / (b - a));
      return x * x * (3 - 2 * x);
    },
    io = (x) => {
      x = sat(x);
      return x * x * x * (x * (6 * x - 15) + 10);
    },
    out3 = (x) => 1 - (1 - sat(x)) ** 3,
    bell = (x, c, s) => Math.exp(-(((x - c) / s) ** 2)),
    wob = (x) => Math.sin(x) + 0.5 * Math.sin(2.17 * x + 1.3) + 0.25 * Math.sin(4.3 * x + 0.7);
  const hero = $('.hero'),
    fox = $('#fox1'),
    cv = $('#glow'),
    btn = $('#again'),
    hush = $('#hush');
  const RAD = Math.PI / 180;

  /* ---------- the clock of the show, in seconds ---------- */
  /* The fox waits with its white tail. WAKE a shimmer in the fur, then the strands take their colours, one after the other; NOTE the fox
   notices; UP the throw: light leaves the tail; LAND it has come down on the left; END the last lane is there. RISE the curtain rises
   behind the front. AGAIN a second show goes on from the lit tail. The fox itself (fox.js) counts from ACT. */
  const WAKE = 1.35,
    NOTE = 2.0,
    UP = 3.4,
    LAND = UP + 3.88,
    END = UP + 10.1,
    RISE = 1.7,
    AGAIN = UP - 1,
    HOME = 1.15,
    FOLD = 0.35,
    ACT = UP - 1.27;
  /* WET: so long after the light has come down on the left it begins to run (drip.js). STAND, CALM: the moment shown to those who want no movement, and the clock of the breath that belongs to it. */
  const WET = 0.15,
    STAND = 50.5,
    CALM = 67;
  /* What the fox does with its tail, in degrees at the root of the movement, + is down and out. A small gathering the other way, one
   large sweep that throws the light, and two ever smaller swings; the chain in tail.js gives it weight. */
  const KEYS = [
      [-1.12, 0],
      [-0.5, 34],
      [-0.32, 34],
      [0.14, -37],
      [0.32, -37],
      [1.0, 14],
      [1.72, -6],
      [2.43, 0],
    ].map(([t, a]) => [UP + t, a]),
    show = (t) => {
      if (t <= KEYS[0][0] || t >= KEYS.at(-1)[0]) return 0;
      let i = 1;
      while (KEYS[i][0] < t) i++;
      const [a, u] = KEYS[i - 1],
        [b, v] = KEYS[i];
      return mix(u, v, io((t - a) / (b - a)));
    },
    /* never the same twice: three slow waves that do not fit into each other, and now and then a flick of the tip or a lazy swish */
    hash = (n) => {
      const x = Math.sin(n * 127.1 + 31.7) * 43758.5453;
      return x - Math.floor(x);
    },
    SLOT = 6.7,
    slot = (c) => {
      const n = Math.floor(c / SLOT);
      return [n, c - n * SLOT - 1 - hash(n) * 3.4];
    },
    idle = (c) => {
      const [n, a] = slot(c);
      return (
        4.6 * Math.sin(0.83 * c) +
        2.9 * Math.sin(0.51 * c + 1.1) +
        1.8 * Math.sin(1.37 * c + 2.3) +
        (n % 3 === 1 ? 15 * (bell(a, 0.5, 0.34) - 0.8 * bell(a, 1.35, 0.42)) : 0)
      );
    },
    flick = (c) => {
      const [n, a] = slot(c);
      return n % 3 === 1 ? 0 : (n % 2 ? 1 : -1) * (20 + 16 * hash(n + 0.5)) * (bell(a, 0.25, 0.13) - 0.7 * bell(a, 0.58, 0.17));
    },
    tail = TAIL.chain(),
    drive = (dx) =>
      show(t + dx) * (G.phone ? 0.86 : 1) +
      idle(c + dx) * (1 - 0.75 * ss(UP - 1.2, UP - 0.6, t + dx) * (1 - ss(UP + 1.6, UP + 3.9, t + dx))),
    tipdrive = (dx) => flick(c + dx) * (1 - ss(UP - 1.4, UP - 1, t + dx) * (1 - ss(UP + 2.4, UP + 3.4, t + dx)));

  /* ---------- places ---------- */
  /* P rows from the body to the ground. H hem, O outer edge, S way along, M light, W width, K width of a gap, T when the front passes */
  const P = 470;
  let G = {},
    key = '';
  const f32 = () => new Float32Array(P + 1),
    RB = {
      HX: f32(),
      HY: f32(),
      OX: f32(),
      OY: f32(),
      S: f32(),
      M: f32(),
      W: f32(),
      K: f32(),
      T: f32(),
      F: f32(),
      E: f32(),
      LK: f32(),
      LU: f32(),
      len: 1,
      tl: 1,
      Q: f32(),
    };
  const range = document.createRange(),
    textBox = (e) => {
      range.selectNodeContents(e);
      const b = range.getBoundingClientRect(),
        o = hero.getBoundingClientRect();
      return [b.left - o.left, b.top - o.top, b.right - o.left, b.bottom - o.top];
    };
  /* Curves through the air: a B-spline of its corner points, its bend changes without a jump. Hem and edge run together. */
  const curve = (pts) => {
    const o = [],
      n = pts.length;
    for (let i = 0; i < n - 3; i++)
      for (let j = 0; j < 40; j++) {
        const u = j / 40,
          v = 1 - u,
          b = [
            (v * v * v) / 6,
            (3 * u * u * u - 6 * u * u + 4) / 6,
            (-3 * u * u * u + 3 * u * u + 3 * u + 1) / 6,
            (u * u * u) / 6,
          ];
        o.push([0, 1, 2, 3].map((c) => b[0] * pts[i][c] + b[1] * pts[i + 1][c] + b[2] * pts[i + 2][c] + b[3] * pts[i + 3][c]));
      }
    /* and once more as smooth */ for (let k = 0; k < 2; k++) {
      const q = o.map((a) => a.slice());
      for (let j = 20; j < o.length - 20; j++)
        for (let c = 0; c < 4; c++) {
          let v = (q[j - 20][c] + q[j + 20][c]) / 2;
          for (let i = -19; i < 20; i++) v += q[j + i][c];
          o[j][c] = v / 40;
        }
    }
    return o;
  };
  /* Which place of the tail lies beside each row of the ribbon: RB.Q runs on beyond 1, into the air above the tip. */
  function lead(A, k) {
    const R = TAIL.rest,
      N = TAIL.N;
    let n = 0,
      s1 = 0,
      j1 = 0;
    for (let j = 0; j <= P; j++) {
      const x = ((RB.HX[j] + RB.OX[j]) / 2 - A.x) / k,
        y = ((RB.HY[j] + RB.OY[j]) / 2 - A.y) / k;
      let b = 1e9,
        m = n;
      for (let i = n; i <= Math.min(N, n + 9); i++) {
        const d = (x - R[4 * i]) ** 2 + (y - R[4 * i + 1]) ** 2;
        if (d < b) {
          b = d;
          m = i;
        }
      }
      n = m;
      if (n >= N) {
        RB.Q[j] = 1;
        s1 = RB.S[j];
        j1 = j;
        break;
      }
      /* between two rows of the spine */ const i = Math.min(N - 1, n),
        dx = R[4 * i + 4] - R[4 * i],
        dy = R[4 * i + 5] - R[4 * i + 1],
        f = ((x - R[4 * i]) * dx + (y - R[4 * i + 1]) * dy) / (dx * dx + dy * dy);
      RB.Q[j] = Math.max(j ? RB.Q[j - 1] : 0, Math.min(1, TAIL.Q[i] + f * (TAIL.Q[i + 1] - TAIL.Q[i])));
    }
    /* near the tip and beyond it the way itself is the measure, so that nothing jumps there */
    const a = RB.Q.findIndex((x) => x > 0.84),
      qa = RB.Q[a];
    for (let j = a + 1; j <= P; j++) RB.Q[j] = qa + ((RB.S[j] - RB.S[a]) / (RB.S[j1] - RB.S[a])) * (1 - qa);
    const at = (q) =>
      RB.S[
        RB.Q.findIndex((x) => x >= q)
      ]; /* here the front of the light waits until the tail throws it; here the locks have become the ribbon */
    RB.tl = at(0.7);
    G.q1 = [at(0.98), at(1) + TAIL.LEN * k * 0.24];
    /* what does not change while the tail moves, for each row of the locks */
    for (let j = 0; j <= JL; j++) {
      const q = RB.Q[j],
        x = Math.min(1, q),
        [a, f] = TAIL.row(x);
      RA[j] = a;
      RF[j] = f;
      RS[j] = ss(0.62, 0.85, q) * (1 - ss(G.q1[0], G.q1[1], RB.S[j]));
      RFADE[j] = 1 - ss(G.q1[0], G.q1[1], RB.S[j]) ** 2;
      RW[j] = (5 + 9 * ss(0.08, 0.55, q)) * k;
      for (let i = 0; i < 4; i++) {
        const m = 4 * j + i,
          L = LIFT[i];
        ST[m] = TAIL.strand(i, x);
        LF[m] = ss(L[0], L[1], q);
        LW[m] = ss(0.74, 1.2, q) ** 1.2;
        LL[m] = 1 - ss(L[0] - 0.04, L[1] - 0.12, q);
      }
    }
    return RB.tl;
  }
  const JL = 200,
    row1 = () => new Float32Array(JL + 1),
    row4 = () => new Float32Array((JL + 1) * 4),
    RA = new Uint8Array(JL + 1),
    RF = row1(),
    RS = row1(),
    RFADE = row1(),
    RW = row1(),
    ST = row4(),
    LF = row4(),
    LW = row4(),
    LL = row4(),
    /* where strand i has left the fur: [begins to lift, all in the air] */
    LIFT = [
      [0.5, 0.98],
      [0.62, 1],
      [0.6, 1],
      [0.46, 0.94],
    ];
  /* Called by build() with its measures: A the fox, X the middles of the lanes, p and w their distance and width. */
  function layout(o) {
    const hb = hero.offsetHeight,
      hemY = $('#hemline').offsetTop,
      k2 = [hemY, o.vw, hb, o.A.x, o.A.y, o.A.k].join();
    if (k2 === key) return false;
    key = k2;
    const { A, X, w, vw, phone } = o,
      k = A.k,
      /* the measure of lip and drops: the paint is heavier than the lanes it fills */ p = o.p * (phone ? 1.1 : 1.22),
      h1 = textBox($('.hero h1')),
      le = [...$('.lede').children].map(textBox),
      DV = $('.mdv-phone').getBoundingClientRect(),
      lede = phone ? [X[0] + 40, hemY + 70, DV.right, hemY + 190] : [le[0][0], le[0][1], Math.max(le[0][2], le[1][2]), le[1][3]];
    const T = h1[3] - (phone ? 6 : 10),
      gp = lede[1] - T,
      sc = phone ? mix(0.62, 0.8, sat((vw - 320) / 200)) : mix(0.72, 1, sat((vw - 700) / 740));
    const root = [A.x + 590 * k, A.y + 800 * k],
      Y = hemY,
      u = k / 0.4187,
      Rr = vw - root[0],
      V0 = root[1] - Y,
      hem = X[0] + w / 2,
      out = X[3] - w / 2,
      H = (phone ? 300 : 390) * (phone ? 1 : mix(0.8, 1, sat((vw - 700) / 740))) * Math.min(1.1, Math.max(0.75, hb / 900));
    const hard = Math.round(PTS.hard(phone, { Y, lede, sc, hb }));
    G = {
      ...o,
      p,
      k,
      hb,
      h1,
      le: lede,
      low: vw < 700 || matchMedia('(orientation:portrait)').matches ? SCENE.low.stack : Math.min(SCENE.low.wide, h1[1] + 14 - Y),
      T,
      gp,
      sc,
      hard,
      root,
      Y,
      H,
      LX: [0, 0, 0, 0],
      eye: [A.x + 384 * k, A.y + 320 * k],
      Lf: (phone ? 170 : 270) * sc,
    };
    /* where the four colours let go of the lip, further apart than the lanes and never evenly; LX: the lip between its corners */
    const TX = (phone ? LIPS.atP : LIPS.at).map((q, i) => Math.max(8, X[i] + q * p)),
      LX = [hem + 2.4 * p, TX[0], TX[3], TX[3] - LIPS.over * p * (phone ? 0.8 : 1)];
    LX[3] = Math.max(LX[3], -30);
    G.LX = LX;
    G.TX = TX;
    const pts = PTS.make({ phone, A, k, u, root, Rr, V0, Y, H, hem, out, vw, hb, hard, sc, lede, h1, T, gp, p, LX });
    let C = curve(pts);
    const L = [0];
    for (let j = 1; j < C.length; j++) {
      const a = C[j - 1],
        b = C[j],
        q = 0.35;
      L.push(L[j - 1] + Math.hypot(mix(b[0] - a[0], b[2] - a[2], q), mix(b[1] - a[1], b[3] - a[3], q)));
    }
    /* the ground: the lanes end where the section ends */
    let e = C.length - 1;
    while (e > 1 && C[e][1] > hb + 40) e--;
    const len = L[e];
    RB.len = len;
    let n = 0;
    for (let j = 0; j <= P; j++) {
      /* closer rows in the tail */ const s = len * (j / P) * (0.45 + (0.55 * j) / P);
      while (n < L.length - 2 && L[n + 1] < s) n++;
      const q = (s - L[n]) / (L[n + 1] - L[n] || 1),
        c = C[n],
        d = C[n + 1];
      RB.S[j] = s;
      RB.HX[j] = mix(c[0], d[0], q);
      RB.HY[j] = mix(c[1], d[1], q);
      RB.OX[j] = mix(c[2], d[2], q);
      RB.OY[j] = mix(c[3], d[3], q);
      RB.W[j] = Math.hypot(RB.OX[j] - RB.HX[j], RB.OY[j] - RB.HY[j]);
    }
    /* U0 here the lip begins, lipS its left end: the last of the curtain. What comes after it is only a way for the lanes, nothing is drawn there. */
    const at = (y) => {
        let j = P;
        while (j && RB.HY[j] > y) j--;
        return RB.S[j];
      },
      sl = at(hard),
      rowsTo = (y) => RB.S[RB.S.findIndex((s, j) => RB.HY[j] < y)],
      across = (x) => RB.S[RB.S.findIndex((s, j) => j > P * 0.3 && RB.HX[j] < x)],
      tl = lead(A, k);
    G.sl = sl;
    G.sm = phone ? rowsTo(lede[1] + 20) : across(vw * 0.7);
    G.U0 = across(hem + (phone ? 2.6 : 2.4) * p);
    G.lipS = across(LX[3]);
    G.last = rowAt(G.lipS);
    G.st = rowsTo(root[1] - 330 * u);
    drip.layout({
      X,
      TX: TX.map((x) => [x, rowAt(across(x))]),
      w,
      p,
      phone,
      sc,
      top: Y,
      Y1: hb - (phone ? SCENE.barsY.phone : SCENE.barsY.wide),
      end: hb,
      right: 1e6,
      below: 1e6,
    });
    /* light: it begins in the middle of the tail and is full where the ribbon lies across the sky; the same way down */
    const up = PTS.light(phone, RB, G);
    for (let j = 0; j <= P; j++) {
      const s = RB.S[j];
      RB.M[j] = up(s);
      RB.K[j] = Math.min(0.0423, (4.2 * Math.max(0.8, u)) / RB.W[j]);
      RB.E[j] =
        1; /* freely the light only sways in the bend beside the tail; along the top waves.js moves it, in the lip it is heavy */
      RB.F[j] =
        (phone ? 1 : mix(0.45, 1, ss(rowsTo(Y + 60 * sc), rowsTo(Y + 60 * sc) + 420 * sc, s))) *
        Math.min(1, RB.M[j]) ** 3 *
        (1 - ss(G.U0 - 160 * sc, G.U0, s));
      RB.LK[j] = ss(G.U0 - 1.2 * p, across(TX[0]) + 0.2 * p, s);
      {
        const x = RB.HX[j];
        let i = 0;
        while (i < 3 && x < TX[i + 1]) i++;
        RB.LU[j] = x >= TX[0] ? 0 : i > 2 ? 3 : i + ss(0, 1, (TX[i] - x) / (TX[i] - TX[i + 1]));
      }
    }
    WAVES.lay(RB, G, P);
    /* when the front passes: slow out of the tail, in even sweep over the sky, and down with its own weight */
    let a = 0;
    for (let j = 0; j <= P; j++) {
      const s = RB.S[j],
        x = (s - tl) / (len - tl);
      if (j) a += x < 0 ? 0 : 1 / PTS.pace(x);
      RB.T[j] = a;
    }
    for (let j = 0; j <= P; j++) RB.T[j] *= (LAND - UP) / a;
    G.tz = UP + RB.T[rowAt(across(TX[1]))];
    seedStars();
    places();
    return true;
  }
  /* THE LIP on the left: at, where each colour lets go (in lanes from its own lane), over how far it goes on to the left, dip how its edge bends down */

  const PTS = {
    /* early enough that the lanes of the page can take over softly, see drip.js */ hard: (phone, { hb }) =>
      hb - (phone ? 66 : 120),
    /* The way of the light beside the tail: along its spine, wider than the brush in its upper half, so that the locks lift off to
     both sides; above the tip one long taper. [x, y from the root, width, heading], in 1/.4187 of the units of the fox. */
    brush: (() => {
      const o = [
        [-95, -14, 40, 10],
        [-50, -4, 44, 10],
      ];
      for (const [q, w] of [
        [0, 46],
        [0.14, 56],
        [0.28, 74],
        [0.42, 96],
        [0.56, 122],
        [0.7, 148],
        [0.84, 166],
        [0.98, 158],
      ]) {
        const p = TAIL.on(TAIL.rest, q, 0),
          i = TAIL.row(q)[0];
        o.push([(p[0] - 590) * 0.4187, (p[1] - 800) * 0.4187, w, TAIL.rest[4 * i + 2] / RAD]);
      }
      return o;
    })(),
    over: [
      [184, -268, 138, -74],
      [196, -318, 124, -72],
      [206, -362, 110, -72],
    ],
    overP: [
      [186, -262, 124, -70],
      [212, -300, 104, -70],
    ],
    /* the corner points [hem x y, outer edge x y] */
    make({ phone, A, k, u, root, Rr, V0, Y, H, hem, out, vw, hb, hard, sc, lede, LX }) {
      const v = (x, y, a, b) => [x, y, x + a, y + b],
        [fx, fy, fw] = phone ? [Math.min(1, (Rr - 4) / (290 * u)), 1, 1] : [Math.min(1, (Rr - 20) / (300 * u)), 1, 1];
      const tail = [...PTS.brush, ...(phone ? PTS.overP : PTS.over)].map(([x, y, w, h]) => {
        const q = (h + 90) * RAD,
          X = root[0] + x * u * fx,
          Z = root[1] + y * u * fy,
          a = ((w * u * fw) / 2) * Math.cos(q),
          b = ((w * u * fw) / 2) * Math.sin(q);
        return [X - a, Z - b, X + a, Z + b];
      });
      /* where the text of a phone reaches far to the right, the taper leans a little further out */
      if (phone) {
        const m = tail.length,
          d = Math.max(0, lede[2] + 5 - tail[m - 1][0]);
        [0.12, 0.45, 1].forEach((q, i) => {
          const t = tail[m - 3 + i];
          t[0] += d * q;
          t[2] += d * q * 0.6;
        });
      }
      const n = tail.length - 1,
        hx = tail[n][0],
        hy = tail[n][1],
        up = (f, g) => [hx + f, mix(hy, Y, g)];
      /* the lip: the light bends down a little and ends; from there an unseen way leads down to the lanes */
      const w = hem - out,
        D = hard - Y,
        g = phone ? 0.62 : 1,
        lean = phone ? 14 : 26 * sc,
        lip = LIPS.dip.map(([q, d]) => {
          const x = q < 1 ? mix(LX[0], LX[1], q) : q < 2 ? mix(LX[1], LX[2], q - 1) : mix(LX[2], LX[3], q - 2);
          return v(x, Y + d * sc * g, -lean, -H * mix(0.92, 0.8, q / 3));
        }),
        e = lip.at(-1),
        down = [
          [0.1, -0.3],
          [0.26, 0.2],
          [0.42, 0.75],
          [0.6, 1],
          [0.75, 1],
          [0.86, 1],
          [0.925, 1],
          [0.98, 1],
          [1.06, 1],
          [1.15, 1],
          [1.27, 1],
          [1.4, 1],
          [1.55, 1],
          [1.7, 1],
        ].map(([q, k]) => [mix(e[0], hem, k), Y + D * q, mix(e[0] - w, out, k), Y + D * q]);
      if (phone)
        return [
          ...tail,
          v(hx + 15, mix(hy, Y, 0.35), 62, -14),
          v(hx + 17, mix(hy, Y, 0.68), 66, -60),
          v(hx + 15, mix(hy, Y, 0.95), 56, -150),
          v(vw * 0.66, Y - 4, 20, -H * 0.9),
          v(vw * 0.46, Y - 2, -6, -H * 0.88),
          ...lip,
          ...down,
        ];
      /* the way across the sky (phone: the first points of the list above) */
      /* a long way up gets a wide bend at its top */
      const ax = hx - 56 * u * Math.sqrt(Math.max(1, (hy - Y) / (92 * u))),
        sky = (q) => mix(ax, vw * 0.42, q);
      return [
        ...tail,
        v(hx + 10 * u, mix(hy, Y, 0.34), 106 * u, -24 * u),
        v(hx - 4 * u, mix(hy, Y, 0.7), 140 * u, -90 * u),
        v(ax, mix(hy, Y, 1.02), 160 * u, -200 * u),
        v(sky(0.18), Y - 2 * sc, 90 * sc, -H * 0.92),
        v(sky(0.39), Y + 12 * sc, 50 * sc, -H),
        v(sky(0.7), Y + 16 * sc, 10 * sc, -H),
        v(sky(1), Y - 2 * sc, -10 * sc, -H * 0.97),
        v(mix(hem, vw * 0.42, 0.62), Y - 6 * sc, -20 * sc, -H * 0.92),
        ...lip,
        ...down,
      ];
    },
    light: (phone, R, { sm }) => {
      const a = RB.tl * 0.72,
        b = sm;
      return (s) => io((s - a) / (b - a));
    },
    pace: (x) => 1.05 - 0.3 * ss(0.02, 0.14, x) + 0.35 * ss(0.14, 0.42, x) + 0.5 * ss(0.7, 1, x),
  };
  /* how far the front is x seconds after it left */
  const frontAt = (x) => {
      const T = RB.T;
      if (x <= 0) return RB.tl;
      if (x >= T[P]) return RB.len + G.Lf * 1.3 * Math.min(1, (x - T[P]) / 0.95);
      let a = 0,
        b = P;
      while (b - a > 1) {
        const m = (a + b) >> 1;
        T[m] <= x ? (a = m) : (b = m);
      }
      return mix(RB.S[a], RB.S[b], (x - T[a]) / (T[b] - T[a] || 1));
    },
    rowAt = (s) => {
      let a = 0,
        b = P;
      while (b - a > 1) {
        const m = (a + b) >> 1;
        RB.S[m] <= s ? (a = m) : (b = m);
      }
      return b;
    };

  /* the clock of the running paint; it simply goes on at rest */
  /* flow: since when the lanes run on by themselves; caps: how far they were */
  let rest = 0,
    flow = 0;
  const caps = [0, 0, 0, 0],
    wet = () => (t >= END || back ? END + rest : t) - G.tz - WET;

  /* ---------- stars ---------- */
  let STARS = [],
    SV = new Float32Array(1);
  const THROWN = 16;
  function seedStars() {
    let seed = 11;
    const rnd = () => (seed = (seed * 16807) % 2147483647) / 2147483647,
      { vw, hb, h1, le, phone, A, k } = G,
      clear = (b, x, y) => x < b[0] - 12 || x > b[2] + 12 || y < b[1] - 8 || y > b[3] + 8,
      n = phone ? 46 : Math.round(86 * Math.min(1.3, vw / 1440));
    STARS = [];
    for (let c = 0; STARS.length < n && c < 4000; c++) {
      const x = rnd() * vw,
        y = rnd() ** 1.15 * hb * (phone ? 0.66 : 0.56),
        r = rnd();
      if (
        clear(h1, x, y) &&
        clear(le, x, y) &&
        !(x > A.x + 200 * k && y > A.y + 60 * k) &&
        !(x > vw * 0.45 && y > hb * (phone ? 0.6 : 0.44))
      )
        STARS.push([x, y, 0.75 + r * r * r * 1.5, 0.35 + rnd() * 0.6, rnd(), rnd()]);
    }
    STARS.sort((a, b) => b[0] - a[0]);
    const thrown = [];
    for (let i = 0; i < THROWN && STARS.length; i++)
      thrown.push(STARS.splice(Math.min(STARS.length - 1, phone ? 0 : (i * 1.6) | 0), 1)[0]);
    STARS = [...thrown, ...STARS];
    SV = new Float32Array(STARS.length * 4);
  }

  /* ---------- the shape ---------- */
  /* Twelve points across: a little air, the two edges of each band, a little air. */
  const COL = 12,
    ATT = 14,
    V = new Float32Array((P + 1) * COL * ATT),
    IX = new Uint16Array(P * (COL - 1) * 6),
    AIR = [34, 1.6];
  {
    let n = 0;
    for (let j = 0; j < P; j++)
      for (let c = 0; c < COL - 1; c++) {
        const a = j * COL + c;
        IX.set([a, a + 1, a + COL, a + 1, a + COL + 1, a + COL], n);
        n += 6;
      }
  }
  const PX = new Float32Array(8),
    PY = new Float32Array(8);
  /* How far the tail has carried the light away: for the row of the ribbon at q the shift and turn against the pose at rest. Beyond the
   tip it is that of the tip a moment ago, and it fades: the light trails behind the tail. */
  const NOW = new Float32Array(4 * (TAIL.N + 1)),
    AGO = new Float32Array(4 * (TAIL.N + 1)),
    LAGS = 8,
    LAG = 0.034,
    TR = new Float32Array(3 * LAGS),
    CR = [0, 0, 0],
    a0 = [0, 0],
    a1 = [0, 0];
  const pose = () => {
    const w = pup.root();
    TAIL.sit(w.x - 590, w.y - 800, w.a);
    TAIL.spine(NOW, tail);
    const e = 4 * TAIL.N,
      R = TAIL.rest;
    for (let i = 0; i < LAGS; i++) {
      const o = i ? TAIL.spine(AGO, tail, i * LAG) : NOW;
      TR[3 * i] = o[e] - R[e];
      TR[3 * i + 1] = o[e + 1] - R[e + 1];
      TR[3 * i + 2] = o[e + 2] - R[e + 2];
    }
  };
  const carry = (q) => {
    if (q <= 1) {
      TAIL.on(NOW, q, 0, 0, a1);
      TAIL.on(TAIL.rest, q, 0, 0, a0);
      const [i, f] = TAIL.row(q),
        n = 4 * i + 2;
      CR[0] = a1[0] - a0[0];
      CR[1] = a1[1] - a0[1];
      CR[2] = mix(NOW[n] - TAIL.rest[n], NOW[n + 4] - TAIL.rest[n + 4], f);
      return 1;
    }
    const u = (q - 1) / 0.089,
      x = (u * u) / (u + 0.93),
      g = Math.min(LAGS - 1.001, x),
      i = g | 0,
      f = g - i,
      r = Math.round(g),
      d = g - r,
      wa = 0.5 * (0.5 - d) ** 2,
      wb = 0.75 - d * d,
      wc = 0.5 * (0.5 + d) ** 2,
      ia = Math.max(0, r - 1),
      ic = Math.min(LAGS - 1, r + 1),
      k = ss(0, 1, g);
    /* a quick flick of the tip runs up as a round wave, without corners */ for (let n = 0; n < 3; n++)
      CR[n] = mix(mix(TR[3 * i + n], TR[3 * i + 3 + n], f), wa * TR[3 * ia + n] + wb * TR[3 * r + n] + wc * TR[3 * ic + n], k);
    /* above the tip the light first goes on in the direction of the tail, then bends into its own way */ return (
      1 - ss(0, 1, (q - 1) / 0.88)
    );
  };
  /* beside the text of a phone it keeps to its own way */
  const hold = (j) => (G.phone ? ss(G.le[3] - 20, G.le[3] + 110, RB.HY[j]) : 1);
  /* the edges of the bands beside the tail, for the locks */
  const FB = new Float32Array((JL + 1) * 16);
  let jl = 0,
    J0 = 0;
  const hyp = (a, b) => Math.sqrt(a * a + b * b);
  /* fills V: x y | across, along, light, width | gap, brightness, in the lip: how much and which colour, cut | how much of it is there, how steep, along on the sky, - */
  function ribbon(t, c, head) {
    const { phone, sc, p } = G,
      sw = t < END - 0.6 || back,
      amp = (phone ? 7 : 25) * sc,
      KK = (phone ? 64 : 124) * sc ** 0.5,
      { GX, GY, GA } = WAVES,
      e0 = WAVES.from(),
      e1 = WAVES.to(),
      xl = G.LX[3],
      xr = G.LX[2];
    WAVES.time(t, c, !back);
    let n = 0,
      hp = 1e9,
      hq = 0,
      hl = 0,
      op = 1e9,
      sp = 0;
    jl = 0;
    /* below G.last there is only the paint, before J0 only the locks */ J0 = Math.max(0, rowAt(G.q1[0]) - 1);
    for (let j = 0; j <= G.last; j++) {
      const s = RB.S[j],
        age = back ? sat((head - s) / (RB.len * 0.3)) * 2 : t - UP - RB.T[j],
        wv = WAVES.row(j, s, back ? 9 : age),
        free = RB.F[j] * (1 - wv.own),
        K = RB.K[j],
        b = (1 - 3 * K) / 4;
      let hx = RB.HX[j],
        hy = RB.HY[j],
        ox = RB.OX[j],
        oy = RB.OY[j],
        m = RB.M[j],
        br = 1;
      /* the curtain rises behind the front */
      const g = sw ? 0.0 + io((age - 0.05) / RISE) : 1;
      if (g < 1) {
        const W = hyp(ox - hx, oy - hy),
          w0 = RB.W[P] + (W - RB.W[P]) * 0.14,
          q = 1 - (1 - w0 / W) * RB.M[j] * (1 - g);
        ox = hx + (ox - hx) * q;
        oy = hy + (oy - hy) * q;
        m *= 1 - 0.55 * (1 - g);
      }
      if (free > 0) {
        const ph = s / KK - c * 0.2,
          p2 = ph * 0.47 + c * 0.07 + 2.1,
          z = (Math.sin(ph) + 0.55 * Math.sin(p2)) * free,
          tx = amp * (phone ? 0.7 : 1.1) * (Math.cos(ph) + 0.8 * Math.cos(p2)) * free;
        hx += tx;
        hy += amp * 0.56 * z;
        ox += tx * 0.75 + amp * 1.2 * Math.cos(ph - 0.6) * free;
        oy -= amp * 0.5 * z;
        br = 1 + free * (0.11 * z + 0.11 * Math.sin(ph - 0.5));
      }
      /* waves.js: along the way the light travels, depth away from the outer edge */
      let lx = hx,
        ly = hy;
      {
        let nx = RB.OX[j] - RB.HX[j],
          ny = RB.OY[j] - RB.HY[j];
        const l = 1 / (hyp(nx, ny) || 1);
        nx *= l;
        ny *= l;
        const x = ny * wv.along - nx * wv.depth,
          y = -nx * wv.along - ny * wv.depth;
        hx += x;
        hy += y;
        ox += x + ny * wv.lean + nx * wv.tall;
        oy += y - nx * wv.lean + ny * wv.tall;
        br *= wv.bright;
        lx = hx + ny * wv.loop;
        ly = hy - nx * wv.loop;
      }
      /* the sheet never lies over itself, neither at its hem nor at its upper edge */
      if (wv.own > 0.2) {
        const st = 0.12 * (s - sp),
          dy = hy - hq,
          to = hp - st - (dy > 0 ? (dy * (ox - hx)) / Math.max(9, hy - oy) : dy * hl);
        if (hx > to) {
          const d = to - hx;
          hx += d;
          lx += d;
          ox += d * 0.5;
        }
        if (ox > op - st) ox = op - st;
      }
      hp = hx;
      hq = hy;
      hl = (ox - hx) / Math.max(9, hy - oy);
      op = ox;
      sp = s;
      for (let i = 0; i < 4; i++) {
        const a = i * (b + K);
        PX[2 * i] = mix(hx, ox, a);
        PY[2 * i] = mix(hy, oy, a);
        PX[2 * i + 1] = mix(hx, ox, a + b);
        PY[2 * i + 1] = mix(hy, oy, a + b);
      }
      /* it hangs on the tail */
      if (RB.Q[j] < 1.88) {
        const w = carry(RB.Q[j]) * hold(j),
          q = RB.Q[j],
          cs = Math.cos(CR[2] * w),
          sn = Math.sin(CR[2] * w),
          e = 4 * TAIL.N,
          up = q < 1 ? 0 : 1,
          mx = G.A.x + (up ? TAIL.rest[e] : a0[0]) * G.k,
          my = G.A.y + (up ? TAIL.rest[e + 1] : a0[1]) * G.k,
          X = mx + CR[0] * G.k * w,
          Y = my + CR[1] * G.k * w;
        for (let i = 0; i < 8; i++) {
          const x = PX[i] - mx,
            y = PY[i] - my;
          PX[i] = X + x * cs - y * sn;
          PY[i] = Y + x * sn + y * cs;
        }
        {
          const x = lx - mx,
            y = ly - my;
          lx = X + x * cs - y * sn;
          ly = Y + x * sn + y * cs;
        }
        /* a few rows more than are seen, for the rounding in brush() */ if (j <= JL && s <= G.q1[1] + 60) {
          for (let i = 0; i < 8; i++) {
            FB[16 * j + 2 * i] = PX[i];
            FB[16 * j + 2 * i + 1] = PY[i];
          }
          jl = j;
        }
      }
      if (j < J0) {
        n += COL * ATT;
        continue;
      }
      /* cut: where across the ribbon it begins. At the front the bands end one after the other in long points, as in the logo */
      const d = (head - s) / G.Lf,
        cut = t >= END && !back ? -9 : d < 0 ? 1 - 6 * d : d < 1 ? 1 - d ** mix(0.72, 0.5, m) : 1 - d,
        LK = RB.LK[j],
        LU = RB.LU[j];
      /* the front is never an edge; to the left of the lip the light runs out into the sky, further up sooner */
      const nose = ss(0, G.Lf * 0.22, head - s);
      let ux = PX[7] - PX[0],
        uy = PY[7] - PY[0];
      const W = hyp(ux, uy) || 1;
      ux /= W;
      uy /= W;
      const e = mix(AIR[1], AIR[0], m);
      for (let q = 0; q < COL; q++) {
        let x, y, v;
        const i = q - 2,
          z = i < 0 ? 0 : i > 7 ? 7 : i;
        x = PX[z];
        y = PY[z];
        v = (z >> 1) * (b + K) + (z & 1) * b;
        if (q < 2) {
          const h = q ? e * 0.4 : e;
          x -= ux * h;
          y -= uy * h;
          v = -h / W;
        }
        if (q > 9) {
          const h = q > 10 ? e * 1.6 : e * 0.6;
          x += ux * h;
          y += uy * h;
          v = 1 + h / W;
        }
        const u = v < 0 ? 0 : v > 1 ? 1 : v;
        V[n] = x;
        V[n + 1] = y;
        V[n + 2] = v;
        V[n + 3] = s;
        V[n + 4] = m;
        V[n + 5] = W;
        V[n + 6] = K;
        V[n + 7] = br;
        V[n + 8] = LK;
        V[n + 9] = cut;
        V[n + 10] = nose * ss(xl + (xr - xl) * 0.1 + u * 2.6 * p, xr + (phone ? 0.8 : 0.6) * p + u * (phone ? 4.2 : 7) * p, hx);
        V[n + 11] = 1;
        V[n + 12] = s + wv.along * 0.62;
        V[n + 13] = LU;
        n += ATT;
      }
      if (j >= e0 && j <= e1) {
        GX[j] = lx;
        GY[j] = ly;
        const hh = Math.max(G.h1[0] - lx, lx - G.h1[2], 0) / 60,
          hv = Math.max(G.h1[1] - ly, ly - G.h1[3] + 4, 0) / 34;
        GA[j] =
          Math.min(1, wv.own * 1.6) *
          (1 - 0.94 * Math.exp(-2.2 * (hh * hh + hv * hv))) *
          br *
          mix(0.34, 0.7, ss(0.62, 1.35, br)) *
          nose *
          (1 - ss(-0.3, -0.02, cut)) *
          (1 - ss(0, 0.75, LK));
      }
    }
    /* where the hem runs steeply it is as soft sideways as it is downwards */
    const R = COL * ATT;
    for (let j = Math.max(J0, e0) + 1; j < Math.min(e1, G.last); j++) {
      const a = (j - 1) * R + 2 * ATT,
        z = a + 2 * R,
        dx = V[z] - V[a],
        dy = V[z + 1] - V[a + 1],
        q =
          1 +
          (Math.max(1, Math.min(5, hyp(dx, dy) / Math.max(0.2 * Math.abs(dy) + 0.01, Math.abs(dx)))) - 1) *
            Math.min(1, WAVES.own(j) * 1.5);
      for (let i = 0; i < COL; i++) V[j * R + i * ATT + 11] = q;
    }
    WAVES.thread(Math.min(G.last, rowAt(head)));
    drip.G.T.forEach((o, i) => {
      const n = Math.min(o[1], G.last - 1) * R + 2 * ATT;
      LY[i] = V[n + 1];
    });
  }
  const LY = [0, 0, 0, 0];

  /* ---------- light ---------- */
  let gl = null,
    back = 0,
    grain = 1 / 255,
    U = {},
    pr,
    ps,
    buf,
    ibuf,
    sbuf,
    level = 0,
    lost = false;
  const VS =
    'attribute vec2 p;attribute vec4 d;attribute vec4 e;uniform vec2 R;varying vec4 D;varying vec4 E;varying vec2 P;void main(){P=p;D=d;E=e;gl_Position=vec4(p/R*vec2(2,-2)+vec2(-1,1),0,1);}';
  /* D: across (0 hem, 1 outer edge), way along, light, width in pixels. E: gap, brightness, handed over to the page. Then handed over, and from where across it is there. */
  const VR =
    'attribute vec2 p;attribute vec4 d;attribute vec4 e;attribute vec4 o;uniform vec2 R;varying vec4 D;varying vec4 E;varying vec4 O;varying vec2 P;void main(){P=p;D=d;E=e;O=o;gl_Position=vec4(p/R*vec2(2,-2)+vec2(-1,1),0,1);}';
  const FS = `#extension GL_OES_standard_derivatives : enable
precision highp float;varying vec4 D;varying vec4 E;varying vec4 O;varying vec2 P;uniform vec3 c0,c1,c2,c3;uniform vec4 h1;uniform float T,DI;uniform vec4 B;uniform vec2 R;uniform sampler2D N;
float n1(float x){return texture2D(N,vec2(x/64.,.5)).r;}
float S(float x,float w){x=clamp(x/w+.5,0.,1.);return x*x*(3.-2.*x);}
void main(){if(O.x<.004)discard;float v=D.x,x=D.y,m=clamp(D.z,0.,1.),W=D.w,g=E.x,b=(1.-3.*g)*.25,q=b+g,px=1.35*max(length(vec2(dFdx(v),dFdy(v))),1e-5);
 float v1=clamp(v,0.,1.),m2=m*m;
 /* the four bands: their edges melt as the light grows, the gaps close by themselves */
 float w=max(px,.42*m*sqrt(m)),u=mix(v,pow(v1,.72)*1.06,m2);
 /* in the lip the colours turn: green on the right, violet on the left, as they will run down */
 u=mix(u,(O.w+.5)*.25+v1*.5,E.z*(1.-smoothstep(.02,.34,v1)));
 vec3 a=vec3(S(u-b,w),S(u-q-b,w),S(u-2.*q-b,w)),z=vec3(S(u-q,w),S(u-2.*q,w),S(u-3.*q,w));
 vec4 k=vec4(1.-a.x,z.x-a.y,z.y-a.z,z.z);float all=k.x+k.y+k.z+k.w;
 vec3 C=(c0*k.x+c1*k.y+c2*k.z+c3*k.w)/max(all,.001);all=mix(all,1.,m2);
 /* the hem stays a line, the outer edge runs out into the sky */
 float sh=max(px,m*13.*O.y/W),so=max(px,.62*m);
 float A=all*S(v-.35*(sh-px),sh)*(1.-S(v-1.+.5*(so-px),so));
 /* light: strongest just above the hem, then it fades upwards, ray by ray */
 float r=O.z,slow=n1(r*.0062-T*.05),ray=n1(r*.024+T*.10+slow*2.5),fine=n1(r*.105-T*.19),run=n1(r*.0031+T*.06+20.);
 float up=smoothstep(.02,.40,v1),reach=.50+.34*slow+.35*mix(.5,ray,m2);
 float I=exp(-m*(v1/reach*.74-.18))*mix(1.,(.45+1.15*ray*ray+.45*fine),up*m2*m2)*mix(1.,.74+.62*run,m2)*E.y;I=mix(I,I*1.6/(I+.72),m2);
 float y=v*W,h=(y-8.)/10.,hem=exp(-h*h)*m2*(.15+.85*run*run);
 hem*=1.-E.z*.7;vec3 L=C*(I+hem*.30)+vec3(hem*.10);
 float al=clamp(I*(1.-.35*m)+hem*.2,0.,1.);
 A*=O.x;L*=A;al*=A;
 /* a breath of glow below the hem, under everything */
 float o=exp(-abs(y)/12.)*m2*.20*O.x*(1.-smoothstep(16.,34.,-y));
 L+=mix(c0,C,E.z)*o*(1.-al);al+=o*.4*(1.-al);
 /* the front: the bands end one after the other in long points, as the tail does */
 float sc=max(px,.5*m),f=S(v-E.w*(1.+sc)+.5*sc,sc);L*=f;al*=f;
 /* the title stays easy to read, and so does the bar at the top */
 /* on a phone the light begins right under the letters, lower only round the tail of the g, so that no straight step is seen */
 float gq=(P.x-mix(h1.x,h1.z,.80))/((h1.z-h1.x)*.13),pd=R.x<700.?mix(9.,-8.,exp(-gq*gq)):26.;
 vec2 t=vec2(max(max(h1.x+16.-P.x,P.x-h1.z+16.),0.)/max(90.,R.x*.17),max(max((h1.y+16.-P.y)/125.,(P.y-h1.w+pd)/(R.x<700.?40.:92.)),0.));float far=1.-exp(-2.6*dot(t,t)),lm=smoothstep(0.,.3,m);L*=mix(1.,mix(.84,1.,far)*mix(.80,1.,smoothstep(38.,112.,P.y)),lm);
 float ca=.082*pow(61.,far);L*=mix(1.,sqrt(ca/(ca+dot(L*L,vec3(.2126,.7152,.0722)))),lm);
 /* below, the light is still in the locks */
 {float o=1.-smoothstep(B.x,B.y,x);o=1.-o*o;L*=o;al*=o;}
 L+=(fract(sin(dot(P,vec2(12.98,78.23)))*43758.5)-.5)*DI*2.*step(.002,al)*m;
 /* a picture file cannot hold light brighter than its cover */
 if(DI==0.)al=max(al,max(L.r,max(L.g,L.b)));
 /* never more colour than cover: Safari does not hold the sum below white, it turns over to green and orange */
 L=clamp(L,0.,1.);gl_FragColor=vec4(L,max(al,max(L.r,max(L.g,L.b))));}`;
  /* ---------- fur and locks ---------- */
  const glf = (x) => x.toFixed(3),
    locks = (L) => L.map((l) => `w=max(w,K(x,v,vec4(${l.slice(0, 4).map(glf)}),${glf(l[4])}));`).join('');
  /* D: q, across, how much the edge covers, how far the fur is behind. E.x: 1 the shadow on the snow */
  const FB1 = `#extension GL_OES_standard_derivatives : enable
precision highp float;varying vec4 D;varying vec4 E;varying vec2 P;uniform vec3 c0,c1,c2,c3,f0,f1,f2;uniform vec4 H;uniform vec4 Q;uniform float T;uniform sampler2D N;
float n1(float x){return texture2D(N,vec2(x/64.,.5)).r;}
float K(float x,float v,vec4 l,float w){float u=clamp((x-l.x)/(l.y-l.x),0.,1.);return w*pow(sin(3.14159*pow(.16+.84*u,1.25)),.9)*(1.-.25*u)*step(l.x,x)*step(x,l.y)-abs(v-mix(l.z,l.w,u*u))-step(l.y,x);}
void main(){if(E.x>.5){float a=1.-smoothstep(.25,1.,length(D.xy));a*=D.z*.20;gl_FragColor=vec4(vec3(.06,.10,.24)*a,a);return;}
 float x=D.x,v=D.y+D.w,w=v-(.14+.95*smoothstep(.52,.97,x)),pv=1.35*max(length(vec2(dFdx(D.y),dFdy(D.y))),1e-4);${locks(TAIL.SOFT)}float so=clamp(w/pv+.5,0.,1.);
 w=v-(.50+.62*smoothstep(.40,.80,x));${locks(TAIL.DEEP)}float de=clamp(w/pv+.5,0.,1.);
 vec3 C=mix(mix(f0,f1,so),f2,de);
 /* the body throws its shadow on the root */
 {float y=(clamp((P.y-Q.y)/Q.z,470.,925.)-750.)/200.,X=(P.x-Q.x)/Q.z-((((((-32.7*y-50.7)*y+39.8)*y+22.7)*y-87.5)*y+50.5)*y+665.6),e=max(1.2/Q.z,.5);C=mix(C,mix(C,vec3(.10,.15,.30),.20),1.-smoothstep(-e,e,X));}
 /* the light in the strands glows into the white */
 vec4 g=vec4(${TAIL.LANE.map(glf)})*(.45+.55*smoothstep(.08,.55,x))+.055*sin(x*8.5+vec4(0.,1.9,3.8,5.7));g=(D.y-g)/(.17+.10*x);g=exp(-g*g)*smoothstep(vec4(0.),vec4(.16),H-x)*smoothstep(.05,.62,x);
 float s=g.x+g.y+g.z+g.w;vec3 L=(c0*g.x+c1*g.y+c2*g.z+c3*g.w)/max(s,.001);s=min(1.,s)*Q.w*(.75+.5*n1(x*5.-T*.55));
 C=mix(C,mix(C*L*1.12,L,.35),.62*s);
 gl_FragColor=vec4(C,1.)*D.z;}`;
  /* D: across (1 the edge of the strand), way along, strength, half its width. E: which strand, q, how much of it still lies in the fur, distance to the head of the light */
  const FL = `precision highp float;varying vec4 D;varying vec4 E;varying vec2 P;uniform vec3 c0,c1,c2,c3;uniform vec4 J;uniform float T;uniform sampler2D N;
float n1(float x){return texture2D(N,vec2(x/64.,.5)).r;}
void main(){float e=D.x,a=abs(e),i=E.x,q=E.y,f=E.z;vec3 C=i<.5?c0:i<1.5?c1:i<2.5?c2:c3;
 /* silk: a few broad soft folds along the lock, and light that runs through them from the root up */
 float si=n1(e*1.15+i*9.+q*1.7+T*.06),si2=n1(e*2.7+i*5.+40.-q*1.1),run=n1(q*7.5-T*.95+i*6.),z=n1(q*2.6-T*.32+i*3.+20.);
 float body=1.-smoothstep(mix(.62,.15,f),1.18,a),halo=exp(-a*a*.95)*.34*smoothstep(2.1,1.4,a);
 float I=body*(.50+.34*si+.26*si2)*(.80+.36*run);float hot=exp(-pow((e+.30-.5*(z-.5))/mix(.34,.42,f),2.))*(.10+.75*run*run)*mix(.42,.80,f);
 float al=clamp((I*.92+hot*.25)*mix(1.,.74,f)+halo*(.6+.6*z),0.,1.);
 vec3 L=C*min(1.,I*1.10+halo)+vec3(hot)*(.35+.4*f)*body;L=min(L,vec3(al)*1.25);
 float k=D.z*smoothstep(0.,1.,E.w/70.);
 /* the head of the light, and before it the first shimmer: cold, almost white */
 float h=E.w/26.;float hd=exp(-(h-1.)*(h-1.))*J.y;vec3 O=(L*k+(C*.55+.45)*hd*body*D.z*.9);float A=clamp(al*k+hd*body*D.z*.9,0.,1.);
 float w=(D.y-J.x+i*34.)/46.,wi=exp(-w*w)*J.z*body*(1.-k)*(1.-smoothstep(.74,.96,q))*smoothstep(.2,.8,f);vec3 ice=vec3(.42,.80,1.);O=O*(1.-wi*.62)+ice*wi*.62;A=A*(1.-wi*.62)+wi*.62;
 O=clamp(O,0.,1.);gl_FragColor=vec4(O,max(A,max(O.r,max(O.g,O.b))));}`;
  const BC = 7,
    BR = TAIL.N + 1,
    BT = 10,
    BV = new Float32Array((BR * (BC + 2) + 4 + 4 * (JL + 1) * 2) * BT),
    BI = [],
    LI = [],
    LV0 = BR * (BC + 2) + 4;
  for (let j = 0; j < BR - 1; j++)
    for (let c = 0; c < BC + 1; c++) {
      const a = j * (BC + 2) + c,
        b = a + BC + 2;
      BI.push(a, a + 1, b, a + 1, b + 1, b);
    }
  {
    const a = BR * (BC + 2);
    BI.unshift(a, a + 1, a + 2, a + 1, a + 3, a + 2);
  }
  for (let j = 0; j < JL; j++)
    for (const i of [0, 1, 2, 3]) {
      const a = LV0 + (j * 4 + i) * 2;
      LI.push(a, a + 1, a + 8, a + 1, a + 9, a + 8);
    } /* row by row, so that the number of rows is the number drawn */
  const Y1 = new Float32Array(7),
    Y2 = new Float32Array(7);
  let bb,
    bi,
    pb,
    pl,
    FUR = [],
    UB = {},
    UL = {};
  const HD = [0, 0, 0, 0],
    pa = [0, 0],
    pb2 = [0, 0],
    CX = new Float32Array((JL + 1) * 4),
    CY = new Float32Array((JL + 1) * 4),
    CW = new Float32Array((JL + 1) * 4),
    SM = new Float32Array((JL + 1) * 4);
  const FAR = [0, 1, 2, 3].map((i) => (1 - (i + 0.5) / 4) ** 1.67);
  function brush(t, c, head) {
    const { A, k, vw, hb } = G,
      N = TAIL.N,
      z = cv.width / vw;
    let n = 0;
    /* fur: the outline first, then a fringe of one pixel around it. The marks in the fur come a little later than the tail */
    tail.was(0.02, Y2);
    tail.was(0.1, Y1);
    const e = 0.65 / z,
      X = (q) => A.x + q * k,
      Y = (q) => A.y + q * k;
    for (let j = 0; j <= N; j++) {
      const o = 4 * j,
        late = ss(0.05, 0.5, TAIL.Q[j]),
        x = NOW[o],
        y = NOW[o + 1],
        h = NOW[o + 2],
        w = NOW[o + 3],
        nx = -Math.sin(h),
        ny = Math.cos(h),
        p = 4 * Math.max(0, j - 1),
        r = 4 * Math.min(N, j + 1),
        sl = (NOW[r + 3] - NOW[p + 3]) / (Math.hypot(NOW[r] - NOW[p], NOW[r + 1] - NOW[p + 1]) || 1),
        g = 1 / Math.hypot(1, sl),
        tx = -ny * -1,
        ty = -nx;
      const fx = Math.cos(h),
        fy = Math.sin(h),
        q = TAIL.Q[j],
        lag = Math.max(-0.22, Math.min(0.22, (TAIL.turn(Y2, j) - TAIL.turn(Y1, j)) * 0.62)) * late;
      for (let c = 0; c < BC + 2; c++) {
        const m = c < 1 ? -1 : c > BC ? 1 : ((c - 1) / (BC - 1)) * 2 - 1,
          d = c < 1 ? 1 : c > BC ? 1 : c === 1 || c === BC ? -1 : 0,
          a = Math.sign(m),
          ex = (nx * a - fx * sl) * g * e * d,
          ey = (ny * a - fy * sl) * g * e * d;
        BV[n] = X(x + nx * w * m) + ex;
        BV[n + 1] = Y(y + ny * w * m) + ey;
        BV[n + 2] = q;
        BV[n + 3] = m;
        BV[n + 4] = d > 0 ? 0 : 1;
        BV[n + 5] = lag * (1 - m * m * 0.6);
        BV[n + 6] = 0;
        n += BT;
      }
    }
    /* when the lights stand, most of the brush is white again and the strands only shimmer in it */
    const calmer = back || t >= END ? 1 : ss(UP + 1.2, UP + 4.2, t);
    /* its shadow on the snow */
    {
      let lo = 0,
        x0 = 0;
      for (let j = 6; j <= N; j++) {
        const y = NOW[4 * j + 1] + Math.cos(NOW[4 * j + 2]) * NOW[4 * j + 3];
        if (y > lo) {
          lo = y;
          x0 = NOW[4 * j] - Math.sin(NOW[4 * j + 2]) * NOW[4 * j + 3];
        }
      }
      const near = sat(1 - (944 - lo) / 260);
      for (const [a, b] of [
        [-1, -1],
        [1, -1],
        [-1, 1],
        [1, 1],
      ]) {
        BV[n] = X(x0 + a * (150 + 70 * near));
        BV[n + 1] = Y(944 + b * 13);
        BV[n + 2] = a;
        BV[n + 3] = b;
        BV[n + 4] = near;
        BV[n + 5] = 0;
        BV[n + 6] = 1;
        n += BT;
      }
    }
    /* how far the light has come in each strand */
    const all = t >= END && !back,
      Lf = G.Lf;
    for (let i = 0; i < 4; i++)
      HD[i] = all
        ? 1e6
        : back
          ? Math.max(RB.tl, head - Lf * FAR[i])
          : t < UP
            ? warm
              ? RB.tl
              : RB.tl * io((t - WAKE - 0.42 - i * 0.17) / 1.02)
            : Math.max(RB.tl, head - Lf * FAR[i] * ss(0, 0.5, t - UP));
    /* locks: in the fur they follow the tail, in the air the ribbon */
    for (let j = 0; j <= jl; j++)
      for (let i = 0; i < 4; i++) {
        const f = 16 * j + 4 * i,
          ax = (FB[f] + FB[f + 2]) / 2,
          ay = (FB[f + 1] + FB[f + 3]) / 2,
          bx = FB[f + 2] - FB[f],
          by = FB[f + 3] - FB[f + 1],
          m = 4 * j + i,
          l = LF[m];
        TAIL.put(NOW, RA[j], RF[j], ST[m], pa);
        CX[m] = mix(X(pa[0]), ax, l);
        CY[m] = mix(Y(pa[1]), ay, l);
        CW[m] = mix(RW[j], Math.sqrt(bx * bx + by * by) * 0.525, LW[m]);
      }
    /* where tail and air meet the way is rounded off */
    for (const C of [CX, CY])
      for (let k = 0; k < 2; k++) {
        SM.set(C);
        const H = 9;
        for (let i = 0; i < 4; i++) {
          let a = 0;
          for (let j = 0; j <= 2 * H; j++) a += SM[4 * j + i];
          for (let j = H; j <= jl - H; j++) {
            const w = RS[j];
            if (w) C[4 * j + i] = mix(SM[4 * j + i], a / (2 * H + 1), w);
            a += (SM[4 * (j + H + 1) + i] || 0) - SM[4 * (j - H) + i];
          }
        }
      }
    /* in a narrow bend they are narrower, so that they never fold over themselves */
    for (let j = 4; j <= jl - 4; j++)
      for (let i = 0; i < 4; i++) {
        const m = 4 * j + i,
          x1 = CX[m] - CX[m - 16],
          y1 = CY[m] - CY[m - 16],
          x2 = CX[m + 16] - CX[m],
          y2 = CY[m + 16] - CY[m],
          b = (Math.sqrt(x1 * x1 + y1 * y1) + Math.sqrt(x2 * x2 + y2 * y2)) / 2,
          a = Math.abs(Math.atan2(x1 * y2 - y1 * x2, x1 * x2 + y1 * y2));
        if (a > 0.02) {
          const r = (b / a) * 0.42;
          CW[m] *= r / Math.sqrt(CW[m] * CW[m] + r * r);
        }
      }
    n = LV0 * BT;
    for (let j = 0; j <= jl; j++) {
      const q = RB.Q[j],
        s = RB.S[j],
        u = Math.max(0, j - 3),
        d = Math.min(jl, j + 3),
        near = ss(mix(0.05, 0.34, calmer), mix(0.6, 0.9, calmer), q) * RFADE[j];
      for (let i = 0; i < 4; i++) {
        const m = 4 * j + i;
        let dx = CX[4 * d + i] - CX[4 * u + i],
          dy = CY[4 * d + i] - CY[4 * u + i];
        const l = Math.sqrt(dx * dx + dy * dy) || 1,
          w = CW[m],
          R = (w * 2.1 + 5 * k) / w;
        dx /= l;
        dy /= l;
        for (const a of [-1, 1]) {
          BV[n] = CX[m] - dy * a * w * R;
          BV[n + 1] = CY[m] + dx * a * w * R;
          BV[n + 2] = a * R;
          BV[n + 3] = s;
          BV[n + 4] = near;
          BV[n + 5] = w;
          BV[n + 6] = i;
          BV[n + 7] = q;
          BV[n + 8] = LL[m];
          BV[n + 9] = HD[i] - s;
          n += BT;
        }
      }
    }
    gl.bindBuffer(gl.ARRAY_BUFFER, bb);
    gl.bufferSubData(gl.ARRAY_BUFFER, 0, BV.subarray(0, n));
    gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, bi);
    const use = (p, U) => {
      gl.useProgram(p);
      [
        ['p', 2, 0],
        ['d', 4, 8],
        ['e', 4, 24],
      ].forEach(([q, s, o]) => {
        const l = gl.getAttribLocation(p, q);
        if (l >= 0) {
          gl.enableVertexAttribArray(l);
          gl.vertexAttribPointer(l, s, gl.FLOAT, false, 4 * BT, o);
        }
      });
      gl.uniform2f(U.R, vw, hb);
      gl.uniform1f(U.T, c % 640);
      for (let i = 0; i < 4; i++) gl.uniform3fv(U['c' + i], LANE[i]);
    };
    const qh = HD.map((s) => {
        if (s >= RB.S[jl]) return 9;
        const j = rowAt(s);
        return RB.Q[j];
      }),
      wake = t < UP && !back && !warm ? ss(WAKE, WAKE + 0.25, t) * (1 - ss(WAKE + 1.3, WAKE + 1.7, t)) : 0,
      lit = mix(1, 0.36, calmer);
    use(pb, UB);
    gl.uniform4f(UB.H, ...qh);
    {
      const w = pup.root();
      gl.uniform4f(UB.Q, A.x + (w.x - 590) * k, A.y + (w.y - 800) * k, k, lit);
    }
    for (let i = 0; i < 3; i++) gl.uniform3fv(UB['f' + i], FUR[i]);
    gl.drawElements(gl.TRIANGLES, BI.length, gl.UNSIGNED_SHORT, 0);
    use(pl, UL);
    gl.uniform4f(UL.J, RB.tl * 1.5 * sat((t - WAKE) / 1.45), all || back ? 0 : 1, wake, lit);
    gl.drawElements(gl.TRIANGLES, Math.max(0, jl) * 24, gl.UNSIGNED_SHORT, BI.length * 2);
  }
  const PV =
      'attribute vec4 s;uniform vec2 R;uniform float Z;varying float A;void main(){A=s.w;gl_Position=vec4(s.xy/R*vec2(2,-2)+vec2(-1,1),0,1);gl_PointSize=s.z*2.*Z+1.5;}',
    PF =
      'precision mediump float;varying float A;void main(){float d=length(gl_PointCoord-.5)*2.;float a=A*(1.-smoothstep(.55,1.,d));gl_FragColor=vec4(.875,.905,.953,1.)*a;}';
  const prog = (v, f) => {
    const p = gl.createProgram();
    for (const [t, s] of [
      [gl.VERTEX_SHADER, v],
      [gl.FRAGMENT_SHADER, f],
    ]) {
      const x = gl.createShader(t);
      gl.shaderSource(x, s);
      gl.compileShader(x);
      gl.attachShader(p, x);
    }
    gl.linkProgram(p);
    if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw Error(gl.getProgramInfoLog(p) || 'gl');
    return p;
  };
  const col = (n) => getComputedStyle(hero).getPropertyValue(n).trim(),
    hex = (h) => {
      const c = document.createElement('canvas').getContext('2d');
      c.fillStyle = h;
      return [1, 3, 5].map((i) => parseInt(c.fillStyle.slice(i, i + 2), 16) / 255);
    };
  let LANE = [],
    warm = 0;
  function start() {
    if (gl || lost) return !!gl;
    try {
      gl = cv.getContext('webgl', { antialias: false, premultipliedAlpha: true, alpha: true, powerPreference: 'default' });
      if (!gl || gl.isContextLost()) throw 0;
      if (!gl.getExtension('OES_standard_derivatives')) throw 0;
      pr = prog(VR, FS);
      ps = prog(PV, PF);
      drip.start(gl, prog);
      for (const n of ['R', 'c0', 'c1', 'c2', 'c3', 'h1', 'T', 'DI', 'N', 'B']) U[n] = gl.getUniformLocation(pr, n);
      for (const n of ['R', 'Z']) U['s' + n] = gl.getUniformLocation(ps, n);
      buf = gl.createBuffer();
      gl.bindBuffer(gl.ARRAY_BUFFER, buf);
      gl.bufferData(gl.ARRAY_BUFFER, V.byteLength, gl.DYNAMIC_DRAW);
      ibuf = gl.createBuffer();
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, ibuf);
      gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, IX, gl.STATIC_DRAW);
      sbuf = gl.createBuffer();
      pb = prog(VS, FB1);
      pl = prog(VS, FL);
      for (const n of ['R', 'T', 'N', 'H', 'Q', 'c0', 'c1', 'c2', 'c3', 'f0', 'f1', 'f2']) UB[n] = gl.getUniformLocation(pb, n);
      for (const n of ['R', 'T', 'N', 'J', 'c0', 'c1', 'c2', 'c3']) UL[n] = gl.getUniformLocation(pl, n);
      bb = gl.createBuffer();
      gl.bindBuffer(gl.ARRAY_BUFFER, bb);
      gl.bufferData(gl.ARRAY_BUFFER, BV.byteLength, gl.DYNAMIC_DRAW);
      bi = gl.createBuffer();
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, bi);
      gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, new Uint16Array([...BI, ...LI]), gl.STATIC_DRAW);
      /* noise along a line, smoothed once here instead of in every pixel */
      let s = 7;
      const rnd = () => (s = (s * 16807) % 2147483647) / 2147483647,
        K = [...Array(64)].map(rnd),
        W = 2048,
        D = new Uint8Array(W);
      for (let i = 0; i < W; i++) {
        const x = i / 32,
          a = x | 0,
          f = x - a;
        D[i] = 255 * mix(K[a], K[(a + 1) % 64], f * f * f * (f * (6 * f - 15) + 10));
      }
      gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
      gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.LUMINANCE, W, 1, 0, gl.LUMINANCE, gl.UNSIGNED_BYTE, D);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.REPEAT);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
      gl.enable(gl.BLEND);
      gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
      LANE = [1, 2, 3, 4].map((i) => hex(col('--lane-' + i)));
      FUR = ['--fur-white', '--fur-soft', '--fur-deep'].map((n) => hex(col(n)));
      return true;
    } catch (e) {
      console.warn('sky', e);
      gl = null;
      lost = true;
      return false;
    }
  }
  function shine(t, c, head) {
    const { vw, hb } = G,
      z = Math.min(devicePixelRatio || 1, 2, Math.sqrt(2e6 / (vw * hb))) * [1, 0.75, 0.55, 0.42][level],
      W = Math.round(vw * z),
      H = Math.round(hb * z);
    if (cv.width !== W || cv.height !== H) {
      cv.width = W;
      cv.height = H;
      /* whole pixels: the height of the section may be a fraction, and light and fur would part */ cv.style.height = hb + 'px';
    }
    gl.viewport(0, 0, W, H);
    gl.clearColor(0, 0, 0, 0);
    gl.clear(gl.COLOR_BUFFER_BIT);
    /* stars, and the crystals the tail throws up: they become stars */
    {
      const { A, k, phone } = G;
      STARS.forEach((s, i) => {
        let x = s[0],
          y = s[1],
          r = s[2],
          o = s[3] * (0.82 + 0.18 * Math.sin(c * (0.5 + s[4]) + s[5] * 40));
        const f = (t - UP + 0.02 - 0.3 * s[4]) / (1.5 + 0.7 * s[5]);
        if (i < THROWN) {
          if (f < 1) {
            const u = out3(f),
              x0 = A.x + (860 + 230 * s[4]) * k,
              y0 = A.y + (330 + 210 * s[5]) * k;
            x = mix(x0, x, phone ? u ** 4 : u) + Math.sin(Math.PI * u) * 30 * (s[5] + 0.1);
            y = mix(y0, y, u);
            r = mix(1.5 + 1.7 * s[5], r, ss(0.3, 1, u));
            o = f <= 0 ? 0 : ss(0, 0.06, f) * mix(1, o, u);
          }
        } else o *= mix(0.4, 1, ss(UP + 0.1, UP + 2.1, t));
        /* they pass text without disturbing it */
        for (const b of [G.h1, G.le]) if (x > b[0] - 12 && x < b[2] + 20 && y > b[1] - 8 && y < b[3] + 8) o *= 0.06;
        SV[4 * i] = x;
        SV[4 * i + 1] = y;
        SV[4 * i + 2] = r;
        SV[4 * i + 3] = o;
      });
      gl.useProgram(ps);
      gl.bindBuffer(gl.ARRAY_BUFFER, sbuf);
      gl.bufferData(gl.ARRAY_BUFFER, SV, gl.DYNAMIC_DRAW);
      const l = gl.getAttribLocation(ps, 's');
      for (let i = 0; i < 3; i++) gl.disableVertexAttribArray(i);
      gl.enableVertexAttribArray(l);
      gl.vertexAttribPointer(l, 4, gl.FLOAT, false, 16, 0);
      gl.uniform2f(U.sR, vw, hb);
      gl.uniform1f(U.sZ, W / vw);
      gl.drawArrays(gl.POINTS, 0, STARS.length);
      gl.disableVertexAttribArray(l);
    }
    pose();
    ribbon(t, c, head);
    brush(t, c, head);
    gl.useProgram(pr);
    gl.bindBuffer(gl.ARRAY_BUFFER, buf);
    const j1 = Math.min(G.last, rowAt(head));
    gl.bufferData(gl.ARRAY_BUFFER, V.subarray(J0 * COL * ATT, (Math.max(J0, j1) + 1) * COL * ATT), gl.STREAM_DRAW);
    gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, ibuf);
    [
      ['p', 2, 0],
      ['d', 4, 8],
      ['e', 4, 24],
      ['o', 4, 40],
    ].forEach(([q, s, o]) => {
      const l = gl.getAttribLocation(pr, q);
      if (l >= 0) {
        gl.enableVertexAttribArray(l);
        gl.vertexAttribPointer(l, s, gl.FLOAT, false, 4 * ATT, o);
      }
    });
    gl.uniform2f(U.R, vw, hb);
    gl.uniform1f(U.T, c);
    gl.uniform1f(U.DI, grain);
    gl.uniform4f(U.B, ...G.q1, 0, 0);
    gl.uniform4fv(U.h1, G.h1);
    for (let i = 0; i < 4; i++) gl.uniform3fv(U['c' + i], LANE[i]);
    /* only from where the locks end to where the front has come */
    if (j1 > J0) gl.drawElements(gl.TRIANGLES, (j1 - J0) * (COL - 1) * 6, gl.UNSIGNED_SHORT, 0);
    for (const q of ['p', 'd', 'e', 'o']) {
      const l = gl.getAttribLocation(pr, q);
      if (l >= 0) gl.disableVertexAttribArray(l);
    }
    WAVES.line(gl, vw, hb, W / vw, LANE[0], grain === 0);
    drip.draw(gl, { T: wet(), c, LY, lim: back ? head - G.sl + G.hard - G.Lf * 0.2 : 1e6, vw, hb, z: W / vw, grain, lane: LANE });
  }
  /* the tail feels the page move and a hand that brushes past it */
  let sy = scrollY,
    px0 = 0,
    pt = 0;
  addEventListener(
    'scroll',
    () => {
      const d = scrollY - sy;
      sy = scrollY;
      if (seen && !paused && !calm.matches) tail.push(Math.max(-9, Math.min(9, -d * 0.1)));
    },
    { passive: true },
  );
  hero.addEventListener(
    'pointermove',
    (e) => {
      if (e.pointerType !== 'mouse') return;
      const n = performance.now(),
        v = (e.clientX - px0) / Math.max(8, n - pt),
        b = hero.getBoundingClientRect(),
        x = (e.clientX - b.left - G.A.x) / G.k,
        y = (e.clientY - b.top - G.A.y) / G.k;
      px0 = e.clientX;
      if (n - pt < 120 && x > 640 && x < 1130 && y > 300 && y < 960) tail.push(Math.max(-7, Math.min(7, v * 5)));
      pt = n;
    },
    { passive: true },
  );
  cv.addEventListener('webglcontextlost', (e) => {
    e.preventDefault();
    gl = null;
    lost = true;
    t = END;
    flat();
  });

  /* ---------- the fox ---------- */
  /* what the fox can see: the light waking in its tail, the front of the light, the run of paint that let go last, at rest a falling drop. Times as fox.js counts them. */
  const SPOT = [0, 0],
    see = () => {
      const s = back ? Math.min(head, RB.len) : frontAt(t - UP),
        j = rowAt(s);
      SPOT[0] = (RB.HX[j] + RB.OX[j]) / 2;
      SPOT[1] = Math.min((RB.HY[j] + RB.OY[j]) / 2, G.hard);
      const d = back || t < LAND + 0.5 ? null : drip.watch(wet(), t >= END);
      if (d && t < END) {
        SPOT[0] = d[0];
        SPOT[1] = d[1];
      }
      return {
        t: t - ACT,
        END: END - ACT,
        rest,
        spot: SPOT,
        drop: t >= END ? d : null,
        home: back > 0,
        eye: G.eye,
        far: 620 * G.k,
        land: LAND - ACT,
        note: NOTE - ACT,
      };
    };
  /* What the light falls on. Set on each part, not inherited, so that nothing is painted again. Each part of the land is lit when the front
   of the light stands over it (data-at, in units of the drawing from the fox), the snow under the lanes when the light comes down there. */
  const lit = [...hero.querySelectorAll('.tint,.shine')].map((e) => ({
    e,
    k: parseFloat(e.style.getPropertyValue('--much')) || 1,
    at: e.classList.contains('shine') ? 'fox' : e.dataset.at,
    /* a light in the lake */ lake: !!e.querySelector('rect[fill*=lg]') || e.classList.contains('vshim'),
    tr: '',
    j: 0,
    v: -1,
    b: 1,
    T: 0,
    D: 2,
    S: 0,
  }));
  function places() {
    const { A, vw, k } = G,
      m = fox.getBoundingClientRect(),
      x0 = (m.left + m.right) / 2,
      j0 = RB.S.findIndex((s) => s >= G.sm),
      x = (j) => (RB.HX[j] + RB.OX[j]) / 2;
    for (const q of lit) {
      if (q.at === 'fox') {
        q.T = UP + 0.65;
        q.D = 2.45;
        q.S = G.sm;
      } else if (q.at === 'lanes') {
        /* the snow under the lanes: when the first drop comes down on it */ q.T = G.tz + WET + 3.1;
        q.D = 2.6;
        q.S = G.lipS;
      } else {
        const X = Math.max(x0 + (q.at * k * 860) / 360, G.X[0]);
        let j = j0;
        while (j < P && x(j) > X) j++;
        q.S = RB.S[j];
        q.j = Math.min(j, G.last - 1);
        q.T = j === j0 || X > vw * (G.phone ? 0.6 : 0.8) ? UP + 0.75 : Math.max(UP + 0.75, UP + RB.T[j] - 0.1);
        q.D = 2.1;
      }
    }
  }
  /* coarse: a browser that paints the hills again for every change (Firefox) gets fewer and larger steps. */
  let coarse = false;
  const STEP = 240,
    set = (q, v, end) => {
      if (coarse && !end && Math.abs(v - q.v) < 0.075) return;
      v = Math.round(v * 100) / 100;
      if (v === q.v) return;
      q.v = v;
      q.e.style.opacity = (v * q.k).toFixed(3);
    },
    /* on the way home it leaves the land in the same order */
    light = (t, end) => {
      for (const q of lit)
        set(q, back ? Math.min(Math.max(0, q.v), q.b * ss(q.S - G.Lf * 2, q.S + G.Lf * 1.2, head)) : ss(q.T, q.T + q.D, t), end);
    };
  /* The lake mirrors the curtain: under a belly its light stands longer and brighter in the ice, and it wanders along with the wave. Only moved and
   faded, never painted again. */
  let turnL = 0;
  const lake = () => {
    if (coarse || (turnL = (turnL + 1) & 1)) return;
    for (const q of lit)
      if (q.lake && q.j && q.v > 0 && q.e.offsetParent !== undefined) {
        const j = q.j;
        if (j < WAVES.from() || j > WAVES.to()) continue;
        const d = (WAVES.GY[j] - RB.HY[j]) / 60,
          x = Math.round((WAVES.GX[j] - RB.HX[j]) * 1.1 * 2) / 2,
          y = (1 + 0.28 * d).toFixed(2),
          o = (q.v * q.k * Math.max(0.55, Math.min(1.2, 0.86 + 0.34 * d))).toFixed(2),
          k = x + ' ' + y + ' ' + o;
        if (k === q.tr) continue;
        q.tr = k;
        q.e.style.translate = x + 'px';
        q.e.style.scale = '1 ' + y;
        q.e.style.opacity = o;
      }
  };
  /* ---------- running ---------- */
  /* t runs to END and stays. c is the time of the breath. back: the light goes home into the tail before a second show. */
  let drawn = '',
    slow = 0,
    t = 0,
    c = 3,
    paused = false,
    raf = 0,
    last = 0,
    due = 0,
    beat = 16.7,
    seen = true,
    ready = false,
    flatly = false;
  let head = 0,
    from = 0,
    foxAt = 0,
    calmly = 0;
  function paint() {
    /* the way home: the lanes first, then in one sweep over the sky into the tail */
    head = back ? mix(RB.tl, from, io((back - FOLD) / HOME)) : t >= END ? 1e6 : frontAt(t - UP);
    const k = t < END ? t : 'end';
    if (k !== drawn || back) {
      drawn = k;
      light(t, k === 'end' && !back);
    }
    if (gl) {
      shine(back ? END : t, c, head);
      lake();
      fox.classList.add('spun');
    }
  }
  function tick(now) {
    raf = 0;
    if (document.hidden || !seen || paused || flatly || (calm.matches && t >= END)) return;
    /* the fox moves at the full rate of the screen as long as something about it moves; its breath alone is so slow that sixteen pictures a second are smooth */
    const showing = t < END || back,
      ms = last ? now - last : 16.7;
    pup.step(foxAt ? Math.min(80, now - foxAt) / 1000 : 0, see());
    foxAt = now;
    if (showing || pup.live || now >= calmly) {
      pup.draw(now >= calmly);
      calmly = now + 62;
    }
    /* at rest every second frame is enough: it only breathes */
    if (!showing && tail.busy < 34 && now < due - 4) {
      raf = requestAnimationFrame(tick);
      return;
    }
    due = now + 33;
    last = now;
    const dt = Math.min(showing ? 50 : 80, ms) / 1000;
    c += dt;
    if (back) {
      back -= dt;
      if (back <= 0) {
        back = 0;
        t = AGAIN;
        warm = 1;
      }
    } else if (t < END) {
      /* who already reads on gets a shorter show */ t = Math.min(END, t + dt * (1 + 3 * ss(0.12, 0.5, scrollY / innerHeight)));
      if (t > UP + 1) warm = 0;
      if (t >= END && scrollY > 8) run();
    }
    tail.step(dt, drive, tipdrive);
    /* a slow machine first gets coarser steps on the hills, then fewer pixels, never fewer pictures */
    if (ms < 250) {
      beat += (Math.min(50, showing ? ms : ms / 2) - beat) * 0.06;
      slow = showing && ms > 25 ? slow + 1 : 0;
      if (slow > 2 && !coarse) {
        coarse = true;
        beat = 16.7;
        slow = -3;
      } else if ((slow > 3 || beat > 24) && level < 3) {
        level++;
        beat = 16.7;
        slow = -6;
      }
    }
    if (t >= END && !back) rest += dt;
    else if (!back) rest = 0;
    paint();
    wake();
    if (t >= END && !back) {
      /* the breath needs half as many pictures, so they may be sharper again */ if (showing && level > 1) {
        level = 1;
        beat = 16.7;
      }
      mark();
    }
    raf = requestAnimationFrame(tick);
  }
  const run = () => {
      flow = performance.now();
      wake();
    },
    roll = () => {
      if (!raf) {
        last = foxAt = 0;
        raf = requestAnimationFrame(tick);
      }
    };
  const mark = () => {
    hush.classList.toggle('off5', paused);
    hush.setAttribute('aria-label', paused ? hush.dataset.play : hush.dataset.pause);
    /* one pause for everything: the devices look at this sign */
    $('#devices').toggleAttribute('data-paused', paused);
  };
  /* No WebGL: the picture made in advance takes over, together with its own fixed sizes. */
  function flat() {
    flatly = true;
    pup.still();
    root.classList.remove('live');
    t = END;
    back = 0;
    c = CALM;
    rest = STAND;
    drawn = '';
    for (const q of lit) set(q, 1, true);
    key = '';
    build();
    wake();
  }
  /* the clock of the paint does not jump when the light is called home in the middle of it: rest is then less than nothing */
  btn.onclick = () => {
    if (flatly || calm.matches) return;
    pup.poke();
    paused = false;
    mark();
    if (t > UP + 0.3 && !back) {
      from = Math.min(head, RB.len + G.Lf);
      for (const q of lit) q.b = Math.max(0, q.v);
      back = HOME + FOLD;
      if (t < END) rest = t - END;
      t = END;
    } else tail.push(26);
    roll();
  };
  hush.onclick = () => {
    paused = !paused;
    if (paused) pup.hold();
    mark();
    roll();
  };
  new IntersectionObserver((e) => {
    seen = e.at(-1).isIntersecting;
    if (!seen && (t < END || back)) {
      t = END;
      back = 0;
      rest = Math.max(0, rest);
      paint();
      run();
    }
    if (seen) roll();
  }).observe(hero);
  document.addEventListener('visibilitychange', () => {
    last = 0;
    roll();
  });
  return {
    /* where the lanes of the page begin, and how much of lane i is there */
    /* the fox on whole pixels: browsers draw it there anyway, and the light has to meet its tail exactly */
    snap() {
      fox.style.margin = '';
      const b = fox.getBoundingClientRect(),
        y = b.bottom + scrollY;
      fox.style.margin = `0 0 ${(y - Math.round(y)).toFixed(3)}px ${(Math.round(b.left) - b.left).toFixed(3)}px`;
    },
    layout(o) {
      const n = layout(o);
      if (flatly) return;
      if (n) {
        drawn = '';
        paint();
      }
    },
    get hard() {
      return (flatly ? parseFloat(getComputedStyle(hero).getPropertyValue('--hard')) : G.hard) - 42;
    },
    /* s: how far lane i would be by the place on the page. It follows the paint at a distance; a browser that is slow at lines gets fewer, longer pieces, still under the light */
    cap(i, s, L) {
      if (flatly || calm.matches) return s;
      if (!back && t >= END) {
        if (!flow)
          return s; /* the show is over or was left behind: the lanes run on from where they are, or from the upper edge of the window, one after the other */
        const a = (performance.now() - flow) / 1000 - i * 0.13,
          b = Math.max(caps[i], headAt(L, scrollY - 60));
        return b >= s || a >= 1.5 ? s : mix(b, s, 1 - (1 - sat(a / 1.5)) ** 3);
      }
      if (back) {
        const x = head - G.sl - G.Lf * 2.4;
        return Math.min(s, mix(x, s, io((back - HOME) / FOLD)));
      }
      const f = drip.heads(wet())[i],
        x = f - G.hard + 42 - G.w / 2 - 34 * (1 - ss(G.hb - 70, G.hb - 8, f));
      return Math.min(s, (caps[i] = coarse && x > 0 ? Math.floor(x / STEP) * STEP : x));
    },
    get held() {
      return paused;
    },
    get flowing() {
      if (flow && performance.now() - flow > 2100) flow = 0;
      return flow > 0;
    },
    open() {
      if (!root.classList.contains('live') || !start()) {
        flat();
        return;
      }
      if (calm.matches || scrollY > innerHeight * 0.6) {
        t = END;
        c = CALM;
        rest = STAND;
      }
      pup.still();
      ready = true;
      if (!calm.matches) tail.step(3, drive, tipdrive);
      mark();
      paint();
      wake();
      roll();
    },
    calm() {
      t = END;
      back = 0;
      c = CALM;
      rest = STAND;
      drawn = '';
      pup.still();
      tail.still();
      if (ready) {
        paint();
        wake();
        roll();
      }
    },
    /* For pictures made in advance (scripts/make-stills.mjs): a picture at an exact time: fox and tail live through everything before it, always in the same way. rr: seconds at rest. 99 is the pose at rest. */
    at(x, cc = 3 + x, rr = 0, seed = 5) {
      paused = true;
      back = 0;
      warm = 0;
      flow = 0;
      drawn = '';
      pup.seed(seed);
      const e = Math.min(x, END),
        d = 1 / 60;
      if (x > 90) {
        t = END;
        rest = rr;
        pup.still();
      } else {
        rest = 0;
        for (t = 0; t < e - 1e-6;) {
          t = Math.min(e, t + d);
          pup.step(d, see());
        }
        for (; t >= END && rest < rr - 1e-6;) {
          rest += d;
          pup.step(d, see());
        }
      }
      c = cc;
      tail.still();
      tail.step(6, drive, tipdrive);
      pup.draw();
      paint();
      update(performance.now());
    },
    END,
    UP,
    G: () => G,
    RB,
    state: () => ({ t, rest, back, level, coarse, beat, cv: [cv.width, cv.height], raf, seen, paused }),
    url: () => {
      grain = 0;
      paint();
      return cv.toDataURL();
    },
  };
})();
