// SPDX-License-Identifier: AGPL-3.0-or-later
/* The fox without its tail, in the units of brand/logo.svg. Outline of back and rump, haunch, chest and head are those of the
   logo; the paws are drawn anew: broad and rounded, lying in front of the legs and covering their ends, the one on our right larger, a
   little nearer to us and over the other. Everything that moves is marked: `wp` bends with the body, the rest turns as a whole. */
export const TORSO =
  'M326 372L300 420C268 480 248 540 252 610C256 690 266 760 264 892V930H345H346V944H556C616 944 650 892 650 818C650 692 584 640 548 566C526 520 522 474 504 420L484 360Z';
const LIGHT =
    'M326 372L300 420C268 480 248 540 252 610C256 690 266 760 264 892V930H345H346V936H414C410 830 406 770 424 712C442 656 474 620 478 556C482 510 480 470 466 420L456 372Z',
  /* the legs just above the paws lie in their shade */
  ANKLE = 'M264 888C280 871 318 869 340 890V930H264ZM347 880C366 861 404 858 426 876V936H347Z',
  SLIT = 'M339 712C344 712 346 724 347 740L351 940H329L331 740C332 724 334 712 339 712Z',
  HAUNCH =
    'M536 662C606 662 650 736 650 818C650 892 616 944 556 944H470C446 944 431 936 431 916C431 892 446 878 470 874C448 838 440 822 440 790C440 718 476 662 536 662Z',
  INSTEP = 'M462 876C506 862 550 878 566 922C544 893 508 880 462 876Z',
  CHEST = 'M294 430C276 500 278 556 300 602C318 640 338 672 362 672C392 672 436 616 452 560C464 520 466 476 460 430Z',
  PAWL = 'M237 921C237 899 259 884 294 884C329 884 352 899 352 921C352 939 341 947 322 947H267C247 947 237 939 237 921Z',
  PAWR = 'M334 922C334 895 358 875 399 875C440 875 464 895 464 922C464 945 451 956 427 956H371C347 956 334 945 334 922Z',
  f = (n, d, c = '') => `<path ${c}fill="var(--fur-${n})" d="${d}"/>`,
  toes = (a, b, y, h) =>
    `<path fill="none" stroke="var(--fur-shade)" stroke-width="4" stroke-linecap="round" d="M${a} ${y}c-2 ${h * 0.4} -2 ${h * 0.7} -1 ${h}M${b} ${y}c2 ${h * 0.4} 2 ${h * 0.7} 1 ${h}"/>`;
const body = (w, i) =>
  f('shade', TORSO, w) +
  f('light', LIGHT, w) +
  f('soft', ANKLE, w) +
  `<g clip-path="url(#${i}c)">` +
  f('shade', SLIT, w) +
  '</g>' +
  f('soft', HAUNCH, w) +
  f('shade', INSTEP, w) +
  toes(486, 507, 930, 10);
const pawL = (i) =>
  `<clipPath id="${i}p"><path d="${PAWL}"/></clipPath>` +
  f('light', PAWL) +
  toes(277, 309, 929, 12) +
  `<path class="over" clip-path="url(#${i}p)" fill="var(--fur-shade)" transform="translate(-10 -2)" d="${PAWR}"/>`;
const pawR = () => f('light', PAWR) + toes(380, 418, 935, 15);
/* still, for every fox but the one of the first section */
const STILL =
  body('', 'torso-') +
  f('white', CHEST) +
  `<g clip-path="url(#torso-c)"><use href="#skull" fill="var(--fur-shade)" transform="translate(394 328) rotate(-3) scale(.61)"/></g>` +
  pawL('q') +
  pawR();
export const SHADOW = `<g class="under" fill="var(--scene-ink)"><ellipse class="ul" cx="292" cy="946" rx="60" ry="6" opacity=".15"/><ellipse cx="399" cy="954" rx="69" ry="7" opacity=".17"/><ellipse cx="528" cy="946" rx="98" ry="6" opacity=".15"/></g>`;
/* ---- the head, the same for every fox: DESIGN.md, "The fox", and brand/app-icon-awake.svg ---- */
export const SKULL =
  'M0 -222C100 -222 182 -196 230 -128C270 -70 310 2 312 66C314 130 232 176 166 232C116 274 60 316 0 316C-60 316 -116 274 -166 232C-232 176 -314 130 -312 66C-310 2 -270 -70 -230 -128C-182 -196 -100 -222 0 -222Z';
const MASK =
    'M-6 280C46 280 94 238 140 198C200 146 264 104 264 54C264 26 256 0 246 -22C186 -20 152 44 102 108C64 156 42 180 0 180C-42 180 -64 156 -102 108C-152 44 -200 -20 -272 -22C-284 6 -292 38 -292 64C-292 116 -216 158 -154 210C-104 252 -56 280 -6 280Z',
  EAR_A = 'M-66 -170C-92 -232 -146 -278 -208 -298C-244 -309 -266 -290 -271 -250C-278 -190 -282 -114 -256 -36Z',
  EAR_B = 'M66 -170C92 -232 146 -278 208 -298C244 -309 266 -290 271 -250C278 -190 282 -114 256 -36Z',
  INNER_A = 'M-128 -152C-146 -194 -174 -222 -202 -233C-219 -239 -230 -230 -232 -212C-236 -174 -238 -132 -230 -92Z',
  INNER_B = 'M128 -152C146 -194 174 -222 202 -233C219 -239 230 -230 232 -212C236 -174 238 -132 230 -92Z',
  /* two tufts of hair in each ear */
  TUFTS_A =
    'M-262 -70C-256 -128 -244 -164 -226 -196C-226 -172 -222 -156 -215 -142C-206 -164 -194 -182 -176 -198C-178 -176 -172 -160 -163 -148C-157 -160 -150 -168 -140 -176L-120 -120L-220 -10Z',
  TUFTS_B =
    'M262 -70C256 -128 244 -164 226 -196C226 -172 222 -156 215 -142C206 -164 194 -182 176 -198C178 -176 172 -160 163 -148C157 -160 150 -168 140 -176L120 -120L220 -10Z',
  /* the shaded plane on the cheek away from the light; the light comes from the left, mirrored it comes from the right */
  CHEEK = 'M320 -60V320H-60C30 262 104 214 150 160C196 106 226 50 236 -40Z';
const cheek = (mirrored) =>
  `<g clip-path="url(#mask-c)"><path fill="var(--fur-cheek)"${mirrored ? ' transform="scale(-1 1)"' : ''} d="${CHEEK}"/></g>`;
const FACE =
  f(
    'light',
    'M0 -222C84 -222 162 -190 208 -126C246 -72 280 -4 280 54C280 108 208 152 146 206C100 246 50 292 -6 292C-60 292 -112 268 -164 224C-230 168 -314 130 -312 66C-310 2 -270 -70 -230 -128C-182 -196 -100 -222 0 -222Z',
  ) + f('white', MASK);
/* What the drawings of the foxes on a page share; once per page. */
export const parts = () =>
  `<path id="skull" d="${SKULL}"/><path id="torso" d="${TORSO}"/><clipPath id="torso-c"><use href="#torso"/></clipPath><clipPath id="mask-c"><path d="${MASK}"/></clipPath>` +
  `<clipPath id="ear-a-c"><path d="${EAR_A}"/></clipPath><clipPath id="ear-b-c"><path d="${EAR_B}"/></clipPath>` +
  `<g id="body">${STILL}</g>` +
  `<g id="ear-a">${f('soft', EAR_A)}${f('shade', INNER_A)}<g clip-path="url(#ear-a-c)">${f('light', TUFTS_A)}</g></g><g id="ear-b">${f('dim', EAR_B)}${f('deep', INNER_B)}<g clip-path="url(#ear-b-c)">${f('soft', TUFTS_B)}</g></g>` +
  `<g id="fox-face">${FACE}</g><g id="nose"><path fill="var(--scene-ink)" d="M0 188C24 188 41 195 41 210C41 228 18 243 0 243C-18 243 -41 228 -41 210C-41 195 -24 188 0 188Z"/><path fill="var(--nose-gleam)" d="M-20 200C-10 195 10 195 20 200C12 205 -12 205 -20 200Z"/></g>` +
  `<g id="head"><use href="#skull" fill="var(--fur-shade)"/><use href="#fox-face"/>${cheek()}<use href="#nose"/></g>` +
  `<g id="eyes" fill="var(--scene-ink)"><ellipse cx="-122" cy="34" rx="21" ry="28" transform="rotate(-20 -122 34)"/><ellipse cx="122" cy="34" rx="21" ry="28" transform="rotate(20 122 34)"/></g>` +
  `<path id="closed" fill="none" stroke="var(--scene-ink)" stroke-width="16" stroke-linecap="round" d="M-153 30A34 34 0 0 0 -93 42M153 30A34 34 0 0 1 93 42"/>`;

/* the outline and the same moved a little: what lies between them is the edge that catches the light, running out at both ends */
const shift = (d, x, y) => {
    let i = 0;
    return d.replace(/-?[\d.]+/g, (v) => +v + (i++ % 2 ? y : x));
  },
  CRESCENT = SKULL + shift(SKULL, -19, 15);
/* The fox of the first section. Everything that scripts/home/fox.js moves is marked. The northern lights stand on its right, so the crescent
   is there and the shaded cheek on the left; .shine is there only while there are lights. */
export const alive = () =>
  `<defs><clipPath id="fox-c"><path class="wp" d="${TORSO}"/></clipPath><clipPath id="fox-h"><use href="#skull"/></clipPath></defs>` +
  `<g class="trunk">${body('class="wp" ', 'fox-')}${f('white', CHEST, 'class="wp bib" ')}<g clip-path="url(#fox-c)"><use class="under-head" href="#skull" fill="var(--fur-shade)" transform="translate(394 328) rotate(-3) scale(.61)"/>` +
  `<path class="shine wp rim" fill="var(--lane-1)" fill-opacity=".8" fill-rule="evenodd" d="${TORSO}${TORSO}"/></g></g><g class="paw l"><path class="sole" fill="var(--fur-shade)" transform="translate(5 5)" opacity="0" d="${PAWL}"/>${pawL('fox-')}</g><g class="paw r">${pawR()}</g>` +
  `<g class="neck"><g transform="translate(384 304) rotate(-3) scale(.61)"><g class="ear1"><use href="#ear-a"/></g><g class="ear1"><use href="#ear-b"/></g><use href="#skull" fill="var(--fur-shade)"/>` +
  `<g clip-path="url(#fox-h)"><g class="face"><use href="#fox-face"/>${cheek(true)}</g><path class="shine" fill="var(--lane-1)" fill-opacity=".85" fill-rule="evenodd" d="${CRESCENT}"/></g>` +
  `<g class="nose"><use href="#nose"/></g><g class="eyes">${[-1, 1].map((s) => `<path class="eye" fill="var(--scene-ink)" stroke="var(--scene-ink)" stroke-linejoin="round" stroke-linecap="round" transform="translate(${122 * s} 34) rotate(${20 * s})" stroke-width="0" d="M-21 0C-21 -15.5 -11.6 -28 0 -28C11.6 -28 21 -15.5 21 0C21 15.5 11.600 28 0 28C-11.600 28 -21 15.500 -21 0Z"/>`).join('')}</g></g></g>`;
