// SPDX-License-Identifier: AGPL-3.0-or-later

/* Showing single lanes: look at one, show only one, hide some. A view of the open chat, not a setting.
   s.hide: ids of the hidden lanes. s.home: where the messages stood before the first one was hidden. */
const lbar=document.createElement('section'),lanemenu=document.createElement('div');
lbar.id='lbar';lbar.hidden=true;$('#who').after(lbar);lanemenu.id='lanemenu';lanemenu.hidden=true;lanemenu.setAttribute('role','menu');root.append(lanemenu);
const realLanes=()=>targets().filter(t=>!t.empty),only=()=>{const S=realLanes().filter(t=>!s.hide.has(t.id));return s.hide.size&&S.length===1?S[0]:null};
// Where the messages stand, by what is written in them.
const spots=()=>{const L=[...document.querySelectorAll('#msgs>.ln')];return new Map(shown.filter(m=>!m.day).map((m,i)=>[m,body(L[i]).getBoundingClientRect()]))};
function laneBar(){const one=only(),n=lanes().filter(l=>s.hide.has(l.id)),u=targets().filter(t=>s.hide.has(t.id)).reduce((a,t)=>a+(t.unread||0),0),many=`${n.length} ausgeblendet`;lbar.hidden=!s.hide.size;if(lbar.hidden)return;
 lbar.innerHTML=`<i style="--n:${one?one.color:'var(--mut)'}">${one?V.icon(one):ic('eyeoff',14)}</i><p><b>${one?'Nur '+esc(one.label):many}</b>${[u&&u+' ungelesen',one&&many].filter(Boolean).map((x,i)=>`${i?' · ':''}${x}`).join('')?`<span>${[u&&u+' ungelesen',one&&many].filter(Boolean).join(' · ')}</span>`:''}</p><button data-a="lall" title="Alt+0">Alle zeigen</button>`}
// Whoever reads keeps the place of the message in the middle; without scrolling, showing all leads back to exactly the same one.
function hide(next){const sc=$('#scroll'),end=sc.scrollTop+sc.clientHeight>=sc.scrollHeight-2,mid=sc.getBoundingClientRect(),y=(mid.top+mid.bottom)/2,before=spots(),was=s.hide;
 if(!was.size)s.home={top:sc.scrollTop,end};
 s.hide=next;s.look=null;thread(1);wire();
 const still=s.home&&s.home.now===undefined||s.home&&s.home.now===was&&!s.home.moved;
 if(!next.size&&still&&s.home){sc.scrollTop=s.home.end?sc.scrollHeight:s.home.top;s.home=null}
 else if(end)sc.scrollTop=sc.scrollHeight;
 else{const after=spots(),held=[...before].filter(([m])=>after.has(m)).sort((a,b)=>Math.abs(a[1].top-y)-Math.abs(b[1].top-y))[0];if(held)sc.scrollTop+=after.get(held[0]).top-held[1].top}
 if(s.home)s.home.now=next;s.quiet=sc.scrollTop;laneBar()}
$('#scroll').addEventListener('scroll',()=>{if(s.home&&Math.abs($('#scroll').scrollTop-s.quiet)>1)s.home.moved=true},{passive:true});
const alone=id=>new Set(lanes().map(l=>l.id).filter(x=>x!==id));
// Hides or shows one. One always stays, and so does the one that something is written for.
function flip(id){const h=new Set(s.hide),T=targets();if(!h.delete(id)){h.add(id);if(T.every(t=>t.empty||h.has(t.id)))return toast('Was als Letztes zu sehen ist, bleibt.');
  if(tgt().id===id){if($('#draft').value.trim())return toast('Im Feld steht noch etwas dafür. Sende es oder lösche es zuerst.');s.via=Math.max(0,T.findIndex(t=>!h.has(t.id)))}}
 hide(h)}
// A tab was chosen: the selected one again shows only its lane, and once more all of them.
function chosenLane(T,i){const one=only(),again=i===(s.via||0)&&!T.empty;s.via=i;
 if(again)hide(s.hide.size&&one?new Set():lanes().length>1?alone(T.id):new Set());
 else if(T.empty)thread(1);
 else if(one)hide(alone(T.id));
 else if(s.hide.has(T.id))flip(T.id);else thread(1)}
A.lall=()=>hide(new Set());
A.lwrite=b=>pick(+b.dataset.v);A.lonly=b=>{s.via=+b.dataset.v;hide(alone(targets()[s.via].id))};A.lflip=b=>flip(targets()[+b.dataset.v].id);
function openMenu(b){const i=+b.dataset.v,T=targets()[i];if(!T||T.empty||realLanes().length<2)return;const one=only(),off=s.hide.has(T.id),e=(a,n,k)=>`<button role="menuitem" data-a="${a}" data-v="${i}">${n}${ic(k,17)}</button>`;
 lanemenu.innerHTML=(one?.id===T.id?'':e('lonly','Nur das zeigen','laneonly')+e('lflip',off?'Einblenden':'Ausblenden',off?'eye':'eyeoff'))+(s.hide.size?e('lall','Alle zeigen','eye'):'')+e('threads','Alle Threads','info');
 lanemenu.hidden=false;const r=b.getBoundingClientRect(),w=root.getBoundingClientRect();lanemenu.style.left=Math.max(8,Math.min(r.left-w.left,w.width-lanemenu.offsetWidth-8))+'px';lanemenu.style.top=r.top-w.top-lanemenu.offsetHeight-8+'px';lanemenu.querySelector('button').focus()}
const shutLaneMenu=()=>{lanemenu.hidden=true};
document.addEventListener('click',shutLaneMenu);
document.addEventListener('keydown',e=>{if(e.key==='Escape'&&!lanemenu.hidden){shutLaneMenu();e.preventDefault();e.stopPropagation()}},true);
// The look: a pointer that rests, or a finger that stays. After longer it is the menu.
let lookT=0,heldT=0;
const looking=id=>{if(s.look===id)return;s.look=id;V.dim()},tabOf=e=>e.target.closest?.('#tabs button[data-ln]'),canLook=b=>b&&LN.length>1&&!s.hide.has(b.dataset.ln);
const noLook=()=>{clearTimeout(lookT);clearTimeout(heldT);looking(null)};
root.addEventListener('pointerover',e=>{const b=tabOf(e);if(e.pointerType!=='mouse')return;noLook();if(canLook(b))lookT=setTimeout(()=>looking(b.dataset.ln),Z('look'))});
root.addEventListener('pointerdown',e=>{const b=tabOf(e);noLook();if(!b||e.pointerType==='mouse')return;lookT=setTimeout(()=>canLook(b)&&looking(b.dataset.ln),Z('look'));heldT=setTimeout(()=>{noLook();openMenu(b)},Z('held'))});
for(const n of['pointerup','pointercancel'])root.addEventListener(n,noLook);
document.addEventListener('keydown',noLook);
root.addEventListener('contextmenu',e=>{const b=tabOf(e);if(!b)return;e.preventDefault();noLook();openMenu(b)});
{const plain=go;go=k=>{plain(k);s.home=null;laneBar()}}
