# GenshinBiliMac v1.0.6 — 《原神》B服 macOS Apple Silicon 原生启动器

面向 **Apple Silicon（M1 / M2 / M3 / M4）Mac** 的《原神》哔哩哔哩服原生桌面启动器，基于开源 [Husk](https://github.com/Leviidev/Husk) ARM64 兼容层打造，零虚拟机直连 Metal GPU 与 AudioToolbox 音频。

> **重要声明**：本发行版**不包含任何《原神》APK、游戏资源或账号数据**。请自行前往 [B站游戏中心](https://www.biligame.com/detail/?id=103496) 下载官方 Android ARM64 安装包。

## v1.0.6 变更

### 合规与发布工程
- **随包分发开源许可证全文**：应用包 `Contents/Resources/` 内现已随包附带 `LICENSE`、`THIRD_PARTY_LICENSES.md` 与 `licenses/` 第三方许可文本。
- **GitHub Actions 自动化构建与发布**：正式启用 CI 自动构建 DMG、签名/版本/`minos 13.0`/许可证门禁校验与 Release 发布。
- **公证与 Hardened Runtime 准备**：新增 `launcher/runtime.entitlements`（声明 `allow-jit`、`allow-unsigned-executable-memory`、`disable-library-validation`）专用于 `genshin-runtime`，并补齐可选 Developer ID 公证分支的 Keychain 解锁、DMG 签名与 `stapler validate` 校验。

### 渲染与运行时稳定性
- **修复非 16:9 屏幕全屏拉伸**：新增 `HuskRootView`，在全屏或窗口比例不一致时保持 16:9 等比居中显示与黑边，触控及 WebView 坐标同步精准对齐。
- **Vulkan 管线防护与诊断增强**：坏管线防护增加绘制热路径无锁原子快判，减少多线程录制锁竞争；`vkCreateGraphicsPipelines` 失败日志增强输出首个失败管线下标与 `min_st` / `max_st` 范围。
- **异步信号安全退出**：`SIGTERM` / `SIGINT` 改用 GCD `DISPATCH_SOURCE_TYPE_SIGNAL` 处理，避免信号处理函数中调用非安全 API 导致退出挂起。

### 启动器体验与安全
- **崩溃日志完整性修复**：进程退出时先排空管道剩余输出再关闭日志文件并生成 `crash-*.log`，防止末尾崩溃栈丢失。
- **主动停止误报修复**：新增 `userRequestedStop` 标志位，主动点击停止即使超时走 `SIGKILL` 也不再误报为异常崩溃。
- **日志队列独占与 UTF-8 容错**：`logFileHandle` 收拢至单队列独占，日志流改用容错 UTF-8 解码，避免跨块多字节字符截断丢行。
- **数据目录与锁文件加固**：`validateDataDir` 改为大小写不敏感匹配，单实例锁文件打开补齐 `O_CLOEXEC`。
- **补丁脚本校验**：`scripts/apply-husk-patch.sh` 显式校验上游 Husk `HEAD == BASE_COMMIT`。

## 已知问题与限制

- **联机语音（麦克风）当前不支持**：当前音频兼容层仅实现音频输出，且默认通过 `TL_SKIP` 跳过腾讯 GME 语音库（`libgmesdk.so`、`libTencentGME.so`）；`NSMicrophoneUsageDescription` 仅作防 TCC 闪退兜底。
- **ANGLE 实验性**仅用于排查，首次启动着色器编译很慢，日常请使用 Vulkan 或 Vulkan 兼容。
- 应用为 ad-hoc 签名（未公证），首次打开仍需执行 `xattr -cr`。
- 目前仅在 Apple Silicon + 最新 macOS 上实测，macOS 13–15 虽已按 `minos 13.0` 编译，仍建议旧系统用户反馈兼容性。

## 安装步骤

1. 下载下方 `GenshinBiliMac-1.0.6-arm64.dmg`（仅需 Apple Silicon Mac，macOS 13.0+）。
2. 双击 DMG，将 `GenshinBiliMac.app`（显示名称：**原神 B服**）拖入 `Applications`。
3. 首次打开若 macOS 提示"无法验证开发者"或"已损坏"，请在终端执行：
   ```bash
   xattr -cr /Applications/GenshinBiliMac.app
   ```
4. 打开 **原神 B服**，选择/拖入官方 B服 APK，点击 **「启动原神」**。

## 校验信息

请配合同目录下的 `GenshinBiliMac-1.0.6-arm64.dmg.sha256` 使用 `shasum -a 256 -c GenshinBiliMac-1.0.6-arm64.dmg.sha256` 校验安装包完整性。

## 免责声明

本项目及发布的 DMG 安装包不包含任何《原神》游戏客户端（APK）、资源包或账号数据。请从 B站游戏中心自行下载官方 Android ARM64 安装包。本项目仅实现操作系统 ABI / Metal 图形 / AudioToolbox 音频兼容层，不修改游戏逻辑。非官方客户端存在账号风险，请自行评估后再使用。
