#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Build a self-contained GenshinBiliMac.app (原神 B服专版) and compressed arm64 .dmg installer.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
WORKSPACE_ROOT="$(cd "$REPO_ROOT/.." && pwd)"

VERSION="${VERSION:-1.0.6}"
BUILD_NUM="${BUILD_NUM:-7}"
APP_NAME="GenshinBiliMac"

# Locate source components
HUSK_DIR="${HUSK_DIR:-}"
if [ -z "$HUSK_DIR" ]; then
  if [ -d "$REPO_ROOT/vendor/Husk" ]; then HUSK_DIR="$REPO_ROOT/vendor/Husk"
  elif [ -d "$WORKSPACE_ROOT/Husk" ]; then HUSK_DIR="$WORKSPACE_ROOT/Husk"
  else echo "ERROR: HUSK_DIR not found. Run scripts/apply-husk-patch.sh first or set HUSK_DIR." >&2; exit 1; fi
fi

JAVA_RUNTIME_DIR="${JAVA_RUNTIME_DIR:-}"
if [ -z "$JAVA_RUNTIME_DIR" ]; then
  if [ -d "$REPO_ROOT/runtime/java-runtime" ]; then JAVA_RUNTIME_DIR="$REPO_ROOT/runtime/java-runtime"
  elif [ -d "$WORKSPACE_ROOT/java-runtime" ]; then JAVA_RUNTIME_DIR="$WORKSPACE_ROOT/java-runtime"
  else echo "ERROR: JAVA_RUNTIME_DIR not found." >&2; exit 1; fi
fi

ANDROID_SYSTEM_DIR="${ANDROID_SYSTEM_DIR:-}"
if [ -z "$ANDROID_SYSTEM_DIR" ]; then
  if [ -d "$REPO_ROOT/runtime/android-system" ]; then ANDROID_SYSTEM_DIR="$REPO_ROOT/runtime/android-system"
  elif [ -d "$WORKSPACE_ROOT/android-system" ]; then ANDROID_SYSTEM_DIR="$WORKSPACE_ROOT/android-system"
  else echo "ERROR: ANDROID_SYSTEM_DIR not found." >&2; exit 1; fi
fi

FRAMEWORK_DEX="${FRAMEWORK_DEX:-}"
if [ -z "$FRAMEWORK_DEX" ]; then
  if [ -f "$REPO_ROOT/runtime/husk-framework.dex" ]; then FRAMEWORK_DEX="$REPO_ROOT/runtime/husk-framework.dex"
  elif [ -f "$WORKSPACE_ROOT/_mac_run/husk-framework.dex" ]; then FRAMEWORK_DEX="$WORKSPACE_ROOT/_mac_run/husk-framework.dex"
  else echo "ERROR: FRAMEWORK_DEX (husk-framework.dex) not found." >&2; exit 1; fi
fi

MOLTENVK_DYLIB="${MOLTENVK_DYLIB:-/opt/homebrew/lib/libMoltenVK.dylib}"
if [ ! -f "$MOLTENVK_DYLIB" ]; then
  echo "ERROR: libMoltenVK.dylib not found at $MOLTENVK_DYLIB (install via: brew install molten-vk)" >&2
  exit 1
fi

ANGLE_DIR="${ANGLE_DIR:-}"
if [ -z "$ANGLE_DIR" ]; then
  for cand in \
    "$REPO_ROOT/runtime/angle" \
    "/Applications/Lark.app/Contents/Frameworks/Lark Framework.framework/Versions/147.0.7727.149/Libraries" \
    "$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/Frameworks/Chromium Embedded Framework.framework/Versions/A/Libraries"; do
    if [ -f "$cand/libEGL.dylib" ] && [ -f "$cand/libGLESv2.dylib" ]; then
      ANGLE_DIR="$cand"
      break
    fi
  done
fi
if [ -z "$ANGLE_DIR" ] || [ ! -f "$ANGLE_DIR/libEGL.dylib" ] || [ ! -f "$ANGLE_DIR/libGLESv2.dylib" ]; then
  echo "ERROR: ANGLE libEGL.dylib / libGLESv2.dylib not found. Set ANGLE_DIR." >&2
  exit 1
fi

BUILD_DIR="$REPO_ROOT/build"
DIST_DIR="$REPO_ROOT/dist"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
DMG_STAGING="$BUILD_DIR/dmg-staging"
DMG_OUT="$DIST_DIR/${APP_NAME}-${VERSION}-arm64.dmg"

mkdir -p "$BUILD_DIR" "$DIST_DIR"

echo "==> [1/6] Building 原神 B服 SwiftUI Launcher (${APP_NAME})..."
swiftc -O -swift-version 5 -target arm64-apple-macosx13.0 \
  -file-prefix-map "$REPO_ROOT=/src/GenshinBiliMac" \
  "$REPO_ROOT/launcher/main.swift" \
  -framework AppKit -framework SwiftUI -framework Metal -framework UniformTypeIdentifiers \
  -o "$BUILD_DIR/${APP_NAME}"
strip -S "$BUILD_DIR/${APP_NAME}"

echo "==> [2/6] Building Genshin ARM64 Runtime (genshin-runtime)..."
# The runtime must target macOS 13.0 like the launcher; clang otherwise inherits
# the build host's OS version (e.g. minos 27.2), which dyld rejects on older Macs.
"$HUSK_DIR/tools/regress/build.sh" tools/javaapp-window.m "$BUILD_DIR/genshin-runtime" \
  -O2 -g0 -mmacosx-version-min=13.0 -ffile-prefix-map="$HUSK_DIR=/src/Husk"
strip -S "$BUILD_DIR/genshin-runtime"
if ! otool -l "$BUILD_DIR/genshin-runtime" | grep -q 'minos 13.0'; then
  echo "ERROR: genshin-runtime was not built with -mmacosx-version-min=13.0:" >&2
  otool -l "$BUILD_DIR/genshin-runtime" | grep -A4 LC_BUILD_VERSION >&2
  exit 1
fi

echo "==> [3/6] Generating AppIcon.icns..."
python3 "$SCRIPT_DIR/generate-icon.py" "$BUILD_DIR/AppIcon.icns"

echo "==> [4/6] Assembling ${APP_BUNDLE}..."
rm -rf "$APP_BUNDLE"
mkdir -p \
  "$APP_BUNDLE/Contents/MacOS" \
  "$APP_BUNDLE/Contents/Frameworks" \
  "$APP_BUNDLE/Contents/Resources"

sed \
  -e "s|__VERSION__|${VERSION}|g" \
  -e "s|__BUILD__|${BUILD_NUM}|g" \
  "$REPO_ROOT/launcher/Info.plist.template" > "$APP_BUNDLE/Contents/Info.plist"
printf 'APPL????' > "$APP_BUNDLE/Contents/PkgInfo"

cp "$BUILD_DIR/${APP_NAME}" "$APP_BUNDLE/Contents/MacOS/${APP_NAME}"
cp "$BUILD_DIR/genshin-runtime" "$APP_BUNDLE/Contents/MacOS/genshin-runtime"
chmod +x "$APP_BUNDLE/Contents/MacOS/${APP_NAME}" "$APP_BUNDLE/Contents/MacOS/genshin-runtime"
cp "$BUILD_DIR/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

# Ship license texts alongside the binaries (GPL §2 + third-party attribution)
cp "$REPO_ROOT/LICENSE" "$APP_BUNDLE/Contents/Resources/LICENSE"
cp "$REPO_ROOT/THIRD_PARTY_LICENSES.md" "$APP_BUNDLE/Contents/Resources/THIRD_PARTY_LICENSES.md"
cp -R "$REPO_ROOT/licenses" "$APP_BUNDLE/Contents/Resources/licenses"

# Bundled Frameworks with portable @rpath install_names
cp -L "$MOLTENVK_DYLIB" "$APP_BUNDLE/Contents/Frameworks/libMoltenVK.dylib"
cp -L "$ANGLE_DIR/libEGL.dylib" "$APP_BUNDLE/Contents/Frameworks/libEGL.dylib"
cp -L "$ANGLE_DIR/libGLESv2.dylib" "$APP_BUNDLE/Contents/Frameworks/libGLESv2.dylib"
chmod 755 "$APP_BUNDLE/Contents/Frameworks/"*.dylib

install_name_tool -id "@rpath/libMoltenVK.dylib" "$APP_BUNDLE/Contents/Frameworks/libMoltenVK.dylib"
install_name_tool -id "@rpath/libEGL.dylib" "$APP_BUNDLE/Contents/Frameworks/libEGL.dylib"
install_name_tool -id "@rpath/libGLESv2.dylib" "$APP_BUNDLE/Contents/Frameworks/libGLESv2.dylib"

# Bundled Android ART Runtime, Husk Framework DEX, Fonts & CA Certs
cp -R "$JAVA_RUNTIME_DIR" "$APP_BUNDLE/Contents/Resources/java-runtime"
# Remove unused duplicate framework dex files from java-runtime (runtime uses Resources/husk-framework.dex)
rm -f "$APP_BUNDLE/Contents/Resources/java-runtime/husk-framework.dex" \
      "$APP_BUNDLE/Contents/Resources/java-runtime/husk-framework-core.dex"
cp -R "$ANDROID_SYSTEM_DIR" "$APP_BUNDLE/Contents/Resources/android-system"
cp "$FRAMEWORK_DEX" "$APP_BUNDLE/Contents/Resources/husk-framework.dex"

# Fix conscrypt cacerts symlink to relative path inside Resources/
rm -rf "$APP_BUNDLE/Contents/Resources/java-runtime/com.android.conscrypt/cacerts"
ln -s "../../android-system/cacerts" "$APP_BUNDLE/Contents/Resources/java-runtime/com.android.conscrypt/cacerts"

find "$APP_BUNDLE" -name ".DS_Store" -delete || true
xattr -cr "$APP_BUNDLE" || true

echo "==> [4.5/6] Privacy sanity check (ensuring zero host username/path leaks)..."
if grep -rn "/Users/${USER}" "$APP_BUNDLE" >/dev/null 2>&1; then
  echo "ERROR: Local user path (/Users/${USER}) leaked into $APP_BUNDLE!" >&2
  grep -rn "/Users/${USER}" "$APP_BUNDLE" >&2
  exit 1
fi

echo "==> [5/6] Ad-hoc signing & verifying ${APP_BUNDLE}..."
for f in "$APP_BUNDLE/Contents/Frameworks/"*.dylib; do
  codesign --force --sign - "$f"
done
codesign --force --sign - "$APP_BUNDLE/Contents/MacOS/genshin-runtime"
codesign --force --sign - "$APP_BUNDLE/Contents/MacOS/${APP_NAME}"
codesign --force --sign - "$APP_BUNDLE"
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

echo "==> [6/6] Packaging compressed DMG (${DMG_OUT})..."
rm -rf "$DMG_STAGING" "$DMG_OUT" "${DMG_OUT}.sha256"
mkdir -p "$DMG_STAGING"
cp -R "$APP_BUNDLE" "$DMG_STAGING/"
ln -s /Applications "$DMG_STAGING/Applications"

cat > "$DMG_STAGING/原神B服-安装说明.txt" <<'EOF'
《原神》B服 Apple Silicon 原生启动器 (GenshinBiliMac)
====================================================

1. 安装方法：
   将 GenshinBiliMac.app（显示名称：原神 B服）拖入右侧 Applications 文件夹。

2. 首次打开若提示"无法验证开发者"或"已损坏"：
   因开源版本使用本地自签名（未购买 Apple Developer 公证），请在「终端」运行：
     xattr -cr /Applications/GenshinBiliMac.app
   随后双击即可正常打开。

3. 准备 B服官方安装包：
   本应用不包含任何游戏文件。请前往 B站游戏中心下载《原神》官方 Android ARM64 APK：
     https://www.biligame.com/detail/?id=103496
   打开启动器后会自动扫描「下载」目录中的 ys_*.apk，也可手动拖入。

4. 操控快捷键：
   - Tab / F1：切换 键鼠游玩模式 ↔ 普通鼠标/打字模式
   - Esc：退出键鼠模式 / 触发返回
   - ⌘F：切换全屏
   - 支持 Xbox / PS4 / PS5 DualSense / Switch Pro 手柄蓝牙或有线即插即用

开源协议：GPL-2.0-or-later（基于 Leviidev/Husk）
完整开源许可证与第三方组件说明见应用包内 Resources/LICENSE、Resources/THIRD_PARTY_LICENSES.md 与 Resources/licenses/
EOF

# Keep a copy for the CI notarization re-pack step (.github/workflows/ci.yml)
cp "$DMG_STAGING/原神B服-安装说明.txt" "$BUILD_DIR/原神B服-安装说明.txt"

hdiutil create \
  -volname "GenshinBiliMac ${VERSION}" \
  -srcfolder "$DMG_STAGING" \
  -ov -format UDZO -imagekey zlib-level=9 \
  "$DMG_OUT"

(cd "$DIST_DIR" && shasum -a 256 "$(basename "$DMG_OUT")" > "$(basename "$DMG_OUT").sha256")
rm -rf "$DMG_STAGING"

echo ""
echo "✅ Build complete!"
ls -lh "$APP_BUNDLE" "$DMG_OUT" "${DMG_OUT}.sha256"
cat "${DMG_OUT}.sha256"
