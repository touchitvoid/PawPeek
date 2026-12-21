# 趴趴喵 · PawPeek

PawPeek 在 Codex 桌面客户端的输入框上方显示本地会话用量。你选的 AI 娘可以趴在数据栏上，也可以直接趴在输入框上。

![PawPeek 内嵌效果，示例数据](assets/preview.png)

## 安装

从 [GitHub Releases](https://github.com/touchitvoid/PawPeek/releases) 选择与你的系统匹配的文件。

| 系统 | 下载文件 | 使用方式 |
| --- | --- | --- |
| macOS 13 及以上，Apple Silicon | `PawPeek-macOS-arm64.dmg` | 打开磁盘映像，将 PawPeek 拖入「应用程序」后再启动 |
| Windows x64，预览版 | `PawPeek-Windows-x64.exe` | 保存到固定目录，双击启动 |
| Windows ARM64，预览版 | `PawPeek-Windows-arm64.exe` | 保存到固定目录，双击启动 |

先安装支持本地会话的 Codex 桌面客户端。打开 PawPeek，核对检测到的客户端，点击 **安装到 Codex**。安装不会关闭正在运行的客户端。若在使用旧版启动器，请先关闭旧版的自动接入，等任务结束后再切换。

- **macOS** 会添加 PawPeek 登录项。若系统提示需要授权，点击「打开登录项设置」允许 PawPeek。以后从 Dock 启动 Codex 时，客户端会自动重开一次。也可以直接在窗口里点击「打开 Codex」。已有任务时请等任务结束再选「重启并接入 Codex」。
- **Windows** 会为当前用户创建开始菜单快捷方式「Codex (PawPeek)」。请先退出原客户端，再用这个快捷方式或窗口里的「打开 Codex」启动。对 Microsoft Store 版 Codex，PawPeek 会优先使用经核验的 `chatgpt-desktop.exe` 应用执行别名。原来的 Codex 快捷方式保持不变。移动 EXE 前请先卸载接入。

在 PawPeek 窗口的「主题」中可选「跟随系统」（默认）、「浅色」或「深色」。切换后，管理窗口、用量栏和详情弹窗会同步变色，无需重启 Codex。PawPeek 会记住你的选择，不影响 Codex 自身的主题。

打开「AI 娘选择」可预览并切换经典组（默认 5 人）、海外组（4 人）、国模组（7 人）或全员（11 人）。国模组包括 GLM、DeepSeek、Kimi、Qwen、豆包、MiniMax 和 MiMo。在「豆包形象」里可选短发的「豆姐」（默认）或蓝紫色高马尾的「Seed 娘」，国模组和全员会同步更新。选择即时生效并自动保存。

「显示数据栏」默认开启。关闭后只显示 AI 娘。打开「显示字段」可勾选 8 个指标，拖动行调整顺序，列表从上到下对应数据栏从左到右。取消全部勾选时也只显示 AI 娘。

关闭管理窗口后，PawPeek 继续运行。「隐藏全部」可以同时隐藏 AI 娘和数据栏，点击「显示全部」按当前设置恢复。**卸载**会移除 AI 娘、数据栏和 PawPeek 的登录项或快捷方式，保留 Codex 及会话数据。为避免打断对话，已有连接会保留到客户端退出。要删除 PawPeek 本身，请在卸载接入并退出客户端后删除应用或 EXE。

默认构建没有 Apple Developer ID 公证或 Windows Authenticode 签名，系统可能拦截运行。请核对发布来源和 `SHA256SUMS`，不要关闭系统安全检查。也可以从可信源码自行构建。

## 数据怎么看

默认将鼠标悬浮在任一指标上即可查看趋势，移到其他指标可切换，离开指标和弹窗后自动收起。也可以在 PawPeek 管理窗口的「数据弹窗」中选择「点击显示」，点击指标打开，再次点击同一指标收起。两种模式都能点击空白处或按 Esc 关闭。设置会自动保存。

每项指标仅在内存中保留当前会话最近 32 个不同于前一次的读数，横轴按变化顺序排列。首个读数显示为圆点，后续读数用平滑曲线连接。切换会话后重新采样。

- **TPS** 是本轮输出的平均速度，含推理和工具等待。**首字** 是本轮开始到首条可见回复开始的时间，首段写入日志后回填。
- **已用** 是当前会话累计输入与输出，含缓存。**缓存** 和 **↑** 对应最近一次请求，**↓** 是本轮输出。
- **缓存命中率** 默认低于 50% 显示红色，达到 50% 且低于 90% 显示黄色，达到 90% 显示绿色。
- **上下文用量和占用率** 都按占用率着色。默认低于 70% 显示绿色，70% 到 90%（含两端）显示黄色，高于 90% 显示红色。
- 窗口变窄会自动收起部分字段。自定义布局时优先保留靠左的字段。客户端更新可能改变页面和事件格式，导致无法接入或部分数据不可用。

## 连接和更新

PawPeek 使用启动时传入的私有调试管道，在客户端的本地页面中插入数据栏。该管道可以访问客户端页面，请只运行可信构建。程序不监听网络调试端口，不改写客户端安装文件。它从 `CODEX_HOME` 或用户目录下的 `.codex` 读取会话索引和日志，不向更新服务发送对话、密钥或统计值。

PawPeek 启动时和运行期间每隔 24 小时检查 GitHub 正式版。当检测到适合当前平台的新版，显示中的数据栏右上角会出现红点。悬停查看当前版本和新版本，点击「立即升级」打开确认框。隐藏数据栏时仍可在管理窗口点击「检查更新」。

从 v0.0.6 起，macOS 版使用 [Sparkle](https://sparkle-project.org/documentation/) 验证更新清单和 DMG 的签名。Windows 版验证 `SHA256SUMS` 的 Ed25519 签名、版本号和对应架构的文件摘要，再核对 GitHub 提供的 SHA-256 和下载文件。旧版首次升级到 v0.0.6 时仍使用原更新器。更新签名不能替代 Apple 公证或 Windows Authenticode 签名，如遇系统拦截，请保留可用的旧版并核对发布来源。

选择「重启并更新」后，PawPeek 会退出，在原位置替换文件并重新启动。若已接入 Codex，立即更新会请求 Codex 正常退出并在更新后重新接入，可能中断任务。也可以选择「退出 Codex 后更新」，等你自行退出后安装，此时不会重开 Codex。macOS 上选择「稍后」可再次打开安装提示，退出 PawPeek 时 Sparkle 也可能完成安装。

若 Codex 未能正常退出，更新会暂停，不会强制结束进程。Windows 用户请留意系统托盘。使用 v0.0.3 或更早版本时，仍需手动替换一次。先完全退出 Codex，再退出 PawPeek（macOS 在管理窗口按 ⌘Q，Windows 关闭管理窗口），然后替换原文件。

## 从源码构建

在 macOS 上安装 Xcode 命令行工具，运行 `./scripts/package-macos.sh`。首次构建会下载 Sparkle 2.11.0 并核对 SHA-256。Windows 版使用 Go 1.22 或更新版本和 Bash，在项目根目录运行 `bash scripts/package-windows.sh`，可在 macOS 上交叉编译。首次构建需联网取得固定版本的图标打包工具。产物位于 `dist/`。

两个平台共用与 `SPARKLE_PUBLIC_KEY` 匹配的签名密钥。标签构建若配置了 GitHub Actions secret `SPARKLE_PRIVATE_KEY`，会自动签名。否则草稿中只有三个安装包。要在本机签名，先运行 `./build.sh` 准备 Sparkle 工具，再将草稿中的原始 DMG 和两个 EXE 下载到 `dist/`，运行 `SPARKLE_KEY_ACCOUNT=PawPeek ./scripts/package-macos.sh --sign-release` 使用钥匙串签名。将生成的 `appcast.xml`、`SHA256SUMS` 和 `SHA256SUMS.sig` 一同附到草稿，核对后发布并设为 Latest。修改任何产物后都要重新签名。私钥不得提交到仓库。

`VERSION` 保存三段数字版本号。手动运行 GitHub Actions 的 **Build PawPeek** 可构建并检查产物。推送与 VERSION 一致的版本标签（如 `v0.0.4`）会在检查通过后生成发布草稿，核对安装包、校验值与发布说明后再发布正式版。自动构建使用当前 GitHub 仓库作为更新源。本地构建读取 `UPDATE_REPOSITORY`，设置同名环境变量可覆盖，设为空可禁用更新。

## 形象来源

PawPeek 是社区工具，与各模型厂商没有隶属关系。插画使用 AI 生成，角色设计参考[上善无形与 ZipZipPipe 等创作者的社区拟人形象](https://www.bilibili.com/opus/1233069202138464289)、[甶丶的 MiMo 娘](https://selinlee.github.io/ai-moe-atlas/zh/characters/fuh-mimo/)和豆包头像。角色和商标的权利归各自权利人。
