# SPDX-License-Identifier: AGPL-3.0-or-later
N={'fluss':('Melrakki Fluss','light','Reine Flächen, Glas nur an schwebenden Bedienelementen. Eine farbige Linie zeigt den Dienst und verzweigt sich wie ein Git-Graph, wenn eine Mail dazukommt.')}
r=lambda f:open(f).read()
import sys,os;O=sys.argv[1] if len(sys.argv)>1 else '.'
import json,scenes
T=json.load(open('tokens.json'));g=T['type'];v=lambda d:';'.join(f'--{k}:{x}' for k,x in d.items())
TOK='#app{--f:'+g['family']+';--ts:1;--rs:1;--dn:1;'+';'.join(f'--t-{k}:calc({x}px*var(--ts))' for k,x in g['sizes'].items())+';'+';'.join(f'--r-{k}:'+(f'{x}px' if k=='full' else f'calc({x}px*var(--rs))') for k,x in T['radii'].items())+';'+';'.join(f'--{k}:{x}s' for k,x in T['durations'].items())+';'+v(T['light'])+'}\n#app[data-mode=dark]{'+v(T['dark'])+'}\n'
s=lambda n,m:';'.join(f'--{n}-{k}:{x}' for k,x in T[n][m].items() if k[0]!='$')
TOK+=''.join('#app'+q+'{'+s('scene',m)+';'+s('sky',m)+'}\n' for q,m in (('','light'),('[data-mode=dark]','dark')))
TOK+=''.join(f"#app[data-mode={m}] #side{{{v(T['over'][m])}}}\n#app[data-mode={m}]{{--veil-edge:{T['edge']['veil-'+m]};{v({f'ring-{i+1}':c for i,c in enumerate(T['aurora']['ring-'+m])})}}}\n" for m in ('light','dark'))+'#app{'+v({'edge-'+k:x for k,x in T['edge'].items() if k[0]!='$'})+'}\n'
for k,(t,m,d) in N.items():
  for sfx,mode,hh in [('',m,None)]+[(f'-{a}-{b}',a,b) for a in('dark','light') for b in('','bestellungen','gruppe','liste','mail','vorschlag','hinweise','fassung','ausschnitt','start','see')]:
    a=r('app.js').rstrip();a=a[:-1]+r('calm.js')+r('motion.js')+r('reactions.js')+r('pictures.js')+r('appearance.js')+r('search.js')+r('keys.js')+r('lanes.js')+r('pins.js')+r('voice.js')+r('services-text.js')+r('services.js')+r('bars.js')+r('later.js')+r('threads.js')+r('faces.js')+r('start.js')+r('lively.js')+r('actions.js')+'}'
    if hh is not None: a=a.replace('location.hash.slice(1)',f"'{hh}'").replace('document.documentElement.dataset.theme||','')
    open(O+'/'+('t-' if sfx else '')+k+sfx+'.html','w').write(f'''<!DOCTYPE html>
<html lang="de"><head><meta charset="utf-8"><title>{t}</title>
<meta name="claude:search" content="Klickbarer Entwurf der Messenger-App Melrakki, die Chats und E-Mail vereint. {d} Die Linie fließt bis ins Eingabefeld. Mit Sprachnachrichten, Fotoalben, Umfragen, Mails und Bestellkarten.">
<meta name="viewport" content="width=device-width,initial-scale=1">
<style>
{TOK}{r('app.css')}{r('voice.css')}{r('services.css')}{r('bars.css')}{r('lanes.css')}{r('later.css')}{r('threads.css')}{r('faces.css')}{r('start.css')}{r('lively.css')}{r('calm.css')}{r('actions.css')}</style></head><body>
{r('body.html').replace('<!--SCENES-->',scenes.render())}<script>addEventListener('load',()=>{{const l=document.createElement('link');l.rel='stylesheet';l.href='https://fonts.googleapis.com/css2?family=Inter:opsz,wght@14..32,400..750&display=swap';document.head.append(l)}})</script><script>const ICONS={r('icons.json')};const TOKENS={json.dumps({'durations':T['durations'],'springs':T['springs'],'aurora':T['aurora'],'avatars':T['avatars']})};const FOX={json.dumps(scenes.head())};
{r('graph.js').replace('MODE',"'"+mode+"'")}</script><script>
{a}</script></body></html>''')
