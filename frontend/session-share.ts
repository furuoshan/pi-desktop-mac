import { realpathSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { SettingsManager, type ExtensionAPI } from '@earendil-works/pi-coding-agent';

// Pi 1.8.0's managed CLI runs from dist/bundle/cli.js. Reuse its share implementation
// so destination selection, authentication, upload and viewer URLs match the TUI.
export default function (pi: ExtensionAPI) {
  pi.registerCommand('pi-desktop-share', { description: 'Desktop session sharing', handler: async (_, ctx) => {
    if (ctx.mode !== 'rpc') return;
    const emit = (payload: unknown) => ctx.ui.setStatus('pi-desktop:share-result', JSON.stringify(payload));
    let loader: { dispose(): void } | undefined;
    try {
      if (!ctx.isIdle() || ctx.hasPendingMessages()) throw Error('请等当前任务结束后再分享。');
      const sm = ctx.sessionManager;
      if (!sm.getBranch().some(e => e.type === 'message' && e.message.role === 'user')) throw Error('当前对话还没有可分享的内容。');
      const settings = SettingsManager.create(ctx.cwd, undefined, { projectTrusted: ctx.isProjectTrusted() });
      if (settings.drainErrors().length) throw Error('无法读取 Pi 分享设置，未上传。');
      const dist = dirname(dirname(realpathSync(process.argv[1])));
      const load = (relative: string) => import(pathToFileURL(join(dist, relative)).href);
      const [{ shareSession }, { initTheme }, { exportSessionToHtml }] = await Promise.all([
        load('modes/interactive/session-share.js'), load('modes/interactive/theme/theme.js'), load('core/export-html/index.js')
      ]);
      const state = { systemPrompt: ctx.getSystemPrompt(), tools: pi.getAllTools().filter(t => pi.getActiveTools().includes(t.name)) };
      initTheme(settings.getTheme());
      let reported = false;
      const result = (payload: unknown) => { reported = true; emit(payload); };
      await shareSession({
        session: {
          sessionManager: sm, settingsManager: settings, state,
          modelRuntime: {
            getProvider: (id: string) => ctx.modelRegistry.getProvider(id),
            getAuth: (id: string) => ctx.modelRegistry.getProviderAuth(id)
          },
          exportToHtml: (outputPath: string, options: {themeName?: string}) =>
            exportSessionToHtml(sm, state, { ...options, outputPath })
        },
        // The shared uploader needs a loader host; the desktop owns the actual UI.
        editor: {}, editorContainer: { clear() {}, addChild(child: typeof loader) { if (child?.dispose) loader = child; } },
        ui: { requestRender() {}, setFocus() {} },
        showError: (error: string) => result({error}),
        showStatus: (text: string) => {
          const clean = text.replace(/\x1b\]8;[^\x1b]*\x1b\\/g, '');
          const match = /^Share URL: (https:\/\/\S+)(?:\nGist: (https:\/\/\S+))?$/.exec(clean);
          result(match ? {url: match[1], gist: match[2]} : {error: 'Pi 未返回可用的分享链接。'});
        }
      });
      if (!reported) emit({error: 'Pi 未返回分享结果。'});
    } catch (error) { emit({error: error instanceof Error ? error.message : String(error)}); }
    finally { loader?.dispose(); }
  }});
}
