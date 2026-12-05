// Pi 1.8 exposes clear_queue but no single-item removal. Desktop RPC only;
// never clear and replay a lane (that loses images and can race delivery).
import { AgentSession, type ExtensionAPI } from '@earendil-works/pi-coding-agent';
import { randomUUID } from 'node:crypto';

type Lane = 'steering' | 'followUp';
type Message = { role: string; content: { type: string; text?: string }[] };
type QueueFn = (this: Session, text: string, images?: unknown[]) => Promise<void>;
type Session = {
  sessionManager: object;
  agent: { steeringQueue: { messages: Message[] }; followUpQueue: { messages: Message[] } };
  _queueSteer: QueueFn; _queueFollowUp: QueueFn; _emitQueueUpdate(): void;
  getSteeringMessages(): string[]; getFollowUpMessages(): string[];
  subscribe(fn: (event: { type: string }) => void): () => void;
};
const contents = (s: Session, lane: Lane) => s.agent[lane === 'steering' ? 'steeringQueue' : 'followUpQueue']?.messages;
const textOf = (m: Message) => m.role === 'user' && m.content?.[0]?.type === 'text' ? m.content[0].text : undefined;

export default function (pi: ExtensionAPI) {
  if (process.env.PI_DESKTOP_RPC !== '1') return;
  let cancel: ((id: string) => void) | undefined, stop: (() => void) | undefined;
  pi.registerCommand('pi-desktop-cancel-guide', { description: '撤销指定的待发引导', handler: async id => { cancel?.(id); } });
  pi.on('session_shutdown', () => { stop?.(); stop = cancel = undefined; });
  pi.on('session_start', (_, ctx) => {
    if (ctx.mode !== 'rpc') return;
    const proto = AgentSession.prototype as unknown as Session;
    if (typeof proto._queueSteer !== 'function' || typeof proto._queueFollowUp !== 'function') return;
    const manager = ctx.sessionManager;
    let active = true, session: Session | undefined, unsubscribe: (() => void) | undefined;
    let rows: { id: string; lane: Lane; message: Message; text: string }[] = [];
    let previous: string | undefined;
    function publish() {
      if (!active || !session) return;
      rows = rows.filter(row => contents(session!, row.lane)?.includes(row.message));
      const snapshot = JSON.stringify(rows.map(({id, lane, text}) => ({id, lane, text})));
      if (snapshot !== previous) { previous = snapshot; ctx.ui.setStatus('pi-desktop:queued-guides', snapshot); }
    }
    const restore = (['steering','followUp'] as const).map(lane => {
      const key = lane === 'steering' ? '_queueSteer' : '_queueFollowUp';
      const original = proto[key];
      const wrapped: QueueFn = function(text, images) {
        const result = original.call(this, text, images);
        if (this.sessionManager !== manager) return result;
        // 1.8 enqueues synchronously. Track the actual object, not its text/timestamp.
        const message = contents(this, lane)?.at(-1);
        if (!message || textOf(message) !== text) return result;
        if (!session) {
          session = this;
          unsubscribe = this.subscribe(e => { if (e.type === 'queue_update' || e.type === 'agent_settled') queueMicrotask(publish); });
        }
        rows.push({id:randomUUID(), lane, message, text}); publish();
        return result;
      };
      proto[key] = wrapped;
      return () => { if (proto[key] === wrapped) proto[key] = original; };
    });
    cancel = id => {
      const row = rows.find(r => r.id === id);
      if (!session || !row) return;
      const queue = contents(session, row.lane);
      const index = queue?.indexOf(row.message) ?? -1;
      // A drained item may still be visible while message_start runs. Never
      // substitute another item, even one with identical text in the same lane.
      if (index >= 0) {
        const labels = row.lane === 'steering' ? session.getSteeringMessages() : session.getFollowUpMessages();
        let slot = labels.lastIndexOf(row.text);
        for (const later of queue.slice(index + 1)) if (textOf(later) === row.text) slot = slot > 0 ? labels.lastIndexOf(row.text, slot - 1) : -1;
        queue.splice(index, 1);
        if (slot >= 0) labels.splice(slot, 1);
        session._emitQueueUpdate();
      }
      publish();
    };
    stop = () => { active = false; unsubscribe?.(); restore.forEach(fn => fn()); rows = []; };
  });
}
