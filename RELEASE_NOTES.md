# GenshinBiliMac v1.0.5 — 《原神》B服 macOS Apple Silicon 原生启动器

面向 **Apple Silicon（M1 / M2 / M3 / M4）Mac** 的《原神》哔哩哔哩服原生桌面启动器，基于开源 [Husk](https://github.com/Leviidev/Husk) ARM64 兼容层打造，零虚拟机直连 Metal GPU 与 AudioToolbox 音频。

> **重要声明**：本发行版**不包含任何《原神》APK、游戏资源或账号数据**。请自行前往 [B站游戏中心](https://www.biligame.com/detail/?id=103496) 下载官方 Android ARM64 安装包。

## v1.0.5 变更

### 稳定性与兼容性
- **补齐麦克风权限描述（`NSMicrophoneUsageDescription`）**：避免游戏内多人语音请求麦克风时触发 macOS TCC 闪退。
- **持久化稳定启动窗口尺寸**：首次按屏幕适配后的尺寸会持久锁定，Dock 显隐或屏幕微调不再引起窗口尺寸漂移与重复着色器编译；可在「画质与操控」页点击「重新适配屏幕」重置。
- **窗口 resize 处理**：非全屏下锁定启动尺寸防止画面与触控/WebView 错位，同时完整保留 `⌘F` 原生全屏并在全屏切换时自动同步比例。
- **ANGLE 实验性二次确认与警告**：切换至 ANGLE 实验性渲染前增加明确提示，减少误触导致的长编译等待。
- **Vulkan 顶点属性管线增强**：自动遍历全部 vertex binding 选择合法 stride 补全缺失属性，并在管线创建失败时输出详细诊断信息。

### 启动器体验与安全加固
- **全量日志落盘与崩溃归档**：运行日志全量自动写入 `<数据目录>/logs/runtime-*.log`（自动轮转保留最近 20 份），异常退出自动保存 `crash-*.log`；支持一键打开日志目录与导出完整日志。
- **深度 APK 校验**：直接解析 APK 内二进制 `AndroidManifest.xml`，精确识别包名（区分 B服 `com.miHoYo.ys.bilibili` 与官服/其他包名）、`versionName` 与 `versionCode`。
- **环境变量白名单**：启动运行时仅继承必要系统环境变量与显式 `TL_*` 参数，不再透传宿主机敏感环境变量。
- **数据目录安全校验**：禁止设为根目录、系统目录、家目录或常用顶层目录，清理缓存额外校验防符号链接越界。
- **Downloads 权限引导**：自动扫描受 TCC 限制或超时时，提供一键前往「系统设置 → 文件与文件夹」授权及手动授权扫描目录（保存书签）。
- **单实例保护**：重复打开启动器时自动聚焦已有窗口并退出新实例。
- **体积瘦身约 12 MB**：移除 `java-runtime/` 中未使用的重复 `.dex` 文件。
- **视网膜文案与渲染像素显示修正**：首页「2K 视网膜」更名为「视网膜高清（按屏幕上限）」，状态与设置页按物理屏幕上限精确显示实际渲染分辨率。

## 已知问题

- **ANGLE 实验性**仅用于排查，首次启动着色器编译很慢，日常请使用 Vulkan 或 Vulkan 兼容。
- 应用为 ad-hoc 签名（未公证），首次打开仍需执行 `xattr -cr`。
- 目前仅在 Apple Silicon + 最新 macOS 上实测，macOS 13–15 虽已按 `minos 13.0` 编译，仍建议旧系统用户反馈兼容性。

## 安装步骤

1. 下载下方 `GenshinBiliMac-1.0.5-arm64.dmg`（仅需 Apple Silicon Mac，macOS 13.0+）。
2. 双击 DMG，将 `GenshinBiliMac.app`（显示名称：**原神 B服**）拖入 `Applications`。
3. 首次打开若 macOS 提示"无法验证开发者"或"已损坏"，请在终端执行：
   ```bash
   xattr -cr /Applications/GenshinBiliMac.app
   ```
4. 打开 **原神 B服**，选择/拖入官方 B服 APK，点击 **「启动原神」**。

## 校验信息

请配合同目录下的 `GenshinBiliMac-1.0.5-arm64.dmg.sha256` 使用 `shasum -a 256 -c GenshinBiliMac-1.0.5-arm64.dmg.sha256` 校验安装包完整性。

## 免责声明

本项目及发布的 DMG 安装包不包含任何《原神》游戏客户端（APK）、资源包或账号数据。请从 B站游戏中心自行下载官方 Android ARM64 安装包。本项目仅实现操作系统 ABI / Metal 图形 / AudioToolbox 音频兼容层，不修改游戏逻辑。非官方客户端存在账号风险，请自行评估后再使用。
