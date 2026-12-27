// SPDX-License-Identifier: AGPL-3.0-or-later
// Sending later: two presses, none of the moments is over, and undo brings the text back behind what was typed
const run=(name,w,h,file,media)=>tab=>tab(name,w,h,file,async t=>{const must=(n,x)=>{if(!x)throw Error(name+': '+n)},menu=()=>t.ev("document.querySelector('#send').dispatchEvent(new MouseEvent('contextmenu',{bubbles:true,cancelable:true}))"),val=()=>t.ev("document.querySelector('#draft').value");
await t.W(900);await t.ev("document.querySelector('#draft').value='Alles Gute'");await menu();must('the menu',await t.ev("!document.querySelector('#lm').hidden"));await t.shot(name+'1');
await t.click('#lm button');await t.W(400);must('the dialog',await t.ev("document.querySelector('#dlater').open"));must('nothing is chosen',await t.ev("document.querySelector('#lgo').disabled"));
must('none is over',await t.ev("[...document.querySelectorAll('#lopt button')].every(b=>+b.dataset.at>Date.now())"));
must('at every hour of a week',await t.ev("(()=>{for(let i=0;i<24*7*4;i++){const n=new Date(2027,0,4,0,i*15),L=moments(n);if(!L.length||L.length>3||L.some(([,d])=>d<=n)||new Set(L.map(x=>+x[1])).size!==L.length)return false}return true})()"));
await t.click('#lopt button:last-child');await t.W(200);must('one press schedules nothing',await val()==='Alles Gute'&&!(await t.ev("!!document.querySelector('#sch')")));await t.shot(name+'2');
await t.click('#lgo');await t.W(500);must('two do',await val()===''&&(await t.ev("document.querySelector('#sch').textContent")).startsWith('Geplant für '));await t.shot(name+'3');
await t.ev("document.querySelector('#draft').value='Bis bald'");await t.click('#toast button');await t.W(300);must('undo: '+await val(),await val()==='Bis bald Alles Gute');must('nothing waits',!(await t.ev("!!document.querySelector('#sch')")));
await menu();await t.click('#lm button');await t.W(400);await t.click('#lopt button');await t.W(300);await t.click('#lgo');await t.W(500);await t.click('#sch');await t.W(300);must('the list',await t.ev("document.querySelector('#dwait').open&&document.querySelectorAll('.lw').length===1"));await t.shot(name+'4');
await t.click('#lwait .sec');await t.W(300);must('taken back',await val()==='Bis bald Alles Gute')},media);
export default async tab=>{await run('spaeter',1100,720,'t-fluss-light-.html')(tab);await run('spaeter-dunkel',390,760,'t-fluss-dark-.html',[{name:'prefers-reduced-motion',value:'reduce'}])(tab)};
