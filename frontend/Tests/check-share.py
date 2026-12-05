"""Exercise the desktop /share bridge over real Pi RPC, without uploading anything."""
import json
import os
import pathlib
import signal
import subprocess
import tempfile
import uuid

root = pathlib.Path(__file__).resolve().parents[1]
signal.alarm(40)
with tempfile.TemporaryDirectory() as tmp:
    d = pathlib.Path(tmp)
    agent = d / 'agent'
    agent.mkdir()
    settings = agent / 'settings.json'
    settings.write_text(json.dumps({'sessionShareDestination': 'radius'}))
    (agent / 'models.json').write_text(json.dumps({'providers': {'fixture': {
        'baseUrl': 'http://127.0.0.1:1/v1', 'api': 'openai-completions', 'apiKey': 'fixture',
        'models': [{'id': 'test'}]
    }}}))
    gh = d / 'gh'
    gh.write_text('''#!/bin/sh
case "$1 $2" in
  'auth status') exit "${MOCK_GH_AUTH_EXIT:-0}" ;;
  'gist create')
    [ "$3" = '--public=false' ] && grep -q 'id="session-data"' "$4" || exit 2
    printf '%s\\n' "$4" >> "$MOCK_GIST_LOG"
    echo https://gist.github.com/fixture/0123456789abcdef
    ;;
  *) exit 3 ;;
esac
''')
    gh.chmod(0o700)
    log = d / 'uploads'
    env = {k: v for k, v in os.environ.items() if not any(x in k for x in ('KEY', 'TOKEN', 'CREDENTIAL'))}
    env.update(PI_CODING_AGENT_DIR=str(agent), PATH=f'{d}:{os.environ["PATH"]}', MOCK_GIST_LOG=str(log))

    def share(with_message=True, auth_exit=0):
        session = d / f'{uuid.uuid4()}.jsonl'
        if with_message:
            header = dict(type='session', version=3, id=str(uuid.uuid4()), timestamp='2025-01-01T00:00:00.000Z', cwd=tmp)
            entry = dict(type='message', id='user0001', parentId=None, timestamp=header['timestamp'],
                         message=dict(role='user', content='fixture-share-request', timestamp=1735689600000))
            session.write_text('\n'.join(map(json.dumps, [header, entry])) + '\n')
        p = subprocess.Popen([str(pathlib.Path.home()/'.pi/agent/bin/pi'), '--mode', 'rpc',
                              '--model', 'fixture/test', '--session', str(session),
                              '-e', str(root/'session-share.ts')], cwd=d,
                             env=dict(env, MOCK_GH_AUTH_EXIT=str(auth_exit)),
                             stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        try:
            p.stdin.write(json.dumps(dict(type='prompt', id='share-test', message='/pi-desktop-share'))+'\n')
            p.stdin.flush()
            result = None
            for line in p.stdout:
                message = json.loads(line)
                if message.get('statusKey') == 'pi-desktop:share-result':
                    result = json.loads(message['statusText'])
                if message.get('id') == 'share-test':
                    assert message['success'] and message['data']['disposition'] == 'handled', message
                    assert result is not None, message
                    return result
            raise AssertionError('No RPC response')
        finally:
            p.stdin.close()
            p.wait(timeout=4)

    assert 'Radius authentication' in share()['error']
    assert '还没有可分享的内容' in share(False)['error']
    assert not log.exists()
    for destination in ['auto', 'gist']:
        settings.write_text(json.dumps({'sessionShareDestination': destination}))
        result = share()
        assert result.get('url', '').startswith('https://') and '0123456789abcdef' in result['url'], result
        assert result['gist'] == 'https://gist.github.com/fixture/0123456789abcdef', result
    assert 'gh auth login' in share(auth_exit=1)['error']
    paths = log.read_text().splitlines()
    assert len(paths) == 2 and all(not pathlib.Path(path).exists() for path in paths)
    print('PASS share: Radius without auth, empty session, auto fallback, gist, missing GitHub login, cleanup')
