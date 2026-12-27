// SPDX-License-Identifier: AGPL-3.0-or-later
import { WAVES } from './waves.js';

/* The lip on the left, where the light becomes liquid. The four colours gather there like honey, sag between the places where they hold,
   and run down in separate heavy strands: four that end as the lanes and three thinner ones that hang, hesitate and join them.
   A strand thins in the middle, parts, its lower half sinks into the lane, its upper half draws back to the lip as a bead; the bead grows,
   lets go slowly and closes the gap again. A strong wave of the curtain (waves.js) sends a heavy drop down one of the whole strands.
   All of it is a function of the time alone. From Y1 on there is nothing but four straight lanes, always. */
export const drip = (() => {
  const mix = (a, b, k) => a + (b - a) * k,
    sat = (x) => (x < 0 ? 0 : x > 1 ? 1 : x),
    ss = (a, b, x) => {
      x = sat((x - a) / (b - a));
      return x * x * (3 - 2 * x);
    },
    rnd = (a, b, c) => {
      const x = Math.sin(a * 127.1 + b * 311.7 + c * 74.7 + 3.1) * 43758.5453;
      return x - Math.floor(x);
    },
    ex = Math.exp;
  /* thick and slow: it starts as if held back, slows down once on the way (at h) and arrives with its weight */
  const creep = (x) => {
      x = sat(x);
      return x * x * (3 - 2 * x) * (0.35 + 0.65 * x);
    },
    way = (x, h) => {
      x = sat(x);
      return x < 0.5 ? h * creep(x / 0.5) * 0.94 + (0.06 * h * x) / 0.5 : mix(h, 1, creep((x - 0.5) / 0.5));
    };
  /* the four strands: seconds from parting to parting, the first one */
  const PER = [47, 53, 44, 50],
    ST = [33, 8.2, 58, 20];
  /* the thin ones: colour, place at the lip in lanes from the strand of this colour, size, seconds from one to the next, first */
  const SIDE = [
    [2, 0.82, 0.86, 23.3, 1.2],
    [3, 0.92, 0.72, 27.1, 11],
    [3, -0.98, 0.9, 25.7, -4.5],
  ];
  /* first way down: when each lets go after the light has reached the lip */
  const FIRST = [2.35, 1.0, 3.2, 2.75],
    DOWN = 3.5;
  const ROWS = 190,
    N = 7,
    ATT = 26,
    V = new Float32Array((ROWS + 1) * 2 * ATT);
  let g = null;
  function layout(b) {
    const D = b.Y1 - b.top - 26 * b.sc,
      W = b.p;
    g = {
      ...b,
      D,
      bar: b.w / 2,
      R: b.w * (b.phone ? 0.88 : 0.94),
      r: b.w * (b.phone ? 0.27 : 0.25),
      Y0: b.top + (b.phone ? 10 : 18) * b.sc,
    };
    g.T = b.TX;
    g.x = [...b.TX.map((o) => o[0]), ...SIDE.map(([i, q]) => b.TX[i][0] + q * W)];
    g.lane = [0, 1, 2, 3, ...SIDE.map((s) => s[0])];
    /* how far the liquid sags beside each strand: wide where the next one is far away */
    const xs = g.x.slice().sort((a, b) => a - b);
    g.gap = g.x.map((x) => {
      const i = xs.indexOf(x);
      return Math.min(((xs[i + 1] ?? x + W * 1.15) - (xs[i - 1] ?? x - W * 1.15)) / 2, W * 1.8);
    });
    g.h = g.x.map((_, i) => (b.phone ? 11 : 20) * b.sc * mix(0.72, 1.35, rnd(i, 3, 1)));
    g.y0 = [0, 0, 0, 0, 0, 0, 0];
    g.t = [...Array(ROWS + 1)].map((_, j) => {
      const q = j / ROWS,
        y = mix(b.top - 46 * b.sc, b.end + 4, q * (0.62 + 0.38 * q));
      return {
        y,
        q: ss(g.Y0 + D * 0.02, b.Y1 - D * 0.05, y),
        str: ss(b.Y1 - D * 0.21, b.Y1, y),
        s: Math.sin(y / 53),
        c: Math.cos(y / 53),
        lane: ss(b.Y1 - 30, b.Y1, y),
        join: ss(g.Y0 + D * 0.3, g.Y0 + D * 0.74, y),
      };
    });
  }
  /* where strand i is in its round: a seconds since it began to part, whole: nothing is missing */
  const turnOf = (i, T) => {
      const n = Math.floor((T - ST[i]) / PER[i]);
      return n < 0 ? [99, -1] : [T - ST[i] - n * PER[i], n];
    },
    CLOSED = 16.5;
  const o = { e: 0, G: -1, yb: 0, thin: 0, c: 0 };
  /* e: the end of what hangs from the lip, G: the upper end of what lies below it (-1: whole) */
  function main(i, T, y0) {
    const [a, n] = turnOf(i, T),
      { D, R, Y1, end } = g;
    o.e = 1e6;
    o.G = -1;
    o.thin = 0;
    o.c = 0;
    o.R = 1;
    if (n < 0) {
      const t = T - FIRST[i];
      o.c = 0.7;
      if (T < 12) {
        o.e =
          y0 -
          R * 2 +
          R * 3.2 * ss(-1.7, -0.1, t) +
          (Y1 - y0 - R) * way(t / DOWN, [0.42, 0.3, 0.5, 0.36][i]) +
          (end + 70 - Y1) * sat((t - DOWN) / 0.55);
        if (t > DOWN + 0.5) o.e = 1e6;
      }
      return o;
    }
    o.yb = y0 + D * mix(0.24, 0.44, rnd(i, n, 1));
    if (a < 2.4) {
      o.thin = ss(0, 2.4, a);
      return o;
    }
    if (a > CLOSED) return o;
    const h = y0 + R * 2.1,
      hold = 5.2 + 1.3 * rnd(i, n, 2),
      t = (a - hold) / (CLOSED - 2.6 - hold);
    o.c = ss(3, hold, a);
    /* drawn back by its skin, with one soft swing, then it only hangs and grows heavy */
    const b = a - 2.4;
    o.thin = 1 - ss(0, 1.6, b);
    o.R = mix(0.3, 1, ss(0, 1.3, b));
    o.e =
      h +
      (o.yb - h) * ex(-b * 1.7) * Math.cos(b * 1.15) +
      R * 1.5 * ss(1.6, hold, a) +
      (Y1 - h - R * 1.5) * way(t, mix(0.26, 0.52, rnd(i, n, 3))) +
      (end + 70 - Y1) * sat((t - 1) / 0.24);
    o.G = o.e > Y1 - R ? -1 : mix(o.yb + 4, Y1 - g.D * 0.05, 1 - (1 - ss(0, 1, b / 5.4)) ** 1.6);
    return o;
  }
  function side(k, T, y0) {
    const [, , s, per, st] = SIDE[k],
      m = g.phone && k === 2 ? -1 : Math.floor((T - st) / per),
      { D, R, Y1 } = g;
    o.e = -1e6;
    o.G = -1;
    o.c = 0;
    o.R = R * s;
    if (m < 0) return o;
    const a = T - st - m * per - 2 * rnd(k, m, 9),
      r = (i) => rnd(k + 9, m, i);
    const R1 = o.R,
      go1 = mix(3.6, 5, r(1)),
      p1 = D * mix(0.15, 0.36, r(2)),
      stop = mix(2.6, 4.6, r(3)),
      go2 = go1 + 3.4 + stop,
      L = Y1 - y0 - R * 3 - p1;
    o.e =
      y0 -
      R1 * 2 -
      44 * (1 - ss(0, 1.8, a)) +
      R1 * 3.8 * ss(0, go1, a) +
      p1 * creep((a - go1) / 3.4) +
      R1 * 0.9 * sat((a - go1 - 3) / stop) +
      L * way((a - go2) / 6.6, 0.45) +
      R * 8 * sat((a - go2 - 6.4) / 1.4);
    o.c = 0.75 * ss(go1 - 2, go1, a) * (1 - ss(go1 + 0.3, go1 + 2, a) * 0.45) + 0.35 * ss(go2 - 1.6, go2, a);
    /* its thread holds on for a while, then lets go of the lip and sinks after it */
    const l = go2 + 2.3;
    o.G = a > l ? y0 + (Y1 - y0 - R * 2) * ss(0, 1, (a - l) / 6.4) ** 1.5 : -1;
    o.rip = ss(l - 1.8, l, a);
    if (o.G > Y1 - R * 3 || a < 0) o.e = -1e6;
    return o;
  }
  /* the heavy drop of the last strong wave: on which strand, chosen when it came */
  let hvN = -9,
    hvL = 0;
  function heavy(T) {
    const [a, k, n] = WAVES.heavy();
    if (a < -3.2 || a > 14 || T < 9) return null;
    if (n !== hvN) {
      hvN = n;
      const at = T - a;
      hvL = -1;
      for (let q = 0; q < 4; q++) {
        const i = (n * 3 + q) % 4,
          x = turnOf(i, at)[0],
          y = turnOf(i, at + 13)[0];
        if (x > CLOSED && y > x) {
          hvL = i;
          break;
        }
      }
    }
    return hvL < 0 ? null : [hvL, a, k];
  }
  const HEAD = new Float32Array(4),
    P0 = new Float32Array(N),
    Q = new Float32Array(N),
    X1 = new Float32Array(N),
    G1 = new Float32Array(N),
    ST8 = [...Array(N)].map(() => ({ e: 0, G: -1, yb: 0, thin: 0, c: 0, R: 1, rip: 0 })),
    HV = [0, 0, 0];
  /* squared half width of a round end: u below its tip, R its size */
  const tip = (u, R) => (u < 0 ? 2 * R * u : u < R ? u * (2 * R - u) : 1e9);
  function fill(T, c, lim, LY) {
    const { D, R, r, bar, Y1, X, x, lane, phone, h, gap, right, below, sc } = g,
      sw = WAVES.swell(),
      hv = heavy(T);
    for (let k = 0; k < N; k++) {
      const i = lane[k],
        y0 = (g.y0[k] =
          (LY ? LY[i] : g.top + 18 * sc) +
          (phone ? 2 : 4) * sc +
          sw * (phone ? 3 : 7) * sc * (1 - ((0.12 * k) % 3)) +
          [2, -7, 7, -1, -4, 3, -6][k] * sc +
          1.1 * sc * Math.sin(c * 0.31 + k * 2.1));
      P0[k] = ss(-0.1 + i * 0.2, 1.15 + i * 0.2, T) * back0(lim, y0);
      const s = k < 4 ? main(i, T, y0) : side(k - 4, T, y0),
        z = ST8[k];
      z.e = s.e;
      z.G = s.G;
      z.yb = s.yb;
      z.thin = k < 4 ? s.thin : 0;
      z.c = s.c;
      z.R = k < 4 ? R * s.R : s.R;
      z.rip = k < 4 ? 0 : s.rip;
      if (k < 4) HEAD[k] = Math.min(z.e, 1e6);
    }
    let hy = -1e6,
      hR = 0;
    if (hv) {
      const a = hv[1],
        y0 = g.y0[hv[0]];
      hR = R * (1.02 + 0.22 * hv[2]);
      hy =
        y0 -
        R * 2 +
        R * 4.6 * ss(-2.4, 1.2, a) +
        (Y1 - y0) * way((a - 1.2) / 7.2, 0.4) +
        (g.end + 60 - Y1) * sat((a - 8.3) / 3.2);
    }
    let n = 0;
    for (let j = 0; j <= ROWS; j++) {
      const t = g.t[j],
        y = t.y;
      let lo = 1e9,
        hi = -1e9;
      for (let k = 0; k < N; k++) {
        const z = ST8[k],
          i = lane[k],
          y0 = g.y0[k],
          d = y - y0,
          pr = P0[k],
          thick = k < 4 ? 1 : 0.8;
        if (pr <= 0) {
          Q[k] = -400;
          X1[k] = X1[k < 4 ? k : i] || x[k];
          G1[k] = 0;
          if (k < 4) X1[k] = mix(x[k], X[i], t.q);
          continue;
        }
        /* its way: straight down with a slow bend, into the middle of its lane */
        let cx = mix(x[i], X[i], t.q) + (1 - t.q) * sat(d / 60) * W1(i, y, c);
        if (k > 3) cx = mix(x[k] + sat(d / 60) * W1(k, y, c) * 0.8, mix(x[i], X[i], t.q), t.join);
        /* liquid that holds on to the lip: wide above, soon a thread */
        const Hk = h[k] * (1 + 0.3 * sw) * (0.35 + 0.65 * pr),
          sag = gap[k] * 0.6 * pr * (k < 4 ? 1 : ss(-50, 14, z.e - y0) * (1 - ss(0, 46, z.G - y0))) * (1 + 0.12 * sw),
          men = d > 0 ? sag * ex(-d / Hk) : sag * (1 + Math.min(1.6, (-d / Hk) * 0.8));
        let th = r * thick * (1 + 0.16 * (t.s * W2(k, c, 0) + t.c * W2(k, c, 1))) * (1 + 0.55 * ex(-Math.max(0, d) / (D * 0.14)));
        if (z.rip) th *= 1 - 0.55 * z.rip * ex(-d / 30);
        let hw = mix(th, k < 4 ? bar : Math.min(bar, th * 1.8), t.str),
          gl = 0;
        const base = hw;
        /* a head: round below, above it a long shoulder and then a neck thinner than the strand */
        const head = (e, RR, l) => {
          const q = y - (e - RR);
          if (q > RR * 5 || q < -RR * 14) return;
          const b = q > 0 ? ex(-((q / (RR * 1.02)) ** 2)) : ex(-((q / (RR * 2.1)) ** 2)),
            nk = ex(-(((q + RR * 5.6) / (RR * 2.6)) ** 2));
          hw = Math.max(hw * (1 - 0.3 * nk * (1 - t.str)), base + Math.max(0, RR - base) * b);
          gl = Math.max(gl, l * ex(-((q / (RR * (q > 0 ? 1.15 : 2.3))) ** 2)));
        };
        if (k === hvAt(hv) && hy > -1e5) head(hy, hR, 0.85);
        let qv;
        const E = Math.min(z.e, lim),
          RR = z.R * (1 + 0.16 * z.c);
        if (z.thin) hw *= 1 - z.thin * ex(-(((y - z.yb) / (D * 0.1)) ** 2));
        /* liquid and strand grow into one another; what has no strand ends in a round belly */
        const one = (w) => men + w - (0.6 * men * w) / (men + w + 0.01);
        const belly = () => {
          const f = y0 + Hk * 1.25 - y,
            Rf = Math.max(men * 1.1, RR);
          return (f < Rf ? tip(f, Rf) * (f > 0 ? (men * men) / (Rf * Rf) : 1) : men * men) - (men < 5 ? (1 - men / 5) * 300 : 0);
        };
        if (E > 1e5) qv = one(hw) ** 2;
        else if (E < -1e5) qv = belly();
        else {
          const w0 = hw;
          head(E, RR, 0.45 + 0.55 * z.c);
          const w = one(hw),
            u = Math.max(E, y0 + Hk * 1.25) - y,
            Rm = mix(Math.max(RR, Math.min(men * 1.1, RR * 3)), bar, t.str);
          qv = u < Rm ? tip(u, Rm) * (u > 0 ? (w * w) / (Rm * Rm) : 1) : w * w;
          if (z.G > 0) {
            const v = y - z.G,
              Rt = Math.max(w0, mix(r * 1.5 * (z.R / R), bar, t.str) * (1 - ss(0, 60, v))),
              lw = v < Rt ? tip(v, Rt) : mix(Rt * Rt, w0 * w0, ss(0, 70, v - Rt));
            if (k < 4) {
              if (lw > qv) {
                qv = lw;
                gl = Math.max(gl * 0.2, 0.5 * ex(-((v / (R * 2.2)) ** 2)));
              }
            } else qv = Math.max(v < w0 ? Math.min(tip(v, w0), qv) : qv, belly());
          }
        }
        if (pr < 1) qv = qv * pr - (1 - pr) * 220;
        if (qv < -400) qv = -400;
        const hm = Math.sqrt(Math.max(qv, 0));
        if (y > below && cx + hm > right) cx = right - hm;
        X1[k] = cx;
        Q[k] = qv;
        G1[k] = gl;
        if (qv > -399) {
          lo = Math.min(lo, cx - hm);
          hi = Math.max(hi, cx + hm);
        }
      }
      const pad = phone ? 14 : 26;
      if (lo > hi) lo = hi = X[1];
      for (const e of [lo - pad, hi + pad]) {
        V[n++] = e;
        V[n++] = y;
        for (let k = 0; k < N; k++) V[n++] = X1[k];
        V[n++] = t.lane;
        for (let k = 0; k < N; k++) V[n++] = Q[k];
        V[n++] = y - (g.y0[0] + g.y0[1] + g.y0[2] + g.y0[3]) / 4;
        for (let k = 0; k < N; k++) V[n++] = G1[k];
        V[n++] = 0;
      }
    }
    return HEAD;
  }
  const hvAt = (h) => (h ? h[0] : -1),
    back0 = (lim, y) => (lim > 1e5 ? 1 : ss(y - 40, y + 50, lim)),
    W1 = (k, y, c) => (g.phone ? 1.1 : 2.6) * Math.sin(y / 97 + k * 1.9 - c * 0.13),
    W2 = (k, c, q) => (q ? Math.sin(k * 2.3 - c * 0.16) : Math.cos(k * 2.3 - c * 0.16));
  const VS =
    'attribute vec2 p;attribute vec4 a0,a1,q0,q1,g0,g1;uniform vec2 R;varying vec4 A0,A1,Q0,Q1,G0,G1;void main(){A0=a0;A1=a1;Q0=q0;Q1=q1;G0=g0;G1=vec4(g1.xyz,p.x);gl_Position=vec4(p/R*vec2(2,-2)+vec2(-1,1),0,1);}';
  /* A the middles, Q the squared half widths, G the gleam of the seven strands; A1.w how much it is lane, Q1.w how far below the lip */
  /* JOINED: D is a distance in px of the page, whatever the size of the canvas: K is px of the page for one drawn pixel. Before, a smaller canvas (slow machines, Firefox) turned the drops into blocks. */
  const FS = `#extension GL_OES_standard_derivatives : enable
precision highp float;varying vec4 A0,A1,Q0,Q1,G0,G1;uniform vec3 c0,c1,c2,c3;uniform float K,T,O,DI,L;uniform sampler2D N;
vec4 D(vec4 x,vec4 q){vec4 f=q-x*x,a=dFdx(f),b=dFdy(f);return min(f*K/max(sqrt(a*a+b*b),vec4(.02*K)),sqrt(max(q,vec4(0.))));}
float M(float a,float b,float k){float h=max(k-abs(a-b),0.)/k;return max(a,b)+h*h*k*.25;}
void main(){float X=G1.w,la=A1.w,dl=Q1.w/L,lip=1.-smoothstep(.2,2.2,dl);
 vec4 xa=X-A0,xb=vec4(X-A1.xyz,99.),qb=vec4(Q1.xyz,-900.),da=D(xa,Q0),db=D(xb,qb);
 float k=mix(O*.7,.02,la),kl=mix(.02,O*5.2,lip);
 vec4 m=vec4(da.x,da.y,M(da.z,db.x,k),M(M(da.w,db.y,k),db.z,k));
 float d=M(M(m.x,m.y,kl),M(m.z,m.w,kl),kl);
 /* the colours stay apart as strands and run into one another in the lip */
 float bl=mix(.8,O*1.25,lip),mx=max(max(m.x,m.y),max(m.z,m.w));vec4 w=exp(max((m-mx)/bl,-30.));vec3 C=(c0*w.x+c1*w.y+c2*w.z+c3*w.w)/(w.x+w.y+w.z+w.w);
 /* silk above, lacquer below: the edge is soft where the light hangs and tightens as it runs */
 float s=K*.75+O*.95*(1.-smoothstep(-.8,1.3,dl)),a=smoothstep(-s,s,d)*smoothstep(-2.7,-.75,dl);
 /* light inside: a bright heart in the round ends, a narrow gleam on the skin, and light that slowly sinks through it */
 vec4 wa=max(Q0,vec4(1.)),wb=max(qb,vec4(1.)),la4=exp(-xa*xa/(wa*.34))*step(0.,Q0),lb4=exp(-xb*xb/(wb*.34))*step(0.,qb);float run=texture2D(N,vec2((Q1.w*.010-T*.13+A0.x*.05)/64.,.5)).r,up=1.-la;
 vec4 h=max(la4*G0,vec4(lb4.xyz*G1.xyz,0.));float hot=max(max(h.x,h.y),max(h.z,h.w))*.40*(1.-.95*lip);
 vec4 ga=xa/sqrt(wa)+.40,gb=xb/sqrt(wb)+.40;ga=exp(-ga*ga*26.)*G0;gb=exp(-gb*gb*26.)*vec4(G1.xyz,0.);hot+=up*(1.-.9*lip)*.34*max(max(max(ga.x,ga.y),max(ga.z,ga.w)),max(gb.x,max(gb.y,gb.z)))*smoothstep(4.,7.,mx);
 hot+=up*(1.-lip)*max(max(la4.x,la4.y),max(la4.z,la4.w))*(.04+.17*run);
 /* the skin of the lip catches the light of the hem */
 float e=(d-O*.42)/(O*.42);hot+=exp(-e*e)*lip*.17*smoothstep(-1.2,.2,dl);
 vec3 Z=mix(C*mix(1.,.86+.2*run,up),vec3(1.),min(hot,.8))*a;
 float o=exp(min(d,0.)/(O*1.05))*.24*smoothstep(-1.2,.6,dl)*mix(1.,.25,la)*smoothstep(-O*2.3,-O*.3,d);
 Z+=C*o*(1.-a);a+=o*.45*(1.-a);
 Z+=(fract(sin(dot(gl_FragCoord.xy,vec2(12.98,78.23)))*43758.5)-.5)*DI*2.*step(.002,a)*up;Z=clamp(Z,0.,1.);a=max(a,max(Z.r,max(Z.g,Z.b)));
 /* at the lower edge it gives way to the lanes of the page, which change their colour there */
 gl_FragColor=vec4(Z,a)*smoothstep(0.,L*3.6,gl_FragCoord.y*K);}`;
  let U = {},
    pr,
    buf;
  /* the paint a fox would look at: the strand that let go last on its first way down, later a bead that sets off: [x, y, strength, number] */
  const SEE = [0, 0, 0, 0];
  function watch(T, late) {
    if (!g) return null;
    const { top, D, Y1, X, x, y0 } = g;
    let i = -1,
      y = 0,
      n = 0;
    if (!late) {
      let b = -9;
      for (let k = 0; k < 4; k++) {
        const a = T - FIRST[k];
        if (a > -0.2 && a < DOWN + 0.4 && FIRST[k] > b) {
          b = FIRST[k];
          i = k;
        }
      }
      if (i < 0) {
        if (T < -1) return null;
        i = 1;
        y = top + 30;
      } else y = Math.min(Y1, main(i, T, y0[i] || top).e);
    } else
      for (let k = 0; k < 4 && i < 0; k++) {
        const [a, m] = turnOf(k, T);
        if (a > 6.5 && a < CLOSED - 2.8) {
          i = k;
          y = main(k, T, y0[k]).e;
          n = k * 1e4 + m + 1;
        }
      }
    if (i < 0) return null;
    const q = ss(g.Y0, Y1 - D * 0.05, y);
    SEE[0] = mix(x[i], X[i], q);
    SEE[1] = y;
    SEE[2] = 1;
    SEE[3] = n;
    return SEE;
  }
  return {
    layout,
    watch,
    get G() {
      return g;
    },
    start(gl, prog) {
      pr = prog(VS, FS);
      for (const n of ['R', 'c0', 'c1', 'c2', 'c3', 'K', 'T', 'O', 'DI', 'N', 'L']) U[n] = gl.getUniformLocation(pr, n);
      buf = gl.createBuffer();
      gl.bindBuffer(gl.ARRAY_BUFFER, buf);
      gl.bufferData(gl.ARRAY_BUFFER, V.byteLength, gl.DYNAMIC_DRAW);
    },
    probe(T, c) {
      fill(T, c, 1e6);
      return V;
    },
    heads(T) {
      if (g) for (let i = 0; i < 4; i++) HEAD[i] = T > 12 ? 1e6 : turnOf(i, T)[1] < 0 ? main(i, T, g.y0[i] || g.Y0).e : 1e6;
      return HEAD;
    },
    draw(gl, o) {
      if (o.T < -0.5) return;
      fill(o.T, o.c, o.lim, o.LY);
      gl.useProgram(pr);
      gl.bindBuffer(gl.ARRAY_BUFFER, buf);
      gl.bufferData(gl.ARRAY_BUFFER, V, gl.STREAM_DRAW);
      const on = [];
      [
        ['p', 2, 0],
        ['a0', 4, 8],
        ['a1', 4, 24],
        ['q0', 4, 40],
        ['q1', 4, 56],
        ['g0', 4, 72],
        ['g1', 4, 88],
      ].forEach(([n, s, z]) => {
        const l = gl.getAttribLocation(pr, n);
        on.push(l);
        gl.enableVertexAttribArray(l);
        gl.vertexAttribPointer(l, s, gl.FLOAT, false, 4 * ATT, z);
      });
      gl.uniform2f(U.R, o.vw, o.hb);
      gl.uniform1f(U.K, 1 / o.z);
      gl.uniform1f(U.T, o.c);
      gl.uniform1f(U.O, g.phone ? 4 : 8 * g.sc);
      gl.uniform1f(U.L, (g.phone ? 11 : 20) * g.sc);
      gl.uniform1f(U.DI, o.grain);
      for (let i = 0; i < 4; i++) gl.uniform3fv(U['c' + i], o.lane[i]);
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, (ROWS + 1) * 2);
      on.forEach((l) => gl.disableVertexAttribArray(l));
    },
  };
})();
