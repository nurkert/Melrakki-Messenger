// SPDX-License-Identifier: AGPL-3.0-or-later
// The named values of the first scene. phone: below 700 px, wide: from 700 px. The widths and distances of the
// lanes and the places of devices, title and fox stand in styles/home/first.css.
export const SCENE = {
  /** How far a wave may hang below the hem of the northern lights, px. stack: the text lies below on the snow. */
  low: { stack: 78, wide: 78 },
  /** From here on the drops are steady bars: px above the lower edge of the first section. */
  barsY: { phone: 98, wide: 154 },
};

/** The lip on the left, where the light begins to run down. at: where each colour lets go, in lanes from its own
    lane. over: how far it goes on to the left. dip: how its edge bends down, deepest under the blue. */
export const LIPS = {
  at: [0.62, 0.52, -0.1, -0.92],
  atP: [0.7, 0.62, 0.12, -0.42],
  over: 2.2,
  dip: [
    [0, -4],
    [0.6, 2],
    [1.0, 15],
    [1.4, 25],
    [1.8, 27],
    [2.3, 20],
    [3, 6],
  ],
};
