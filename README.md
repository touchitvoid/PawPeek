# 趴趴喵 · PawPeek

**简体中文** · [English](README.en.md) · [日本語](README.ja.md)

PawPeek 在 Codex 桌面版的输入框上方加了一排 AI 娘和一条用量栏。回复有多快、这次对话用了多少 token、上下文还剩多少空间，打字时就能看到。也可以关掉数据栏，让 AI 娘直接趴在输入框上。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/preview-dark.png">
  <img src="assets/preview.png" alt="PawPeek 全员模式，11 位 AI 娘和 8 项用量指标，数值为示例">
</picture>

## 下载安装

先安装支持本地会话的 Codex 桌面客户端，再从 [GitHub Releases](https://github.com/touchitvoid/PawPeek/releases) 下载 PawPeek。

| 系统 | 下载文件 | 安装方式 |
| --- | --- | --- |
| macOS 13 及以上，Apple Silicon | `PawPeek-macOS-arm64.dmg` | 打开 DMG，将 PawPeek 拖入「应用程序」 |
| Windows x64（预览版） | `PawPeek-Windows-x64.exe` | 将 EXE 保存到固定目录 |
| Windows ARM64（预览版） | `PawPeek-Windows-arm64.exe` | 将 EXE 保存到固定目录 |

1. 打开 PawPeek，确认检测到的客户端，点击 **安装到 Codex**。
2. 通过 PawPeek 启动 Codex。如果有任务正在运行，请先等它完成。
   - **macOS** 按提示允许 PawPeek 登录项，点击「打开 Codex」或「重启并接入 Codex」。以后从 Dock 启动时，客户端会自动重开一次。
   - **Windows** 完全退出原客户端，点击「打开 Codex」或使用开始菜单里的 **Codex (PawPeek)**。以后也用这个快捷方式启动。
3. 打开一个本地会话，发送消息后就能看到用量。

PawPeek 默认跟随系统语言，支持简体中文、繁体中文、英语、日语和韩语。系统使用其他语言时，界面显示英语。在 macOS 和 Windows 上，修改 **语言** 选项会同步切换管理窗口和用量栏的语言。

### 多客户端接入与角色动画（源码构建）

v0.0.15 安装包仅支持 Codex。从当前源码构建后，一个 PawPeek 就能同时接入 Codex、[DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness)（DSH）和 Antigravity（AGY）。首次使用默认只勾选 Codex，在管理窗口可再勾选其他客户端。切换用量预览不影响连接，取消勾选也不会关闭客户端。

- **macOS** 所选客户端共用一个 PawPeek 登录项。如果某个客户端已在运行，首次接入时只需重启该客户端，也可以等下次启动时自动接入。使用 AGY 的监控插件时，请从 Antigravity (Monitor) 或 Antigravity (Debug) 启动。PawPeek 会复用该进程已有的本机连接，无需重启 AGY。
- **Windows** 分别为所选客户端安装开始菜单快捷方式。用对应的快捷方式启动即可，其他客户端可以继续运行。

DeepSeek Harness 按当前会话统计平均解码速度（TPS）、平均首个 token 延迟和缓存命中率。命中率为缓存读取量除以总输入量，后者包括未缓存输入、缓存读取和缓存写入。还可显示累计用量、累计输出、最近一次请求的输入量、上下文用量与占用率、轮次。缺少的指标会自动隐藏。

Antigravity 优先显示页面提供的上下文占用率和轮次。如果本机已有 [Usage Monitor](https://github.com/yuhuan-dev/antigravity-usage-monitor) 的会话记录，还可显示 TPS、首字延迟、缓存命中率、累计用量、最近输入、本轮输出、估算的上下文用量和压缩次数。

AGY 的 TPS 和首字延迟分别取当前会话最近一次有效读数。TPS 为单次模型请求的输出 token 数（含推理）除以请求耗时，首字延迟为模型返回首个 token 的用时。缓存命中率按最近一次有输入的请求计算，零命中显示 0%，暂无读数显示「—」。

在 **AI 娘选择** 中打开 **Live2D**，就能分别勾选 12 种形象的动画，豆姐和 Seed 娘可独立设置。未勾选的形象显示静态原画。关闭 Live2D 总开关会保留勾选记录。「流口水」表情单独设置。

## 看用量，选 AI 娘

「已用」是当前会话累计的 token 数，「上下文」显示当前用量和占用率。「轮次」统计已开始的对话轮数，包含进行中和已中断的轮次。「压缩」显示当前会话的上下文压缩次数。鼠标移到任一指标上就能看趋势，也可以在「数据弹窗」里改为「点击显示」。

- 在 **显示字段** 里勾选指标、拖动排序，点击「样式」修改标签、图标和颜色。窗口变窄时，部分指标会自动收起。
- 在 **AI 娘选择** 里切换分组、大小和表情。想和上图一样，选「全员」（11 人），将大小调到 125%。关闭「显示数据栏」就只留下 AI 娘。
- 打开 **Live2D**，每位 AI 娘都会回应点按，思考时头顶会闪出问号或感叹号，空闲时会打盹。豆包可以切换红围巾豆姐和 Seed 娘，两种形象都支持动画。

<p>
  <img src="assets/settings.png" width="53%" alt="macOS 管理窗口，已选择全员并开启 8 项指标">
  <img src="assets/companions.png" width="43%" alt="macOS AI 娘选择界面，已选择全员 11 人，大小为 125%">
</p>

## 隐私、更新和卸载

PawPeek 默认通过私有调试管道访问所选客户端的会话页面，不改写客户端文件。macOS 上复用 AGY 监控连接时，只连接经进程核验的本机回环地址，不新增监听端口。Codex 从 `CODEX_HOME`（默认 `~/.codex`）读取本地会话索引和日志，DeepSeek Harness 从 `DSH_HOME`（默认 `~/.dsh`）读取当前会话的用量缓存。Antigravity 除页面指标外，还会从 `~/.gemini/antigravity/sidecar_data/usage-monitor/panel/data/trajectory_store.sqlite` 只读查询当前会话的数值，不查询账号或配额。默认构建未经 Apple 公证或 Windows Authenticode 签名，请核对下载来源和 `SHA256SUMS`。

PawPeek 定期向 GitHub 检查更新，不会向更新服务发送对话、密钥或用量。也可点击「检查更新」。请等任务结束后再重启更新。

在 PawPeek 里点击「卸载」（Windows 为「从 Codex 卸载」）即可移除接入，Codex 和会话记录会保留。Windows 上移动 EXE 前请先卸载接入。

<details>
<summary>从源码构建与发布</summary>

在项目根目录运行对应命令，安装包输出到 `dist/`。

- macOS 需要 Xcode 命令行工具，运行 `./scripts/package-macos.sh`。
- Windows 需要 Go 1.22+ 和 Bash，运行 `bash scripts/package-windows.sh`，也可在 macOS 上交叉编译。

推送与 `VERSION` 对应的 `vX.Y.Z` 标签后，[GitHub Actions](.github/workflows/release.yml) 会生成发布草稿。配置 `SPARKLE_PRIVATE_KEY` 后自动签名。若需本地签名，先执行 `./build.sh`，将草稿中的 DMG 和两个 EXE 放到 `dist/`，再运行 `SPARKLE_KEY_ACCOUNT=PawPeek ./scripts/package-macos.sh --sign-release`。发布前附上并核对 `appcast.xml`、`SHA256SUMS` 和 `SHA256SUMS.sig`。

</details>

## 形象来源

PawPeek 是独立社区项目，与各模型厂商无隶属关系。插画由 AI 生成，设计参考[上善无形、ZipZipPipe 等创作者的社区拟人形象](https://www.bilibili.com/opus/1233069202138464289)、[甶丶的 MiMo 娘](https://selinlee.github.io/ai-moe-atlas/zh/characters/fuh-mimo/)和豆包头像。角色和商标的权利归各自权利人。
