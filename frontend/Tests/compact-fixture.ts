// Only loaded by check-commands.sh. Exercise real compaction RPC/events without an LLM call.
import type { ExtensionAPI } from '@earendil-works/pi-coding-agent';
import { createAssistantMessageEventStream, fauxAssistantMessage } from '@earendil-works/pi-ai';
import { existsSync } from 'node:fs';
import { join } from 'node:path';
export default function (pi: ExtensionAPI) {
  // Local gated stream: the test takes both snapshots between two text deltas.
  let release: (() => void) | undefined;
  pi.registerCommand('fixture-release-copy', { handler: async () => { release?.(); } });
  pi.registerCommand('fixture-guide', { handler: async (args, ctx) => { ctx.ui.notify('fixture command: ' + args, 'info'); } });
  pi.registerProvider('fixture-copy', { baseUrl:'http://127.0.0.1:1', api:'fixture-copy', apiKey:'local', models:[{
    id:'gated', name:'Gated', reasoning:true, input:['text'], cost:{input:0,output:0,cacheRead:0,cacheWrite:0}, contextWindow:64000, maxTokens:1024
  }, {
    id:'maximal', name:'Maximal', reasoning:true, input:['text'], cost:{input:0,output:0,cacheRead:0,cacheWrite:0}, contextWindow:64000, maxTokens:1024,
    thinkingLevelMap:{xhigh:'xhigh', max:'max'}
  }], streamSimple(model) {
    const stream=createAssistantMessageEventStream();
    const part={...fauxAssistantMessage('partial'),model:model.id,api:model.api,provider:model.provider};
    stream.push({type:'start',partial:part});stream.push({type:'text_start',contentIndex:0,partial:part});
    stream.push({type:'text_delta',contentIndex:0,delta:'partial',partial:part});
    release=() => {
      const final={...part,content:[{type:'text' as const,text:'partial complete'}]};
      stream.push({type:'text_delta',contentIndex:0,delta:' complete',partial:final});
      stream.push({type:'text_end',contentIndex:0,content:'partial complete',partial:final});
      stream.push({type:'done',reason:'stop',message:final});stream.end();release=undefined;
    };
    return stream;
  }});
  // Observe exactly what reaches the ordinary prompt path, then stop before inference.
  pi.on('input', (event, ctx) => {
    const expand = 'fixture expand:\n';
    if (event.text.startsWith(expand)) return { action: 'transform', text: event.text.slice(expand.length) };
    if (event.text.startsWith('/')) {
      ctx.ui.notify('fixture prompt: ' + event.text, 'info');
      return { action: 'handled' };
    }
  });
  pi.on('session_before_compact', async ({ preparation, customInstructions, signal }, ctx) => {
    if (customInstructions === 'fixture gated') {
      ctx.ui.notify('fixture compaction started', 'info');
      const deadline = Date.now() + 12_000;
      while (!existsSync(join(ctx.cwd, 'release-compaction')) && !signal.aborted && Date.now() < deadline) {
        await new Promise(resolve => setTimeout(resolve, 30));
      }
    }
    return { compaction: { summary: 'Fixture summary.', firstKeptEntryId: preparation.firstKeptEntryId, tokensBefore: preparation.tokensBefore } };
  });
}
