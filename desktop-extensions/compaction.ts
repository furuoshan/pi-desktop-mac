import type { ExtensionAPI } from '@earendil-works/pi-coding-agent';

const outputType = 'compaction-summary-output';
const keepMessage = (message: { role: string; customType?: string }) =>
  message.role !== 'custom' || message.customType !== outputType;

export default function (pi: ExtensionAPI) {
  pi.registerCommand('compaction', {
    description: '在聊天记录中显示当前分支最近一次压缩的原始摘要',
    handler: async (args, ctx) => {
      if (args.trim()) {
        ctx.ui.notify('用法：/compaction', 'info');
        return;
      }

      const entry = ctx.sessionManager.getBranch().findLast((item) => item.type === 'compaction');
      if (!entry) {
        ctx.ui.notify('当前分支没有压缩记录。', 'info');
        return;
      }

      pi.sendMessage({
        customType: outputType,
        content: `最近一次上下文压缩摘要\n\n${entry.summary}`,
        display: true,
        details: { compactionId: entry.id },
      }, { triggerTurn: false });
    },
  });

  // The original compaction summary is already in context. Keep the transcript copy out of model requests.
  pi.on('context_with_system', ({ messages }) => ({ messages: messages.filter(keepMessage) }));
  pi.on('session_before_compact', ({ preparation }) => {
    preparation.messagesToSummarize = preparation.messagesToSummarize.filter(keepMessage);
    preparation.turnPrefixMessages = preparation.turnPrefixMessages.filter(keepMessage);
  });
}
