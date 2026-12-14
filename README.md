# meta-beagley-ai

A custom Yocto BSP/distro layer for the **BeagleY-AI** board (TI AM67A / J722S SoC,
4× Cortex-A53 + Cortex-R5F). The build is driven by [kas](https://kas.readthedocs.io/);
the layer repository is also the kas project.

The main purpose is educational (lab work): a minimal systemd-based image with SSH, kernel
modules, custom kernel config fragments and a custom recipe.

## Contents

| Path | Purpose |
|---|---|
| `kas-project.yml` | kas configuration: machine, distro, target and the list of dependency layers |
| `kas-project.lock.yml` | pinned commits of the dependencies (reproducible builds) |
| `Makefile` | host shortcuts: `make kernel`, `make bb CMD="..."` (one bitbake command in kas-container), `make distro`, `make runcon` (kas-container shell in the host network, so `devtool deploy-target` reaches the board), `make deploy` / `make undeploy` (TFTP bind mount, PXE menu from `host-config/` and `/nfs` rootfs for a network boot), `make sd SD=sdX` (write the image to an SD card and power the card off) |
| `host-config/` | files of the development host changed for this project (TFTP/PXE, DHCP, NFS, SSH), laid out as from `/`; list and install steps in `host-config/README.md` |
| `conf/layer.conf` | registers the `meta-beagley-ai` layer, priority 6, compatible with `scarthgap` |
| `conf/machine/beagley-custom.conf` | `beagley-custom` machine on top of `beagley-ai` from `meta-beagle` |
| `conf/machine/beagley-custom-k3r5.conf` | companion machine for the R5F core (required by the `k3r5` multiconfig) |
| `conf/distro/beagley-distro.conf` | `beagley-distro` distribution based on Poky with systemd |
| `recipes-bsp/beagley-overlays/` | our Device Tree overlays (`inherit devicetree`): LEDs show SD card and CPU activity, LCD1602 on the header I2C; deployed to `dtb/beagley-overlays/` on the FAT partition |
| `recipes-bsp/extlinux-conf/` | deploy-only recipe with the U-Boot `extlinux.conf` (boot menu, kernel, DTB, overlays) |
| `recipes-core/base-files/` | `bbappend` for `base-files`: distro `motd` banner and machine-specific `fstab` |
| `recipes-core/images/beagley-ai-image.bb` | `beagley-ai-image` image based on `core-image-minimal` |
| `recipes-games/ninvaders/` | nInvaders 0.1.1 recipe |
| `recipes-kernel/linux/` | `bbappend` for `linux-bb.org` with kernel config fragments |
| `recipes-kernel/lcd1602-marquee/` | out-of-tree I2C driver for the LCD1602 (`inherit module`): `/dev/lcd1602`, marquee, sysfs `backlight` and `scroll_delay_ms`; loaded by udev from the `lcd1602` overlay |

### kas project

| Setting | Value |
|---|---|
| `machine` | `beagley-custom` |
| `distro` | `beagley-distro` |
| `target` | `beagley-ai-image` |

### Machine `beagley-custom`

- `require conf/machine/beagley-ai.conf` — inherits all BeagleY-AI hardware settings from
  `meta-ti/meta-beagle` (U-Boot, TF-A, OP-TEE, device trees).
- `IMAGE_FSTYPES += "tar.xz wic"` — `tar.xz` for NFS root, `wic` for writing to an SD card
  (`wic.xz` and `wic.bmap` are already added by meta-ti's `k3.inc`).
- `PREFERRED_PROVIDER_virtual/kernel ?= "linux-bb.org"` — the BeagleBoard.org kernel (6.12).
- `MACHINE_FEATURES:append = " usbhost vfat serial"`.
- `MACHINE_FEATURES:remove = "efi"` — drops GRUB EFI. Without `efi`, meta-ti's `k3.inc` selects
  the `sdimage-2part.wks` SD card layout, and `packagegroup-core-boot` no longer installs `grub-efi`.
- `IMAGE_BOOT_FILES:append` — besides the bootloaders, puts `Image`,
  `dtb/ti/k3-am67a-beagley-ai.dtb`, the kernel overlays (`dtb/overlays/`), our overlays
  (`dtb/beagley-overlays/`), `extlinux/extlinux.conf` and `uEnv.txt` on the FAT boot partition.
- `BEAGLEY_KERNEL_OVERLAYS` — `<name>.dtbo;dtb/overlays/<name>.dtbo` for every overlay in
  `KERNEL_DEVICETREE`, built with inline Python; a `*.dtbo` glob would also copy the two versioned
  symlinks of each file in the deploy directory.
- `do_image_wic[depends] += "extlinux-conf:do_deploy beagley-overlays:do_deploy"` — neither is an
  image package, so the wic image depends on their deploy tasks explicitly.

**Why `beagley-custom-k3r5.conf` exists:** K3 platforms in meta-ti are built with the `k3r5`
multiconfig (R5 SPL / `tiboot3.bin`). The multiconfig derives the machine name as
`${MACHINE}-k3r5`, so `beagley-custom` requires a matching `beagley-custom-k3r5` machine.
It simply includes `beagley-ai-k3r5.conf`. The R5 part is built in `build/tmp-k3r5`.

### Boot flow

The SD card has two MBR partitions (`sdimage-2part.wks` from meta-ti):

| Partition | Content |
|---|---|
| `mmcblk1p1`, FAT, `boot`, **active** | `tiboot3.bin`, `tispl.bin`, `u-boot.img`, `Image`, `dtb/ti/*.dtb` (base DTB), `dtb/overlays/*.dtbo` (kernel overlays), `dtb/beagley-overlays/*.dtbo` (our overlays), `extlinux/extlinux.conf`, `uEnv.txt` |
| `mmcblk1p2`, ext4, `root` | root filesystem |

Boot sequence: ROM → `tiboot3.bin` (R5 SPL) → `tispl.bin` (A53 SPL, TF-A, OP-TEE) → `u-boot.img` →
`bootflow scan` → `/extlinux/extlinux.conf` → Linux.

- The ROM loads `tiboot3.bin` from the **active** FAT partition, so the active flag must stay there.
- U-Boot bootstd scans only active partitions when one exists. This is why `extlinux.conf`, the kernel
  and the DTBs live on the FAT partition, not in the rootfs `/boot`.
- `extlinux.conf` (from `recipes-bsp/extlinux-conf/files/`) shows a boot menu with a 3 s timeout:
  - `beagley` (default) — base DTB plus the overlays listed in `FDTOVERLAYS`: our
    `k3-am67a-beagley-ai-leds-monitor.dtbo` and `k3-am67a-beagley-ai-lcd1602.dtbo`;
  - `safe` — base DTB only; a fallback for an overlay or a config edit that breaks boot.
  Paths in the file are relative to `/extlinux/`.
- The machine-specific `fstab` (`recipes-core/base-files/files/beagley-custom/fstab`) mounts the FAT
  partition at `/boot/firmware`. This allows editing `extlinux.conf` on the board.

Enabling a kernel overlay on the board (all overlays of `KERNEL_DEVICETREE` are on the FAT partition):

```sh
ls /boot/firmware/dtb/overlays/
vi /boot/firmware/extlinux/extlinux.conf    # append ../dtb/overlays/k3-am67a-beagley-ai-spidev0.dtbo to FDTOVERLAYS
sync && reboot
```

Each overlay adds a property to `/chosen/overlays`, so `ls /proc/device-tree/chosen/overlays/` shows
which overlays were applied.

Changes made on the board are lost when the SD card is reflashed. Copy the ones worth keeping into
`recipes-bsp/extlinux-conf/files/extlinux.conf`.

### Distro `beagley-distro`

Based on `poky.conf`:

- `DISTRO_FEATURES:append = " systemd usrmerge pam"`;
- `VIRTUAL-RUNTIME_init_manager = "systemd"`.

### Image `beagley-ai-image`

`core-image-minimal` plus these packages:

- `dropbear` — SSH server;
- `openssh-sftp-server` — SFTP (for `scp`/`sftp` over dropbear);
- `kernel-modules` — all kernel modules;
- `ninvaders` — the console game from this layer;
- `lcd1602-marquee` — our LCD1602 driver module (`updates/lcd1602-marquee.ko.xz`);
- Wi-Fi (CC33xx): `cc33xx-fw` (firmware from `meta-ti-extras`), `iwd` as the client, `wlan-client`
  (systemd-networkd DHCP on `wlan0`, `iwd` keeps the driver's interface), `wlan-mac` (factory, own or
  random MAC); the network name and password are created on the board only (`iwctl`), never in the layer.

### Kernel (`linux-bb.org_%.bbappend`)

Adds two config fragments from `files/` to `SRC_URI` and to `KERNEL_CONFIG_FRAGMENTS` (the meta-ti
`setup-defconfig.inc` merges only the fragments listed there, on top of `bb.org_defconfig`):

- `enable-extra-options.cfg`:
  ```
  CONFIG_I2C_CHARDEV=y          # /dev/i2c-* for user space
  CONFIG_DYNAMIC_DEBUG=y
  CONFIG_LOCALVERSION="-beagley"  # kernel release 6.12.57-beagley-ti
  ```
- `disable-unused.cfg`: disables drivers and features the BeagleY-AI does not have or use (other vendors' Wi-Fi,
  Ethernet and GPUs, TV tuners, ACPI, raw flash, SATA/UFS, unused file systems and network protocols, ...),
  grouped with comments. This makes `Image` about 15 % and the installed modules about half smaller.

It also applies three patches from `files/` (`git format-patch` format, written by `devtool finish`):
power-off through the TPS65219 PMIC on `PREEMPT_RT` (`mfd: tps65219`), a kernel oops in the SA2UL
crypto driver when a hash object is freed unused (`crypto: sa2ul`), and RX aggregation of the CC33xx
Wi-Fi driver (`wifi: cc33xx`, a backport from TI's CC33XX-LINUX-MPU 1.0.2.17).

### nInvaders

- sources from SourceForge, licensed GPL-2.0-only;
- `CFLAGS += -std=gnu17 -fcommon` — the old code does not build with modern GCC without these flags;
- `EXTRA_OEMAKE` passes the cross compiler to the original Makefile;
- installed as `/usr/bin/ninvaders`.

## Dependencies

All branches are **scarthgap** (Yocto 5.0 LTS). Exact commits are in `kas-project.lock.yml`.

| Repository | URL | Layers |
|---|---|---|
| poky | https://git.yoctoproject.org/poky | `meta`, `meta-poky` |
| meta-openembedded | https://git.openembedded.org/meta-openembedded | `meta-oe` |
| meta-arm | https://git.yoctoproject.org/meta-arm | `meta-arm`, `meta-arm-toolchain` |
| meta-ti | https://git.yoctoproject.org/meta-ti | `meta-ti-bsp`, `meta-beagle`, `meta-ti-extras` (CC33xx Wi-Fi firmware) |

kas clones them directly into the repository root (`poky/`, `meta-ti/`, …); these directories
and `build/` are listed in `.gitignore`.

## Building

Requires kas ≥ 4 (configuration format `header.version: 14`). The easiest way is
`kas-container`, which needs no Yocto host dependencies.

```sh
# build the image (default target is beagley-ai-image)
kas-container build kas-project.yml
# or natively
kas build kas-project.yml

# interactive shell with the BitBake environment
kas-container shell kas-project.yml

# build a single recipe
kas-container shell kas-project.yml -c "bitbake ninvaders"

# refresh the lock file after changing a refspec
kas lock --update kas-project.yml
```

When `kas-project.lock.yml` is present next to the project file, kas uses the pinned commits automatically.

### Build output

meta-ti redirects image deployment to a common directory shared by the A53 and R5 builds,
so all artifacts end up in **`build/deploy-ti/images/beagley-custom/`**:

```
beagley-ai-image-beagley-custom.rootfs.wic.xz    # SD card image
beagley-ai-image-beagley-custom.rootfs.wic.bmap  # block map for bmaptool
beagley-ai-image-beagley-custom.rootfs.wic       # uncompressed SD card image
beagley-ai-image-beagley-custom.rootfs.tar.xz    # rootfs for NFS
beagley-ai-image-beagley-custom.rootfs.manifest  # list of installed packages
tiboot3.bin, tispl.bin, u-boot.img               # bootloaders (R5 SPL, A53 SPL + TF-A/OP-TEE, U-Boot)
Image, fitImage, *.dtb, *.dtbo                   # kernel and device trees
devicetree/*.dtbo                                # overlays of this layer (beagley-overlays)
extlinux.conf                                    # U-Boot boot menu (from extlinux-conf)
modules-beagley-custom.tgz                       # kernel modules
```

Intermediate build trees: `build/tmp` (A53) and `build/tmp-k3r5` (R5).

### Flashing an SD card

Double-check the target device with `lsblk` first!

```sh
make sd SD=sdX
```

`make sd` refuses a device that is not a removable, USB or MMC disk, shows the card and asks before
erasing it, unmounts its partitions, writes the image with `bmaptool` and powers the card off.
The manual equivalent:

```sh
cd build/deploy-ti/images/beagley-custom
sudo bmaptool copy beagley-ai-image-beagley-custom.rootfs.wic.xz /dev/sdX
# or without bmaptool
xzcat beagley-ai-image-beagley-custom.rootfs.wic.xz | sudo dd of=/dev/sdX bs=4M status=progress conv=fsync
```

## Using the layer without kas

```sh
bitbake-layers add-layer meta-beagley-ai
```

In `local.conf`: `MACHINE = "beagley-custom"` and `DISTRO = "beagley-distro"`.
The layers from the dependency table must be added as well.

## License

MIT — see `COPYING.MIT`. The nInvaders recipe builds third-party software licensed under GPL-2.0-only.
