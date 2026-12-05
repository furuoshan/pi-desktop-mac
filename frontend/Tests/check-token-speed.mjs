// node Tests/check-token-speed.mjs [path to token-speed.ts]
import assert from 'node:assert/strict';
import { mkdtemp, rm } from 'node:fs/promises';
import { homedir, tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const root = await mkdtemp(join(tmpdir(), 'pi-speed-test-'));
process.env.PI_CODING_AGENT_DIR = root;
const { default: install } = await import(pathToFileURL(resolve(process.argv[2] ?? join(homedir(), '.pi/agent/extensions/token-speed.ts'))));
let time = 0;
Object.defineProperty(performance, 'now', { value: () => time });
function runtime() {
  const handlers = new Map();
  install({ on(type, fn) { handlers.set(type, fn); } });
  return (type, ctx, event = {}) => handlers.get(type)(event, ctx);
}
function session(id, file = join(root, `${id}.jsonl`)) {
  const status = new Map();
  return { status, hasUI: true, mode: 'rpc', ui: { setStatus: (key, value) => status.set(key, value) },
    sessionManager: { getSessionId: () => id, getSessionFile: () => file } };
}
const seed = ctx => JSON.parse(ctx.status.get('pi-desktop:metric-seed'));
const speed = ctx => ctx.status.get('token-speed');
const delta = { assistantMessageEvent: { type: 'text_delta', delta: 'text' } };
const response = (output, stopReason = 'stop') => ({ message: {
  role: 'assistant', stopReason, content: [{ type: 'text', text: 'text' }],
  usage: { output, input: 999_999, cacheRead: 99_999, totalTokens: 1_100_000 },
} });

try {
  const a = session('a'), b = session('b'), copiedFile = session('a', join(root, 'copy.jsonl'));
  const runA = runtime(), runB = runtime();
  await runA('session_start', a);
  await runB('session_start', b);
  assert.match(speed(a), /—/);
  assert.match(speed(b), /—/);

  runA('turn_start', a); runB('turn_start', b);
  time = 1_000;
  runA('message_update', a, delta);
  runB('message_update', b, delta);
  time = 2_000;
  // Foreign turns/end events cannot rebind the timer, consume it, or publish usage.
  runA('turn_start', b);
  runA('message_update', copiedFile, delta);
  await runA('message_end', b, response(10_000));
  await runA('message_end', copiedFile, response(10_000));
  assert.match(speed(a), /—/);
  assert.equal(speed(copiedFile), undefined);
  await runB('message_end', b, response(400));
  time = 3_000;
  await runA('message_end', a, response(20));
  assert.equal(speed(a), '速度 · 10 tok/s');
  assert.equal(speed(b), '速度 · 400 tok/s');
  await runA('message_end', a, response(8000)); // replay without a current turn
  assert.equal(speed(a), '速度 · 10 tok/s');

  await runA('session_shutdown', a);
  const next = session('new');
  await runA('session_start', next);
  runA('turn_start', a);
  runA('message_update', a, delta);
  await runA('message_end', a, response(8000));
  assert.match(speed(next), /—/);

  const reopen = session('a');
  await runA('session_start', reopen);
  assert.equal(seed(reopen).speed, '速度 · 10 tok/s');
  assert.deepEqual(seed(reopen).waits, [1_000]);
  runA('turn_start', reopen);
  time = 4_000;
  runA('message_update', reopen, delta);
  time = 4_500;
  await runA('message_end', reopen, response(2000, 'aborted'));
  assert.equal(speed(reopen), '速度 · 10 tok/s');
  await runA('session_shutdown', reopen);
  await runB('session_shutdown', b);
  console.log('PASS: only current-session assistant output affects speed; concurrent sessions, switch, reopen and abort stay isolated');
} finally {
  await rm(root, { recursive: true, force: true });
}
