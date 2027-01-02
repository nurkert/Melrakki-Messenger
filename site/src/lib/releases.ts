// SPDX-License-Identifier: AGPL-3.0-or-later
// What can be downloaded is read from the releases on GitHub while the site is built. The official build sets
// RELEASES_URL; without it, or without a release, the page says that nothing is there yet. Only files that exist are
// listed, with the size and the checksum that GitHub computed. A wrong answer stops the build, so the old site stays online.

export type Kind = 'debAmd64' | 'debArm64' | 'dmg' | 'apk';
export interface Download { kind: Kind; address: string; bytes: number; sha256: string }
export interface Release { version: string; isPreview: boolean; tag: string; address: string; files: Download[] }

export const LIMITS = { milliseconds: 15_000, bytes: 4 * 1024 * 1024 };

const KINDS: [Kind, RegExp][] = [
  ['debAmd64', /[._-](amd64|x86_64)\.deb$/],
  ['debArm64', /[._-](arm64|aarch64)\.deb$/],
  ['dmg', /\.dmg$/],
  ['apk', /\.apk$/],
];
const VERSION = /^(?:preview-)?v?(\d+\.\d+\.\d+(?:-[\w.]+)?)$/;
const PREVIEW = /^preview-/;
/** GitHub itself turns every other character in the name of a file into a dot. */
const NAME = /^[\w.+-]+$/;

const decoded = (address: unknown) => {
  try {
    return decodeURIComponent(String(address));
  } catch {
    return '';
  }
};

const fail = (reason: string): never => {
  throw new Error(`Downloads: ${reason}.`);
};

/**
 * The newest published release in an answer of the GitHub API, or null when it has no file for a system. An older one never
 * stands in for it: a release is taken back by deleting its files, and what was wrong with it may be older than it is.
 * Early previews have tags of their own, and count only as long as there is no release of the real app.
 */
export function readReleases(answer: unknown, repository: string): Release | null {
  if (!Array.isArray(answer)) return fail('the answer is not a list of releases');
  const published = answer
    .filter((r) => r && r.draft === false && typeof r.published_at === 'string')
    .sort((a, b) => b.published_at.localeCompare(a.published_at));
  const real = published.filter((r) => !PREVIEW.test(String(r.tag_name)) && VERSION.test(String(r.tag_name)));
  for (const release of real.length ? real : published) {
    const version = VERSION.exec(String(release.tag_name))?.[1];
    if (!version) continue;
    const files: Download[] = [];
    for (const [kind, name] of KINDS) {
      const found = (Array.isArray(release.assets) ? release.assets : []).filter((a: any) => a?.state === 'uploaded' && name.test(String(a.name)));
      if (found.length > 1) fail(`${version} has more than one file for ${kind}`);
      if (!found.length) continue;
      const [asset] = found;
      if (!NAME.test(asset.name)) fail(`a file of ${version} has an odd name`);
      // The whole address, not its beginning: "/../" would lead out of the repository.
      const address = `${repository}/releases/download/${encodeURIComponent(release.tag_name)}/${encodeURIComponent(asset.name)}`;
      if (decoded(asset.browser_download_url) !== decoded(address)) fail(`a file of ${version} does not lie in this release`);
      if (!Number.isSafeInteger(asset.size) || asset.size <= 0) fail(`a file of ${version} has no size`);
      const sha256 = /^sha256:([0-9a-f]{64})$/.exec(String(asset.digest))?.[1];
      if (!sha256) return fail(`a file of ${version} has no checksum`);
      files.push({ kind, address, bytes: asset.size, sha256 });
    }
    return files.length ? { version, isPreview: PREVIEW.test(release.tag_name), tag: String(release.tag_name), address: `${repository}/releases/tag/${encodeURIComponent(release.tag_name)}`, files } : null;
  }
  return null;
}

/** Asks once: HTTPS, no redirects, limited in time and size. */
export async function fetchReleases(address: string, token?: string, limits = LIMITS): Promise<unknown> {
  if (!/^https:\/\//.test(address)) fail('RELEASES_URL must start with https://');
  const signal = AbortSignal.timeout(limits.milliseconds);
  try {
    const headers: Record<string, string> = { accept: 'application/vnd.github+json', 'user-agent': 'site-build' };
    if (token) headers.authorization = `Bearer ${token}`;
    const answer = await fetch(address, { redirect: 'manual', signal, headers });
    if (answer.status !== 200 || !answer.body) fail(`the server answered with status ${answer.status}`);
    const chunks: Uint8Array[] = [];
    let size = 0;
    for await (const chunk of answer.body!) {
      size += chunk.length;
      if (size > limits.bytes) fail('the answer is too large');
      chunks.push(chunk);
    }
    return JSON.parse(Buffer.concat(chunks).toString('utf8'));
  } catch (error) {
    if (error instanceof Error && error.message.startsWith('Downloads: ')) throw error;
    if (signal.aborted) return fail(`no complete answer within ${limits.milliseconds / 1000} seconds`);
    return fail(error instanceof SyntaxError ? 'the answer is not JSON' : 'the address could not be reached');
  }
}

/** The heading in docs/releases/<version>.md under which the steps for a Mac stand, in the language of the page. */
export const MAC_STEPS = { de: 'Auf dem Mac öffnen', en: 'Opening it on a Mac' };
/** The notes as the file of that release: only there do headings have an address of their own. */
export const macSteps = ({ version, tag, isPreview }: Release, repository: string, lang: 'de' | 'en') =>
  `${repository}/blob/${encodeURIComponent(tag)}/docs/releases/${isPreview ? 'preview-' : ''}${version}.md#${encodeURIComponent(MAC_STEPS[lang].toLowerCase().replaceAll(' ', '-'))}`;

/** 24,3 MB: millions of bytes, as the systems themselves show it. */
export const megabytes = (bytes: number, lang: string) =>
  `${new Intl.NumberFormat(lang, { maximumFractionDigits: 1, minimumFractionDigits: 1 }).format(bytes / 1e6)}\u00a0MB`;
