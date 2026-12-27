// SPDX-License-Identifier: AGPL-3.0-or-later
// Sending later: a long press or the right button on the arrow opens a menu, one press chooses a time and a second one confirms it. What waits stands on one line above the field, which opens the list.
const wait={},pad=n=>String(n).padStart(2,'0'),clockOf=d=>pad(d.getHours())+':'+pad(d.getMinutes()),dated=d=>d.toLocaleDateString('de',{weekday:'short',day:'numeric',month:'short'})+', '+clockOf(d);
const dayOf=d=>{const n=new Date,k=Math.round((new Date(d).setHours(0,0,0,0)-n.setHours(0,0,0,0))/864e5);return k===0?'heute':k===1?'morgen':k<7?d.toLocaleDateString('de',{weekday:'long'}):d.toLocaleDateString('de',{weekday:'short',day:'numeric',month:'short'})},whenOf=d=>dayOf(d)+', '+clockOf(d);
// None of them is over, and none is there twice.
function moments(n=new Date){const at=(d,h)=>new Date(n.getFullYear(),n.getMonth(),n.getDate()+d,h);return[['Heute früh',at(0,9)],['Heute Abend',at(0,18)],['Morgen früh',at(1,9)],['Montag früh',at((8-n.getDay())%7||7,9)]].filter(([,d],i,L)=>d-n>6e4&&L.findIndex(x=>+x[1]===+d)===i).slice(0,3)}
root.insertAdjacentHTML('beforeend',`<div id="lm" class="glass" role="menu" hidden><button role="menuitem" data-a="later">Nachricht planen${ic('clock',20)}</button></div>
<dialog id="dlater" aria-label="Später senden"><div class="dh"><h2>Später senden</h2><button class="ib" data-a="close" aria-label="Schließen">${ic('x',20)}</button></div><p class="mut" id="lto"></p><div id="lopt" role="radiogroup" aria-label="Wann?"></div><p class="mut">Dein Server sendet sie, auch wenn alle deine Geräte aus sind.</p><button class="pri" id="lgo" data-a="plan" disabled>Nachricht planen</button></dialog>
<dialog id="dwait" aria-label="Geplante Nachrichten"><div class="dh"><h2>Geplante Nachrichten</h2><button class="ib" data-a="close" aria-label="Schließen">${ic('x',20)}</button></div><div id="lwait"></div></dialog>`);
const lmenu=$('#lm');let chosen=null;
function planned(){const L=wait[s.cur]||[];$('#sch')?.remove();if(L.length)bx.insertAdjacentHTML('beforeend',`<button id="sch" data-a="waiting">${ic('clock',18)}<span>${L.length>1?L.length+' geplant, die nächste für ':'Geplant für '}${whenOf(L[0].at)}</span></button>`);bars()}
// The text comes back behind what was typed meanwhile.
function returned(k,x){wait[k]=wait[k].filter(y=>y!==x);if(s.cur===k){const d=$('#draft');d.value=[d.value,x.text].filter(Boolean).join(' ');d.focus()}else D[k].draft=[D[k].draft,x.text].filter(Boolean).join(' ');planned()}
const menuAt=e=>{e.preventDefault();if(!$('#draft').value.trim()||s.edit)return;const r=$('#send').getBoundingClientRect();lmenu.hidden=false;lmenu.style.right=innerWidth-r.right+'px';lmenu.style.bottom=innerHeight-r.top+6+'px';lmenu.firstElementChild.focus()};
const shutMenu=()=>{lmenu.hidden=true};
$('#send').addEventListener('contextmenu',menuAt);
A.later=()=>{shutMenu();if(!$('#draft').value.trim())return;chosen=null;$('#lto').textContent='An '+cur().name;$('#lopt').innerHTML=moments().map(([n,d])=>`<button role="radio" aria-checked="false" data-a="moment" data-at="${+d}"><i></i><span><b>${n}</b>${dated(d)}</span></button>`).join('');$('#lgo').disabled=true;$('#lgo').textContent='Nachricht planen';$('#dlater').showModal();$('#lopt button').focus()};
A.moment=b=>{chosen=new Date(+b.dataset.at);$('#lopt').querySelectorAll('button').forEach(x=>x.setAttribute('aria-checked',x===b));$('#lgo').disabled=false;$('#lgo').textContent=`Für ${whenOf(chosen)} planen`};
A.plan=()=>{if(!chosen||chosen<new Date)return;const k=s.cur,x={text:$('#draft').value.trim(),at:chosen};chosen=null;$('#dlater').close();(wait[k]??=[]).push(x);wait[k].sort((a,b)=>a.at-b.at);$('#draft').value='';quote(null);planned();toast('Geplant für '+whenOf(x.at),['Rückgängig',()=>returned(k,x)]);$('#draft').focus()};
A.waiting=()=>{$('#lwait').innerHTML=(wait[s.cur]||[]).map((x,i)=>`<div class="lw"><p><b>${whenOf(x.at)}</b>${esc(x.text)}</p><button class="sec" data-a="unplan" data-v="${i}">Zurücknehmen</button></div>`).join('')||'<p class="mut">Es wartet nichts.</p>';if(!$('#dwait').open)$('#dwait').showModal()};
A.unplan=b=>{returned(s.cur,wait[s.cur][+b.dataset.v]);A.waiting()};
document.addEventListener('pointerdown',e=>{if(!lmenu.hidden&&!lmenu.contains(e.target))shutMenu()},true);
document.addEventListener('keydown',e=>{if(e.key==='Escape'&&!lmenu.hidden){e.stopPropagation();e.preventDefault();shutMenu();$('#draft').focus()}},true);
{const plain=go;go=k=>{plain(k);planned()}}
KEYS.push(...[['later','Nachricht planen','mod+shift+Enter',()=>A.later()],['waiting','Geplante Nachrichten','mod+shift+D',()=>A.waiting()]].map(([id,n,k,run])=>({g:'Unterhaltung',id,n,def:k,k,run})));
