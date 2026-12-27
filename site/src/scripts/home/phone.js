// SPDX-License-Identifier: AGPL-3.0-or-later
// The app on a phone, further down the page. It changes only transform and opacity.
import { calm, clamp } from './dom.js';

const dev = document.querySelector('.dev'),
  $ = (q) => dev.querySelector(q),
  all = (q) => [...dev.querySelectorAll(q)];

/* 1. The turn. A slab seen from the front without perspective: the front gets narrower by the cosine, and the same
 outline, moved by the sine of the depth, shows as its edge. Coming in, the phone hangs on the point where the lane
 enters; going out, it turns around the point where the lane leaves. So the lane always meets it. */
const turn = $('.turn'),
  side = $('.side5'),
  front = $('.front'),
  keys = all('.key'),
  PORT = 39,
  WIDE = 384,
  DEEP = 54;
let at = {},
  last = '',
  asked = 0,
  ready = false;
const pose = () => {
  asked = 0;
  /* It stands straight in the space below the page's header. Taller than that space, it stays straight until its lower end and the note have been seen. */
  const top = at.top - scrollY,
    h = at.h,
    vh = innerHeight,
    mid = Math.max(at.nav, (vh + at.nav - h) / 2),
    edge = Math.min(0, vh - h - 84);
  const come = calm.matches ? 0 : clamp((top - mid) / (vh - mid), 0, 1),
    go = calm.matches ? 0 : clamp((edge - top) / (h + edge), 0, 1);
  const yaw = ((56 * come ** 1.4 - 24 * go ** 1.6) * Math.PI) / 180,
    roll = 11 * come ** 1.8 - 5 * go ** 1.6,
    c = Math.cos(yaw),
    s = Math.sin(yaw),
    key = yaw.toFixed(4) + roll.toFixed(3);
  /* the story waits until the phone is nearly upright, so nobody misses its beginning */
  if (!ready && come < 0.1 && go < 0.3) {
    ready = true;
    run();
  }
  if (key === last) return;
  last = key;
  const moving = (come > 0 && come < 1) || (go > 0 && go < 1);
  turn.style.willChange = front.style.willChange = side.style.willChange = moving ? 'transform' : '';
  turn.style.transformOrigin = `${PORT}px ${go ? 782 : 8}px`;
  turn.style.transform = roll ? `rotate(${roll.toFixed(3)}deg)` : '';
  front.style.transform = c < 1 ? `scaleX(${c.toFixed(4)})` : '';
  side.style.transform = c < 1 ? `translateX(${(DEEP * s).toFixed(2)}px) scaleX(${c.toFixed(4)})` : '';
  keys.forEach((k) => {
    const l = k.classList.contains('l'),
      d = l ? -1 : 1,
      face = 14 * Math.max(0, s * d),
      w = face + 4 * c,
      x = PORT + ((l ? 0 : WIDE) - PORT) * c + (DEEP * s) / 2;
    k.style.transform = `translateX(${(l ? x + face / 2 - w : x - face / 2).toFixed(2)}px) scaleX(${(w / 16).toFixed(4)})`;
  });
};
const ask = () => {
  asked ||= requestAnimationFrame(pose);
};
const measure = () => {
  let y = 0,
    e = dev;
  while (e) {
    y += e.offsetTop;
    e = e.offsetParent;
  }
  at = { top: y, h: dev.offsetHeight, nav: parseFloat(getComputedStyle(dev).scrollMarginTop) };
  last = '';
  ask();
};
addEventListener('scroll', ask, { passive: true });
addEventListener('resize', measure);
new ResizeObserver(measure).observe(document.body);

/* 2. The story. One clock of 18 seconds; every moving part has a list of steps [second, length, target, easing]. */
const T = 18,
  spring = (z, resp) => {
    const w = (2 * Math.PI) / resp,
      D = z < 1 ? resp * 2.1 : resp * 1.5,
      p = [];
    for (let i = 0; i <= 40; i++) {
      const t = (D * i) / 40,
        d = w * Math.sqrt(1 - z * z);
      p.push(
        (i === 40
          ? 1
          : z < 1
            ? 1 - Math.exp(-z * w * t) * (Math.cos(d * t) + ((z * w) / d) * Math.sin(d * t))
            : 1 - (1 + w * t) * Math.exp(-w * t)
        ).toFixed(4),
      );
    }
    return [D, `linear(${p})`];
  };
const SOFT = spring(1, 0.38),
  POP = spring(0.78, 0.36),
  FAST = [0.16, 'ease-out'],
  BASE = [0.3, 'ease-out'],
  CUT = [0, 'linear'];
const NEW = 0.6,
  OPEN = 1.75,
  PLAY = 2.3,
  MAIL = 3.9,
  STILL = 5.3,
  WAY = 5.7,
  TYPE = 6.1,
  SEND = 7.1,
  LAND = SEND + 0.7,
  REPLY = 8.25,
  PICK = 9.1,
  ONLY = 9.7,
  ALL = 11.2,
  BACK = 12,
  SHOP = 12.7,
  JOIN = 14.7,
  HOME = 17.4;
let loop = [],
  seen = false,
  held = false;
const move = (x, y, z = '') => ({ transform: `translate(${x}${typeof x === 'number' ? 'px' : ''},${y}px)${z}` }),
  fade = (o) => ({ opacity: o }),
  NONE = { transform: 'none' };
function track(el, first, ...steps) {
  let now = first;
  const f = [{ ...now, offset: 0 }];
  for (const [t, [d, easing], to] of steps) {
    f.push({ ...now, offset: t / T, easing }, { ...to, offset: (t + d) / T });
    now = to;
  }
  f.push({ ...now, offset: 1 });
  loop.push(el.animate(f, { duration: T * 1000, iterations: Infinity }));
}
/* visible from a to b */
const show = (el, a, b, i = FAST, o = FAST) => track(el, fade(0), [a, i, fade(1)], [b, o, fade(0)]);

function tell() {
  const time = loop[0]?.currentTime || 0;
  loop.forEach((a) => a.cancel());
  loop = [];
  dev.classList.toggle('run', !calm.matches);
  /* the lane of the mails ends in the middle of its tab's symbol */
  const tab = $('.tb .ma5'),
    x = tab.offsetLeft + 10 + 17;
  all('.bend path').forEach((p) => p.setAttribute('d', `M45 -4V7A11 11 0 0 0 56 18H${x - 11}A11 11 0 0 1 ${x} 29V36`));
  if (calm.matches) return;
  const [list, chat, shop] = all('.v'),
    flow = $('.flow'),
    [ask5, voice, mail, reply, bye] = [...flow.children],
    tail = innerRows([ask5, voice, mail, reply, bye]);

  /* screens */
  const OFF = move('101%', 0),
    LEFT = { transform: 'translateX(-28%)' };
  track(list, NONE, [OPEN, SOFT, LEFT], [BACK, SOFT, NONE], [SHOP, SOFT, LEFT], [HOME, SOFT, NONE]);
  /* what is covered is not drawn */
  track($('.in5'), fade(1), [OPEN + 0.6, CUT, fade(0)], [BACK, CUT, fade(1)], [SHOP + 0.6, CUT, fade(0)], [HOME, CUT, fade(1)]);
  track(chat, OFF, [OPEN, SOFT, NONE], [BACK, SOFT, OFF]);
  track(shop, OFF, [SHOP, SOFT, NONE], [HOME, SOFT, OFF]);

  /* List: the voice message brings Nora to the top. While the list is covered, the shop's new mail takes the shop there;
   while the shop covers it, both rows return to how they were at the beginning. */
  const nora = $('#p-nora'),
    store = $('#p-shop'),
    HID = 9,
    RESET = SHOP + 1,
    UP = move(0, -74),
    DOWN = move(0, 74),
    parts = (r) => [...r.querySelectorAll('time,p,em,.hit')];
  track(nora, NONE, [NEW, SOFT, UP], [HID, CUT, NONE]);
  track(store, NONE, [NEW, SOFT, DOWN], [HID, CUT, NONE]);
  {
    const [hit, t0, t1, a, b, c, n] = parts(nora);
    for (const e of [t0, a]) track(e, fade(1), [NEW, [0.08, 'linear'], fade(0)], [RESET, CUT, fade(1)]);
    show(t1, NEW + 0.06, RESET, FAST, CUT);
    show(b, NEW + 0.06, HID, FAST, CUT);
    show(c, HID, RESET, CUT, CUT);
    track(
      n,
      { opacity: 0, transform: 'scale(.4)' },
      [NEW + 0.1, POP, { opacity: 1, transform: 'none' }],
      [HID, CUT, { opacity: 0, transform: 'scale(.4)' }],
    );
    show(hit, OPEN - 0.14, HID);
  }
  {
    const [hit, t0, t1, a, b, n] = parts(store);
    for (const e of [t0, a]) track(e, fade(1), [HID, CUT, fade(0)], [RESET, CUT, fade(1)]);
    for (const e of [t1, b, n]) show(e, HID, RESET, CUT, CUT);
    show(hit, SHOP - 0.14, RESET);
  }

  /* conversation: new rows make room, the end stays above the tabs */
  const low = tail.map((b) => Math.max(0, Math.min(tail.start, tail.at(-1) - b))),
    lift = low.map((y) => move(0, y));
  track(
    flow,
    lift[1],
    [MAIL, SOFT, lift[2]],
    [SEND, SOFT, lift[3]],
    [REPLY, SOFT, lift[4]],
    [ONLY, SOFT, move(0, 46)],
    [ALL, SOFT, lift[4]],
    [BACK + 1, CUT, lift[1]],
  );
  const RISE = move(0, 10),
    both = (o, m) => ({ ...fade(o), ...m });
  track(
    mail,
    both(0, RISE),
    [MAIL, SOFT, both(1, NONE)],
    [ONLY, FAST, both(0, NONE)],
    [ALL + 0.26, BASE, both(1, NONE)],
    [BACK + 1, CUT, both(0, RISE)],
  );
  const from = move(0, tail.at(-1) - tail[3] + 118);
  const card = reply.querySelector('.ml'),
    line = reply.querySelector('u'),
    node = reply.querySelector('i');
  track(reply, fade(1), [ONLY, FAST, fade(0)], [ALL + 0.26, BASE, fade(1)]);
  track(
    card,
    both(0, from),
    [SEND + 0.3, CUT, both(0, from)],
    [SEND + 0.301, POP, both(1, NONE)],
    [BACK + 1, CUT, both(0, from)],
  );
  track(
    node,
    { transform: 'scale(0)' },
    [LAND - 0.02, CUT, NONE],
    [LAND - 0.019, [0.12, 'ease-out'], { transform: 'scale(1.5)' }],
    [LAND + 0.11, SOFT, NONE],
    [BACK + 1, CUT, { transform: 'scale(0)' }],
  );
  track(line, fade(0), [LAND, BASE, fade(0.4)], [BACK + 1, CUT, fade(0)]);
  const gap = move(0, mail.offsetTop - bye.offsetTop);
  track(
    bye,
    both(0, RISE),
    [REPLY, SOFT, both(1, NONE)],
    [ONLY + 0.12, SOFT, both(1, gap)],
    [ALL, SOFT, both(1, NONE)],
    [BACK + 1, CUT, both(0, RISE)],
  );

  /* lanes: widths swap with the tab, the second one grows from its mail */
  const w = (n) => ({ transform: `scaleX(${n / 4})` });
  track(
    $('.l1a'),
    w(3),
    [MAIL, SOFT, w(4)],
    [WAY, SOFT, w(2)],
    [PICK, SOFT, w(4)],
    [ONLY, SOFT, w(3)],
    [ALL, SOFT, w(4)],
    [BACK + 1, CUT, w(3)],
  );
  const l2 = (n, y) => ({ transform: `scale(${n / 4},${y})` }),
    GROW = [0.52, 'cubic-bezier(.33,1,.68,1)'];
  track(
    $('.l2a'),
    l2(2, 0),
    [MAIL + 0.1, GROW, l2(2, 1)],
    [WAY, SOFT, l2(4, 1)],
    [PICK, SOFT, l2(2, 1)],
    [BACK + 1, CUT, l2(2, 0)],
  );
  track(
    $('.bend'),
    { opacity: 0, clipPath: 'inset(0 100% 0 0)' },
    [MAIL + 0.2, CUT, { opacity: 1, clipPath: 'inset(0 100% 0 0)' }],
    [MAIL + 0.201, GROW, { opacity: 1, clipPath: 'inset(0 0% 0 0)' }],
    [ONLY, FAST, { opacity: 0, clipPath: 'inset(0 0% 0 0)' }],
    [ALL + 0.26, BASE, { opacity: 1, clipPath: 'inset(0 0% 0 0)' }],
    [BACK + 1, CUT, { opacity: 0, clipPath: 'inset(0 100% 0 0)' }],
  );
  show($('.bend .fat'), WAY, PICK);
  track($('.l1b'), fade(1), [MAIL, FAST, fade(0)], [BACK + 1, CUT, fade(1)]);
  /* The drop leaves the sign on the tab, takes the bend and runs up the lane to the place of the reply. A list of places
   instead of offset-path, so that it stays a plain transform. */
  const curve = $('.bend path'),
    bow = curve.getTotalLength(),
    foot = $('.area').offsetHeight,
    goal = foot - 14 - tail.at(-1) + low[3] + reply.offsetTop + 21,
    way = 10 + bow + foot - 4 - goal;
  const spot = (s) => {
    if (s < 10) return [x, foot + 46 - s];
    if (s < 10 + bow) {
      const p = curve.getPointAtLength(bow + 10 - s);
      return [p.x, foot + p.y];
    }
    return [45, foot - 4 - (s - 10 - bow)];
  };
  const F = [],
    N = 30;
  for (let i = 0; i <= N; i++) {
    const t = i / N,
      s = way * (0.5 - Math.cos(Math.PI * t) / 2),
      [px, py] = spot(s),
      [qx, qy] = spot(Math.min(way, s + 1.5)),
      [ox, oy] = spot(Math.max(0, s - 1.5));
    F.push({
      opacity: 1,
      transform: `translate(${(px - 45).toFixed(2)}px,${(py - 6).toFixed(2)}px) rotate(${((Math.atan2(qy - oy, qx - ox) * 180) / Math.PI).toFixed(1)}deg) scale(${(1 + 0.7 * Math.sin(Math.PI * t)).toFixed(3)},1)`,
      offset: (SEND + (LAND - SEND) * t) / T,
    });
  }
  const out = (f) => ({ ...f, opacity: 0 });
  loop.push(
    $('.drop').animate([{ ...out(F[0]), offset: 0 }, out(F[0]), ...F, out(F[N]), { ...out(F[N]), offset: 1 }], {
      duration: T * 1000,
      iterations: Infinity,
    }),
  );

  /* tabs and message field */
  const [wa, ma] = all('.tb .on5');
  track(wa, fade(1), [WAY, FAST, fade(0)], [PICK, FAST, fade(1)]);
  show(ma, WAY, PICK);
  /* The tabs come with the second lane. Choosing a tab presses it; choosing the selected one again shows only its lane. */
  const GONE = both(0, { transform: 'scale(.8)' }),
    UPON = both(1, NONE),
    DOWN5 = both(1, { transform: 'scale(.93)' }),
    tap = (t) => [
      [t - 0.1, [0.1, 'ease-out'], DOWN5],
      [t, BASE, UPON],
    ];
  track(tab.previousElementSibling, GONE, [MAIL + 0.1, POP, UPON], ...tap(PICK), ...tap(ONLY), [BACK + 1, CUT, GONE]);
  track(
    tab,
    GONE,
    [MAIL + 0.3, POP, UPON],
    ...tap(WAY),
    [ONLY, FAST, both(0.45, NONE)],
    [ALL, FAST, UPON],
    [BACK + 1, CUT, GONE],
  );
  const [one, two] = all('.two5>span');
  track(one, fade(1), [MAIL, FAST, fade(0)], [BACK + 1, CUT, fade(1)]);
  show(two, MAIL, BACK + 1, FAST, CUT);
  const [c1, c2] = all('.co>p');
  track(c1, fade(1), [WAY, FAST, fade(0)], [PICK, FAST, fade(1)]);
  track(
    c2,
    fade(0),
    [WAY, FAST, fade(1)],
    [TYPE, [0.05, 'linear'], fade(0)],
    [SEND + 0.12, FAST, fade(1)],
    [PICK, FAST, fade(0)],
  );
  show($('.ty'), TYPE, SEND, CUT, CUT);
  all('.ty span').forEach((s) => [...s.children].forEach((u, i) => show(u, TYPE + i * 0.16, SEND + 0.1, [0.1, 'linear'], CUT)));
  show(all('.go i')[1], WAY, PICK);
  track($('.go'), NONE, [SEND - 0.1, [0.08, 'ease-out'], { transform: 'scale(.9)' }], [SEND, POP, NONE]);

  /* only one lane */
  const UPB = both(0, move(0, -8));
  track($('.bar5'), UPB, [ONLY, SOFT, both(1, NONE)], [ALL, FAST, UPB]);
  track($('.bar5 em'), NONE, [ALL - 0.1, [0.08, 'ease-out'], { transform: 'scale(.94)' }], [ALL + 0.3, CUT, NONE]);
  track($('.pin5'), fade(1), [ONLY, FAST, fade(0)], [ALL, FAST, fade(1)]);

  /* voice message and island */
  const [play, pause] = all('.pl5 svg');
  track(play, fade(1), [PLAY, FAST, fade(0)], [STILL, FAST, fade(1)]);
  show(pause, PLAY, STILL);
  const RUN = [STILL - PLAY - 0.1, 'linear'];
  track(
    $('.wv5 span'),
    { transform: 'translateX(-100%)' },
    [PLAY + 0.1, RUN, NONE],
    [STILL + 0.1, CUT, NONE],
    [BACK + 1, CUT, { transform: 'translateX(-100%)' }],
  );
  track(
    $('.wv5 span svg'),
    { transform: 'translateX(100%)' },
    [PLAY + 0.1, RUN, NONE],
    [BACK + 1, CUT, { transform: 'translateX(100%)' }],
  );
  const [l, r, m] = all('.isl>i'),
    wide = 34;
  track(l, NONE, [PLAY, POP, move(-wide, 0)], [STILL, SOFT, NONE]);
  track(r, NONE, [PLAY, POP, move(wide, 0)], [STILL, SOFT, NONE]);
  track(m, NONE, [PLAY, POP, { transform: `scaleX(${1 + (2 * wide) / 78})` }], [STILL, SOFT, NONE]);
  show($('.isl .av'), PLAY + 0.16, STILL - 0.06);
  show($('.eq'), PLAY + 0.16, STILL - 0.06);
  /* short enough to fit the clock a whole number of times, so the seam is even here */
  all('.eq u').forEach((u, i) =>
    loop.push(
      u.animate(
        [0.35, 1, 0.5, 0.85, 0.35].map((v, j) => ({
          transform: `scaleY(${[0.35, 1, 0.5, 0.85, 0.6][(i * 2 + (j % 4)) % 5]})`,
          easing: 'ease-in-out',
        })),
        { duration: (T * 1000) / 20, iterations: Infinity },
      ),
    ),
  );

  /* Three mails become one card: their words go first, the empty sheets slide into one, then its words come. */
  const crd = $('.crd'),
    art = $('.pic'),
    tip = $('.tip5');
  const press = $('.bt');
  track(press, NONE, [JOIN - 0.12, [0.08, 'ease-out'], { transform: 'scale(.965)' }], [JOIN, SOFT, NONE]);
  track(tip, fade(1), [JOIN, FAST, fade(0)], [HOME + 0.58, CUT, fade(1)]);
  track($('.ln5'), fade(1), [JOIN, FAST, fade(0)], [HOME + 0.58, CUT, fade(1)]);
  all('.trio .r').forEach((row, i) => {
    const t = JOIN + i * 0.045,
      q = row.querySelector('.ml'),
      to = move(-12, art.offsetHeight / 2 - row.parentNode.offsetTop - row.offsetTop - row.offsetHeight / 2, ' scale(.8)');
    track(q, NONE, [t, SOFT, to], [HOME + 0.58, CUT, NONE]);
    track(row, fade(1), [t + 0.22, [0.16, 'linear'], fade(0)], [HOME + 0.58, CUT, fade(1)]);
    for (const e of q.children) track(e, fade(1), [JOIN, [0.12, 'linear'], fade(0)], [HOME + 0.58, CUT, fade(1)]);
    for (const e of row.querySelectorAll('i,u'))
      track(
        e,
        { opacity: getComputedStyle(e).opacity },
        [JOIN, FAST, fade(0)],
        [HOME + 0.58, CUT, { opacity: getComputedStyle(e).opacity }],
      );
  });
  const small = both(0, { transform: 'scale(.94)' });
  track(crd, small, [JOIN + 0.03, SOFT, both(1, NONE)], [HOME + 0.58, CUT, small]);
  all('.crd>*').forEach((e) => track(e, fade(0), [JOIN + 0.13, [0.24, 'ease-out'], fade(1)], [HOME + 0.58, CUT, fade(0)]));
  all('.crd li').forEach((e, i) =>
    track(
      e,
      both(0, { transform: 'scaleX(0)' }),
      [JOIN + 0.28 + i * 0.08, BASE, both(1, NONE)],
      [HOME + 0.58, CUT, both(0, { transform: 'scaleX(0)' })],
    ),
  );
  loop.forEach((a) => {
    a.currentTime = time;
    a.pause();
  });
  run();
}
/* lower ends of the rows in the finished conversation, and how far down the first two begin */
function innerRows(rows) {
  const b = rows.map((r) => r.offsetTop + r.offsetHeight);
  b.start = $('.area').offsetHeight - 14 - b.at(-1) < 130 ? 130 - ($('.area').offsetHeight - 14 - b.at(-1)) : 0;
  return b;
}

/* 3. It runs only while somebody can see it. */
let running = false;
function run() {
  const on = seen && ready && !held && !document.hidden;
  if (on === running && loop[0]?.playState === (on ? 'running' : 'paused')) return;
  running = on;
  if (!on) loop.forEach((a) => a.pause());
  else {
    const t = loop[0]?.currentTime || 0,
      now = document.timeline.currentTime;
    loop.forEach((a) => {
      a.play();
      a.startTime = now - t;
    });
  }
}
new IntersectionObserver(
  (e) => {
    seen = e.at(-1).intersectionRatio >= 0.3;
    run();
  },
  { threshold: [0, 0.3] },
).observe(dev);
document.addEventListener('visibilitychange', run);
calm.addEventListener('change', () => {
  last = '';
  ask();
  tell();
});
const hold = document.querySelector('#hold');
hold.onclick = () => {
  held = !held;
  hold.classList.toggle('off5', held);
  hold.setAttribute('aria-label', held ? hold.dataset.play : hold.dataset.pause);
  run();
};
measure();
tell();
