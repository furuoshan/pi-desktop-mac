"""Isolated Pi RPC integration; no live provider requests, credentials or user settings."""
import base64,json,os,pathlib,shutil,subprocess,tempfile,signal
root=pathlib.Path(__file__).resolve().parents[1];signal.alarm(35)
with tempfile.TemporaryDirectory() as tmp:
 d=pathlib.Path(tmp);agent=d/'agent';agent.mkdir();ids=['fixture/a','fixture/b','fixture/c'];settings=agent/'settings.json';settings.write_text(json.dumps({'enabledModels':ids[:2],'quietStartup':True}));(agent/'models.json').write_text(json.dumps({'providers':{'fixture':{'baseUrl':'http://127.0.0.1:1/v1','api':'openai-completions','apiKey':'not-a-key','models':[{'id':i.split('/')[1]} for i in ids]}}}));env={k:v for k,v in os.environ.items() if not any(x in k for x in ('KEY','TOKEN','CREDENTIAL'))};env['PI_CODING_AGENT_DIR']=str(agent)
 p=subprocess.Popen([str(pathlib.Path.home()/'.pi/agent/bin/pi'),'--mode','rpc','--model',ids[0],'-e',str(root/'scope-editor.ts'),'--session',str(d/'s.jsonl')],cwd=d,env=env,stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True);events={}
 def rpc(t,**kw):
  p.stdin.write(json.dumps(dict(id='test',type=t,**kw))+'\n');p.stdin.flush()
  for line in p.stdout:
   m=json.loads(line)
   if m.get('statusKey')=='pi-desktop:scope-editor':events['reply']=json.loads(m['statusText'])
   if m.get('id')=='test':assert m['success'],m;return m.get('data')
 def act(op,**kw):
  events.clear();r=rpc('prompt',message='/pi-desktop-scope '+base64.b64encode(json.dumps(dict(op=op,**kw)).encode()).decode());assert r['disposition']=='handled',r;result=events['reply'];assert result['ok'],result;return result
 try:
  assert act('get')['enabled']==ids[:2];assert act('toggle',id=ids[1])['enabled']==ids[:1];assert act('toggle',id=ids[2])['enabled']==[ids[0],ids[2]];assert rpc('get_state')['model']['id']=='a';assert rpc('cycle_model')['model']['id']=='c';assert json.loads(settings.read_text())['enabledModels']==ids[:2];assert act('up',id=ids[2])['enabled']==[ids[2],ids[0]];assert act('save')['saved'];assert json.loads(settings.read_text())['enabledModels']==[ids[2],ids[0]];assert not act('clear')['scope'];assert act('all',targets=[ids[1]])['enabled']==[ids[1]];assert act('provider',id=ids[0])['scope']==[];print('PASS scope: open/toggle/cycle/reorder/save/clear/filter/provider')
 finally:p.terminate();p.wait()
