// SPDX-License-Identifier: AGPL-3.0-or-later
// Puts the drawings together while the site is built: the valley of the first section (land.mjs) and the places
// further down (country.mjs). Nothing of this reaches the browser but the finished SVG, so the last step writes
// it as short as it can: what comes twice is stored once.
import * as country from './country.mjs';
import { reset } from './kit.mjs';
import { valley } from './land.mjs';
import { pack } from './path.mjs';

const MARK = '<!--next-->';
const count = (text, part) => text.split(part).length - 1;

/** Numbers without needless zeros. */
const slim = (s) =>
  s
    .replace(/(\d)\.0+(?=\D)/g, '$1')
    .replace(/(^|[^\d.])0\.(\d)/g, '$1.$2')
    .replace(/(\.\d*?[1-9])0+(?=[^\d])/g, '$1');

/** The prints of the fox in the first valley: dots of four sizes, pressed flat, like those of the country. */
const prints = (html) =>
  html.replace(/<path class="vpa" d="([^"]+)"\/>/g, (all, d) => {
    const dots = [...d.matchAll(/M(-?[\d.]+) (-?[\d.]+)a([\d.]+) [\d.]+ 0 1 0 /g)].map((m) => m.slice(1).map(Number));
    if (dots.length < 8) return all;
    const sizes = [0, 1, 2, 3].map((g) => {
      const part = dots.slice(Math.round((g * dots.length) / 4), Math.round(((g + 1) * dots.length) / 4));
      const radius = part.reduce((sum, p) => sum + p[2], 0) / part.length;
      return `<path stroke-width="${+(radius * 2).toFixed(1)}" d="${part.map((p) => `M${p[0] + p[2]} ${p[1] / 0.42}z`).join('')}"/>`;
    });
    return `<g class="zl" stroke="var(--l-print)" transform="scale(1 .42)">${sizes.join('')}</g>`;
  });

/** A long shape that comes twice is written once. */
function sharePaths(html) {
  const shape = /<path ((?:class="[^"]*"|fill="[^"]*"))? ?d="([^"]{160,})"\/>/g;
  const times = new Map();
  const ids = new Map();
  for (const [, , d] of html.matchAll(shape)) times.set(d, (times.get(d) || 0) + 1);
  return html.replace(shape, (all, paint = '', d) => {
    if (times.get(d) < 2) return all;
    if (ids.has(d)) return `<use ${paint} href="#${ids.get(d)}"/>`;
    ids.set(d, `zd${ids.size}`);
    return `<g ${paint}><path id="${ids.get(d)}" d="${d}"/></g>`;
  });
}

/** Three or more streaks of light beside each other become one path for each colour. */
const joinStreaks = (html) =>
  html.replace(/(?:<path class="vk\d" d="[^"]+"\/>){3,}/g, (all) => {
    const by = {};
    for (const [, colour, d] of all.matchAll(/class="(vk\d)" d="([^"]+)"/g))
      by[colour] = (by[colour] || '') + (by[colour] ? d.replace(/^m/, 'M') : d);
    return Object.entries(by)
      .map(([colour, d]) => `<path class="${colour}" d="${d}"/>`)
      .join('');
  });

/** Gradients that are written alike in several pictures move into the common store. */
function shareGradients(html) {
  const gradient = /<(linear|radial)Gradient id="([^"]+)"([^>]*)>([^]*?)<\/\1Gradient>/g;
  html = html
    .replace(/ stop-opacity="1"(?=\/?>)/g, '')
    .replace(/<use {2}/g, '<use ')
    .replace(/(<g fill="url\(#[\w-]+\)") stroke="none"/g, '$1')
    .replace(/;(?=")/g, '');
  const alike = new Map();
  for (const found of html.matchAll(gradient)) {
    const key = found[1] + found[3] + found[4];
    alike.set(key, [...(alike.get(key) || []), found]);
  }
  const renamed = new Map();
  let store = '';
  for (const list of alike.values()) {
    if (list.length < 2) continue;
    for (const found of list) renamed.set(found[2], list[0][2]);
    store += list[0][0];
  }
  html = html
    .replace(gradient, (all, _, id) => (renamed.has(id) ? '' : all))
    .replace(/url\(#([^)]+)\)/g, (all, id) => (renamed.has(id) ? `url(#${renamed.get(id)})` : all))
    .replace(/<defs><\/defs>/g, '');
  return { html, store };
}

function draw() {
  reset();
  // The order counts: paints that several places share are numbered as they are drawn.
  const places = {
    valley: country.addTo(valley()),
    server: country.fjord(),
    phone: country.sheep(),
    chat: country.brink1(),
    order: country.slope(),
    download: country.lake() + country.sea(),
    ocean: country.ocean(),
    source: country.beach(),
    spring: country.spring(),
    dusk: country.hollow() + country.hollowNear() + country.hollowS() + country.steps(),
  };
  const shorten = (html) => html.replace(/ d="([^"]+)"/g, (_, d) => ` d="${pack(d, 2)}"`);
  const names = Object.keys(places);
  let all = names.map((name) => (name === 'valley' ? prints(places[name]) : slim(places[name]))).map(shorten);
  all[0] = joinStreaks(sharePaths(all[0]));
  const { html, store } = shareGradients(all.join(MARK));
  if (count(html, MARK) !== names.length - 1) throw new Error('scenery: a place is lost');
  const shared = shorten(slim(country.lights + country.defs())) + store;
  return { ...Object.fromEntries(html.split(MARK).map((part, i) => [names[i], part])), shared };
}

/** The finished pictures of all places, drawn once for both languages. shared: what they have in common. */
export const scenery = draw();
