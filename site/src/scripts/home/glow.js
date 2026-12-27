// SPDX-License-Identifier: AGPL-3.0-or-later
import { $, all, calm, clamp, night, place, root } from './dom.js';
import { asked, G, lanes, tailend } from './lanes.js';
import { pointAt } from './route.js';
import { sky } from './sky.js';

/* The northern lights go on through the page. One light runs along each lane (E): it is woken by the growing end, runs on a
   little by itself and dies away. Everything else only answers to it: where a lane bends the light cannot follow at once and stands out
   of the curve as a veil that stays rooted in the lanes, the lane brightens there, and what stands beside the lane is lit by it.
   One canvas under the lanes and the text, one mesh, one shader. It lies still on the page and is moved in large steps only, so
   scrolling never waits for it. Free text is cut out of the light. Nothing runs when nothing moves. */
export const aura = (() => {
  const cv = $('#aura'),
    NF = 12,
    MAXV = 16000,
    V = new Float32Array(MAXV * NF),
    mix = (a, b, k) => a + (b - a) * k,
    sat = (x) => (x < 0 ? 0 : x > 1 ? 1 : x),
    ss = (a, b, x) => {
      x = sat((x - a) / (b - a));
      return x * x * (3 - 2 * x);
    },
    BIN = 24;
  /* by night the light shines, by day it colours the snow */
  const NIGHT = ['#3ddc97', '#22c3e6', '#5b8cff', '#b07cff'],
    DAY = ['#1fd18c', '#12b4dc', '#4d7dff', '#a566ff'],
    hex = (h) => [1, 3, 5].map((i) => parseInt(h.slice(i, i + 2), 16) / 255),
    CN = NIGHT.map(hex),
    CD = DAY.map(hex);
  let C = CN.map((c) => c.slice());
  let gl = null,
    lost = false,
    pr,
    buf,
    U = {},
    A = [],
    W = 0,
    Ht = 0,
    top = -1e6,
    z = 1,
    level = 0,
    beat = 16.7,
    n = 0,
    n0 = 0;
  let R = null,
    run = [],
    folds = [],
    hits = [],
    masks = [],
    rims = [],
    titles = [],
    last = 0,
    T = 7,
    dark = null,
    raf = 0,
    timer = 0,
    oy = 0,
    speed = 0,
    hold = false,
    house = null,
    tailWay = -1,
    frames = 0;

  const VS =
    'attribute vec4 a,b,c;uniform vec4 R;varying vec4 A,B,K;void main(){A=a;B=b;K=c;gl_Position=vec4((a.x)/R.x*2.-1.,1.-(a.y-R.z)/R.y*2.,0,1);}';
  /* A: place, across, along. B: colour, strength. K: kind and its measures. */
  const FS = `precision highp float;varying vec4 A,B,K;uniform vec3 c0,c1,c2,c3;uniform float T,D;uniform sampler2D N;
float n1(float x){return texture2D(N,vec2(x/64.,.5)).r;}
void main(){float k=K.x,v=A.z,s=A.w,I=0.;vec3 C=B.rgb;
 if(k<.5){/* along a lane: soft rays that lie back from the way the light runs. K.y reach, K.z how awake, K.w direction */
  float d=abs(v),e=K.z,b=s-K.w*d*.22,slow=n1(s*.0042-T*.045+K.w*3.),ray=n1(b*.015-K.w*T*.22+slow*1.6),fine=n1(b*.041+T*.12);
  /* rays stand on a lane that lies; beside one that falls the light is an even sheen */float q=1.-K.x*2.5*.85;ray=mix(.5,ray,q);fine=mix(.5,fine,q);slow=mix(.5,slow,.35+.65*q);
  float reach=K.y*(.42+.5*slow+.5*ray*(.3+.7*e));I=exp(-d/reach*1.9)*mix(.45+.75*slow*slow*1.3,(.42+.95*ray*ray+.26*fine),.25+.6*e);
  I*=1.-smoothstep(.62,1.,d/(K.y*1.75));
 }else if(k<1.5){/* a curtain: v from its hem up. K.y colours of the sky, K.z how sharp the hem is, K.w height */
  float slow=n1(s*.0056-T*.040),ray=n1(s*.021+T*.085+slow*2.6),fine=n1(s*.088-T*.15),r2=n1(s*.0029+T*.05+20.);
  float reach=.42+.42*slow+.40*ray,y=v*K.w,up=smoothstep(.0,.35,v);
  I=exp(-max(v,0.)/reach*1.75)*mix(1.,.38+1.2*ray*ray+.42*fine,up)*(.55+.75*r2)*smoothstep(-.13-.11*(1.-K.y),.05+.09*(1.-K.y),v)*(1.-smoothstep(.7,1.,v));
  float h=(y-5.)/8.,hem=exp(-h*h)*(.25+.9*r2*r2)*K.z;
  vec3 S=mix(mix(c0,c1,smoothstep(.05,.36,v)),mix(c2,c3,smoothstep(.52,.86,v)),smoothstep(.26,.62,v));
  C=mix(mix(C,c3,smoothstep(.25,.95,v)*.6),S,K.y);I=I+hem*.42;
 }else if(k<2.5){/* a veil out of a bend: v from the outer lane (0) to its free edge (1), below 0 between the lanes. s is the phase of the folds, K.y height, K.z how the silk is gathered, K.w how much of folds and rays is to be seen */
  float y=max(v,0.),up=smoothstep(0.,.4,y),e=1.-smoothstep(.08,1.,y),c1=.5+.5*cos(s-y*1.1),c2=.5+.5*cos(s*.43+2.1+y*.7);
  I=1.1*exp(-y*(2.5-.7*c2*K.w))*e*mix(1.,mix(1.,.50+.85*c1*c1,K.w),up)*mix(1.,K.z,up);
  /* the finest grain of the silk, gone before the free edge */
  I*=1.+K.w*(n1(s*1.35+y*.5+T*.05)-.5)*.42*smoothstep(.03,.2,y)*(1.-smoothstep(.3,.75,y));
  float h=y*K.y/9.;I+=.30*exp(-h*h);I*=mix(1.,.66,D*smoothstep(.04,.4,y))*smoothstep(-1.25,0.,v);
 }else if(k<3.5){/* light on an edge: v pixels outside it */I=v<0.?1.:.85*exp(-v*v/2.2)+.50*exp(-v/6.5)*(1.-smoothstep(18.,26.,v));
 }else{/* room for text */vec2 q=abs(vec2(v,s))-K.yz;float d=length(max(q,0.))+min(max(q.x,q.y),0.);gl_FragColor=vec4(0.,0.,0.,1.-smoothstep(0.,1.,d/K.w));return;}
 I=I*B.a*mix(1.35,1.,D);I=I*1.25/(I+.9);
 float di=(fract(sin(dot(gl_FragCoord.xy,vec2(12.98,78.23)))*43758.5)-.5)/255.*smoothstep(.004,.03,I);
 /* never more colour than cover: some browsers cannot show that */
 float al=mix(I*max(C.r,max(C.g,C.b)),I*.78,D);gl_FragColor=vec4(clamp(C*mix(I,al,D)+di,0.,al),al);}`;

  function start() {
    if (gl || lost) return !!gl;
    try {
      gl = cv.getContext('webgl', {
        antialias: false,
        depth: false,
        premultipliedAlpha: true,
        alpha: true,
        powerPreference: 'default',
      });
      if (!gl || gl.isContextLost()) throw 0;
      pr = gl.createProgram();
      for (const [t, s] of [
        [gl.VERTEX_SHADER, VS],
        [gl.FRAGMENT_SHADER, FS],
      ]) {
        const x = gl.createShader(t);
        gl.shaderSource(x, s);
        gl.compileShader(x);
        gl.attachShader(pr, x);
      }
      gl.linkProgram(pr);
      if (!gl.getProgramParameter(pr, gl.LINK_STATUS)) throw Error(gl.getProgramInfoLog(pr) || 'gl');
      gl.useProgram(pr);
      for (const q of ['R', 'c0', 'c1', 'c2', 'c3', 'T', 'D', 'N']) U[q] = gl.getUniformLocation(pr, q);
      buf = gl.createBuffer();
      gl.bindBuffer(gl.ARRAY_BUFFER, buf);
      gl.bufferData(gl.ARRAY_BUFFER, V.byteLength, gl.DYNAMIC_DRAW);
      ['a', 'b', 'c'].forEach((q, i) => {
        const l = gl.getAttribLocation(pr, q);
        gl.enableVertexAttribArray(l);
        gl.vertexAttribPointer(l, 4, gl.FLOAT, false, NF * 4, i * 16);
      });
      let s = 7;
      const rnd = () => (s = (s * 16807) % 2147483647) / 2147483647,
        K = [...Array(64)].map(rnd),
        w = 2048,
        D = new Uint8Array(w);
      for (let i = 0; i < w; i++) {
        const x = i / 32,
          a = x | 0,
          f = x - a;
        D[i] = 255 * mix(K[a], K[(a + 1) % 64], f * f * f * (f * (6 * f - 15) + 10));
      }
      gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
      gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.LUMINANCE, w, 1, 0, gl.LUMINANCE, gl.UNSIGNED_BYTE, D);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.REPEAT);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
      gl.enable(gl.BLEND);
      return true;
    } catch (e) {
      console.warn('aura', e);
      gl = null;
      lost = true;
      cv.style.display = 'none';
      return false;
    }
  }
  cv.addEventListener('webglcontextlost', () => {
    gl = null;
    lost = true;
    cv.style.display = 'none';
  });

  /* ---------- measures, taken by build() ---------- */
  /* near the top hardly more than a breath, towards the end the richest */
  const grow = (y) => mix(0.55, 1.25, sat((y - G.hero) / (G.height - G.hero || 1)));
  const range = document.createRange(),
    box = (e, text) => {
      let b;
      if (text) {
        range.selectNodeContents(e);
        b = range.getBoundingClientRect();
      } else b = e.getBoundingClientRect();
      return b.width > 1 ? { x0: b.left, x1: b.right, y0: b.top + scrollY, y1: b.bottom + scrollY, e } : null;
    };
  const at = (E, s) => {
    const o = Math.max(0, s) / BIN,
      j = o | 0;
    return mix(E[j] || 0, E[j + 1] || 0, o - j);
  };
  const TEXT =
    '#chat .text h2,#chat .text p,.sum>span,#order .text h2,#order .text p,#server .text h2,#server .text p,#security h2,.note,.two h3,.two li,#phone .text h2,#phone .text p:not(.sr),.hold p,#download .text h2,#download .text p,.sys h3,.sys p,#source .text h2,#source .text p,.dusk .text h2,.dusk .text p';
  function layout(o) {
    R = o;
    /* made ready with the page, before the fox begins: later it would cost a frame */ if (!gl && root.classList.contains('live'))
      start();
    const { p, w, B, yTail, two, phone, vw } = o,
      sc = phone ? 0.62 : mix(0.8, 1, sat((vw - 700) / 740));
    R.sc = sc;
    masks = all(TEXT)
      .map((e) => box(e, true))
      .filter(Boolean);
    /* what an edge is made of: its box and its radius */
    rims = all('.who,.msgs .b,.msgs .mail,#cw,.three .mail,#card,.sum .btn,#source .btn,#lockbox,.hold button')
      .map((e) => {
        const b = box(e);
        if (!b || (e.checkVisibility && !e.checkVisibility({ visibilityProperty: true, checkVisibilityCSS: true }))) return null;
        const c = getComputedStyle(e),
          h = Math.min(b.x1 - b.x0, b.y1 - b.y0) / 2;
        b.r = ['TopLeft', 'TopRight', 'BottomRight', 'BottomLeft'].map((k) =>
          Math.min(h, parseFloat(c[`border${k}Radius`]) || 0),
        );
        return b;
      })
      .filter(Boolean);
    const old = run;
    run = lanes.map((L, i) => {
      const q = old[i],
        m = Math.ceil(L.len / BIN) + 2,
        same = q && Math.abs(q.len - L.len) < 2;
      return {
        L,
        len: L.len,
        E: same ? q.E : new Float32Array(m),
        cur: q && q.cur >= 0 ? Math.min(q.cur, L.len) : -1,
        P: q ? q.P : 0,
        c: q ? q.c : -1,
        amp: q ? q.amp : 0,
        damp: 1,
        go: q ? q.go : 0,
        any: true,
        dir: q ? q.dir : 1,
      };
    });
    bends();
    /* titles, and where on a lane they are passed */
    titles = all('#security h2,#phone .text h2,#download .text h2,.sys h3')
      .map((e) => {
        e.classList.remove('lanelit');
        const b = box(e, true);
        if (!b) return null;
        const row = e.closest('.sys') ? [4, 5, 6, 0][all('.sys h3').indexOf(e)] : 0,
          L = lanes[row],
          y = e.closest('.sys') ? place(e.closest('li')).b : (b.y0 + b.y1) / 2,
          h = e.closest('.sys');
        let s = 0;
        for (const q of L.parts) {
          if (!h && q.down && !q.r && q.y <= y && q.y1 >= y && Math.abs(q.x - b.x0) < 140) {
            s = q.s + y - q.y;
            break;
          }
          if (h && !q.r && !q.down && Math.abs(q.y - y) < 3) {
            s = q.s + 30;
            break;
          }
        }
        if (!s) return null;
        const [x, ly] = pointAt(L, s);
        e.style.setProperty('--gx', Math.max(0, x - b.x0).toFixed(0) + 'px');
        e.style.setProperty('--gy', Math.min(b.y1 - b.y0, Math.max(0, ly - b.y0)).toFixed(0) + 'px');
        e.style.setProperty('--gc', `var(--lane-${L.c})`);
        return { e, s, q: run[lanes.indexOf(L)], k: -1 };
      })
      .filter(Boolean);
    for (const i of [0, 7, 8, 9]) lanes[i].home = true;
    const hb = box($('#house'));
    house = { e: $('#house'), k: -1, s: lanes[0].exit - (hb.y1 - hb.y0) * 0.55 };
    {
      const a = lanes[0].parts.at(-1),
        f = B.y + 70 * B.k,
        d = place($('.dusk .text')),
        t = masks.filter((m) => m.y0 > d.t - 9).at(-1),
        wide = vw >= 1000,
        x = a.x1;
      R.end = wide
        ? { x, y: a.y1 - 150, drop: 70, x1: Math.max(t.x1 + 20, vw * 0.4), y1: f - 40, h: 330, a: 1.35, wave: 20 }
        : { x, y: mix(t.y1, f, 0.46), drop: 20, x1: -30, y1: mix(t.y1, f, 0.78), h: 170, top: t.y1 + 4, a: 1.15, wave: 8 };
    }
    /* the back of the last tail, from the lanes to the body */
    {
      const m = tailend.m,
        a = m.mid.map((q) => [q.x, q.y + tailend.top - m.y0]);
      let s = 0;
      R.tail = a.map((q, i) => {
        const m = a[Math.max(0, i - 1)],
          o = a[Math.min(a.length - 1, i + 1)],
          e = Math.hypot(o[0] - m[0], o[1] - m[1]) || 1;
        s += i ? Math.hypot(q[0] - m[0], q[1] - m[1]) : 0;
        return { x: q[0], y: q[1], nx: -(o[1] - m[1]) / e, ny: (o[0] - m[0]) / e, s, u: i / (a.length - 1) };
      });
    }
    for (const L of lanes)
      for (const b of L.parts)
        b.tight =
          !b.r &&
          !b.down &&
          masks.some((m) => m.y1 < b.y + 4 && b.y - m.y1 < 70 * sc && m.x1 > Math.min(b.x, b.x1) && m.x0 < Math.max(b.x, b.x1))
            ? 0.55
            : 1;
  }
  /* ---------- bends ---------- */
  /* Lanes that turn around the same point make one veil: it is rooted in the outermost of them, and every lane gives its colour. */
  const NR = 40,
    wayAt = (L, s) => {
      const b = L.parts.find((q) => s <= q.s + q.len) || L.parts.at(-1);
      if (!b.r) {
        const x = Math.sign(Math.round(b.x1 - b.x));
        return [x, x ? 0 : 1];
      }
      const f = (sat((s - b.s) / b.len) * Math.PI) / 2,
        k = Math.cos(f),
        j = Math.sin(f);
      return [Math.sign(b.x1 - b.x) * (b.vert ? j : k), Math.sign(b.y1 - b.y) * (b.vert ? k : j)];
    };
  const rnd = (a, b) => {
    const v = Math.sin(a * 12.9898 + b * 78.233) * 43758.5453;
    return v - Math.floor(v);
  };
  function bends() {
    const old = folds,
      by = new Map();
    run.forEach((q) =>
      q.L.parts.forEach((b, i) => {
        if (!(b.r >= 14) || Math.min(b.y, b.y1) < G.hero + 10) return;
        const cx = b.vert ? b.x1 : b.x,
          cy = b.vert ? b.y : b.y1,
          k = Math.round(cx / 4) + '/' + Math.round(cy / 4);
        if (!by.has(k)) by.set(k, []);
        by.get(k).push({ q, b, i });
      }),
    );
    folds = [...by.values()].map((g, n) => {
      g.sort((a, b) => b.b.r - a.b.r);
      const { q, b, i } = g[0],
        L = q.L,
        p = L.parts[i - 1],
        e = L.parts[i + 1],
        r = b.r,
        /* how far the silk reaches: a narrow bend throws little */ rr = r * (R.phone ? 1.7 : 1),
        k = r * mix(1.6, 3, ss(56, 120, rr)) * mix(0.86, 1.06, rnd(n, 1)) * (p && e ? 1 : 0.35),
        wide = ss(50, 100, rr),
        lead = p ? Math.min(p.len * 0.48, mix(r * 1.1 + 34, Math.max(150 * R.sc, r), wide)) : 0,
        trail = e ? Math.min(e.len * 0.48, mix(r * 1.1 + 34, Math.max(150 * R.sc, r), wide)) : 0,
        turns = mix(1.3, mix(3.1, 4.1, rnd(n, 4)), wide) * Math.PI * 2,
        side = b.sweep ? 1 : -1,
        top = mix(0.44, 0.56, rnd(n, 2)),
        o = old[n],
        f = {
          g,
          q,
          b,
          k,
          wide,
          turns,
          share: o ? o.share : 1,
          cx: (b.x + b.x1) / 2,
          cy: (b.y + b.y1) / 2,
          side,
          lead,
          trail,
          seed: 7 + n * 9.37 + rnd(n, 3) * 5,
          dir: o ? o.dir : 1,
          on: false,
          peak: 0,
          rows: [],
          h: new Float32Array(NR + 1),
          d: new Float32Array(NR + 1),
          t: new Float32Array(NR + 1),
          vt: new Float32Array(NR + 1),
          x0: 1e9,
          x1: -1e9,
          y0: 1e9,
          y1: -1e9,
        };
      for (let j = 0; j <= NR; j++) {
        const u = j / NR,
          s = b.s - lead + (lead + b.len + trail) * u,
          [x, y] = pointAt(L, s),
          [tx, ty] = wayAt(L, s),
          nx = ty * side,
          ny = -tx * side;
        f.rows.push({
          s,
          /* the same place on every lane of the veil */ m: g.map((q) =>
            s < b.s
              ? q.b.s - (b.s - s)
              : s > b.s + b.len
                ? q.b.s + q.b.len + (s - b.s - b.len)
                : q.b.s + ((s - b.s) / b.len) * q.b.len,
          ),
          ph: turns * u + 0.7 * Math.sin(u * 5 + n * 2.4),
          x,
          y,
          tx,
          ty,
          nx,
          ny,
          w: ss(0, top, u) * (1 - ss(top, 1, u)),
        });
        f.x0 = Math.min(f.x0, x);
        f.x1 = Math.max(f.x1, x);
        f.y0 = Math.min(f.y0, y);
        f.y1 = Math.max(f.y1, y);
      }
      if (o && o.g.length === g.length && Math.abs(o.b.len - b.len) < 2) {
        for (const z of ['h', 't', 'vt']) f[z].set(o[z]);
        f.on = o.on;
        f.peak = o.peak;
      }
      f.glint = glint(f, n);
      return f;
    });
    for (let n = folds.length; n < glints.length; n++) glints[n].replaceChildren();
  }
  /* The lane itself becomes a little brighter where the light gathers: one small picture per bend, only its opacity changes. */
  const glints = [];
  function glint(f, n) {
    let e = glints[n];
    if (!e) {
      e = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
      e.setAttribute('class', 'glint');
      e.setAttribute('aria-hidden', 'true');
      (glints[n - 1] || $('#lanes')).after(e);
      glints[n] = e;
    }
    const m = 20,
      X = Math.floor(f.x0) - m,
      Y = Math.floor(f.y0) - m,
      w = Math.ceil(f.x1 - f.x0) + 2 * m,
      h = Math.ceil(f.y1 - f.y0) + 2 * m;
    e.style.cssText = `left:${X}px;top:${Y}px;width:${w}px;height:${h}px`;
    e.setAttribute('viewBox', `${X} ${Y} ${w} ${h}`);
    e.innerHTML = f.g
      .map((q, j) => {
        const L = q.q.L,
          a = pointAt(L, q.b.s - f.lead),
          b = pointAt(L, q.b.s + q.b.len + f.trail);
        return `<linearGradient id="gl${n}-${j}" gradientUnits="userSpaceOnUse" x1="${a[0]}" y1="${a[1]}" x2="${b[0]}" y2="${b[1]}">${[0, 0.05, 0.25, 0.42, 0.25, 0.05, 0].map((o, i) => `<stop offset="${[0.02, 0.2, 0.36, 0.5, 0.64, 0.8, 0.98][i]}" style="stop-color:light-dark(${NIGHT[L.c - 1]},#fff)" stop-opacity="${o}"/>`).join('')}</linearGradient><path stroke="url(#gl${n}-${j})" d="M${a}L${q.b.x} ${q.b.y}A${q.b.r} ${q.b.r} 0 0 ${q.b.sweep} ${q.b.x1} ${q.b.y1}L${b}" stroke-dasharray="9999"/>`;
      })
      .join('');
    f.paths = [...e.querySelectorAll('path')];
    f.shown = -1;
    return e;
  }
  function shine(f) {
    const o = Math.round(sat(Math.sqrt(f.peak * f.share) * 1.1) * 50) / 50;
    if (o !== f.shown) {
      f.shown = o;
      f.glint.style.opacity = o || '';
      f.glint.style.willChange = o ? 'opacity' : '';
    }
    if (!o) return;
    /* never beyond the end of the lane */ f.g.forEach((m, i) => {
      const len = f.lead + m.b.len + f.trail,
        c = Math.round(clamp(m.q.cur - m.b.s + f.lead, 0, len));
      if (m.c !== c) {
        m.c = c;
        f.paths[i].style.strokeDasharray = `${c} 9999`;
      }
    });
  }
  /* The veil is thrown by the light in the lanes. The light (q.c) has weight: it follows close behind the end of the lane, but not at
   any speed. Where it is, the silk stands out at once, already on the way into the bend; so its fullest place travels along the arc.
   What it has left sinks back, the sooner the further the light is away. The free edge swings after it on a spring. */
  const bell = (x) => (x > 0 ? Math.exp(-((x / 95) ** 2)) : Math.exp(-((x / 210) ** 2)));
  function sway(f, dt) {
    if (f.y1 < oy - 420 || f.y0 > oy + G.vh + 420) {
      if (f.on) hush(f);
      return false;
    }
    const { rows, h, vt, t, d, q } = f,
      sc = R.sc,
      near = q.amp > 0.004 && q.c > rows[0].s - 260 && q.c0 < rows[NR].s + 640;
    if (!near && !f.on) return false;
    f.on = true;
    if (near) f.dir += (q.dir - f.dir) * (1 - Math.exp(-dt * 9));
    let max = 0;
    const n = dt > 0.02 ? 3 : 2,
      e = dt / n,
      up = 1 - Math.exp(-dt * (30 + 60 * speed));
    for (let j = 0; j <= NR; j++) {
      const r = rows[j];
      let g = 0;
      if (near) for (let i = 0; i < 4; i++) g = Math.max(g, bell((r.s - mix(q.c0, q.c, (i + 1) / 4)) / sc));
      g *= r.w * q.amp * mix(1.25, 1, f.wide);
      d[j] = g;
      h[j] +=
        g > h[j]
          ? (g - h[j]) * up
          : (g - h[j]) * (1 - Math.exp(-dt * mix(1.7, R.phone ? 6.5 : 3.4, ss(40, 460, Math.abs(q.c - r.s)))));
      for (let i = 0; i < n; i++) {
        vt[j] += (190 * (h[j] - t[j]) - 21 * vt[j]) * e;
        t[j] += vt[j] * e;
      }
      max = Math.max(max, h[j], t[j]);
    }
    f.peak = max;
    if (max < 0.003 && !(near && q.amp > 0.02)) hush(f);
    else shine(f);
    return f.on;
  }
  /* Bends that stand close together share one light: the fullest veil leads, the others are a breath beside it. */
  function share(dt) {
    for (const f of folds) {
      if (!f.on) {
        f.share = 1;
        continue;
      }
      let a = f.peak ** 2 + 1e-6,
        b = a;
      for (const o of folds)
        if (o !== f && o.on) b += o.peak ** 2 * Math.exp(-((f.cx - o.cx) ** 2 + (f.cy - o.cy) ** 2) / (330 * R.sc) ** 2);
      f.share += (Math.max(0.22, a / b) - f.share) * (1 - Math.exp(-dt * 12));
    }
    /* the same for the ends of lanes that run side by side */
    const e = run.filter((q) => q.P > 0.02 && q.cur > 0).map((q) => [q, ...pointAt(q.L, q.cur)]);
    for (const [q, x, y] of e) {
      let n = 0;
      for (const [o, u, v] of e) if (o !== q) n += (o.P / q.P) * Math.exp(-((x - u) ** 2 + (y - v) ** 2) / (170 * R.sc) ** 2);
      q.damp = 1 / Math.sqrt(1 + 0.55 * Math.min(4, n));
    }
  }
  const hush = (f) => {
    for (const z of ['h', 't', 'vt', 'd']) f[z].fill(0);
    f.on = false;
    f.peak = 0;
    f.share = 1;
    shine(f);
  };
  /* ---------- the mesh ---------- */
  const put = (x, y, v, s, r, g, b, i, k, q1, q2, q3) => {
    if (n >= MAXV - 4) return;
    let j = n * NF;
    V[j] = x;
    V[j + 1] = y;
    V[j + 2] = v;
    V[j + 3] = s;
    V[j + 4] = r;
    V[j + 5] = g;
    V[j + 6] = b;
    V[j + 7] = i;
    V[j + 8] = k;
    V[j + 9] = q1;
    V[j + 10] = q2;
    V[j + 11] = q3;
    n++;
  };
  /* strips follow one another in one buffer: the last point twice, the first point twice */
  let fresh = true;
  const cut = () => {
      if (n > n0 && !fresh) {
        V.copyWithin(n * NF, (n - 1) * NF, n * NF);
        n++;
      }
      fresh = true;
    },
    one = (...a) => {
      put(...a);
      if (fresh) {
        fresh = false;
        if (n - 1 > n0) {
          V.copyWithin(n * NF, (n - 1) * NF, n * NF);
          n++;
        }
      }
    };
  const quad = (x, y, rx, ry, c, i, k, q1 = 0, q2 = 0, q3 = 0, vx = 1, vy = 1) => {
    cut();
    one(x - rx, y - ry, -vx, -vy, ...c, i, k, q1, q2, q3);
    one(x + rx, y - ry, vx, -vy, ...c, i, k, q1, q2, q3);
    one(x - rx, y + ry, -vx, vy, ...c, i, k, q1, q2, q3);
    one(x + rx, y + ry, vx, vy, ...c, i, k, q1, q2, q3);
  };

  /* The light along a lane. E keeps, piece by piece, how awake it still is where the end of the lane has passed. Two halves, one on
   each side; what points to the sky reaches further, as the curtain above its hem. */
  function along(q, y0, y1) {
    const { L, E, cur, P } = q;
    if (cur <= 0) return;
    const { sc, phone } = R,
      c = C[L.c - 1],
      ahead = (13 + 15 * P) * sc,
      run2 = 190 * sc,
      end = Math.min(L.len, cur + ahead),
      tip = Math.max(P, 0.13);
    for (let u = 0; u < L.parts.length; u++) {
      const b = L.parts[u];
      if (b.s > end) break;
      if (Math.max(b.y, b.y1) < y0 || Math.min(b.y, b.y1) > y1) continue;
      /* long straight pieces: only what is in view */
      let a = 0,
        e = Math.min(b.len, end - b.s);
      if (b.down && !b.r) {
        a = Math.max(0, y0 - b.y);
        e = Math.min(e, y1 - b.y);
      }
      if (e <= a) continue;
      const st = b.r ? b.len / 9 : BIN,
        near0 = cur - 150,
        near1 = cur + 150;
      /* inside a bend there is only its radius of room, and beside it little more */
      const pr = !b.r && L.parts[u - 1],
        nx1 = !b.r && L.parts[u + 1];
      /* beside text it stays low, and does not shoot up again in the bend next to it */
      const pt = b.r && L.parts[u - 1]?.tight < 1,
        nt = b.r && L.parts[u + 1]?.tight < 1,
        room = (i) =>
          b.tight < 1
            ? mix(0.6, b.tight, ss(0, 110, Math.min(i, b.len - i)))
            : mix(pt ? 0.6 : 1, nt ? 0.6 : 1, b.r ? ss(0, 1, i / b.len) : 0);
      for (const side of [-1, 1]) {
        const in0 = pr && pr.r && (pr.sweep ? 1 : -1) === side,
          in1 = nx1 && nx1.r && (nx1.sweep ? 1 : -1) === side;
        cut();
        for (let i = a, go = true; go;) {
          const s = b.s + i;
          let tx, ty, x, y;
          if (b.r) {
            const f = ((i / b.len) * Math.PI) / 2,
              k = Math.cos(f),
              j = Math.sin(f),
              hx = Math.sign(b.x1 - b.x),
              hy = Math.sign(b.y1 - b.y);
            tx = hx * (b.vert ? j : k);
            ty = hy * (b.vert ? k : j);
            x = b.x + (b.x1 - b.x) * (b.vert ? 1 - k : j);
            y = b.y + (b.y1 - b.y) * (b.vert ? j : 1 - k);
          } else {
            const f = i / b.len;
            x = b.x + (b.x1 - b.x) * f;
            y = b.y + (b.y1 - b.y) * f;
            tx = Math.sign(Math.round(b.x1 - b.x));
            ty = tx ? 0 : Math.sign(b.y1 - b.y);
          }
          const nx = -ty * side,
            ny = tx * side,
            o = Math.min(s, cur) / BIN,
            j = o | 0,
            w = mix(E[j] || 0, E[j + 1] || 0, o - j),
            head = s > cur ? 1 - ss(0, 1, (s - cur) / (ahead || 1)) : 1,
            d = cur - s,
            /* slim at the end, widest some way behind it, then a long even taper */ swell = ss(-20, run2, d),
            near = tip * q.damp * (0.28 + 0.72 * swell) * Math.exp(-Math.max(0, d - run2) / (240 * sc));
          const g = grow(y),
            awake = sat(w * swell * mix(1, q.damp, 0.7) + near),
            reach =
              mix(phone ? 13 : 19, phone ? mix(25, 32, tx * tx) : mix(38, 56, tx * tx), awake) *
              mix(0.62, 1, swell) *
              mix(0.9, 1.12, g - 0.5) *
              room(s - b.s),
            k = (ny < 0 ? 1 - 0.45 * ny : 1 - 0.45 * ny) * 1.75,
            inner = b.r && (b.sweep ? 1 : -1) === side,
            far =
              (s > cur ? Math.sqrt(Math.max(0.01, 1 - ((s - cur) / (ahead || 1)) ** 2)) : 1) *
              Math.min(
                reach * k,
                inner ? b.r : 1e3,
                in0 ? pr.r + (s - b.s) * 0.5 : 1e3,
                in1 ? nx1.r + (b.s + b.len - s) * 0.5 : 1e3,
              ),
            v = reach * 1.75;
          const I =
              (0.26 * g + awake * 0.66 * mix(0.62, 1.12, sat((g - 0.55) / 0.7))) *
              head *
              ss(G.hero - 30, G.hero + 70, y) *
              ss(0, 60, s) *
              (L.home ? 1 - ss(L.len - 110, L.len - 10, s) : 1),
            S = s + side * 46 * (1 - ss(cur - 90, cur, s));
          one(x, y, 0, S, c[0], c[1], c[2], I, 0.4 * ty * ty, reach, awake, q.dir);
          one(x + nx * far, y + ny * far, v, S, c[0], c[1], c[2], I, 0.4 * ty * ty, reach, awake, q.dir);
          if (i >= e) go = false;
          else i = Math.min(e, i + (P > 0.02 && s > near0 && s < near1 ? 9 : st));
        }
      }
    }
  }

  /* the veil of a bend: columns from between the lanes out to its free edge, rays in rows */
  const COLS = [0, 0.03, 0.07, 0.12, 0.19, 0.28, 0.4, 0.55, 0.74, 1],
    XY = [],
    LIT = [];
  function veil(f) {
    if (f.peak * f.share < 0.003) return;
    const { rows, g, h, t, q, dir } = f,
      { sc, phone } = R,
      m = g.length,
      inner = m - 1,
      gap = m > 1 ? (g[0].b.r - g[m - 1].b.r) / inner : 0,
      big = Math.min(f.k, phone ? 230 : 370) * mix(0.92, 1.08, sat((grow(f.y0) - 0.55) / 0.6)),
      nc = COLS.length + inner,
      sh = mix(1, f.share, 0.75);
    /* folds and rays belong to a full veil only: a little light is a smooth swell */
    const rich = ss(0.16, 0.46, f.peak) * mix(0.3, 1, f.wide),
      flow = (f.flow = ((q.c - rows[0].s) / (rows[NR].s - rows[0].s)) * f.turns * 0.16) + T * 0.55;
    for (let j = 0; j <= NR; j++) {
      const r = rows[j],
        clip = ss(-6, 125 * sc, q.cur - r.s),
        H = h[j] * clip * big * sh,
        E = Math.max(t[j] * clip * big * sh, H * 0.7),
        ph = r.ph - flow + f.seed,
        row = XY[j] || (XY[j] = []),
        lit = LIT[j] || (LIT[j] = []);
      r.H = H;
      r.p = ph;
      const L = Math.min(1.15, 1.75 * Math.sqrt(Math.max(0, h[j]))) * mix(1, f.share, 0.55);
      for (let c = 0; c < nc; c++) {
        const v = c < inner ? (c - inner) / inner : COLS[c - inner],
          o = row[c] || (row[c] = [0, 0, 0, 1]);
        /* every lane gives light only as far as it reaches itself */ lit[c] =
          L * ss(-6, 130 * sc, g[c < inner ? inner - c : 0].q.cur - r.m[c < inner ? inner - c : 0]);
        if (v < 0) {
          const q = (inner - c) * gap;
          o[0] = r.x - r.nx * q;
          o[1] = r.y - r.ny * q;
          o[2] = v;
          o[3] = 1;
          continue;
        }
        const w = ph - v * 1.1,
          out = mix(H * v, E * v, v) * 0.92,
          lean = dir * (H * 0.12 * v + E * 0.22 * v * v) + v * v * Math.sin(w) * E * 0.075 * rich,
          lift = E * 0.16 * v * v * sat(0.55 - r.ny * 0.6);
        let dx = r.nx * out + r.tx * lean,
          dy = r.ny * out + r.ty * lean - lift;
        /* it stays on the page */ const room = (dx > 0 ? G.vw - r.x : r.x) * 1.12 + 6;
        dx = Math.sign(dx) * room * (1 - Math.exp(-Math.abs(dx) / room));
        o[0] = r.x + dx;
        o[1] = r.y + dy;
        o[2] = v;
        o[3] = 1 - v * 0.22 * Math.cos(w) * rich;
      }
    }
    const col = (v) => {
      /* between the lanes each has its own colour; outside they follow one another in the same order */
      const x = v < 0 ? -v * inner : v * (m > 1 ? m - 1 : 1.5),
        i = Math.min(3, x | 0),
        k = x - i,
        id = (n) => (m > 1 ? C[g[Math.min(m - 1, n)].q.L.c - 1] : C[clamp(g[0].q.L.c - 1 + n * (g[0].q.L.c < 4 ? 1 : -1), 0, 3)]);
      return mixc(id(i), id(i + 1), k * k * (3 - 2 * k) * (m > 1 || v < 0 ? 1 : 0.75));
    };
    /* a little light has the colour of its lane; the others unfold with it */
    const K = XY[0].slice(0, nc).map((o) => [0, 0.25, 0.5, 0.75, 1].map((k) => col(o[2] < 0 ? o[2] : o[2] * k)));
    for (let c = 0; c < nc - 1; c++) {
      cut();
      for (let j = 0; j <= NR; j++) {
        const l = LIT[j],
          z = Math.max(6, rows[j].H),
          x = sat(h[j] * 2.2) * 4,
          i = Math.min(3, x | 0),
          k = x - i;
        for (let e = 0; e < 2; e++) {
          const p = XY[j][c + e],
            a = K[c + e][i],
            b = K[c + e][i + 1];
          one(
            p[0],
            p[1],
            p[2],
            rows[j].p,
            mix(a[0], b[0], k),
            mix(a[1], b[1], k),
            mix(a[2], b[2], k),
            l[c + e],
            2,
            z,
            p[3],
            rich,
          );
        }
      }
    }
  }
  const mixc = (a, b, k) => [mix(a[0], b[0], k), mix(a[1], b[1], k), mix(a[2], b[2], k)];
  /* The end: all light has come home. Out of the first lane a curtain opens over the last hill; its hem leaves the lane where that bends. */
  function home() {
    const w = tailend.way;
    if (w <= 0.05) return;
    const q = R.end,
      N = 64,
      on = ss(0.05, 0.9, w);
    cut();
    for (let i = 0; i <= N; i++) {
      const u = i / N,
        e = u * u * (3 - 2 * u) * 0.5 + u * 0.5,
        x = q.x + (q.x1 - q.x) * e,
        d = 1 - Math.exp(-u * 9),
        y =
          q.y +
          q.drop * d +
          (q.y1 - q.y - q.drop) * e * e +
          q.wave * ss(0.04, 0.4, u) * (Math.sin(u * 8.2 + T * 0.17) + 0.5 * Math.sin(u * 15 - T * 0.11)),
        I = q.a * ss(0, 0.1, u) * (1 - ss(0.3, 1, u)) * (1 - ss(on * 1.35 - 0.35, on * 1.35, u)),
        z = (q.top ? Math.min(q.h, y - q.top) : q.h) * (0.82 + 0.18 * Math.sin(u * 9 - T * 0.13)) * mix(0.72, 1, ss(0, 0.3, u)),
        lean = 14 * Math.sin(u * 6 + T * 0.12);
      one(x, y + z * 0.13, -0.13, x, ...C[0], I * 0.66, 1, 1, 0.9, z);
      one(x + lean, y - z, 1, x, ...C[0], I * 0.66, 1, 1, 0.9, z);
    }
  }
  /* the light on the edge of a card, from where the light is */
  function edge(b, lights) {
    let any = false;
    for (const l of lights) {
      const dx = Math.max(b.x0 - l.x, 0, l.x - b.x1),
        dy = Math.max(b.y0 - l.y, 0, l.y - b.y1);
      if (dx * dx + dy * dy < (l.r * 2.1) ** 2) {
        any = true;
        break;
      }
    }
    if (!any) return;
    cut();
    const g = mix(0.5, 1, sat((grow((b.y0 + b.y1) / 2) - 0.55) / 0.6)),
      dot = (x, y, nx, ny) => {
        let I = 0,
          r = 0,
          gr = 0,
          bl = 0;
        for (const l of lights) {
          const d = ((x - l.x) ** 2 + (y - l.y) ** 2) / (l.r * l.r);
          if (d > 5) continue;
          const a = l.a * Math.exp(-d * 1.1);
          I += a;
          r += a * l.c[0];
          gr += a * l.c[1];
          bl += a * l.c[2];
        }
        if (I > 0) {
          r /= I;
          gr /= I;
          bl /= I;
        }
        I = Math.min(1, I) * g;
        one(x - nx * 3, y - ny * 3, -3, 0, r, gr, bl, I, 3, 0, 0, 0);
        one(x + nx * 26, y + ny * 26, 26, 0, r, gr, bl, I, 3, 0, 0, 0);
      };
    const K = [
      [b.x1 - b.r[1], b.y0 + b.r[1], b.r[1], -90],
      [b.x1 - b.r[2], b.y1 - b.r[2], b.r[2], 0],
      [b.x0 + b.r[3], b.y1 - b.r[3], b.r[3], 90],
      [b.x0 + b.r[0], b.y0 + b.r[0], b.r[0], 180],
    ];
    let lx = b.x0 + b.r[0],
      ly = b.y0;
    const line = (x, y, nx, ny) => {
      const m = Math.ceil(Math.hypot(x - lx, y - ly) / 34);
      for (let i = 0; i < m; i++) dot(mix(lx, x, i / m), mix(ly, y, i / m), nx, ny);
    };
    K.forEach(([x, y, r, a], i) => {
      const v = (j) => [Math.cos(((a + j * 15) * Math.PI) / 180), Math.sin(((a + j * 15) * Math.PI) / 180)],
        f = v(0);
      line(x + f[0] * r, y + f[1] * r, f[0], f[1]);
      for (let j = 0; j <= 6; j++) {
        const d = v(j);
        dot(x + d[0] * r, y + d[1] * r, d[0], d[1]);
        lx = x + d[0] * r;
        ly = y + d[1] * r;
      }
    });
    line(b.x0 + b.r[0], b.y0, 0, -1);
    dot(b.x0 + b.r[0], b.y0, 0, -1);
  }
  function tail() {
    const w = tailend.way,
      a = R.tail;
    if (w <= 0) return;
    const { sc } = R,
      E = run[0].P,
      to = w * 1.12;
    for (const side of [-1, 1]) {
      cut();
      for (const q of a) {
        const e = 1 - ss(to - 0.16, to, q.u);
        if (e <= 0 && q.u > to + 0.05) break;
        const r = mix(26, side < 0 ? 78 : 46, ss(0.16, 0.7, q.u)) * sc * (1 + 0.2 * E),
          I = (0.62 + 0.4 * E) * e * ss(0, 0.14, q.u) * (1 - ss(0.72, 0.97, q.u)),
          f = side * Math.min(r * 1.75, 205 * R.B.k),
          c = side < 0 ? C[3] : C[0];
        one(q.x, q.y, 0, q.s, ...c, I, 0, r, 0.1, 1);
        one(q.x + q.nx * f, q.y + q.ny * f, r * 1.75, q.s, ...c, I, 0, r, 0.1, 1);
      }
    }
  }

  /* ---------- a frame ---------- */
  /* what has changed since the last one: how far every lane is, and what the light met on the way */
  function step(dt, still) {
    const jump = !still && Math.abs(scrollY - oy) > G.vh * 1.15,
      vs = dt ? Math.abs(scrollY - oy) / dt : 0;
    oy = scrollY;
    speed += (1 - Math.exp(-vs / 1500) - speed) * (1 - Math.exp(-dt * (vs / 1500 > speed ? 14 : 3)));
    let live = false;
    const fade = Math.exp(-dt / 1.5),
      goal = 0.34 + 0.66 * speed;
    for (const q of run) {
      const cur = q.L.cur,
        d = cur - q.cur;
      q.fresh = false;
      if (still || jump || q.cur < -5 || calm.matches) {
        if (jump || still) q.E.fill(0);
        q.cur = q.c = q.c0 = cur;
        q.amp = 0;
        q.P *= 0.5;
        continue;
      }
      if (Math.abs(d) > 0.4 && cur > 0) {
        q.dir = d > 0 ? 1 : -1;
        const k = 1 - Math.exp(-dt * 9);
        q.P += (goal - q.P) * k;
        q.go = Math.max(q.go, speed);
        const a = Math.max(0, (Math.min(q.cur, cur) / BIN) | 0),
          b = Math.min(q.E.length - 1, (cur / BIN) | 0),
          e = mix(0.3, 0.85, speed);
        if (d > 0) for (let i = a; i <= b; i++) q.E[i] = Math.max(q.E[i], e);
        else {
          for (let i = Math.max(0, b - 10); i <= b; i++) q.E[i] = Math.max(q.E[i], e * ss(-11, -5, i - b));
        }
      } else q.P *= Math.exp(-dt / 0.75);
      {
        /* the light behind the end, and how hard it is thrown */ const go = Math.abs(d) > 0.4 && cur > 0,
          want = go ? 1.4 * speed ** 1.35 : 0;
        q.amp += (want - q.amp) * (1 - Math.exp(-dt * (want > q.amp ? 24 : 2.6)));
        if (q.amp < 0.004) q.amp = 0;
        const to = cur - 48 * R.sc;
        if (q.c < -0.5 && q.c !== to && q.cur < 0) q.c = to;
        q.c0 = q.c;
        q.c += clamp((to - q.c) * (1 - Math.exp(-dt * 38)), -9000 * dt, 9000 * dt);
      }
      if (q.P < 0.01) q.P = 0;
      q.cur = cur;
      let m = 0;
      for (let i = 0; i < q.E.length; i++)
        if (q.E[i] > 0) {
          q.E[i] = q.E[i] < 0.006 ? 0 : q.E[i] * fade;
          m = 1;
        }
      if (m || q.P || q.amp) live = true;
      q.any = m;
    }
    if (still && house) {
      tint(house.e, 0, 'lit', house);
      for (const t of titles) tint(t.e, 0, 'lanelit', t);
    }
    if (still)
      for (const f of folds) {
        /* at rest: a soft edge of light around the outside of the bends */ f.rows.forEach((r, j) => {
          f.h[j] = f.t[j] = r.w * 0.11;
        });
        /* on: once things move again it calms down like any other */ f.dir = 1;
        f.share = 1;
        f.peak = 0.11;
        f.on = true;
        shine(f);
      }
    else {
      light(dt);
      for (const f of folds)
        if (jump) hush(f);
        else if (sway(f, dt)) live = true;
      share(dt);
    }
    if (!still && run.length) {
      tint(house.e, ss(0.12, 0.6, run[0].cur > house.s - 60 ? at(run[0].E, house.s) : 0), 'lit', house);
      for (const t of titles) tint(t.e, ss(0.12, 0.62, t.q.cur > t.s ? at(t.q.E, t.s) : 0), 'lanelit', t);
    }
    for (let i = hits.length; i--;) if ((hits[i].t += dt) > 1.8) hits.splice(i, 1);
    if (speed < 0.004) speed = 0;
    return live || hits.length > 0 || speed > 0;
  }
  /* The light has weight: it runs on along the lane after the end of it has passed, and slows down. */
  function light(dt) {
    for (const q of run)
      if (q.any) {
        const E = q.E,
          c = q.dir * Math.min(0.9, (520 * R.sc * q.go * dt) / BIN),
          n = Math.min(E.length - 1, Math.max(1, (q.cur / BIN) | 0));
        q.go *= Math.exp(-dt / 1.6);
        if (c > 0) for (let i = n; i > 0; i--) E[i] += (E[i - 1] - E[i]) * c;
        else for (let i = 0; i < n; i++) E[i] -= (E[i + 1] - E[i]) * c;
      }
  }
  /* What the light passes takes on some of it, exactly as long as it is there: titles beside a lane, the windows of the house */
  const tint = (e, k, name, o) => {
    k = Math.round(k * 40) / 40;
    if (o.k === k) return;
    o.k = k;
    e.classList.toggle(name, k > 0);
    e.style.setProperty('--' + name, k);
  };
  const isDark = () => {
    const t = root.dataset.theme;
    return t ? t === 'dark' : night.matches;
  };
  function paint() {
    const vh = G.vh,
      M = Math.round(vh * 0.3),
      h = Math.min(Math.ceil(vh + 2 * M), Math.ceil(G.height - G.hero + 60)),
      wz = Math.min(devicePixelRatio || 1, 1.5, Math.sqrt(1.5e6 / (G.vw * h))) * [1, 0.75, 0.55][level],
      cw = Math.round(G.vw * wz),
      ch = Math.round(h * wz),
      lo = G.hero - 60,
      hi = G.height - h;
    if (cv.width !== cw || cv.height !== ch || W !== G.vw || Ht !== h) {
      cv.width = cw;
      cv.height = ch;
      W = G.vw;
      Ht = h;
      cv.style.width = W + 'px';
      cv.style.height = h + 'px';
      top = -1e6;
    }
    /* it is moved only when the page has left its margin */
    const want = Math.round(clamp(scrollY - M, lo, Math.max(lo, hi)));
    if (Math.abs(top - want) > M * 0.45 || ((want === lo || want === Math.round(hi)) && top !== want)) {
      top = want;
      cv.style.transform = `translate3d(0,${top}px,0)`;
    }
    n = n0 = 0;
    fresh = true;
    const y0 = Math.max(top, scrollY - 60) - 90,
      y1 = Math.min(top + h, scrollY + vh + 60) + 90,
      see = (a, b) => b > y0 && a < y1;
    if (see(R.end.y - R.end.h - 60, R.end.y1 + 60)) home();
    for (const q of run) along(q, y0, y1);
    if (see(R.tail[0].y, G.height)) tail();
    for (const f of folds) if (see(f.y0 - 330, f.y1 + 260)) veil(f);
    cut();
    const lit = n;
    let cut1 = n;
    /* room for the text */
    n0 = n;
    fresh = true;
    for (const m of masks)
      if (see(m.y0, m.y1)) {
        const f = R.phone ? 20 : 38,
          rx = (m.x1 - m.x0) / 2 + 2,
          ry = (m.y1 - m.y0) / 2 - 1;
        quad((m.x0 + m.x1) / 2, (m.y0 + m.y1) / 2, rx + f, ry + f, [0, 0, 0], 0, 4, rx, ry, f, rx + f, ry + f);
      }
    cut1 = n;
    /* edges last: a button stands beside its text */
    n0 = n;
    fresh = true;
    const lights = [];
    for (const q of run)
      if (q.P > 0.03 && q.cur > 0) {
        const [x, y] = pointAt(q.L, Math.max(0, q.cur - 60 * R.sc));
        if (y > G.hero) lights.push({ x, y, r: 112 * R.sc, a: q.P * 0.9, c: C[q.L.c - 1] });
      }
    for (const q of hits)
      lights.push({
        x: q.to,
        y: q.y,
        r: (50 + 110 * q.t) * Math.max(0.8, R.sc),
        a: 0.95 * Math.min(0.9, at(q.q.E, q.s)) * ss(0, 0.16, q.t) * (1 - ss(0.6, 1.8, q.t)),
        c: C[q.c],
      });
    if (lights.length) for (const b of rims) if (see(b.y0, b.y1)) edge(b, lights);
    gl.viewport(0, 0, cw, ch);
    gl.clearColor(0, 0, 0, 0);
    gl.clear(gl.COLOR_BUFFER_BIT);
    gl.bufferSubData(gl.ARRAY_BUFFER, 0, V.subarray(0, n * NF));
    gl.uniform4f(U.R, W, h, top, 0);
    gl.uniform1f(U.T, T);
    gl.uniform1f(U.D, 1 - dark);
    for (let i = 0; i < 4; i++) gl.uniform3fv(U['c' + i], C[i]);
    /* light over light adds up by night; by day colour lies over colour */
    const over = () =>
      gl.blendFuncSeparate(gl.ONE, dark > 0.5 ? gl.ONE_MINUS_SRC_COLOR : gl.ONE_MINUS_SRC_ALPHA, gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    over();
    if (lit) gl.drawArrays(gl.TRIANGLE_STRIP, 0, lit);
    if (cut1 > lit) {
      gl.blendFunc(gl.ZERO, gl.ONE_MINUS_SRC_ALPHA);
      gl.drawArrays(gl.TRIANGLE_STRIP, lit, cut1 - lit);
    }
    if (n > cut1) {
      over();
      gl.drawArrays(gl.TRIANGLE_STRIP, cut1, n - cut1);
    }
    frames++;
    return lit > 0;
  }
  /* Called by the page after every change of the lanes, and by itself while light is under way. */
  let done = -1,
    even = false,
    pace = 1,
    moving = false;
  /* When the page is about to draw as well (asked), it moves the lanes first and calls here itself: the light is never a frame behind. */
  const again = () => {
    timer = 0;
    if (!raf && !document.hidden)
      raf = requestAnimationFrame((t) => {
        raf = 0;
        if (asked) return again();
        frame(t, true);
      });
  };
  function frame(now, own) {
    if (!R || hold || lost || !root.classList.contains('live')) return;
    /* the page has already drawn this one: only go on */ if (now === done) {
      if (own && moving && !timer) again();
      return;
    }
    done = now;
    moving = false;
    const below = scrollY + G.vh > G.hero + 24;
    if (!below) {
      oy = scrollY;
      for (const q of run) q.cur = q.c = q.c0 = q.L.cur;
      /* made ready while nobody waits for it */ if (!gl && (scrollY > 4 || sky.state().t >= sky.END)) start();
      return;
    }
    if (!start()) return;
    const still = calm.matches,
      ms = last ? now - last : 16.7,
      dt = still ? 0 : Math.min(0.05, ms / 1000);
    last = now;
    const goal = +isDark();
    if (dark === null || still) dark = goal;
    let turning = dark !== goal;
    if (turning) dark = Math.abs(goal - dark) < 0.02 ? goal : dark + (goal - dark) * (1 - Math.exp(-dt * 7));
    C.forEach((c, i) => c.forEach((_, j) => (c[j] = mix(CD[i][j], CN[i][j], dark))));
    const paused = sky.state().paused;
    if (!still && !paused) T += dt * pace;
    const live = step(dt, still);
    pace += (+live - pace) * (1 - Math.exp(-dt * (live ? 6 : 2)));
    paint();
    /* a slow machine gets a coarser picture, not fewer */
    if (live && own && even && ms < 120) {
      beat += (ms - beat) * 0.05;
      if (beat > 25 && level < 2) {
        level++;
        beat = 16.7;
      }
    }
    clearTimeout(timer);
    timer = 0;
    if (still) return;
    moving = live || turning;
    const brisk = hits.length || speed > 0.02 || run.some((q) => q.P > 0.06);
    /* once it only calms down, every second picture is enough */
    even = brisk;
    if (moving) {
      if (brisk || turning) again();
      else timer = setTimeout(again, 24);
    } else last = 0;
  }
  document.addEventListener('visibilitychange', () => {
    last = 0;
    if (!document.hidden) frame(performance.now(), true);
  });
  night.addEventListener('change', () => frame(performance.now(), true));
  new MutationObserver(() => frame(performance.now(), true)).observe(root, { attributes: true, attributeFilter: ['data-theme'] });
  return {
    layout,
    frame: (now) => frame(now, false),
    /* a message has met its lane */
    hit(q) {
      if (calm.matches || !run.length) return;
      const r = run.find((r) => r.L === q.L);
      if (r) hits.push({ q: r, s: q.s, y: q.y, to: q.to, c: q.L.c - 1, t: 0 });
    },
    /* for tests: hold the clock and turn it by hand */
    test: {
      hold: (v) => (hold = v),
      go(dt) {
        if (!start()) return;
        step(dt, false);
        T += dt;
        paint();
      },
      still() {
        step(0, true);
        paint();
      },
      state: () => ({
        n,
        top,
        W,
        Ht,
        cw: cv.width,
        ch: cv.height,
        level,
        frames,
        folds: folds.map((f) => +f.peak.toFixed(2)),
        speed,
        beat,
        cur: run.map((q) => q.cur),
        amp: run.map((q) => +q.amp.toFixed(2)),
      }),
      paint,
      time: (v) => (T = v),
    },
  };
})();
