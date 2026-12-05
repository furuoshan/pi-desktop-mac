// Loaded explicitly by the desktop PTY, never installed in Pi's global extensions.
import type { ExtensionAPI, ExtensionContext } from '@earendil-works/pi-coding-agent';
import { writeFileSync, renameSync } from 'node:fs';
export default function (pi: ExtensionAPI) {
  const path = process.env.PI_DESKTOP_METADATA;
  if (!path) return;
  let first = '';
  function sync(ctx: ExtensionContext) {
    const sm = ctx.sessionManager;
    const meta = { session: sm.getSessionFile(), folder: ctx.cwd, title: sm.getSessionName() || first };
    try { writeFileSync(path + '.tmp', JSON.stringify(meta), {mode: 0o600}); renameSync(path + '.tmp', path); } catch { /* Sidebar metadata is not the session itself. */ }
  }
  pi.on('session_start', (_, ctx) => {
    const msg = ctx.sessionManager.getBranch().find(e => e.type === 'message' && e.message.role === 'user');
    if (msg?.type === 'message' && msg.message.role === 'user') {
      const c = msg.message.content;
      first = (typeof c === 'string' ? c : c.find(b => b.type === 'text')?.text || '').trim().slice(0,32);
    }
    sync(ctx);
  });
  pi.on('before_agent_start', (e, ctx) => { first ||= e.prompt.trim().slice(0,32); sync(ctx); });
  pi.on('session_info_changed', (_, ctx) => sync(ctx));
}
