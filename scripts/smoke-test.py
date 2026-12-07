#!/usr/bin/env python3
"""Check an extracted release with an empty HOME, no model credentials and no prompt."""
import json, plistlib, subprocess as sp, sys, tempfile, threading
from contextlib import contextmanager
from pathlib import Path
app = Path(sys.argv[1]).resolve()
resources = app/'Contents/Resources'; rt = resources/'runtime'; pi = rt/'bin/pi'
sp.run(['/usr/bin/codesign', '--verify', '--deep', '--strict', str(app)], check=True)
assert 'arm64' in sp.check_output(['/usr/bin/lipo','-archs',str(app/'Contents/MacOS/PiDesktop')], text=True).split()
assert (resources/'SwiftMath_SwiftMath.bundle').is_dir()
with (app/'Contents/Info.plist').open('rb') as f:
    assert plistlib.load(f)['CFBundleShortVersionString'] == '0.2.0'
assert not list(resources.rglob('FZBWKSB.TTF'))
with tempfile.TemporaryDirectory() as temp:
    home=Path(temp).resolve(); project=home/'Example Project'; project.mkdir()
    env=dict(HOME=temp,PATH='/usr/bin:/bin',PI_OFFLINE='1',PI_DESKTOP_RPC='1',PI_CODING_AGENT_DIR=str(home/'.pi/agent'),TERM='dumb')
    def run(*args): return sp.check_output(args,env=env,cwd=project,text=True,timeout=30).strip()
    assert run(pi,'--version')=='1.8.0'; assert run(rt/'bin/node','--version')=='v24.22.1'
    assert run(rt/'bin/fd','--version').startswith('fd 10.5.2') and run(rt/'bin/rg','--version').startswith('ripgrep 16.0.0')
    trust=resources/'project-trust.mjs'; trustargs=[rt/'bin/node',trust,rt/'install',project]
    assert json.loads(run(*trustargs,'read',project)).get('saved') is None
    assert json.loads(run(*trustargs,'trust',project))['saved']['decision'] is True
    args=[str(pi),'--mode','rpc','--session',str(home/'test.jsonl')]
    for f in ('model-scope.ts','scope-editor.ts','session-share.ts','queue-control.ts'): args+=['-e',str(resources/f)]
    def read_state(proc):
        proc.stdin.write('{"id":"s","type":"get_state"}\n{"id":"c","type":"get_commands"}\n');proc.stdin.flush()
        replies, statuses = {}, {}
        for line in proc.stdout:
            event = json.loads(line)
            if event.get('method') == 'setStatus':
                statuses[event['statusKey']] = event.get('statusText')
            if event.get('type') == 'response':
                assert event.get('success'), event
                replies[event['id']] = event['data']
                if {'s', 'c'} <= replies.keys(): return replies, statuses
        raise AssertionError(f'RPC did not reply: {replies}')
    @contextmanager
    def rpc():
        with sp.Popen(args,env=env,cwd=project,stdin=sp.PIPE,stdout=sp.PIPE,stderr=sp.PIPE,text=True) as proc:
            timer=threading.Timer(45,proc.kill);timer.start()
            try: yield read_state(proc)
            finally:
                timer.cancel();proc.terminate();proc.communicate(timeout=10)
    with rpc() as (replies, statuses):
        names = {c['name'] for c in replies['c']['commands']}
        assert {'pi-desktop-scope','pi-desktop-share','pi-desktop-tree','pi-desktop-cancel-guide',
                'fast','ultrafast','del','compaction','skill:model-output'} <= names, names
        assert json.loads(statuses['pi:session-writer'])['state'] == 'writable', statuses
        assert 'token-speed' in statuses, statuses
        with rpc() as (_, other_statuses):
            assert json.loads(other_statuses['pi:session-writer']) == {'state':'readonly','owner':'desktop'}, other_statuses
    auth = home/'.pi/agent/auth.json'
    assert not auth.exists() or json.loads(auth.read_text()) == {}, 'Unexpected credentials in clean test home'
print('OK: macOS arm64, signature, runtime versions, trust, RPC bridges, bundled extensions, skill and session locking')
