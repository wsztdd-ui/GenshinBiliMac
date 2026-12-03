# 第三方组件与许可证（Third-Party Licenses & Attribution）

GenshinBiliMac 基于以下开源组件构建与分发。随 DMG 发布的应用包内亦附带许可证文本（`GenshinBiliMac.app/Contents/Resources/LICENSE`、`THIRD_PARTY_LICENSES.md` 与 `licenses/`）。预编译资源的具体来源与版本见 [docs/RUNTIME-ASSETS-PROVENANCE.md](docs/RUNTIME-ASSETS-PROVENANCE.md)。

| 组件 | 分发形式与版本 | 许可证 | 上游 |
| --- | --- | --- | --- |
| [Husk](https://github.com/Leviidev/Husk)（ARM64 翻译层，含 AOSP ART 粘合） | 源码经 `patches/husk-mac.patch` 修改后编译为 `MacOS/genshin-runtime`（上游 base `29abb512`）；`java-framework` 编译为 `Resources/husk-framework.dex` | GPL-2.0-or-later（见 `LICENSE`） | github.com/Leviidev/Husk |
| [MoltenVK](https://github.com/KhronosGroup/MoltenVK) | `Frameworks/libMoltenVK.dylib`（1.4.2，构建时取自 Homebrew `molten-vk`） | Apache-2.0（全文见 `licenses/Apache-2.0.txt`） | github.com/KhronosGroup/MoltenVK |
| [ANGLE](https://chromium.googlesource.com/angle/angle)（Chromium，Metal 后端） | `Frameworks/libEGL.dylib` + `Frameworks/libGLESv2.dylib`（提取自 CEF 系应用的预编译产物，原始来源见 provenance 文档） | BSD-3-Clause（含 Apache-2.0 组件；全文见 `licenses/BSD-3-Clause.txt`） | chromium.googlesource.com/angle/angle |
| AOSP ART APEX（`com.android.art`） | `Resources/java-runtime/com.android.art/`：core-oj.jar、core-libart.jar、okhttp.jar、bouncycastle.jar、apache-xml.jar 与 `lib64/*.so`（libc++、libopenjdk、libnativehelper、libexpat 等） | Apache-2.0；libc++ 为 Apache-2.0 + LLVM 例外；okhttp 为 Apache-2.0；Bouncy Castle 为 MIT 风格许可证；expat 为 MIT | source.android.com |
| AOSP 国际化（`com.android.i18n`，[ICU](https://icu.unicode.org)） | core-icu4j.jar、`icudt76l.dat`（ICU 76）、libicu*.so | ICU 许可证（全文见 `licenses/ICU.txt`） | icu.unicode.org |
| AOSP conscrypt（`com.android.conscrypt`，[BoringSSL](https://chromium.googlesource.com/boringssl)） | conscrypt.jar、libcrypto.so、libssl.so、libjavacrypto.so | Apache-2.0；BoringSSL 为 OpenSSL/BSD-3 混合 | chromium.googlesource.com/boringssl |
| AOSP tzdata（`com.android.tzdata`） | `Resources/java-runtime/com.android.tzdata/` | Apache-2.0 | source.android.com |
| `framework-res.apk`、`org.apache.http.legacy.jar` | `Resources/java-runtime/` 内 | Apache-2.0 | source.android.com |
| AOSP 字体 | `Resources/android-system/fonts/`（204 个，无 CJK）：Noto 系列（Google/Monotype）、Roboto、以及 Source Sans Pro、Carrois Gothic SC、Cutive Mono、Coming Soon、Dancing Script 等 | Noto/Roboto 及多数字体为 OFL-1.1（全文见 `licenses/OFL-1.1.txt`），部分为 Apache-2.0；字体文件内嵌原始版权元数据 | fonts.google.com / AOSP |
| AOSP 根证书库 | `Resources/android-system/cacerts/`（143 个 PEM 根证书） | 各 CA 所有者条款（随 AOSP 分发） | source.android.com |

## 本项目修改声明

对上游 Husk 的全部修改以 `patches/husk-mac.patch` 随本仓库分发，基于 GPL-2.0-or-later 授权；任何人可依 GPL 条款获取补丁并自行构建。

## 免责声明

本项目及发布物不包含、也从不分发任何《原神》游戏客户端（APK）、游戏资源或账号数据。"Genshin Impact" / 《原神》是 miHoYo / Cognosphere 的注册商标；Bilibili 是 Bilibili Inc. 的注册商标。本项目仅为操作系统 ABI / Metal 图形 / 音频兼容层，不修改游戏逻辑，不绕过任何反作弊或保护机制。使用非官方客户端存在账号风险，请自行评估。
