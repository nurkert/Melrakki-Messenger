// SPDX-License-Identifier: AGPL-3.0-or-later
// A request becomes a chat, a chat is swiped away and comes back, and a message lights up in its own shape
const until=async(t,n,x)=>{for(const end=Date.now()+6000;Date.now()<end;await t.W(50))if(await t.ev(x))return;throw Error(n)};
const run=(name,file,media)=>tab=>tab(name,390,844,file,async t=>{const drag=async(k,by)=>{const [x,y]=await t.ev(`(()=>{const b=document.querySelector('.swrow[data-w=${k}]').getBoundingClientRect();return [b.right-30,b.top+b.height/2]})()`),m=(type,at)=>t.S('Input.dispatchMouseEvent',{type,x:at,y,button:'left',buttons:1,clickCount:1});await m('mousePressed',x);for(let i=1;i<=12;i++)await m('mouseMoved',x+by*i/12);await m('mouseReleased',x+by)};
await until(t,'the request',"!!document.querySelector('.ask')");await t.shot(name+'1');
await drag('mira',-120);await until(t,'both buttons',"[...document.querySelectorAll('.swrow[data-w=mira] .swa button')].every(b=>b.offsetWidth>70)");await t.shot(name+'2');
await t.ev("document.querySelector('.swrow[data-w=mira] [data-do=mute]').click()");await until(t,'muted',"/Stumm/.test(document.querySelector('#toast').textContent)");
await until(t,'closed again',"/Ton an/.test(document.querySelector('.swrow[data-w=mira] .swa').textContent)");
await drag('mira',-260);await until(t,'gone',"!document.querySelector('.swrow[data-w=mira]')&&/gelöscht/.test(document.querySelector('#toast').textContent)");
await t.click('#toast button');await until(t,'back',"!!document.querySelector('.swrow[data-w=mira]')");
await t.click('[data-ask=yes]');await until(t,'a chat now',"!document.querySelector('.ask')&&!!document.querySelector('[data-k=omar]')");await t.shot(name+'3');
await t.ev("(()=>{const f=document.querySelector('#q');f.value='Mietvertrag';f.dispatchEvent(new Event('input',{bubbles:true}))})()");await until(t,'a hit',"!!document.querySelector('[data-h]')");
await t.ev("document.querySelector('[data-h]').click()");await until(t,'lit',"!!document.querySelector('.lit')");
const wide=await t.ev("(()=>{const b=document.querySelector('.lit');return b?[b.offsetWidth,document.querySelector('#msgs').offsetWidth]:[0,1]})()");if(!(wide[0]>0&&wide[0]<wide[1]))throw Error('its own shape: '+wide);await t.shot(name+'4');
await until(t,'out again',"!document.querySelector('.lit')")},media);
export default async tab=>{await run('gesten','t-fluss-dark-liste.html')(tab);await run('gesten-ruhig','t-fluss-light-liste.html',[{name:'prefers-reduced-motion',value:'reduce'}])(tab)};
