// SPDX-License-Identifier: AGPL-3.0-or-later

/* Chats that stay at the top of the list: kept and moved by keys, with undo. Dragging, the menu and the swipe are only in the app. */
const tops=()=>Object.keys(D).filter(k=>D[k].pin).sort((a,b)=>D[a].pin-D[b].pin),setTops=o=>move(()=>{for(const x of Object.values(D))delete x.pin;o.forEach((k,i)=>D[k].pin=i+1);list()});
const keepTop=()=>{const o=tops(),k=s.cur,has=o.includes(k);if(!has&&o.length>8)return toast('Höchstens 9 Unterhaltungen bleiben oben',['OK',()=>{}]);setTops(has?o.filter(x=>x!==k):[...o,k]);toast(has?'Nicht mehr oben':'Bleibt oben',['Rückgängig',()=>setTops(o)])};
const moveTop=d=>{const o=tops(),k=s.cur,i=o.indexOf(k),j=i+d;if(i<0||j<0||j>=o.length)return;const n=o.filter(x=>x!==k);n.splice(j,0,k);setTops(n);toast(`Platz ${j+1} von ${n.length}`,['Rückgängig',()=>setTops(o)])};
