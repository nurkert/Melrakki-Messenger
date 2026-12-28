// SPDX-License-Identifier: AGPL-3.0-or-later
/* The curtain across the sky: long rolling waves, seen from a little below. It knows the ribbon only as rows from the fox to the lip.
     lay(RB,G,P)      once per layout: where the stretch begins and ends, how long its waves are
     time(t,c,on)     once per frame: t clock of the show, c time of the breath, on false on the way home
     row(j,s,age)     one row; writes AT: along (px, the way the light travels), depth (px, + nearer = lower), lean, tall (px, outer edge),
                      loop (px along: how much further the line of the hem rolls than the sheet), bright (factor), own (0..1, how much is curtain)
     thread(...)      after the rows: the line of the hem as many soft lights; line(...) draws it
     swell()          0..1: how far a strong wave has filled the lip on the left; heavy() the last one: [seconds since it came, strength, number]
   The sheet itself never lies over itself: its rows only crowd where a wave rolls over. The line of light on its hem goes on, around the
   turn in one open loop. So a roll has no corner, no flap and no seam, whatever the wave does. */
export const WAVES = (() => {
  const hyp = (a, b) => Math.sqrt(a * a + b * b),
    TAU = Math.PI * 2,
    sat = (x) => (x < 0 ? 0 : x > 1 ? 1 : x),
    ss = (a, b, x) => {
      x = sat((x - a) / (b - a));
      return x * x * (3 - 2 * x);
    },
    io = (x) => {
      x = sat(x);
      return x * x * x * (x * (6 * x - 15) + 10);
    },
    hash = (n) => {
      const x = Math.sin(n * 127.1 + 3.7) * 43758.5453;
      return x - Math.floor(x);
    },
    mix1 = (a, b, k) => a + (b - a) * k;
  /* sine from a table: two thousand of them every frame */
  const TB = new Float32Array(2050),
    TK = 2048 / TAU;
  for (let i = 0; i < 2050; i++) TB[i] = Math.sin(i / TK);
  const sn = (x) => {
      x *= TK;
      const f = Math.floor(x),
        i = f & 2047;
      return TB[i] + (TB[i + 1] - TB[i]) * (x - f);
    },
    cs = (x) => sn(x + Math.PI / 2);
  const AT = { along: 0, loop: 0, depth: 0, lean: 0, tall: 0, bright: 1, own: 0 };
  let RH,
    OW,
    XR,
    HG,
    LT,
    b = 1,
    e = 2,
    low = 70,
    a0 = 0,
    a1 = 1,
    l1 = 330,
    dip = 50,
    sc = 1,
    phone = false,
    end = 1,
    T = 0,
    C = 0,
    ON = true,
    speed = 26;
  const ROLL = [
    [0, 0],
    [0, 0],
  ];
  function lay(R, G, P) {
    phone = G.phone;
    sc = G.sc;
    const S = R.S;
    let j = 0;
    while (R.HY[j] > G.Y + 14 * sc && j < P) j++;
    a0 = S[j] - 20 * sc;
    while (j < P && S[j] < G.U0) j++;
    a1 = S[j];
    end = G.lipS;
    low = G.low;
    l1 = phone ? (a1 - a0) * 1.05 : Math.min(430 * sc, (a1 - a0) * 0.47);
    dip = phone ? low * 0.78 : Math.min(50 * sc, low * 0.66);
    speed = phone ? 15 : 27 * sc;
    /* how fast hem and outer edge run at each row */
    b = 1;
    while (b < P && S[b] < a0 - 40 * sc) b++;
    e = b;
    while (e < P - 1 && S[e] < a1 + 60 * sc) e++;
    [RH, OW, XR, HG, LT] = Array.from({ length: 5 }, () => new Float32Array(P + 1));
    for (let j = 0; j <= P; j++) {
      const a = Math.max(0, j - 3),
        z = Math.min(P, j + 3),
        nx = R.OX[j] - R.HX[j],
        ny = R.OY[j] - R.HY[j],
        d = 1 / ((hyp(nx, ny) || 1) * (S[z] - S[a]));
      RH[j] = ((R.HX[z] - R.HX[a]) * ny - (R.HY[z] - R.HY[a]) * nx) * d;
      const s = S[j],
        r = ss(a0 + (phone ? -10 : 40) * sc, a0 + (phone ? 150 : 320) * sc, s),
        l = 1 - ss(a1 - (phone ? 110 : 190) * sc, a1 + (phone ? 30 : 25) * sc, s);
      OW[j] = r * l;
      XR[j] = phone ? r * l : ss(0.15, 0.9, r) * (1 - ss(a1 - 400 * sc, a1 - 30 * sc, s));
      HG[j] = r * (phone ? l : l * (0.4 + 0.6 * l));
      LT[j] = ss(a0 - 160 * sc, a0 + 60 * sc, s) * (1 - 0.35 * ss(end - 90 * sc, end, s));
    }
    N0 = b >> 3;
    N1 = (e >> 3) + 1;
    SS = S;
    NODE = new Float32Array((N1 - N0 + 2) * 4);
  }
  /* what changes slowly along the way is worked out at every eighth row */
  let SS,
    N0 = 0,
    N1 = 0,
    NODE;
  function nodes() {
    const K = TAU / l1,
      g = C * speed,
      P = SS.length - 1;
    for (let n = N0, i = 0; n <= N1; n++, i += 4) {
      const q = SS[Math.min(P, n * 8)] - a0;
      NODE[i] = sn(K * 0.37 * (q - g * 0.8) + C * 0.021 + 1);
      NODE[i + 1] = 0.9 * sn(q * 0.006 + C * 0.17);
      NODE[i + 2] = (phone ? 40 : 36 * sc) * (sn(q * 0.0052 - C * 0.071 + 2) * 0.6 + 0.5 * sn(q * 0.0031 + C * 0.093));
      NODE[i + 3] = 0.6 * sn(q * 0.0067 - C * 0.127);
    }
  }
  /* A stronger wave, now and then, 12 to 45 s after the last one and never of the same strength. It starts behind the tail, the waves it
   meets grow and roll over further, a crest of light goes with it, and it ends in the lip, which swells and lets a heavy drop go. */
  const RUN = 10,
    WHEN = [13];
  for (let i = 1; i < 200; i++) WHEN[i] = WHEN[i - 1] + 12 + 33 * hash(i) ** 1.25;
  let num = 0,
    came = 99,
    much = 0;
  const LIP = 0.8;
  function roll(r, at, k) {
    r[0] = a0 - 260 * sc + (end - a0 + 520 * sc) * at;
    r[1] = at > 0 && at < 1 ? k : 0;
  }
  function time(t, c, on) {
    T = t;
    C = c;
    ON = on;
    const all = WHEN[199] + 30,
      x = c % all;
    let n = 199;
    while (n && WHEN[n] > x) n--;
    const k = 0.5 + 0.7 * hash(n + 9);
    roll(ROLL[0], (x - WHEN[n]) / RUN, k);
    num = n;
    came = x - WHEN[n] - RUN * LIP;
    much = k;
    if (came < 0 && n) {
      num = n - 1;
      came = x - WHEN[n - 1] - RUN * LIP;
      much = 0.5 + 0.7 * hash(n + 8);
    }
    /* the show has one of its own, close behind the front */
    roll(ROLL[1], (t - 4.5) / 4.6, on && t < 9.2 ? 0.7 : 0);
    nodes();
  }
  let gone = -1e9,
    S0 = 0;
  function row(j, s, age) {
    const own = OW[j],
      q = s - a0;
    AT.own = own;
    AT.along = AT.loop = AT.depth = AT.lean = AT.tall = 0;
    AT.bright = 1;
    if (j === b) {
      gone = -1e9;
      S0 = s;
    }
    let B = 0;
    for (let i = 0; i < 2; i++)
      if (ROLL[i][1]) {
        const r = ROLL[i],
          x = (s - r[0]) / ((phone ? 95 : 200) * sc + 30);
        if (x > -2.7 && x < 2.7) {
          const g = Math.exp(-x * x) * r[1] * LT[j];
          B += g;
          if (own < 1) {
            AT.depth += (1 - own) * (phone ? low * 0.3 : 22 * sc) * g;
            AT.lean += (1 - own) * 26 * sc * g * sn(x * 1.7 + 0.8);
          }
          AT.bright += 0.26 * g * g;
        }
      }
    if (own > 0 && j >= b && j <= e) {
      const i = ((j >> 3) - N0) * 4,
        v = (j & 7) / 8,
        K = TAU / l1,
        g = C * speed,
        k = T < 99 && ON && age < 3.4 ? io((age - 0.15) / 2.3) : 1;
      /* the waves travel; where the phase runs quickly one is short, where it runs slowly one opens wide */
      const u = K * 0.57,
        p = u * (q - g * 0.52) + 0.4,
        o = K * 0.93 * (q - g * 1.3) + 2,
        f = K * (q - g) + (phone ? 0.35 : 0.54) * sn(p) + (phone ? 0.05 : 0.13) * sn(o),
        pace = phone ? 1 : 1 + 0.308 * cs(p) + 0.121 * cs(o),
        z = mix1(NODE[i], NODE[i + 4], v),
        h = sn(f * 0.5 + C * 0.043 + 0.6),
        S1 = sn(f),
        C1 = cs(f);
      /* S1 is near and far. The near side of a wave runs ahead and rolls over the far one: a steep, round front, then a long slope. */
      const E = 0.86 + 0.13 * z + 0.3 * B - 0.1 * (pace - 1),
        over = phone ? 0.36 + 0.08 * z : Math.min(0.8, 0.62 + 0.12 * h + 0.12 * z + 0.22 * B),
        w = 1 / (K * pace),
        turn = XR[j] * k,
        sheet = Math.min(0.6, over);
      AT.along = -w * sheet * turn * S1 * RH[j];
      /* it never lies over itself */ {
        const at = s + AT.along;
        if (at < gone + 0.2 * (s - S0)) AT.along = gone + 0.2 * (s - S0) - s;
        gone = s + AT.along;
        S0 = s;
      }
      AT.loop = -w * (over - sheet) * 0.4 * turn * S1 * RH[j];
      /* one long low swell runs under all of it, a fine one along the near side */
      const n = ss(-0.3, 1, S1),
        r =
          (phone ? 1.5 : 5 * sc) *
          sn((TAU * (q + AT.along)) / ((phone ? 150 : 290) * sc) - C * 0.7 + mix1(NODE[i + 1], NODE[i + 5], v)) *
          (0.6 + 0.4 * n);
      AT.depth += HG[j] * k * (dip * (E * (S1 * (1 - 0.1 * S1)) + 0.1 + 0.12 * h) + r);
      /* the rays stand up from the hem and fan out a little over a belly */
      AT.lean += -AT.along * 0.42 + own * k * mix1(NODE[i + 2], NODE[i + 6], v);
      AT.tall = own * k * (phone ? 40 : 46) * sc * (0.5 * S1 + mix1(NODE[i + 3], NODE[i + 7], v));
      /* where the sheet turns towards us there is more light behind one another */
      const m = C1 > -0.2 ? ss(-0.9, 0.55, S1) * (1 - ss(0.72, 1, S1) * 0.65) * ss(-0.2, 0.35, C1) : 0;
      AT.bright += own * ((phone ? 0.22 : 0.27) * S1 + (phone ? 0.1 : 0.34) * m * turn + 0.16 * B * n);
    }
    /* it never hangs down into the text or in front of the moon */
    if (AT.depth > low * 0.38) {
      const o = low * 0.62;
      AT.depth = low * 0.38 + o * (1 - Math.exp(-(AT.depth - low * 0.38) / o));
    }
    return AT;
  }
  /* The line of the hem as many soft lights in even steps: however it turns, it has no corner. X, Y, A: place and strength at every row */
  const STEPS = 150,
    LV = new Float32Array(STEPS * 3),
    GX = new Float32Array(600),
    GY = new Float32Array(600),
    GA = new Float32Array(600);
  let wide = 19,
    lit = false;
  function thread(last) {
    const z = Math.min(e, last);
    lit = z > b + 4;
    if (!lit) return;
    wide = (phone ? 13 : 17) * sc;
    let len = 0;
    for (let j = b + 1; j <= z; j++) len += hyp(GX[j] - GX[j - 1], GY[j] - GY[j - 1]);
    const st = len / STEPS;
    let j = b,
      at = 0,
      l = hyp(GX[b + 1] - GX[b], GY[b + 1] - GY[b]);
    for (let i = 0; i < STEPS; i++) {
      const s = (i + 0.5) * st;
      while (j < z - 1 && at + l < s) {
        at += l;
        j++;
        l = hyp(GX[j + 1] - GX[j], GY[j + 1] - GY[j]);
      }
      const q = l ? (s - at) / l : 0;
      LV[3 * i] = mix1(GX[j], GX[j + 1], q);
      LV[3 * i + 1] = mix1(GY[j], GY[j + 1], q);
      LV[3 * i + 2] = (mix1(GA[j], GA[j + 1], q) * st) / wide;
    }
  }
  /* draws that line; its own small program */
  let pg = null,
    vb,
    al,
    ur,
    uc,
    had = null;
  function line(gl, vw, hb, z, color, still) {
    if (!lit) return;
    if (had !== gl) {
      had = gl;
      pg = gl.createProgram();
      const s = (t, q) => {
        const x = gl.createShader(t);
        gl.shaderSource(x, q);
        gl.compileShader(x);
        gl.attachShader(pg, x);
      };
      s(
        gl.VERTEX_SHADER,
        'attribute vec3 w;uniform vec4 R;varying float a;void main(){a=w.z;gl_Position=vec4(w.xy/R.xy*vec2(2,-2)+vec2(-1,1),0,1);gl_PointSize=R.z*w.z/max(w.z,1e-5);}',
      );
      s(
        gl.FRAGMENT_SHADER,
        'precision highp float;varying float a;uniform vec4 c;void main(){vec2 p=gl_PointCoord*2.-1.;float x=1.-dot(p,p);if(x<=0.)discard;float g=x*x*(.22+.78*x*x*x)*a+(fract(sin(dot(gl_FragCoord.xy+a*91.,vec2(12.98,78.23)))*43758.5)-.5)*.004;gl_FragColor=vec4(c.rgb*g,g*mix(.35,1.,c.a));}',
      );
      gl.linkProgram(pg);
      al = gl.getAttribLocation(pg, 'w');
      ur = gl.getUniformLocation(pg, 'R');
      uc = gl.getUniformLocation(pg, 'c');
      vb = gl.createBuffer();
      gl.bindBuffer(gl.ARRAY_BUFFER, vb);
      gl.bufferData(gl.ARRAY_BUFFER, LV.byteLength, gl.DYNAMIC_DRAW);
    }
    gl.useProgram(pg);
    gl.bindBuffer(gl.ARRAY_BUFFER, vb);
    gl.bufferData(gl.ARRAY_BUFFER, LV, gl.STREAM_DRAW);
    gl.enableVertexAttribArray(al);
    gl.vertexAttribPointer(al, 3, gl.FLOAT, false, 12, 0);
    gl.uniform4f(ur, vw, hb, wide * 2 * z, 0);
    gl.uniform4f(uc, color[0], color[1], color[2], still ? 1 : 0);
    gl.drawArrays(gl.POINTS, 0, STEPS);
    gl.disableVertexAttribArray(al);
  }
  return {
    lay,
    time,
    row,
    thread,
    line,
    AT,
    GX,
    GY,
    GA,
    swell: () => Math.min(1.2, much * ss(-1.6, 1.2, came) * (1 - ss(2.2, 7, came))),
    heavy: () => [came, much, num],
    own: (j) => OW[j],
    from: () => b,
    to: () => e,
    span: () => [a0, a1, l1],
  };
})();
