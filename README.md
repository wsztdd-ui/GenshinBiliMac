# GenshinBiliMac — 《原神》B服 macOS Apple Silicon 原生启动器

专为 **Apple Silicon（M1 / M2 / M3 / M4）Mac** 打造的**《原神》哔哩哔哩服**原生运行方案与桌面启动器（基于开源 [Husk](https://github.com/Leviidev/Husk) ARM64 兼容层）。

[![CI](https://github.com/wsztdd-ui/GenshinBiliMac/actions/workflows/ci.yml/badge.svg)](https://github.com/wsztdd-ui/GenshinBiliMac/actions/workflows/ci.yml)

> **免责声明 / Legal Notice**
> 本项目及发布的 DMG 安装包**不包含任何《原神》游戏客户端（APK）、资源包或账号数据**。请从 [B站游戏中心](https://www.biligame.com/detail/?id=103496) 自行下载官方 Android ARM64 安装包。本项目仅实现操作系统 ABI / Metal 图形 / AudioToolbox 音频兼容层，不修改游戏逻辑，不绕过任何反作弊或保护机制。

---

## 核心特点

- **B服原神专版，开箱即用**：内置 B服最优运行配置（自动启用 Vulkan 1.2 白名单、零拷贝双层 Metal 合成、B服 SDK 反射与 UDP 网络兼容修复），无需手动配置任何命令行参数。
- **自动识别 B服安装包**：打开后自动扫描「下载」目录中的 `ys_*.apk`，并快速校验 `lib/arm64-v8a/libyuanshen.so` 与版本信息；也支持拖拽 `.apk` 或一键跳转 B站游戏中心下载页。
- **零虚拟机、原生 ARM64 + Metal 渲染**：
  - **Vulkan 1.2（MoltenVK → Metal，默认）**：完整支持延迟渲染、XeGTAO 计算着色器与体积云。
  - **Vulkan 兼容（关闭零拷贝）**：遇到画面或零拷贝异常时的优先兼容备选。
  - **OpenGL ES 3.0（ANGLE → Metal，实验性）**：仅用于排查，首次启动着色器编译耗时较长。
- **灵活画质与显示**：一键切换 流畅省电 (720p) / 高清均衡 (900p) / 1080P / 视网膜高清 (按屏幕上限适配) / 自定义分辨率，支持全屏启动与 `⌘F` 随时切换。
- **原生声音、键鼠与手柄**：
  - 48 kHz 立体声 AudioToolbox 原生音频输出（支持一键静音）。
  - 内置原神专属键鼠游玩模式（`Tab` / `F1` 切换）与视角灵敏度调节。
  - 蓝牙/有线直连 Xbox、PS4 / PS5 DualSense、Switch Pro 手柄即插即用。
- **资源存储管理**：支持将 35 GB+ 游戏资源放在外接硬盘或直接指向已有目录免重复下载，并提供「清理临时缓存（保留资源与登录态）」及实时日志导出。

---

## 与传统安卓模拟器的区别

| 维度 | 传统模拟器（虚拟机架构） | GenshinBiliMac（原生直译架构） |
| :--- | :--- | :--- |
| 运行方式 | 需启动完整 Linux/Android 虚拟机 | 单一原生 macOS ARM64 进程直跑游戏 |
| 启动耗时 | 约 30–60 秒 | 约 10 秒直达登录界面 |
| 内存占用 | 虚拟机固定划走数 GB 内存 | 仅占用原神自身运行内存 |
| 图形性能 | 跨 VM 虚拟化 GPU 桥接 | 直连 Apple Silicon Metal（Vulkan 1.2 / ANGLE） |
| 音频手柄 | 经虚拟机虚拟声卡与虚拟外设转发 | 直连 macOS AudioToolbox 与 GameController |

---

## 系统要求

- **Mac 机型**：Apple Silicon（M1 / M2 / M3 / M4 全系，仅 `arm64`）
- **系统版本**：macOS 13.0 (Ventura) 及以上
- **磁盘空间**：应用本身约 130 MB；游戏内下载的完整资源约 35–40 GB

---

## 安装与使用

1. 从 [Releases](../../releases) 下载 `GenshinBiliMac-1.0.6-arm64.dmg`。
2. 双击打开 DMG，将 `GenshinBiliMac.app`（显示名称：**原神 B服**）拖入 `Applications`（应用程序）。
3. **首次打开解除隔离属性**（开源自签名应用未购买 Apple 开发者公证）：
   ```bash
   xattr -cr /Applications/GenshinBiliMac.app
   ```
4. 双击打开 **原神 B服**：
   - 如已从 [B站游戏中心](https://www.biligame.com/detail/?id=103496) 下载官方 APK 到「下载」目录，启动器会自动识别并校验；也可以手动选择或直接拖入窗口。
   - 选择画质档位，点击 **「启动原神」** 即可。

---

## 操控快捷键

### 键盘 + 鼠标

| 按键 | 功能 |
| :--- | :--- |
| `Tab` / `F1` | 切换 **键鼠游玩模式** ↔ **普通鼠标/打字模式**（登录或扫码时保持普通模式） |
| `Esc` | 退出键鼠模式 / 触发返回 |
| 按住 `Option (⌥)` | 键鼠模式下临时唤出鼠标指针点击界面 |
| `W / A / S / D` | 人物移动 |
| 鼠标移动 / 右键拖动 | 镜头视角旋转 |
| 鼠标左键 | 普攻（长按重击） |
| 鼠标右键 / `Shift` | 冲刺 / 闪避 |
| `Space` | 跳跃 / 展开风之翼滑翔 |
| `E` / `Q` / `F` | 元素战技 / 元素爆发 / 交互拾取 |
| `1` / `2` / `3` / `4` | 切换小队角色 1–4 |
| `M` / `B` / `C` | 大地图 / 背包 / 角色面板 |
| `⌘F` / `⌘Q` | 切换全屏 / 退出原神 |

### 实体手柄（自动识别）

左摇杆移动 · 右摇杆视角 · `B / R2` 普攻/重击 · `A` 跳跃滑翔 · `R1` 冲刺 · `X` 元素战技 · `Y` 元素爆发 · `L1` 交互拾取 · 方向键切换角色 1–4 · `Menu` 派蒙菜单。

---

## 从源码自行编译

前置环境：Apple Silicon Mac + `xcode-select --install` + `brew install molten-vk` + ANGLE (`libEGL.dylib` / `libGLESv2.dylib`) + AOSP APEX 运行时 (`java-runtime/`、`android-system/`) + `husk-framework.dex`。

**CI（GitHub Actions）**：推送到 `main` 会自动构建 DMG 并做签名/版本/`minos 13.0` 门禁校验；推送 `vX.Y.Z` tag 会自动发布 GitHub Release（DMG、sha256、源码包，发布说明取自仓库根 `RELEASE_NOTES.md`，发版前记得更新）。CI 所需的预编译资源包以固定 Release 附件（`runtime-assets-vN`）提供，内容与来源见 [docs/RUNTIME-ASSETS-PROVENANCE.md](docs/RUNTIME-ASSETS-PROVENANCE.md)；若配置了 Developer ID 公证 secrets 则自动改为签名 + 公证构建（未配置时保持 ad-hoc 签名）。

```bash
# 1. 拉取上游 Leviidev/Husk 并应用本项目的 macOS 补丁
./scripts/apply-husk-patch.sh

# 2. 编译 husk-framework.dex（需 JDK 17 与 Android r8.jar）
HUSK_JDK=/Library/Java/JavaVirtualMachines/temurin-17.jdk/Contents/Home \
HUSK_D8=$HOME/Library/Android/sdk/cmdline-tools/latest/lib/r8.jar \
  ./vendor/Husk/src/java-framework/build.sh
mkdir -p runtime
cp ./vendor/Husk/src/java-framework/build/husk-framework.dex runtime/

# 3. 放入 runtime/java-runtime、runtime/android-system 后一键构建并打包 DMG
./scripts/build-dmg.sh
```

---

## 已知限制

- **联机语音（麦克风）当前不支持**：当前音频兼容层仅实现音频输出，且默认通过 `TL_SKIP` 跳过腾讯 GME 语音库（`libgmesdk.so`、`libTencentGME.so`）；`NSMicrophoneUsageDescription` 仅作防 TCC 闪退兜底。
- **开源版默认采用 ad-hoc 自签名**：未配置 Apple Developer 公证前，首次安装打开需在终端执行 `xattr -cr /Applications/GenshinBiliMac.app`。
- **系统版本覆盖**：二进制均以 `minos 13.0` 构建，目前仅在最新 macOS 上完成实机验证，macOS 13–15 尚未在真机上完整实测。

---

## 开源协议与致谢

本项目基于 [Leviidev/Husk](https://github.com/Leviidev/Husk) 构建，采用 **GNU General Public License v2.0 or later (GPL-2.0-or-later)** 协议开源，详见 [LICENSE](LICENSE) 与 [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md)。
