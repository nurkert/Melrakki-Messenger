// SPDX-License-Identifier: AGPL-3.0-or-later
// The threads of a conversation: listed by keys and from the menu of a tab, and one press shows a thread alone
const run=(name,w,h)=>tab=>tab(name,w,h,'t-fluss-light-gruppe.html',async t=>{const must=(n,x)=>{if(!x)throw Error(name+': '+n)};
await t.W(900);const all=await t.ev("document.querySelectorAll('.ln').length");
await t.ev("document.dispatchEvent(new KeyboardEvent('keydown',{key:'L',code:'KeyL',altKey:true,shiftKey:true,bubbles:true}))");await t.W(400);
must('the dialog',await t.ev("document.querySelector('#dthreads').open"));must('two threads',await t.ev("document.querySelectorAll('#lthreads .lt').length")===2);await t.shot(name+'1');
await t.click('#lthreads .lt');await t.W(500);must('it is closed',!(await t.ev("document.querySelector('#dthreads').open")));
const some=await t.ev("document.querySelectorAll('.ln').length");must('only one is shown',some>0&&some<all&&await t.ev("!document.querySelector('#lbar').hidden"));await t.shot(name+'2');
await t.click('#lbar button');await t.W(400);must('all are back',await t.ev("document.querySelectorAll('.ln').length")===all)});
export default async tab=>{await run('threads',1100,760)(tab);await run('threads-phone',390,844)(tab)}
