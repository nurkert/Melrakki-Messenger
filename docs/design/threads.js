// SPDX-License-Identifier: AGPL-3.0-or-later
// All threads of a conversation, the newest answer first. One press shows a thread alone. Those that are far back, which the app loads whole, are only there.
root.insertAdjacentHTML('beforeend',`<dialog id="dthreads" aria-label="Threads dieser Unterhaltung"><div class="dh"><h2>Threads dieser Unterhaltung</h2><button class="ib" data-a="close" aria-label="Schließen">${ic('x',20)}</button></div><div id="lthreads"></div></dialog>`);
const inThread=id=>cur().m.filter(m=>m.ln===id),firstOf=id=>cur().m.find(m=>m.root===id);
A.threads=()=>{const T=targets(),L=lanes().map(l=>({t:l,i:T.findIndex(t=>t.id===l.id),all:inThread(l.id),first:firstOf(l.id)})).filter(x=>x.first&&x.all.length).reverse();
 $('#lthreads').innerHTML=L.map(({t,i,all,first})=>{const who=[...new Set([first,...all].map(m=>m.me?'Du':m.who))].join(', '),n=all.length;return`<button class="lt" data-a="tthread" data-v="${t.id}"><b>${esc(first.text)}</b><span>${[t.unread&&t.unread+' ungelesen',n+(n>1?' Antworten':' Antwort'),i<0&&'beendet',who].filter(Boolean).join(' · ')}</span></button>`}).join('')||'<p class="mut">Hier gibt es noch keine Threads.</p>';$('#dthreads').showModal()};
A.tthread=b=>{$('#dthreads').close();const i=targets().findIndex(t=>t.id===b.dataset.v);if(i>=0)s.via=i;hide(alone(b.dataset.v));$('#draft').focus()};
KEYS.push({g:'Unterhaltung',id:'threads',n:'Threads dieser Unterhaltung',def:'alt+shift+L',k:'alt+shift+L',run:()=>A.threads()});
