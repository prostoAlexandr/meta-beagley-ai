# Planned labs

Labs to do in the future. Each entry has a goal, the background (why it is needed), a rough plan and a "done when" check. When a lab is written, move it out of this list into its own `labN_<name>.md` file.

Known issues of the repository are tracked here as well, as labs that fix them.

The list has two parts:

* **Fundamentals:** labs that cover the gaps of the learning path (see "Learning path" at the end).
* **Features and fixes:** labs that add features to the firmware or fix known issues.

---

# Fundamentals

## Manual boot and TFTP from the U-Boot console

**Goal:** boot Linux by hand from U-Boot, without extlinux, and then load the kernel and DTB over the network.

**Background:** Lab 10 showed the boot chain and the U-Boot standard boot. This lab makes each step explicit. It is also the "Going further" part of the original Bootlin Lab 2: no SD card reflash for every kernel test.

**Plan:**
- Draw the boot chain ROM → `tiboot3.bin` → `tispl.bin` → `u-boot.img` → Linux: which file, from where, loaded by whom.
- Boot from the U-Boot console with `load mmc 1:1 ${kernel_addr_r} /Image`, `load ... ${fdt_addr_r} ...`, `setenv bootargs ...` and `booti`.
- Apply an overlay by hand with `fdt addr`, `fdt resize` and `fdt apply`, and compare with `FDTOVERLAYS`.
- Install `tftpd-hpa` on the host, put `Image` and the DTB there, and load them with `tftp`.
- Find out why `saveenv` does not work here (`Loading Environment from nowhere`) and use `uEnv.txt` or a boot script instead.

**Done when:** the board boots a kernel from TFTP with the rootfs over NFS, without touching the SD card.

---

## Writing and packaging your own DT overlay

**Goal:** write Device Tree overlays for our own hardware, build and deploy them with our layer, and enable them through `extlinux.conf`.

**Background:** Lab 10 enabled only ready-made overlays from the kernel. To understand `__symbols__`, `__fixups__` and phandles, you have to write one yourself.

Overlay or base DTB? The base DTB describes hardware that every board running our firmware has. Optional or removable hardware (a display on the header) and policy (what an LED shows) go in overlays. A patch to the board DTS has to be ported with every kernel update (see "Updating the kernel version") and cannot be upstreamed. Patching the kernel sources with `devtool modify` / `devtool finish` is already covered by Lab 7 and Lab 12.

**Overlays for this lab** (from the user, outside this repository):
* `~/Documents/Beagley_ai/BeagleY-AI/overlays/beagley-leds-monitor.dts`: `&{/leds}`, `led-0` (red, `label = "PWR"`, off in the base DTB) → `mmc1` trigger (SD card), `led-1` (green, `label = "ACT"`, `heartbeat` in the base DTB) → `activity`. It uses a **path** reference (`target-path`), so it has no `__fixups__`. Both triggers are built in (`CONFIG_LEDS_TRIGGER_ACTIVITY=y`). The Debian image already enables it with `fdtoverlays`.
* `~/Documents/Beagley_ai/BeagleY-AI/lcd1602_driver/lcd1602_overlay.dts`: an LCD1602 display with a PCF8574 I2C expander at `0x27` on `&mcu_i2c0` (`/dev/i2c-1`, `4900000.i2c`, pins 3/5 of the header), `compatible = "custom,lcd1602-marquee"`. It uses a **label** reference (`target = <&mcu_i2c0>`), so the `.dtbo` has `__fixups__` that U-Boot resolves through `__symbols__` of the base DTB. Its `#address-cells` / `#size-cells` repeat what the I2C controller already has; the `custom` vendor prefix is not in `vendor-prefixes.yaml`, so `dtbs_check` warns. The driver comes in "Out-of-tree kernel driver for the LCD1602".
* Optional: the header I2C at 400 kHz (`&mcu_i2c0` has `clock-frequency = <100000>`, Debian runs it at 100 kHz too). BeagleBoard.org ships `k3-am67a-beagley-ai-i2c1-400000.dtso` for this; enable it only if all devices on the header support Fast-mode.

**Plan:**
- Compile both overlays with `dtc -@` on the host, decompile them with `dtc -I dtb -O dts` and compare `target-path` with `target` + `__fixups__`. Find the labels in `__symbols__` of our base DTB.
- Option A: a separate recipe with `inherit devicetree` (`poky/meta/classes-recipe/devicetree.bbclass`). Its `COMPATIBLE_MACHINE` defaults to `"^$"`, it sets `PROVIDES = "virtual/dtb"`, `DT_FILES` / `KERNEL_INCLUDE` give `#include <dt-bindings/...>` from the kernel sources, `DTC_OFLAGS` already have `-@`, and `do_deploy` puts the files into the `devicetree/` subdirectory of `DEPLOY_DIR_IMAGE`.
- Option B: the overlay inside the kernel tree: a patch that adds `arch/arm64/boot/dts/ti/k3-am67a-beagley-ai-<name>.dtso` and a `dtb-$(CONFIG_ARCH_K3) += ...dtbo` line to `arch/arm64/boot/dts/ti/Makefile`, plus `KERNEL_DEVICETREE:append` in our machine. Fast test cycle from Lab 12: `devtool build linux-bb.org`; the DTBs are in `${WORKDIR}/${BPN}-${PV}/arch/arm64/boot/dts/ti/` (not in `build/`).
- Compare A and B: what is rebuilt on a change, the tie to the base DTS of the kernel version, maintenance.
- Deploy: `IMAGE_BOOT_FILES` with renaming (`devicetree/<name>.dtbo;dtb/ti/<name>.dtbo`) and `do_image_wic[depends]`, as for `extlinux-conf`. Check what happens without that dependency.
- Enable the overlays with `FDTOVERLAYS` in `extlinux.conf` (keep `safe` without overlays) and check `/proc/device-tree`, `cat /sys/class/leds/*/trigger`, `ls /sys/bus/i2c/devices/` (`1-0027` exists, no driver bound yet).
- Break it on purpose (a wrong label) and see `FDT_ERR_NOTFOUND`, then boot `safe`.

**Done when:** after flashing the image the LEDs show SD card and CPU activity, the LCD device `1-0027` exists on the header I2C bus, both overlays are built and deployed by our layer, and the lab explains the difference between path and label references.

---

## Out-of-tree kernel driver for the LCD1602

**Goal:** build the user's own I2C driver for the LCD1602 display as an out-of-tree kernel module with our layer, install it into the image and let it load automatically when the overlay describes the device.

**Background:** the driver is written by the user outside this repository: `~/Documents/Beagley_ai/BeagleY-AI/lcd1602_driver/`, versions `lcd1602_v1_skeleton.c` … `lcd1602_v6_sysfs.c` (I2C probe, HD44780 init in 4-bit mode over PCF8574, `/dev/lcd1602` miscdevice, mutex, delayed work marquee, sysfs attributes `backlight` and `scroll_delay_ms`), `MODULE_DEVICE_TABLE(of, ...)` with `custom,lcd1602-marquee`. It was built on the board under Debian with `KDIR ?= /lib/modules/$(uname -r)/build`. Our image has no compiler and no kernel headers, so the module has to be cross-built against the exact kernel of the image. Our kernel also has `CONFIG_GPIO_PCF857X=m` and `CONFIG_HD44780=m`: the same display can probably be described with standard bindings only (not checked on hardware).

**Plan:**
- Recipe with `inherit module`, based on `poky/meta-skeleton/recipes-kernel/hello-mod/`. `module.bbclass` passes `KERNEL_SRC=${STAGING_KERNEL_DIR}` and runs the `modules_install` target: adapt the `Makefile` (`KDIR` → `KERNEL_SRC`, add `modules_install`).
- Sources: local files in the layer (`file://`) or the user's git repository with `SRCREV`. `LICENSE = "GPL-2.0-only"` and `LIC_FILES_CHKSUM` with a license file in the sources; how it relates to `MODULE_LICENSE("GPL")`.
- Packaging: the class names the package `kernel-module-lcd1602-<kernel version>`; `RPROVIDES`, and how the module gets into the image (`IMAGE_INSTALL` or `MACHINE_EXTRA_RRECOMMENDS`). Check it in the image manifest and in `/lib/modules/$(uname -r)/updates/` (or `extra/`).
- Autoload: with the overlay from "Writing and packaging your own DT overlay", udev loads the module by `modalias` (`of:N...Ccustom,lcd1602-marquee`), so `KERNEL_MODULE_AUTOLOAD` is not needed. Check: without the overlay the module is not loaded, with the overlay it loads by itself. Check `modinfo`, `cat /sys/bus/i2c/devices/1-0027/modalias`, `udevadm monitor`.
- Fast cycle for the driver versions: `devtool modify`, `devtool build`, `devtool deploy-target` (Lab 7, now for a kernel module), `rmmod` / `modprobe`.
- Optional: describe the display with the standard `nxp,pcf8574` GPIO expander and `hit,hd44780` bindings in a second overlay, without our driver, and compare: the DT describes hardware, not a driver.

**Done when:** after flashing the image, with the LCD overlay enabled, the module loads by itself, `echo text > /dev/lcd1602` shows the text, the sysfs attributes work, and the module is built and packaged by our layer.

---

## Variables, overrides and layer priorities

**Goal:** understand how BitBake combines variable assignments from many files and layers: "the logic of overlaying".

**Background:** most surprises so far came from this: `?=` in `k3.inc` vs `:append` in our machine, `:remove = "efi"`, the order of `require poky.conf` in the distro (Lab 9), the `:beagley-ai` override in Lab 2, the `FILESOVERRIDES` lookup of `fstab` (Lab 10).

**Plan:**
- Assignment operators: `=`, `?=`, `??=`, `:=`, `+=`, `.=`, `:append`, `:prepend`, `:remove`. Write a small test recipe and print the results with `bitbake-getvar`.
- Parse order: `bitbake.conf` → `local.conf` → machine → distro → recipe → `.bbappend`. Why a machine `=` beats `local.conf`.
- `OVERRIDES` and conditional syntax (`VAR:beagley-custom`, `VAR:aarch64`, `VAR:pn-<recipe>`).
- Read the assignment history of a real variable with `bitbake -e` (for example `WKS_FILE`, `IMAGE_BOOT_FILES`, `MACHINE_FEATURES`).
- Layer priority: create the same recipe in two layers and check which one wins with `bitbake-layers show-overlayed`. Also `PREFERRED_VERSION` and the order of `.bbappend` files.
- File lookup: `FILESPATH`, `FILESEXTRAPATHS` and `FILESOVERRIDES`.

**Done when:** for any variable of the image you can tell which file set its final value and why, from the `bitbake -e` history alone.

---

## Build analysis: task graph, buildhistory and sstate

**Goal:** see how a recipe flows through the build pipeline and what changes in the image after an edit.

**Background:** the difference between `do_install` (packages → rootfs) and `do_deploy` (`DEPLOY_DIR_IMAGE` → wic) was the key point of Lab 10. This lab makes the whole pipeline visible.

**Plan:**
- `bitbake -c listtasks` and `bitbake -g beagley-ai-image`: find in `task-depends.dot` how `extlinux-conf:do_deploy` reaches `do_image_wic`.
- Follow one recipe through `do_fetch` → `do_install` → `do_package` → `do_package_write_rpm` → `do_rootfs`, and find its files in `image/`, `packages-split/` and the rootfs.
- `oe-pkgdata-util find-path /boot/Image` and `oe-pkgdata-util list-pkg-files <pkg>`.
- Enable `INHERIT += "buildhistory"` and compare the image before and after a change (`buildhistory-diff`).
- sstate: why a rebuild takes minutes, `bitbake-dumpsig` / `bitbake-diffsigs` to see why a task was re-run.

**Done when:** you can explain for any file on the SD card which recipe and task produced it, and for any rebuild why it happened.

---

## Reading the vendor BSP (meta-ti)

**Goal:** understand what meta-ti sets up for the BeagleY-AI, instead of treating it as magic.

**Background:** the `k3r5` multiconfig (Lab 6), `TI_COMMON_DEPLOY` / `deploy-ti` (Lab 1), the `efi` machine feature and the WKS selection (Lab 10) all come from meta-ti include files.

**Plan:**
- Read the chain `beagley-ai.conf` → `j722s.inc` → `k3.inc` → `ti-soc.inc` → `ti-bsp.inc` → `beagle-bsp.inc` and write down every variable that affects boot, kernel and deploy.
- `TI_PREFERRED_BSP` and the multi-BSP mechanism (`bsp-bb_org-6_12` overrides): what changes if you switch to the TI kernel.
- `conf/multiconfig/k3r5.conf` and how `tiboot3.bin` is built in `tmp-k3r5`.
- Compare with the TI Processor SDK documentation for AM67 and the boot ROM chapter of the J722S TRM.

**Done when:** you can draw which meta-ti file sets `PREFERRED_PROVIDER_virtual/kernel`, `UBOOT_MACHINE`, `WKS_FILE` and `DEPLOY_DIR_IMAGE` for `beagley-custom`.

---

# Features and fixes

## System updates and the duplicated kernel / DTBs

**Goal:** update the system on the board with a package manager, so that the updated kernel and DTBs are the ones that boot.

**Background (known issue):** the kernel and DTBs exist in two copies. U-Boot boots `Image` and `dtb/ti/*.dtb` from the FAT partition, which wic fills from `DEPLOY_DIR_IMAGE` (`IMAGE_BOOT_FILES`) at image build time. The packages `kernel-image-image` (`MACHINE_ESSENTIAL_EXTRA_RDEPENDS` in meta-ti `k3.inc`) and `kernel-devicetree` (`ti-soc.inc`) also install them into the rootfs `/boot`, which nothing reads at boot. Updating the kernel package on the target would change only `/boot`, and the old kernel would still boot. Since Lab 11 trimmed the modules, this `/boot` copy (47 MiB) is the largest part of the rootfs (139 MiB).

**Plan:**
- Add `package-management` to `IMAGE_FEATURES`, pick the package format (`PACKAGE_CLASSES`) and serve a package feed from the host.
- Update a simple package (for example `ninvaders`) on the board from the feed.
- Make the kernel and DTB packages land where U-Boot reads them: for example install them into `/boot/firmware`, or post-install them onto the FAT partition. Remove the duplicate copy.
- Optional follow-up: look at full-image A/B updates (SWUpdate, RAUC, Mender).

**Done when:** after a kernel package update on the board, `uname -a` shows the new kernel after a reboot, and there is only one copy of the kernel and DTBs.

---

## Updating the kernel version

**Goal:** move from the 6.12 kernel to a newer one, and learn how Yocto selects the kernel version and what a kernel update can break, the Device Tree first of all.

**Background:** the kernel is chosen in steps: `TI_PREFERRED_BSP` (`bb_org-6_12` in meta-beagle `beagle-bsp.inc`) sets `BSP_KERNEL_PROVIDER` / `BSP_KERNEL_VERSION` (and the U-Boot and GPU driver versions), which become `PREFERRED_PROVIDER_virtual/kernel` and `PREFERRED_VERSION`; our machine sets `PREFERRED_PROVIDER_virtual/kernel ?= "linux-bb.org"`. What we found (checked 2026-11-28):

* **Our kernel is TI's kernel plus BeagleBoard.org patches.** `linux-bb.org` 6.12.57, branch `v6.12.57-ti-arm64-r64` of `github.com/beagleboard/linux`, is TI's `ti-linux-6.12.y` (TI SDK 11.02.13, with the stable `v6.12.57` merged) plus about 30 BeagleBoard.org commits: the board DTS and 32 BeagleY-AI overlays (BeagleBoard-DeviceTrees), `bb.org_defconfig`, wireless-regdb, `tps65219` (PMIC) backports, crypto fixes from 6.12.84, and drivers we do not use (Coral `gasket`, imx708 camera, `mspm0`, overlay configfs, binder/ashmem). The newest branch there is `r65`; there is no 6.18 branch.
* **meta-ti `scarthgap`** (our branch): only 6.6 and 6.12, for `linux-bb.org` and TI's `linux-ti-staging`.
* **meta-ti `wrynose` / `master`** (newer Yocto releases, `LAYERSERIES_COMPAT` `whinlatter wrynose`): the same board has two machines. `beagley-ai-ti.conf` describes the board (`j722s.inc`, U-Boot `am67a_beagley_ai_a53_defconfig`, all `ti/k3-am67a*` DTBs) and uses TI's BSP: `linux-ti-staging` **6.18.63** and `u-boot-ti-staging` 2026.01. `beagley-ai.conf` = `beagley-ai-ti.conf` + `beagle-bsp.inc`, and stays on `linux-bb.org` **6.12**. So a Yocto update alone does not bring 6.18.
* **The Device Tree comes with the kernel source, so it changes with the kernel.** Mainline v6.18 `k3-am67a-beagley-ai.dts` has 402 lines and no BeagleY-AI overlays; it enables only Ethernet, the console UART, the PMIC I2C, the SD card and GPIO1. Our bb.org DTS (946 lines) also enables USB, PCIe, Wi-Fi/Bluetooth (CC33xx on `sdhci2`), HDMI (`dss1`), audio (`mcasp1`), the fan (`cooling-maps`), I2C1/GPIO0 of the 40-pin header and more UARTs. What TI's own 6.18 tree adds for the BeagleY-AI is **not checked yet** (git.ti.com was not reachable).
* **A newer Yocto release breaks our layer:** files from `SRC_URI` are unpacked into `UNPACKDIR`, not `WORKDIR` (meta-ti `wrynose` already uses `S = "${UNPACKDIR}/..."`). We hard-code `${WORKDIR}` in `linux-bb.org_%.bbappend` (both fragments) and in `extlinux-conf_1.0.bb`.

**How the Device Tree can break on a new kernel:** the DTB format (FDT) is stable, so any kernel parses any DTB. What can differ is the meaning, the bindings: a driver finds its node by `compatible` and reads the properties described in `Documentation/devicetree/bindings/`. Mainline keeps old DTBs working ("DT is ABI", `Documentation/devicetree/bindings/ABI.rst`), but vendor bindings (`PENDING:`, `FROMLIST:` patches of TI, BeagleBoard.org additions) may change. Symptoms: the device silently does not appear (no driver for the `compatible`), a probe error in `dmesg` (missing or changed property), a device stuck in deferred probe, and in the worst case (power, clocks, pinmux) no SD card or console. Overlays reference labels of the base DTB (`__symbols__`) and fail with `FDT_ERR_NOTFOUND` if a label was renamed, so they must be built from the same base DTS.

The kernel is also tied to our two config fragments (a renamed or removed option is dropped silently, Lab 11), the DTB name and overlays in `extlinux.conf` (Lab 10), the out-of-tree GPU driver (`ti-img-rogue-driver`, version set per BSP) and U-Boot (set per BSP too).

**Plan:**
- Warm-up, a minor update within 6.12: override `BRANCH` / `SRCREV` in our bbappend to `r65`, read the difference (`git log` between the two tags), rebuild, check. Learn `SRCREV`, `PV`, `AUTOREV` and why a pinned commit keeps the build reproducible.
- Save the reference on 6.12 for later comparison: `lsmod` (53 modules), the bound drivers (loop from Lab 11), `dmesg`, `ls /sys/bus/*/devices`, and the decompiled DTB on the host (`dtc -I dtb -O dts` of `k3-am67a-beagley-ai.dtb` from `DEPLOY_DIR_IMAGE`; `dtc` is not in the image).
- Check the TI 6.18 Device Tree before choosing a path: build TI's `k3-am67a-beagley-ai.dtb` (or read it in the TI tree) and compare it with ours: which of USB, PCIe, Wi-Fi/BT, HDMI, audio, fan, 40-pin interfaces are enabled, which overlays exist.
- Compare the ways to 6.18:
  - **A.** Stay on scarthgap, backport `linux-ti-staging_6.18.bb` (and what it needs: U-Boot, GPU driver versions) from meta-ti `wrynose` into our layer, switch `PREFERRED_PROVIDER_virtual/kernel` / `TI_PREFERRED_BSP`.
  - **B.** Mainline (`linux-ti-mainline_git.bb` with a newer `SRCREV`): too little of the board is in the upstream DTS, mostly for comparison.
  - **C.** First move the project to `wrynose` while staying on `linux-bb.org` 6.12 (kas refspecs, `LAYERSERIES_COMPAT`, `WORKDIR` → `UNPACKDIR`), then switch the machine to `beagley-ai-ti` for 6.18. Probably two labs.
  - **D.** TI 6.18 kernel with the BeagleY-AI DTS and overlays from BeagleBoard.org ported into it (a patch, or our own `k3-am67a-beagley-custom.dts` that includes the board DTS, added to `KERNEL_DEVICETREE` and to `extlinux.conf`).
- Pick one and build it. Keep a way back: a second `extlinux.conf` label that boots the old 6.12 `Image` and DTB, next to `safe`.
- Check the Device Tree in three stages:
  - **Build:** `dtc` errors for renamed labels or header macros in the ported DTS.
  - **Schema:** `make dtbs_check` (dt-schema) validates our DTB against the YAML bindings of the new kernel and lists unknown or changed properties.
  - **Board:** `dmesg | grep -i -E 'probe|fail|error'`, `cat /sys/kernel/debug/devices_deferred`, the bound drivers and `lsmod` against the 6.12 reference.
- Check the rest: the Lab 11 check loop for both fragments (the defconfig changes too: TI uses `defconfig` + `ti_arm64_prune.config` instead of `bb.org_defconfig`), `KERNEL_DEVICETREE` and the DTB path in `extlinux.conf`, the overlays (rebuilt from the new base DTS), the GPU driver build.
- On the board: `uname -r`, Ethernet, Wi-Fi/Bluetooth, USB, HDMI/audio, the fan.

**Done when:** the board boots the newer kernel from our image with the old one still selectable in the menu, the fragments and the Device Tree are verified (`dtbs_check`, no unexpected deferred devices), and every difference in hardware support against the 6.12 reference is either fixed or documented.

---

## Replacing Dropbear with OpenSSH

**Goal:** use the full OpenSSH server instead of Dropbear.

**Background:** Dropbear is small but has no SFTP server. This is why `openssh-sftp-server` was added to the image next to it (modern `scp` uses SFTP, see Lab 8).

**Plan:**
- Learn how SSH servers are selected in images: the `ssh-server-dropbear` and `ssh-server-openssh` `IMAGE_FEATURES`, and why they conflict.
- Replace `dropbear` in `beagley-ai-image.bb` with OpenSSH (`openssh`, `openssh-sshd`, `openssh-sftp-server`).
- Configure `sshd` for the lab setup (root login, `debug-tweaks`) and see where the host keys are generated and stored.
- Check `ssh`, `scp` and `sftp` from the host, and `devtool deploy-target`.

**Done when:** the rootfs manifest contains OpenSSH and no Dropbear, and `ssh`, `scp` (without `-O`) and `sftp` work.

---

## TrustZone and OP-TEE

**Goal:** understand how TrustZone works on the AM67A, as an example: secure and normal world, and a trusted application called from Linux.

**Background:** OP-TEE is already part of the boot chain. It is packed into `tispl.bin` together with TF-A (see `bl31.bin` and `bl32.bin` in `deploy-ti/images/beagley-custom/`), but nothing in Linux uses it yet.

**Plan:**
- Trace where TF-A (BL31) and OP-TEE (BL32) are built and packed (`meta-arm`, meta-ti `k3.inc`), and find the OP-TEE messages in the boot log.
- Add `optee-client` (`tee-supplicant`, `libteec`) and `optee-test` (`xtest`) to the image, and check `/dev/tee*`.
- Build and run a "hello world" trusted application (for example from `optee-examples`).
- Read about what runs in the secure world on K3 and what HS-FS (the security level of this SoC) means for it.

**Done when:** `xtest` passes on the board and a trusted application of our own returns a result to a Linux program.

---

## Boot-time services audit

**Goal:** list everything that starts when the board boots, understand what each item does and why it is there, and keep only what we need.

**Background:** the image is based on `core-image-minimal` with systemd, but `packagegroup-core-boot`, `kernel-modules`, `MACHINE_EXTRA_RRECOMMENDS` from meta-ti and systemd presets still start services and load modules that we never chose on purpose.

**Plan:**
- Make the list on the board: `systemctl list-units --type=service`, `systemctl list-unit-files --state=enabled`, `lsmod`, and the boot log (`journalctl -b`, `dmesg`). Note which messages and errors appear at every boot.
- Measure the boot time: `systemd-analyze`, `systemd-analyze blame`, `systemd-analyze critical-chain`.
- For each service and module, find the package that installed it (`oe-pkgdata-util find-path`, the rootfs manifest) and the variable that pulled the package in (`bitbake -g`, `bitbake -e`).
- Decide what stays and why. Write the result as a table: name, purpose, who pulls it in, keep or remove.
- Remove what is not needed, the Yocto way: `IMAGE_FEATURES`, `DISTRO_FEATURES`, `BAD_RECOMMENDATIONS` / `NO_RECOMMENDATIONS`, `PACKAGE_EXCLUDE`, `SYSTEMD_AUTO_ENABLE` or a systemd preset in a `.bbappend`. Replace `kernel-modules` (all modules) with an explicit list if that makes sense: after Lab 11 the image still installs 2224 modules, and 53 are loaded at boot.
- Check the hardware that Lab 11 kept but did not test: a USB stick (`USB_STORAGE`), a USB-UART adapter (`USB_SERIAL_*`). Optionally drop more from `disable-unused.cfg` (bonding/team, PPP/SLIP, WireGuard were kept).

**Done when:** every service and module that starts at boot is in the table with a reason, the unneeded ones are gone from the image, and the boot time before and after is recorded.

---

## TI firmware and accelerators: C7x DSP / MMA (NPU), GPU, Wi-Fi

**Goal:** find out why the hardware blocks that work in the TI Edge AI SDK image do not work in our firmware, and enable them in our image.

**Background:** the kernel side mostly exists already. The image has `kernel-module-ti-k3-dsp-remoteproc`, `kernel-module-ti-k3-r5-remoteproc` and `kernel-module-cc33xx-sdio`, and the kernel has `CONFIG_DRM_POWERVR=m`. What is missing is the **firmware and the user-space parts**, which are partly proprietary (TI licenses) and come from other layers:

* **C7x DSP with the MMA deep learning accelerator ("NPU"):** firmware for the remote cores (`/lib/firmware/j722s-c71_0-fw`, already listed in the U-Boot `rproc_fw_binaries` variable) from `ti-rtos-fw` in `meta-ti-bsp`, and the AI stack (TIDL, TIOVX, the vision apps firmware) from the TI Edge AI SDK layers.
* **GPU (IMG Rogue):** `ti-img-rogue-driver` and `ti-img-rogue-umlibs` in `meta-ti-bsp` (`PREFERRED_PROVIDER_virtual/gpudriver` in `j722s.inc`).
* **Wi-Fi (CC33xx, the BeagleY-AI BM3301 module):** `cc33xx-fw`, `cc33conf` and `cc33xx-target-scripts` are in **`meta-ti-extras`**, which is not in our `kas-project.yml` yet.

**Plan:**
- Compare with the official image: boot `beagley-ai-edge-ai-11.00.00.08` (already on disk) and record `lsmod`, `/lib/firmware`, `ls /sys/class/remoteproc/*/state`, `dmesg` for remoteproc, GPU and Wi-Fi. Do the same on our image.
- From the difference, list the missing packages and find their recipes and layers (`meta-ti-bsp`, `meta-ti-extras`, TI Edge AI / Processor SDK layers such as `meta-edgeai`).
- Check the licenses (`LICENSE`, `LICENSE_FLAGS`) and what has to be accepted in our distro to build them.
- Enable one block at a time:
  - **Remote cores:** install the C7x / R5 firmware and start a core through `/sys/class/remoteproc` (echo test first, then the AI firmware).
  - **GPU:** add the Rogue driver and user-space libraries, check `/dev/dri` and a simple OpenGL ES test.
  - **Wi-Fi:** add `meta-ti-extras` to `kas-project.yml` (and `kas-project.lock.yml`), install the CC33xx firmware and tools, connect to a network.
  - **NPU:** run a TIDL inference example and compare it with a CPU-only run.

**Done when:** for each of DSP / NPU, GPU and Wi-Fi it is either working on our image with a test that proves it, or documented why it is not (license, missing layer, SDK version mismatch).

---

## Zephyr on the R5F real-time core: own firmware, pins and RPMsg

**Goal:** write our own firmware for an R5F core of the AM67A with Zephyr RTOS, build and package it with our layer, start it from Linux, let it drive pins of the 40-pin header with its own logic, and talk to it from Linux.

**Background:** the J722S has, next to the four A53 cores, three Cortex-R5F cores and two C7x DSPs. What we found in our kernel tree (checked 2026-11-29):

* **WKUP R5F** (`wkup_r5fss0_core0`, memory at `0xa0000000`): runs TI's Device Manager firmware (built in the `k3r5` multiconfig, Lab 6). It is part of the boot chain and is not free for us.
* **MCU R5F** (`mcu_r5fss0_core0`, memory at `0xa1000000`) and **MAIN R5F** (`main_r5fss0_core0`, memory at `0xa2000000`): enabled with `status = "okay"` in `k3-j722s-ti-ipc-firmware.dtsi`, which the BeagleY-AI DTS includes at the end. Each has a DMA region (vrings, RPMsg buffers), a code/data region and a mailbox.
* The kernel side is there: `CONFIG_REMOTEPROC=y`, `CONFIG_REMOTEPROC_CDEV=y`, `CONFIG_RPMSG_VIRTIO=y`, `RPMSG_CHAR`, `RPMSG_CTRL`, `RPMSG_TTY` as modules, and `kernel-module-ti-k3-r5-remoteproc` in the image. What is missing is a firmware that runs on the core.

The "TI firmware and accelerators" lab installs TI's ready-made echo firmware. This lab writes our own. A Linux core under load has latency peaks (see "PREEMPT_RT in our kernel"), and the R5F core has no OS between our code and the hardware, so it is the place for tight timing loops: PWM, step pulses, fast reaction to a button, protocol bit-banging.

**Plan:**
- Theory: AMP (asymmetric multiprocessing) vs SMP, remoteproc (load the ELF, read its resource table, start the core), RPMsg / virtio / OpenAMP, mailboxes, the `ti_k3_r5_remoteproc` modes (Linux loads the core, or "IPC-only" when U-Boot started it earlier).
- On the board, before any change: `ls /sys/class/remoteproc/`, `cat /sys/class/remoteproc/remoteproc*/{name,state,firmware}`, `dmesg | grep -i -E 'remoteproc|rproc|r5f'`. Find which `remoteprocN` is the MCU and which the MAIN R5F, and which firmware file names they wait for in `/lib/firmware`.
- Zephyr outside Yocto first: install `west` and the Zephyr SDK on the host, check that Zephyr has the board (`boards/beagle/beagley_ai`, a target like `beagley_ai/j722s/main_r5f0_0`) and build `samples/hello_world`. Load it by hand: copy the ELF to `/lib/firmware`, `echo <name> > .../firmware`, `echo start > .../state`, and read the output (the R5F UART, or the trace buffer in `/sys/kernel/debug/remoteproc/remoteprocN/trace0`).
- Pins: choose one or two header pins (an LED and a button) and find the pin, the pad (pinmux) and the GPIO controller (MAIN or MCU domain) in the schematic, the BeagleY-AI pinout docs and our DTS. Linux owns the pinmux and the GPIO banks it uses: make sure Linux does not claim those pins. This is a base DTB change for every board running the firmware: compare a patch of the board DTS with our own `k3-am67a-beagley-custom.dts` that includes it (added to `KERNEL_DEVICETREE` and to `extlinux.conf`), and with an overlay (see "Writing and packaging your own DT overlay"), and set the pinmux on the Zephyr side or in Linux.
- Own logic on the R5F: blink the LED with a fixed period, react to the button, then generate a PWM or a fast toggle. Measure the timing with a logic analyzer or an oscilloscope (if there is one) and compare with the same toggle done from a Linux user-space program.
- IPC: enable OpenAMP / RPMsg in the Zephyr application (resource table, `rpmsg` endpoint), and from Linux send commands (`/dev/ttyRPMSG*` via `rpmsg_tty`, or `/dev/rpmsg*` via `rpmsg_char`): for example set the blink period, read the button counter.
- Yocto integration: build the firmware in our layer. Compare the options: a recipe that only installs a prebuilt ELF into `/lib/firmware` (quick, not reproducible), a recipe that builds with `west` / CMake, `meta-zephyr` (check its `scarthgap` branch) with a multiconfig like `k3r5`. Install the firmware under the name the remoteproc driver waits for, so the core starts at boot.
- Optional: start the core early from U-Boot (`rproc init`, `rproc load`, `rproc start`, the `rproc_fw_binaries` variable) and let Linux attach to it (IPC-only mode). Measure how early the LED starts blinking compared with Linux.
- Fault handling: crash the firmware on purpose (stop answering, a fault) and see what Linux reports and how to restart the core (`echo stop`, `echo start`, `recovery`).

**Done when:** our image contains a Zephyr firmware built by our layer, Linux starts it at boot through remoteproc, it drives a header pin with its own logic (with a measured timing), and a Linux program changes its behaviour and reads its state over RPMsg.

---

## PREEMPT_RT in our kernel: what it gives and how to see it

**Goal:** understand what PREEMPT_RT is, what it is used for and what it cannot do, check whether it works in our kernel, and show its effect with measurements.

**Background:** PREEMPT_RT has been in mainline Linux since 6.12 (before that it was a separate patch set, `linux-yocto-rt` in Yocto). It makes almost all of the kernel preemptible: interrupt handlers run as kernel threads, most spinlocks become sleeping `rt_mutex` locks with priority inheritance, softirqs run in threads. The goal is not speed but a **bounded worst-case latency** for high-priority tasks. What we found (checked 2026-11-29):

* **It is already on in our kernel.** `bb.org_defconfig` of `linux-bb.org` sets `CONFIG_PREEMPT_RT=y` and `CONFIG_NO_HZ_FULL=y`, and our `build/.config` has `CONFIG_PREEMPT_RT=y`, `CONFIG_PREEMPTION=y`, `CONFIG_PREEMPT_RCU=y`, `CONFIG_HZ=250`. Our fragments do not touch them. It is **not checked on the board yet**.
* `CONFIG_NO_HZ_FULL=y` alone does nothing: the tick is stopped only on CPUs listed in the `nohz_full=` kernel parameter, which our `extlinux.conf` does not set.
* `CONFIG_PREEMPT_TRACER` is off. Which latency tracers (`osnoise`, `timerlat`) are enabled is not checked yet.

**Plan:**
- Theory: preemption models (`PREEMPT_NONE`, `PREEMPT_VOLUNTARY`, `PREEMPT`, `PREEMPT_RT`), latency vs throughput, scheduling policies (`SCHED_OTHER`, `SCHED_FIFO`, `SCHED_RR`, `SCHED_DEADLINE`), priority inversion and inheritance. Where it is used: industrial control and PLCs, robotics (ROS 2), motor control, CNC (LinuxCNC), audio. Limits: soft/firm real time with no formal guarantee, lower throughput, the worst case still depends on drivers (out-of-tree ones like the GPU driver), firmware calls (TF-A, OP-TEE, the TI Device Manager), CPU idle states and frequency scaling, caches and DRAM; for hard real time use the R5F core (see "Zephyr on the R5F real-time core").
- How to see that RT is active on the board: `uname -v` (contains `PREEMPT_RT`), `cat /sys/kernel/realtime`, `zcat /proc/config.gz` if `IKCONFIG_PROC` is on, the interrupt threads in `ps -eLo pid,cls,rtprio,comm | grep irq/` (with their `SCHED_FIFO` priority 50), `ktimers/N` and `ksoftirqd/N` threads, `cat /proc/interrupts`.
- Add the tools to the image: `rt-tests` (`cyclictest`, `hackbench`, `pi_stress`, `signaltest`) from `poky/meta/recipes-rt/`, `stress-ng`, `util-linux` `chrt` / `taskset`. Look at `core-image-rt` in poky for reference.
- Measure: `cyclictest -m -p 90 -i 1000 -h 400 -D 10m` on an idle system, then under load (`stress-ng` on CPU and memory, `hackbench`, network traffic with `iperf3`, SD card I/O). Record min / avg / max latency and a histogram.
- Compare with a non-RT kernel: build the same kernel with `CONFIG_PREEMPT=y` or `CONFIG_PREEMPT_NONE=y` (a config fragment, Lab 11), boot it from a second `extlinux.conf` label, and repeat the same measurements. Also compare throughput (`hackbench`, `iperf3`).
- Tuning and its effect: `isolcpus=`, `nohz_full=`, `rcu_nocbs=` in `extlinux.conf` for one isolated A53 core, `irqaffinity=`, CPU idle (`/sys/devices/system/cpu/cpu*/cpuidle`) and cpufreq governor (`performance`), `mlockall()` in the test program. Measure each step.
- Find the sources of latency peaks: `rtla timerlat` / `rtla osnoise` or the ftrace tracers (enable them with a fragment if they are missing).
- Practical test: a small `SCHED_FIFO` program that toggles a GPIO of the 40-pin header with `libgpiod` at a fixed period; measure the jitter with a logic analyzer on the RT and non-RT kernels, and later against the R5F firmware.

**Done when:** it is shown on the board that our kernel runs with PREEMPT_RT, there is a table of `cyclictest` worst-case latencies (idle / load, RT / non-RT, with and without tuning), and the lab write-up explains in which cases PREEMPT_RT is enough for us and when the R5F core is needed.

---

## Network setup: DHCP on Ethernet and networking over USB

**Goal:** understand how the network is configured in our image, find out why Ethernet does not get a DHCP address when the cable is plugged in, and set up the USB-C port as a USB network device (gadget) so that the host gets a network connection to the board over USB.

**Background (known issue):** when the cable is plugged into the Ethernet port, the board does not get an address over DHCP. What we found in the build (checked 2026-11-29), the cause is **not found yet** and needs the board:

* **systemd-networkd manages the network.** It comes with poky's `systemd` `PACKAGECONFIG` (`networkd`, `resolved`) and is enabled in the rootfs together with `systemd-resolved` and `systemd-networkd-wait-online`. `/etc/resolv.conf` points to `/etc/resolv-conf.systemd`. There is no ifupdown (`/etc/network` does not exist); `busybox-udhcpc` is installed but nothing calls it.
* **Our layer has no network configuration.** `/etc/systemd/network/` is empty. The only file that matches Ethernet is systemd's own `/usr/lib/systemd/network/80-wired.network`: `Type=ether`, `Name=!veth*`, `KernelCommandLine=!nfsroot`, `KernelCommandLine=!ip`, `DHCP=yes`. Our `extlinux.conf` has no `ip=` or `nfsroot=`, so on paper it should match and start DHCP. What breaks on the board is the first thing to find.
* **Hardware:** the Ethernet is the CPSW3G switch of the SoC (`CONFIG_TI_K3_AM65_CPSW_NUSS=y`, `CONFIG_TI_K3_AM65_CPSW_SWITCHDEV=y`) with a DP83867 PHY (`CONFIG_DP83867_PHY=y`). The interface name may be `eth0` or `end0`, depending on the `99-default.link` naming policy.
* **USB:** `usb0` (the USB-C port, DWC3, `CONFIG_USB_DWC3_DUAL_ROLE=y`, `CONFIG_USB_DWC3_AM62=y`) has `dr_mode = "otg"` and `usb-role-switch` in our DTS. `usb1` (Cadence USB 3, USB-A ports) is `dr_mode = "host"`. The kernel has the gadget framework built in: `CONFIG_USB_GADGET=y`, `CONFIG_USB_LIBCOMPOSITE=y`, configfs with the `ncm`, `ecm`, `eem` and `rndis` functions, and the legacy `g_ether` as a module (`CONFIG_USB_ETH=m`). Nothing in the image creates a gadget: there is only systemd's `usb-gadget.target`. Which role `usb0` takes when the USB-C cable goes to a PC is not checked yet.

**Plan:**
- Theory: the Linux network stack from the user's side (link, address, route, DNS), what systemd-networkd does with `.link`, `.network` and `.netdev` files and in which order it reads `/usr/lib/systemd/network`, `/run/systemd/network` and `/etc/systemd/network`, DHCP (DISCOVER, OFFER, REQUEST, ACK), link-local addresses. Compare with the other options in Yocto: ifupdown with `init-ifupdown`, ConnMan, NetworkManager.
- Diagnose Ethernet on the board, with the cable plugged in after boot and before boot:
  - link: `ip -d link`, `ethtool eth0` (or `end0`), `dmesg | grep -i -E 'cpsw|am65|dp83867|link'` (`Link is Up` / `Down`);
  - networkd: `networkctl list`, `networkctl status -a`, `journalctl -u systemd-networkd -b`. Is the interface `configured`, `configuring`, `unmanaged` or `no-carrier`, and which `.network` file does it use?
  - DHCP traffic: run `tcpdump` on the host or the router side (or `busybox udhcpc -i eth0 -f` on the board for comparison) and check the DHCP server of the network.
- Find the cause and fix it the Yocto way: a recipe in our layer (for example `recipes-core/systemd-conf/` or a `systemd-conf_%.bbappend`) that installs our own `/etc/systemd/network/*.network` for Ethernet. Decide what `systemd-networkd-wait-online` should do when no cable is plugged in (boot delay, `--any`, `RequiredForOnline=no`).
- Check the USB role: `cat /sys/class/usb_role/*/role`, `ls /sys/class/udc/`, `dmesg | grep -i -E 'dwc3|usb0|role'` with the USB-C cable to the PC. Find out how the role is chosen without a Type-C controller in the DTS (role switch from the ID / VBUS detection or a fixed `dr_mode`), and whether `dr_mode = "peripheral"` is needed: in an overlay (see "Writing and packaging your own DT overlay") or, if every board needs it, in our own `k3-am67a-beagley-custom.dts` that includes the board DTS.
- Quick USB test: `modprobe g_ether` on the board, check `usb0` on the board and the new interface on the PC (`dmesg`, `ip link`), set static addresses by hand and `ping`.
- The proper USB gadget: create it through configfs (`/sys/kernel/config/usb_gadget/`: vendor/product ID, strings, an `ncm` or `ecm` function, plus `rndis` if Windows hosts are needed) with a script and a systemd service tied to `usb-gadget.target`, or with an existing tool (check what poky and meta-openembedded have, for example `gadget-tool` / `libusbgx`). Package it as a recipe in our layer with fixed host and device MAC addresses.
- Addresses over USB: a `.network` file for `usb0` with a static address and the networkd DHCP server (`DHCPServer=yes`, `[DHCPServer]`), so the PC gets an address automatically, like `192.168.7.2` on BeagleBoard.org images. Optionally: link-local only, or sharing the board's Ethernet connection with the PC (`IPMasquerade=`).
- Check: plug and unplug both cables in any order and after a reboot; `ssh root@<board>` over Ethernet and over USB.

**Done when:** the cause of the missing DHCP address on Ethernet is found and explained; Ethernet gets an address when the cable is plugged in before or after boot; when the board is connected to a PC by USB-C the PC gets a network interface with an address from the board without manual steps, and `ssh` works over both links; all network configuration comes from recipes in our layer.

---

# Learning path

The plan goes from the foundation (what boots) to the build system on top of it (how Yocto builds it).

| Stage | Topic | Done | Planned |
|---|---|---|---|
| 1 | Boot chain without Yocto: ROM, U-Boot, kernel, rootfs | Lab 1, Lab 10 | Manual boot and TFTP |
| 2 | Device Tree and overlays | Lab 10 | Writing and packaging your own DT overlay |
| 3 | Yocto core concepts: task pipeline, packages vs deploy, sstate | Labs 2–4, Lab 10 | Build analysis |
| 4 | Variables, overrides, layers | Labs 2, 4–6, 9 | Variables, overrides and layer priorities |
| 5 | Vendor BSP (meta-ti) | Lab 6 (`k3r5`) | Reading the vendor BSP |
| 6 | System updates | | System updates; then A/B updates |
| — | Developer tools | Lab 7 (devtool), Lab 8 (SDK) | |
| — | Kernel and security | Lab 5, Lab 11, Lab 12 | Out-of-tree kernel driver for the LCD1602; Updating the kernel version; TrustZone and OP-TEE; OpenSSH |
| — | Image content and hardware enablement | | Boot-time services audit; TI firmware and accelerators |
| — | Real time: Linux and the R5F cores | | PREEMPT_RT in our kernel; Zephyr on the R5F real-time core |
| — | Networking | | Network setup: DHCP on Ethernet and networking over USB |

### How to investigate on your own

| Question | Tool |
|---|---|
| Where does the value of a variable come from? | `bitbake -e <recipe> \| less`, search `^# \$VAR` for the assignment history |
| Which package installs a file? | `oe-pkgdata-util find-path <path>`, `oe-pkgdata-util list-pkg-files <pkg>` |
| Which tasks does a recipe have, in which order? | `bitbake -c listtasks <recipe>`, `bitbake -g <image>` |
| What changed in the image? | `INHERIT += "buildhistory"`, `buildhistory-diff` |
| Who overrides a recipe? | `bitbake-layers show-appends`, `bitbake-layers show-overlayed` |
| How do others do it? | `grep -rn VAR poky/meta/classes-recipe meta-ti/` |
| What does U-Boot do? | `bootflow scan -lae`, `printenv`, `help <cmd>`, then the sources in `build/tmp/work/.../u-boot-*/git/` |
| What did the kernel get? | `/proc/device-tree`, `dtc -I dtb -O dts <file>.dtb` |

### Ongoing practice

* Keep the **variable glossary** in `labs/yocto_glossary.md`: one line per new variable (what it does, who sets it, where you saw it). Group the variables by machine (`MACHINE_FEATURES`, `KERNEL_DEVICETREE`, `IMAGE_BOOT_FILES`, `WKS_FILE`), distro (`DISTRO_FEATURES`, `INIT_MANAGER`), image (`IMAGE_INSTALL`, `IMAGE_FEATURES`, `IMAGE_FSTYPES`), recipe (`SRC_URI`, `S`, `WORKDIR`, `FILES`, `RDEPENDS`, `PACKAGE_ARCH`) and file lookup (`FILESEXTRAPATHS`, `FILESOVERRIDES`).
* For every lab, write down what you wanted, what broke and where the answer was found.
* Break things on purpose, then read the docs. When asking for help, ask "where is this documented and how did you find out", not only "how".

### Resources

* **Bootlin** (free slides and labs, BeaglePlay variants with the AM62x, a close relative of the AM67A):
  * *Embedded Linux system development*: toolchain, U-Boot, kernel and rootfs by hand (stages 1–2). <https://bootlin.com/training/embedded-linux/>
  * *Yocto Project and OpenEmbedded development*: the base of Labs 1–9 (stages 3–4). <https://bootlin.com/training/yocto/>
  * Thomas Petazzoni, *Device Tree for Dummies* (ELC talk, stage 2).
* **Root Commit** free OpenEmbedded/Yocto training materials on BeaglePlay.
* **Yocto Project documentation** (scarthgap 5.0): *Overview and Concepts Manual* (build pipeline, sstate), *Reference Manual*, especially the *Variables Glossary*, *Tasks* and *Classes* chapters, and the *BitBake User Manual* (operators and overrides). <https://docs.yoctoproject.org/5.0/>
* **U-Boot documentation:** *Standard Boot* (bootstd), *Generic Distro Configuration* (extlinux), *Device Tree overlays*, *TI K3 boards*. <https://docs.u-boot.org/>
* **Linux kernel documentation:** `Documentation/devicetree/usage-model.rst`, `overlay-notes.rst`. The Devicetree specification: <https://www.devicetree.org/specifications/>
* **TI:** Processor SDK Linux for AM67 (*Foundational Components*), the J722S TRM (SPRUJB3, boot ROM chapter).
* **BeagleBoard.org:** BeagleY-AI documentation at <https://docs.beagleboard.org/>.
* **Books:** *Mastering Embedded Linux Programming* (F. Vasquez, C. Simmonds), *Embedded Linux Development Using Yocto Project* (O. Salvador, D. Angolini).
