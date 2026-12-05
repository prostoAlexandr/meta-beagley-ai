In this lab we build our own I2C driver for the LCD1602 display as an out-of-tree kernel module with our layer, put it into the image and let it load by itself when the Lab 15 overlay describes the device. The driver was written earlier outside this repository and built on the board under Debian (`/data/Beagley_ai/BeagleY-AI/lcd1602_driver/`, versions v1…v6). We take the last one, `lcd1602_v6_sysfs.c`: I2C probe, HD44780 init in 4-bit mode through a PCF8574 expander, `/dev/lcd1602` (miscdevice), a mutex, a marquee on delayed work, and the sysfs attributes `backlight` and `scroll_delay_ms`. Our image has no compiler and no kernel headers, so the module is cross-built against the exact kernel of the image.

---

# Lab No. 16: Out-of-tree kernel driver for the LCD1602

### Objectives

1. See how `module.bbclass` builds an external module against the image kernel (`KERNEL_SRC`, `O=`, `MODLIB`, `modules_install`).
2. Write the `lcd1602-marquee` recipe: our sources, a Yocto-ready `Makefile`, `LICENSE` / `LIC_FILES_CHKSUM`.
3. Understand the packaging: `kernel-module-lcd1602-marquee-<kernel version>`, the automatic `RPROVIDES`, the machine-specific `PACKAGE_ARCH`, where the module lands in the rootfs.
4. Load the module automatically by the Device Tree `modalias` through udev, without `KERNEL_MODULE_AUTOLOAD`.
5. Iterate on the driver with `devtool modify` → `build` → `deploy-target` → `finish`.

---

### Theoretical introduction

**What kbuild needs.** A module is built by the kernel build system: our `Makefile` only says `make -C <kernel tree> M=<my dir> modules`. kbuild needs three things from the target kernel: its sources, its configuration (`.config`, `include/generated/`) and its `Module.symvers` (every `EXPORT_SYMBOL`). `modpost` checks that the functions the driver calls (`i2c_smbus_write_byte`, `misc_register`) exist and writes the kernel release into the `.ko` (`vermagic`). Symbol CRCs are checked only with `CONFIG_MODVERSIONS`, which our kernel does not set (all CRCs in `Module.symvers` are `0x00000000`), so here compatibility is `vermagic` alone. On Debian these came from `/lib/modules/$(uname -r)/build`.

**Where Yocto takes them.** The kernel recipe fills `build/tmp/work-shared/beagley-custom/`: `kernel-source/` (`STAGING_KERNEL_DIR`) and `kernel-build-artifacts/` (`STAGING_KERNEL_BUILDDIR`: `.config`, `include/`, `Module.symvers`, `kernel-abiversion`). `module.bbclass` passes `KERNEL_SRC=${STAGING_KERNEL_DIR}` (lines 9, 49–59) and `O=${STAGING_KERNEL_BUILDDIR}`, plus the cross tools. `module-base.bbclass` reads `KERNEL_VERSION` from `kernel-abiversion`: `6.12.57-beagley-ti`, the same as `uname -r`.

`kernel-build-artifacts` is filled by the kernel task `do_shared_workdir`, which runs after the kernel `do_compile` and is **never restored from sstate** (`kernel.bbclass:535–539`: `do_shared_workdir_setscene () { exit 1 }`). If the kernel last came from sstate, the first module build compiles the kernel again, and `do_compile_kernelmodules` too: the module depends on `make-mod-scripts` (`module-base.bbclass`), which depends on `virtual/kernel:do_compile_kernelmodules` (`make-mod-scripts_1.0.bb:14`).

**`module_do_install`** (lines 61–82) runs `make modules_install` with `MODLIB="${D}${nonarch_base_libdir}/modules/${KERNEL_VERSION}"` (usrmerge: `/usr/lib`) and `DEPMOD=echo`: `${D}` holds only our module, so `depmod` runs later, once, on the whole rootfs (`poky/meta/lib/oe/rootfs.py:342–369`, `depmodwrapper`). It also copies our own `Module.symvers` to `${includedir}/${BPN}/` for other modules that would use our exported symbols (we export none). `Makefile.modinst` (lines 44–49) puts in-tree modules into `kernel/` and external ones into `updates/` (`INSTALL_MOD_DIR`), which `depmod` searches first. With `CONFIG_MODULE_COMPRESS_XZ=y` and `CONFIG_MODULE_COMPRESS_ALL=y` every module is installed as `.ko.xz`.

**Packaging.** `kernel-module-split.bbclass` puts each `.ko` into `kernel-module-<name>${KERNEL_MODULE_PACKAGE_SUFFIX}` (default `-${KERNEL_VERSION}`, line 42): a module fits one kernel only. With `KERNEL_MODULE_PROVIDE_VIRTUAL ?= "1"` (line 43) the package also `RPROVIDES` the name without the suffix (lines 156–160), so the `RPROVIDES:${PN} += "kernel-module-hello"` line of `meta-skeleton/recipes-kernel/hello-mod` is not needed. `${PN}` itself is an empty meta-package that `RDEPENDS` on the module packages (`module.bbclass:87–89`).

**`PACKAGE_ARCH`** tells which devices a package is valid for, so who may share it from sstate:

| `PACKAGE_ARCH` | When | Examples here (`build/tmp/work/<arch>-poky-linux/`) |
|---|---|---|
| `all` (`inherit allarch`) | no machine code | `ca-certificates`, `tzdata` |
| `aarch64` (`TUNE_PKGARCH`) | depends on the CPU only | `ninvaders`, `dropbear` |
| `beagley_custom` (`MACHINE_ARCH`) | depends on the board | `linux-bb.org`, `extlinux-conf`, `beagley-overlays` |

A module depends on the kernel of one machine, so `module-base.bbclass:27` sets `PACKAGE_ARCH = "${MACHINE_ARCH}"`, as `kernel.bbclass` and `devicetree.bbclass` do. The machine in turn accepts `PACKAGE_ARCHS = "all any noarch aarch64 beagley_custom"`: `MACHINE` comes from `machine:` in kas (`local.conf:1`), `MACHINE_ARCH` is `MACHINE` with `-` → `_` (`bitbake.conf:187`), and `aarch64` comes from `DEFAULTTUNE = "aarch64"` in meta-ti `k3.inc:6` through `PACKAGE_EXTRA_ARCHS:tune-aarch64` (`arch-arm64.inc:21`). That is why there is no `cortexa53` directory: TI builds user space for generic ARMv8-A.

**Names.** Everything of our driver is called `lcd1602-marquee`, like its `compatible = "custom,lcd1602-marquee"`: recipe, directories, `lcd1602-marquee.c`, `lcd1602-marquee.ko.xz`. kbuild turns `-` into `_` in the module name, so `lsmod`, `rmmod` and `modules.alias` show `lcd1602_marquee`, the same as the driver name in `/sys/bus/i2c/drivers/`; `modprobe` and `modinfo` accept both spellings. `/dev/lcd1602` is the miscdevice name in the code and stays.

---

### Step 1. Starting point on the board

Display wiring (board powered off): SDA → pin 3, SCL → pin 5, 5 V → pin 4, GND → pin 6. Boot over the network (`run envboot; run netboot`, label `tftp-nfs-custom` with our overlays):

```sh
uname -r                                          # 6.12.57-beagley-ti
ls /usr/lib/modules/$(uname -r)/                  # kernel/ and modules.*, no updates/
cat /sys/bus/i2c/devices/1-0027/modalias          # of:Nlcd1602T(null)Ccustom,lcd1602-marquee
cat /sys/bus/i2c/devices/1-0027/uevent            # MODALIAS=... is what udev sees
ls /sys/bus/i2c/devices/1-0027/driver             # No such file or directory
grep -c lcd1602 /usr/lib/modules/$(uname -r)/modules.alias   # 0
```

---

### Step 2. The `lcd1602-marquee` recipe

```text
recipes-kernel/lcd1602-marquee/
├── lcd1602-marquee_0.6.bb
└── files/lcd1602-marquee/
    ├── Makefile
    └── lcd1602-marquee.c      # lcd1602_v6_sysfs.c, comments in English
```

The sources are a directory in `SRC_URI`, so `S` is a subdirectory, not `${WORKDIR}` itself (forbidden in newer Yocto releases). The first line of the source is `// SPDX-License-Identifier: GPL-2.0-only`: `MODULE_LICENSE("GPL")` means GPL v2 without an only / or-later distinction (`Documentation/process/license-rules.rst`). The `Makefile` takes the kernel from `KERNEL_SRC` and has the two targets `module.bbclass` calls; on Debian it still works through the default:

```makefile
# SPDX-License-Identifier: GPL-2.0-only
obj-m := lcd1602-marquee.o

KERNEL_SRC ?= /lib/modules/$(shell uname -r)/build

all:
	$(MAKE) -C $(KERNEL_SRC) M=$(CURDIR) modules

modules_install:
	$(MAKE) -C $(KERNEL_SRC) M=$(CURDIR) modules_install

clean:
	$(MAKE) -C $(KERNEL_SRC) M=$(CURDIR) clean
```

`LIC_FILES_CHKSUM` checks only the SPDX line, so the build fails if the license line changes, not when the code does (`head -n1 lcd1602-marquee.c | md5sum`). The recipe version follows `MODULE_VERSION("0.6")`:

```sh
SUMMARY = "LCD1602 (HD44780 behind a PCF8574 I2C expander) driver with marquee"
DESCRIPTION = "Out-of-tree I2C driver: /dev/lcd1602, scrolling text, sysfs backlight and scroll_delay_ms"
LICENSE = "GPL-2.0-only"
LIC_FILES_CHKSUM = "file://lcd1602-marquee.c;beginline=1;endline=1;md5=fcab174c20ea2e2bc0be64b493708266"

inherit module

SRC_URI = "file://lcd1602-marquee"
S = "${WORKDIR}/lcd1602-marquee"
```

Where a value comes from: the assignment history in `bitbake -e`. `make bb` passes `CMD` to the container unchanged, `\$` is escaped only for the host shell:

```sh
make bb CMD="-e lcd1602-marquee | grep -A8 '^# \$PACKAGE_ARCH '"
# set .../bitbake.conf:186            [_defaultval] "${TUNE_PKGARCH}"   (??=, the weakest default)
# set .../documentation.conf:312      [doc] "..."                        (a flag, not a value)
# set .../module-base.bbclass:27      "${MACHINE_ARCH}"                  (= wins over ??=)
make bb CMD="-e lcd1602-marquee | grep -E '^(MACHINE|MACHINE_ARCH|DEFAULTTUNE|PACKAGE_EXTRA_ARCHS|PACKAGE_ARCHS)='"
```

---

### Step 3. Build and inspect

```sh
make bb CMD="lcd1602-marquee"
W=build/tmp/work/beagley_custom-poky-linux/lcd1602-marquee/0.6
modinfo $W/image/usr/lib/modules/*/updates/lcd1602-marquee.ko.xz
```

`modinfo`: `version: 0.6`, `license: GPL`, `name: lcd1602_marquee`, `depends:` empty (only `vmlinux` symbols), `vermagic: 6.12.57-beagley-ti SMP preempt_rt mod_unload aarch64`, and two aliases from `MODULE_DEVICE_TABLE(of, ...)`: `of:N*T*Ccustom,lcd1602-marquee` and `...lcd1602-marqueeC*` (a node with more `compatible` strings after ours).

Packages, in `make runcon`:

```sh
oe-pkgdata-util list-pkg-files -p lcd1602-marquee
# kernel-module-lcd1602-marquee-6.12.57-beagley-ti: /usr/lib/modules/6.12.57-beagley-ti/updates/lcd1602-marquee.ko.xz
# lcd1602-marquee:      (empty meta-package)
# lcd1602-marquee-dev:  /usr/include/lcd1602-marquee/Module.symvers   (empty: nothing exported)
oe-pkgdata-util read-value RPROVIDES kernel-module-lcd1602-marquee-6.12.57-beagley-ti   # kernel-module-lcd1602-marquee
oe-pkgdata-util read-value RDEPENDS lcd1602-marquee        # kernel-module-lcd1602-marquee-6.12.57-beagley-ti
```

The theory on real files. `run.do_<task>` is the script BitBake generated for a task, with every variable expanded; `log.do_<task>` is its output:

```sh
K=build/tmp/work-shared/beagley-custom/kernel-build-artifacts
cat $K/kernel-abiversion                                      # 6.12.57-beagley-ti
grep -wE 'i2c_smbus_write_byte|misc_register' $K/Module.symvers   # 0x00000000 ... vmlinux EXPORT_SYMBOL
grep -E 'KERNEL_SRC=|O=' $W/temp/run.do_compile               # .../kernel-source, O=.../kernel-build-artifacts
grep -E 'MODLIB=|DEPMOD=' $W/temp/run.do_install              # DEPMOD=echo MODLIB=.../image/usr/lib/modules/6.12.57-beagley-ti
grep -E 'INSTALL|XZ' $W/temp/log.do_install                   # INSTALL .../updates/lcd1602-marquee.ko, then XZ ...ko.xz
```

---

### Step 4. The module in the image

`kernel-modules` in our image is the meta-package of the kernel recipe and pulls only the `linux-bb.org` modules. In `beagley-ai-image.bb` we add our meta-package, which brings the module through its `RDEPENDS` (`kernel-module-lcd1602-marquee` would work the same):

```sh
IMAGE_INSTALL:append = "\
    ...
    lcd1602-marquee \
"
```

```sh
make distro
D=build/deploy-ti/images/beagley-custom
grep lcd1602-marquee $D/beagley-ai-image-beagley-custom.rootfs.manifest
tar xJOf $D/beagley-ai-image-beagley-custom.rootfs.tar.xz --wildcards './usr/lib/modules/*/modules.alias' | grep lcd1602_marquee
# alias of:N*T*Ccustom,lcd1602-marquee lcd1602_marquee      <- written by depmod at do_rootfs
```

---

### Step 5. Autoload on the board

`make deploy` (board off). Label `tftp-nfs` (no overlays): no `1-0027`, no module. Label `tftp-nfs-custom`: the display shows `Hello` right after boot:

```sh
lsmod | grep lcd1602_marquee
readlink /sys/bus/i2c/devices/1-0027/driver                  # .../drivers/lcd1602_marquee
echo "BeagleY-AI" > /dev/lcd1602                             # static text
echo "Yocto out-of-tree kernel module test" > /dev/lcd1602    # > 16 characters: marquee
echo 100 > /sys/bus/i2c/devices/1-0027/scroll_delay_ms
echo 5 > /sys/bus/i2c/devices/1-0027/scroll_delay_ms          # Invalid argument (10..5000)
echo 0 > /sys/bus/i2c/devices/1-0027/backlight
```

Who loads it: run `udevadm monitor --kernel --udev --property` in one ssh session and in another:

```sh
rmmod lcd1602_marquee
udevadm trigger -v --action=add /sys/bus/i2c/devices/1-0027
```

Every event appears twice, `KERNEL` (as sent) and `UDEV` (after the rules); `SEQNUM` gives the real order:

```text
rmmod:    3016 remove misc/lcd1602                  remove() -> misc_deregister(), /dev/lcd1602 gone (MAJOR=10, MINOR=122)
          3017 unbind i2c-1/1-0027                  the device stays: it comes from the DT
          3018 remove drivers/lcd1602_marquee       i2c_del_driver() in module_exit
          3019 remove module/lcd1602_marquee
trigger:  3020 add    i2c-1/1-0027  SYNTH_UUID=0  MODALIAS=of:Nlcd1602T(null)Ccustom,lcd1602-marquee
          3021 add    misc/lcd1602                  probe() -> misc_register()
          3022 bind   i2c-1/1-0027 DRIVER=lcd1602_marquee
          3023 add    drivers/lcd1602_marquee       sent after driver_attach() (drivers/base/bus.c:675)
          3024 add    module/lcd1602_marquee        sent after module_init returns
```

`UDEV 3020` finishes after `KERNEL 3021–3023`: the module was loaded while udev handled 3020, by `80-drivers.rules` (systemd 255): `ACTION!="add", GOTO="drivers_end"` and `ENV{MODALIAS}=="?*", RUN{builtin}+="kmod load"`, looked up in `modules.alias`.

---

### Step 6. The devtool cycle: fail `probe()` without a display

v6 ignores I2C errors, so it binds and creates `/dev/lcd1602` even with no display on the bus. In `make runcon`:

```sh
devtool modify lcd1602-marquee       # sources in /work/build/workspace/sources/lcd1602-marquee (git)
```

At the start of `lcd1602_probe()`:

```c
ret = i2c_smbus_write_byte(client, 0x00);
if (ret < 0)
    return dev_err_probe(&client->dev, ret, "no PCF8574 at 0x%02x\n", client->addr);
```

```sh
devtool build lcd1602-marquee
devtool deploy-target lcd1602-marquee root@10.42.0.100
```

`deploy-target` copies `${D}` to the board over ssh. With a network boot only `Image` and the DTB come over TFTP; the modules are in the NFS rootfs, so the file really changes in `nfs/usr/lib/modules/.../updates/` on the host, survives a reboot and is replaced by the next `make deploy`. The original is kept in `/.devtool/lcd1602-marquee.preserve` for `undeploy-target`. The path is the one in `modules.alias`, so no `depmod` is needed: `rmmod lcd1602_marquee && modprobe lcd1602-marquee`.

Without the display (board off to unplug it):

```sh
dmesg | grep 1-0027        # lcd1602_marquee 1-0027: no PCF8574 at 0x27
                           # lcd1602_marquee 1-0027: probe with driver lcd1602_marquee failed with error -121
ls /dev/lcd1602            # No such file or directory
systemctl --failed         # 0 loaded units listed
```

`-121` is `-EREMOTEIO`, the NACK of `i2c-omap` (`i2c-omap.c:775–782`); the second line is the driver core's (`drivers/base/dd.c:593–596`, silent for `-ENODEV` / `-ENXIO`, retried later for `-EPROBE_DEFER`). The boot is not affected: a failed probe only leaves the device without a driver. A driver hurts the boot when it crashes or hangs in `probe()`, or when it is built in and breaks the SD card or the console (Lab 15).

Commit in the workspace and finish:

```sh
devtool undeploy-target lcd1602-marquee root@10.42.0.100
git -C workspace/sources/lcd1602-marquee commit -am "Check the PCF8574 ACK in probe()"
devtool finish lcd1602-marquee /repo
```

`finish` wrote the change **twice**: `files/0001-Check-the-PCF8574-ACK-in-probe.patch` added to `SRC_URI`, and the patched `lcd1602-marquee.c` copied over the layer file. The next `do_patch` would fail (`patch --dry-run` → `Reversed (or previously applied) patch detected`). `devtool update-recipe` (`poky/scripts/lib/devtool/standard.py`) turns workspace commits into patches, and separately `_export_local_files()` (lines 1565–1580, "Handle files where subdir= was specified") copies back `file://` files that are unpacked inside `S`, which is our layout. For sources that live in the layer, keep the edited file: delete the patch, restore `SRC_URI = "file://lcd1602-marquee"`, rebuild (`-c cleansstate`, then `make distro`, `make deploy`). Patches are for fetched sources we cannot edit (Lab 7, Lab 12).

---

### Dead ends

* **`$` in `make bb CMD=...` vanished:** `grep '^# \$PACKAGE_ARCH'` reached the container as `'^# ACKAGE_ARCH'`, and kas reported `failed with error 1` (`grep` found nothing; BitBake was fine). make exports a command-line variable to the recipe environment *expanded*, and `$P` is the empty make variable `P`. Found with `make --eval='show: ; @printf "%s\n" "$$CMD"' show CMD="..."`. The `Makefile` now exports `BB_CMD := $(value CMD)`, the unexpanded text.
* **`devtool deploy-target` → `ssh: connect to host 10.42.0.100 port 22: Connection refused`** from the container, while `ssh` from the host worked. In the docker `bridge` network the connection is forwarded `docker0` → board interface, and the NetworkManager `shared` connection of that interface (`10.42.0.1`) rejects new forwarded connections. `make runcon` now starts the container with `--network=host`.
* **The first `bitbake lcd1602-marquee` recompiled the kernel** (`do_compile`, `do_shared_workdir`, `do_compile_kernelmodules`, ~5 minutes): `kernel-build-artifacts` has no sstate (see the introduction). Later module builds take seconds.

---

🎯 Our layer cross-builds the `lcd1602-marquee` driver against the exact image kernel with `inherit module`, packages it as `kernel-module-lcd1602-marquee-6.12.57-beagley-ti` and puts it into the image; udev loads it by the `modalias` of the Lab 15 overlay, with no `KERNEL_MODULE_AUTOLOAD`. On the way we read what kbuild needs from the kernel and where Yocto keeps it, why the kernel build tree is not in sstate, why a module package is machine-specific, how `depmod` and `modules.alias` are made at `do_rootfs`, and the udev event sequence of `rmmod` and a synthetic `add`. With devtool the driver now fails `probe()` cleanly without a display, and we saw `devtool finish` write the same change twice for sources that live in the layer.
