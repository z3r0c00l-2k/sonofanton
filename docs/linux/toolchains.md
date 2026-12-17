# Toolchains

The standalone toolchains are not in the repository. They unpack to about
15 GB and `linux/toolchains/` is ignored by Git. Fetch them with the helper
script or the manual commands below; all paths are relative to `linux/`.

The full recovery build (`tools/build-recovery.sh`, `m ... recoveryimage`) uses
the LineageOS tree's own prebuilt clang `clang-r563880c` (21.0.0) and does not
need this directory. The standalone toolchains are for the host-side kernel
build and for CFI-enforcement experiments.

| Directory | Tool | Source |
| --- | --- | --- |
| `toolchains/LLVM-21.1.0-Linux-X64` | Upstream LLVM 21.1.0 (`clang`, `ld.lld`, ...) | GitHub release `llvmorg-21.1.0`, asset `LLVM-21.1.0-Linux-X64.tar.xz` (1906 MB) |
| `toolchains/android-clang-r547379` | AOSP Android clang r547379 (20.0.0), build ID `13174946` | `platform/prebuilts/clang/host/linux-x86` at `70a12c4fe88940ab2b0e6d763492dffa2f07e15a`, path `clang-r547379` |

Android clang `r563880c` (21.0.0), the revision in the running kernel's build
string, is not on AOSP `main`; it ships inside the LineageOS tree
(`prebuilts/clang/host/linux-x86/clang-r563880c`) and arrives with the sync
described in [build.md](build.md).

## Helper script

```bash
tools/fetch-toolchains.sh             # both
tools/fetch-toolchains.sh llvm        # LLVM 21.1.0 only
tools/fetch-toolchains.sh android     # Android clang r547379 only
```

The script skips a toolchain that already has `bin/clang`, downloads into
`toolchains/`, extracts, and prints each `clang --version`.

## Manual download

```bash
mkdir -p toolchains

# LLVM 21.1.0, extracts to toolchains/LLVM-21.1.0-Linux-X64
curl -fL -o /tmp/LLVM-21.1.0-Linux-X64.tar.xz \
  https://github.com/llvm/llvm-project/releases/download/llvmorg-21.1.0/LLVM-21.1.0-Linux-X64.tar.xz
tar -xJf /tmp/LLVM-21.1.0-Linux-X64.tar.xz -C toolchains
rm /tmp/LLVM-21.1.0-Linux-X64.tar.xz

# Android clang r547379; the archive is flat, so extract into a named directory
mkdir -p toolchains/android-clang-r547379
curl -fL 'https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/70a12c4fe88940ab2b0e6d763492dffa2f07e15a/clang-r547379.tar.gz' \
  | tar -xz -C toolchains/android-clang-r547379
```

## Verify

```bash
toolchains/LLVM-21.1.0-Linux-X64/bin/clang --version
# clang version 21.1.0 (https://github.com/llvm/llvm-project 3623fe661ae35c6c80ac221f14d85be76aa870f1)

toolchains/android-clang-r547379/bin/clang --version
# Android (13174946, +pgo, +bolt, +lto, +mlgo, based on r547379) clang version 20.0.0

cat toolchains/android-clang-r547379/AndroidVersion.txt   # 20.0.0
```

## Use

```bash
TOOLCHAIN=$PWD/toolchains/LLVM-21.1.0-Linux-X64 JOBS=6 tools/build-kernel.sh
```

Kernel and modules must come from the same toolchain. See
[architecture.md](architecture.md) for the CFI finding and
[operations.md](operations.md) for the build and verification commands. To try
the Android clang, pass
`TOOLCHAIN=$PWD/toolchains/android-clang-r547379`; any toolchain has to clear
the boot gate on the device.

`toolchains/` is ignored, so `rm -rf toolchains` only deletes local downloads.
