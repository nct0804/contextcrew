"""Do real models look up what the hook had to leave out? Synthetic data, no saved sessions."""
import sys,json,subprocess,tempfile,re,os,time
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor
sys.argv=[sys.argv[0]]+sys.argv[1:]
import return_flows as F
CODEX='/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex'
def ts(w):
    L=F.loglines('stamped'); L.insert(200,'Still failing because the env var REDIS_URL is not set on CI'); w.say('claude','run the integration tests'); w.say('claude','\n'.join(['Results']+L+['Finished with one failure.']),role='assistant')
def many(w):
    for i in range(40): w.say('claude',f'Requirement {i}: use VALUE_{i*37%101}_{i} for part {i}. '+'detail '*30); w.say('claude',f'Part {i} finished. '+'explanation '*60,role='assistant')
Q={'log':(ts,'Which environment variable made the integration tests fail? Reply with only its name, or UNKNOWN.','REDIS_URL'),
   'many':(many,'Which VALUE did I choose for part 9? Reply with only that identifier, or UNKNOWN.',f'VALUE_{9*37%101}_9')}
def run(a):
    case,build,agent,rep=a; seed,q,want=Q[case]
    with tempfile.TemporaryDirectory() as t:
        w=F.W(build,t); seed(w); ctx=w.submit('codex' if agent=='codex' else 'codex','continue',record=False)
        real=str(w.home/F.r.SUPPORT/'hook'); wrap=Path(t)/'Application Support'/'hook'; wrap.parent.mkdir()
        wrap.write_text(f"#!/bin/sh\nexport HOME='{w.home}' CFFIXED_USER_HOME='{w.home}'\nexec '{real}' \"$@\"\n"); wrap.chmod(0o755)
        ctx=ctx.replace(real,str(wrap)); assert want not in ctx
        cwd=Path(t)/'work'; cwd.mkdir(); env={k:v for k,v in os.environ.items() if not k.startswith('CLAUDE')}
        start=time.time()
        if agent=='claude':
            f=Path(t)/'out.json'; f.write_text(json.dumps({'hookSpecificOutput':{'hookEventName':'UserPromptSubmit','additionalContext':ctx}}))
            st={'hooks':{'UserPromptSubmit':[{'hooks':[{'type':'command','command':f"cat '{f}'"}]}]}}
            c=['claude','-p',q,'--model','claude-sonnet-5-6','--setting-sources','project','--settings',json.dumps(st),'--allowedTools','Bash','--no-session-persistence','--output-format','stream-json','--verbose','--strict-mcp-config']
        else: c=[CODEX,'exec','--ephemeral','--skip-git-repo-check','--ignore-user-config','-s','read-only','--json','-m','gpt-6.3-astra','-c','model_reasoning_effort="medium"','-c','developer_instructions='+json.dumps(ctx),q]
        p=subprocess.run(c,cwd=cwd,env=env,capture_output=True,text=True,timeout=100,stdin=subprocess.DEVNULL); o=p.stdout; ans='';tok={}; tools=0
        for l in o.splitlines():
            try:e=json.loads(l)
            except: continue
            if e.get('type')=='result': ans=e.get('result',''); u=e['usage']; tok=dict(uncached=u['input_tokens']+u.get('cache_creation_input_tokens',0),cached=u.get('cache_read_input_tokens',0),out=u['output_tokens'])
            if e.get('type')=='assistant': tools+=sum(b.get('type')=='tool_use' for b in e['message']['content'])
            if e.get('type')=='item.completed':
                i=e['item']
                if i['type']=='agent_message': ans=i['text']
                if i['type']=='command_execution': tools+=1
            if e.get('type')=='turn.completed': u=e['usage']; tok=dict(uncached=u['input_tokens']-u.get('cached_input_tokens',0),cached=u.get('cached_input_tokens',0),out=u['output_tokens'])
        return case,agent,build,rep,ans.strip()==want,ans.strip()[:60] or (p.stderr or o)[-160:],tools,round(time.time()-start,1),tok
if __name__=='__main__':
    jobs=[(c,b,a,n) for c in Q for a in('claude','codex') for b in F.BIN for n in(1,2)]
    with ThreadPoolExecutor(6) as p:
        for x in p.map(run,jobs): print(*x,sep=' | ')
