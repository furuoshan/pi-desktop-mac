# Pi Desktop for Mac · Apple Silicon

![Pi Desktop 使用截图：左侧会话列表、中间对话记录和底部消息输入框](docs/images/pi-desktop-workspace.jpg)

中文 macOS 工作台，固定 Pi 后端 **1.8.0**。每个 Release 的 `Pi Desktop.app` 都自带 Node、Pi、桌面 RPC 桥接、rg 和 fd。另一台 Mac 不用先安装 Homebrew、Node 或 `pi`，也不会替换系统里的 CLI。

## 下载安装

1. 在 M 系列 Mac（发布目标 macOS 14 或更高）上，打开 [最新发行版](https://github.com/furuoshan/pi-desktop-mac/releases/latest)。从 **Assets** 下载 `Pi-Desktop-macOS-arm64.zip` 和 `SHA256SUMS` 到同一目录。不要下载自动生成的 Source code 压缩包当作应用。
2. 在下载目录运行 `shasum -a 256 -c SHA256SUMS`，结果应为 `OK`。解压 ZIP，将 **Pi Desktop.app** 拖入「应用程序」（下例假设为 `/Applications`）。如果已有同名 App，请先退出并另存旧版，再决定是否替换。
3. 应用采用 **ad-hoc 签名，未做 Apple Developer ID 公证**。若 macOS 拦截首次打开，核对来源和校验值后，可按 Apple 的「系统设置 → 隐私与安全性 → 仍要打开」流程仅允许此 App。若设备策略不允许，可从源码构建；不要关闭系统安全保护。
4. **在新 Mac 上配置自己的模型账号。** 首次打开后，在终端运行下面的内置 Pi，输入 `/login` 登录服务商，`/model` 选择可用模型，然后返回桌面端新建对话。也可以按 [Pi 官方说明](https://pi.dev) 配置服务商。GitHub 登录只负责下载，不代表模型已登录。

   ```sh
   "/Applications/Pi Desktop.app/Contents/Resources/runtime/bin/pi"
   ```

数据与程序分开：桌面索引和新建会话在 `~/Library/Application Support/PiDesktopMac`；Pi 凭据、扩展及全局配置沿用当前用户的 Pi 配置（默认 `~/.pi/agent`）。现有 Pi 用户可复用自己的模型设置，并可从桌面侧栏打开本机 Pi 的已有会话。模型服务需要独立的网络/授权。更新与回退以替换整个 App 为单位，不要对内置后端运行 `pi update`。

## 桌面操作

- 在 `/model` 或 `/thinking` 列表中，按住 ⌘ 点击，或按 ⌘Enter，把该项保存为桌面新对话的默认值；不会写入终端 Pi 的设置。思考强度只保存一份，且仅在新会话使用对应模型时应用。手动切换模型时，当前会话使用新模型支持的最高档。
- `/terminal` 在当前目录打开系统终端，不启动 Pi。若要在终端 Pi 和桌面端之间共享写锁，终端侧也需要加载兼容的 `session-writer-lock.ts`。随包脚本可通过 `-e "/Applications/Pi Desktop.app/Contents/Resources/DesktopExtensions/session-writer-lock.ts"` 显式加载它；已在终端全局安装该扩展时无需重复加载。
- `/fast` 和 `/ultrafast` 为支持的接口请求相应服务等级；速度旁的标记代表已选择，不代表服务商接受或实际使用该等级。

## 源码与版本固定

| 内容 | 固定版本/位置 |
| --- | --- |
| Swift 前端与桥接脚本 | `frontend/`，以 Release 对应的 Git 标签为准 |
| 随包桌面扩展及技能 | `desktop-extensions/`、`desktop-skills/`，按需加载，不写入用户的 Pi 配置目录 |
| Pi 后端完整源码 | Git 子模块 `backend/`，官方 `v1.8.0` 的提交 `867444aa64f64a5dd69efe74a620530fa5fd37ea`，与发行元数据 `sourceCommit` 一致 |
| 发布用后端 | `locks/metadata.json`、`package.json`、`package-lock.json`，由 `npm ci --ignore-scripts` 按锁定完整性摘要安装官方发布包；不从用户已安装目录复制 |
| SwiftMath | `frontend/Package.resolved` 锁定 `1.8.0` (`cd11ac420d1f064cea4b76378c82a9733d830da0`) |
| 工具 | Node `24.22.1`、rg `16.0.0`、fd `10.5.2`，均锁定官方 arm64 归档的 SHA-256 |

发行适配：从 App 内定位 Node、Pi 和权限桥接，按本机用户创建默认项目目录；没有保存桌面默认模型时，由 Pi 选择可用模型。没有上传个人配置、凭据、会话或私有字体；随包字体和第三方许可见 `third-party/` 及 App 的 `Contents/Resources/Notices/`。

## 从源码构建与检查

在 Apple Silicon Mac 上使用 Xcode Command Line Tools（Swift 6.4）和网络；构建工具会下载校验过的 Node/npm、rg、fd 与锁定依赖，无须 sudo。可通过 `PI_MAC_DOWNLOAD_CACHE` 指向已经下载的工具归档目录；缓存文件同样必须通过锁定的 SHA-256 校验。

```sh
git clone --recurse-submodules --branch v0.2.0 https://github.com/furuoshan/pi-desktop-mac.git
cd pi-desktop-mac
./scripts/package-mac.sh
(cd dist && shasum -a 256 -c SHA256SUMS)
check=$(mktemp -d)
ditto -x -k dist/Pi-Desktop-macOS-arm64.zip "$check"
python3 scripts/smoke-test.py "$check/Pi Desktop.app"
bash frontend/Tests/check-commands.sh "$check/Pi Desktop.app/Contents/Resources/runtime"
```

若此前克隆时未取子模块，执行 `git submodule update --init --recursive`。构建产物在 `dist/`，不会安装到本机。不同 SDK、签名或打包时间会影响 ZIP 哈希；自行构建后请使用本次生成的校验文件。测试使用隔离目录，不读取模型凭据，也不访问在线模型；覆盖签名、后端版本、桌面 RPC 桥接、会话写锁及桌面默认值等行为。
