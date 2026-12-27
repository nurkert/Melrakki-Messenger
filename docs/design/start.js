// SPDX-License-Identifier: AGPL-3.0-or-later
/* First start and lock. One landscape and one sheet stay; words fade in their place, the button keeps its place, the
   camera follows the room that the sheet leaves, and each finished part colours one lane of the tail. */
const pl2=$('#lock'),sh=$('#ssheet'),sin=$('#sin'),bk2=$('#sback'),wide=()=>innerWidth>760;
const SKEY='K7QF M2XR 9TBD W4HN C8PJ 3LVA Y6EZ R5GS D1MK T9WQ F2BX N7CH V4RT'.split(' ');
const sfield=(id,label,hint='',secret=1)=>`<label class="sf"><input id="${id}" ${secret?'type="password"':''} aria-label="${label}" placeholder="${label}" autocomplete="off" autocapitalize="none" spellcheck="false" aria-describedby="snote">${secret?'<button type="button" data-eye aria-pressed="false">Zeigen</button>':''}</label>`+(hint===null?'':`<small id="snote" data-t="${hint}">${hint}</small>`);
// l: the parts that are done, one lane each. n: which part of four it is, for a screen reader.
const START={
hello:{h:'Willkommen bei Melrakki',p:'Alle deine Unterhaltungen an einem Ort. Zuerst entscheidest du, wie geschützt wird, was auf diesem Gerät liegt.',b:'Los geht’s',q:'Dieses Gerät verwaltet jemand anderes',l:0,to:'choice',look:'ahead'},
choice:{h:'Dieses Gerät jetzt schützen?',p:'Mit einem Passwort kannst nur du Melrakki hier öffnen. Das ist am sichersten und dauert etwa drei Minuten.',b:'Jetzt schützen',q:'Später',l:0,to:'pass',from:'hello'},
without:{h:'Ohne Passwort weitermachen?',p:'Wer dieses Gerät entsperrt in der Hand hat, kann hier alles lesen, und wenn sein Schlüsselspeicher den Schlüssel verliert, ist alles verloren, was nur hier liegt.',c:'<small>Den Schutz kannst du jederzeit in deinem Konto nachholen.</small>',b:'Ohne Schutz weiter',q:'Jetzt schützen',l:0,to:'account',from:'choice'},
protect:{h:'Dieses Gerät schützen',p:'Du wählst ein Passwort und bewahrst einen Wiederherstellungsschlüssel auf. Danach kannst nur du Melrakki hier öffnen. Das dauert etwa drei Minuten.',c:'<small>Am Ende wird alles, was hier liegt, neu verschlüsselt. Solange das läuft, kannst du die App nicht benutzen.</small>',b:'Jetzt schützen',q:'Später',l:0,to:'pass'},
changing:{h:'Alles hier bekommt einen neuen Schlüssel',p:'Lass Melrakki offen, bis das fertig ist. Bei vielen Nachrichten kann es ein paar Minuten dauern. Wird es unterbrochen, geht nichts verloren.',c:'<div class="srun" aria-hidden="true"></div>',l:0,look:'ahead'},
said:{h:'Dieses Gerät ist geschützt',p:'Ab jetzt öffnet sich Melrakki nur noch mit deinem Passwort, deinem Wiederherstellungsschlüssel oder, wenn du das gewählt hast, mit Fingerabdruck oder Gesicht.',b:'Weiter',l:2,to:'',look:'ahead'},
pass:{n:1,h:'Wähle ein Passwort',p:'Es verschlüsselt alles auf diesem Gerät. Damit öffnest du Melrakki.',c:sfield('spw','Passwort','Am besten sind vier oder mehr zufällige Wörter, die nichts mit dir zu tun haben.'),b:'Weiter',l:0,to:'again',from:'choice'},
again:{n:1,h:'Noch einmal, zur Sicherheit',p:'Tipp dasselbe Passwort noch einmal.',c:sfield('spw','Passwort wiederholen'),b:'Weiter',l:0,to:'key',from:'pass'},
key:{n:2,h:'Bewahre deinen Wiederherstellungsschlüssel auf',p:'Er öffnet Melrakki, wenn du das Passwort vergisst. Er wird nur jetzt gezeigt. Ohne beides kann niemand deine Nachrichten öffnen, auch wir nicht.',c:`<ol class="skey shown" aria-label="Wiederherstellungsschlüssel">${SKEY.map(k=>`<li>${k}</li>`).join('')}</ol><button type="button" class="swy" data-copy>Für einen Passwortmanager kopieren</button><small>Auf Papier, nicht bei diesem Gerät, oder in einem Passwortmanager, den du auch ohne dieses Gerät öffnen kannst.</small>`,b:'Ich habe ihn aufbewahrt',l:1,to:'copy',from:'again'},
copy:{n:2,h:'Hast du ihn?',p:'',c:`<ol class="skey typed">${SKEY.map(()=>'<li></li>').join('')}<input id="sky" aria-label="Wiederherstellungsschlüssel" autocomplete="off" autocapitalize="characters" spellcheck="false" aria-describedby="snote"></ol><small id="snote" data-t="Großschreibung, Leerzeichen und Striche sind egal.">Großschreibung, Leerzeichen und Striche sind egal.</small>`,b:'Fertigstellen',l:1,to:'account',from:'key'},
account:{n:3,h:'Dein Konto',p:'Damit finden dich andere, und du erreichst sie, egal welchen Anbieter sie nutzen.',b:'Konto erstellen',q:'Ich habe schon eins',l:2,to:'browser'},
provider:{n:3,h:'Anderer Anbieter',p:'Konten gibt es bei vielen Anbietern, auch auf einem eigenen Server.',c:sfield('ssv','Adresse des Anbieters','Etwa example.org oder @anna:example.org',0),b:'Übernehmen',l:2,to:'account',from:'account'},
browser:{n:3,h:'Erstelle dein Konto',p:'',b:'Seite noch einmal öffnen',q:'Abbrechen',l:2,to:'spare',from:'account'},
join:{n:3,h:'Neues Konto',p:'',c:sfield('sun','Benutzername','So finden dich andere.',0)+sfield('spw','Passwort',null),b:'Konto erstellen',l:2,to:'spare',from:'account'},
login:{n:3,h:'Willkommen zurück',p:'',c:sfield('sun','Benutzername',null,0)+sfield('spw','Passwort','Nicht das Passwort von Melrakki.'),b:'Anmelden',q:'Lieber im Browser',l:2,to:'compare',from:'account'},
spare:{n:4,h:'Damit du nichts verlierst',p:'Mit diesem Schlüssel liest du deine alten Nachrichten auch auf einem neuen Gerät.',c:`<ol class="skey shown twelve" aria-label="Wiederherstellungsschlüssel deines Matrix-Kontos">${'EsTc 5ZpK hW2n uQ7e bR9d Lx3V m8Gt fY4a Jc6P oN1s wD5k Tz8h'.split(' ').map(k=>`<li>${k}</li>`).join('')}</ol><small>Machst du es später, bleibt er verschlüsselt auf diesem Gerät. Geht das vorher verloren, sind auch deine Nachrichten weg.</small>`,b:'Ich habe ihn aufbewahrt',q:'Später',l:3,to:''},
compare:{n:4,h:'Sind die Symbole gleich?',p:'Dein anderes Gerät zeigt gerade auch sieben. Vergleiche sie der Reihe nach.',c:`<ul class="ssas">${[['🐧','Pinguin'],['🌙','Mond'],['🌳','Baum'],['🔔','Glocke'],['🐟','Fisch'],['🚀','Rakete'],['☁️','Wolke']].map(x=>`<li><span aria-hidden="true">${x[0]}</span>${x[1]}</li>`).join('')}</ul>`,b:'Sie sind gleich',q:'Sie sind anders',l:3,to:'',look:'curious'},
lock:{h:'Melrakki ist gesperrt',p:'Deine Nachrichten liegen verschlüsselt auf diesem Gerät.',c:sfield('spw','Passwort'),b:'Entsperren',l:4,to:'',asleep:1}};
// Where the account is. Everybody begins at the one that is set, and nobody has to know about it.
let shost='matrix.org';
// The other way of a page. The browser, too, leads on here with a press.
const SWAY={choice:'without',without:'pass',protect:'',account:'login',login:'browser',browser:'account',compare:'login',spare:''};
let sat='',sturn=0,sfirst='',cams={awake:[545,200,455],asleep:[604,480,560]},camT=0;
const DRIFT=spring(TOKENS.springs.drift.damping,TOKENS.springs.drift.response);
// The same rules as PlaceRoom in the app.
function aims(top,left,s){const W=pl2.offsetWidth,H=pl2.offsetHeight;if(wide()){const k=Math.min(left/604,H/657)*(1+s.l*.006),z=Math.min(left/622,H/520),w=W/k,v=W/z;return{awake:[532-.63*left/k+w/2,857-H/k,w],asleep:[600-.594*left/z+v/2,797-.69*H/z,v]}}
 const a=Math.min(W/455,(top-22)/430);let y,x,k;if(a>=.78){k=a;x=545;y=826+(22-top)/k}else{k=Math.max(W/520,Math.min(W/362,top/184));if(top/k<146)k=top/146;x=492;y=402-Math.max(0,Math.min(46/k,(top/k-190)/2))}
 const z=Math.max(.25,Math.min(W/(top>330?560:500),(top-22)/232));return{awake:[x,y,W/k],asleep:[604,Math.min(592,828+(22-top)/z),W/z]}}
const frameCam=()=>{const r=pl2.offsetHeight/pl2.offsetWidth;for(const n in cams){const[x,y,w]=cams[n];$('#'+n).setAttribute('viewBox',`${x-w/2} ${y} ${w} ${w*r}`)}};
// Chrome can go on showing the first frame of a drawing whose view has changed before it was painted.
const anew=()=>{for(const n in cams){const e=$('#'+n);e.style.display='none';e.getBoundingClientRect();e.style.display=''}};
function flyTo(to,now){cancelAnimationFrame(camT);const from=structuredClone(cams),t0=performance.now(),d=now||calm.matches?1:DRIFT.duration,step=t=>{const x=Math.min(1,(t-t0)/d),e=x===1?1:1-(1+x*9.4)*Math.exp(-x*9.4);for(const n in cams)cams[n]=from[n].map((v,i)=>v+(to[n][i]-v)*e);frameCam();if(x<1)camT=requestAnimationFrame(step);else if(now)anew()};camT=requestAnimationFrame(step)}
function settle(now){if(!sat||pl2.hidden)return;const s=START[sat],W=pl2.offsetWidth,H=pl2.offsetHeight,w=wide()?444:W;pl2.classList.toggle('wide',wide());sin.style.width=w+'px';
 const h=Math.min(sin.offsetHeight,H-(wide()?48:60)),left=wide()?W-w-Math.min(56,28+(W-800)/13):0,top=wide()?(H-h)/2:H-h,old=sh.getBoundingClientRect(),box=pl2.getBoundingClientRect();
 sh.style.borderRadius=wide()?'':'var(--r-xxl) var(--r-xxl) 0 0';sh.style.overflowY=sin.offsetHeight>h?'auto':'hidden';Object.assign(sh.style,{left:left+'px',top:top+'px',width:w+'px',height:h+'px'});
 // From what can be seen, so that a change can be turned round at any moment.
 sh.getAnimations().forEach(a=>a.cancel());if(!now&&!calm.matches&&old.width)an(sh,[{left:old.left-box.left+'px',top:old.top-box.top+'px',width:old.width+'px',height:old.height+'px'},{left:left+'px',top:top+'px',width:w+'px',height:h+'px'}]);
 flyTo(aims(top,left,s),now)}
const hides=()=>{const p=$('#spw');return!!p&&p.type==='password'&&p.value!==''&&sat!=='lock'},shy=()=>pl2.classList.toggle('shy',hides());
function say2(t,bad){const n=$('#snote');if(!n)return;n.textContent=t;n.className=bad?'err':'';n.setAttribute('role',bad?'alert':'note');sin.querySelector('.sf:has(#spw,#ssv)')?.classList.toggle('bad',!!bad);settle()}
// Three groups by chance, one of each line, and others after every look at the key. Or all of them in one piece.
let ask=[],putOff=false;
const askFor=()=>ask=[[0,4],[4,5],[9,4]].map(([a,n],i)=>{const free=[...Array(n)].map((_,k)=>a+k).filter(k=>k!==ask[i]);return free[Math.floor(Math.random()*free.length)]});
const groups=()=>{const v=$('#sky').value.replace(/[^0-9a-z]/gi,'').toUpperCase().slice(0,52),all=v.length>12;sin.querySelectorAll('.typed li').forEach((l,i)=>{const n=all?i:ask.indexOf(i),g=n<0?'····':v.slice(n*4,n*4+4);l.textContent=g;l.className=n<0?'off':g.length===4?(g===SKEY[i]?'ok':'no'):v.length>=n*4?'at':''});return v};
function next2(){const p=$('#spw')?.value;
 if(sat==='pass'){if(p.length<8)return say2('Zu kurz: Nimm mindestens 8 Zeichen.',1);sfirst=p}
 if(sat==='again'&&p!==sfirst)return say2('Die beiden stimmen nicht überein.',1);
 if(sat==='copy'){groups();const l=[...sin.querySelectorAll('.typed li')],i=l.findIndex(l=>l.className!=='ok'&&l.className!=='off');if(i>=0)return say2(l[i].className==='no'?`Gruppe ${i+1} ist nicht die gezeigte. Vergleiche sie mit dem, was du aufbewahrt hast.`:`Gruppe ${i+1} fehlt noch.`,1);if(putOff){page2('changing');return void setTimeout(()=>{if(sat==='changing')page2('said')},Z('moment')*2)}}
 if(sat==='provider'){const v=$('#ssv').value.trim();if(!/^(@[^:\s]+:)?[^\s@:]+\.[^\s@]+$/.test(v))return say2('Dieser Server ist nicht erreichbar. Stimmt die Adresse?',1);shost=v.replace(/^@[^:]+:/,'')}
 if(sat==='join'&&(!$('#sun').value.trim()||p.length<8))return say2('Wähle einen Namen und mindestens 8 Zeichen.',1);
 // The provider that is set lets nobody make an account in an app.
 const to=sat==='account'&&shost!=='matrix.org'?'join':START[sat].to;to?page2(to):A.unlock()}
function page2(to,now){const my=++sturn,was=START[sat],s=START[to],still=now||calm.matches||!was,keep=was&&!now;
 const swap=()=>{if(my!==sturn)return;sat=to;if(to==='copy')askFor();if(to==='hello'||to==='protect')putOff=to==='protect';
  const said={browser:`${shost} öffnet dafür eine eigene Seite. Danach geht es in Melrakki von allein weiter.`,copy:`Sieh nach, was du aufbewahrt hast, und tipp die Gruppen ${ask[0]+1}, ${ask[1]+1} und ${ask[2]+1} ab. Oder füg den ganzen Schlüssel ein.`,join:`Dein Konto liegt dann bei ${shost}. Umziehen kann es später nicht.`,login:`Melde dich mit deinem Konto bei ${shost} an.`}[to]??s.p;
  sin.innerHTML=`<h2 tabindex="-1">${s.h}</h2><p>${said}</p>${s.c?`<div class="sbody">${s.c}</div>`:''}${s.b?`<button class="big"${s.to?' id="snext"':' id="unlock"'}><span>${s.b}</span></button>`:''}${s.q?`<button class="swy${to==='account'?' soft':''}">${s.q}</button>`:''}${to==='account'?`<button class="shost" aria-label="Anbieter ${shost}, ändern">${ic('globe',17)}<span>Bei <b>${shost}</b></span><u>Ändern</u></button>`:''}`;
  pl2.classList.toggle('asleep',!!s.asleep);pl2.classList.toggle('done',s.l>3);pl2.style.setProperty('--light',[.1,.2,.34,.5,.7][s.l]);pl2.querySelectorAll('.lane').forEach(l=>l.classList.toggle('on',+l.dataset.n<=s.l));bk2.classList.toggle('on',!!s.from);
  const m=wide(),pose=s.look==='curious'?[-5,0,m?12:0,4]:s.look?[0,0,0,0]:[m?3:0,4,m?14:0,m?6:12];$('#fhead').style.transform=`rotate(${pose[0]}deg) translateY(${pose[1]}px)`;$('#open').style.transform=`translate(${pose[2]}px,${pose[3]}px)`;
  settle(now||!was);if(!still&&s.l>was.l)$('#earl').animate([{rotate:'0deg'},{rotate:'-9deg'},{rotate:'3deg'},{rotate:'0deg'}],{duration:Z('slow'),delay:Z('fast')});
  if(!now&&!calm.matches){[...sin.querySelectorAll('h2,p,.sf,small,.skey,.ssas li,.swy,.shost')].forEach((e,i)=>an(e,[{opacity:0},{opacity:1}],{duration:Z('base-t'),delay:Math.min(i*24,360),easing:'ease-out'}));if(keep&&s.b)an(sin.querySelector('.big span'),[{opacity:0},{opacity:1}],{duration:Z('base-t')});if(was){pl2.classList.add('shy');setTimeout(shy,Z('fast'))}}
  const f=sin.querySelector('input');(f||sin.querySelector('h2')).focus({preventScroll:true});$('#slive').textContent=s.n?`Schritt ${s.n} von 4${f?': '+s.h:''}`:'';
  sin.querySelectorAll('input').forEach(i=>{i.onkeydown=e=>{if(e.key==='Enter'){e.preventDefault();next2()}};i.oninput=()=>{if($('#snote.err'))say2($('#snote').dataset.t);if($('#sky'))groups();shy()}});if($('#sky'))groups();
  sin.querySelector('[data-eye]')?.addEventListener('click',e=>{const p=$('#spw'),on=p.type==='password';p.type=on?'text':'password';e.target.textContent=on?'Verbergen':'Zeigen';e.target.setAttribute('aria-pressed',on);shy();p.focus()});
  const big=sin.querySelector('.big'),cp=sin.querySelector('[data-copy]');if(big)big.onclick=e=>{e.stopPropagation();next2()};if(cp)cp.onclick=e=>{e.stopPropagation();cp.textContent='Kopiert'};const q=sin.querySelector('.swy:not([data-copy])');if(q)q.onclick=e=>{e.stopPropagation();const way=SWAY[to];if(way==='')A.unlock();else if(way)page2(way)};const at=sin.querySelector('.shost');if(at)at.onclick=e=>{e.stopPropagation();page2('provider')}};
 if(still)return swap();[...sin.querySelectorAll('h2,p,.sbody,.swy,.shost,.big span')].forEach(e=>e.animate([{opacity:1},{opacity:0}],{duration:Z('fast'),fill:'forwards'}));setTimeout(swap,Z('fast'))}
const back2=()=>{const f=putOff&&sat==='pass'?'protect':START[sat]?.from;if(f)page2(f)};bk2.onclick=e=>{e.stopPropagation();back2()};pl2.addEventListener('keydown',e=>{if(e.key==='Escape'){e.stopPropagation();back2()}});
// While the sheet becomes the list, the chats can be used already.
function isLocked(){return !pl2.hidden&&!pl2.inert}
A.start=()=>{pl2.inert=false;pl2.hidden=false;sat='';page2('hello',true)};
const lockAll=A.lock;
A.lock=from=>{lockAll(from);document.querySelectorAll('dialog[open]').forEach(d=>d.close());pl2.inert=false;pl2.hidden=false;sat='';page2('lock',true);if(calm.matches)return;const side=wide()?$('#side').getBoundingClientRect():null,b=sh.getBoundingClientRect();an(sh,[side?{left:side.left+'px',top:side.top+'px',width:side.width+'px',height:side.height+'px'}:{top:0,height:innerHeight+'px'},{left:b.left+'px',top:b.top+'px',width:b.width+'px',height:b.height+'px'}])};
// The sheet becomes the list. After the first start the landscape stands alone for a moment on a phone.
A.unlock=()=>{if(!isLocked())return;const s=START[sat],first=!s.asleep,end=()=>{pl2.hidden=true;sat='';sin.innerHTML=''};sturn++;if(calm.matches)return end();pl2.inert=true;
 pl2.classList.remove('asleep','shy');pl2.classList.add('done');pl2.style.setProperty('--light',1);pl2.querySelectorAll('.lane').forEach(l=>l.classList.add('on'));[...sin.children].forEach(e=>e.animate([{opacity:1},{opacity:0}],{duration:Z('fast'),fill:'forwards'}));
 const b=sh.getBoundingClientRect(),r=wide()?$('#side').getBoundingClientRect():{left:0,top:0,width:innerWidth,height:innerHeight},to={left:r.left+'px',top:r.top+'px',width:r.width+'px',height:r.height+'px'},here={left:b.left+'px',top:b.top+'px',width:b.width+'px',height:b.height+'px'};
 const grow=(from)=>{an(sh,[from,to],{fill:'both'}).onfinish=()=>{const o=pl2.animate([{opacity:1},{opacity:0}],{duration:Z('base-t')});o.onfinish=()=>{end();sh.getAnimations().forEach(a=>a.cancel())}}};
 if(first&&!wide()){flyTo(aims(innerHeight*.74,0,{l:4}));an(sh,[here,{...here,top:innerHeight+40+'px'}],{fill:'both'}).onfinish=()=>setTimeout(()=>grow({...to,top:innerHeight+'px'}),Z('moment')/2)}else grow(here)};
{let st='';for(let i=0;i<260;i++)st+=`<circle cx="${(i*197.3)%3600-1200}" cy="${(i*83.7)%1340-900}" r="${(1+(i*7%5)*.35).toFixed(2)}" opacity="${(.3+(i*3%7)*.1).toFixed(2)}"/>`;pl2.querySelectorAll('.stars').forEach(g=>g.innerHTML=st);
let cu='';for(let i=-100;i<246;i++){const w=Math.sin(i*.062)*70+Math.sin(i*.021+1)*60,h=230+Math.sin(i*.33)*46+Math.sin(i*.9)*34;cu+=`<rect x="${(-150+i*10.4).toFixed(1)}" y="${(330+w-h).toFixed(1)}" width="10.8" height="${h.toFixed(1)}" fill="url(#ray)" opacity="${Math.min(1,.42+.4*Math.abs(Math.sin(i*.19))+.12*Math.sin(i*1.3)).toFixed(2)}"/>`}$('#curtain').innerHTML=cu}
new ResizeObserver(()=>settle(true)).observe(pl2);
// Where the protection was put off.
A.protect=()=>{pl2.inert=false;pl2.hidden=false;sat='';page2('protect',true)};
if(/^(start|sperre|schutz)$/.test(h))A[{start:'start',sperre:'lock',schutz:'protect'}[h]]();
