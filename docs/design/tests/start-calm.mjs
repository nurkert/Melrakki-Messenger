// SPDX-License-Identifier: AGPL-3.0-or-later
// The same first start with reduced motion. A suite of its own, so that each stays within its time
import {runIn} from './start.mjs';
export default tab=>runIn(tab)('erster-start-ruhig',390,800,'t-fluss-dark-start.html',[{name:'prefers-reduced-motion',value:'reduce'}]);
