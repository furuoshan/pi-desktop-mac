import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";

const ENTRY = "local-fast-mode-v1";
const APIS = new Set(["openai-responses", "openai-completions", "openai-codex-responses"]);
const PROVIDERS = new Set(["openai", "openai-codex", "ifapi"]);
const record = (value: unknown): value is Record<string, unknown> =>
  value !== null && typeof value === "object" && !Array.isArray(value);

export default function (pi: ExtensionAPI) {
  type Mode = "default" | "fast" | "ultrafast";
  const preferences = new Map<string, Mode>();
  const key = (ctx: ExtensionContext) => ctx.model ? `${ctx.model.provider}/${ctx.model.id}` : "";
  const supported = (ctx: ExtensionContext) => !!ctx.model &&
    PROVIDERS.has(ctx.model.provider) && APIS.has(ctx.model.api);
  const render = (ctx: ExtensionContext) => {
    const mode = preferences.get(key(ctx));
    if (ctx.hasUI) ctx.ui.setStatus("fast-mode", supported(ctx) && mode && mode !== "default" ? `(${mode})` : undefined);
  };
  const restore = (ctx: ExtensionContext) => {
    preferences.clear();
    for (const entry of ctx.sessionManager.getBranch()) {
      if (entry.type !== "custom" || entry.customType !== ENTRY || !record(entry.data)) continue;
      const { model, mode, enabled } = entry.data;
      if (typeof model !== "string") continue;
      if (mode === "default" || mode === "fast" || mode === "ultrafast") preferences.set(model, mode);
      else if (typeof enabled === "boolean") preferences.set(model, enabled ? "fast" : "default");
    }
    render(ctx);
  };
  pi.on("session_start", (_event, ctx) => restore(ctx));
  pi.on("session_tree", (_event, ctx) => restore(ctx));
  pi.on("model_select", (_event, ctx) => render(ctx));

  for (const mode of ["fast", "ultrafast"] as const) pi.registerCommand(mode, {
    description: `切换 ${mode} 服务等级（可能增加费用，不改变思考等级）`,
    handler: async (args, ctx) => {
      if (args.trim()) {
        ctx.ui.notify(`直接输入 /${mode} 切换，无需参数。`, "info");
        return;
      }
      if (!supported(ctx)) {
        ctx.ui.notify(`此扩展仅处理 openai、openai-codex、ifapi 的 OpenAI 接口；具体模型是否支持 ${mode} 由服务商决定。`, "warning");
        return;
      }
      if (!ctx.isIdle()) {
        ctx.ui.notify(`请等待当前任务完成或先按 Esc 停止，再切换 ${mode}。`, "warning");
        return;
      }
      const next = preferences.get(key(ctx)) === mode ? "default" : mode;
      pi.appendEntry(ENTRY, { model: key(ctx), mode: next });
      preferences.set(key(ctx), next);
      render(ctx);
    },
  });

  pi.on("before_provider_request", (event, ctx) => {
    if (!supported(ctx) || !record(event.payload)) return;
    if (event.payload.model !== ctx.model?.id) return;
    const preference = preferences.get(key(ctx));
    if (preference === undefined) return; // Do not override unrelated existing configuration.
    return { ...event.payload, service_tier: preference === "fast" ? "priority" : preference };
  });
}
