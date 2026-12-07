"""Hold a local model request open while the real desktop RPC queue is edited."""
import json
import os
import queue
import subprocess
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

root = Path(__file__).resolve().parents[1]
release = threading.Event()
requests = []

class Model(BaseHTTPRequestHandler):
    def log_message(self, *_): pass
    def do_POST(self):
        requests.append(json.loads(self.rfile.read(int(self.headers['Content-Length']))))
        if len(requests) == 1: assert release.wait(20)
        self.send_response(200); self.send_header('Content-Type', 'text/event-stream'); self.end_headers()
        for delta, finish in [({'role':'assistant','content':'ok'}, None), ({}, 'stop')]:
            event = {'id':'test','model':'local','choices':[{'index':0,'delta':delta,'finish_reason':finish}]}
            self.wfile.write(b'data: ' + json.dumps(event).encode() + b'\n\n')
        self.wfile.write(b'data: [DONE]\n\n')

with tempfile.TemporaryDirectory() as tmp, ThreadingHTTPServer(('127.0.0.1', 0), Model) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    (Path(tmp)/'models.json').write_text(json.dumps({'providers':{'fixture':{
        'baseUrl':f'http://127.0.0.1:{server.server_port}/v1','api':'openai-completions','apiKey':'local','models':[{'id':'local'}]}}}))
    env = dict(os.environ, PI_CODING_AGENT_DIR=tmp, PI_DESKTOP_RPC='1')
    p = subprocess.Popen([Path.home()/'.pi/agent/bin/pi','--mode','rpc','--model','fixture/local','-e',root/'queue-control.ts','--no-session'], cwd=tmp, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    output = queue.Queue(); snapshot = []; ids = []; seq = 0; cancelled = []
    threading.Thread(target=lambda: [output.put(json.loads(line)) for line in p.stdout], daemon=True).start()
    def until(test):
        global snapshot
        while True:
            e = output.get(timeout=10)
            if e.get('statusKey') == 'pi-desktop:queued-guides': snapshot = json.loads(e['statusText'])
            if e.get('statusKey') == 'pi-desktop:cancelled-guide': cancelled.append(json.loads(e['statusText']))
            if test(e): return e
    def rpc(kind, **args):
        global seq
        seq += 1; rid = str(seq)
        p.stdin.write(json.dumps(dict(type=kind,id=rid,**args))+'\n'); p.stdin.flush()
        r = until(lambda e: e.get('id') == rid); assert r['success'], r
        return r.get('data', {})
    def cancel(id):
        assert rpc('prompt', message='/pi-desktop-cancel-guide '+id)['disposition'] == 'handled'
    try:
        assert rpc('prompt',message='original')['disposition'] == 'started'
        for lane,text in [('followUp','keep'), ('steer','remove-one'), ('followUp','remove-two')]:
            assert rpc('prompt',message=text,streamingBehavior=lane)['disposition'] == 'queued'
            ids.append(snapshot[-1]['id'])
        cancel(ids[2]);cancel(ids[2]);assert [r['id'] for r in snapshot] == ids[:2]  # stale Esc cannot remove the next one
        cancel(ids[1]);assert [r['id'] for r in snapshot] == ids[:1]
        assert cancelled == [{'id':ids[2], 'text':'remove-two'}, {'id':ids[1], 'text':'remove-one'}], cancelled
        release.set();until(lambda e:e['type']=='agent_settled')
        roles = [(m['role'], m.get('stopReason')) for m in rpc('get_messages')['messages']]
        assert [reason for role,reason in roles if role=='assistant'] == ['stop','stop'], roles
        assert len(requests)==2, len(requests)
        text=json.dumps(requests[-1]['messages']);assert 'keep' in text and 'remove-one' not in text and 'remove-two' not in text
        print('PASS: live run and remaining follow-up complete; cancelled guides never reach the model')
    finally:
        release.set();p.stdin.close();p.wait(timeout=6);server.shutdown()
