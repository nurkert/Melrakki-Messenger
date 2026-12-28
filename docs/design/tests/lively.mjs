// SPDX-License-Identifier: AGPL-3.0-or-later
// The lights rest, what floats at the top has one height, the list goes away behind the head
const run=(name,w,h,file,media)=>tab=>tab(name,w,h,file,async t=>{const must=(n,x)=>{if(!x)throw Error(name+': '+n)},box=q=>t.ev(`(()=>{const b=document.querySelector('${q}').getBoundingClientRect();return [b.left,b.top,b.width,b.height,b.bottom]})()`),moment=()=>t.ev("+document.querySelector('#lights').dataset.t"),still=!!media;
await t.W(600);const a=await moment();await t.W(700);const b=await moment();must('the lights '+(still?'stand':'wander')+': '+a+' '+b,still?a===b:b>a);
const sizes=await t.ev("[...document.querySelectorAll('#bar .ib')].filter(b=>b.offsetWidth).map(b=>[b.offsetWidth,b.offsetHeight].join('x')).join()");must('round and equal: '+sizes,new Set(sizes.split(',')).size===1&&sizes.startsWith('44x44'));
must('the fox',(await box('#bar .fx'))[3]>35);const head=await box('#bar'),sl=await box('#side #sl');must('the list begins at the edge',sl[1]<=head[1]&&sl[4]>=h-20);
const first=await t.ev("Math.min(...[...document.querySelectorAll('#pins button,.row')].map(b=>b.getBoundingClientRect().top))");must('and its first row below the head: '+first,first>head[4]+10);
must('green for what is new',await t.ev("(()=>{const e=getComputedStyle(document.querySelector('#side em')).backgroundColor,p=document.createElement('i');p.style.color='var(--new)';document.querySelector('#app').append(p);const c=getComputedStyle(p).color;p.remove();return e===c})()"));
await t.shot(name+'1');await t.ev("document.querySelector('#side #sl').scrollTop=90");await t.W(200);await t.shot(name+'2');await t.ev("document.querySelector('.row[data-k]').click()");await t.W(700);
const who=await box('#who');must('one height: '+who[3],who[3]===44);if(w<700){const bk=await box('#bk');must('also for the way back: '+bk,bk[3]===44&&bk[2]===44&&bk[1]===who[1])}await t.shot(name+'3')},media);
export default async tab=>{await run('lebendig',390,844,'t-fluss-dark-liste.html')(tab);await run('lebendig-hell',1280,800,'t-fluss-light-.html')(tab);await run('lebendig-ruhig',390,844,'t-fluss-light-liste.html',[{name:'prefers-reduced-motion',value:'reduce'}])(tab)};
