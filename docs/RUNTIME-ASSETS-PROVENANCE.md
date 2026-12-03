# Runtime Assets（CI 预编译资源包）来源与再生成说明

GitHub Actions 无法从公开源码复现 GenshinBiliMac 运行所需的全部预编译资源——上游 Husk 的抽取脚本依赖本地的 LineageOS 系统镜像、AOSP 构建产物和 CEF 系应用里的 ANGLE 二进制。因此 CI 使用固定（pin）的资源包 **`runtime-assets-vN`**（上传为本仓库 GitHub Release，标记为 prerelease 以免被误标为 Latest），其内容取自 **v1.0.5 发布 App 中实际分发的文件**，确保 CI 构建与已发布版本一致，且不再依赖任何一台特定开发机上的应用。

## 包内容与来源

| 包内路径 | 内容（大小） | 来源 |
| --- | --- | --- |
| `runtime/java-runtime/` | AOSP APEX 运行时（约 68 MB）：`com.android.art`（core-oj.jar、core-libart.jar、okhttp.jar、bouncycastle.jar、apache-xml.jar、lib64/*.so）、`com.android.i18n`（ICU 76，含 icudt76l.dat）、`com.android.conscrypt`（BoringSSL libcrypto.so / libssl.so）、`com.android.tzdata`、`framework-res.apk`、`org.apache.http.legacy.jar` | Husk 上游 `scripts/build_java_runtime.sh` 从 LineageOS/AOSP 预编译产物抽取（上游未发布所用镜像的精确 build 号）；v1.0.5 已移除冗余 dex |
| `runtime/android-system/` | AOSP 字体 204 个（Noto、Roboto 等，无 CJK）、`etc/fonts.xml`、`cacerts/` 143 个 PEM 根证书（约 27 MB） | Husk 上游 `scripts/build_android_system.sh` 从 LineageOS 系统镜像抽取 |
| `runtime/husk-framework.dex` | Husk java-framework + 本项目补丁的 R8/d8 编译产物（7.9 MB） | 由上游 `src/java-framework/build.sh` 构建（需 JDK 17 与 Android r8.jar ≥ 8.5），v1.0.5 时的构建产物 |
| `runtime/angle/libEGL.dylib`、`libGLESv2.dylib` | ANGLE（Chromium，Metal 后端）预编译二进制（约 6.9 MB） | 提取自构建当时本机 CEF 系应用（`scripts/build-dmg.sh` 候选序：`runtime/angle` → 飞书 Lark CEF 147.0.7727.149 → Steam CEF；具体原始来源未留痕，实机已无法复核）。本包取 v1.0.5 发布 App 内实际分发的二进制 |
| `runtime/molten-vk/libMoltenVK.dylib` | MoltenVK 1.4.2（5.3 MB） | 构建时取自 Homebrew `molten-vk`；本包取 v1.0.5 发布 App 内实际分发的二进制 |
| `husk-base-29abb512.tar.gz`（附件） | 上游 `Leviidev/Husk` 在 `29abb512d81bf8cc08babcbe7f7007cb557208ef` 的源码树快照 | `git archive` 生成；仅当 CI 克隆上游失败时作为回退输入 |

许可证明细见 [THIRD_PARTY_LICENSES.md](../THIRD_PARTY_LICENSES.md)。

## 完整性校验

- 包级：`.github/workflows/ci.yml` 中 `RUNTIME_ASSETS_SHA256` 固定了 `runtime-assets.tar.gz` 的 SHA-256，下载后强制校验。
- 文件级：包内 `runtime-assets.sha256` 为 `runtime/` 下逐文件 SHA-256 清单，CI 解压后以 `shasum --check` 全量校验。
- 升级资源包时必须同步更新 `RUNTIME_ASSETS_SHA256` 与 `RUNTIME_ASSETS_TAG`。

## 何时需要发布新版资源包（runtime-assets-v2+）

1. `patches/husk-mac.patch` 修改了 `src/java-framework/` 下的 Java 源码（需本地重建 dex 并重新打包）；
2. 主动升级 MoltenVK / ANGLE / AOSP 资源版本（建议同时在 README 记录新版本号）；
3. 上游 Husk base commit 变更（同时更新 `husk-base-*.tar.gz` 附件与 `scripts/apply-husk-patch.sh` 中的 `BASE_COMMIT`）。

## 再生成步骤

在持有 v1.0.5 发布 App（或新版 staging App）的机器上：

```bash
# 从仓库文档生成 PROVENANCE.txt 并打包（示例，实际命令以 scripts 为准）：
#  1. 将本文档复制为 PROVENANCE.txt
#  2. 从发布 App 拷出 java-runtime / android-system / husk-framework.dex /
#     libEGL.dylib / libGLESv2.dylib / libMoltenVK.dylib 至 runtime/ 对应位置
#  3. 生成逐文件 SHA-256 清单 runtime-assets.sha256
#  4. tar -czf runtime-assets.tar.gz runtime runtime-assets.sha256 PROVENANCE.txt
#  5. gh release create runtime-assets-v2 --prerelease <tarball 及其 sha256>
#  6. 更新 .github/workflows/ci.yml 的 RUNTIME_ASSETS_TAG / RUNTIME_ASSETS_SHA256

# Husk base 快照（回退用附件）：
git -C <Husk 克隆> archive --format=tar.gz \
  -o husk-base-29abb512.tar.gz 29abb512d81bf8cc08babcbe7f7007cb557208ef
```

## 已知限制

- ANGLE 二进制的原始 CEF 来源（飞书/Steam）已无法从本机复核，`docs` 与 `THIRD_PARTY_LICENSES.md` 均如实标注为"提取自 CEF 系应用，未留痕"；从本资源包起即以 v1.0.5 分发二进制为准，来源歧义不再影响后续构建。
- Husk 上游抽取的 AOSP/LineageOS 产物无法定位到精确系统版本号（上游未随镜像发布标识），已按实际检出的特征（ICU 76、tzdata 8/9）记录。
