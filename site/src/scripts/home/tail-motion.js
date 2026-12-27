// SPDX-License-Identifier: AGPL-3.0-or-later
// How the last lanes of the page turn into the tail of the sleeping fox. last.js draws, this says how far it has come.
import { clamp } from './dom.js';

const mix = (a, b, t) => a + (b - a) * t,
  smooth = (t) => {
    t = clamp(t, 0, 1);
    return t * t * (3 - 2 * t);
  };

/* Motion. ONE line, in px of the page, drives both the last lanes and the tail, so they can never come apart:
   follow() returns it for the lanes, draw() turns the part below the joint into the tail. Near the end of the page the
   line runs on a spring without overshoot behind the scroll line, elsewhere it is the scroll line itself.
   A second spring carries the weight: the tail arrives a little too full and settles once. Backwards needs nothing extra. */
export class Motion {
  constructor(paths) {
    this.paths = paths;
    this.y = null;
    this.v = 0;
    this.x = 0;
    this.xv = 0;
    this.live = false;
  }
  /* top: where the lanes become the tail. end: where the tail is finished. near: how far above top the spring takes over. */
  shape(shape, top, end, near) {
    if (this.y !== null && this.top !== undefined) this.y += top - this.top;
    Object.assign(this, { m: shape, top, end, near, last: '' });
  }
  follow(line, now, still) {
    const goal = clamp(line, this.top - this.near, this.end);
    if (still || line < this.top - this.near - innerHeight || this.y === null) {
      this.y = goal;
      this.v = 0;
      this.x = this.fill();
      this.xv = 0;
      this.live = false;
    } else if (this.live || Math.abs(goal - this.y) > 0.25) {
      let dt = clamp((now - this.now) / 1000, 0, 0.05);
      if (!this.live) dt = 1 / 60;
      for (let n = Math.ceil(dt / 0.008), h = dt / n; n > 0; n--) {
        // small fixed steps: same motion at every frame rate
        this.v += (484 * (goal - this.y) - 44 * this.v) * h;
        this.y += this.v * h;
        this.xv += (120 * (this.fill() - this.x) - 11 * this.xv) * h;
        this.x += this.xv * h;
      }
      this.live =
        Math.abs(goal - this.y) > 0.25 ||
        Math.abs(this.v) > 2 ||
        Math.abs(this.fill() - this.x) > 8e-4 ||
        Math.abs(this.xv) > 0.006;
      if (!this.live) {
        this.y = goal;
        this.v = this.xv = 0;
        this.x = this.fill();
      }
    }
    this.now = now;
    return line < this.top - this.near && !this.live ? line : this.y;
  }
  draw() {
    const way = this.way,
      f = this.fill(),
      over = Math.max(0, this.x - 1) * 0.55,
      sag = ((clamp((f - this.x) * -60, -9, 9) * this.m.k) / 0.42) * smooth(f * 3),
      key = [way.toFixed(4), over.toFixed(4), sag.toFixed(2)].join();
    if (key !== this.last) {
      this.last = key;
      this.m.draw(way, over, sag).forEach((d, i) => this.paths[i].setAttribute('d', d));
    }
  }
  get way() {
    return clamp((this.y - this.top) / (this.end - this.top), 0, 1);
  }
  fill() {
    return smooth((this.way - 0.5) / 0.45);
  }
  get done() {
    return this.way >= 0.94;
  }
}
