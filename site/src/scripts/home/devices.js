// SPDX-License-Identifier: AGPL-3.0-or-later
// One story of 19 seconds across three screens, each with its own part: the laptop has the conversation, the tablet the mail,
// the phone the list and what comes in. Every part is one looping animation of transform or opacity on the same
// clock, so the compositor does the work and nothing runs per frame here. Without this file the screens show its end.
import { $, calm, POP as APP_POP, SOFT as APP_SOFT } from './dom.js';

const T = 19,
  points = ({ duration, easing }) => ({ t: duration / 1000, e: easing });
// When things happen, in seconds
const AT = {
  invite: 1,
  type: 3,
  send: 5.7,
  heart: 7.1,
  mail: 8.5,
  open: 9.7,
  fold: 11,
  voice: 12.9,
  look: 13.45,
  play: 14.15,
  back: 18.3,
  again: 18.5,
};
const SOFT = points(APP_SOFT),
  POP = points(APP_POP),
  OUT = 'cubic-bezier(.33,1,.68,1)',
  NEXT = 'steps(1,end)';

function start(root) {
  const $ = (q, e = root) => e.querySelector(q),
    all = (q, e = root) => [...e.querySelectorAll(q)];
  let anims = [],
    away = false,
    scrolls = 0,
    held = false,
    seen = true,
    at = (+root.dataset.offset || 0) % T,
    zero = 0,
    moving = 0;

  /* From a list of [second, what changes, spring or curve, duration] to one animation that lasts the whole story. */
  function follow(el, from, ...steps) {
    if (!el) return;
    for (const key of Object.keys(from)) {
      // one animation for each property, so they may overlap
      let now = from[key],
        end = 0;
      const kf = [{ offset: 0, [key]: now }];
      for (const [t, to, ease = SOFT, d = ease.t ?? 0.3] of steps) {
        if (!(key in to)) continue;
        const a = Math.max(end, t / T);
        end = Math.min(1, Math.max(a, (t + d) / T));
        kf.push({ offset: a, [key]: now, easing: ease.e ?? ease }, { offset: end, [key]: (now = to[key]) });
      }
      kf.push({ offset: 1, [key]: now });
      const run = el.animate(kf, { duration: T * 1000, iterations: Infinity, fill: 'both' });
      run.pause();
      anims.push(run);
    }
  }
  const track = follow;
  const y = (v) => ({ transform: `translateY(${v})` }),
    o = (v) => ({ opacity: v }),
    size = (e) => parseFloat(getComputedStyle(e).height);
  const place = (e, top) => {
    let x = 0,
      t = 0;
    for (; e && e !== top; e = e.offsetParent) {
      x += e.offsetLeft;
      t += e.offsetTop;
    }
    return [x, t];
  };

  function conversation(dev, late, again) {
    // While the conversation is not seen, everything in it goes back to its beginning
    const track = (el, from, ...steps) => follow(el, from, ...steps, [again, from, NEXT, 0.01]);
    const app = $('.mdv-app', dev),
      col = $('.mdv-col', dev),
      whole = size(col),
      fresh = $('.mdv-new', dev),
      blk = all('.mdv-blk', fresh),
      u = app.clientWidth / parseFloat(getComputedStyle(app).getPropertyValue('--lw'));
    const h = blk.map((b) => (size(b) / whole) * 100),
      px = (v) => `${(v * u).toFixed(2)}px`,
      d = late;
    col.parentNode.style.zIndex = 0;
    track(
      col,
      y(`${h[0] + h[1] + h[2]}%`),
      [AT.invite + d, y(`${h[1] + h[2]}%`)],
      [AT.send + d, y(`${h[2]}%`)],
      [AT.voice + d, y('0%')],
    );
    // Lena writes
    const [one, two, three] = blk;
    track($('.mdv-ph', one), { opacity: 0, transform: 'scale(.92)' }, [
      AT.invite + d + 0.06,
      { opacity: 1, transform: 'scale(1)' },
    ]);
    track($('.mdv-b', one), { opacity: 0, ...y(px(14)) }, [AT.invite + d + 0.28, { opacity: 1, ...y('0px') }]);
    all('.mdv-node,.mdv-tie', fresh).forEach((e) => {
      const b = blk.indexOf(e.closest('.mdv-blk')),
        t = [AT.invite + 0.2, AT.send + 0.3, AT.voice + 0.2][b] + d;
      e.classList.contains('mdv-tie')
        ? track(e, o(0), [t, o(0.4), 'ease-out', 0.3])
        : track(e, { transform: 'scale(0)' }, [t, { transform: 'scale(1)' }, POP]);
    });
    // The answer: on the laptop it leaves the field, everywhere it runs up the lane
    const b = $('.mdv-b', two),
      s = $('.mdv-in', dev),
      A = place(b, app),
      B = place(s, app),
      typed = $('.mdv-typed', dev),
      far = typed ? B[0] - A[0] - 15 * u : 30 * u;
    const drop = $('.mdv-drop', dev),
      C = place(drop, app)[1];
    track(
      b,
      { opacity: 0, transform: `translate(${far.toFixed(1)}px,${(96 * u).toFixed(1)}px)` },
      [AT.send + d - 0.02, o(1), NEXT, 0.02],
      [AT.send + d, { transform: 'translate(0px,0px)' }, POP],
    );
    const up = place(two, app)[1] + 34 * u - C - size(three) - 6 * u;
    track(
      drop,
      { opacity: 0, transform: 'translateY(0px) scale(.7,1)' },
      [AT.send + d - 0.02, o(1), NEXT, 0.02],
      [AT.send + d, { transform: `translateY(${up.toFixed(1)}px) scale(1,1)` }, OUT, 0.42],
      [AT.send + d + 0.42, o(0), 'linear', 0.1],
    );
    // A heart flies from her picture
    const hx = $('.mdv-rx', two),
      I = $('.mdv-ic', hx),
      H = place(hx, app),
      P = place($('.mdv-head .mdv-av', dev), app);
    track(hx, { opacity: 0, transform: 'scale(.4)' }, [AT.heart + d + 0.34, { opacity: 1, transform: 'scale(1)' }, POP]);
    track(
      I,
      {
        transform: `translate(${((P[0] - H[0]) * 0.55).toFixed(1)}px,${((P[1] - H[1] + size(three)) * 0.55).toFixed(1)}px) scale(.6)`,
        opacity: 0,
      },
      [AT.heart + d + 0.3, o(1), 'ease-out', 0.1],
      [AT.heart + d + 0.32, { transform: 'translate(0px,0px) scale(1)' }, SOFT, 0.75],
    );
    // Her voice, over another service
    const vo = $('.mdv-vo', three);
    track(vo, { opacity: 0, ...y(px(16)) }, [AT.voice + d + 0.08, { opacity: 1, ...y('0px') }]);
    return { app, u, three };
  }

  function typing(dev) {
    const typed = $('.mdv-typed', dev),
      text = all('span', typed).find((e) => e.offsetWidth)?.firstChild;
    if (!text) return;
    // Measured flat, because the laptop stands at an angle
    const flat = document.createElement('div'),
      cs = getComputedStyle(typed),
      copy = text.cloneNode();
    flat.style.cssText = `position:absolute;visibility:hidden;white-space:pre;left:0;top:0;font:${cs.fontWeight} ${cs.fontSize} ${cs.fontFamily};letter-spacing:${cs.letterSpacing}`;
    flat.append(copy);
    document.body.append(flat);
    const r = document.createRange(),
      x0 = flat.getBoundingClientRect().left,
      n = copy.length,
      xs = [];
    for (let i = 1; i <= n; i++) {
      r.setStart(copy, 0);
      r.setEnd(copy, i);
      xs.push(r.getBoundingClientRect().right - x0);
    }
    flat.remove();
    const pace = (i) =>
      copy.data[i - 1] === ' ' ? 1.5 : /[!.,?]/.test(copy.data[i - 1] ?? '') ? 2.6 : [1, 0.8, 1.15, 0.9, 1.05][i % 5];
    const sum = xs.reduce((q, _, i) => q + pace(i), 0),
      span = AT.send - AT.type - 0.55;
    let t = AT.type;
    const X = (v) => ({ transform: `translateX(${v.toFixed(2)}px)` });
    const steps = xs.map((x, i) => {
      t += (pace(i) / sum) * span;
      return [t, X(x + 1), NEXT, 0.001];
    });
    const cover = $('.mdv-cover', dev);
    typed.style.visibility = cover.style.visibility = 'visible';
    track(cover, X(0), ...steps, [AT.send, X(0), NEXT, 0.001]);
    track(cover, o(0), [AT.type - 0.5, o(1), NEXT, 0.01], [AT.send + 0.5, o(0), NEXT, 0.01]);
    track(typed, o(0), [AT.type - 0.4, o(1), NEXT, 0.01], [AT.send, o(0), NEXT, 0.01]);
    track($('.mdv-cover u', dev), o(1), [AT.type - 0.1, o(1), NEXT, 0.01]);
    track($('.mdv-hint', dev), o(1), [AT.type - 0.5, o(0), NEXT, 0.01], [AT.send + 0.35, o(1), 'ease-out', 0.25]);
    track(
      $('.mdv-send', dev),
      { transform: 'scale(1)' },
      [AT.send - 0.1, { transform: 'scale(.86)' }, 'ease-out', 0.1],
      [AT.send + 0.02, { transform: 'scale(1)' }, POP],
    );
  }

  function list(dev, d) {
    const L = $('.mdv-r-lena', dev),
      S = $('.mdv-r-shop', dev),
      thumb = $('.mdv-thumb', dev),
      row = '100%',
      up = '-100%';
    const p = (e, k) => $(k, e),
      fade = (e, on, ...s) => track(e, o(on), ...s.map(([t, v]) => [t, o(v), 'ease-out', 0.16]));
    const badge = (e, a, b) =>
      track(
        e,
        { opacity: 0, transform: 'scale(.3)' },
        [a, { opacity: 1, transform: 'scale(1)' }, POP],
        [b, { opacity: 0, transform: 'scale(.3)' }, 'ease-out', 0.2],
      );
    fade(p(S, '.mdv-p0'), 1, [AT.mail + d, 0], [AT.again, 1]);
    fade(p(S, '.mdv-p1'), 0, [AT.mail + d, 1], [AT.fold + 0.5 + d, 0]);
    fade(p(S, '.mdv-p2'), 0, [AT.fold + 0.5 + d, 1], [AT.again, 0]);
    badge($('em', S), AT.mail + d + 0.15, AT.open + d + 0.1);
    if (!L) {
      track(thumb, y(row), [AT.open, y('0%')], [AT.back, y(row)]);
      return;
    } // the tablet: only mail, so nothing changes places
    track(L, y('0%'), [AT.mail + d, y(row)], [AT.voice + d, y('0%')]);
    track(S, y('0%'), [AT.mail + d, y(up)], [AT.voice + d, y('0%')]);
    if (thumb) track(thumb, y('0%'), [AT.mail + d, y(row)], [AT.voice + d, y('0%')]);
    fade(p(L, '.mdv-p0'), 1, [AT.invite + d, 0], [AT.again, 1]);
    fade(p(L, '.mdv-p1'), 0, [AT.invite + d, 1], [AT.send + d + 0.1, 0]);
    fade(p(L, '.mdv-p2'), 0, [AT.send + d + 0.1, 1], [AT.voice + d, 0]);
    fade(p(L, '.mdv-p3'), 0, [AT.voice + d, 1], [AT.again, 0]);
  }
  const press = (e, x, yy, ...times) => {
    if (!e) return;
    track(
      e,
      { opacity: 0, transform: `translate(${x},${yy[0]}) scale(1.35)` },
      ...times.flatMap((t, i) => [
        [t - 0.32, { opacity: 0, transform: `translate(${x},${yy[i]}) scale(1.35)` }, NEXT, 0.001],
        [t - 0.3, { opacity: 0.2, transform: `translate(${x},${yy[i]}) scale(.85)` }, OUT, 0.28],
        [t, { opacity: 0, transform: `translate(${x},${yy[i]}) scale(1.25)` }, 'ease-out', 0.35],
      ]),
    );
  };

  /* The phone: a row is touched and its conversation comes in from the right */
  function visit(dev, u, open) {
    const back = AT.back + 0.02,
      main = $('.mdv-main', dev),
      L = $('.mdv-r-lena', dev),
      X = (v) => ({ transform: `translateX(${v}%)` });
    track(main, X(101), [open, X(0), SOFT, 0.55], [back, X(101), SOFT, 0.55]);
    track($('.mdv-side', dev), X(0), [open, X(-24), SOFT, 0.55], [back, X(0), SOFT, 0.55]);
    press($('.mdv-side .mdv-tap', dev), `${120 * u}px`, [31 * u + 'px'], open - 0.05);
    const e = $('em', L);
    track(
      e,
      { opacity: 0, transform: 'scale(.3)' },
      ...[
        [AT.invite, open < 5 ? open : AT.type],
        [AT.voice, AT.look],
      ]
        .filter(([t]) => t < open)
        .flatMap(([a, b]) => [
          [a + 0.15, { opacity: 1, transform: 'scale(1)' }, POP],
          [Math.max(b, a + 0.95), { opacity: 0, transform: 'scale(.3)' }, 'ease-out', 0.2],
        ]),
    );
  }

  function order(dev, u) {
    const trip = $('.mdv-c-travel', dev),
      shop = $('.mdv-c-shop', dev),
      px = (v) => `${(v * u).toFixed(2)}px`;
    const part = (c, on, ...s) => track(c, { opacity: on, transform: 'translateY(0px)' }, ...s);
    const leave = (t) => [
        [t, { opacity: 0 }, 'ease-in', 0.12],
        [t + 0.13, { transform: `translateY(${px(16)})` }, NEXT, 0.001],
      ],
      come = (t) => [
        [t + 0.14, { opacity: 1 }, 'ease-out', 0.2],
        [t + 0.14, { transform: 'translateY(0px)' }, SOFT],
      ];
    for (const q of ['.mdv-scroll', '.mdv-head']) {
      part($(q, trip), 1, ...leave(AT.open), ...come(AT.back));
      track($(q, shop), { opacity: 0, ...y(px(16)) }, ...come(AT.open), ...leave(AT.back));
    }
    track($('.mdv-ro', shop), o(0), [AT.open + 0.14, o(1), 'ease-out', 0.2], [AT.back, o(0), 'ease-in', 0.12]);
    trip.style.opacity = 1;
    trip.style.background = 'none';
    $('.mdv-fade', trip).style.display = 'none';
    const [a, b] = all('.mdv-mails .mdv-mail', dev),
      card = $('.mdv-c-shop .mdv-order', dev),
      g = AT.fold;
    a.style.transformOrigin = b.style.transformOrigin = '16% 50%';
    // Two mails become one thing
    track(
      a,
      { opacity: 1, transform: 'translateY(0px) scale(1)' },
      [g, { transform: `translateY(${px(50)}) scale(.5)` }, SOFT, 0.6],
      [g + 0.06, { opacity: 0 }, 'ease-out', 0.16],
      [AT.back + 0.16, { opacity: 1, transform: 'translateY(0px) scale(1)' }, NEXT, 0.01],
    );
    track(
      b,
      { opacity: 1, transform: 'translateY(0px) scale(1)' },
      [g, { transform: `translateY(${px(-66)}) scale(.5)` }, SOFT, 0.6],
      [g + 0.06, { opacity: 0 }, 'ease-out', 0.16],
      [AT.back + 0.16, { opacity: 1, transform: 'translateY(0px) scale(1)' }, NEXT, 0.01],
    );
    track(
      card,
      { opacity: 0, transform: 'scale(.9)' },
      [g + 0.18, { opacity: 1 }, 'ease-out', 0.2],
      [g + 0.18, { transform: 'scale(1)' }, POP],
      [AT.back + 0.16, { opacity: 0, transform: 'scale(.9)' }, NEXT, 0.01],
    );
    const [n1, n2] = all('.mdv-nm', dev),
      nc = $('.mdv-nc', dev);
    track(n1, o(1), [g + 0.3, o(0), NEXT, 0.01], [AT.back + 0.16, o(1), NEXT, 0.01]);
    track(
      n2,
      { opacity: 1, transform: 'translateY(0px)' },
      [g, { transform: `translateY(${px(-122)})` }, SOFT, 0.6],
      [g + 0.6, o(0), NEXT, 0.01],
      [AT.back + 0.16, { opacity: 1, transform: 'translateY(0px)' }, NEXT, 0.01],
    );
    track(nc, o(0), [g + 0.3, o(1), NEXT, 0.01], [AT.back + 0.16, o(0), NEXT, 0.01]);
    track(
      $('.mdv-c-shop .mdv-art svg', dev),
      { transform: `translateX(${px(-26)})`, opacity: 0 },
      [g + 0.3, { transform: 'translateX(0px)', opacity: 1 }, SOFT, 0.9],
      [AT.back + 0.16, { transform: `translateX(${px(-26)})`, opacity: 0 }, NEXT, 0.01],
    );
    track(
      $('.mdv-c-shop .mdv-stops u', dev),
      { transform: 'scaleX(0)' },
      [g + 0.55, { transform: 'scaleX(.6667)' }, 'cubic-bezier(.3,0,.1,1)', 0.9],
      [AT.back + 0.16, { transform: 'scaleX(0)' }, NEXT, 0.01],
    );
    all('.mdv-stops i:not(.mdv-todo)', dev).forEach((e, i) =>
      track(
        e,
        { transform: 'scale(0)' },
        [g + 0.5 + i * 0.3, { transform: 'scale(1)' }, POP],
        [AT.back + 0.16, { transform: 'scale(0)' }, NEXT, 0.01],
      ),
    );
  }

  function playing(dev) {
    const vo = $('.mdv-new .mdv-vo', dev),
      X = (v) => ({ transform: `translateX(${v}%)` }),
      a = AT.play,
      e = a + 4;
    track($('.mdv-done', vo), X(-100), [a, X(0), 'linear', 4], [e + 0.25, X(-100), NEXT, 0.001]);
    track($('.mdv-done>div', vo), X(100), [a, X(0), 'linear', 4], [e + 0.25, X(100), NEXT, 0.001]);
    track($('.mdv-pl span', vo), o(1), [a, o(0), 'ease-out', 0.12], [e, o(1), 'ease-out', 0.16]);
    track($('.mdv-pl .mdv-ps', vo), o(0), [a, o(1), 'ease-out', 0.12], [e, o(0), 'ease-out', 0.16]);
    track(
      $('.mdv-pl', vo),
      { transform: 'scale(1)' },
      [a - 0.1, { transform: 'scale(.9)' }, 'ease-out', 0.1],
      [a + 0.02, { transform: 'scale(1)' }, POP],
    );
    track(
      $('.mdv-du span', vo),
      y('0%'),
      [a, y('-20%'), NEXT, 0.001],
      ...[1, 2, 3].map((q) => [a + q, y(`${-20 - q * 20}%`), NEXT, 0.001]),
      [e, y('0%'), NEXT, 0.001],
    );
  }

  const clock = () => (moving ? ((performance.now() - zero) / 1000) % T : at);
  function run() {
    const go = !held && seen && !away && !scrolls && !calm.matches && !document.hidden;
    if (go === !!moving) return;
    if (go) {
      zero = performance.now() - at * 1000;
      moving = 1;
      const t0 = document.timeline.currentTime - at * 1000;
      anims.forEach((a) => {
        a.play();
        a.startTime = t0;
      });
    } else {
      at = clock();
      moving = 0;
      anims.forEach((a) => {
        a.pause();
        a.currentTime = at * 1000;
      });
    }
  }
  function build() {
    at = clock();
    moving = 0;
    anims.forEach((a) => a.cancel());
    anims = [];
    all('.mdv-typed,.mdv-cover').forEach((e) => (e.style.visibility = ''));
    all('.mdv-c-travel').forEach((e) => (e.style.cssText = ''));
    if (calm.matches) return;
    const D = (k) => {
        const e = $(`.mdv-${k}`);
        return e && e.offsetWidth ? e : null;
      },
      lap = D('laptop'),
      tab = D('tablet'),
      ph = D('phone');
    if (lap) {
      conversation(lap, 0.04, AT.again);
      typing(lap);
      list(lap, 0.04);
      track($('.mdv-col', lap), o(1), [AT.back, o(0), 'ease-in', 0.15], [AT.again + 0.06, o(1), 'ease-out', 0.3]);
    }
    if (tab) {
      const a = $('.mdv-app', tab),
        u = a.clientWidth / parseFloat(getComputedStyle(a).getPropertyValue('--lw'));
      list(tab, 0.08);
      order(tab, u);
      press($('.mdv-rows .mdv-tap', tab), `${120 * u}px`, [31 * u + 'px', 93 * u + 'px'], AT.open, AT.back);
    }
    if (ph) {
      const { app, u } = conversation(ph, 0, 18.95);
      playing(ph);
      list(ph, 0);
      visit(ph, u, lap || tab ? AT.look : 2.15); // alone on a small page it shows the conversation most of the time
      const pl = $('.mdv-new .mdv-pl', ph),
        P = place(pl, app);
      press($('.mdv-app>.mdv-tap', ph), `${P[0] + 21 * u}px`, [`${P[1] + 21 * u}px`], AT.play);
    }
    anims.forEach((a) => (a.currentTime = at * 1000));
    run();
  }

  /* A little depth: near things move more. The springs rest as soon as nothing changes. */
  const cards = all('.mdv-dev').map((e) => ({
    e,
    k: { laptop: 0.35, tablet: 0.8, phone: 1.15 }[/mdv-(laptop|tablet|phone)/.exec(e.className)[1]],
  }));
  let mx = 0,
    my = 0,
    x = 0,
    yy = 0,
    frame = 0,
    last = 0;
  const amount = () => (root.dataset.parallax === undefined ? 1 : +root.dataset.parallax);
  function step(t) {
    if (held) {
      frame = 0;
      return;
    }
    const dt = Math.min(0.05, (t - last) / 1000);
    last = t;
    const q = 1 - Math.exp(-dt * 6);
    x += (mx - x) * q;
    yy += (my - yy) * q;
    const done = Math.abs(mx - x) + Math.abs(my - yy) < 0.002;
    if (done) {
      x = mx;
      yy = my;
    }
    const w = root.clientWidth / 100;
    for (const { e, k } of cards)
      e.style.transform = `perspective(${(w * 220).toFixed()}px) rotateY(calc(var(--turn,0deg) + ${(x * (0.8 + k)).toFixed(3)}deg)) rotateX(${(-yy * 0.7).toFixed(3)}deg)`;
    frame = done ? 0 : requestAnimationFrame(step);
  }
  const nudge = () => {
    if (held || calm.matches || !seen || !amount() || frame) return;
    last = performance.now();
    frame = requestAnimationFrame(step);
  };
  addEventListener(
    'pointermove',
    (e) => {
      if (e.pointerType !== 'mouse') return;
      const a = amount();
      mx = ((e.clientX / innerWidth) * 2 - 1) * a;
      my = ((e.clientY / innerHeight) * 2 - 1) * a * 0.7;
      nudge();
    },
    { passive: true },
  );
  /* while the page scrolls the story waits, so that all the time of a frame belongs to the page */
  addEventListener(
    'scroll',
    () => {
      clearTimeout(scrolls);
      const first = !scrolls;
      scrolls = setTimeout(() => {
        scrolls = 0;
        run();
      }, 160);
      if (first) run();
    },
    { passive: true },
  );

  const hold = () => {
    held = 'paused' in root.dataset;
    run();
  };
  /* the button of the first section sets it, see sky.js */
  new MutationObserver(hold).observe(root, { attributes: true, attributeFilter: ['data-paused'] });
  let width = 0,
    wait = 0;
  new ResizeObserver(() => {
    if (Math.abs(root.clientWidth - width) < 0.5) return;
    width = root.clientWidth;
    clearTimeout(wait);
    wait = setTimeout(build, anims.length ? 120 : 0);
  }).observe(root);
  new IntersectionObserver((e) => {
    seen = e[e.length - 1].isIntersecting;
    run();
  }).observe(root);
  document.addEventListener('visibilitychange', run);
  /* Out of view the screens are not kept drawn, so the rest of the page scrolls as if they were not there. Their animations are let go too, and taken up again where they stood */
  new IntersectionObserver(
    (e) => {
      const go = !e[e.length - 1].isIntersecting;
      if (go === away) return;
      away = go;
      $('.mdv-stage').style.contentVisibility = go ? 'hidden' : '';
      if (go) {
        at = clock();
        moving = 0;
        anims.forEach((a) => a.cancel());
      } else {
        anims.forEach((a) => {
          a.pause();
          a.currentTime = at * 1000;
        });
        run();
      }
    },
    { rootMargin: '160px' },
  ).observe(root);
  calm.addEventListener('change', () => {
    cards.forEach(({ e }) => (e.style.transform = ''));
    build();
  });
  held = 'paused' in root.dataset;
}

start($('#devices'));
