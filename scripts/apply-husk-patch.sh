#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Clone upstream Leviidev/Husk at the tested base commit and apply patches/husk-mac.patch.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
VENDOR_HUSK="$REPO_ROOT/vendor/Husk"
UPSTREAM_URL="https://github.com/Leviidev/Husk.git"
BASE_COMMIT="29abb512d81bf8cc08babcbe7f7007cb557208ef"

mkdir -p "$REPO_ROOT/vendor"
if [ -d "$VENDOR_HUSK/.git" ]; then
  echo "==> Updating existing $VENDOR_HUSK..."
  git -C "$VENDOR_HUSK" fetch origin --depth 1 "$BASE_COMMIT"
  git -C "$VENDOR_HUSK" checkout --force "$BASE_COMMIT"
  git -C "$VENDOR_HUSK" clean -fd
else
  echo "==> Cloning Leviidev/Husk ($BASE_COMMIT)..."
  git clone --depth 1 "$UPSTREAM_URL" "$VENDOR_HUSK"
  git -C "$VENDOR_HUSK" fetch --depth 1 origin "$BASE_COMMIT" || true
  git -C "$VENDOR_HUSK" checkout --force "$BASE_COMMIT"
fi

ACTUAL_HEAD="$(git -C "$VENDOR_HUSK" rev-parse HEAD)"
if [ "$ACTUAL_HEAD" != "$BASE_COMMIT" ]; then
  echo "ERROR: Husk HEAD ($ACTUAL_HEAD) does not match expected BASE_COMMIT ($BASE_COMMIT)." >&2
  exit 1
fi

echo "==> Applying patches/husk-mac.patch..."
git -C "$VENDOR_HUSK" apply --check "$REPO_ROOT/patches/husk-mac.patch"
git -C "$VENDOR_HUSK" apply "$REPO_ROOT/patches/husk-mac.patch"

echo "✅ Patched Husk ready at $VENDOR_HUSK"
echo "Next steps:"
echo "  1. Build husk-framework.dex:  HUSK_JDK=... HUSK_D8=... $VENDOR_HUSK/src/java-framework/build.sh"
echo "  2. Install MoltenVK:          brew install molten-vk"
echo "  3. Place java-runtime/ & android-system/ in $REPO_ROOT/runtime/"
echo "  4. Build .app & .dmg:         $SCRIPT_DIR/build-dmg.sh"
