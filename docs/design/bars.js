// SPDX-License-Identifier: AGPL-3.0-or-later
// Around the field: of what stands above it only the first is shown, a button says what waits behind it, and Esc lets go of one thing at a time.
const bx=document.createElement('div');bx.id='bars';$('#cmp').prepend(bx);
const bmore=document.createElement('button');bmore.id='bmore';bmore.className='glass';bmore.dataset.a='bars';
let bopen=false,bseen=null;const notes={};// what a chat has to say, by name: changed identity, not everyone reads along
// In the order of BarRank in the app. The rest of its ranks is only there.
const BR=[['svn0',()=>'Der Dienst ist getrennt'],['nid',()=>`${cur().name} hat eine neue Identität`],['qt',()=>$('#qt b').textContent],['recu',()=>'Sprachnachricht, noch nicht gesendet'],['odr',()=>'Von deinem Text gibt es eine zweite Fassung'],['nre',()=>'Nicht alle können mitlesen'],['sch',()=>'Geplante Nachrichten']];
let other='';// what another device wrote into the same field
const noteOf=(id,h)=>`<div id="${id}" class="glass bnote">${ic(id==='nid'?'warning':'lock',20)}<p role="status">${h}</p><button class="sec" data-a="bok" data-v="${id}">${id==='nid'?'Prüfen':'Verstanden'}</button>${id==='nre'?'<button class="sec" data-a="nshow">Anzeigen</button>':''}</div>`;
function bars(){
 if(!other||s.cur!==other.k)$('#odr')?.remove();else{if(!$('#odr'))bx.insertAdjacentHTML('beforeend',`<div id="odr" class="glass bnote">${ic('devices',20)}<p role="status"><b>Von deinem Text gibt es eine zweite Fassung</b> <span></span></p><button class="sec" data-a="osw">Tauschen</button><button class="sec" data-a="odel">Löschen</button></div>`);const e=$('#odr span');if(e.textContent!==other.t)e.textContent=other.t}
 for(const id of['nid','nre'])if(!notes[s.cur]?.includes(id))$('#'+id)?.remove();else if(!$('#'+id))bx.insertAdjacentHTML('beforeend',noteOf(id,id==='nid'?`<b>${esc(cur().name)} hat eine neue Identität</b> Bis du das geprüft hast, wird nichts gesendet.`:'<b>Eine Person hat kein Gerät zum Mitlesen</b> Mira'));
 for(const id of['svn0','qt','recu']){const e=$('#'+id);if(e&&e.parentNode!==bx)bx.append(e)}
 const L=BR.map(([id,n])=>({id,n,e:$('#'+id)})).filter(x=>x.e&&!x.e.hidden),ids=L.map(x=>x.id);
 // Nobody looks for what they have just begun.
 if(bseen&&['qt','recu'].some(id=>ids.indexOf(id)>0&&!bseen.includes(id)))bopen=true;if(L.length<2)bopen=false;bseen=ids;
 const want=L.map(x=>x.e).reverse();if(L.length>1)want.push(bmore);else bmore.remove();
 const now=[...bx.children].filter(e=>want.includes(e));if(now.length!==want.length||now.some((e,i)=>e!==want[i]))want.forEach(e=>bx.append(e));
 L.forEach((x,i)=>{x.e.classList.toggle('bwait',i>0&&!bopen);x.e.classList.toggle('bfirst',i===0)});
 const n=L.length-1,say=`Noch ${n} über dem Feld: ${L.slice(1).map(x=>x.n()).join('; ')}`;
 if(n>0){const h=`<span>${L.slice(1).some(x=>['svn0','nid','recu'].includes(x.id))?ic('warning',16):''}+${n}</span><span>${ic('down',18)}</span>`;if(bmore.dataset.h!==h){bmore.innerHTML=h;bmore.dataset.h=h}bmore.setAttribute('aria-expanded',bopen);bmore.setAttribute('aria-label',bopen?'Weniger':say);bmore.title=bopen?'Weniger':say}
 // A warning stops sending, and the answer keeps its place behind it.
 $('#send').disabled=ids.includes('nid')||ids.includes('svn0');
 const sc=$('#scroll'),end=sc.scrollHeight-sc.scrollTop-sc.clientHeight<40;footSize();if(end)sc.scrollTop=1e6;
}
new MutationObserver(bars).observe($('#cmp'),{childList:true,subtree:true,attributes:true,attributeFilter:['hidden']});
A.bars=()=>{const old=[...bx.children].filter(e=>e.offsetParent);bopen=!bopen;bars();if(bopen&&!calm.matches)[...bx.children].filter(e=>!old.includes(e)).forEach(e=>an(e,[{opacity:0,transform:'translateY(14px)'},{opacity:1,transform:'none'}]))};
// Twice gives back the first state. In the app, Löschen shows all of the text first.
A.osw=()=>{const f=$('#draft'),t=f.value.trim();f.value=other.t;other=t?{k:s.cur,t}:'';bars();f.dispatchEvent(new Event('input',{bubbles:true}));f.focus()};A.odel=()=>{other='';bars();$('#draft').focus()};
// Who cannot read along, by reason. A row has a button only where it helps.
root.insertAdjacentHTML('beforeend',`<dialog id="dnre" aria-label="Nicht alle können mitlesen"><div class="dh"><h2>Nicht alle können mitlesen</h2><button class="ib" data-a="close" aria-label="Schließen">${ic('x',20)}</button></div><p>Deine Nachrichten lassen sich nur auf bestätigten Geräten lesen.</p><section aria-label="Kein Gerät"><h3>Kein Gerät</h3><p class="mut">Diese Person hat kein Gerät, das verschlüsselte Nachrichten lesen kann. Was du jetzt schreibst, bleibt für sie verschlossen. Sie muss sich mit einer App anmelden, die das kann.</p><div class="per"><strong>Mira</strong></div></section></dialog>`);
A.nshow=()=>$('#dnre').showModal();
A.bok=b=>{notes[s.cur]=notes[s.cur].filter(id=>id!==b.dataset.v);bars();$('#draft').focus()};
{const plain=go;go=k=>{bopen=false;bseen=null;plain(k);bseen=null;bars()}}
document.addEventListener('keydown',e=>{if(e.key!=='Escape'||s.panel||document.querySelector('dialog[open]')||!rm.hidden||!vw.hidden||isLocked()||e.target.closest('#q,#fb'))return;
 if(bopen)A.bars();else if($('#qt').classList.contains('bfirst')&&!$('#qt').hidden)A.qx();else if(!fb.hidden)return;else if(s.hide.size)hide(new Set());else return;
 e.preventDefault();e.stopPropagation();$('#draft').focus()},true);
KEYS.push(...[['bars','Alles über dem Feld zeigen','alt+shift+H',()=>bx.contains(bmore)&&A.bars()]].map(([id,n,k,run])=>({g:'Nachricht',id,n,def:k,k,run})));
if(location.hash.slice(1)==='hinweise'){notes[s.cur]=['nid','nre'];bars();quote(cur().m.find(m=>!m.me&&m.text));bseen=null}
if(location.hash.slice(1)==='fassung'){$('#draft').value='Ich bringe unseres mit';other={k:s.cur,t:'Ich kann unseres mitbringen, der hat aber nur sechs Pfännchen. Jemand müsste einen zweiten dabeihaben.'};bars();bseen=null}
