// SPDX-License-Identifier: AGPL-3.0-or-later
/** Says something loudly on the page of the run on GitHub. That works only at the start of a line, and the build stands in the middle of one. */
export const warn = (title: string, text: string) => console.warn(`\n::warning title=${title}::${text}`);
