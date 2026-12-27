// SPDX-License-Identifier: AGPL-3.0-or-later
// The last tail of the page as a still picture, for visitors without script: once for each of the three sizes that
// styles/noscript.css has for them. scripts/home/last.js draws the same one, moving.
import { LAST } from '../scripts/home/last.js';

/* fox: height of the fox. lane: distance and width of the lanes, as in styles/site.css. side: how far the lanes come over to the tip, fork: how high they begin. */
const SIZES = [
  { size: 's', width: 209, height: 375, fox: 270, lane: [11, 6], side: 32, fork: 349 },
  { size: 'm', width: 286, height: 473, fox: 340, lane: [14, 7], side: 58, fork: 447 },
  { size: 'l', width: 351, height: 569, fox: 400, lane: [17, 8], side: 76, fork: 543 },
];

export const TAILS = SIZES.map(({ size, width, height, fox, lane: [p, w], side, fork }) => {
  const k = fox / 860;
  const x = -(1.5 * p + w / 2 + 0.2221 * fox + side) - 670 * k;
  const y = -960 * k;
  const tail = LAST.make({ x: [3, 2, 1, 0].map((i) => -w / 2 - i * p), y: -fork, w, fox: { k, x, y } });
  const paths = tail.draw(1);
  let next = 0;
  const cast = `<clipPath id="nc-${size}"><use href="#torso" transform="translate(${(x + 24 * k).toFixed(1)} ${(y + 6 * k).toFixed(1)}) scale(${k.toFixed(4)})"/></clipPath>`;
  const html = LAST.html(`n${size}`, `nc-${size}`)
    .replace(/<path /g, () => `<path d="${paths[next++]}" `)
    .replace(/y1="0" y2="1"/g, `y1="${tail.fade[0].toFixed(1)}" y2="${tail.fade[1].toFixed(1)}"`);
  return { size, width, height, html: cast + html };
});
