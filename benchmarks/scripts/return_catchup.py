"""Eight real turns in one Claude Code session, then a linked second one has to use them. Real submit hook.
Usage: return_catchup.py name=/path/to/Contextcrew ... Test conversations stay in ~/.claude/projects and are printed at the end."""
import sys,json,subprocess,os,re,time,uuid,shutil,tempfile
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
import relay_latency as r
H=Path.home()
def start(build,binary):
    root=Path(tempfile.mkdtemp(prefix='e2e-'+build+'-')).resolve(); home=root/'home'; sup=home/r.SUPPORT; sup.mkdir(parents=True)
    (sup/'hook').symlink_to(binary); (home/'.claude').symlink_to(H/'.claude'); (home/'.codex').symlink_to(H/'.codex')
    work=root/'work'; work.mkdir(); subprocess.run(['git','init','-q'],cwd=work)
    return dict(build=build,root=root,home=home,sup=sup,work=work,ids={},rows=[])
def claude(w,q,first=False):
    env={k:v for k,v in os.environ.items() if not k.startswith('CLAUDE')}; env['CFFIXED_USER_HOME']=str(w['home'])
    cmd=f"HOME='{w['home']}' '{w['sup']}/hook' claude"
    st={'hooks':{'UserPromptSubmit':[{'hooks':[{'type':'command','command':cmd,'timeout':5}]}]}}
    c=['claude','-p',q,'--model','claude-sonnet-5-6','--setting-sources','project','--settings',json.dumps(st),'--allowedTools','Bash','Write','Edit','Read','--output-format','stream-json','--verbose','--strict-mcp-config']
    if first: w['ids']['claude']=str(uuid.uuid4()); c+=['--session-id',w['ids']['claude']]
    else: c+=['--resume',w['ids']['claude']]
    return run(w,'claude',c,env)
def run(w,agent,c,env):
    t=time.time(); p=subprocess.run(c,cwd=w['work'],env=env,capture_output=True,text=True,timeout=180,stdin=subprocess.DEVNULL); ans='';tok=(0,0,0);tools=0
    for l in p.stdout.splitlines():
        try:e=json.loads(l)
        except: continue
        k=e.get('type')
        if k=='result': ans=e.get('result',''); u=e['usage']; tok=(u['input_tokens']+u.get('cache_creation_input_tokens',0),u.get('cache_read_input_tokens',0),u['output_tokens'])
        elif k=='assistant': tools+=sum(b.get('type')=='tool_use' and "hook' read" in json.dumps(b) for b in e['message']['content'])
        elif k=='thread.started': w['ids'].setdefault('codex',e['thread_id'])
        elif k=='item.completed':
            if e['item']['type']=='agent_message': ans=e['item']['text']
            if e['item']['type']=='command_execution' and 'read claude:' in e['item'].get('command',''): tools+=1
        elif k=='turn.completed': u=e['usage']; tok=(u['input_tokens']-u.get('cached_input_tokens',0),u.get('cached_input_tokens',0),u['output_tokens'])
    if not ans: print(w['build'],agent,'NO ANSWER',(p.stderr or p.stdout)[-400:])
    w['last']=dict(agent=agent,s=round(time.time()-t,1),uncached=tok[0],cached=tok[1],out=tok[2],lookups=tools); return ans
def score(w,step,ok,note=''):
    w['rows'].append(dict(step=step,ok=ok,note=note,**w['last'])); print(w['build'],step,'OK' if ok else 'MISS',note,w['last'],flush=True)
SERVICES=['auth','billing','search','mail','media','jobs','audit','gateway']
def flow(a):
    w=start(*a); s={}
    for n in 'AB': claude(w,'We are planning ports for eight services of a small shop. Reply only: ready.',True); s[n]=w['ids']['claude']
    w['all']=list(s.values())
    (w['sup']/'tasks.json').write_text(json.dumps({'version':1,'tasks':[{'id':str(uuid.uuid4()).upper(),'project':str(w['work']),'created':0,'updated':0,'sessions':[{'client':'claude','uuid':i.upper()} for i in s.values()]}]}))
    truth={}; w['ids']['claude']=s['A']
    for v in SERVICES:
        t=claude(w,f'No tools. Pick a random unusual four-digit port for the {v} service, not used before. Explain in about 250 words how clients of this service should connect, retry and time out. In the middle of the explanation put one line of the form PORT {v} = NNNN. Do not repeat the ports of other services.')
        m=re.search(rf'PORT\W+{v}\W+(\d{{4}})',t); truth[v]=int(m.group(1)) if m else None
    w['ids']['claude']=s['B']
    claude(w,'Write ports.json in this folder: one JSON object that maps each of the eight service names to the port chosen for it. Use null for a port you do not know.')
    f=w['work']/'ports.json'; got=json.loads(f.read_text()) if f.exists() else {}
    n=sum(got.get(v)==truth[v] and truth[v] is not None for v in SERVICES); score(w,'8 turns away, then write file',n==8,f'{n}/8, wrong {sum(got.get(v) not in (None,truth[v]) for v in SERVICES)}'); return w
if __name__=='__main__':
    with ThreadPoolExecutor(4) as p: R=list(p.map(flow,[a.split('=') for a in sys.argv[1:]]*2))
    json.dump([dict(build=w['build'],root=str(w['root']),ids=w['all'],rows=w['rows']) for w in R],open('catchup.json','w'),indent=1)
    for w in R: print(w['build'],w['root'].name,w['all'])
