// SPDX-License-Identifier: AGPL-3.0-or-later
// What can be downloaded is read from the releases on GitHub while the site is built. The official build sets
// RELEASES_URL; without it, or without a release, the page says that nothing is there yet. Only files that exist are
// listed, with the size and the checksum that GitHub computed. A wrong answer stops the build, so the old site stays online.
import { brand } from './site';

export type Kind = 'debAmd64' | 'debArm64' | 'dmg' | 'apk';
export interface Download { kind: Kind; address: string; bytes: number; sha256: string }
export interface Release { version: string; address: string; files: Download[] }

export const LIMITS = { milliseconds: 15_000, bytes: 4 * 1024 * 1024 };

const KINDS: [Kind, RegExp][] = [
  ['debAmd64', /[._-](amd64|x86_64)\.deb$/],
  ['debArm64', /[._-](arm64|aarch64)\.deb$/],
  ['dmg', /\.dmg$/],
  ['apk', /\.apk$/],
];
const VERSION = /^v?(\d+\.\d+\.\d+(?:-[\w.]+)?)$/;

const fail = (reason: string): never => {
  throw new Error(`Downloads: ${reason}.`);
};

/** The newest published release in an answer of the GitHub API that has at least one file for a system, or null. */
export function readReleases(answer: unknown, repository: string): Release | null {
  if (!Array.isArray(answer)) return fail('the answer is not a list of releases');
  const published = answer
    .filter((r) => r && r.draft === false && typeof r.published_at === 'string')
    .sort((a, b) => b.published_at.localeCompare(a.published_at));
  for (const release of published) {
    const version = VERSION.exec(String(release.tag_name))?.[1];
    if (!version) continue;
    const files: Download[] = [];
    for (const [kind, name] of KINDS) {
      const found = (Array.isArray(release.assets) ? release.assets : []).filter((a: any) => a?.state === 'uploaded' && name.test(String(a.name)));
      if (found.length > 1) fail(`${version} has more than one file for ${kind}`);
      if (!found.length) continue;
      const [asset] = found;
      const address = String(asset.browser_download_url);
      if (!address.startsWith(`${repository}/releases/download/`)) fail(`a file of ${version} does not lie in this repository`);
      if (!Number.isSafeInteger(asset.size) || asset.size <= 0) fail(`a file of ${version} has no size`);
      const sha256 = /^sha256:([0-9a-f]{64})$/.exec(String(asset.digest))?.[1];
      if (!sha256) return fail(`a file of ${version} has no checksum`);
      files.push({ kind, address, bytes: asset.size, sha256 });
    }
    if (files.length) return { version, address: `${repository}/releases/tag/${encodeURIComponent(release.tag_name)}`, files };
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

let once: Promise<Release | null> | undefined;

/** The release of this build, or null. Fetched once for all pages. */
export function release(address = process.env.RELEASES_URL, token = process.env.RELEASES_TOKEN): Promise<Release | null> {
  return (once ??= address?.trim() ? fetchReleases(address.trim(), token).then((answer) => readReleases(answer, brand.repository)) : Promise.resolve(null));
}

/** 24,3 MB: millions of bytes, as the systems themselves show it. */
export const megabytes = (bytes: number, lang: string) =>
  `${new Intl.NumberFormat(lang, { maximumFractionDigits: 1, minimumFractionDigits: 1 }).format(bytes / 1e6)}\u00a0MB`;
