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
* **A real bug to look at (found in Lab 18, 2026-12-09):** unbinding the USB1 controller crashes the kernel. Reproduce on the board (base DTB, label `safe`): `echo f920000.usb > /sys/bus/platform/drivers/cdns3-ti/unbind`. The xHCI child `xhci-hcd.5.auto` and the onboard hub (`onboard-usb-dev 1-1`, `2-1`) are removed, then a worker crashes:

```text
Unable to handle kernel paging request at virtual address 000000e664f74e88
Internal error: Oops: 0000000096000004 [#1] PREEMPT_RT SMP
CPU: 0 UID: 0 PID: 667 Comm: kworker/0:4 Not tainted 6.12.57-beagley-ti #1
Workqueue: device_link_wq device_link_release_fn
pc : kfree+0x60/0x3b0
lr : platform_device_release+0x2c/0x68
Call trace:
 kfree+0x60/0x3b0
 platform_device_release+0x2c/0x68
 device_release+0x3c/0xa0
 kobject_cleanup+0x4c/0x180
 kobject_put+0x80/0xc0
 device_link_release_fn+0x54/0xd8
```

  The deferred release of a device link drops the last reference to a platform device, and `kfree()` gets a pointer that is not a kernel address (`0x000000e6…`): the device memory was already freed or overwritten, so a use-after-free or a double free in the `cdns3-ti` remove path together with device links (probably those of `onboard-usb-dev`). Not a bug report: a real example for reading an oops (a crash in a worker thread, far from the code that caused it) and for KASAN, which should print the stacks of the allocation and of the first free.
* **Two real bugs already found and fixed (Lab 20, 2026-12-13):** both in TI's vendor tree, both fixed by patches in our layer; good material to replay with the tools of this lab.
  * **An oops from user space, `sa2ul`:** `iwd` binds an `AF_ALG` hash socket, the kernel frees the unused tfm, and `sa_free_ctx_info()` does `dma_unmap_single()` of a buffer that was never mapped (`sc_phys = 0`) → `Unable to handle kernel paging request at virtual address ffff0abac0000140`, `pc : dcache_inval_poc`, `Comm: iwd`, `Tainted: D` after the first one. Read from the stack and the registers (`x0` = the linear-map address of physical 0, size `0x160` = `SA_CTX_MAX_SZ`). Patch `0001-crypto-sa2ul-do-not-unmap-a-context-that-was-never-m.patch`. Replay: revert the patch in a `devtool` tree and catch the bad unmap earlier with `CONFIG_DMA_API_DEBUG`.
  * **A silent bug, `cc33xx`:** no message at all, only a Wi-Fi download at a fifth of the radio rate: an inverted condition refused RX aggregation (`ba_support`). Found by ruling things out (power save, chip sleep, CPU, SDIO bus, TCP) and reading the source; confirmed with a module built out of tree. Patch `0001-wifi-cc33xx-allow-RX-block-ack-sessions-in-STA-and-A.patch` (a backport from TI's CC33XX-LINUX-MPU 1.0.2.17). Replay: find it with ftrace on `cc33xx_op_ampdu_action` (the `-EOPNOTSUPP` for `IEEE80211_AMPDU_RX_START`) instead of reading the code.
  * Also seen in Lab 20: a `WARNING` in `rcu_note_context_switch` from `btti_uart` at every boot, probably a sleeping call under RCU on `PREEMPT_RT`; it belongs to "Bluetooth LE of the CC33xx module", but `DEBUG_ATOMIC_SLEEP` and lockdep of this lab are the tools for it.

**Plan:**
- Yocto side first: a debug kernel without changing the normal one. A `debug.cfg` fragment (`DEBUG_INFO_DWARF5`, `GDB_SCRIPTS`, `KASAN` generic, `UBSAN`, `DEBUG_KMEMLEAK`, `PROVE_LOCKING`, `DEBUG_ATOMIC_SLEEP`, `LKDTM=m`, `KGDB`, `KGDB_SERIAL_CONSOLE`, `KGDB_KDB`) enabled only from a kas overlay file (`kas-project.yml:kas-debug.yml`), with its own `CONFIG_LOCALVERSION` (`-beagley-dbg`): KASAN changes the module ABI without changing `vermagic` otherwise, so modules of the normal kernel must refuse to load. Check every option in `build/.config` (Lab 11). Compare `Image` size, boot time and free memory with the normal kernel; boot it over TFTP + NFS with its own rootfs (Lab 14).
- Read an oops: inject a NULL dereference in `lcd1602_probe()`. Parts of the message (`Unable to handle kernel NULL pointer dereference at virtual address ...`, `pc : lcd1602_probe+0x.../0x... [lcd1602_marquee]`, `lr`, registers, `Call trace:`, `Tainted: ... O` for an out-of-tree module); what happens to the udev worker and to `modprobe`; `scripts/faddr2line` and `scripts/decode_stacktrace.sh` with the `.ko` / `vmlinux` from the build tree, before and after `DEBUG_INFO`.
- Debug by printing, the obvious way first: `pr_info` / `dev_info` around the bug, log levels and `dmesg -n`, then `pr_debug` / `dev_dbg` switched on at run time with dynamic debug (`/sys/kernel/debug/dynamic_debug/control`, `dyndbg=` for a module), `trace_printk` and the ftrace `function_graph` tracer on our driver's functions, a kprobe event on `lcd1602_write` without changing the code. When printing changes the timing and hides the bug.
- The real bug: reproduce the `cdns3-ti` unbind oops (Background) on the normal kernel, then on the debug kernel with KASAN; compare the two reports and find which code frees the device first.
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

## Package management: package formats and a package feed

**Goal:** install and update packages built by our Yocto on the running board, without writing a new SD card or replacing the NFS rootfs, and understand how Yocto turns recipes into packages and packages into an image.

**Background** (from Lab 20, checked 2026-12-13):

* A recipe produces several **packages**: `do_install` fills `${D}` (`image/`), `do_package` splits it into `packages-split/<pkg>` by `PACKAGES` (default in `poky/meta/conf/bitbake.conf:327`) and `FILES:<pkg>`, `do_package_write_rpm` writes `tmp/deploy/rpm/<arch>/*.rpm`, and the image's `do_rootfs` installs `IMAGE_INSTALL` and its `RDEPENDS` / `RRECOMMENDS` with `dnf`. `IMAGE_INSTALL` lists packages, not recipes.
* poky has three package formats: `package_rpm`, `package_deb`, `package_ipk` (`classes-global/package_*.bbclass`, backends in `lib/oe/package_manager/{rpm,deb,ipk}/`, `classes-recipe/rootfs_*.bbclass`). We use `PACKAGE_CLASSES ?= "package_rpm"` from `poky.conf:33`. Several classes can be listed; the first one sets `IMAGE_PKGTYPE` and builds the image.
* The board has no package manager today: our image has only `debug-tweaks` in `IMAGE_FEATURES`, so `rootfs.py:310–314` removes the package database from the rootfs (`remove_packaging_data()`). The ways to change the board now are `make sd`, `make deploy` (NFS), `devtool deploy-target` (Lab 7) and `scp`.
* The format is chosen for the whole image, not per package: a package manager resolves dependencies against its database of installed packages. Packages of another format next to an rpm image (for example pacman, with `/var/lib/pacman/local`) would see an empty database. A new format would need all the parts rpm has: a package class (`package_rpm.bbclass` is 793 lines), a `lib/oe/package_manager/` backend for rootfs, SDK and manifest, a `rootfs_*.bbclass` and the package manager recipes for target and native; there is no pacman support in our layers.
* With `package-management` in `IMAGE_FEATURES` the image gets `ROOTFS_PKGMANAGE` (`rpm dnf` for rpm, `opkg` for ipk, `dpkg apt` for deb) and keeps its database, and `PACKAGE_FEED_URIS` / `PACKAGE_FEED_BASE_PATHS` / `PACKAGE_FEED_ARCHS` are written into the package manager configuration (`rootfs.py:92–97`).

**Plan:**
- Trace one recipe from `do_install` to the image: `packages-split/`, `tmp/pkgdata/beagley-custom/runtime/<pkg>` (`FILES_INFO`, `RDEPENDS`), the `.rpm` in `tmp/deploy/rpm/`, the rootfs manifest. Why `-dev` / `-dbg` exist empty (`ALLOW_EMPTY`) and the other empty packages are skipped.
- Add `package-management` to `IMAGE_FEATURES` and `PACKAGE_FEED_URIS = "http://10.42.0.1:8000"` (the host on the Ethernet link), rebuild, measure the rootfs size against before. On the board: `rpm -qa | wc -l`, the repository files in `/etc/yum.repos.d/`.
- On the host: `bitbake package-index`, serve `build/tmp/deploy/rpm` with `python3 -m http.server 8000`.
- On the board: `dnf install` a package that is not in the image (for example `iperf3` from `meta-oe`, or `htop`), with its dependencies.
- Change a recipe of our layer (for example `power-watcher`), rebuild it, `bitbake package-index`, `dnf upgrade` on the board. See why a rebuild with the same `PV-PR` is not offered as an update, and how the PR service (`PRSERV_HOST`) raises the revision automatically.
- Compare with `package_ipk` + `opkg`: put `package_ipk` first in `PACKAGE_CLASSES`, compare the size of the package manager on the board (`dnf` needs Python), the speed and the commands; decide which format to keep.
- Optional: sign the feed (`PACKAGE_FEED_GPG_NAME`, `PACKAGE_FEED_GPG_PASSPHRASE_FILE`).

**Done when:** a package that is not in the image is installed on the running board from the host feed with its dependencies, a changed recipe reaches the board with `dnf upgrade` (or `opkg upgrade`) without a new image, the cost of `package-management` in rootfs size is measured, and the choice of package format is written down. This lab is the base of "System updates and the duplicated kernel / DTBs".

---

## Reading the vendor BSP (meta-ti)

**Goal:** understand what meta-ti sets up for the BeagleY-AI, instead of treating it as magic.

**Background:** the `k3r5` multiconfig (Lab 6), `TI_COMMON_DEPLOY` / `deploy-ti` (Lab 1), the `efi` machine feature and the WKS selection (Lab 10) all come from meta-ti include files. Lab 19 showed why the BSP profile matters: the TI Edge AI image runs TI's kernel (it is a `j722s-evm` build), and its GPU driver package is tied to one kernel version; meta-ti `wrynose` / `master` splits the board into `beagley-ai-ti` (TI BSP) and `beagley-ai` (`beagley-ai-ti` + `beagle-bsp.inc`, see "Updating the kernel version").

**Plan:**
- Read the chain `beagley-ai.conf` → `j722s.inc` → `k3.inc` → `ti-soc.inc` → `ti-bsp.inc` → `beagle-bsp.inc` and write down every variable that affects boot, kernel and deploy.
- `TI_PREFERRED_BSP` and the multi-BSP mechanism (`bsp-bb_org-6_12` overrides): what changes if you switch to the TI kernel. Write down the providers and versions for `bb_org-6_12` and `ti-6_12` side by side (kernel, U-Boot, `virtual/gpudriver`, Mesa), and read the `wrynose` pair `beagley-ai-ti.conf` / `beagley-ai.conf` (`git -C meta-ti show origin/master:meta-beagle/conf/machine/beagley-ai-ti.conf`, commit `cb50cbab`). This table is the input of two later choices: the kernel path of "Updating the kernel version" (paths A and C) and the kernel the NPU stack needs ("NPU", the TI Edge AI SDK is built against TI's kernel).
- `conf/multiconfig/k3r5.conf` and how `tiboot3.bin` is built in `tmp-k3r5`.
- Compare with the TI Processor SDK documentation for AM67 and the boot ROM chapter of the J722S TRM.

**Done when:** you can draw which meta-ti file sets `PREFERRED_PROVIDER_virtual/kernel`, `UBOOT_MACHINE`, `WKS_FILE` and `DEPLOY_DIR_IMAGE` for `beagley-custom`.

---

# Features and fixes

## System updates and the duplicated kernel / DTBs

**Goal:** update the system on the board with a package manager, so that the updated kernel and DTBs are the ones that boot.

**Background (known issue):** the kernel and DTBs exist in two copies. U-Boot boots `Image` and `dtb/ti/*.dtb` from the FAT partition, which wic fills from `DEPLOY_DIR_IMAGE` (`IMAGE_BOOT_FILES`) at image build time. The packages `kernel-image-image` (`MACHINE_ESSENTIAL_EXTRA_RDEPENDS` in meta-ti `k3.inc`) and `kernel-devicetree` (`ti-soc.inc`) also install them into the rootfs `/boot`, which nothing reads at boot. Updating the kernel package on the target would change only `/boot`, and the old kernel would still boot. Since Lab 11 trimmed the modules, this `/boot` copy (47 MiB) is the largest part of the rootfs (139 MiB). Since Lab 15 the 40 kernel overlays are in two copies as well: `dtb/overlays/` on the FAT partition (`BEAGLEY_KERNEL_OVERLAYS`) and `/boot/dtb/ti/` in the rootfs.

**Plan:**
- Use the package feed from "Package management: package formats and a package feed" (done first): `package-management`, the chosen `PACKAGE_CLASSES`, the host feed.
- Make the kernel and DTB packages land where U-Boot reads them: for example install them into `/boot/firmware`, or post-install them onto the FAT partition. Remove the duplicate copy.
- Compare with the TI Edge AI image (Lab 19, Step 5): its FAT has only the bootloaders and `uEnv.txt`; U-Boot loads `Image` and the DTB straight from the ext4 partition (`bootpart=1:2`, `bootdir=/boot`, `get_kern_mmc=load mmc ${bootpart} ${loadaddr} ${bootdir}/${name_kern}`), without bootstd, so the kernel package in `/boot` is the one that boots and there is no copy. Decide whether a `uEnv.txt` / boot script that does the same (keeping extlinux and the `safe` label) is simpler than putting the packages on FAT.
- Optional follow-up: look at full-image A/B updates (SWUpdate, RAUC, Mender).

**Done when:** after a kernel package update on the board, `uname -a` shows the new kernel after a reboot, and there is only one copy of the kernel and DTBs.

---

## Updating the kernel version

**Goal:** move from the 6.12 kernel to a newer one, and learn how Yocto selects the kernel version and what a kernel update can break, the Device Tree first of all.

**Background:** the kernel is chosen in steps: `TI_PREFERRED_BSP` (`bb_org-6_12` in meta-beagle `beagle-bsp.inc`) sets `BSP_KERNEL_PROVIDER` / `BSP_KERNEL_VERSION` (and the U-Boot and GPU driver versions), which become `PREFERRED_PROVIDER_virtual/kernel` and `PREFERRED_VERSION`; our machine sets `PREFERRED_PROVIDER_virtual/kernel ?= "linux-bb.org"`. What we found (checked 2026-11-28):

* **Our kernel is TI's kernel plus BeagleBoard.org patches.** `linux-bb.org` 6.12.57, branch `v6.12.57-ti-arm64-r64` of `github.com/beagleboard/linux`, is TI's `ti-linux-6.12.y` (TI SDK 11.02.13, with the stable `v6.12.57` merged) plus about 30 BeagleBoard.org commits: the board DTS and 32 BeagleY-AI overlays (BeagleBoard-DeviceTrees), `bb.org_defconfig`, wireless-regdb, `tps65219` (PMIC) backports, crypto fixes from 6.12.84, and drivers we do not use (Coral `gasket`, imx708 camera, `mspm0`, overlay configfs, binder/ashmem). The newest branch there is `r65`; there is no 6.18 branch.
* **meta-ti `scarthgap`** (our branch): only 6.6 and 6.12, for `linux-bb.org` and TI's `linux-ti-staging`.
* **BeagleBoard.org Debian already runs 7.1 on this board** (Lab 19): `bbb.io-kernel-7.1-k3`, `7.1.4-arm64-k3-r14`, with `ti/k3-am67a-beagley-ai.dtb` and the overlays on FAT, and an open GPU stack (`powervr-firmware`, Mesa 26). Its image (`beagley-ai-debian-13.6-iot-v7.1-k3-arm64-2026-07-24-8gb.img.xz`) is a reference for what a newer kernel enables on the BeagleY-AI: boot it and save the same reference as for 6.12.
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
- Our kernel patches (`recipes-kernel/linux/files/`, all in `SRC_URI` of `linux-bb.org_%.bbappend`) must be checked one by one against the new tree: `0001-mfd-tps65219-...` (Lab 12: does power-off still need it?); `0001-crypto-sa2ul-...` (Lab 20: on TI `ti-linux-6.18.y` and mainline `sa2ul` still uses `dma_pool`, so the bug and the patch may be gone; check the new `sa_free_ctx_info()`); `0001-wifi-cc33xx-...` (Lab 20: the same inverted `ba_support` is in TI `ti-linux-6.18.y`, mainline has no `cc33xx`). A patch that no longer applies fails `do_patch`; one that applies but is no longer needed must be removed by hand. Re-run the Lab 20 checks: no oops when `iwd` starts, `iperf3 -R` over Wi-Fi about 35 Mbit/s.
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

## Making our layer Yocto Project Compatible

**Goal:** restructure our layer so that it passes `yocto-check-layer`, and learn the rules behind the "Yocto Project Compatible" mark: why a BSP, a distro and software must live in separate layers.

**Background** (Lab 19, Step 3): `yocto-check-layer` refuses `meta-beagley-ai` before any test: `Can't be DISTRO and BSP type at the same time. Both conf/distro and conf/machine folders were found.` (`_detect_layer()`, `poky/scripts/lib/checklayer/__init__.py:94–122`). A compatible BSP layer must not change the build unless its machine is selected (`test_signatures`, `test_bsp_no_set_machine`), and a distro layer must not depend on one board. Two more checks would fail today: `test_patches_upstream_status`, because `recipes-kernel/linux/files/0001-mfd-tps65219-resume-the-I2C-controller-before-power-off.patch` has no `Upstream-Status` header (AGENTS.md asks for it), and `test_readme`, which wants the words "maintainer" and "patch" and an e-mail address in the README. The tool needs a clean build directory (Lab 19: `oe-init-build-env /work/build/check-layer`, `-n --no-auto-dependency`; in the kas build directory it adds layers twice and leaves `bblayers.conf` modified).

**Plan:**
- Sort what we have: machine (`beagley-custom`, `beagley-custom-k3r5`) and its bbappends (kernel, fragments, U-Boot, overlays, `extlinux-conf`) → BSP; `beagley-distro` and the `base-files` / `systemd-conf` bbappends → distro; the image and the applications (`ninvaders`, `lcd1602-marquee`, `power-watcher`, `usb-gadget-network`) → software. Decide where each recipe goes and why (for example, is `usb-gadget-network` board or distro policy?).
- Split into layers inside this repository (for example `meta-beagley-ai-bsp`, `meta-beagley-ai-distro`, and the image in one of them or a third), each with its own `conf/layer.conf`, collection, `LAYERDEPENDS`; update `kas-project.yml`, `README.md`, AGENTS.md.
- Add `Upstream-Status` to the kernel patch, a maintainer and "where to send patches" section to the README.
- Run `yocto-check-layer` on each new layer in a clean build directory, fix what fails, and check that the image did not change (manifest and the `Sstate summary`, as in Lab 19, Step 2).

**Done when:** every new layer passes `yocto-check-layer` (`PASS`), the image builds from the split layers with the same manifest, and the repository documents which layer holds what.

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

## Series: TI firmware and accelerators (overview, not a lab)

The hardware blocks that work in the TI Edge AI SDK image (C7x DSP / MMA "NPU", GPU, Wi-Fi) do not work in our image (Wi-Fi does since Lab 20). The kernel side mostly exists already: the image has `kernel-module-ti-k3-dsp-remoteproc`, `kernel-module-ti-k3-r5-remoteproc` and `kernel-module-cc33xx-sdio`. What is missing is the **firmware and the user-space parts**, which are partly proprietary (TI licenses). Each block is a separate lab, one at a time:

| Order | Lab | Where the recipes are | Depends on |
|---|---|---|---|
| 0 | Lab 19: Layer map: BSP, distro and the vendor images (done) | — | — |
| 1 | TI remote cores: C7x and R5F firmware through remoteproc | `meta-ti-bsp` | Lab 19 |
| 2 | GPU: the PowerVR Rogue driver from TI | `meta-ti-bsp` | Lab 19 |
| 3 | Lab 20: Wi-Fi: the CC33xx module through meta-ti-extras (done); next: Bluetooth LE of the CC33xx module | `meta-ti-extras` (same `meta-ti` repository) | Lab 19 |
| 4 | NPU: inference on the C7x + MMA (TIDL) | TI Edge AI SDK layers, not in `meta-ti` | Lab 19, remote cores, "Reading the vendor BSP" |

Labs 1–3 do not depend on each other. Common to all of them:

* **Reference:** Lab 19 (Step 6) booted the official image `beagley-ai-edge-ai-11.00.00.08` and recorded `lsmod`, `/lib/firmware`, `/sys/class/remoteproc/*/state`, RPMsg devices and `dmesg` for remoteproc, GPU and Wi-Fi next to the same snapshot of our image; the findings are in the Background of each lab below. Each lab starts by repeating its part of the snapshot (`snap.sh` in Lab 19).
* **Licenses:** for each new recipe check `LICENSE` and `LICENSE_FLAGS` and what our distro has to accept to build and ship it (`TI-TFL`, `TI-TSPA`).
* **Optional: build the TI image ourselves.** Build the Edge AI image with TI's `oe-layersetup` (config of Lab 19, Step 6; clone in `/data/Beagley_ai/ti-oe-layersetup`) in a separate directory and compare it with the official one. Hours of build and tens of GB; worth it only if a lab of the series gets stuck on "how exactly does TI build recipe X", most likely the NPU lab.
* **Heat and power** (from Lab 18): the A53 cores add at most ~0.5 W, but the DSP / NPU and the GPU may heat the SoC much more. Watch `/root/scripts/power-watcher 2` (frequency cap, temperatures, fan level) and the current during the tests; with the fan the 95 °C passive trip of `main0` (CPU throttling) will most likely not be reached, without the fan it may.

---

## TI remote cores: C7x and R5F firmware through remoteproc

**Goal:** install TI's ready-made firmware for the remote cores (the two C7x DSPs, the MCU and MAIN R5F) from `meta-ti-bsp`, start the cores from Linux through remoteproc and exchange messages with them over RPMsg. These are the first proprietary binaries in our image, so the lab also covers how Yocto handles their license.

**Background:** the J722S has, next to the four A53 cores, two C7x DSPs (each with an MMA) and three R5F cores. The WKUP R5F runs the Device Manager firmware and is not free (Lab 6, see "Zephyr on the R5F real-time core"). What is known (checked 2026-12-10):

* The kernel side is there: `ti_k3_dsp_remoteproc`, `ti_k3_r5_remoteproc` and the RPMsg modules (details in the Zephyr entry). `k3-j722s-ti-ipc-firmware.dtsi` reserves memory for the cores (`c7x_0_dma_memory_region` at `0xa3000000`, `c7x_0_memory_region` at `0xa3100000`, `c7x_1_*` at `0xa4000000` / `0xa4100000`) and their mailboxes (`mbox_c7x_0`, ...).
* U-Boot's `rproc_fw_binaries` variable already names `/lib/firmware/j722s-c71_0-fw`, but the file is not in our rootfs.
* `meta-ti-bsp/recipes-bsp/ti-rtos-fw/ti-rtos-echo-test-fw.bb` (`LICENSE = "TI-TFL"`, `COMPATIBLE_MACHINE = "k3"`): for `j722s`, `IPC_FW_LIST:j722s` installs the echo test firmware for `MCU_2_0`, `MCU_3_0`, `C7X_1`, `C7X_2` into `/lib/firmware/ti-ipc/j722s/` and gives them the names the kernel loads through `update-alternatives` (`ALTERNATIVE:${PN}:<soc>`). It also has a signing step (`secure-binary-image.sh`, `TI_SECURE_DEV_PKG`) for HS devices.
* User space: `meta-ti-bsp/recipes-ti/ipc/` has `ti-rpmsg-char` (a library over `/dev/rpmsg*`) and `ti-rpmsg-char-examples` (`rpmsg_char_simple`).
* **Seen on the board in Lab 19 (Step 6):** on our image the four free cores are `offline` (`configured ... for remoteproc mode`, `request_firmware failed: -2`), but the WKUP R5F (`78000000.r5f`, TI's Device Manager firmware) is `attached` and already offers an RPMsg channel, `rpmsg-client-sample` on `virtio0`: a first channel to a remote core without any firmware of ours. On the TI Edge AI image U-Boot starts C7x 0/1 and the MAIN R5F before Linux (`dorprocboot=1` in `uEnv.txt`, `boot_rprocs`, `rproc_fw_binaries`), and Linux attaches to them (`configured DSP for IPC-only mode`, state `attached`); each offers `ti.ipc4.ping-pong` and `rpmsg_chrdev`. The MCU R5F stays `offline` there: `j722s-mcu-r5f0_0-fw` is not in the image.

**Plan:**
- Before any change, on our image: `ls /sys/class/remoteproc/`, `cat /sys/class/remoteproc/remoteproc*/{name,state,firmware}`, `dmesg | grep -i -E 'remoteproc|rproc|c7x|r5f'`. Map each `remoteprocN` to a core and the firmware name it waits for.
- Read `ti-rtos-echo-test-fw.bb`: `PLAT_SFX`, `IPC_FW_LIST:j722s`, `do_install`, the `ALTERNATIVE` names for `j722s`, the signing step and whether it applies to our `HS-FS` SoC. `bitbake -e ti-rtos-echo-test-fw` for the final values.
- License: what `TI-TFL` means for building and shipping, whether `LICENSE_FLAGS` or `LICENSE_FLAGS_ACCEPTED` is involved; check `build/tmp/deploy/licenses/` after the build.
- Add `ti-rtos-echo-test-fw` and `ti-rpmsg-char-examples` to the image recipe, build the image, check the manifest and `/lib/firmware` in the rootfs.
- First talk to the channel that already exists: what the Device Manager's `rpmsg-client-sample` endpoint answers (the kernel sample client `CONFIG_SAMPLE_RPMSG_CLIENT`, or `rpmsg_char` + `/dev/rpmsg*`).
- On the board: who starts which core at boot (the kernel at probe, or U-Boot through `rproc_fw_binaries` with Linux attaching in IPC-only mode, as the TI image does); `echo stop` / `echo start`, the trace buffer in `/sys/kernel/debug/remoteproc/remoteprocN/trace0`.
- RPMsg: the channels the firmware announces (`dmesg`, `/sys/bus/rpmsg/devices/`), run `rpmsg_char_simple` against each core and read the round-trip time.
- Swap a firmware by hand (`echo <name> > .../firmware`) to see how the AI firmware of the NPU lab will be loaded.

**Done when:** the echo test firmware runs on both C7x and on the MCU and MAIN R5F cores from our image, started at boot; a Linux program exchanges messages with each core over RPMsg; for each file in `/lib/firmware` it is known which recipe installs it and under which license.

---

## GPU: the PowerVR Rogue driver from TI

**Goal:** enable the IMG BXS-4-64 GPU of the AM67A with TI's out-of-tree kernel driver and the proprietary user-space libraries, and prove with an OpenGL ES test that rendering runs on the GPU and not on the CPU.

**Background** (checked 2026-12-10):

* The DT node is `gpu: gpu@fd80000` in `k3-am62p-j722s-common-main.dtsi`, `compatible = "ti,am62p-pvr", "img,pvr-bxs64"`.
* Our kernel has `CONFIG_DRM_POWERVR=m`, the upstream driver (`drivers/gpu/drm/imagination`), but in our 6.12 tree its match table has only `img,img-axe` (`pvr_drv.c:1477`), so it does not bind to this GPU. The driver comes from TI as an out-of-tree module: `meta-ti-bsp/recipes-bsp/powervr-drivers/ti-img-rogue-driver_25.2.6850647.bb` (`inherit module`, `DEPENDS = "virtual/kernel"`, `PROVIDES = "virtual/gpudriver"`, branch `linuxws/scarthgap/k6.12/${PV}`, `LICENSE = "MIT | GPL-2.0-only"`).
* Our BSP is supported: `j722s.inc` sets `PREFERRED_PROVIDER_virtual/gpudriver ?= "${BSP_ROGUE_DRIVER_PROVIDER}"`, and `meta-beagle/conf/machine/include/beagle-bsp.inc` sets for `bsp-bb_org-6_12` the provider `ti-img-rogue-driver`, version `25%`, and `BSP_MESA_PVR_VERSION = "24%"`.
* User space: `ti-img-rogue-umlibs` (binaries, `LICENSE = "TI-TFL"`, packages `libgles*-rogue`, `libvk-rogue`, `libopencl-rogue`, `${PN}-tools`) and `mesa-pvr` (`mesa-pvr.inc` sets `PREFERRED_PROVIDER_virtual/{mesa,egl,libgles1,libgles2,libgles3,libgbm,libgl,libglx} ?= "mesa-pvr"`).
* Our image has no display stack; the test has to work headless (render to an offscreen buffer) unless a display is connected.
* **The official images are no reference here** (Lab 19, Step 6): on the TI Edge AI image the GPU does not work either. `ti-img-rogue-driver` 24.2 and `ti-img-rogue-umlibs` are installed, but no driver is bound to `fd80000.gpu` and `pvrsrvkm` is not loaded: the package depends on `kernel-module-pvrsrvkm-6.12.17-ti-...`, while the image boots a `6.12.33` kernel put in after the build. `/dev/dri/card0` on both images is the display controller `tidss`, not the GPU; there is no `renderD*`.
* **A second path, the open driver:** the BeagleBoard.org Debian image has no `ti-img-rogue-*`, but `powervr-firmware`, Mesa 26 (`mesa-libgallium`, `libegl-mesa0`) and a 7.1 kernel, so it probably uses the upstream `powervr` driver, which in 7.1 may know `img,pvr-bxs64` (not checked on the board).

**Plan:**
- Before: on the board `ls -l /sys/bus/platform/devices/fd80000.gpu/` (no `driver` link), `modinfo powervr | grep alias`, `ls /dev/dri`. Explain why `powervr` stays unbound.
- Compare the two paths before building: boot the Debian image and record `lsmod | grep -i pvr`, the `driver` link of `fd80000.gpu`, `ls /dev/dri`, `dmesg | grep -i pvr`, `eglinfo` (which renderer); check in the kernel source when `img,pvr-bxs64` entered `drivers/gpu/drm/imagination/pvr_drv.c`. If the open driver works on 7.1, choose between TI's driver on our 6.12 kernel now and the open driver after "Updating the kernel version", and write down why.
- The provider chain with `bitbake -e`: `TI_PREFERRED_BSP`, `MACHINEOVERRIDES` (contains `bsp-bb_org-6_12`), `PREFERRED_PROVIDER_virtual/gpudriver`, `PREFERRED_PROVIDER_virtual/egl`, and which file set each.
- Build `ti-img-rogue-driver` alone and compare how a vendor out-of-tree module is built against our kernel with our own module (Lab 16). Decide about `CONFIG_DRM_POWERVR`: keep it (it does not bind) or disable it in a fragment, and write down why.
- Distro side: check `DISTRO_FEATURES` for `opengl` (needed by Mesa), the license of the user-space libraries, which package installs the GPU firmware (`oe-pkgdata-util find-path '/lib/firmware/rgx*'`).
- Add the driver, `ti-img-rogue-umlibs` and a GLES test program (for example `glmark2` from `meta-oe`, or the tools in `ti-img-rogue-umlibs-tools`) to the image.
- On the board: `lsmod`, the `driver` link of `fd80000.gpu`, `dmesg` (firmware load, GPU version), `/dev/dri/card*` and `renderD*`; `eglinfo` or the test output shows the PowerVR renderer, not `llvmpipe`; run the test with and without the GPU and compare FPS and CPU load; power and temperature under GPU load.

**Done when:** TI's driver is bound to `fd80000.gpu`, `/dev/dri/renderD*` exists, an OpenGL ES test reports the PowerVR renderer with a measured difference against software rendering, and power and temperature under GPU load are recorded.

---

## Bluetooth LE of the CC33xx module

**Goal:** use the Bluetooth Low Energy part of the same CC3301 chip that gives us Wi-Fi (Lab 20): find which transport the chip uses for BLE on the BeagleY-AI, bring up `hci0` with the right driver, scan for and talk to a BLE device from our image, and look at the kernel warning that the TI Bluetooth driver prints at boot.

**Background** (checked 2026-12-14):

* The chip offers BLE over two transports, and our kernel has a driver for each:
  * **SDIO:** the CC33xx exposes a second SDIO function of Bluetooth class (`SDIO_CLASS=02`, `SDIO_ID=0097:4077`). Today the generic `btsdio` (`CONFIG_BT_HCIBTSDIO=m`) binds to it and creates `hci0`. TI's own driver for this path is `btti_sdio` ("TI cc33xx BLE-over-SDIO driver", `drivers/bluetooth/btti_sdio.c`), but `CONFIG_BT_TI` is not set. The TI Edge AI image uses `btti_sdio` and a `bt-enable.service` (Lab 19, Step 6).
  * **UART:** the BeagleY-AI DTS has `&main_uart6 { bluetooth { compatible = "ti,cc33xx-bt"; cc33xx-supply = <&wlan_en>; max-speed = <115200>; } }` (`k3-am67a-beagley-ai.dts:481–493`), served by `btti_uart` (`CONFIG_BT_TI_UART=m`, loaded at boot).
* `cc33xx-conf.bin` (from `cc33xx-fw`) has `EnableBle = 01`, `BleUartBaudrate = 115200`, `EnableUartFlowCtrl = 01`, and the Wi-Fi driver has a `ble_enable` file in its debugfs (`/sys/kernel/debug/ieee80211/phy0/cc33xx/`). The Bluetooth address is the Wi-Fi base address + 1 (`cmd_set_bd_addr()`, Lab 20 Step 5), so `wlan-mac` changes it too.
* The kernel has `CONFIG_BT_LE=y`, `CONFIG_BT_DEBUGFS=y`; user space has nothing: no BlueZ in the image (poky `bluez5_5.72.bb`: `bluetoothd`, `bluetoothctl`, `btmgmt`).
* **A kernel warning at every boot** (Lab 20, 2026-12-14), from the state machine of `btti_uart` that switches the chip supply (`btti serial0-0: SM: Got EVENT_REGULATOR_ENABLE ... STATE_HW_ON`, several times around 14.7 s):

```text
WARNING: CPU: 1 PID: 77 at /kernel/rcu/tree_plugin.h:331 rcu_note_context_switch+0x2a4/0x2c8
CPU: 1 UID: 0 PID: 77 Comm: kworker/1:1 Tainted: G           O       6.12.57-beagley-ti #1
Workqueue: events btti_uart_sm_work [btti_uart]
```

  `rcu_note_context_switch()` warns when a task schedules away inside an RCU read-side critical section. On `PREEMPT_RT` spinlocks become sleeping locks, so code that is fine on a normal kernel can block inside `rcu_read_lock()` there: likely a TI driver bug on RT, like the two TI bugs of Lab 20 (`sa2ul`, `cc33xx`).

**Plan:**
- Before: `dmesg | grep -i -E 'btti|bluetooth|hci'`, `cat /sys/class/bluetooth/hci0/device/uevent` (which driver owns `hci0`), `ls /sys/bus/sdio/devices/`, `ls /sys/bus/serial/devices/`; read the full warning with its call trace.
- Decide the transport: SDIO (`btsdio` or `btti_sdio`) or UART (`btti_uart`), and why the BeagleY-AI DTS describes the UART. Compare with the TI image and with BeagleBoard.org Debian (which driver binds there).
- Add BlueZ (`bluez5`) to the image; `bluetoothctl show`, `power on`, `scan le`; read a BLE sensor or a phone (`gatt` menu), or advertise from the board.
- If `btti_sdio` is the right driver: enable `CONFIG_BT_TI` in a fragment, check `build/.config` (Lab 11), and prevent `btsdio` from taking the function first.
- The warning: find the `rcu_read_lock()` / spinlock around the sleeping call in `btti_uart.c` (`btti_uart_sm_work`), confirm with `CONFIG_DEBUG_ATOMIC_SLEEP` or lockdep (see "Kernel bugs and how to find them"), fix with a patch in our layer if it is ours to fix, or disable the unused transport.
- Coexistence: BLE and Wi-Fi share the 2.4 GHz radio; measure `iperf3` over `wlan0` with and without a BLE scan running.

**Done when:** `hci0` is served by the driver chosen for a stated reason, `bluetoothctl` finds and talks to a BLE device from our image, the boot warning is explained (and fixed or avoided), and the effect of BLE on the Wi-Fi throughput is measured.

---

## NPU: deep learning inference on the C7x + MMA (TIDL)

**Goal:** run a neural network inference on the C7x DSP with the MMA accelerator from our image and compare it with the same model on the A53 cores, or document precisely why our image cannot do it.

**Background:** unlike the other three blocks, the NPU stack is not in `meta-ti`. It is the C7x firmware of the vision apps / TIDL (not the echo test), TIOVX, the TIDL runtime with ONNX Runtime / TFLite delegates and the Edge AI demos, all from the TI Edge AI SDK layers. TI builds that SDK with the Arago distro for `MACHINE = j722s-evm` and the TI kernel 6.12 (Lab 19), and the official image adds memory carveouts for the vision apps with the `k3-am67a-beagley-ai-edgeai-apps.dtbo` overlay. The firmware, the runtime libraries and the models (compiled with the TIDL tools for one SDK version) must all be of the same SDK version.

What the official image `beagley-ai-edge-ai-11.00.00.08-2025-09-06.img.xz` contains (found in Lab 19, Step 7, 2026-12-12; loop-mount the image read-only as in Lab 19 to look again):

* **It is a `j722s-evm` build adapted to the BeagleY-AI after the Yocto build.** Files from Yocto carry `REPRODUCIBLE_TIMESTAMP_ROOTFS` (2018-03-09); 1288 files dated 2025-09-06 were changed later (`/boot` and the FAT partition, `version` = `20250520_edgeai`): `boot/Image` is a `6.12.33-g336b1a0a004d` kernel (file name and opkg package still say `6.12.17-ti`), `lib/modules/6.12.33-g336b1a0a004d`, `boot/dtb/k3-am67a-beagleyai.dtb` (`model = "BeagleBoard.org BeagleY-AI"`) and `boot/dtb/ti/k3-am67a-beagley-ai-{edgeai-apps,csi0-imx219}.dtbo` (owned by no package), BeagleY-AI bootloaders on FAT (`board_name=beagleyai`). U-Boot loads `Image` and the DTB from `/boot` of the ext4 partition (`load mmc 1:2`), `boot_fit=0`; `fitImage` holds only the EVM DTB and overlays. So the opkg database of this image does not describe its kernel.
* **Firmware:** `/lib/firmware/j722s-c71_0-fw`, `j722s-c71_1-fw`, `j722s-main-r5f0_0-fw` (and `-sec`) are symlinks to `vision_apps_eaik/vx_app_rtos_linux_{c7x_1,c7x_2,mcu2_0}.out` (the vision apps / TIDL firmware), not to the echo test in `ti-ipc/j722s/`. U-Boot starts the cores before Linux (`dorprocboot=1` in `uEnv.txt`, `boot_rprocs`, `rproc_fw_binaries= 0 .../j722s-mcu-r5f0_0-fw 2 .../j722s-main-r5f0_0-fw 3 .../j722s-c71_0-fw 4 .../j722s-c71_1-fw`; there is no `j722s-mcu-r5f0_0-fw` file in the image).
* **The overlay `k3-am67a-beagley-ai-edgeai-apps.dtbo`** (`name_overlays` in `uEnv.txt`) adds no devices; it re-partitions memory for the firmware above. It was compiled with symbols, so `dtc -I dtb -O dts` gives a readable source (labels in `__fixups__`; `dtc` from `build/tmp/sysroots-components/x86_64/dtc-native`, run on the host through the uninative loader `build/tmp/sysroots-uninative/x86_64-linux/lib/ld-linux-x86-64.so.2 --library-path ...`):
  * `fragment@0`–`@8`: `status = "disabled"` on the 9 standard regions of `k3-j722s-ti-ipc-firmware.dtsi` (16 MiB per core, 28 MiB IPC, 92 MiB in all);
  * `fragment@9`: 13 new `no-map` regions under `reserved_memory`: 64 MiB per C7x (moved from `0xa3000000` / `0xa4000000` to `0xad000000` / `0xb1000000`), 32 MiB MAIN R5F, 16 MiB MCU R5F, 32 MiB IPC at `0xa5000000`, 96 MiB `vision-apps-dma-memory` at `0xa7000000`, 40 MiB `vision-apps-core-heap-memory-lo` at `0xb5000000`; in the upper bank 512 MiB `c7x-ddr-heaps-hi` at `0x8_80000000` and 512 MiB `vision_apps_shared-memories` at `0x8_a0000000` with `compatible = "dma-heap-carveout"` (`/dev/dma_heap/...`, buffers shared by A53, C7x and R5F). 1368 MiB of 4 GiB in all;
  * `fragment@10`–`@13`: `memory-region` of `mcu_r5fss0_core0`, `main_r5fss0_core0`, `c7x_0`, `c7x_1` points to the new regions.
* **Our kernel:** `linux-bb.org` has the TI carveout heap driver (`drivers/dma-buf/heaps/carveout-heap.c`, `CONFIG_DMABUF_HEAPS_CARVEOUT=y`), but no Edge AI overlay for the BeagleY-AI (only `k3-am62a7-sk-edgeai.dtso`).
* **Where an official BeagleY-AI configuration may come from** (check before reverse-engineering the image): the TI Analytics (Edge AI) SDK configs in `oe-layersetup` include `meta-beagle` from `11.01.07.05` on (`11.00.00` and `11.01.00` do not), so `meta-edgeai` of these SDKs probably builds for the BeagleY-AI directly; `meta-ti` `master` / `wrynose` added a `beagley-ai-ti` machine (BeagleY-AI with the TI kernel, commit `cb50cbab`, 2026-02-23), which is not in `scarthgap`. BeagleBoard.org documents the image and its overlays in "Using Edge AI" (docs.beagleboard.org). The decompiled overlay of the old image is the fallback.

**Plan:**
- From Lab 19 (Step 4): the Edge AI SDK layers and commits, the recipes of the NPU stack, their `LICENSE` / `LICENSE_FLAGS`, and how they depend on Arago, on `j722s-evm` overrides and on the TI kernel.
- Find the BeagleY-AI support in a newer Analytics SDK (`processor-sdk-analytics-11.02.02-config.txt`, which has `meta-beagle`): clone its `meta-edgeai` (`git.ti.com` refused downloads with HTTP 501 in Lab 19; retry with `git -c protocol.version=1 clone`) and look for the BeagleY-AI machine, the source of the `edgeai-apps` overlay and the firmware recipes. Compare that overlay with the decompiled one from the 11.00.00.08 image.
- On the official image: run a TI example model, record which firmware runs on which C7x (`/sys/class/remoteproc`), which overlay and memory carveouts are used, which libraries the example loads.
- The kernel: the Edge AI stack (firmware, `vision_apps`, the TI carveout heap) is built and tested against TI's kernel, and the 11.00.00.08 image boots TI's `6.12.33`; we run `linux-bb.org` 6.12. Use the BSP table of "Reading the vendor BSP" (`bb_org-6_12` vs `ti-6_12`, the `beagley-ai-ti` machine of meta-ti `wrynose`) to decide whether our kernel is enough or the NPU lab has to wait for the TI kernel path of "Updating the kernel version".
- Choose the approach and write down why: add the Edge AI layers to our kas project and take only the NPU recipes into our image; or install the prebuilt SDK binaries from a recipe of ours (fast, not reproducible, check the license); or stop and document the blocker (SDK version against `linux-bb.org`, Arago dependency).
- If it goes on: the edgeai overlay in our image (Lab 15), the AI firmware on the C7x (loaded as in the remote cores lab), a TIDL classification example, latency against the same model on the A53 (ONNX Runtime CPU), power and temperature.

**Done when:** an inference runs on the C7x / MMA from our image with a measured speed-up over the CPU, or the write-up shows which layer, version or license blocks it and what it would take to remove the blocker.

---

## Zephyr on the R5F real-time core: own firmware, pins and RPMsg

**Goal:** write our own firmware for an R5F core of the AM67A with Zephyr RTOS, build and package it with our layer, start it from Linux, let it drive pins of the 40-pin header with its own logic, and talk to it from Linux.

**Background:** the J722S has, next to the four A53 cores, three Cortex-R5F cores and two C7x DSPs. What we found in our kernel tree (checked 2026-11-29):

* **WKUP R5F** (`wkup_r5fss0_core0`, memory at `0xa0000000`): runs TI's Device Manager firmware (built in the `k3r5` multiconfig, Lab 6). It is part of the boot chain and is not free for us.
* **MCU R5F** (`mcu_r5fss0_core0`, memory at `0xa1000000`) and **MAIN R5F** (`main_r5fss0_core0`, memory at `0xa2000000`): enabled with `status = "okay"` in `k3-j722s-ti-ipc-firmware.dtsi`, which the BeagleY-AI DTS includes at the end. Each has a DMA region (vrings, RPMsg buffers), a code/data region and a mailbox.
* The kernel side is there: `CONFIG_REMOTEPROC=y`, `CONFIG_REMOTEPROC_CDEV=y`, `CONFIG_RPMSG_VIRTIO=y`, `RPMSG_CHAR`, `RPMSG_CTRL`, `RPMSG_TTY` as modules, and `kernel-module-ti-k3-r5-remoteproc` in the image. What is missing is a firmware that runs on the core.

The "TI remote cores" lab installs TI's ready-made echo firmware. This lab writes our own. A Linux core under load has latency peaks (see "Series: Real-time Linux with PREEMPT_RT"), and the R5F core has no OS between our code and the hardware, so it is the place for tight timing loops: PWM, step pulses, fast reaction to a button, protocol bit-banging.

**Plan:**
- Theory: AMP (asymmetric multiprocessing) vs SMP, remoteproc (load the ELF, read its resource table, start the core), RPMsg / virtio / OpenAMP, mailboxes, the `ti_k3_r5_remoteproc` modes (Linux loads the core, or "IPC-only" when U-Boot started it earlier).
- On the board, before any change: `ls /sys/class/remoteproc/`, `cat /sys/class/remoteproc/remoteproc*/{name,state,firmware}`, `dmesg | grep -i -E 'remoteproc|rproc|r5f'`. Find which `remoteprocN` is the MCU and which the MAIN R5F, and which firmware file names they wait for in `/lib/firmware`.
- Zephyr outside Yocto first: install `west` and the Zephyr SDK on the host, check that Zephyr has the board (`boards/beagle/beagley_ai`, a target like `beagley_ai/j722s/main_r5f0_0`) and build `samples/hello_world`. Load it by hand: copy the ELF to `/lib/firmware`, `echo <name> > .../firmware`, `echo start > .../state`, and read the output (the R5F UART, or the trace buffer in `/sys/kernel/debug/remoteproc/remoteprocN/trace0`).
- Pins: choose one or two header pins (an LED and a button) and find the pin, the pad (pinmux) and the GPIO controller (MAIN or MCU domain) in the schematic, the BeagleY-AI pinout docs and our DTS. Linux owns the pinmux and the GPIO banks it uses: make sure Linux does not claim those pins. This is a base DTB change for every board running the firmware: compare a patch of the board DTS with our own `k3-am67a-beagley-custom.dts` that includes it (added to `KERNEL_DEVICETREE` and to `extlinux.conf`), and with an overlay in our `beagley-overlays` recipe (Lab 15), and set the pinmux on the Zephyr side or in Linux.
- Own logic on the R5F: blink the LED with a fixed period, react to the button, then generate a PWM or a fast toggle. Check the timing on the oscilloscope (Rigol DS1054Z). The full comparison with the same toggle from Linux (non-RT and RT) is "RT 6: Real time on the oscilloscope".
- IPC: enable OpenAMP / RPMsg in the Zephyr application (resource table, `rpmsg` endpoint), and from Linux send commands (`/dev/ttyRPMSG*` via `rpmsg_tty`, or `/dev/rpmsg*` via `rpmsg_char`): for example set the blink period, read the button counter.
- Yocto integration: build the firmware in our layer. Compare the options: a recipe that only installs a prebuilt ELF into `/lib/firmware` (quick, not reproducible), a recipe that builds with `west` / CMake, `meta-zephyr` (check its `scarthgap` branch) with a multiconfig like `k3r5`. Install the firmware under the name the remoteproc driver waits for, so the core starts at boot.
- Optional: start the core early from U-Boot (`rproc init`, `rproc load`, `rproc start`, the `rproc_fw_binaries` variable) and let Linux attach to it (IPC-only mode). Measure how early the LED starts blinking compared with Linux.
- Fault handling: crash the firmware on purpose (stop answering, a fault) and see what Linux reports and how to restart the core (`echo stop`, `echo start`, `recovery`).

**Done when:** our image contains a Zephyr firmware built by our layer, Linux starts it at boot through remoteproc, it drives a header pin with its own logic (with a measured timing), and a Linux program changes its behaviour and reads its state over RPMsg.

---

## Series: Real-time Linux with PREEMPT_RT (overview, not a lab)

**Goal of the series:** understand what PREEMPT_RT changes in the kernel and what it cannot do, measure the latency of our board, find and remove the sources of latency peaks, and write a real-time application the right way. At the end, know when PREEMPT_RT is enough and when the R5F core is needed (see "Zephyr on the R5F real-time core").

**Base:** the Bootlin course *Understanding Linux real-time with PREEMPT_RT* (CC BY-SA 3.0, free): [slides](https://bootlin.com/doc/training/preempt-rt/preempt-rt-slides.pdf) (131 pages), [lab instructions](https://bootlin.com/doc/training/preempt-rt/preempt-rt-stm32mp1-labs.pdf) (STM32MP157, Buildroot) and [lab data](https://bootlin.com/doc/training/preempt-rt/preempt-rt-stm32mp1-labs.tar.xz) (`pgflt.c`, `crc_test.c`, `gpiotest.c`, Buildroot patches for `rtla`). Checked 2026-12-14. Each of our labs starts with a "Read first" list of slide pages (links like `preempt-rt-slides.pdf#page=35`), and the user reads them alongside the steps. The steps are adapted to our layer, kas and the BeagleY-AI. Each lab file names the Bootlin course as its source (CC BY-SA requires the attribution).

**What we found (checked 2026-11-29 and 2026-12-14):**

* **PREEMPT_RT is already on in our kernel.** `bb.org_defconfig` of `linux-bb.org` 6.12 sets `CONFIG_PREEMPT_RT=y` and `CONFIG_NO_HZ_FULL=y`. Our `build/.config` has `CONFIG_PREEMPT_RT=y`, `CONFIG_PREEMPTION=y`, `CONFIG_PREEMPT_RCU=y`, `CONFIG_RCU_NOCB_CPU=y`, `CONFIG_HZ=250`, `CONFIG_CPU_ISOLATION=y`, `CONFIG_CPUSETS=y`, `CONFIG_IKCONFIG_PROC=y`. Our fragments do not touch them. RT is **not checked on the board yet**. PREEMPT_RT has been in mainline since 6.12 for arm64, so Bootlin Lab 1 (apply the patch and build) turns into checking and comparing for us.
* `CONFIG_NO_HZ_FULL=y` alone does nothing: the tick stops only on the CPUs listed in the `nohz_full=` kernel parameter, which our `extlinux.conf` does not set.
* Tracers: `FTRACE`, `FUNCTION_TRACER`, `FUNCTION_GRAPH_TRACER`, `SCHED_TRACER` (`wakeup_rt`), `HWLAT_TRACER`, `OSNOISE_TRACER`, `TIMERLAT_TRACER` are on. `IRQSOFF_TRACER` and `PREEMPT_TRACER` are off (needed for `preemptirqsoff`), and so are `UCLAMP_TASK` and `DEBUG_ATOMIC_SLEEP`.
* Tools: `rt-tests` (`cyclictest`, `hackbench`, `pi_stress`, `hwlatdetect`) and `stress-ng`, `powertop`, `perf` are in poky (also `core-image-rt` as a reference). `trace-cmd`, `fping` and `tuna` are in meta-oe / meta-networking / meta-python, and `iperf3` is already in our image. **There is no `rtla` recipe in scarthgap**: its dependencies `libtraceevent` (poky) and `libtracefs` (meta-oe) exist, so we write the recipe from `tools/tracing/rtla` of the kernel source. `kernelshark` is a GUI for the host (`apt`), not for the board.
* From Lab 20: a `WARNING` in `rcu_note_context_switch` from `btti_uart` at every boot, probably a sleeping call under RCU on PREEMPT_RT. It is our real example of the RT driver bugs from Bootlin Lab 1 (`BUG: scheduling while atomic`).

| Order | Lab | Slides | Bootlin lab |
|---|---|---|---|
| 1 | RT 1: PREEMPT_RT on our board: what it changes and how to see it | 15–57 | Lab 1 (pages 5–7) |
| 2 | RT 2: Measuring latency: tools in the image, cyclictest, stress, RT vs non-RT | 58–80 | Lab 2 (pages 8–10) |
| 3 | RT 3: Hardware and firmware sources of latency | 81–93 | Lab 2, "leads" |
| 4 | RT 4: System partitioning and tracing: isolated cores, IRQ affinity, ftrace, rtla | 94–110, 60–68 | Lab 3 (pages 11–14) |
| 5 | RT 5: A real-time application: POSIX API, memory, locking, a GPIO loop | 111–128 | Lab 4 (page 15) |
| 6 | RT 6: Real time on the oscilloscope: Linux, PREEMPT_RT and Zephyr on one pin | — | — (our own) |

**A parallel branch:** the series is not tied to the main plan (the TI firmware series and the rest) and is not scheduled after any of it; it can be taken up at any time. Inside the series the labs go in order: each needs the tools and the measurement baseline of the previous one. The only outside dependency is RT 6, which needs "Zephyr on the R5F real-time core", because it moves the same pin from Linux to the R5F. Measure on an SD boot: the NFS root adds network interrupts all the time, so keep it only as one more load scenario.

---

## RT 1: PREEMPT_RT on our board: what it changes and how to see it

**Goal:** understand what a real-time system is and what PREEMPT_RT changes inside the kernel, and show on the board that our kernel runs with it.

**Read first:** slides 15–34 (real-time basics, preemption, locking, priority inversion and inheritance) and 35–56 (PREEMPT_RT: mainline status, execution contexts, sleeping spinlocks, hrtimers, printk, threaded interrupts, preemption models). Also the kernel docs *How realtime kernels differ* (`Documentation/core-api/real-time/`) and *Lock types and their rules* (`Documentation/locking/locktypes.rst`).

**Plan:**
- Theory, with the code of our kernel (`build/tmp/work-shared/beagley-custom/kernel-source`): `spinlock_t` on RT (`include/linux/spinlock_rt.h`, `kernel/locking/spinlock_rt.c`) vs `raw_spinlock_t`, `rt_mutex` and priority inheritance (`kernel/locking/rtmutex.c`), forced threaded interrupts (`kernel/irq/manage.c`, `irq_thread()`, `force_irqthreads`), softirqs and `ktimers/N` (`kernel/softirq.c`), hrtimers in soft context on RT, the preemption models in `kernel/Kconfig.preempt`. Real time is not speed: a bounded worst case, paid for with throughput.
- On the board: `uname -v` (contains `PREEMPT_RT`), `cat /sys/kernel/realtime`, `zcat /proc/config.gz | grep -E 'PREEMPT|HZ|NO_HZ|RCU_NOCB'`, the interrupt threads and their `SCHED_FIFO` priority 50 in `ps -eLo pid,cls,rtprio,comm | grep -E 'irq/|ktimers|ksoftirqd|rcu'`, which interrupts stay in hard context (`IRQF_NO_THREAD`, per-CPU timer interrupts) in `cat /proc/interrupts`.
- RT driver bugs: `dmesg | grep -E 'BUG|WARNING'`, the `btti_uart` warning from Lab 20 and why code that is correct on a normal kernel breaks on RT (a sleeping lock taken in atomic context). The fix belongs to "Bluetooth LE of the CC33xx module", and the tools (`DEBUG_ATOMIC_SLEEP`, lockdep) to "Kernel bugs and how to find them".
- Where RT is used and its limits: industrial control and PLCs, robotics (ROS 2), motor control, CNC (LinuxCNC), audio. Soft/firm real time with no formal guarantee. The worst case still depends on drivers (out-of-tree ones like the GPU driver), firmware calls (TF-A, OP-TEE, the TI Device Manager), frequency scaling, caches and DRAM. Why the RT kernel alone does not make user space real-time (see RT 5).

**Done when:** it is shown on the board that the kernel runs with PREEMPT_RT, the lab explains the threaded interrupts and sleeping spinlocks with references to our kernel source, and the RT-related warnings in our `dmesg` are listed with their cause.

---

## RT 2: Measuring latency: tools in the image, cyclictest, stress, RT vs non-RT

**Goal:** add the RT tools to the image with our layer, measure the scheduling latency of the board idle and under load, and compare the RT kernel with a non-RT one.

**Read first:** slides 58–80 (benchmarking vs testing, ftrace, trace-cmd, rtla, kernelshark, hwlatdetect, cyclictest, hackbench, stress-ng, rteval, perf).

**Plan:**
- Tools: a `packagegroup-rt-tools` recipe in our layer with `rt-tests`, `stress-ng`, `trace-cmd`, `fping`, `powertop`, `perf`, `tuna`, `util-linux-chrt` / `util-linux-taskset` (check the package names with `oe-pkgdata-util`), added to `beagley-ai-image` for the series. A separate image like `core-image-rt` would need changes to the `Makefile` targets, so the packagegroup is the simpler way.
- An `rtla` recipe: build `tools/tracing/rtla` from the kernel source (`DEPENDS` on `libtraceevent`, `libtracefs`, the shared kernel source as in poky's `perf.bb`). This is the Yocto counterpart of the Bootlin Buildroot patch `0003-package-linux-tools-Add-support-for-the-rtla-tool.patch`.
- Baseline: `cyclictest -m -p 90 -i 1000 -h 400 -D 10m -q` idle, then under load: `hackbench -f 10 -l -1`, `stress-ng` (CPU and `--vm` memory), `iperf3 -c` from the host, SD card I/O. Compare `SCHED_OTHER` (`cyclictest` without `-p`) and `-p 40` / `-p 90`, as in Bootlin Lab 2. Record min / avg / max and the histogram; plot on the host.
- Non-RT kernel for comparison: a temporary config fragment with `# CONFIG_PREEMPT_RT is not set` and `CONFIG_PREEMPT_DYNAMIC=y`, so one build gives `none`, `voluntary` and `full` through the `preempt=` kernel parameter (three `extlinux.conf` labels). The module `vermagic` contains `preempt_rt`, so the whole image is rebuilt, not only the kernel: write it to a second SD card (or reflash), measure, then remove the fragment. Check the result in `build/.config` (Lab 11). Also compare throughput (`hackbench`, `iperf3`).

**Done when:** the image has the RT tools and `rtla` built by our layer, and there is a table of `cyclictest` worst-case latencies (idle / each load, `SCHED_OTHER` / `SCHED_FIFO`, RT / `full` / `voluntary` / `none`) with throughput next to it.

---

## RT 3: Hardware and firmware sources of latency

**Goal:** see the latency that does not come from the Linux scheduler: frequency scaling, interrupts, firmware calls, memory traffic.

**Read first:** slides 81–93 (hardware latencies, NMI, deep firmware, memory access, IO memory and DMA, CPU idle and idle states, CPU frequency scaling, powertop).

**Plan:**
- Firmware and hardware noise: `rtla hwnoise` and `hwlatdetect` (the `hwlat` tracer, on in our kernel) with interrupts off. On the AM67A the candidates are calls to TF-A and OP-TEE and the TI SCI messages to the Device Manager.
- CPU idle (from Lab 18): there is no cpuidle driver and the firmware has no PSCI `CPU_SUSPEND`, so only WFI. Check that this holds and what it means for latency.
- cpufreq governor and latency (from Lab 18): on our RT kernel `schedutil` jumps to the maximum on every RT wake-up (`effective_cpu_util()`, `kernel/sched/fair.c:8275–8280`, `CONFIG_UCLAMP_TASK` off) and changes the frequency ~80 times per second in idle; each change is 3 TI SCI messages to the Device Manager (declared latency 6 ms). Run `cyclictest` with `performance` (the default, 1.4 GHz) and with `schedutil`. Then build with `CONFIG_UCLAMP_TASK=y`, set `sysctl kernel.sched_util_clamp_min_rt_default=0` (RT tasks no longer force the maximum), and repeat.
- Interrupt sources: the fan tachometer gives ~148 interrupts per second on CPU0, handled by the FIFO thread `irq/527-cooling` (the name is cut to 15 characters). Count all interrupts per CPU over 10 s from `/proc/interrupts` idle and under load.
- Memory and DMA: `stress-ng --vm` and SD / network DMA traffic against `cyclictest`, with heat and frequency from `power-watcher` (Lab 18).

**Done when:** the hardware/firmware noise of the board is measured, the effect of the cpufreq governor (with and without `UCLAMP_TASK`) is in a table, and each interrupt source on the CPUs is known.

---

## RT 4: System partitioning and tracing: isolated cores, IRQ affinity, ftrace, rtla

**Goal:** give one A53 core to the real-time task, move the interrupts and kernel housekeeping away from it, and find the cause of each remaining latency peak with tracing.

**Read first:** slides 94–110 (CPU pinning, isolation, cpusets, IRQ affinity, RCU callbacks and workqueues, tuna, scheduling classes, RT throttling, deadline server, system timer), and again 60–68 (ftrace, trace-cmd, rtla).

**Plan:**
- Pinning: `taskset` / `cyclictest -a`, with `hackbench` on the same core and on another core.
- IRQ affinity: `/proc/irq/<N>/smp_affinity`, `irqaffinity=`; move the Ethernet and the fan interrupts off the RT core and repeat the `iperf3` load.
- Isolation through our layer: `isolcpus=`, `nohz_full=`, `rcu_nocbs=` in `recipes-bsp/extlinux-conf/files/extlinux.conf` (on the FAT partition, keep the `safe` label) and in the PXE menu in `host-config/`. Bootlin edits `/boot/extlinux/extlinux.conf` on the target, which is not where our board reads it. Also cpusets (cgroup v2 under systemd) as an alternative to `isolcpus`. Measure each step.
- RT throttling and the deadline server: why `rtla osnoise hist -c 1 -P f:49 -d 1m` shows a maximum near 50 000 µs (Bootlin Lab 3 question: `sched_rt_runtime_us` 950000 of 1000000). Also what the 6.12 deadline server changes.
- Tracing: a fragment with `CONFIG_IRQSOFF_TRACER=y` and `CONFIG_PREEMPT_TRACER=y`. Then `preemptirqsoff` and `wakeup_rt` through `/sys/kernel/tracing`, `trace-cmd record` / `start` / `extract`, `cyclictest --breaktrace --tracemark` with a function graph, `rtla timerlat top -a` (auto-analysis), and `kernelshark` on the host for `trace.dat`.

**Done when:** one core is isolated through our layer, the worst-case latency on it under load is in the table next to RT 2, and at least one latency peak is traced to its cause in a trace.

---

## RT 5: A real-time application: POSIX API, memory, locking, a GPIO loop

**Goal:** write a real-time user-space program the right way and see on the board and in traces why each rule is needed.

**Read first:** slides 111–128 (writing a driver, initialization, threads, scheduling classes, memory layout, pre-faulting the stack and the heap, locking, synchronization and signaling, timekeeping). Also John Ogness, *A Checklist for Writing Linux Real-Time Applications* (ELCE 2020).

**Plan:**
- Page faults: build Bootlin's `pgflt.c` and `crc_test.c` (lab data, `lab3/`) with our recipe or the SDK (Lab 8). Run `./pgflt 0x10`, `./pgflt 0x1f`, compare `-O2` and `-O3`, and trace the faults with `trace-cmd record -e '*page_fault*'`. Then `mlockall(MCL_CURRENT | MCL_FUTURE)`, stack and heap pre-faulting, `mallopt()`, `LD_BIND_NOW`.
- Threads and policies: `pthread_attr_setschedpolicy` / `setinheritsched`, `SCHED_FIFO` vs `SCHED_DEADLINE` (`sched_setattr`), CPU affinity on the core isolated in RT 4.
- Locking: priority inversion shown with `pi_stress` and with our own program, then fixed with `PTHREAD_PRIO_INHERIT`. Also the locks inside glibc (`printf`, `malloc`) in the RT loop, and condition variables without PI.
- The GPIO program for RT 6: a `SCHED_FIFO` program (Bootlin `gpiotest.c` as a start) packaged by a recipe of our layer, with two modes. In generator mode it wakes with `clock_nanosleep(TIMER_ABSTIME)` every 10 ms and inverts a pin of the 40-pin header through `libgpiod`. In response mode it waits for an edge event on an input pin and inverts an output pin at once. Here check it with its own timestamps (wake-up lateness, min / avg / max); the measurements on the oscilloscope are RT 6.

**Done when:** our layer ships a real-time test program that follows the checklist, its effect is shown in traces (page faults, priority inversion), and the GPIO program works in both modes.

---

## RT 6: Real time on the oscilloscope: Linux, PREEMPT_RT and Zephyr on one pin

**Goal:** see the physics of real time on a wire. The same header pin is toggled every 10 ms by Linux without RT, by Linux with PREEMPT_RT (plain and on an isolated core) and by Zephyr on the R5F. Measure the spread of the edges and the response latency with the oscilloscope, idle and under the same load, and compare.

**Background:** the instrument is a Rigol DS1054Z (4 channels, 50 MHz). From the [DS1000Z User Guide](https://www.rigol.com/dam/global/downloads/brochures/en/user-manual/oscillosopes/DS1000Z_UserGuide_EN.pdf) (checked 2026-12-14):

* **Measurements** `Period`, `+Width`, `-Width`, `Delay 1→2` with **Statistic** (Measure → Statistic): current, average, min / max ("Extremum") or standard deviation / count ("Difference"), for up to 5 items. There is also Measurement History (graph or table). Statistics take one value per acquisition, not one per pulse, so they can miss a rare outlier.
* **Pulse width trigger** (`>`, `<`, within a range; 8 ns to 10 s) checks every pulse in hardware: `+Width > 10.05 ms` in Normal mode with **infinite persistence** catches the worst case. **Waveform Record** keeps up to 60 000 frames, and Pass/Fail counts frames outside a mask.
* **SCPI over LAN / USB** (`:MEASure:STATistic:ITEM? ...`): read the statistics from a host script and plot real histograms. There is no histogram or jitter (TIE) analysis on the instrument itself.
* The DS1054Z has no signal generator. **Its rear `[Trigger Out]` (BNC) is not a usable stimulus:** it gives one pulse per acquisition, so its rate follows the capture rate and the dead time of the scope, and its delay after the trigger event and its voltage level are not documented. The AM67A pins are 3.3 V and not 5 V tolerant, so never connect an unmeasured source to them.
* The stimulus and the reference come from the SoC hardware PWM (eHRPWM / eCAP), which runs from the crystal without the CPU. The kernel tree has ready overlays: `k3-am67a-beagley-ai-pwm-epwm0-gpio*.dtso`, `-pwm-ecap*-gpio*.dtso`. Check whether they are in `BEAGLEY_KERNEL_OVERLAYS`.

**Plan:**
- Setup: probe at ×10, ground on a GND pin of the header, a short ground lead, 3.3 V logic. Pick the output pin and the input pin, and the PWM pin through a kernel overlay in `extlinux.conf`.
- Calibration: the hardware PWM straight to the probe gives the floor of the measurement (jitter of the scope and the clock). Everything above it comes from software.
- Method A (generator, the RT 5 program in generator mode): the half period is `10 ms + Lₙ − Lₙ₋₁`, where L is the wake-up latency, so the scope sees the difference of two latencies (σ about √2·σ(L), the worst case up to about 2·max L). Measure `+Width` and `-Width` with Statistic. For a visual spread, trigger on an edge, shift the horizontal position by +10 ms, set 10–50 µs/div and use infinite persistence: the width of the smeared next edge is the jitter.
- Method B (stimulus → response, absolute latency): the hardware PWM drives the input pin (CH1), the RT 5 program in response mode toggles the output pin (CH2), and `Delay 1→2` with Statistic is the latency from the hardware interrupt to user space (threaded IRQ, wake-up, `libgpiod`). The Zephyr firmware does the same in its GPIO interrupt.
- The ladder, each step idle and under the same load (`stress-ng`, `hackbench`, `iperf3` from RT 2): Linux non-RT (`preempt=full` / `none` from RT 2) → PREEMPT_RT → PREEMPT_RT on the isolated core (RT 4) → Zephyr on the R5F (the pin handed over to it through the Device Tree, as in the Zephyr lab) → hardware PWM.
- Host script: collect the statistics over SCPI for 10–60 minutes per step, plot histograms on the host, and fill one table (min / avg / σ / max per step).

**Done when:** one table and one set of histograms show the edge jitter (method A) and the response latency (method B) for every step of the ladder, idle and under load, next to the calibration floor. The write-up explains, with these numbers, when PREEMPT_RT is enough for us and when the R5F core is needed.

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

# Learning path

The plan goes from the foundation (what boots) to the build system on top of it (how Yocto builds it).

| Stage | Topic | Done | Planned |
|---|---|---|---|
| 1 | Boot chain without Yocto: ROM, U-Boot, kernel, rootfs | Lab 1, Lab 10, Lab 14 | Compressed kernel image |
| 2 | Device Tree and overlays | Lab 10, Lab 15 | The LCD1602 on standard bindings |
| 3 | Yocto core concepts: task pipeline, packages vs deploy, sstate | Labs 2–4, Lab 10 | Build analysis |
| 4 | Variables, overrides, layers | Labs 2, 4–6, 9 | Variables, overrides and layer priorities |
| 5 | Vendor BSP (meta-ti) | Lab 6 (`k3r5`), Lab 19 (layer map) | Reading the vendor BSP; Making our layer Yocto Project Compatible |
| 6 | System updates | | Package management; System updates; then A/B updates |
| — | Developer tools | Lab 7 (devtool), Lab 8 (SDK) | Kernel bugs and how to find them |
| — | Kernel and security | Lab 5, Lab 11, Lab 12, Lab 16 | Updating the kernel version; TrustZone and OP-TEE; FIT images and verified boot; OpenSSH; Kernel audit |
| — | Image content and hardware enablement | Lab 17, Lab 18, Lab 20 (Wi-Fi) | TI remote cores; GPU (Rogue); Bluetooth LE (CC33xx); NPU (TIDL) |
| — | Real time: Linux and the R5F cores | | Series: Real-time Linux with PREEMPT_RT (RT 1–5); Zephyr on the R5F real-time core; RT 6 (oscilloscope) |
| — | Networking | Lab 13, Lab 20 | |