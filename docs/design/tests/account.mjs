// SPDX-License-Identifier: AGPL-3.0-or-later
// The way to an account: the provider that is set and another one, a new account here and in the browser, and the key that can wait
export default async tab=>{const run=(name,w,h,file,media)=>tab(name,w,h,file,async t=>{const must=(n,x)=>{if(!x)throw Error(name+': '+n)},title=()=>t.ev("document.querySelector('#sin h2')?.textContent"),lanes=()=>t.ev("document.querySelectorAll('#lock .lane.on').length"),
 type=async v=>{await t.S('Input.insertText',{text:v});await t.W(120)},on=async()=>{await t.click('#snext');await t.W(700)},esc=async()=>{for(const type of['rawKeyDown','keyUp'])await t.S('Input.dispatchKeyEvent',{type,key:'Escape',code:'Escape',windowsVirtualKeyCode:27})};
 await t.W(900);await t.ev("page2('account')");await t.W(900);must('account',await title()==='Dein Konto'&&await lanes()===2);must('the provider shows',await t.ev("document.querySelector('.shost').textContent.includes('matrix.org')"));await t.shot(name+'-5a');
 const press=async s=>{await t.click(s);await t.W(700)};
 // The one that is set makes accounts in the browser, another one here.
 await on();must('the browser',(await title()).startsWith('Erstelle'));await press('.swy');await press('.shost');await type('example.org');await on();must('the other provider',await t.ev("document.querySelector('.shost').textContent.includes('example.org')"));
 await on();must('new account',await title()==='Neues Konto');await type('anna');await t.ev("document.querySelector('#spw').focus()");await type('erfunden!');await on();must('the key can wait',(await title()).startsWith('Damit du nichts')&&await lanes()===3);
 const twelve=await t.ev("(()=>{const m={};document.querySelectorAll('.skey li').forEach(l=>{const y=Math.round(l.getBoundingClientRect().top);m[y]=(m[y]||0)+1});return Object.values(m).join()})()");must('4, 4 and 4 are '+twelve,twelve==='4,4,4');await t.shot(name+'-5b');
 await press('.swy');await t.W(2500);must('the chats',await t.ev("document.querySelector('#lock').hidden"))},media);
await run('konto',1180,740,'t-fluss-dark-start.html');await run('konto-handy',390,800,'t-fluss-light-start.html')};
