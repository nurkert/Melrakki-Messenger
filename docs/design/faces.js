// SPDX-License-Identifier: AGPL-3.0-or-later

/* The part of a picture that stands for somebody: dragged, zoomed, moved by keys. */
root.insertAdjacentHTML('beforeend',`<dialog id="dface" aria-label="Ausschnitt wählen"><div class="dh"><h2>Ausschnitt wählen</h2><button class="ib" data-a="close" aria-label="Schließen">${ic('x',20)}</button></div>
<div id="cut" tabindex="0" role="slider" aria-label="Ausschnitt des Bildes" aria-valuemin="100" aria-valuemax="600">${scene(0)}<i></i></div>
<p class="mut">Gezeigt wird, was im Kreis liegt. Ort, Gerät und Urheber werden entfernt.</p><button class="pri" data-a="face">Bild verwenden</button></dialog>`);
const cut=$('#cut');let cz=1,cx=0,cy=0,cp=null;
/* From -1 to 1: how far the middle is from that of the picture, as far as the circle stays inside. */
const drawCut=()=>{const m=(cz-1)*130,l=v=>Math.max(-m,Math.min(m,v));cx=l(cx);cy=l(cy);cut.firstElementChild.style.transform=`translate(${cx}px,${cy}px) scale(${cz})`;const p=Math.round(cz*100);cut.setAttribute('aria-valuenow',p);cut.setAttribute('aria-valuetext',p+' Prozent')};
const zoomCut=z=>{const n=Math.max(1,Math.min(6,z));cx*=n/cz;cy*=n/cz;cz=n;drawCut()};
cut.addEventListener('pointerdown',e=>{cp=[e.clientX-cx,e.clientY-cy];cut.setPointerCapture(e.pointerId)});
cut.addEventListener('pointermove',e=>{if(cp){cx=e.clientX-cp[0];cy=e.clientY-cp[1];drawCut()}});
cut.addEventListener('pointerup',()=>cp=null);cut.addEventListener('pointercancel',()=>cp=null);
cut.addEventListener('wheel',e=>{e.preventDefault();zoomCut(cz*Math.exp(-e.deltaY/300))},{passive:false});
cut.addEventListener('keydown',e=>{const d={ArrowLeft:[1,0],ArrowRight:[-1,0],ArrowUp:[0,1],ArrowDown:[0,-1]}[e.key];if(d){cx+=d[0]*22;cy+=d[1]*22;drawCut()}else if(e.key==='+')zoomCut(cz*1.2);else if(e.key==='-')zoomCut(cz/1.2);else return;e.preventDefault();e.stopPropagation()});
A.face=()=>{$('#dface').close();toast('Das Bild ist geändert.',['Rückgängig',()=>{}])};
const openCut=()=>{cz=1;cx=cy=0;drawCut();$('#dface').showModal();cut.focus()};
if(location.hash.slice(1)==='ausschnitt')openCut();
