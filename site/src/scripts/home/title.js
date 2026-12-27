// SPDX-License-Identifier: AGPL-3.0-or-later
/* Both words of the title end on the same edge in every font: measures the drawn width of each word (without the white space beside the outer letters) and sets
   --q, how much larger the first word is, and --s1 and --s2, how far each word moves so that its first stem stands on the edge. A font that
   is much wider than the one the page is drawn for gets smaller letters, --fit, here and in the words below, so that everything keeps its place. Without script the values of
   styles/home/stage.css hold. */
(() => {
  const h = document.querySelector('.hero h1'),
    [a, b] = h.querySelectorAll('span'),
    c = document.createElement('canvas').getContext('2d', { willReadFrequently: true }),
    R = document.createRange(),
    /* white space left and right of a letter, from its drawn pixels: the boxes of measureText are missing in some versions of WebKit */
    side = (t, f, font) => {
      const m = 40,
        w = Math.ceil(((c.font = font), c.measureText(t).width)),
        W = (c.canvas.width = (w + 2 * m) * 2),
        H = (c.canvas.height = Math.ceil(f * 1.3) * 2);
      c.scale(2, 2);
      c.font = font;
      const adv = c.measureText(t).width;
      c.fillText(t, m, f);
      const d = c.getImageData(0, 0, W, H).data;
      let lo = W,
        hi = -1;
      for (let y = Math.round(f * 0.44) * 2; y < f * 2; y++)
        for (let x = 0; x < W; x++)
          if (d[4 * (y * W + x) + 3] > 127) {
            if (x < lo) lo = x;
            if (x > hi) hi = x;
          }
      return hi < 0 ? [0, 0] : [lo / 2 - m, adv + m - (hi + 1) / 2];
    },
    fit = () => {
      const cs = getComputedStyle(h),
        ink = (e) => {
          const t = e.textContent,
            f = parseFloat(getComputedStyle(e).fontSize),
            font = `${cs.fontWeight} ${f}px ${cs.fontFamily}`,
            l = side(t[0], f, font)[0] / f,
            r = side(t.at(-1), f, font)[1] / f;
          R.selectNodeContents(e);
          const all = R.getBoundingClientRect().width / f,
            w = all - (parseFloat(cs.letterSpacing) / parseFloat(cs.fontSize) || 0);
          return [w - l - r, l, all];
        };
      /* at the size it really has, and twice: a system font changes its spacing with the size, and the size of the first word follows from the measurement */
      for (let n = 0; n < 2; n++) {
        const [w1, l1] = ink(a),
          [w2, l2, all] = ink(b),
          q = w2 / w1;
        if (q > 1 && q < 1.6) {
          h.style.setProperty('--q', q.toFixed(4));
          h.style.setProperty('--s1', (-l1).toFixed(4) + 'em');
          h.style.setProperty('--s2', (-l2).toFixed(4) + 'em');
        }
        /* 5.06: the width of the second word in the font of the design, with a little room */
        h.parentNode.style.setProperty('--fit', Math.min(1, 5.06 / all).toFixed(4));
      }
    };
  fit();
  document.fonts?.ready.then(fit);
  /* a system font changes its spacing with the size */
  addEventListener('resize', fit);
})();
