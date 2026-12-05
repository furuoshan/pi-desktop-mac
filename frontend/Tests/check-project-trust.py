"""Check the desktop /trust helper and RPC bridge without loading user config."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
pi = Path.home() / '.pi/agent/bin/pi'

with tempfile.TemporaryDirectory() as directory:
    temp = Path(directory).resolve()
    agent = temp / 'agent'
    project = temp / 'parent' / 'project'
    resources = project / '.pi'
    agent.mkdir()
    resources.mkdir(parents=True)
    (resources / 'settings.json').write_text('{}')
    (agent / 'models.json').write_text(json.dumps({
        'providers': {'fixture': {'baseUrl': 'http://127.0.0.1:1/v1', 'api': 'openai-completions',
                                  'apiKey': 'not-a-key', 'models': [{'id': 'test'}]}},
    }))
    env = {k: v for k, v in os.environ.items() if not any(x in k for x in ('KEY', 'TOKEN', 'CREDENTIAL'))}
    env['PI_CODING_AGENT_DIR'] = str(agent)

    trust_file = agent / 'trust.json'

    def write_decisions(saved):
        trust_file.write_text(json.dumps(saved))

    def check(expected, *override):
        run = subprocess.run([str(pi), '--mode', 'rpc', '--no-session', '--model', 'fixture/test',
                              '-e', str(root / 'model-scope.ts'), *override],
                             input='{"type":"get_state","id":"state"}\n', text=True,
                             cwd=project, env=env, capture_output=True, timeout=12)
        assert run.returncode == 0, run.stderr
        events = [json.loads(line) for line in run.stdout.split('\n') if line]
        assert [event['statusText'] for event in events
                if event.get('statusKey') == 'pi-desktop:project-trust'] == [expected], events

    parent_path, project_path = str(project.parent), str(project)
    def command(action, *, folder=project, expected='', succeeds=True):
        result = subprocess.run(['node', str(root / 'project-trust.mjs'), str(pi.parent.parent / 'install'),
                                 str(folder), action, expected], check=False, cwd=temp,
                                env=env, capture_output=True, text=True, timeout=12)
        if succeeds:
            assert result.returncode == 0, result.stderr
            return json.loads(result.stdout)
        assert result.returncode != 0, result.stdout

    write_decisions({})
    check('untrusted')
    write_decisions({parent_path: True})
    check('trusted')
    sibling = str(project.parent / 'sibling')
    write_decisions({parent_path: True, project_path: False, sibling: False})
    check('untrusted')
    check('trusted', '--approve')
    assert command('read')['saved'] == {'path': project_path, 'decision': False}
    assert json.loads(trust_file.read_text())[project_path] is False  # opening/canceling never writes a choice
    assert command('parent', expected=project_path)['saved'] == {'path': parent_path, 'decision': True}
    assert json.loads(trust_file.read_text()) == {parent_path: True, sibling: False}
    check('trusted')
    check('untrusted', '--no-approve')
    assert command('read')['saved'] == {'path': parent_path, 'decision': True}
    command('deny', expected=project_path)
    check('untrusted')
    command('trust', expected=project_path)
    check('trusted')
    command('deny', expected=parent_path, succeeds=False)  # reject stale confirmation
    check('trusted')
    assert command('read', folder=Path('/'))['parent'] is None
    print('PASS /trust: no write on read, trust/deny, parent inheritance, unrelated entries, stale path, and Pi startup')
