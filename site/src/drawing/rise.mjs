// SPDX-License-Identifier: AGPL-3.0-or-later
/* The rise of snow in front. Units: centimetres of the devices, from the upper left corner of the laptop. Two forms: wide, and with the text on the snow. */
const CREST = {
  w: 'M-300 45L-60 37C-46 34-34 31-24 28S-8 23.3 2 22.4 18 20.4 28 20.4 40 22 44 28.5 46.500 38 48.500 43 54 51 58.800 58 63 70 64 78',
  m: 'M-300 44L-60 36C-40 33-26 30-14 27S4 22.6 16 21.5 36 21.5 43 27 52 38 60 41 76 43.500 100 41L300 40',
  p: 'M-300 28L-60 24C-30 22-16 20.500-6 20.200S6 20.700 11 22 16 25 22 25.400 40 25 100 24L300 23',
};
/* over how many centimetres the snow turns into the light of the page below, and the pool of the four lights: from, to */
const TONE = { w: [25, 56, -14, 50], m: [25, 62, -12, 44], p: [20, 40, -7, 18] };
const one = (k) => {
  const [a, b, l, r] = TONE[k],
    d = `${CREST[k]}V120H-300z`;
  return `<svg class="rise1 r${k}" aria-hidden="true" viewBox="-60 0 160 120"><defs>
<linearGradient id="r${k}1" x1="0" x2="0" y1="${a}" y2="${b}" gradientUnits="userSpaceOnUse"><stop stop-color="var(--l-fold)"/><stop offset=".3" stop-color="var(--l-snow)"/><stop offset=".8" stop-color="var(--l-dawn)"/></linearGradient>
<linearGradient id="r${k}2" x1="${l}" x2="${r}" y1="0" y2="0" gradientUnits="userSpaceOnUse"><stop stop-color="var(--light-4)" stop-opacity="0"/><stop offset=".2" stop-color="var(--light-4)"/><stop offset=".3" stop-color="var(--light-3)"/><stop offset=".45" stop-color="var(--light-2)"/><stop offset=".7" stop-color="var(--light-1)"/><stop offset="1" stop-color="var(--light-1)" stop-opacity="0"/></linearGradient>
<linearGradient id="r${k}3" x1="0" x2="0" y1="${a}" y2="${b - 4}" gradientUnits="userSpaceOnUse"><stop stop-color="white"/><stop offset="1" stop-color="white" stop-opacity="0"/></linearGradient><mask id="r${k}4" maskUnits="userSpaceOnUse" x="-300" y="0" width="600" height="120"><path fill="url(#r${k}3)" d="M-300 0H300V120H-300z"/></mask></defs>
<path fill="url(#r${k}1)" d="${d}"/><g class="tint" data-at="lanes" style="--much:.62"><path mask="url(#r${k}4)" fill="url(#r${k}2)" d="${d}"/></g>${NEAR[k]}</svg>`;
};
/* what lies on it: soft folds, the way the fox has come, some grass */
const print = ([x, y], i) => `<ellipse cx="${x}" cy="${y}" rx=".62" ry=".25" transform="rotate(${i % 2 ? -8 : 6} ${x} ${y})"/>`,
  tuft = (x, y, k, n = 5) =>
    [...Array(n)]
      .map((_, i) => {
        const a = (i - (n - 1) / 2) / n;
        return `<path d="M${x + a * 0.5 * k} ${y}q${(a * 0.5 * k).toFixed(2)} ${(-1.1 * k).toFixed(2)} ${(a * 2.6 * k).toFixed(2)} ${(-(2 - Math.abs(a) * 1.6) * k).toFixed(2)}"/>`;
      })
      .join('');
const NEAR = {
  w: `<path fill="var(--l-shade)" opacity=".30" d="M-300 60L-60 50C-40 46-26 44-14 44.500S6 48.500 18 48.500 34 45.500 46 44C40 47.500 28 51 14 51.500S-24 49-60 55L-300 68z"/><g fill="var(--l-print)" opacity=".8">${[
    [50.9, 50.1],
    [48.6, 50.3],
    [45.9, 49.4],
    [43.4, 49.5],
    [40.8, 48.5],
    [38.3, 48.5],
    [35.8, 47.3],
    [33.4, 47.1],
    [31.2, 45.8],
  ]
    .map(print)
    .join(
      '',
    )}</g><g fill="none" stroke="var(--l-wood)" stroke-width=".13" stroke-linecap="round">${tuft(24.5, 50.6, 1.05, 6)}${tuft(-9.5, 43.5, 0.8)}</g>`,
  m: `<path fill="var(--l-shade)" opacity=".2" d="M-60 47C-40 43-26 42-14 43S6 48 18 48 36 46 50 46.500C40 49 28 51 14 51.500S-24 48-60 52z"/>`,
  p: `<path fill="var(--l-shade)" opacity=".28" d="M-20 27C-8 25.500-2 26 4 27.500S14 29 30 28C20 30.500 10 31 3 30.500S-10 28.500-20 30z"/>`,
};
export const rise = () => ['w', 'm', 'p'].map(one).join('');
