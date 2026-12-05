#!/usr/bin/env python3
"""Check an extracted release with an empty HOME, no model credentials and no prompt."""
import json, os, subprocess as sp, sys, tempfile, threading
from pathlib import Path
app = Path(sys.argv[1]).resolve()
resources = app/'Contents/Resources'; rt = resources/'runtime'; pi = rt/'bin/pi'
sp.run(['/usr/bin/codesign', '--verify', '--deep', '--strict', str(app)], check=True)
assert 'arm64' in sp.check_output(['/usr/bin/lipo','-archs',str(app/'Contents/MacOS/PiDesktop')], text=True).split()
assert (resources/'SwiftMath_SwiftMath.bundle').is_dir()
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
    with sp.Popen(args,env=env,cwd=project,stdin=sp.PIPE,stdout=sp.PIPE,stderr=sp.PIPE,text=True) as proc:
        timer=threading.Timer(45,proc.kill);timer.start()
        try:
            proc.stdin.write('{"id":"s","type":"get_state"}\n{"id":"c","type":"get_commands"}\n');proc.stdin.flush();seen=set()
            for line in proc.stdout:
                event=json.loads(line)
                if event.get('type')!='response':continue
                assert event.get('success'),event
                if event.get('id')=='c':
                    names={c['name'] for c in event['data']['commands']}
                    assert {'pi-desktop-scope','pi-desktop-share','pi-desktop-tree','pi-desktop-cancel-guide'}<=names,names
                seen.add(event.get('id'))
                if {'s','c'}<=seen:break
            assert {'s','c'}<=seen,seen
        finally:
            timer.cancel();proc.terminate();proc.communicate(timeout=10)
print('OK: signature, arm64, bundled tools, trust helper, RPC state and all four desktop bridges')
