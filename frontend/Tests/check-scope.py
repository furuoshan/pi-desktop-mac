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
  events.clear()
  request = os.urandom(8).hex()
  payload = base64.b64encode(json.dumps(dict(op=op, request=request, **kw)).encode()).decode()
  r = rpc('prompt', message='/pi-desktop-scope ' + payload)
  assert r['disposition'] == 'handled', r
  result = events['reply']
  assert result['ok'] and result['request'] == request, result
  return result
 try:
  opened = act('get')
  assert opened['enabled'] == ids[:2] and not opened['dirty']
  toggled = act('toggle', id=ids[1])
  assert toggled['enabled'] == ids[:1] and toggled['dirty']
  assert act('toggle', id=ids[2])['enabled'] == [ids[0], ids[2]]
  assert rpc('get_state')['model']['id'] == 'a'
  assert rpc('cycle_model')['model']['id'] == 'c'
  assert json.loads(settings.read_text())['enabledModels'] == ids[:2]
  assert act('up', id=ids[2])['enabled'] == [ids[2], ids[0]]
  saved = act('save')
  assert saved['saved'] and not saved['dirty']
  assert json.loads(settings.read_text())['enabledModels'] == [ids[2], ids[0]]
  assert act('clear', targets=[ids[0]])['enabled'] == [ids[2]]
  cleared = act('clear')
  assert cleared['scope'] == cleared['enabled'] == []
  assert act('all', targets=[ids[1]])['enabled'] == [ids[1]]
  assert act('provider', id=ids[0])['scope'] == []
  assert json.loads(settings.read_text())['enabledModels'] == [ids[2], ids[0]]
  assert act('save')['saved']
  assert 'enabledModels' not in json.loads(settings.read_text())
  print('PASS scope: open/toggle/cycle/reorder/saved state/clear/filter/provider/reset')
 finally:p.terminate();p.wait()
