// SPDX-License-Identifier: AGPL-3.0-or-later
// The part of a picture: moved by mouse and keys, zoomed, never beyond its edge
const run=(name,w,h,file)=>tab=>tab(name,w,h,file,async t=>{const must=(n,x)=>{if(!x)throw Error(name+': '+n)},at=()=>t.ev("document.querySelector('#cut .scene').style.transform");
const key=async(k,code)=>{for(const type of['keyDown','keyUp'])await t.S('Input.dispatchKeyEvent',{type,key:k,code,text:type==='keyDown'&&k.length===1?k:undefined});await t.W(80)};
await t.W(900);must('is open',await t.ev("document.querySelector('#dface').open"));must('begins with all of it: '+await at(),(await at()).endsWith('scale(1)'));
await key('ArrowRight','ArrowRight');must('nothing to move: '+await at(),(await at()).startsWith('translate(0px'));
await key('+','BracketRight');await key('+','BracketRight');must('zooms: '+await at(),(await at()).endsWith('scale(1.44)'));must('and says it',await t.ev("document.querySelector('#cut').getAttribute('aria-valuetext')")==='144 Prozent');
for(let i=0;i<9;i++)await key('ArrowRight','ArrowRight');must('stays inside: '+await at(),(await at()).startsWith('translate(-57.2'));await t.shot(name+'1');
await key('-','Slash');await key('-','Slash');must('and back: '+await at(),(await at()).endsWith('scale(1)'));
await t.click('[data-a=face]');await t.W(300);must('is done',!await t.ev("document.querySelector('#dface').open"))});
export default async tab=>{await run('ausschnitt',1000,700,'t-fluss-light-ausschnitt.html')(tab);await run('ausschnitt-dunkel',390,760,'t-fluss-dark-ausschnitt.html')(tab)};
