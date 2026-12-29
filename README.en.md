# PawPeek

[简体中文](README.md) · **English** · [日本語](README.ja.md)

PawPeek adds a usage bar and illustrated companions above the message box in Codex, DeepSeek Harness, and Antigravity on desktop. See response speed, how many tokens you’ve used, and how much context you have left. You can also hide the bar and keep just the companions.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/preview-dark.png">
  <img src="assets/preview.png" alt="All 11 PawPeek companions and 8 metrics with sample data">
</picture>

## Get started

Install the desktop apps you want to connect, then download PawPeek from [GitHub Releases](https://github.com/touchitvoid/PawPeek/releases).

| System | Download | Setup |
| --- | --- | --- |
| macOS 13+ on Apple silicon | `PawPeek-macOS-arm64.dmg` | Drag PawPeek into Applications. |
| Windows x64 (preview) | `PawPeek-Windows-x64.exe` | Save the EXE where you’ll keep it. |
| Windows ARM64 (preview) | `PawPeek-Windows-arm64.exe` | Save the EXE where you’ll keep it. |

1. Open PawPeek and check the apps you want to connect.
2. Wait for any active tasks to finish before restarting an app.
   - **macOS** — Click **Install**, allow the PawPeek login item if prompted, then open or restart the selected apps.
   - **Windows** — Click **Install** for each selected app. Quit the original app completely and use its Start menu shortcut, such as **Codex (PawPeek)**, for future launches.
3. Send a message in a local session to see your usage.

PawPeek follows your system language by default. It supports English, Simplified Chinese, Traditional Chinese, Japanese, and Korean, with English as the fallback. On macOS and Windows, changing **Language** in PawPeek updates both the settings window and the usage bar.

### Multiple apps and per-companion animation

One copy of PawPeek can connect to Codex, [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) (DSH), and Antigravity (AGY) at the same time. Only Codex is checked on first use. Check any other apps you want in the settings window. Switching the usage preview leaves connections intact. Unchecking an app keeps it running.

- **macOS** — All selected apps share one PawPeek login item. If an app is already running when you first connect it, restart just that app or let PawPeek connect the next time you launch it. If you use the AGY monitor plugin, launch Antigravity (Monitor) or Antigravity (Debug). PawPeek can share the existing local connection without restarting AGY.
- **Windows** — Install a separate Start menu shortcut for each selected app. Launch each app from its shortcut. Other apps can keep running.

DeepSeek Harness shows session-wide decode speed (TPS), average time to first token and cache hit rate. The hit rate is cache reads divided by all input tokens, including cache reads and writes. It can also show total tokens, cumulative output, the latest request’s input, context usage in tokens and percent, and turn count. Unavailable metrics stay hidden.

Antigravity uses the page’s context percentage and turn count when available. If [Usage Monitor](https://github.com/yuhuan-dev/antigravity-usage-monitor) has cached the session locally, PawPeek can also show TPS, time to first token, cache hit rate, total tokens, recent input, output for the current turn, estimated context tokens and compaction count.

For AGY, PawPeek selects the latest valid TPS reading by request start time across the main agent and its Swarm workers. TPS divides a single request’s output tokens, including reasoning, by its duration. Open the TPS popover to see the source and the latest worker speed, even after the main agent resumes.

Other metrics cover only the current session. Latency uses the latest valid time to first token. The cache hit rate uses the last request with input. Zero hits show as 0%. Missing readings appear as “—”.

Under **Companions**, turn on **Live2D** and choose which of the 12 designs to animate. Doujie and Seed have separate checkboxes. Unchecked designs use the original still artwork. Turning off Live2D preserves your choices. You can set the drooling expression separately.

## Make it yours

**Used** shows total tokens used in this session. **Ctx** shows how much of the context window is in use. In Codex, **Turns** includes ongoing and interrupted turns. **Compacts** counts context compactions in this session. Hover over a metric to see its trend, or choose **Charts → On click** to open charts with a click.

- Open **Fields** to choose from up to ten metrics and drag them into order. Click **Style…** to change labels, icons, and colors. Narrow windows hide some metrics.
- Open **Companions** to change groups, size, or expressions. To match the preview, choose **All** (11 companions) and set the size to 125%. Turn off **Usage bar** to keep just the companions.
- With **Live2D** on, each companion responds to clicks, flashes a question mark or exclamation point while the model thinks, and dozes off when idle. Both Doubao styles are animated, including Doujie with her red scarf and Seed.

<p>
  <img src="assets/settings.png" width="53%" alt="PawPeek on macOS with all companions and eight metrics enabled">
  <img src="assets/companions.png" width="43%" alt="macOS companion picker with all 11 selected at 125% size">
</p>

## Privacy, updates, and removal

PawPeek uses a private debugging pipe by default and leaves app files unchanged. On macOS it can also reuse a loopback listener verified to belong to the running AGY process. PawPeek opens no new listening port. For Codex, it reads session logs from `CODEX_HOME` (default `~/.codex`). For DeepSeek Harness, it reads the current session’s usage cache under `DSH_HOME` (default `~/.dsh`). For Antigravity, it supplements page metrics with a read-only query for the current session’s numeric usage and the speed of its Swarm workers in `~/.gemini/antigravity/sidecar_data/usage-monitor/panel/data/trajectory_store.sqlite`. It skips account and quota data. Default builds lack Apple notarization and Windows Authenticode signatures. Check the download source and `SHA256SUMS`.

PawPeek checks GitHub for updates without sending conversations, keys, or usage data. Click **Check for updates** to check manually. Wait for tasks to finish before restarting.

To remove the integration, click **Uninstall**. Your apps and sessions stay intact. On Windows, do this before moving the EXE.

<details>
<summary>Build and release</summary>

Run from the repository root. Packages appear in `dist/`.

- macOS with Xcode Command Line Tools — `./scripts/package-macos.sh`
- Windows targets with Go 1.22+ and Bash — `bash scripts/package-windows.sh`

Pushing a `vX.Y.Z` tag matching `VERSION` triggers a [draft release](.github/workflows/release.yml). Set the `SPARKLE_PRIVATE_KEY` secret for automatic signing. To sign locally, run `./build.sh`, place the draft DMG and both EXEs in `dist/`, then run `SPARKLE_KEY_ACCOUNT=PawPeek ./scripts/package-macos.sh --sign-release`. Attach and verify `appcast.xml`, `SHA256SUMS`, and `SHA256SUMS.sig` before publishing.

</details>

## Credits

PawPeek is an independent community project. Its AI-generated illustrations draw on [community designs by 上善无形, ZipZipPipe, and others](https://www.bilibili.com/opus/1233069202138464289), [甶丶’s MiMo](https://selinlee.github.io/ai-moe-atlas/zh/characters/fuh-mimo/), and Doubao’s avatar. All characters and trademarks belong to their respective owners.
