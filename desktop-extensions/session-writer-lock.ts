import type { ExtensionAPI, ExtensionContext } from '@earendil-works/pi-coding-agent';
import { spawn, type ChildProcessWithoutNullStreams } from 'node:child_process';
import { createHash } from 'node:crypto';
import { mkdir, realpath } from 'node:fs/promises';
import { homedir } from 'node:os';
import { basename, dirname, join, resolve } from 'node:path';

const lockRoot = join(homedir(), '.pi', 'session-locks');
// Never unlink lock files: replacing an inode would allow two independent writers.
// The helper holds the OS lock only while its Pi process keeps the stdin pipe open.
const helper = `
use strict; use warnings;
use Fcntl qw(:flock :DEFAULT SEEK_SET);
use Errno qw(EWOULDBLOCK EAGAIN);
$| = 1;
sysopen(my $lock, $ARGV[0], O_RDWR | O_CREAT, 0600) or die 'lock open';
if (!flock($lock, LOCK_EX | LOCK_NB)) {
    die 'flock' unless $! == EWOULDBLOCK || $! == EAGAIN;
    my $owner = <$lock> // '';
    print $owner =~ /^(desktop|terminal)\\n$/ ? "busy $1\\n" : "busy other\\n";
    exit;
}
seek($lock, 0, SEEK_SET) && truncate($lock, 0) or die 'lock metadata';
print {$lock} "$ARGV[1]\\n" or die 'lock metadata';
$lock->flush() or die 'lock metadata';
print "held\\n";
while (sysread(STDIN, my $discard, 256) > 0) {}
`;

type Owner = 'desktop' | 'terminal' | 'other';
type Access = { state: 'pending' | 'writable' | 'reopen' | 'error' } | { state: 'readonly'; owner: Owner };
type Claim = { lease: ChildProcessWithoutNullStreams } | { owner: Owner };

async function keyFor(file: string): Promise<string> {
  const path = await realpath(file).catch(async () => join(await realpath(dirname(file)).catch(() => resolve(dirname(file))), basename(file)));
  return join(lockRoot, createHash('sha256').update(path).digest('hex') + '.lock');
}
function claim(path: string, owner: Owner): Promise<Claim> {
  return new Promise((accept, reject) => {
    const child = spawn('/usr/bin/perl', ['-MIO::Handle', '-e', helper, path, owner], { stdio: ['pipe', 'pipe', 'pipe'] });
    child.stdin.on('error', () => {});
    child.stderr.resume();
    let settled = false;
    const timeout = setTimeout(() => finish(undefined, new Error('session lock timed out')), 2500);
    const finish = (result?: Claim, error?: Error) => {
      if (settled) return;
      settled = true;
      clearTimeout(timeout);
      if (result) { accept(result); } else { child.kill(); reject(error ?? new Error('session lock failed')); }
    };
    let output = '';
    child.stdout.setEncoding('utf8');
    child.stdout.on('data', packet => {
      output += packet;
      const end = output.indexOf('\n');
      if (end < 0) return;
      const line = output.slice(0, end);
      if (line === 'held') finish({ lease: child });
      else if (line.startsWith('busy ')) {
        const owner = line.slice(5);
        finish({ owner: owner === 'desktop' || owner === 'terminal' ? owner : 'other' });
      } else finish();
    });
    child.on('error', error => finish(undefined, error));
    child.on('close', () => finish());
  });
}
function release(child: ChildProcessWithoutNullStreams | undefined): Promise<void> {
  if (!child || child.exitCode !== null || child.signalCode !== null) return Promise.resolve();
  return new Promise(resolve => {
    const fallback = setTimeout(() => child.kill(), 1000);
    child.once('close', () => { clearTimeout(fallback); resolve(); });
    child.stdin.end();
  });
}

export default function (pi: ExtensionAPI) {
  const desktop = process.env.PI_DESKTOP_RPC === '1';
  const owner = desktop ? 'desktop' : 'terminal';
  let access: Access = { state: 'pending' };
  let lease: ChildProcessWithoutNullStreams | undefined;
  let poll: ReturnType<typeof setInterval> | undefined;
  let stopTerminalInput: (() => void) | undefined;
  let generation = 0;
  let probing = false;
  const mayWrite = (ctx: ExtensionContext) => access.state === 'writable' &&
    (!ctx.sessionManager.getSessionFile() || (lease !== undefined && lease.exitCode === null && lease.signalCode === null && !lease.stdin.destroyed));
  const label = (value: Access): string => {
    if (value.state === 'readonly') {
      const holder = value.owner === 'desktop' ? '桌面版' : value.owner === 'terminal' ? '终端' : '另一个 Pi 进程';
      return `此对话已在${holder}打开，当前窗口只读。`;
    }
    if (value.state === 'reopen') return '会话已释放，请退出并重新打开此对话后继续。';
    return '无法确认此对话的写入权限，当前窗口只读。';
  };
  function publish(ctx: ExtensionContext, value: Access) {
    access = value;
    if (ctx.mode === 'rpc') ctx.ui.setStatus('pi:session-writer', JSON.stringify(value));
    else if (ctx.mode === 'tui') {
      const locked = value.state !== 'writable';
      ctx.ui.setStatus('session-writer', locked ? label(value) : undefined);
      if (locked) ctx.ui.notify(label(value), 'warning');
    }
  }
  async function stop() {
    ++generation;
    clearInterval(poll); poll = undefined;
    probing = false;
    stopTerminalInput?.(); stopTerminalInput = undefined;
    access = { state: 'pending' };
    const current = lease; lease = undefined;
    await release(current);
  }
  pi.on('session_start', async (_event, ctx) => {
    if (lease) return;
    const run = ++generation;
    const file = ctx.sessionManager.getSessionFile();
    if (!file) { publish(ctx, { state: 'writable' }); return; }
    if (ctx.mode === 'tui') {
      stopTerminalInput = ctx.ui.onTerminalInput(data => {
        if (mayWrite(ctx) || ['\x03', '\x04', '\x1b[5~', '\x1b[6~'].includes(data)) return;
        return { consume: true };
      });
    }
    try {
      await mkdir(lockRoot, { recursive: true, mode: 0o700 });
      const path = await keyFor(file);
      const result = await claim(path, owner);
      if (generation !== run) { if ('lease' in result) await release(result.lease); return; }
      if ('lease' in result) {
        lease = result.lease;
        lease.once('close', () => {
          if (generation === run) { lease = undefined; publish(ctx, { state: 'error' }); }
        });
        publish(ctx, { state: 'writable' });
      } else {
        publish(ctx, { state: 'readonly', owner: result.owner });
        poll = setInterval(async () => {
          if (probing || generation !== run) return;
          probing = true;
          try {
            const probe = await claim(path, owner);
            if ('lease' in probe) {
              await release(probe.lease);
              if (generation === run) { clearInterval(poll); poll = undefined; publish(ctx, { state: 'reopen' }); }
            }
          } catch { /* Keep the window read-only. */ }
          finally { if (generation === run) probing = false; }
        }, 2000);
        poll.unref();
      }
    } catch { if (generation === run) publish(ctx, { state: 'error' }); }
  });
  pi.on('session_shutdown', stop);
  pi.on('input', (_event, ctx) => {
    if (mayWrite(ctx)) return;
    ctx.ui.notify(label(access), 'warning');
    return { action: 'handled' };
  });
  pi.on('session_before_tree', (_event, ctx) => !mayWrite(ctx) ? { cancel: true } : undefined);
  pi.on('session_before_compact', (_event, ctx) => !mayWrite(ctx) ? { cancel: true } : undefined);
  pi.on('session_before_fork', (_event, ctx) => !mayWrite(ctx) ? { cancel: true } : undefined);
}
