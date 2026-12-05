# Pi 工作台 Windows 移植手册

**交接目标：** 让 Windows 智能体以现有 WPF 预览为起点，在 Windows 11 x64 上交付一个不依赖开发机环境、能登录、发消息、停止、恢复历史的便携版。第一版不承诺 ARM64、Windows 10、像素级还原或全部 Mac 功能。

**入口**：[Windows 起点源码](../../windows/) · [Mac 参考实现](../../frontend/) · [Pi 1.8.0 RPC 协议](https://github.com/earendil-works/pi/blob/867444aa64f64a5dd69efe74a620530fa5fd37ea/packages/coding-agent/docs/rpc.md) · [离线检查脚本](../../windows/check-rpc.mjs)。私有仓库的 `port/windows-handoff` 分支包含本手册；**只下载 Mac v0.1.0 标签不会得到 Windows 源码**。

## 1. 先确定哪些东西不需要移植

后端已有原生 Windows 支持。SwiftUI 做窗口、Pi 子进程做推理与工具执行，两者通过 UTF-8 JSONL 管道通信。因此不用重写 Pi、不必把 SwiftUI 翻译成 WinUI，也不用引入 Electron 或 WSL。沿用 C# WPF 外壳，把投入放在会话状态、桥接协议和可复现打包上。WPF 有现成可编辑的文本控件、中文 IME 和 UI 自动化接口；它的代价是需重新实现 macOS 原生交互，不能把它们当作协议自带功能。

![建议架构：WPF 与内置 Pi RPC 子进程之间的边界](assets/architecture.png)

| 范围 | 起点和证据 | Windows 要做的事 |
|---|---|---|
| 窗口、聊天列表、工作目录 | `windows/Program.cs`：`Desk`、`Switch`、`PiStart` | 保留。先不拆控件，优先把进程与 UI 状态分开，使断线、重连可测试。 |
| 文本、公式和图片显示 | `windows/ChatTranscript.cs` 已合并增量并在消息结束时渲染；`ChatMarkup.cs` + WpfMath；工具结果可折叠 | 不必移植 SwiftMath。复测滚动、公式失败回退和图片边界；“能显示图片”不等于“能粘贴并发送截图”。 |
| 模型、思考、范围 | WPF 已有 `Controls`、`ScopeMenu`，仅显式加载 `scope-editor.ts`；新会话强制 Codex 模型和 `xhigh` | 移除强制默认值，无用户覆写时让 Pi 自选；无可用模型时显示配置引导。现有 `Login()` 只针对 Codex，应能选择服务商。 |
| 队列、分享、分支 | Mac 有 `model-scope.ts`、`queue-control.ts`、`session-share.ts`；WPF 当前不加载它们，`Submit` 还会拦截多数斜杠命令 | 逐个接通：注册能力、请求、状态事件、错误和 UI，每个单独验收。缺扩展时隐藏入口，不伪装成功。 |
| 目录信任和写锁 | Mac `project-trust.mjs` 调 SDK；`Workspace.swift` 的 `receiveSessionAccess` 依赖 `pi:session-writer`；WPF 没有等价门禁 | 这是移植阻塞点，见 §5。不要从“Pi 进程已启动”推断“允许写入会话”。 |
| 外观与辅助功能 | Mac 的冰纹、标题栏、动效是视图逻辑；Windows 预览采用原生 WPF 布局 | 功能完成后再做。参考 `frontend/Chrome.swift`、`Frost.swift`；测试 125%/200% DPI、键盘焦点、高对比度和关闭动画。不要分发系统私有字体。 |

**版本基线。** Mac 参考提交 `00f4057761eb28052532df7236619a5022f3c5bf`（`v0.1.0`）；后端必须是 `867444aa64f64a5dd69efe74a620530fa5fd37ea`（`v1.8.0`）。`windows/` 来自此前 WPF 预览源码，其 `.csproj` 标为 **0.2.1**，这个数字不是比 Mac 更新的功能版本。本分支修正仓库相对路径，加入 NuGet 锁文件及离线检查；没有把未实现功能改名为已完成。

## 2. Windows 智能体的第一小时

使用装有 Git、.NET **8 SDK x64**、Node **24.22.1 x64**（与 Mac 基线一致）的原生 Windows PowerShell 或 PowerShell 7；先在独立测试用户/VM 工作，不读复制他人的授权。已有用户配置时，不要直接做信任或锁冲突测试。以下从新目录开始：

```powershell
git clone --recurse-submodules --branch port/windows-handoff https://github.com/furuoshan/pi-desktop-mac.git
cd pi-desktop-mac
git switch -c work/windows-x64
git -C backend rev-parse HEAD   # 应为 867444aa64f64a5dd69efe74a620530fa5fd37ea
node --version; dotnet --list-sdks
# 用临时目录隔离 Pi 配置；预览 WPF 的桌面索引另在 LOCALAPPDATA，故优先用测试账户。
$env:PI_CODING_AGENT_DIR = Join-Path $env:TEMP ('pi-port-' + [guid]::NewGuid())
dotnet restore .\windows\PiDesktop.csproj -r win-x64 --locked-mode
.\windows\start-dev.ps1 -InstallPiDependencies
```

脚本从 `backend/` 运行 `npm.cmd ci --ignore-scripts`，通过 `PI_DESKTOP_PI_SOURCE` 让 WPF 启动 `node.exe --import <resolver 的 file: URL> <cli.ts>`。以后只运行 `.\windows\start-dev.ps1`。**此路径适合改源码，不是最终发行布局。** 若组织限制本地脚本，可以审阅脚本后手动执行其中的 npm、环境变量和 dotnet 命令，不要全局关闭执行策略。

**先做一个观察再改代码：** 启动窗口，在带空格和中文的目录中新建对话。旧预览在没有对应模型时可能在首次发送时报错；在 `Desk.Start()` 去掉硬编码的 `--model/--thinking` 再验证。开发机有模型不代表干净机器也有。不要用“改成另一个个人模型 ID”解决问题。

## 3. 正式运行时：为什么建议 Node 布局而非直接复制旧 EXE

旧预览依赖 `runtime/pi.exe`，可用来快速检查旧功能。其官方 `pi-windows-x64.zip` 的 1.8.0 发布资产 SHA-256 是 `0281e77aa0f6f0c7d7dbdc06dd1506595641fc33668bade8ab5e319d686ed879`。**但运行 `pi.exe --version` 不证明 Mac 桥接兼容。** `session-share.ts` 从 `process.argv[1]` 找 `dist/modes/interactive/...`；`project-trust.mjs` 读 `current-version` 和 `dist/index.js`。单文件可执行版以及直接运行 `src/cli.ts` 都不能假定有这种布局。

**建议成品约定**（待 Windows 实现，路径相对 `PiDesktop.exe`）：

```text
PiDesktop.exe, PiDesktop.dll, WPF 与 .NET 运行库…
bridges/{model-scope.ts,scope-editor.ts,session-share.ts,queue-control.ts,project-trust.mjs}
skills/latex/SKILL.md
runtime/bin/{node.exe,rg.exe,fd.exe}
runtime/install/current-version                    # 内容是一行 1.8.0
runtime/install/releases/1.8.0/{package.json,package-lock.json,metadata.json,node_modules/…}
licenses/…
```

先在开发机生成一个**未打包**的后端目录，验证依赖再改 `PiStart`。这一步用当前已安装的 Node；最终包需要自带它：

```powershell
$rel = Join-Path $PWD 'out\runtime\install\releases\1.8.0'
New-Item -ItemType Directory -Force $rel | Out-Null
Copy-Item .\locks\package.json,.\locks\package-lock.json,.\locks\metadata.json $rel
[IO.File]::WriteAllText((Join-Path $PWD 'out\runtime\install\current-version'), "1.8.0`n", [Text.UTF8Encoding]::new($false))
Push-Location $rel
try { npm.cmd ci --ignore-scripts --no-audit --no-fund; if ($LASTEXITCODE) { throw 'npm ci failed' } } finally { Pop-Location }
$cli = Join-Path $rel 'node_modules\@earendil-works\pi-coding-agent\dist\bundle\cli.js'
node $cli --version                            # 1.8.0
node .\windows\check-rpc.mjs (Get-Command node.exe).Source $cli
```

检查脚本使用独立临时用户配置，不读取真实模型密钥，不发送 prompt。它校验 `get_state`、四个桥接命令是否注册、EOF 能否正常退出；**不会验证真实分享、逐项取消或 UI**。发包前再用包内 `node.exe`、包内 CLI 和包内桥接重测（将测试脚本的桥接入口改为可指定的发行目录，防止误用源码目录）。

在 `PiStart` 增加明确的 `DevelopmentSource` 与 `BundledRuntime` 两种模式。发行模式只用 `AppContext.BaseDirectory` 构造绝对路径，直接启动包内 `node.exe`，第一个参数是完整 `dist/bundle/cli.js` 路径；使用 `ArgumentList`，不拼 shell 命令。其后追加 `--mode rpc`、四个 `-e <绝对路径>`、`--session <jsonl>` 等参数，`WorkingDirectory` 指向用户项目。设置 `PI_DESKTOP_RPC=1`，否则队列扩展主动不注册。把本包 `runtime/bin` 放到子进程 PATH 首位；stdio 不启用 ShellExecute，登录另开终端。默认不覆盖模型选择。保留 WPF 的 PowerShell 工具策略或显式做成配置，并说明：原生 Windows 的 Bash/`!` 仍需可用 Bash；不承诺这些命令在未安装 Git Bash 的机器上运行。

## 4. 照着这一次对话实现状态机

![请求、增量、最终消息和停止的时序](assets/rpc-flow.png)

**例：** 用户在 `C:\工作区\冰面 项目` 发送“请回复测试成功”。UI 先装好 stdout/stderr 读循环，再写一行 `{"id":"p1","type":"prompt","message":"请回复测试成功"}`。请求 ID 对应的是 `response`，不是后续每个事件。`message_start` 建占位；`message_update` 中若 `assistantMessageEvent.type == "text_delta"`，将其 `delta` 合并显示；`message_end.message` 替换占位，不要既追加 delta 又另添一条最终文本。`agent_settled` 才把运行状态还给发送按钮。没有模型账号时应显示错误并保留草稿或提供重试入口（待验收）；成功 ACK 不等于请求真的生成了回复。

- **传输：** UTF-8 无 BOM，每条协议记录以 LF 结束，接受 CRLF。stderr 独立消费，不能塞回 JSON 解析器。每个请求唯一 ID，允许乱序；进程切换后忽略旧进程的回调。大量输出不逐 token 调用 UI Dispatcher，沿用预览首段立即展示、后续约 33ms 一次刷新的思路。
- **事件例外：** `prompt` 的 `disposition=handled` 是扩展命令已处理，不能等一个不会来的 `agent_settled`。`extension_ui_request` 的 select/confirm/input/editor 回复必须复用对方 ID；取消、超时、关窗都要收尾。WPF 起点是安全取消所有这些弹窗，不要改成默认同意。`setStatus` 是状态通知，不按独立命令回复。
- **恢复和关闭：** 保留 `%LOCALAPPDATA%\PiDesktop\sessions\threads.json` 与 `<id>.jsonl` 的角色区别；前者是桌面索引，后者由 Pi 管理。切换在先、历史响应在后时使用连接代数或进程引用隔离。预览 `Stop()` 一关 stdin 就 `Kill(true)`；改为关 stdin → 有界等待 → 超时再终止进程树，避免丢最后一次落盘。退出中禁双击发送。

## 5. 不能靠“复制几个 TS 文件”解决的四个问题

**① 单会话写锁。** Mac 源码对 `prompt` 等写操作有门禁，读取 `pi:session-writer`。本机该状态来自仓库外的自定义扩展，底层依赖 `/usr/bin/perl`，不属于 Pi 1.8.0 的标准 RPC。照抄会导致新机器一直 pending；取消门禁则可能双写。建议先只允许打开桌面私有会话，并让 WPF 实例之间对规范化会话路径持有独占文件句柄；第二个实例只读。**这不保护不参与锁协议的 CLI**，不要宣称能与外部 CLI 同写同一 JSONL。若要互操作，做双方都加载的跨进程租约，验证崩溃释放、只读恢复和从副本续聊。能力缺失时明确显示不可写及原因。

**② 信任不等于沙箱。** 项目信任设置控制项目级扩展、配置等加载，并不限制所有文件工具。WPF 选择目录不等于同意信任。参照 `frontend/project-trust.mjs` 用同一份 SDK 的 `ProjectTrustStore`；分开呈现“当前目录、父目录、拒绝”。canonical path 应由同一个 helper 返回并在确认时复核，注意大小写、盘符、junction 及 UNC。切换项目后重新计算。不要直接改写 `trust.json` 或默认信任父目录。

**③ 分支、分享和跨进程副作用。** `model-scope.ts` 提供树导航及结果状态；Mac 选择 assistant 节点后刷新历史、模型与编辑器，不能只高亮 UI。`queue-control.ts` 靠 1.8.0 私有队列结构；两条相同文字必须按各自 ID 取消，不能清队重放。分享依赖实际 dist 内部模块与交互弹窗，先验证模块加载和“取消不上传”，再由用户用无敏感测试对话确认目标，方可做一次真实分享。命令注册成功不等于这些行为通过。

**④ 图片、凭据与交互。** `ChatTranscript.LocalPicture` 已限制根目录、扩展名、大小和 reparse point，保留这些保护。粘贴发送仍待实现：用 WPF 剪贴板读图，校验像素及字节上限，编码成协议的 `images` 内容块，失败保留草稿。中文 IME 选词时 Enter 不应发送，Shift+Enter 换行；保留用户手动上滚位置。不要从 macOS 钥匙串移植凭据。首次运行只引导 Windows 用户自行登录；不支持的额度或速度扩展应隐藏，不用假数字占位。

## 6. 实施顺序与完成条件

| 里程碑 | 修改重点 | 必交结果；不达标不能进入下一步 |
|---|---|---|
| M0：可复现起点 | 移除 `Desk.Start` 硬编码模型；完成 Windows SDK/Node/子模块核对 | 在无 Mac 环境的 Windows 11 x64 上记录 `dotnet --info`、Node 版本、后端提交；WPF 启动，离线 RPC 检查通过。 |
| M1：最小可用 | 内置 Node 布局、登录、模型选择、UTF-8、超时、进程退出、写锁 | 自有测试账号发一条短消息 → 停止长回复 → 退出重开 → 精确恢复同一会话；第二实例不得同时写。再做“无凭据”路径。 |
| M2：主要交互 | 四个桥接、确认弹窗、项目权限、流式队列与输入法 | 无权模型报错后可重选；重复文本队列只取消指定项；取消分享没有上传；取消信任不写设置；不可用功能有可见说明。 |
| M3：有测试再做对齐 | 分支、侧聊、图片输入、上下文与动画 | 回到旧分支后实际回复来自所选历史；侧聊写入独立会话；粘贴图片恢复可读；高 DPI 和键盘焦点测试通过。 |
| 发布闸门 | 在原生 Windows runner 构建，干净 VM 安装，产物和源码对应 | 不装 Node/.NET SDK 的 VM 解压运行、校验和一致、卸载/回滚不删用户数据。未完成的项目列在已知限制中。 |

**发包注意。** `dotnet publish .\windows\PiDesktop.csproj -c Release -r win-x64 --self-contained true -o .\out\app` 只产出 WPF，**不会自动包含完整 Pi、Node 或四个桥接**。用独立 staging 目录装配上面的布局，CI 固定 SDK、NuGet 锁、Node/ripgrep/fd 的 **Windows x64** 官方归档及其 SHA-256，依赖使用锁定 npm 包。不要用 `locks/` 里的 macOS 工具哈希校验 Windows 二进制，不要打包宿主机 `~/.pi`、API key、Git 凭据、聊天或 `bin/obj` 缓存。收齐 Node、Pi、.NET、WpfMath/XAML-Math、数学字体、rg/fd 许可；使用系统字体。对外分发前复核 .NET 8 支持周期并评估迁移到受支持的 LTS；SDK 升级应单独改动并回归。给 ZIP 生成校验值，说明是否有 Authenticode 签名；遇到策略拦截不要关闭系统保护。

**最低验收矩阵。** 每项记录 OS 版本、运行时、commit、PASS/FAIL/未测及证据（删掉凭据和真实提示文本）。

| 测试 | 可观察结果 |
|---|---|
| 离线无凭据；安装路径和项目路径含中文与空格 | `--version`、`get_state`、`get_commands` 正常。没账户时不崩溃，不显示为模型已登录。 |
| 服务商拒绝请求、网络断开、进程提前退出 | UI 可重连；失败草稿可重发；pending 请求有错误或超时，无僵尸进程。 |
| 开始流式输出，上滚，再停止和重开 | 不抢滚动、不重复最终消息；历史标题和项目目录正确；停止不是删除记录。 |
| 同一 JSONL 两实例；A 被强制结束 | B 不与 A 双写；按设计重开后获得写权；不把活跃锁强制清掉。 |
| 粘贴图片和恶意相对路径；未知弹窗取消 | 合法小图可显示；目录越界与链接不解码；没有无意确认或上传。 |
| 双击 ZIP 解压后的 EXE；移走旧版再回滚 | 没有外部 Node/.NET SDK 仍能工作；程序不要求管理员；索引和认证不随应用被覆盖。 |

## 7. 交付状态与交给智能体的第一条指令

本交接实际完成：源文件定位、SDK/子模块版本比对、macOS 上用 .NET 8.0.428 交叉 `publish` 生成 Windows x64 PE GUI 程序，核对 WpfMath、scope 桥接与排版技能产物；离线 RPC 检查脚本已在 **macOS 的同版本 Node/Pi 后端**运行通过。**没有在 Windows 实机启动 WPF、试过 Windows 登录、核验 SmartScreen 或发布 Windows 正式安装包。** 旧预览 ZIP 不是本分支的验收证据。

可直接复制给 Windows 智能体：

> 读取 `docs/windows/README.md`，在 `port/windows-handoff` 上新建工作分支。先完成 M0、M1，不改 Mac main、v0.1.0 标签或 backend 子模块提交。先记录实际版本，并在测试用户目录运行 `windows/check-rpc.mjs`；再用 WPF 做一次发送、停止、恢复和双开测试。如果没有模型账号，完成离线项，把在线项标为“需用户授权”，不要虚报通过。提交最小补丁、复现命令、脱敏日志和验收清单；M2/M3 另开提交，未经确认不要发布 Release。
