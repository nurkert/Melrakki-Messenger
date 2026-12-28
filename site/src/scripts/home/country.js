// SPDX-License-Identifier: AGPL-3.0-or-later
import { all, clamp } from './dom.js';
import { G, move, wake } from './lanes.js';

/* The country gives way with distance: far layers follow the scrolling a little. A place moves only while it is in view;
   it lies exactly as drawn when it stands in the middle of the window, the last one at the end of the page. */
export const country = (() => {
  const P = all('.cl').map((el) => ({
    el,
    on: false,
    end: el.matches('.z11'),
    l: [...el.querySelectorAll('[data-k]')].map((e) => ({ el: e, k: +e.dataset.k })),
  }));
  let h = 0;
  const io = new IntersectionObserver(
    (l) => {
      for (const e of l) {
        const p = P.find((p) => p.el === e.target);
        p.on = e.isIntersecting;
        p.el.classList.toggle('zon', p.on);
      }
      wake();
    },
    { rootMargin: '25% 0px' },
  );
  P.forEach((p) => io.observe(p.el));
  return (y, still) => {
    if (h !== G.height + G.vw / 1e4) {
      h = G.height + G.vw / 1e4;
      for (const p of P)
        for (const l of p.l) {
          const r = l.el.getBoundingClientRect();
          l.m = r.top + r.height / 2 + scrollY - (l.el._y || 0);
        }
    }
    for (const p of P)
      if (p.on || still)
        for (const l of p.l)
          move(l.el, still ? 0 : p.end ? clamp((y - G.max) * l.k, -300 * l.k, 0) : clamp((y + G.vh / 2 - l.m) * l.k, -44, 44));
  };
})();
