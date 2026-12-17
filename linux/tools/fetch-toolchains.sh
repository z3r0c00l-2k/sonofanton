#!/usr/bin/env bash
# Fetch the standalone host toolchains into linux/toolchains/.
#
#   tools/fetch-toolchains.sh             both
#   tools/fetch-toolchains.sh llvm        upstream LLVM 21.1.0
#   tools/fetch-toolchains.sh android     AOSP Android clang r547379
#
# toolchains/ is ignored and not in the repository. See docs/linux/toolchains.md
# for what each toolchain is used for and the manual download commands.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="$ROOT/toolchains"

LLVM_DIR="LLVM-21.1.0-Linux-X64"
LLVM_URL="https://github.com/llvm/llvm-project/releases/download/llvmorg-21.1.0/${LLVM_DIR}.tar.xz"

# platform/prebuilts/clang/host/linux-x86 main at this commit, path
# clang-r547379. The archive is flat (AndroidVersion.txt at the root), so it
# is extracted into a named directory.
ANDROID_DIR="android-clang-r547379"
ANDROID_PIN="70a12c4fe88940ab2b0e6d763492dffa2f07e15a"
ANDROID_URL="https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/${ANDROID_PIN}/clang-r547379.tar.gz"

usage() {
    cat <<'EOF'
usage: tools/fetch-toolchains.sh [all|llvm|android]

  all       both toolchains (default)
  llvm      LLVM 21.1.0 Linux X64 from the upstream release
  android   Android clang r547379 from AOSP prebuilts
EOF
}

need() {
    command -v "$1" >/dev/null 2>&1 || { echo "missing prerequisite: $1" >&2; exit 1; }
}

fetch_llvm() {
    local out="$DEST/$LLVM_DIR"
    if [ -x "$out/bin/clang" ]; then
        echo "llvm: already present at $out"
    else
        echo "llvm: downloading $LLVM_URL"
        curl -fL --retry 3 --retry-delay 2 -o "$TMP/${LLVM_DIR}.tar.xz" "$LLVM_URL"
        tar -xJf "$TMP/${LLVM_DIR}.tar.xz" -C "$TMP"
        rm -f "$TMP/${LLVM_DIR}.tar.xz"
        rm -rf "$out"
        mv "$TMP/$LLVM_DIR" "$out"
    fi
    echo -n "llvm: "
    "$out/bin/clang" --version | head -1
}

fetch_android() {
    local out="$DEST/$ANDROID_DIR"
    if [ -x "$out/bin/clang" ]; then
        echo "android: already present at $out"
    else
        echo "android: downloading $ANDROID_URL"
        curl -fL --retry 3 --retry-delay 2 -o "$TMP/android.tar.gz" "$ANDROID_URL"
        mkdir -p "$TMP/android"
        tar -xzf "$TMP/android.tar.gz" -C "$TMP/android"
        rm -f "$TMP/android.tar.gz"
        rm -rf "$out"
        mv "$TMP/android" "$out"
    fi
    echo -n "android: "
    "$out/bin/clang" --version | head -1
}

MODE="${1:-all}"
case "$MODE" in
    all|llvm|android) ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
esac

need curl
need tar
case "$MODE" in all|llvm) need xz ;; esac
case "$MODE" in all|android) need gzip ;; esac

mkdir -p "$DEST"
TMP="$DEST/.fetch-tmp.$$"
mkdir -p "$TMP"
trap 'rm -rf "$TMP"' EXIT

case "$MODE" in
    all) fetch_llvm; fetch_android ;;
    llvm) fetch_llvm ;;
    android) fetch_android ;;
esac

echo
echo "kernel build: TOOLCHAIN=\$PWD/toolchains/$LLVM_DIR JOBS=6 tools/build-kernel.sh"
