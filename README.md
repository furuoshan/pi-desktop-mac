# Pi Desktop for Mac · Apple Silicon

> **Windows 移植分支**：Windows 开发者和智能体请先打开 [图文移植手册](docs/windows/README.md)。起点是 `windows/` 里的 WPF 源码，而不是下方的 Mac 安装包。本分支不是 Windows 正式发行版。

中文 macOS 工作台，固定 Pi 后端 **1.8.0**。每个 Release 的 `Pi Desktop.app` 都自带 Node、Pi、桌面 RPC 桥接、rg 和 fd。另一台 Mac 不用先安装 Homebrew、Node 或 `pi`，也不会替换系统里的 CLI。

## 下载安装

1. 在 M 系列 Mac（发布目标 macOS 14 或更高）上，使用有权访问此私有仓库的账号打开 [v0.1.0 下载页](https://github.com/furuoshan/pi-desktop-mac/releases/tag/v0.1.0)。从 **Assets** 下载 `Pi-Desktop-macOS-arm64.zip` 和 `SHA256SUMS` 到同一目录。不要下载自动生成的 Source code 压缩包当作应用。
2. 在下载目录运行 `shasum -a 256 -c SHA256SUMS`，结果应为 `OK`。解压 ZIP，将 **Pi Desktop.app** 拖入「应用程序」（下例假设为 `/Applications`）。如果已有同名 App，请先退出并另存旧版，再决定是否替换。
3. 应用采用 **ad-hoc 签名，未做 Apple Developer ID 公证**。若 macOS 拦截首次打开，核对来源和校验值后，可按 Apple 的「系统设置 → 隐私与安全性 → 仍要打开」流程仅允许此 App。若设备策略不允许，可从源码构建；不要关闭系统安全保护。
4. **在新 Mac 上配置自己的模型账号。** 首次打开后，在终端运行下面的内置 Pi，输入 `/login` 登录服务商，`/model` 选择可用模型，然后返回桌面端新建对话。也可以按 [Pi 官方说明](https://pi.dev) 配置服务商。GitHub 登录只负责下载，不代表模型已登录。

   ```sh
   "/Applications/Pi Desktop.app/Contents/Resources/runtime/bin/pi"
   ```

数据与程序分开：桌面索引和新建会话在 `~/Library/Application Support/PiDesktopMac`；Pi 凭据、扩展及全局配置沿用当前用户的 Pi 配置（默认 `~/.pi/agent`）。现有 Pi 用户可复用自己的模型设置，但不会替换现有后端或导入另一台机器的聊天记录。模型服务需要独立的网络/授权。更新与回退以替换整个 App 为单位，不要对内置后端运行 `pi update`。

## 源码与版本固定

| 内容 | 固定版本/位置 |
| --- | --- |
| Swift 前端与桥接脚本 | `frontend/`，源自本地稳定提交 `08f6a615fa2afa46e33958f1cf4f5964b55cd2f5`；发行改动仅在导出副本中 |
| Pi 后端完整源码 | Git 子模块 `backend/`，官方 `v1.8.0` 的提交 `867444aa64f64a5dd69efe74a620530fa5fd37ea`，与发行元数据 `sourceCommit` 一致 |
| 发布用后端 | `locks/metadata.json`、`package.json`、`package-lock.json`，由 `npm ci --ignore-scripts` 按锁定完整性摘要安装官方发布包；不从用户已安装目录复制 |
| SwiftMath | `frontend/Package.resolved` 锁定 `1.8.0` (`cd11ac420d1f064cea4b76378c82a9733d830da0`) |
| 工具 | Node `24.22.1`、rg `16.0.0`、fd `10.5.2`，均锁定官方 arm64 归档的 SHA-256 |

发行适配：从 App 内定位 Node、Pi 和权限桥接，按本机用户创建默认项目目录，模型/思考级别默认交给 Pi 决定，另用桌面索引目录。没有上传个人配置、钥匙、会话或私有字体；随包字体和第三方许可见 `third-party/` 及 App 的 `Contents/Resources/Notices/`。

## 从源码构建与检查

在 Apple Silicon Mac 上使用 Xcode Command Line Tools（本次使用 Swift 6.4.2）和网络；构建工具会下载校验过的 Node/npm、rg、fd 与锁定依赖，无须 sudo。GitHub 私有仓库需先配置 Git 认证。

```sh
git clone --recurse-submodules --branch v0.1.0 https://github.com/furuoshan/pi-desktop-mac.git
cd pi-desktop-mac
./scripts/package-mac.sh
(cd dist && shasum -a 256 -c SHA256SUMS)
check=$(mktemp -d)
ditto -x -k dist/Pi-Desktop-macOS-arm64.zip "$check"
python3 scripts/smoke-test.py "$check/Pi Desktop.app"
```

若此前克隆时未取子模块，执行 `git submodule update --init --recursive`。构建产物在 `dist/`，不会安装到本机。不同 SDK、签名或打包时间会影响 ZIP 哈希；自行构建后请使用本次生成的校验文件。冒烟测试使用临时用户目录，不读取模型凭据、不发送消息，检查签名、后端版本、工具、项目权限读写与四个桌面 RPC 桥接；不替代在其他 macOS 版本上的图形界面或在线模型测试。
