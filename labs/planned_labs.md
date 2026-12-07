# Planned labs

Labs to do in the future. Each entry has a goal, the background (why it is needed), a rough plan and a "done when" check. When a lab is written, move it out of this list into its own `labN_<name>.md` file.

Known issues of the repository are tracked here as well, as labs that fix them.

The list has two parts:

* **Fundamentals:** labs that cover the gaps of the learning path (see "Learning path" at the end).
* **Features and fixes:** labs that add features to the firmware or fix known issues.

---

# Fundamentals

## The LCD1602 on standard bindings: a chain of drivers described by the Device Tree

**Goal:** drive the same LCD1602 module with drivers that are already in the kernel, without any code of ours, by describing the hardware as it is: two chips connected in series. See how the Device Tree turns this chain into nodes linked by references, and how each driver serves one chip and offers a standard interface to the next one.

**Background:** the display module has two chips. The **PCF8574** is an I2C GPIO expander at `0x27`: it has 8 pins P0–P7, set by one I2C byte write. The **HD44780** is the LCD controller, its inputs are soldered to the expander: P0 → RS, P1 → RW, P2 → E, P3 → backlight, P4–P7 → D4–D7. Our `lcd1602-marquee` driver (Lab 16) has this wiring hard-coded (`LCD_RS 0x01`, `LCD_ENABLE 0x04`, `LCD_BACKLIGHT 0x08`, data in the upper nibble) and writes the bytes to the expander itself. Its DT node, `compatible = "custom,lcd1602-marquee"`, describes our software (a driver with a marquee), not the chips, and the `custom` vendor prefix is not registered, so `dtbs_check` would warn.

The kernel has a binding and a driver for each chip, and our kernel builds them as modules (checked 2026-12-06): `nxp,pcf8574` → `gpio-pcf857x` (`CONFIG_GPIO_PCF857X=m`) turns the expander into an ordinary Linux GPIO controller with 8 lines; `hit,hd44780` → `hd44780` (`CONFIG_HD44780=m`, with `CONFIG_CHARLCD=m`, `CONFIG_AUXDISPLAY=y`) drives an HD44780 through any GPIO lines named in the DT and creates `/dev/lcd`. The second example in `Documentation/devicetree/bindings/auxdisplay/hit,hd44780.yaml` is exactly our module: a PCF8574 at `0x27` with the same wiring.

The resulting stack, each layer a separate driver:

```text
/dev/lcd  ← charlcd (text, escape sequences, drivers/auxdisplay/charlcd.c)
          ← hd44780 (HD44780 protocol; a GPIO *consumer*: data-gpios, enable-gpios, rs-gpios ...)
          ← gpiolib (gpiod_set_array_value_cansleep(), hd44780.c:74–167)
          ← gpio-pcf857x (a GPIO *provider*: gpio-controller, #gpio-cells; set_multiple, gpio-pcf857x.c:177)
          ← I2C core ← i2c-omap (mcu_i2c0)
```

In the DT this is a graph, not only a tree: the parent/child relation is the bus address (the expander is a child of `mcu_i2c0`, `reg = <0x27>`), and the phandle references (`<&pcf8574 4 0>`) are the other wires (GPIO, and in other boards clocks, interrupts, regulators).

Draft overlay, from the binding example (`0` = `GPIO_ACTIVE_HIGH`):

```dts
// SPDX-License-Identifier: MIT
/dts-v1/;
/plugin/;

&{/chosen} {
	overlays {
		k3-am67a-beagley-ai-lcd1602-std.layer = __TIMESTAMP__;
	};
};

&mcu_i2c0 {
	#address-cells = <1>;
	#size-cells = <0>;

	pcf8574: gpio@27 {
		compatible = "nxp,pcf8574";
		reg = <0x27>;
		gpio-controller;
		#gpio-cells = <2>;
	};
};

&{/} {
	display-controller {
		compatible = "hit,hd44780";
		display-height-chars = <2>;
		display-width-chars = <16>;
		data-gpios = <&pcf8574 4 0>, <&pcf8574 5 0>, <&pcf8574 6 0>, <&pcf8574 7 0>;
		enable-gpios = <&pcf8574 2 0>;
		rs-gpios = <&pcf8574 0 0>;
		rw-gpios = <&pcf8574 1 0>;
		backlight-gpios = <&pcf8574 3 0>;
	};
};
```

**Plan:**
- Read the two bindings (`gpio/nxp,pcf8575.yaml`, it covers the whole PCF857x family, and `auxdisplay/hit,hd44780.yaml`): provider properties (`gpio-controller`, `#gpio-cells`) and consumer properties (`*-gpios`), what the two cells after the phandle mean.
- Add `k3-am67a-beagley-ai-lcd1602-std.dtso` to `beagley-overlays`; check it with `fdtoverlay` on the host (Lab 15). Never enable it together with `lcd1602`: both describe the device at `0x27`. A PXE label `tftp-nfs-lcdstd` (`leds-monitor` + `lcd1602-std`) in `host-config/srv/tftp/pxelinux.cfg/`.
- On the board: udev loads `gpio_pcf857x`, `hd44780`, `charlcd` by `MODALIAS` (Lab 16, Step 5.5) — in which order, and what happens when `hd44780` probes before the GPIO controller exists (`-EPROBE_DEFER`, `/sys/kernel/debug/devices_deferred`). The device links the kernel creates from the phandles (`fw_devlink`, `/sys/class/devlink/`).
- See the chain: `ls /sys/bus/i2c/devices/1-0027/` (`driver` → `pcf857x`, a `gpiochipN` below it), `cat /sys/kernel/debug/gpio` (which lines are taken and by whom), `/sys/bus/platform/devices/display-controller/driver`.
- Use it: `printf '\fHello std\n' > /dev/lcd` (`\f` clears the display), the escape sequences of `charlcd.c` (cursor, backlight).
- The middle layer by hand: a variant overlay with the expander node only (no `display-controller`), `libgpiod` tools in the image (`gpiodetect`, `gpioinfo`, `gpioset`): switch the backlight (P3) from user space, then send one HD44780 command by toggling RS/E/D4–D7 with `gpioset`. This is what `hd44780` and our driver do.
- Compare with `lcd1602-marquee`: features (marquee, sysfs attributes vs escape sequences), lines of our code (0 vs ~350), I2C traffic for the same text (our driver writes nibble + E in one byte; the generic path sets GPIO lines through gpiolib), time to write 32 characters.
- Optional: the "proper" design — rewrite `lcd1602-marquee` as a GPIO consumer (`devm_gpiod_get_array()` for the pins named in its own DT node) or keep the standard stack and do the marquee in user space over `/dev/lcd`. `dtbs_check` for both overlays.

**Done when:** the display works with the standard overlay and no code of ours; the lab shows the chain on the board (`pcf857x` bound to `1-0027`, its GPIO lines held by `hd44780`, `/dev/lcd`), the backlight is switched from user space through the expander alone, and there is a comparison table of the standard stack and `lcd1602-marquee`.

---

## Kernel bugs and how to find them: oops, panic, sanitizers, kgdb

**Goal:** break the kernel on purpose in the typical ways (NULL pointer, out-of-bounds, use-after-free, sleeping in atomic context, deadlock, hang, leak), see how each one shows up, and learn the tools that find them: reading an oops, `printk` and dynamic debug, sanitizers (KASAN, KFENCE, UBSAN, kmemleak, lockdep), keeping the log of a panic, and a kernel debugger (kgdb / kdb). Build the debug kernel the Yocto way, without touching the normal image.

**Background:** Lab 16 showed that a failed `probe()` only leaves the device without a driver, while a crash or a hang in a driver can take the boot down. Our `lcd1602-marquee` driver and the `devtool` cycle of Lab 16 are the test bench: each bug is a small change in the driver, deployed with `devtool deploy-target`, plus the kernel's own crash test module LKDTM (`/sys/kernel/debug/provoke-crash/DIRECT`). What our kernel has now (`.config` of `linux-bb.org` 6.12.57, checked 2026-12-06):

* **On:** `KALLSYMS_ALL`, `FRAME_POINTER`, `STACKTRACE` (readable oops back traces); `DYNAMIC_DEBUG`, `FTRACE`, `FUNCTION_TRACER`, `KPROBES`, `KPROBE_EVENTS`, `DEBUG_FS`; `KFENCE=y`, but `KFENCE_SAMPLE_INTERVAL=0`, so it is off until `kfence.sample_interval=` on the command line; `SLUB_DEBUG` (off at boot, `slub_debug=` enables it); `DEBUG_LIST`, `BUG_ON_DATA_CORRUPTION`, `HARDENED_USERCOPY`, `FORTIFY_SOURCE`, `STACKPROTECTOR_STRONG`, `VMAP_STACK`; `SOFTLOCKUP_DETECTOR`, `DETECT_HUNG_TASK`; `MAGIC_SYSRQ` (+ `_SERIAL`); `PSTORE=y`, `PSTORE_RAM=m`; `KEXEC=y`, `CRASH_DUMP=y`; the K3 RTI hardware watchdog (`K3_RTI_WATCHDOG=y`).
* **Off:** `KASAN`, `UBSAN`, `KCSAN`, `DEBUG_KMEMLEAK`, `PROVE_LOCKING` (lockdep), `DEBUG_ATOMIC_SLEEP`, `KGDB`, `LKDTM`; `DEBUG_INFO_NONE=y` (no DWARF: no source lines in `faddr2line` / gdb, and the `-dbg` package of `lcd1602-marquee` was empty); `PANIC_ON_OOPS` off and `PANIC_TIMEOUT=0` (after a panic the board hangs, no reboot).
* **Arch notes:** arm64 supports KASAN generic and software tags (`HAVE_ARCH_KASAN_SW_TAGS`); `HAVE_ARCH_KASAN_HW_TAGS` and `ARM64_MTE=y` are only kernel support: the Cortex-A53 (ARMv8.0) has no MTE, which needs ARMv8.5. KMSAN (uninitialized memory) is x86-only. `RANDOMIZE_BASE=y` (KASLR) moves the kernel addresses at every boot: `nokaslr` for gdb.
* **Not checked yet:** whether the BeagleY-AI exposes JTAG for OpenOCD; whether a `ramoops` reserved-memory region exists in our DTB (pstore needs one, probably through an overlay of our `beagley-overlays`).

**Plan:**
- Yocto side first: a debug kernel without changing the normal one. A `debug.cfg` fragment (`DEBUG_INFO_DWARF5`, `GDB_SCRIPTS`, `KASAN` generic, `UBSAN`, `DEBUG_KMEMLEAK`, `PROVE_LOCKING`, `DEBUG_ATOMIC_SLEEP`, `LKDTM=m`, `KGDB`, `KGDB_SERIAL_CONSOLE`, `KGDB_KDB`) enabled only from a kas overlay file (`kas-project.yml:kas-debug.yml`), with its own `CONFIG_LOCALVERSION` (`-beagley-dbg`): KASAN changes the module ABI without changing `vermagic` otherwise, so modules of the normal kernel must refuse to load. Check every option in `build/.config` (Lab 11). Compare `Image` size, boot time and free memory with the normal kernel; boot it over TFTP + NFS with its own rootfs (Lab 14).
- Read an oops: inject a NULL dereference in `lcd1602_probe()`. Parts of the message (`Unable to handle kernel NULL pointer dereference at virtual address ...`, `pc : lcd1602_probe+0x.../0x... [lcd1602_marquee]`, `lr`, registers, `Call trace:`, `Tainted: ... O` for an out-of-tree module); what happens to the udev worker and to `modprobe`; `scripts/faddr2line` and `scripts/decode_stacktrace.sh` with the `.ko` / `vmlinux` from the build tree, before and after `DEBUG_INFO`.
- Debug by printing, the obvious way first: `pr_info` / `dev_info` around the bug, log levels and `dmesg -n`, then `pr_debug` / `dev_dbg` switched on at run time with dynamic debug (`/sys/kernel/debug/dynamic_debug/control`, `dyndbg=` for a module), `trace_printk` and the ftrace `function_graph` tracer on our driver's functions, a kprobe event on `lcd1602_write` without changing the code. When printing changes the timing and hides the bug.
- Memory bugs with sanitizers: out-of-bounds on `marquee_buf`, use-after-free (`kfree` then access), double free, a leak in `probe()` — with KASAN (report format: access type, allocation and free stacks, shadow memory), with KFENCE on the normal kernel (`kfence.sample_interval=100`, sampling, why it is fit for production), with `slub_debug=FZPU`, and kmemleak (`/sys/kernel/debug/kmemleak`). UBSAN for undefined behaviour (shift, signed overflow, array index).
- Locking and context bugs: `msleep()` under a spinlock (`BUG: sleeping function called from invalid context`, `DEBUG_ATOMIC_SLEEP`), the driver mutex taken twice or in the wrong order (lockdep report), an endless loop with preemption off in the marquee work (soft lockup), a task blocked forever (hung task, 120 s).
- Panic: `echo c > /proc/sysrq-trigger`, `panic_on_oops=1`, `panic=10` for an automatic reboot; keep the log across the reboot with pstore / ramoops (reserved-memory node, `/sys/fs/pstore/`), the hardware watchdog resetting a hung board. Optional: kdump (`crashkernel=`, `kexec-tools`, `makedumpfile`, `crash`) and why it costs more.
- Kernel debugger: kgdb over the UART with `kgdboc=ttyS2,115200` and `kgdbwait` or `echo g > /proc/sysrq-trigger`, `gdb-multiarch` (or the Yocto `gdb-cross-aarch64`) on the host with `vmlinux` and `nokaslr`; the `lx-symbols`, `lx-dmesg`, `lx-lsmod` helpers from `GDB_SCRIPTS`; a breakpoint in `lcd1602_probe()` and stepping through it. kdb on the console without a host. The console and kgdb share `ttyS2`: `agent-proxy` or a second UART. Optional: JTAG with OpenOCD, if the board allows it.
- Summary table: bug class × symptom without tools × tool that finds it × cost (rebuild, run-time overhead, fit for production).

**Done when:** each injected bug (NULL dereference, out-of-bounds, use-after-free, leak, sleep in atomic, deadlock, soft lockup) is reproduced on the board and found with at least one tool, with its report in the lab; an oops is decoded to a source line; the log of a panic is read after the reboot; kgdb stops at a breakpoint in our driver; and the debug kernel is built from a kas overlay while the normal image stays unchanged.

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

## Layer map: BSP, distro and the vendor images

**Goal:** know for every layer in `kas-project.yml` why it is there, what it gives our image and who maintains it. Find out which layers and distro the official images are built from, so it is clear why our build does not behave like them out of the box.

**Background:** the layers in `kas-project.yml` were picked at the start of the project from suggestions, without checking why each one is needed. Our image is BSP only: `meta-ti-bsp` and `meta-beagle` give the machine, kernel, U-Boot and firmware, but no distro policy (what runs at boot, how the USB port or the network is set up, which demos and SDK parts are installed). The two official images on disk are different products:

* `beagley-ai-debian-13.6-iot-v7.1-k3-arm64-...img.xz` (BeagleBoard.org) is **Debian, not Yocto**. The board-specific user space (for example the USB gadget network) comes from Debian packages, not from any Yocto layer.
* `beagley-ai-edge-ai-11.00.00.08-2025-09-06.img.xz` (TI Edge AI SDK) is Yocto, but with the TI distro **Arago**, not poky. Strings in the image show `Arago 2025.01`, package feeds `.../arago-master/prod/j722s-evm/...` and `Kernel fitImage for Arago/6.12.17+git/j722s-evm`. So it is built for `MACHINE = j722s-evm` (the TI EVM) with the TI kernel 6.12, not `linux-bb.org`, and the BeagleY-AI is enabled through overlays (`k3-am67a-beagley-ai-edgeai-apps.dtbo`, `k3-am67a-beagley-ai-csi0-imx219.dtbo`). The distro and SDK layers (Arago, the TI SDK and Edge AI layers) are not in our `kas-project.yml`.

What is already known from the `layer.conf` files: `meta-beagley-ai` → `meta-ti-bsp`, `meta-beagle`; `meta-beagle` → `meta-ti-bsp`; `meta-ti-bsp` → `core`, `meta-arm` (and recommends `openembedded-layer`, used through `BBFILES_DYNAMIC`); `meta-arm` → `arm-toolchain`. `meta-yocto-bsp` (the poky reference boards) may not be needed at all. `meta-ti-extras` is not used: it has the CC33xx Wi-Fi firmware and an old USB gadget recipe for the BeagleBone (`gadget-init`, `COMPATIBLE_MACHINE = "(ti33x)"`).

**Plan:**
- Inventory: `bitbake-layers show-layers`; for each layer write down the repository, the maintainer (`README`, `MAINTAINERS`), `LAYERDEPENDS`, `LAYERRECOMMENDS`, `BBFILES_DYNAMIC`, and draw the dependency graph. Classify each layer: core, distro, SoC vendor BSP, board BSP, software collection, proprietary firmware.
- What each layer really gives us: `bitbake-layers show-recipes`, `show-appends`, `show-overlayed`; for the packages of the image manifest, find the recipe (`oe-pkgdata-util lookup-recipe`) and its file (`bitbake -e <recipe> | grep ^FILE=`). Remove a suspected unused layer (`meta-yocto-bsp`, `meta-oe`) and check with `bitbake -p` and an image build what breaks.
- The layer ecosystem: the OpenEmbedded Layer Index (layers.openembedded.org): find a recipe across all layers (`cc33xx-fw`, the gadget setup), check the branch compatibility. What "Yocto Project Compatible" means and `yocto-check-layer`.
- How TI assembles its SDK: TI's `oe-layersetup` tool and its config files for the Processor SDK and the Edge AI SDK (scarthgap / 11.x). List their layers and commits and compare with ours. Read the Arago distro config (`DISTRO_FEATURES`, init manager, package format) and the image recipes and packagegroups of the SDK image.
- The official images: on the board (or loop-mounted read-only on the host) record `/etc/os-release`, `uname -a`, `/proc/device-tree/compatible`, the boot files (`uEnv.txt` / `extlinux.conf`), the package list (`opkg list-installed` on Arago, `dpkg -l` on Debian), and find which package sets up the USB gadget network (`opkg search` / `dpkg -S` on the file of its systemd unit or script).
- Comparison table: feature (USB gadget network, Wi-Fi, GPU, C7x / NPU, camera overlays, kernel, init, package manager) × image (ours, TI Arago Edge AI, BeagleBoard.org Debian) → where it comes from (layer + recipe, or Debian package).
- Decide for each missing feature, without implementing it here: add a layer, take a recipe into our layer, or write our own. The firmware and accelerator part goes to "TI firmware and accelerators".
- Optional: build TI's own image with `oe-layersetup` in a separate directory (hours and tens of GB) and compare.

**Done when:** for every layer in `kas-project.yml` there is a line with its role, source and what it gives our image (and unused layers are removed or justified), there is a dependency graph, and the comparison table explains for each feature of the official images which layer or package provides it and why our image does not have it.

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

**Background (known issue):** the kernel and DTBs exist in two copies. U-Boot boots `Image` and `dtb/ti/*.dtb` from the FAT partition, which wic fills from `DEPLOY_DIR_IMAGE` (`IMAGE_BOOT_FILES`) at image build time. The packages `kernel-image-image` (`MACHINE_ESSENTIAL_EXTRA_RDEPENDS` in meta-ti `k3.inc`) and `kernel-devicetree` (`ti-soc.inc`) also install them into the rootfs `/boot`, which nothing reads at boot. Updating the kernel package on the target would change only `/boot`, and the old kernel would still boot. Since Lab 11 trimmed the modules, this `/boot` copy (47 MiB) is the largest part of the rootfs (139 MiB). Since Lab 15 the 40 kernel overlays are in two copies as well: `dtb/overlays/` on the FAT partition (`BEAGLEY_KERNEL_OVERLAYS`) and `/boot/dtb/ti/` in the rootfs.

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
- Overlays against the new base DTB (skipped in Lab 15): our `beagley-overlays` are built without the base, so a renamed label or node shows up only at boot. Apply them to the new base on the host with `fdtoverlay` (Lab 15, Step 2). For overlays kept in the kernel tree (`.dtso` + `dtb-$(CONFIG_ARCH_K3)` line in `arch/arm64/boot/dts/ti/Makefile`, `KERNEL_DEVICETREE:append`: bb_org-6_12 has a fixed list), a composite `<name>-dtbs := <base>.dtb <overlay>.dtbo` makes the kernel build apply them and fail on a broken one.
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

## FIT images, verified boot and the K3 chain of trust

**Goal:** understand what a FIT image (Flattened Image Tree) is, why it replaced the legacy `uImage`, how Yocto builds and signs it, how to boot it correctly from U-Boot, and where it fits into secure boot on the AM67A: who checks what, from the ROM to the kernel.

**Background:** we never asked for a FIT, but the build makes one. meta-ti `k3.inc` sets `KERNEL_IMAGETYPES = "Image fitImage"`, `KERNEL_CLASSES += "kernel-fitimage"`, `UBOOT_SIGN_ENABLE = "1"`, `UBOOT_SIGN_KEYNAME ?= "custMpk"`, `UBOOT_SIGN_KEYDIR ?= "${TI_SECURE_DEV_PKG}/keys"`, `FIT_HASH_ALG ?= "sha512"`, `FIT_SIGN_ALG ?= "rsa4096"`; load addresses come from `ti-soc.inc` (`UBOOT_LOADADDRESS = "0x82000000"`). What we found in Lab 14 (2026-12-03):

* Our `fitImage` (12.6 MiB, source `build/deploy-ti/images/beagley-custom/fitImage-its-beagley-custom`) has the gzip kernel (`load = <0x82000000>`), the base DTB and about 40 BeagleBoard.org overlays (`load = <0x88000000>`), one configuration per DTB / DTBO (`default = "conf-ti_k3-am67a-beagley-ai.dtb"`), `sha512` hashes and `sha512,rsa4096` signatures with `key-name-hint = "custMpk"`.
* U-Boot is built with `CONFIG_FIT=y`, `CONFIG_FIT_SIGNATURE=y`, `CONFIG_RSA=y`, and `u-boot.img` contains a public key (`rsa,modulus`, `required-mode`): `uboot-sign.bbclass` puts it into the U-Boot DTB. Whether U-Boot **requires** a valid signature is not checked yet.
* We do not boot the FIT: extlinux loads `Image` + DTB, so anyone who can write the FAT partition can replace the kernel, and the signatures do nothing. The FIT still takes 12.6 MiB in the rootfs `/boot` (part of the known issue "System updates and the duplicated kernel / DTBs").
* `tispl.bin` and `u-boot.img` are FIT images too (built by binman), but their parts are checked by TI's own scheme: an X.509 certificate per part (`cert.ti-spl.fit.images.{atf,dm,fdt-0,spl,tee}.ti-secure`, `cert.u-boot.fit.images.{uboot,fdt-0}.ti-secure` in the U-Boot build directory), verified by TIFS. These are the 5 + 2 `Authentication passed` lines in the boot log.
* `custMpk` is TI's public development key, the same for everyone: signing with it shows the mechanism but protects nothing. The SoC is `HS-FS` (field securable): no customer keys in eFuse yet, so the ROM does not enforce a chain of trust. Enforcing it means converting the chip to `HS-SE` by burning eFuses, which is **irreversible**.

**Plan:**
- Theory: the legacy `uImage` (64-byte header, one image, CRC32) and its limits; FIT as a DTB with `images` and `configurations`; hashes vs signatures; why the configuration is signed and not each image alone (mix-and-match attack). Verified boot (U-Boot) vs secure boot (ROM and TIFS) vs measured boot.
- Read the FIT on the host: `sudo apt install u-boot-tools`, `dumpimage -l build/deploy-ti/images/beagley-custom/fitImage`, compare with the `.its`; `dtc -I dtb -O dts` of the FIT itself (it is a DTB).
- How Yocto builds it: `poky/meta/classes-recipe/kernel-fitimage.bbclass` and `uboot-sign.bbclass` (scarthgap), `conf/image-fitimage.conf`; the task that assembles it, the variables (`FIT_*`, `UBOOT_SIGN_*`, `KERNEL_IMAGETYPES`), where the public key goes into the U-Boot DTB. Find who provides `TI_SECURE_DEV_PKG` (`ti-k3-secdev`).
- Boot it by hand (with the TFTP setup from Lab 14): `tftp ${addr_fit} beagley/fitImage`, `iminfo`, `bootm ${addr_fit}#conf-ti_k3-am67a-beagley-ai.dtb`, then with an overlay configuration added (`#conf-...-i2c1-400000.dtbo`). Check in U-Boot's output which hashes and signatures it verified. Check whether extlinux / PXE can boot a FIT (`KERNEL` with `#<config>`).
- Break it: change one byte of the kernel inside the FIT and see the hash error; boot an unsigned FIT and see whether U-Boot refuses it. Find the `/signature` node in the U-Boot control DTB (`fdt addr ${fdtcontroladdr}`, `fdt print /signature`) and its `required` property.
- Own key: generate a key pair, sign the FIT with it (`UBOOT_SIGN_KEYDIR`, `UBOOT_SIGN_KEYNAME`, `FIT_GENERATE_KEYS`), make the signature required, and show that a FIT signed with `custMpk` or not signed at all is refused. Keep a recovery path (a spare SD card with the current image).
- The K3 chain of trust, reading only, **no eFuse burning**: ROM → `tiboot3.bin` (X.509, MPK) → TIFS → `tispl.bin` parts → `u-boot.img` parts → kernel FIT. Which link is enforced on `HS-FS` and which only on `HS-SE`; where U-Boot's own signature check sits. TI documentation: Processor SDK "Foundational Components → U-Boot → Secure boot / FIT signature", the J722S TRM security chapter.
- Decide for our firmware: boot the FIT instead of `Image` + DTB (one file, overlays as configurations, signatures), or stop building it (`KERNEL_IMAGETYPES:remove = "fitImage"` / `KERNEL_CLASSES:remove`) and remove it from the rootfs. Feed the result into "System updates and the duplicated kernel / DTBs".

**Done when:** you can explain each node of our FIT and which Yocto variable produced it; the board boots the FIT by hand with and without an overlay configuration; a modified or wrongly signed FIT is refused by U-Boot (shown on the board); there is a diagram of the chain of trust with what is enforced on `HS-FS`; and there is a decision on keeping or dropping the FIT in our image.

---

## Compressed kernel image: does it boot faster?

**Goal:** find out whether a compressed kernel (`Image.gz`, `Image.lzo`, `Image.lz4`, `Image.lzma`) boots faster than the plain `Image` from the SD card and over TFTP, by measuring load and decompression time on the board, and keep the format that wins.

**Background (checked 2026-12-05):**
* **We boot an uncompressed kernel.** `KERNEL_IMAGETYPE = "Image"` (meta-ti `k3.inc`, with `KERNEL_IMAGETYPES = "Image fitImage"`): `Image` is 35 703 296 bytes (34.0 MiB) on the FAT partition and in the rootfs `/boot`. Only the `fitImage` (FIT lab) carries a gzip kernel.
* **An arm64 kernel cannot decompress itself** (unlike `zImage` on 32-bit ARM or `bzImage` on x86): the bootloader does it. U-Boot `booti` (`cmd/booti.c`) detects the format by its magic, decompresses from `kernel_addr_r` (`0x82000000`) to `kernel_comp_addr_r` and `memmove`s the result back. `beagley-ai.env` already sets `kernel_comp_addr_r=0x85000000` and `kernel_comp_size=0x20000000`: room for 48 MiB of decompressed kernel before `fdt_addr_r` (`0x88000000`). extlinux and PXE (`pxe_utils.c`) boot through `booti`, so `KERNEL ../Image.gz` should work as is.
* **U-Boot decompressors:** `CONFIG_GZIP`, `CONFIG_LZ4`, `CONFIG_LZMA`, `CONFIG_LZO` are enabled, `CONFIG_ZSTD` is not (and `xz` is not supported by `booti`).
* **The kernel builds the formats itself:** `arch/arm64/boot/Makefile` has `Image.gz` (`gzip -n -9`), `Image.lz4`, `Image.lzma` (`lzma -9`), `Image.lzo` (`lzop -9`), `Image.zst`, `Image.bz2`, `Image.xz`. Yocto builds every name listed in `KERNEL_IMAGETYPES` with `make` and deploys it; `Image.lz4` needs `lz4-native` in the kernel `DEPENDS`.
* **Sizes of our `Image` compressed on the host** (same options as the kernel): `Image.gz` 12 338 101 bytes (11.8 MiB, 35 %), `Image.lzo` 14 115 481 (13.5 MiB), `Image.lzma` 8 728 034 (8.3 MiB); `Image.lz4` not measured (no `lz4` on the host).
* **Load speeds measured in Lab 14:** SD card `35703296 bytes read in 379 ms (89.8 MiB/s)`; TFTP raw ~9–12 MB/s (1468-byte blocks, `CONFIG_TFTP_WINDOWSIZE=1`), so `Image` alone is ~3–3.5 s.
* **Expectation (to be checked, the decompression speed of U-Boot on the A53 is unknown):** from the SD card the card is faster than any decompression, so `Image` wins or ties (`gzip`: 0.13 s load + decompression; `lzma` is surely slower). Over TFTP a 3× smaller file saves ~2 s, so a fast decompressor (`lzo`, `lz4`, maybe `gzip`) should win clearly. A bigger `CONFIG_TFTP_WINDOWSIZE` is the competing fix for the network case.

**Measuring tools:**
* U-Boot `time <command>` (`CONFIG_CMD_TIME=y`): `time load mmc 1:1 ${kernel_addr_r} /Image.gz`, `time tftp ${kernel_addr_r} beagley/Image.gz`.
* Decompression alone: `time unzip <src> <dst>` for gzip (`CONFIG_CMD_UNZIP=y`), `time lzmadec <src> <dst>` for lzma (`CONFIG_CMD_LZMADEC=y`); there is no command for lzo / lz4.
* The whole `booti` (decompression + moving the kernel): timestamps of the UART lines on the host, from the `booti` command to `Starting kernel ...`. `minicom` is installed (timestamp option); `tio -t` or `grabserial` would give finer ones.
* Optional: `CONFIG_BOOTSTAGE` + `CONFIG_CMD_BOOTSTAGE` (`bootstage report`) in our U-Boot config fragment (`recipes-bsp/u-boot/files/`); with `CONFIG_BOOTSTAGE_FDT` the timings land in the DT for Linux. Check whether `booti` decompression has its own bootstage mark.
* End-to-end: kernel `[    0.000000]` timestamps and `systemd-analyze` show only the time after U-Boot; the comparison is about the U-Boot part.

**Plan:**
- Reference: `time load` / `time tftp` of `Image` (5 runs each), then the time from `booti` to `Starting kernel ...`.
- Build the variants: `KERNEL_IMAGETYPES:append = " Image.gz Image.lzo Image.lz4 Image.lzma"` in our kernel bbappend (plus `DEPENDS += "lz4-native"`); check `build/deploy-ti/images/beagley-custom/` and the sizes.
- From the SD card, by hand in the U-Boot console (as in Lab 14, Step 1): copy each variant to the FAT partition, `time load`, then `booti` and the UART timestamps. Separately `time unzip` / `time lzmadec` for the pure decompression speed (MiB/s on the A53).
- The same over TFTP (`time tftp`, the files are already served from `beagley/`).
- Table: format, size, load SD, load TFTP, decompression, total to `Starting kernel`. Check the CPU clock U-Boot runs at, it limits the decompression.
- Decide: keep `Image`, or switch `IMAGE_BOOT_FILES` and `extlinux.conf` (and the PXE menu in `host-config/`) to the winner; the rootfs `/boot` copy follows `KERNEL_IMAGETYPE`. Optionally compare with a bigger `CONFIG_TFTP_WINDOWSIZE` for the network case.

**Done when:** the table with measured times for every format from the SD card and over TFTP is in the lab, the U-Boot decompression speed of each format is known, and the image boots the chosen kernel format (or the lab explains why `Image` stays).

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
- Pins: choose one or two header pins (an LED and a button) and find the pin, the pad (pinmux) and the GPIO controller (MAIN or MCU domain) in the schematic, the BeagleY-AI pinout docs and our DTS. Linux owns the pinmux and the GPIO banks it uses: make sure Linux does not claim those pins. This is a base DTB change for every board running the firmware: compare a patch of the board DTS with our own `k3-am67a-beagley-custom.dts` that includes it (added to `KERNEL_DEVICETREE` and to `extlinux.conf`), and with an overlay in our `beagley-overlays` recipe (Lab 15), and set the pinmux on the Zephyr side or in Linux.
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

## Kernel audit: who did what, file watches and configuration changes

**Goal:** understand the Linux audit subsystem: which events the kernel records by itself and which ones user space sends, how rules on system calls and files work, and use it on the board: log who reads or changes a file, who changes the configuration and which programs are started, and read the results with `ausearch` and `aureport`. Ship `auditd` and our rules from the layer.

**Background (checked 2026-12-07, Lab 17):**

* The kernel has it: `CONFIG_AUDIT=y`, `CONFIG_AUDITSYSCALL=y` in `build/.config`. Audit starts disabled (`audit_enabled=0`, no `audit=` on the command line).
* Without our choice journald turned audit on (`Audit=yes` by default, `journald-server.c:2468`, `journald-audit.c:544–549`). There is no `auditd`, so the kernel printed every record with `kauditd_printk_skb()` (`kernel/audit.c:540`) to the UART console and journald stored them too: `type=1334` (BPF programs loaded and unloaded by systemd for cgroup device control) and, at login, `1006 LOGIN` + `1300 SYSCALL` (`write` to `/proc/self/loginuid` by `systemd-executor`) + `1327 PROCTITLE`. A `1305 CONFIG_CHANGE` record is written only when audit is already on (`audit_do_config_change()`, `kernel/audit.c:402–417`). Lab 17 switches this off with `Audit=no` in a journald drop-in; this lab has to take that into account.
* User space: no `auditd` in the image. The `audit` 4.0.2 recipe is in meta-oe, which we already use (`meta-openembedded/meta-oe/recipes-security/audit/audit_4.0.2.bb`). It builds the packages `auditd` (`auditd`, `auditctl`, `ausearch`, `aureport`, `augenrules`, `auditd.service`, `audit-rules.service`), `audispd-plugins` and `audit` (`libaudit`). Its default rules come from `rules/10-base-config.rules`.
* Records sent by trusted programs (`USER_LOGIN`, `USER_AUTH`, `SERVICE_START`) are missing: systemd is built without audit (`-AUDIT`, `PACKAGECONFIG[audit]` follows `DISTRO_FEATURES`, `systemd_255.22.bb:80`, `:144`), and libpam has `PACKAGECONFIG ??= ""` (`libpam_1.5.3.bb:59–61`).
* Storage: `/var/log` is on tmpfs (Lab 17), and the recipe creates `/var/log/audit` with tmpfiles (`audit-volatile.conf`). The audit log is lost at every reboot.
* Processes started before audit is enabled have no audit context, so syscall rules do not see them. The kernel parameter `audit=1` (our `extlinux.conf` `APPEND`) enables audit from the start; `audit_backlog_limit=` sizes the queue for early boot.

**Plan:**
- Theory: where records come from (hooks in the kernel, filter lists `task` / `exit` / `user` / `exclude` / `filesystem`), the `kauditd` thread, `NETLINK_AUDIT` (unicast to the registered `auditd`, multicast to readers like journald, `printk` when nobody is registered). The record format: `type`, `audit(<time>:<serial>)`, and events made of several records (`SYSCALL`, `PATH`, `CWD`, `PROCTITLE`, `EOE`). `auid` and `ses` (the login UID that survives `su` / `sudo`), rule syntax, `-e 2` (rules locked until reboot), backlog, rate limit and the failure mode (`-f`), the cost of rules.
- Add `auditd` to the image. Before starting it, trace the path of a record without `auditd` (console, journal); then start it and see where the records go (`/var/log/audit/audit.log`); `auditctl -s` (enabled, pid, backlog, lost).
- Who sends what: kernel events (login, BPF, module loading, `CONFIG_CHANGE` when a rule changes) and user-space records (`auditctl -m`, PAM, systemd). Enable `audit` in `DISTRO_FEATURES` (systemd) and `PACKAGECONFIG:append:pn-libpam = " audit"`, rebuild, and compare the records of one login with and without.
- File watches: writes and attribute changes (`-w /etc/passwd -p wa -k identity`, `-w /etc/systemd/ -p wa -k systemd-config`), reads of a secret file (`-p r`, e.g. a key under `/etc`), a change of our own service configuration.
- Syscall rules: program start (`execve`), file deletion in a directory (`unlinkat` with `-F dir=`), signals (`kill`), module loading (`init_module`, `finit_module`), time changes (`settimeofday`, `clock_settime`, `adjtimex`), host name changes (`sethostname`).
- Read the results: `ausearch -k <key> -i`, `aureport --summary`, `aureport -x` (programs), `aureport --login`. Go through one event field by field.
- A debugging case: find which process changes or deletes a file when we do not know the process in advance, and compare with `strace` and `inotifywait`.
- From the layer: a `.bbappend` to `audit` with our `/etc/audit/rules.d/*.rules` (loaded by `augenrules` at boot) and `auditd.conf` (log size and rotation, `space_left_action`); decide where the log lives (tmpfs or a persistent path, SD card wear); `audit=1` in `extlinux.conf`.
- Cost: boot time and CPU load with a heavy rule (`execve` + `openat` for all users); lock the rules with `-e 2` and try to change them.
- Optional: send records off the board (`audisp-remote` or the syslog plugin from `audispd-plugins`).

**Done when:** `auditd` runs on the board from our image with rules installed by our layer; the lab shows records for a login, a file write, a file read, a program start and a configuration change, each found with `ausearch -k` and explained field by field; the login records with and without the `audit` distro feature are compared; the place of the audit log is decided and documented; the overhead of a heavy rule is measured.

---

## CPU frequency scaling and idle states on the J722S (BSP work)

**Goal:** let Linux manage the power of the A53 cores on the BeagleY-AI: frequency scaling (cpufreq) and CPU idle states (cpuidle). Measure what each gives in current, temperature, fan level and latency, and carry the changes in our layer (a DT overlay or a kernel patch), not in meta-ti.

**Background (checked 2026-12-07, Lab 17):**

* All four A53 cores run at a fixed 1.2 GHz: `clk:135:0` … `clk:138:0` = `1200000000` in `clk_summary` (TI SCI clocks, owned by the Device Manager firmware on the WKUP R5F; Linux asks for a rate through `sci-clk`). `/sys/devices/system/cpu/cpufreq` is empty; cpuidle `current_driver` is `none`, there is no `cpu0/cpuidle`. In idle the cores only execute `WFI`: the clock stops, the power stays on.
* The kernel has the drivers: `CONFIG_ARM_TI_CPUFREQ=y`, `CONFIG_CPUFREQ_DT=m`, `CONFIG_ARM_PSCI_CPUIDLE=y`, `CONFIG_ARM_PSCI_CPUIDLE_DOMAIN=y`, `CONFIG_HOTPLUG_CPU=y`.
* The Device Tree description is missing: the CPU nodes of `k3-j722s.dtsi` have no `operating-points-v2` and no `cpu-idle-states`. The close relative AM62P has an OPP table (`k3-am62p5.dtsi:50`, `:104`, `compatible = "operating-points-v2-ti-cpu"`) checked against the efuse speed grade (`am62p5_efuse_xlate()` in `ti-cpufreq.c`). `ti-cpufreq.c` (`:494` and on) and the blocklist of `cpufreq-dt-platdev.c` (`:181–190`) list `ti,am625`, `am62a7`, `am62p5` and others, but not `ti,j722s`. So with only an OPP table in the DT, the generic `cpufreq-dt` would probably be used, without the speed grade check; to be verified.
* Not checked yet: which voltage and frequency points the AM67A datasheet allows and whether the A53 supply on the BeagleY-AI (TPS65219 PMIC) can be scaled (if not, this is frequency scaling only); which PSCI idle states TF-A implements for the J722S (`plat/ti/k3`); what the TI SDK kernel (ti-linux 6.12) and the official images do for J722S.
* Baseline from Lab 17 (2026-12-07; SD card, extlinux label `safe`, only USB-UART and power through a USB-C tester; an Ethernet cable alone adds ~100 mA). Removing busybox syslog and kernel audit in Lab 17 did not change the current.

| State | V | A | W | °C (zone 0/1/2) |
|---|---|---|---|---|
| U-Boot prompt, 60 s | 5.12 | 0.55 | 2.84 | — |
| Linux idle, ~3 min after login | 5.06 | 0.87 | 4.43 | 49.5 / 51.0 / 51.0 |
| Linux 4×load, 60 s | 5.05 | 0.97 | 4.94 | 51.0 / 52.8 / 53.9 |

* Linux idle draws 320 mA more than U-Boot, but full load adds only 100 mA: the cores are powered and clocked all the time, load adds only the dynamic part. In U-Boot one A53 core runs (Linux starts the other three through PSCI) and only the peripherals the loader touches are on.
* The fan (`pwm-fan`, `k3-am67a-beagley-ai.dts:188–202`, thermal zone `main0` `:496–528`): trips 40 / 48 / 60 °C → levels 1 / 2 / 3 (PWM 75 / 125 / 175 of 255). Idle at ~50 °C is above 48 °C, so the fan runs at level 2 all the time: ~4400 rpm, **50–60 mA** (measured by unplugging it). Under load (53.9 °C) the level does not change. The tachometer gives ~148 interrupts per second on CPU0 (`irq/527-cooling` thread on `PREEMPT_RT`). Lower CPU power → below 48 °C → fan at level 1: a second saving.
* Power domains on in idle (`pm_genpd_summary`): USB `f900000.usb` and `f920000.usb` with their PHYs, PCIe `f102000.pcie` (nothing connected), Ethernet `8000000.ethernet` (PHY DP83867, polled, `irq=POLL`), both MMC, three UARTs, the fan PWM `23020000.pwm`, and all three R5F subsystems (`78000000` WKUP, `79000000` MCU, `78400000` MAIN) although only the WKUP R5F runs (Device Manager, `attached`); the C7x DSPs are `offline`. Off: video codec, DSS, audio, most I2C, timers, watchdogs.
* Other wake-ups in idle (`/proc/interrupts`, 13.9 s): `IPI0` rescheduling 2091 (CPU2: 1604), `arch_timer` 1081, `IPI5` 112, `mmc1` 39.
* So of the 320 mA, the fan is ~55 mA; ~265 mA are the cores and the power domains, split not yet measured.

**Plan:**
- Theory: dynamic power (`P ≈ C·V²·f`) and leakage, OPPs, DVFS vs frequency scaling only; cpufreq policies and governors (`schedutil`, `ondemand`, `performance`, `powersave`, `userspace`); cpuidle: `WFI`, core and cluster power-down, PSCI `CPU_SUSPEND`, entry and exit latency, target residency, idle governors (`menu`, `teo`); the effect on PREEMPT_RT latency.
- First, where the ~265 mA go, on the running board without a rebuild (same conditions as the baseline; wait 60 s after each change, record A, then undo it): `ip link set eth0 down` (PHY powered down); cores 1–3 offline with `echo 0 > /sys/devices/system/cpu/cpuN/online` (PSCI `CPU_OFF` powers the core down, unlike `WFI`: the upper bound of what idle states can save); then, if safe, unbinding the unused PCIe and USB controllers so genpd switches their domains off. Result: a table "what is off | A | Δ to idle".
- Find what exists: the TI documentation (Processor SDK Linux for AM67, *Power Management*), the TI kernel tree for J722S OPPs and idle states, TF-A sources in our build for the K3 PSCI states, the official image on the board (`/sys/devices/system/cpu/cpufreq`, `cpuidle`).
- Read the speed grade of our chip from the efuse, the way `ti-cpufreq` does for the AM62P, to know the allowed maximum frequency.
- Prototype cpufreq: an OPP table for the A53 cores in an overlay (our `beagley-overlays`, Lab 15); if the SoC match is needed, a kernel patch for `ti-cpufreq.c` / `cpufreq-dt-platdev.c` through the `linux-bb.org` bbappend (`git format-patch`, Lab 16). Check with `scaling_available_frequencies`, `scaling_cur_freq` and `clk_summary`.
- Measure: current, temperature and fan level in idle and under 4×load for each fixed OPP (`userspace` governor), then with `schedutil`; the time and energy of a fixed workload; boot time.
- Idle states: if TF-A supports them, add `cpu-idle-states` (`arm,idle-state` with the PSCI parameters), check `/sys/devices/system/cpu/cpu0/cpuidle/state*/usage`, measure the idle current and `cyclictest` latency (see "PREEMPT_RT in our kernel").
- Thermal: add the CPUs as a passive cooling device of the `main0` zone, so the frequency drops before the fan has to speed up.

**Done when:** the idle current above U-Boot is split by source (fan, Ethernet PHY, cores, power domains); `/sys/devices/system/cpu/cpufreq/policy0` exists on our image with OPPs that match the speed grade of the chip, and the governor changes the frequency (seen in `scaling_cur_freq` and `clk_summary`); cpuidle either works with a state deeper than `WFI`, or the lab documents why not (firmware support); a table of current, temperature and fan level for each OPP and idle state against the Lab 17 baseline; all changes are in our layer.

---

# Learning path

The plan goes from the foundation (what boots) to the build system on top of it (how Yocto builds it).

| Stage | Topic | Done | Planned |
|---|---|---|---|
| 1 | Boot chain without Yocto: ROM, U-Boot, kernel, rootfs | Lab 1, Lab 10, Lab 14 | Compressed kernel image |
| 2 | Device Tree and overlays | Lab 10, Lab 15 | The LCD1602 on standard bindings |
| 3 | Yocto core concepts: task pipeline, packages vs deploy, sstate | Labs 2–4, Lab 10 | Build analysis |
| 4 | Variables, overrides, layers | Labs 2, 4–6, 9 | Variables, overrides and layer priorities |
| 5 | Vendor BSP (meta-ti) | Lab 6 (`k3r5`) | Layer map: BSP, distro and the vendor images; Reading the vendor BSP |
| 6 | System updates | | System updates; then A/B updates |
| — | Developer tools | Lab 7 (devtool), Lab 8 (SDK) | Kernel bugs and how to find them |
| — | Kernel and security | Lab 5, Lab 11, Lab 12, Lab 16 | Updating the kernel version; TrustZone and OP-TEE; FIT images and verified boot; OpenSSH; Kernel audit |
| — | Image content and hardware enablement | Lab 17 | TI firmware and accelerators; CPU frequency scaling and idle states |
| — | Real time: Linux and the R5F cores | | PREEMPT_RT in our kernel; Zephyr on the R5F real-time core |
| — | Networking | Lab 13 | |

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
