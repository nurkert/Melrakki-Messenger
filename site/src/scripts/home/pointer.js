// SPDX-License-Identifier: AGPL-3.0-or-later
import { $, calm, root } from './dom.js';
import { pup } from './fox.js';
import { G } from './lanes.js';
import { sky } from './sky.js';

/* The landscape gives way a little when the pointer moves: The eye rests on the fox, so the fox and its
   snow stand still and the far things drift most. On scrolling the layers part by their data-depth, the way the hills did before. */
{
  const P = [...document.querySelectorAll('.hero .vlay[data-depth]')].map((el) => [el, 44 * el.dataset.depth]);
  let at = 0,
    to = 0,
    raf = 0,
    seen = true;
  const go = () => {
      raf = 0;
      if (sky.held) return;
      at += (to - at) * 0.07;
      if (Math.abs(to - at) < 0.002) at = to;
      for (const [el, k] of P) el.style.translate = (at * k).toFixed(2) + 'px';
      if (at !== to && seen) raf = requestAnimationFrame(go);
    },
    want = (x) => {
      to = x;
      if (!raf && seen && at !== to) raf = requestAnimationFrame(go);
    };
  addEventListener(
    'pointermove',
    (e) => {
      if (e.pointerType === 'mouse' && !sky.held && !calm.matches && !root.classList.contains('past'))
        want((e.clientX / innerWidth) * 2 - 1);
    },
    { passive: true },
  );
  document.addEventListener('pointerleave', () => want(0));
  calm.addEventListener('change', () => {
    at = to = 0;
    for (const [el] of P) el.style.translate = '';
  });
  new IntersectionObserver((e) => {
    seen = e.at(-1).isIntersecting;
    $('.vland').classList.toggle('voff', !seen);
    if (seen) want(to);
  }).observe($('.hero'));
}

/* The fox looks at the pointer, or at the place that was touched. */
for (const name of ['pointermove', 'pointerdown'])
  addEventListener(
    name,
    (e) => {
      if (scrollY <= G.hero && (name === 'pointerdown' || e.pointerType === 'mouse')) pup.point(e.clientX, e.clientY + scrollY);
    },
    { passive: true },
  );
document.addEventListener('pointerleave', () => pup.leave());
