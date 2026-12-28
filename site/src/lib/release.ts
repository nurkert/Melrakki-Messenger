// SPDX-License-Identifier: AGPL-3.0-or-later
import { fetchReleases, isPreview, readReleases, type Release } from './releases';
import { brand } from './site';
import { warn } from './warn';

let once: Promise<Release | null> | undefined;

const read = async (address: string, token?: string) => {
  const found = readReleases(await fetchReleases(address, token), brand.repository);
  if (found && !isPreview(found)) {
    warn('Downloads', 'This is no preview any more, but the page still calls it one. Change the texts in site/src/text.');
  }
  return found;
};

/** The release that this build offers, or null. Fetched once for all pages. The official build sets RELEASES_URL. */
export const release = (address = process.env.RELEASES_URL?.trim(), token = process.env.RELEASES_TOKEN): Promise<Release | null> =>
  (once ??= address ? read(address, token) : Promise.resolve(null));
