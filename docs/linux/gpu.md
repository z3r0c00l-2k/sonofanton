# GPU: Mali-G78 OpenCL

> Status: **implemented 2026-12-07** — OpenCL 3.0 compute works from the Debian
> root. Display/DRM is still out of scope.

The phone's Mali-G78 is usable for compute from glibc: OpenCL 3.0 runs through
libhybris on the stock Samsung blob, and Immich's machine-learning container
runs its ArmNN **GpuAcc** backend on it. There is no native Linux `libmali.so`
for this blob, and no DRM/display stack; this page covers the compute path only.

## What works, what does not

| Capability | State |
|---|---|
| OpenCL 3.0 (`cl_khr_*`, `cl_arm_*`) | works, arm64, `Mali-G78 r0p1` |
| Kernel compilation + execution | works (`test_opencl`, ArmNN models) |
| Vulkan | no libhybris wrapper built |
| EGL/GLES windowing | no display; not pursued |
| Video decode/encode via blob | not attempted |

Measured identity:

```
CL_PLATFORM_NAME:    ARM Platform
CL_DEVICE_NAME:      Mali-G78 r0p1
CL_DEVICE_VERSION:   OpenCL 3.0 v1.r38p0-01eac0-mbs2v41_0.4ef6e1c9ba431853d05b271234c3d1c5
CL_DRIVER_VERSION:   3.0
CL_DEVICE_MAX_COMPUTE_UNITS: 14
```

## Why the vendor blob through libhybris

The device ships an Android/Bionic OpenCL implementation inside the vendor
`libGLES_mali.so` (`r38p0`). There is no glibc build of it, and Mesa's Panfrost
or Rusticl path is not a drop-in for the vendor OpenCL extensions ArmNN expects.

The way through is the same one used by Halium/Droidian: keep the Android blob,
give it the Android linker and a **hybris-patched Bionic libc** from inside a
glibc process, and speak OpenCL through a glibc-ABI wrapper. Stock Bionic does
not work — libhybris crashes in `libc.so` at TLS (`tpidr_el0`, `si_addr=0x820`).

## Architecture

```
glibc process (Immich ML / test_opencl)
  |
  +-- libOpenCL.so.1        libhybris wrapper, glibc ABI
        |
        +-- libhybris-common.so.1
        +-- q.so            Android linker plugin (HYBRIS_LINKER_DIR)
              |
              +-- /system/bin/linker64          patched Bionic (API 30)
              +-- /system/lib64/libc.so         patched: hybris TLS, no GWP-ASan
              +-- /system/lib64/libm.so, libdl.so, libdl_android.so
              +-- /vendor/lib64/egl/libGLES_mali.so   Samsung r38p0 blob
                    |
                    +-- /dev/mali0 -> mali_kbase -> Mali-G78
```

## Components on the Debian root

Paths are the ones used on the device; any layout works as long as the container
mounts match.

| Path | Role |
|---|---|
| `/opt/r9s-gpu/pdx206-system/system` | patched Bionic root, mounted at `/system` |
| `/opt/r9s-gpu/android-libs/vendor` | vendor blob + dependencies, mounted at `/vendor` |
| `/opt/r9s-gpu/libhybris` | libhybris build tree and `.libs` |
| `/opt/r9s-gpu/hybris-container` | `libOpenCL.so.1`, `libmali.so` alias, `libhybris-common.so.1`, `q.so` |
| `/opt/r9s-gpu/bionic-patched` | staged Bionic outputs and the install script |

The vendor blob is proprietary and is **not** in this repository. Extract it
from your own firmware; every `NEEDED` library it declares must be present in
the Android root.

## Building the Bionic userspace

AOSP 11 (`android-11.0.0_r48`, `aosp_arm64-userdebug`) with the eight
`hybris-patches/bionic` patches (bionic HEAD `3a7c781` = stock `673bb02` + the
series). Only four libraries are built:

```sh
# in the AOSP tree, after applying the patches
ALLOW_MISSING_DEPENDENCIES=true m -j8 libc libdl libm libdl_android
```

Two tree settings are required because the checkout has no `art/` and is pruned:

```make
# build/make/core/board_config.mk
ifeq ($(HOST_OS),linux)
  WITH_DEXPREOPT := false
  WITH_DEXPREOPT_BOOT_IMG_AND_SYSTEM_SERVER_ONLY := true
endif
```

`ALLOW_MISSING_DEPENDENCIES=true` lets test-only modules reference pruned trees.
The outputs are `out/target/product/generic_arm64/system/lib64/{libc,libm,libdl,
libdl_android,ld-android}.so`; install them into the Android root with the
original files kept as `*.stock-*`.

## Building libhybris

Build for the target arch and API, with the wrapper DSOs marked `NODELETE`:

```sh
# hybris/configure.ac, after AM_PROG_AS
case "${host_os:-$(uname -s | tr "[:upper:]" "[:lower:]")}" in
  linux*) LDFLAGS="$LDFLAGS -Wl,-z,nodelete" ;;
esac
```

```sh
./configure --enable-arch=arm64 \
  --with-android-headers=<headers for API 30> --prefix=/opt/r9s-gpu/install
make -C common -j4 && make -C opencl -j4
```

The flag matters: without it, `dlclose()` unmaps the wrappers while the blob
still has exit-time callbacks, and the process crashes after `main()` returns.

## Running it in a container

Immich's `release-armnn` image is the reference consumer. Its ANN loader checks
`CDLL("libmali.so")`, so `libmali.so` in the bridge directory is a symlink to the
OpenCL wrapper.

```yaml
services:
  immich-machine-learning:
    image: ghcr.io/immich-app/immich-machine-learning:release-armnn
    pid: host                       # kbase resolves the caller by PID
    devices: ["/dev/mali0"]
    environment:
      LD_LIBRARY_PATH: /opt/hybris:/opt/armnn
      HYBRIS_LINKER_DIR: /opt/hybris
    volumes:
      - /opt/r9s-gpu/hybris-container:/opt/hybris:ro
      - /opt/r9s-gpu/pdx206-system/system:/system:ro
      - /opt/r9s-gpu/android-libs/vendor:/vendor:ro
      - /dev/null:/etc/ld.so.preload:ro       # see failure modes
```

Two non-obvious mounts are load-bearing: `/system` must be the **patched** root,
and `/etc/ld.so.preload` must be masked if the image preloads mimalloc.

Any other glibc container can share the same recipe; the GPU is time-shared, not
partitioned. See [sharing and porting](#sharing-and-porting) below.

## Verification

```sh
# OpenCL identity (from a container or a native probe)
clinfo 2>/dev/null || <probe>: clGetDeviceIDs -> 1, CL_DEVICE_NAME = Mali-G78 r0p1

# kernel side
cat /sys/kernel/gpu/gpu_clock          # 0 idle, 767000/858000 under load
cat /sys/kernel/gpu/gpu_busy           # percent
cat /sys/class/thermal/thermal_zone3/temp          # G3D

# consumer side
docker logs <ml-container> 2>&1 | grep -E 'Loading ANN|Loaded ANN'
```

`test_opencl` printing `Result: OpenCL Success!` is the shortest proof that the
whole chain (wrapper, linker, Bionic, blob, kbase) is sound.

## Performance and thermals

Measured with the r38p0 blob:

| Work | Shape | ms/inference |
|---|---|---|
| CLIP ViT-B-32 visual | 1×3×224×224 | 85 |
| buffalo_l detection | 1×3×640×640 | 55 |
| buffalo_l recognition | 1×3×112×112 | 55 |

Warm CLIP request over HTTP: 99 ms. First use of a model pays its `.armnn`
download (465 MB for CLIP visual).

Thermal envelope under 6 minutes of continuous CLIP requests (2,863 requests,
GPU busy 58 % average):

| Metric | Result |
|---|---|
| GPU clock | 858 MHz initially, **767 MHz for 146/179 samples** |
| `thermal-gpufreq-0` | cooling state 1 for 134/179 samples |
| `G3D` max / steady | **88 °C peak**, 82–83 °C steady |
| CPU BIG / CP max | 86 °C / 86 °C |
| Shutdowns | none |

The kernel throttles; nothing needs to be configured. `thermal_zone3` (`G3D`)
has trips at 88 °C (passive) and 95 °C (active), `policy=step_wise`, and an
8-step `thermal-gpufreq-0` cooling device. `dvfs_max_lock` exists if a hard cap
is ever wanted.

## Limits

- **Compute only.** No DRM/display, so EGL/GLES windowing and hardware video are
  not part of this path.
- **Per-model artifacts.** Immich only uses the GPU where the model repository
  ships a usable `.armnn`; CLIP visual and `buffalo_l` detection/recognition do,
  CLIP textual falls back to ONNX/CPU, and `buffalo_s` recognition's artifact
  fails to load (unsupported grouped convolution, no CPU fallback in Immich's
  `ann.cpp`).
- **One GPU, shared.** No partitioning; concurrent consumers share thermal and
  memory budgets.
- **Blob and Bionic are a pair.** Mixing a vendor blob with a Bionic from an
  unrelated Android release usually fails at load, not at compute.

## Sharing and porting

- **Another container on this device:** reuse the compose block above. Keep
  `pid: host`, `/dev/mali0`, the bridge dir and the patched `/system`. `libhybris`
  and the bridge dir are read-only and safe to share.
- **Another Android device:** the four device-specific pieces are the kernel
  driver (`/dev/mali0` for Mali, `/dev/kgsl-3d0` for Adreno), the vendor blob,
  the Bionic userspace of the blob's Android release, and the libhybris linker
  plugin that matches that release. Test in stages: `test_opencl`, then the
  consumer.
- **Another host/accelerator:** Immich ML is stateless apart from its model
  cache; pointing the server at a new machine is a URL change. The `.armnn`
  cache does not transfer to CUDA/OpenVINO.
- **Freeing the GPU:** `docker compose stop` on the ML service; the kernel powers
  the GPU down within seconds (`gpu_clock` reads 0).

## Failure modes worth knowing

1. **A TLS-touching preload corrupts the stack canary.** The armnn image ships
   `/etc/ld.so.preload` → `libmimalloc.so`. Its thread-local writes land on
   glibc's `TP+0x28`, which Bionic libraries also read as their stack canary;
   the blob then aborts with `stack corruption detected` on the first workload.
   Mask `/etc/ld.so.preload` with `/dev/null`.
2. **`dlclose` + exit.** Without `-Wl,-z,nodelete`, unloading the wrapper leaves
   the blob's exit-time callbacks dangling and the process segfaults after
   `main()`.
3. **Private PID namespace.** kbase logs `Failed to get pid pointer` and context
   creation fails; the container needs `pid: host`.
4. **Stock Bionic.** The device's own libc is not patched for libhybris TLS and
   crashes at `tpidr_el0`; use the hybris build.

## Licensing and distribution

The Samsung GPU blob, the vendor libraries and the firmware are proprietary and
are not distributed with this repository. The scripts and patches here describe
how to use a blob you already own; every user must supply their own.
