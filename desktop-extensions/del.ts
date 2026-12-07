import { unlink } from 'node:fs/promises';
import type { ExtensionAPI } from '@earendil-works/pi-coding-agent';

export default function (pi: ExtensionAPI) {
  pi.registerCommand('del', {
    description: '新建空白对话并永久删除当前会话记录',
    handler: async (_args, ctx) => {
      const oldSessionFile = ctx.sessionManager.getSessionFile();
      const result = await ctx.newSession({
        withSession: async (newCtx) => {
          if (oldSessionFile) {
            try {
              await unlink(oldSessionFile);
            } catch (error) {
              if ((error as NodeJS.ErrnoException).code !== 'ENOENT') {
                const message = error instanceof Error ? error.message : String(error);
                newCtx.ui.notify(`已新建对话，但删除原会话失败：${message}`, 'error');
                return;
              }
            }
          }
          newCtx.ui.notify('已新建空白对话，原会话记录已清除。', 'info');
        },
      });
      if (result.cancelled) {
        ctx.ui.notify('已取消新建对话，原会话已保留。', 'info');
      }
    },
  });
}
