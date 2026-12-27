// SPDX-License-Identifier: AGPL-3.0-or-later

/* The livelier list: the northern lights wander slowly, rest after a while and with reduced motion, and the layer behind the fixed elements follows their real height. */
{const side=$('#side'),bar=$('#bar'),el=(t,c)=>{const e=document.createElement(t);e.className=c;e.setAttribute('aria-hidden','true');return e},layer=()=>{const e=el('div','edge');e.innerHTML='<i></i><i></i>';return e};
const sky=el('canvas','');sky.id='lights';sky.width=78;sky.height=164;side.prepend(sky);
$('#sl').before(layer(),el('i','fill'));$('#scroll').after(layer());
const look=bar.querySelector('[data-a=look]');bar.querySelector('h1 svg').outerHTML=FOX;look.className='ib quiet';side.append(look);
const me=document.createElement('button');me.className='ib me';me.setAttribute('aria-label','Konto');me.innerHTML=av({ini:'AK',c:['#8fd0e8','#2f87b0'],nets:['']},44,0);bar.append(me);
const fit=()=>{const last=getComputedStyle($('#seg')).display==='none'||!$('#seg').offsetHeight?bar:$('#seg'),a=side.getBoundingClientRect(),h=$('#head').getBoundingClientRect(),w=$('#who').getBoundingClientRect();
 side.style.setProperty('--top',last.getBoundingClientRect().bottom-a.top+'px');if(w.height)$('#main').style.setProperty('--top',w.bottom-$('#main').getBoundingClientRect().top+'px')};
new ResizeObserver(fit).observe(bar);new ResizeObserver(fit).observe($('#seg'));new ResizeObserver(fit).observe($('#who'));addEventListener('resize',fit);fit();
const A2=TOKENS.aurora,x=sky.getContext('2d'),rgb=h=>[1,3,5].map(i=>parseInt(h.slice(i,i+2),16));let t=6,idle=0,then=0;
const paint=()=>{const m=root.dataset.mode,W=78,H=164,p=A2['strength-'+m];sky.dataset.t=t.toFixed(1);x.clearRect(0,0,W,H);
 for(const [n,y0,h,sp,from,k] of [[1,62,58,.1,0,1],[2,118,62,-.07,2.4,.72]]){const top=rgb(A2[m]['head-'+n]),foot=rgb(A2[m]['foot-'+n]);
 for(let i=0;i<W;i++){const w=.5+.5*Math.sin(i*.13+t*sp*4+from)*Math.sin(i*.041-t*sp*2.2+from*2),y=y0+9*Math.sin(i*.062+t*sp*2+from)+5*Math.sin(i*.021-t*sp),hh=h*(.55+.45*w),a=p*k*(.22+.78*w),l=x.createLinearGradient(0,y-hh,0,y+7);
 l.addColorStop(0,`rgba(${top},0)`);l.addColorStop(.55,`rgba(${top},${a*.45})`);l.addColorStop(.88,`rgba(${foot},${a})`);l.addColorStop(1,`rgba(${foot},0)`);x.fillStyle=l;x.fillRect(i,y-hh,1,hh+7)}}};
paint();new MutationObserver(paint).observe(root,{attributes:true,attributeFilter:['data-mode']});
const Q=TOKENS.durations;addEventListener('pointerdown',()=>idle=0,true);addEventListener('pointermove',()=>idle=0,true);
setInterval(()=>{if(calm.matches||document.hidden||idle>=Q.rest)return;idle+=Q.wander;t+=Q.wander*Math.min(1,Math.max(0,(Q.rest-idle)/Q.settle));paint()},Q.wander*1000)}
