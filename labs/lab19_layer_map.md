In this lab we map where every part of our image comes from, and where the parts of the two official BeagleY-AI images come from. For every layer in `kas-project.yml` we find what it gives the image, remove the one that gives nothing and prove that the image did not change. Then we read how TI assembles its Edge AI SDK, take both official images apart on the host, boot the TI image on the board and compare it with ours. The result is a table of features with their source and a decision for each one; it is the input of the planned series on TI firmware and accelerators.

---

# Lab No. 19: Layer map: BSP, distro and the vendor images

### Objectives

1. For every layer of `kas-project.yml`: role, source, maintainers, dependencies and what it gives our image.
2. Remove an unused layer and prove that the image stays the same.
3. Check layers with `yocto-check-layer` and learn what "Yocto Project Compatible" requires.
4. Find which layers, distro and machine the TI Edge AI SDK image is built from.
5. Take the TI Edge AI and the BeagleBoard.org Debian images apart, and record the TI image running on the board.
6. Build a table "feature × image → source → decision".

---

### Theoretical introduction

**Three names of a layer.** A repository (`poky`, `meta-openembedded` in `repos:` of `kas-project.yml`), a directory (`/work/poky/meta`, `/work/meta-openembedded/meta-oe` in `layers:` → `BBLAYERS`) and a **collection**, the name BitBake knows the layer by (`BBFILE_COLLECTIONS += "core"` in the layer's own `conf/layer.conf`). The author chooses the collection name; it need not match the directory: `poky/meta` is `core`, `meta-oe` is `openembedded-layer`, `meta-poky` is `yocto`, `meta-arm-toolchain` is `arm-toolchain`.

BitBake sets `LAYERDIR` to each directory of `BBLAYERS` in turn and parses its `layer.conf` into **one shared** datastore (`poky/bitbake/lib/bb/cookerdata.py:387–397`). That is why per-layer settings carry the collection as a suffix: `BBFILE_PRIORITY_core`, `LAYERDEPENDS_meta-beagley-ai`. `BBFILE_PATTERN_<coll> = "^${LAYERDIR}/"` ties recipe files to the collection by path; the priority of a recipe comes from the pattern that matches it (`calc_bbfile_priority()`, `cooker.py:1769`).

`core` is OpenEmbedded-Core: base recipes, all common classes, `bitbake.conf`. It has its own repository `openembedded-core`; poky is the Yocto Project integration repository that copies OE-Core into `meta/` next to BitBake, `meta-poky` and `meta-yocto-bsp`. Two directories, one collection, so `LAYERDEPENDS = "core"` works with both. Only `core` sets `LAYERSERIES_CORENAMES = "scarthgap"`, which every `LAYERSERIES_COMPAT_*` is checked against. `openembedded-layer` is the historical name of `meta-oe`, the main layer of meta-openembedded (the rest of the old OpenEmbedded tree, split into `meta-oe`, `meta-python`, `meta-networking`, ...).

**Only `BBLAYERS` enables layers.** kas writes the directories of `layers:` into `build/conf/bblayers.conf` at every run; BitBake reads their `layer.conf` files, and only then checks dependencies (`cooker.py:1150–1172`): a missing collection of `LAYERDEPENDS_*` stops parsing, a missing one of `LAYERRECOMMENDS_*` is skipped. Neither adds a layer. `BBFILES_DYNAMIC` adds recipes and appends only if another collection is present (`dynamic-layers/<coll>/`). A cloned repository is not an enabled layer: `meta-python` lies on disk in `meta-openembedded/`, but BitBake does not see it. Only `bitbake-layers layerindex-fetch` resolves dependencies and adds layers by itself.

Our layers (from their `layer.conf`):

| Directory | Collection | Priority | `LAYERDEPENDS` | Other |
|---|---|---|---|---|
| `meta-beagley-ai` (ours) | `meta-beagley-ai` | 6 | `core meta-ti-bsp meta-beagle` | |
| `meta-ti/meta-beagle` | `meta-beagle` | 6 | `meta-ti-bsp` | |
| `meta-ti/meta-ti-bsp` | `meta-ti-bsp` | 6 | `core meta-arm` | recommends `openembedded-layer`; `MIRRORS` git.ti.com → GitHub |
| `meta-arm/meta-arm` | `meta-arm` | 5 | `core arm-toolchain` | |
| `meta-arm/meta-arm-toolchain` | `arm-toolchain` | 5 | `core` | |
| `meta-openembedded/meta-oe` | `openembedded-layer` | 5 | `core` | many `BBFILES_DYNAMIC` |
| `poky/meta`, `poky/meta-poky` | `core`, `yocto` | 5 | —, `core` | |
| `poky/meta-yocto-bsp` | `yoctobsp` | 5 | — | nobody depends on it |

Tools show different names: `bitbake-layers show-layers` prints the collection (`query.py:33–36`); `show-recipes` and the `Build Configuration` header of a build print the basename of the directory (`get_layer_name()`, `common.py:38–39`), so our layer appears as `repo` (it is `/repo` in the container).

**Layer types.** Core, distro (policy: init, package format, `DISTRO_FEATURES`), SoC vendor BSP (`meta-ti-bsp`), board BSP (`meta-beagle`), software collection (`meta-oe`), architecture infrastructure (`meta-arm`). The TI image uses another distro layer (Arago) and SDK layers on top, so the same board behaves differently there.

---

### Step 1. What every layer gives our image

```sh
make runcon
bitbake-layers show-layers
M=/work/build/deploy-ti/images/beagley-custom/beagley-ai-image-beagley-custom.rootfs.manifest
oe-pkgdata-util lookup-recipe $(awk '{print $1}' $M) | sort -u > /work/lab19-logs/image-recipes.txt
bitbake-layers show-recipes $(cat /work/lab19-logs/image-recipes.txt)
bitbake-layers show-recipes trusted-firmware-a optee-os optee-ftpm u-boot-bb.org ti-sci-fw ti-dm-fw ti-k3-secdev-native
bitbake-layers show-appends
bitbake-layers show-overlayed
exit
```

The 2329 packages of the manifest come from 48 recipes: 40 from `meta`, `cnm-wave-fw`, `ti-multimedia-udev`, `ti-pka-fw` from `meta-ti-bsp`, `linux-bb.org` from `meta-beagle`, four from our layer. `meta-oe`, `meta-arm`, `meta-poky` and `meta-yocto-bsp` give no package. The boot chain does not go through the rootfs: TF-A, OP-TEE and `optee-ftpm` come from `meta-arm`, `u-boot-bb.org` from `meta-beagle`, `ti-sci-fw`, `ti-dm-fw`, `ti-k3-secdev-native` from `meta-ti-bsp`.

`show-appends`: `meta-ti-bsp` appends TF-A and OP-TEE of `meta-arm`; `meta-poky` appends `base-files`, `busybox`, `psplash`; `meta-arm-toolchain` appends `util-linux`, but only for `TCMODE = "external-arm"`; `meta-yocto-bsp` appends `formfactor` and `xserver-xf86-config` (not in our image) and `linux-yocto`, `linux-yocto-dev` (`skipped`); the `meta-oe` dynamic append `u-boot-ti-%.bbappend` matches only `u-boot-ti-*`, all `skipped`. `show-overlayed`: `No overlayed files found`, so the priorities 5 and 6 decide nothing today.

---

### Step 2. Remove `meta-yocto-bsp`

First a dry run without the two suspects. `bitbake-layers remove-layer` edits `build/conf/bblayers.conf`, which kas writes again at its next run (a name without `/` matches `*/<name>`, `bblayers/action.py:78–83`):

```sh
make runcon
bitbake-layers remove-layer meta-yocto-bsp meta-oe
bitbake -p
bitbake -n beagley-ai-image 2>&1 | grep -E 'ERROR|Nothing PROVIDES|Sstate summary|Tasks Summary'
exit
```

No errors. `meta-yocto-bsp` is removed for good (the line `meta-yocto-bsp:` in the `poky` layers of `kas-project.yml`; the lock file does not change, poky stays). `meta-oe` stays: `meta-ti-bsp` recommends it, and the next labs need `libgpiod`, `glmark2`, `iperf3` from it. Save the manifest before the edit, then rebuild:

```sh
cp build/deploy-ti/images/beagley-custom/beagley-ai-image-beagley-custom.rootfs.manifest lab19-logs/manifest-before.txt
make distro
diff lab19-logs/manifest-before.txt build/deploy-ti/images/beagley-custom/beagley-ai-image-beagley-custom.rootfs.manifest && echo "manifest unchanged"
L=build/tmp/log/cooker/beagley-custom/console-latest.log
grep 'Sstate summary\|Tasks Summary' $L
grep 'task do_.*: Started' $L
kas-container shell kas-project.yml -c "bitbake-diffsigs -t beagley-overlays do_fetch"
```

The manifest alone proves little: it covers only the rootfs, and it is identical anyway if `do_rootfs` did not run. The proof is the task signatures. `Sstate summary: Wanted 207 Local 203 Mirrors 0 Missed 4 Current 2708`, `Attempted 6553 tasks of which 6538 didn't need to be rerun`. Only `beagley-overlays` and the image tasks after it ran, and `bitbake-diffsigs` names the reason: `Checksum for file k3-am67a-beagley-ai-cpufreq.dtso changed` (edited after the last image build, Lab 18). No signature depends on `meta-yocto-bsp`.

---

### Step 3. `yocto-check-layer`

The tool runs the checks of the Yocto Project Compatible program (`poky/scripts/lib/checklayer/cases/`). It needs a **clean** build directory: it takes the task signatures of `world` without the layer, adds the layer and compares (`test_signatures`). It adds dependencies by appending `BBLAYERS += "<path>"` and restores `bblayers.conf` only at the end or on a signal.

Our layer is refused before any test: `meta-beagley-ai: Can't be DISTRO and BSP type at the same time. Both conf/distro and conf/machine folders were found.` The type comes from the directories (`_detect_layer()`, `checklayer/__init__.py:94–122`); a compatible BSP layer must work with any distro and the other way round. `meta-beagle` in a clean build directory:

```sh
make runcon
source /work/poky/oe-init-build-env /work/build/check-layer
yocto-check-layer -n --no-auto-dependency \
  --dependency /work/meta-arm/meta-arm /work/meta-arm/meta-arm-toolchain /work/meta-ti/meta-ti-bsp \
  -- /work/meta-ti/meta-beagle
exit
rm -rf build/check-layer
```

`-n`: the given directory is the layer, no recursive search; `--no-auto-dependency`: do not test the dependencies too; `core` is always assumed. Result `meta-beagle ... PASS`, 12 tests in 82 s: `test_signatures` shows that the BSP layer changes no task of `qemux86-64` while its machine is not selected. `test_patches_upstream_status` reports "unexpected success": it is marked `@unittest.expectedFailure` (`cases/common.py:75`) because most layers have patches without `Upstream-Status`; `meta-beagle` has none. Ours has one (`0001-mfd-tps65219-...patch`).

---

### Step 4. How TI builds the Edge AI SDK

TI's `oe-layersetup` is the kas of the TI SDKs: a config file lists the repositories and commits. The Edge AI SDK is called **Processor SDK Linux Analytics**:

```sh
cd /data/Beagley_ai
git clone https://git.ti.com/git/arago-project/oe-layersetup.git ti-oe-layersetup
grep -v '^#' ti-oe-layersetup/configs/processor-sdk-analytics/processor-sdk-analytics-11.00.00-config.txt | grep -v '^$'
git -C yocto-labs/meta-beagley-ai/meta-ti rev-list --count a98a2e1029870b25e117d4c9410e75bfd955f35a..1b07747ad068ca7debcd3c7a6c8f9f9cb3ba4301
```

Lines are `name,url,branch,commit,layers=...`. TI uses `bitbake` 2.8 and `oe-core` separately, not poky; `meta-arago` (`meta-arago-distro`, `-extras`, `-test`), six layers of meta-openembedded, `meta-ti` (`meta-ti-extras:meta-ti-bsp`, without `meta-beagle`), `meta-arm`, `meta-tisdk`, `meta-edgeai`, `meta-clang`, `meta-qt6`, `meta-virtualization`. Its `meta-ti` commit (2025-04-09) is 192 commits behind ours (2026-11-13). From `11.01.07.05` on, the Analytics configs also have `meta-beagle`.

```sh
git clone https://git.yoctoproject.org/meta-arago ti-meta-arago && git -C ti-meta-arago checkout c04e85dd207dd24387edac10526b9ec971df9496
grep -n 'DISTRO_FEATURES\|INIT_MANAGER' ti-meta-arago/meta-arago-distro/conf/distro/arago.conf
grep -n 'PACKAGE_CLASSES' ti-oe-layersetup/sample-files/local-arago64-v2.conf.sample
grep -n 'packagegroup-arago' ti-meta-arago/meta-arago-distro/recipes-core/images/tisdk-default-image.bb
```

Arago: systemd, `DISTRO_FEATURES` plus `pam wayland opengl opencl vulkan`, minus `x11` (ours has `x11`, no `opencl`); `package_ipk` is set by the `local.conf` template, not by the distro. `tisdk-default-image` lists the same `packagegroup-arago-*` that the Edge AI image has; the Edge AI image adds the `edgeai-*` packages on top.

---

### Step 5. The official images on the host

```sh
cd /data/Beagley_ai
xz -dk -T0 beagley-ai-edge-ai-11.00.00.08-2025-09-06.img.xz
LOOP=$(sudo losetup -r -P -f --show beagley-ai-edge-ai-11.00.00.08-2025-09-06.img)
sudo mount -o ro $LOOP"p1" /mnt/edgeai-boot
sudo mount -o ro,noload $LOOP"p2" /mnt/edgeai-root
```

`-o ro` does not protect the image file: an ext4 with `needs_recovery` replays its journal and writes to the device even read-only (`ext4_load_journal()`, `fs/ext4/super.c:6019–6036`). `losetup -r` makes the device read-only, `noload` skips the journal. Both images are clean (`dumpe2fs -h`: no `needs_recovery`); the Edge AI rootfs was never mounted (`Mount count: 0`), Yocto fills it with `mkfs.ext4 -d`.

```sh
cd /mnt/edgeai-root
cat usr/lib/os-release etc/opkg/arch.conf
grep -c '^Package:' var/lib/opkg/status; grep -c '^Architecture: j722s_evm' var/lib/opkg/status
strings /mnt/edgeai-boot/u-boot.img | grep -E '^(bootpart|bootdir|name_kern|get_kern_mmc|boot_fit|board_name|rproc_fw_binaries)='
find . -xdev -newermt 2025-01-01 -type f | wc -l
strings boot/Image | grep -m1 'Linux version'
ls -l usr/lib/firmware | grep j722s
```

Arago 2025.01, 2386 packages, 718 for the architecture `j722s_evm`: the image is built for **`MACHINE = j722s-evm`**, TI's evaluation board with the same J722S (AM67A) SoC. Files from Yocto carry `REPRODUCIBLE_TIMESTAMP_ROOTFS` (2018-03-09, `bitbake.conf:688`); 1288 files dated 2025-09-06 were changed later: the BeagleY-AI U-Boot on FAT (`board_name=beagleyai`), `boot/Image` that is really `6.12.33-g336b1a0a004d` (the file name and the opkg package still say `6.12.17-ti`), new modules, `boot/dtb/k3-am67a-beagleyai.dtb` and BeagleY-AI overlays owned by no package, and the remote core firmware: `j722s-c71_0-fw` → `vision_apps_eaik/vx_app_rtos_linux_c7x_1.out`. U-Boot loads `Image` and the DTB directly from the ext4 partition (`load mmc 1:2 /boot/...`, `boot_fit=0`), so the FAT holds only bootloaders and `uEnv.txt` (`dorprocboot=1`, `name_overlays=ti/k3-am67a-beagley-ai-edgeai-apps.dtbo`). `fitImage` (a DTB-format container, read with `fdtget` from our `dtc-native`) holds the kernel and 47 EVM device trees, none for the BeagleY-AI.

Debian, mounted the same way: Debian 13.6, kernel `bbb.io-kernel-7.1-k3`, 690 packages (`dpkg-query --admindir=/mnt/debian-root/var/lib/dpkg -W`). It boots like ours: `extlinux.conf` on FAT with `Image.gz` and `ti/k3-am67a-beagley-ai.dtb`. The USB network is found by following systemd, not by `grep` (the string `configfs` is also in U-Boot binaries):

```sh
ls -l /mnt/debian-root/etc/systemd/system/*.wants/ | grep -i gadget
cat /mnt/debian-root/usr/lib/systemd/system/bb-usb-gadgets.service
dpkg-query --admindir=/mnt/debian-root/var/lib/dpkg -S /usr/lib/systemd/system/bb-usb-gadgets.service
```

`bb-usb-gadgets` builds NCM + ACM (+ mass storage if an image file exists, here none) with Microsoft OS descriptors for Windows, MACs derived from the Ethernet MAC, `192.168.7.2/30` with `EmitRouter=yes`. Our `usb-gadget-network` has NCM only, fixed MACs and no default route for the PC; we keep it. The Edge AI image has no USB network at all.

---

### Step 6. The TI image on the board

The Edge AI image (9.9 GiB) goes to a second card. The same script runs on both images over SSH and is not copied to the board:

```sh
cat > lab19-logs/snap.sh << 'EOF'
uname -a; tr '\0' '\n' < /proc/device-tree/compatible; cat /proc/cmdline
echo "### lsmod"; lsmod | sort
echo "### remoteproc"; for r in /sys/class/remoteproc/remoteproc*; do echo "$r $(cat $r/name) $(cat $r/state) $(cat $r/firmware)"; done
echo "### rpmsg"; ls /sys/bus/rpmsg/devices
echo "### gpu"; ls -l /sys/bus/platform/devices/fd80000.gpu/driver /dev/dri 2>&1
echo "### dmesg"; dmesg | grep -i -E 'remoteproc|rproc|rpmsg|pvr|cc33|firmware'
EOF
ssh beagley-eth 'sh -s' < lab19-logs/snap.sh > lab19-logs/edgeai-runtime.txt
```

| | TI Edge AI | Ours |
|---|---|---|
| Kernel, hostname | `6.12.33-g336b1a0a004d`, `j722s-evm` | `6.12.57-beagley-ti` `PREEMPT_RT` |
| C7x 0/1, MAIN R5F | `attached`, IPC-only mode: started by U-Boot, memory `vision-apps-*` of the overlay | `offline`, `request_firmware failed: -2` |
| MCU R5F | `offline`: no `j722s-mcu-r5f0_0-fw` in the image | `offline` |
| WKUP R5F (Device Manager) | not listed | `attached`, offers the RPMsg channel `rpmsg-client-sample` |
| Wi-Fi CC33xx | firmware loaded, `wlan0` | `could not get ... cc33xx-conf.bin`, `FW download failed`, no `wlan0` |
| GPU | **no driver** bound to `fd80000.gpu`, no `pvrsrvkm` (built for 6.12.17, the kernel is 6.12.33) | no driver |

`/dev/dri/card0` in both is the display controller `tidss`, not the GPU.

---

### Step 7. Features and decisions

| Feature | Ours | TI Edge AI | Debian | Decision |
|---|---|---|---|---|
| Distro, packages | own distro on poky, `rpm`, no package manager | Arago, `opkg`, `j722s-evm` |  , `apt` | keep; package updates: "System updates" |
| Kernel | `linux-bb.org` 6.12 (`meta-beagle`) | TI 6.12, replaced after the build | 7.1 | keep; "Updating the kernel version" |
| Boot | bootstd + extlinux, kernel on FAT | own U-Boot script, kernel from ext4 | extlinux, kernel on FAT | keep; TI's load from ext4 is an idea for "System updates" |
| USB network | own recipe | none | `bb-usb-gadgets` | keep ours |
| Remote cores | no firmware | echo test + vision apps firmware | none | recipe of `meta-ti-bsp` → "TI remote cores" |
| GPU | no driver | installed, not working | `powervr-firmware` + Mesa 26, probably the open driver | TI driver from `meta-ti-bsp` or the open driver → "GPU" |
| Wi-Fi | no firmware | `cc33xx-*` from `meta-ti-extras` | `bbb.io-cc33xx-*-firmware` | add `meta-ti-extras` → "Wi-Fi" |
| NPU | none | `meta-edgeai`, `meta-tisdk`, overlay `edgeai-apps` | TFLite only | → "NPU", starting from Analytics 11.02 with `meta-beagle` |

Layers after the lab: `meta`, `meta-poky`, `meta-ti-bsp`, `meta-beagle`, `meta-arm` and `meta-arm-toolchain` are required (core, distro base, BSP, TF-A and OP-TEE); `meta-oe` is kept for the coming labs; `meta-yocto-bsp` is gone.

---

### Dead ends

* **`yocto-check-layer` in the kas build directory.** Without `-n` it searches the given directory recursively: `/repo` contains the kas clones and even BitBake's test layers, and `/work` and `/repo` are one host directory under two paths, so `Collection core found multiple times`. In `/work/build` it compared paths as strings (`/work/build/../meta-arm/meta-arm` ≠ `/work/meta-arm/meta-arm`), added `meta-arm` twice (`Found duplicated BBFILE_COLLECTIONS 'meta-arm'`) and, having failed with an exception, left `bblayers.conf` with three extra lines next to `bblayers.conf.backup`. Use a clean build directory.
* **`git.ti.com` refused `meta-edgeai`:** `HTTP 501` for the clone (protocol v1 and HTTP/1.1 too), 503 for the cgit snapshot, while `git -c protocol.version=1 ls-remote` worked. Not on our side; the NPU lab retries.
* **"The TI image is the reference for the GPU":** the packages are there, the driver is not. Check on the board, not in the package list.

---

🎯 Every layer of our build now has a role: `meta` is the base, `meta-ti-bsp`, `meta-beagle`, `meta-arm` and `meta-arm-toolchain` give the BSP and the boot chain, `meta-poky` is our distro base, `meta-oe` waits for the next labs, and `meta-yocto-bsp` is removed with a proof from the task signatures that nothing changed. `LAYERDEPENDS` only checks, `BBLAYERS` decides. The official TI image turned out to be a `j722s-evm` build with the BeagleY-AI bootloaders, kernel, device tree and firmware put in afterwards; it runs the C7x and R5F cores and Wi-Fi, but not the GPU. Debian boots the way we do. The comparison table gives each missing feature a layer and a lab in the TI firmware and accelerators series.
