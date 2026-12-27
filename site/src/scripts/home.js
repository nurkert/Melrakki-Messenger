// SPDX-License-Identifier: AGPL-3.0-or-later
import './home/first.js';
import { findPlace } from './page.js';
import { sky } from './home/sky.js';
import { start } from './home/lanes.js';
import './home/pointer.js';
import './home/talk.js';
import './home/order.js';
import './home/lock.js';
import './home/phone.js';
import './home/devices.js';

start();
findPlace();
sky.open();
// scripts/make-stills.mjs and the comparison of pictures need the scene at an exact moment.
if (import.meta.env.DEV) window.scene = sky;
