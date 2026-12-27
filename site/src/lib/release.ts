// SPDX-License-Identifier: AGPL-3.0-or-later
import { fetchReleases, readReleases, type Release } from './releases';
import { brand } from './site';

let once: Promise<Release | null> | undefined;

/** The release that this build offers, or null. Fetched once for all pages. The official build sets RELEASES_URL. */
export const release = (address = process.env.RELEASES_URL?.trim(), token = process.env.RELEASES_TOKEN): Promise<Release | null> =>
  (once ??= address ? fetchReleases(address, token).then((answer) => readReleases(answer, brand.repository)) : Promise.resolve(null));
