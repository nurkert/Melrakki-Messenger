// SPDX-License-Identifier: AGPL-3.0-or-later
// Nothing stands between two bubbles but a gap: time, name and picture are in them, and the day stays at the top
export default async tab=>{
for(const [n,w,h] of [['phone',390,844],['desktop',1280,800]])await tab(n+' calm',w,h,'t-fluss-light-see.html',async t=>{await t.W(700);
 const bad=await t.ev(`(()=>{const L=[...document.querySelectorAll('#msgs .ln')],out=[],r=e=>e.getBoundingClientRect();
 if(L.length<15)out.push('messages');if(document.querySelector('#msgs .who'))out.push('a name above a bubble');
 L.forEach((l,i)=>{const b=l.querySelector('.b'),t=l.querySelector('.tm'),me=l.classList.contains('me'),la=l.classList.contains('la'),f=b.querySelector('.nm .fc');
  if(la&&!t?.querySelector('time'))out.push(i+' time');if(!la&&t?.querySelector('time'))out.push(i+' time too often');
  if(t&&(r(t).right>r(b).right||r(t).bottom>r(b).bottom||r(t).left<r(b).left))out.push(i+' time outside');
  if(!me&&l.classList.contains('fi')&&!b.querySelector('.nm'))out.push(i+' name');
  if(!!f!==(l.classList.contains('fi')&&!me))out.push(i+' picture');
  const p=L[i-1];if(p&&p.nextElementSibling===l&&!p.querySelector('.rxs')){const g=Math.round(r(b).top-r(p.querySelector('.b')).bottom);if(g!==(l.classList.contains('fi')?8:2))out.push(i+' gap '+g)}});
 const top=r(document.querySelector('#scroll')).top;if(![...document.querySelectorAll('#msgs .day')].some(e=>{const y=r(e).top-top;return y>60&&y<120}))out.push('the day at the top');
 return out.join(', ')})()`);
 if(bad)throw new Error(n+': '+bad)})}
