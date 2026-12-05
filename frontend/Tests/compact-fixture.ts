// Only loaded by check-commands.sh. Exercise real compaction RPC/events without an LLM call.
import type { ExtensionAPI } from '@earendil-works/pi-coding-agent';
export default function (pi: ExtensionAPI) {
  // Observe exactly what reaches the ordinary prompt path, then stop before inference.
  pi.on('input', (event, ctx) => {
    if (event.text.startsWith('/')) {
      ctx.ui.notify('fixture prompt: ' + event.text, 'info');
      return { action: 'handled' };
    }
  });
  pi.on('session_before_compact', async ({ preparation }) => {
    await new Promise(resolve => setTimeout(resolve, 200));
    return { compaction: { summary: 'Fixture summary.', firstKeptEntryId: preparation.firstKeptEntryId, tokensBefore: preparation.tokensBefore } };
  });
}
