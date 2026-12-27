// SPDX-License-Identifier: AGPL-3.0-or-later
/* The surface of the lanes. Along the page, a little aslant, the neighbours' colours and a lighter core come and go like in mother-of-pearl, in
   every lane at other places. Painted once with the lane. y1: where the lanes begin; there it comes in softly. */
export const SILK = {
  defs(x, y1, height) {
    const S = height - y1,
      k = S / 1.09,
      N = 44;
    return [0, 1, 2, 3]
      .map((i) =>
        [0, 1]
          .map((core) => {
            const o = x(i) * 0.3,
              stop = (j) => {
                const d = j < 3 ? o + [30, 130, 240][j] : o + 240 + ((S - 240) * (j - 2)) / (N - 3),
                  q = d / 170,
                  a = core
                    ? 0.17 + 0.12 * Math.sin(q * 1.3 + i * 2.4) + 0.05 * Math.sin(q * 3.1 + i)
                    : 0.22 + 0.26 * Math.sin(q * 0.83 + i * 1.9) + 0.12 * Math.sin(q * 2.2 - i);
                return `<stop offset="${(d / S).toFixed(4)}" stop-color="${core ? `light-dark(color-mix(in srgb,var(--lane-${i + 1}) 68%,var(--on)),color-mix(in srgb,var(--lane-${i + 1}) 40%,var(--on)))` : `var(--${i && j % 14 > 6 ? `lane-${i}` : `nb-${i + 1}`})`}" stop-opacity="${j ? Math.max(0, a).toFixed(2) : 0}"/>`;
              };
            return `<linearGradient id="${core ? 'core' : 'silk'}${i + 1}" gradientUnits="userSpaceOnUse" x1="0" y1="${y1}" x2="${k * 0.3}" y2="${y1 + k}">${[...Array(N)].map((_, j) => stop(j)).join('')}</linearGradient>`;
          })
          .join(''),
      )
      .join('');
  },
  /* one lane: its colour, the breath of the neighbour, the core with a soft edge */
  lane: (L, i, w) =>
    `<g class="l" stroke-dasharray="${L.len} ${L.len + 99}">${[
      [i < 4 ? `url(#to${i})` : `var(--lane-${L.c})`, 1],
      [`url(#silk${L.c})`, 1],
      [`url(#core${L.c})`, 0.66],
      [`url(#core${L.c})`, 0.3],
    ]
      .map(([s, k]) => `<path style="stroke:${s};stroke-width:${+(k * w).toFixed(2)}px" d="${L.d}"/>`)
      .join('')}</g>`,
};
