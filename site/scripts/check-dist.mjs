// SPDX-License-Identifier: AGPL-3.0-or-later
// Checks a built site: links and anchors, both languages, nothing from other servers, no script but our own, size.
// It runs on the published build too, so it names files and rules but never prints page text.
// node scripts/check-dist.mjs [folder]
import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { join, relative, resolve } from 'node:path';
import { gzipSync } from 'node:zlib';
import { fromHtml } from 'hast-util-from-html';
import { parseBrand } from '../src/lib/brand.mjs';

const root = resolve(process.argv[2] ?? 'dist');
const brand = parseBrand(readFileSync(new URL('../../brand.yaml', import.meta.url), 'utf8'));
const site = new URL(process.env.SITE_ADDRESS || brand.website);
const PAIRS = [['', 'en/'], ['impressum/', 'en/imprint/'], ['datenschutz/', 'en/privacy/']];
// Bytes after compression, for one page with everything it loads: text, styles, scripts and icons; and the pictures of its
// styles. still: the largest finished picture of the first section, of which visitors without script or WebGL load one.
const BUDGET = { home: 185_000, other: 22_500, pictures: 180_000, still: 110_000 };

const errors = [];
const files = readdirSync(root, { recursive: true, withFileTypes: true }).filter((f) => f.isFile()).map((f) => relative(root, join(f.parentPath, f.name)));
const elements = (node) => (node.children ?? []).flatMap((child) => (child.type === 'element' ? [child, ...elements(child), ...elements(child.content ?? {})] : []));
const pages = new Map(files.filter((f) => f.endsWith('.html')).map((f) => {
  const tags = elements(fromHtml(readFileSync(join(root, f), 'utf8')));
  return [f, { tags, ids: new Set(tags.map((t) => t.properties.id).filter(Boolean)) }];
}));
/** url() of anything but a part of this page or data, and the other ways of a style to load something. */
const LOADS = /url\(\s*["']?(?!data:|#)|image-set\(|@import|@font-face/i;
const zipped = (f) => gzipSync(readFileSync(join(root, f))).length;
const isFile = (f) => existsSync(join(root, f)) && statSync(join(root, f)).isFile();
/** The pictures of a style file. Rules for :not(.live) stand in where the lights cannot be drawn. */
const picturesOf = (css) => picturesIn(readFileSync(join(root, css), 'utf8'));
const picturesIn = (style) => [...style.matchAll(/([^{}]*)\{([^{}]*)\}/g)].flatMap(([, selector, rule]) =>
  [...rule.matchAll(/url\(\s*["']?(?!data:|#)([^"')]+)/g)].map(([, target]) => ({ target, still: selector.split(',').every((one) => one.includes(':not(.live)')) })));
const inSite = (target, from) => {
  const url = new URL(target, new URL(from, site));
  return url.origin === site.origin && url.pathname.startsWith(site.pathname) ? decodeURIComponent(url.pathname.slice(site.pathname.length)) : null;
};

for (const [file, { tags }] of pages) {
  const fail = (message) => errors.push(`${file}: ${message}`);
  const address = new URL(file.replace(/index\.html$/, ''), site);
  const loaded = new Set([file]);
  for (const [, style] of readFileSync(join(root, file), 'utf8').matchAll(/<style[^>]*>([^]*?)<\/style>/g)) if (LOADS.test(style)) fail('a style in the page loads something');
  for (const { tagName, properties: p } of tags) {
    if (tagName === 'meta' && p.property === 'og:image' && !isFile(inSite(p.content, '') ?? '')) fail('the picture for links is missing');
    if (['iframe', 'object', 'embed', 'base'].includes(tagName)) fail(`<${tagName}> is not allowed`);
    if (Object.keys(p).some((key) => /^on[A-Z]/.test(key))) fail(`<${tagName}> has an event attribute`);
    // Styles that stand in the page itself load nothing at all.
    if (LOADS.test(String(p.style ?? '')) || p.srcSet || p.poster) fail(`<${tagName}> loads a picture of its own`);
    if (tagName === 'image' && !String(p.href ?? p.xLinkHref ?? '').startsWith('#')) fail('<image> loads a picture');
    const target = p.src ?? p.href;
    if (target === undefined || (tagName === 'use')) continue;
    const url = new URL(target, address);
    const ours = url.origin === site.origin && url.pathname.startsWith(site.pathname);
    const loads = p.src !== undefined || (tagName === 'link' && [p.rel].flat().some((r) => ['stylesheet', 'icon', 'modulepreload', 'preload'].includes(r)));
    if (!ours) {
      if (loads) fail(`<${tagName}> loads something from another server`);
      else if (!['https:', 'mailto:', 'tel:'].includes(url.protocol)) fail(`link with ${url.protocol}`);
      continue;
    }
    const path = decodeURIComponent(url.pathname.slice(site.pathname.length));
    const goal = path === '' || path.endsWith('/') ? `${path}index.html` : path;
    if (!isFile(goal)) fail(`broken link to ${path || '/'}`);
    else if (loads) loaded.add(goal);
    if (url.hash && pages.has(goal) && !pages.get(goal).ids.has(url.hash.slice(1))) fail(`no ${url.hash} on ${goal}`);
  }
  // Scripts load further scripts.
  for (const f of loaded) {
    if (!f.endsWith('.js')) continue;
    for (const [, next] of readFileSync(join(root, f), 'utf8').matchAll(/(?:from|import)\s*["']\.\/([\w.-]+\.js)["']/g)) loaded.add(join(f, '..', next));
  }
  const size = [...loaded].reduce((n, f) => n + zipped(f), 0);
  const limit = file === 'index.html' || file === join('en', 'index.html') ? BUDGET.home : BUDGET.other;
  if (size > limit) fail(`${size} bytes compressed, more than ${limit}`);
  const pictures = new Set([...loaded].filter((f) => f.endsWith('.css')).flatMap((f) => picturesOf(f).filter((q) => !q.still).map((q) => inSite(q.target, f))));
  const heavy = [...pictures].reduce((n, f) => n + (f && isFile(f) ? statSync(join(root, f)).size : 0), 0);
  if (heavy > BUDGET.pictures) fail(`${heavy} bytes of pictures, more than ${BUDGET.pictures}`);
  console.log(`${file}: ${size} bytes compressed, and ${heavy} bytes of pictures at most`);
}
for (const f of files.filter((f) => f.endsWith('.css'))) {
  if (/@import|@font-face|image-set\(/i.test(readFileSync(join(root, f), 'utf8'))) errors.push(`${f}: a style loads another style or a font`);
  for (const { target, still } of picturesOf(f)) {
    const picture = inSite(target, f);
    if (!picture || !picture.endsWith('.webp') || !isFile(picture)) errors.push(`${f}: a style loads something that is no picture of this site`);
    else if (still && statSync(join(root, picture)).size > BUDGET.still) errors.push(`${picture}: larger than ${BUDGET.still} bytes`);
  }
}
for (const pair of PAIRS) {
  const [de, en] = pair.map((path) => pages.get(`${path}index.html`));
  if (!de || !en) {
    errors.push(`${pair.join(' and ')}: a language is missing`);
    continue;
  }
  for (const [page, lang] of [[de, 'de'], [en, 'en']]) {
    if (page.tags.find((t) => t.tagName === 'html').properties.lang !== lang) errors.push(`${pair}: wrong language on the ${lang} page`);
    const other = Object.fromEntries(page.tags.filter((t) => t.properties.hrefLang && t.tagName === 'link').map((t) => [t.properties.hrefLang, t.properties.href]));
    if (other.de !== new URL(pair[0], site).href || other.en !== new URL(pair[1], site).href) errors.push(`${pair}: hreflang is wrong on the ${lang} page`);
    const own = new URL(pair[lang === 'de' ? 0 : 1], site).href;
    if (page.tags.find((t) => [t.properties.rel].flat().includes('canonical'))?.properties.href !== own) errors.push(`${pair}: the canonical address is wrong on the ${lang} page`);
  }
}
if (!pages.has('404.html')) errors.push('404.html is missing');
console.log(errors.length ? errors.join('\n') : `${pages.size} pages hold.`);
process.exit(errors.length ? 1 : 0);
