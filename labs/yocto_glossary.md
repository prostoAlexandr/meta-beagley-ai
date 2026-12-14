# Yocto glossary

The variables and keywords used in this repository: in the layer files (`conf/`, `recipes-*/`, `kas-project.yml`) and in the labs. For each entry: what it is for, and how it is used here.

To see the final value of any variable and where it was set, use `bitbake-getvar -r <recipe> VAR` or `bitbake -e <recipe> | less`, then search for `^# \$VAR`.

---

## Assignment operators and syntax

| Syntax | Meaning | Where we use it |
|---|---|---|
| `=` | Plain assignment; the value is expanded when it is used | most variables |
| `?=` | Assign only if nothing is set yet | `PREFERRED_PROVIDER_virtual/kernel ?=` (machine); meta-ti `k3.inc` uses it for `WKS_FILE` and `IMAGE_BOOT_FILES` |
| `??=` | Weak default; any other assignment wins | seen in Poky: `EFI_PROVIDER ??= "grub-efi"` in `packagegroup-core-boot.bb` |
| `:=` | Expand the value immediately, at parse time | `FILESEXTRAPATHS:prepend := "${THISDIR}/files:"`, so that `THISDIR` is the directory of the `.bbappend` |
| `+=` / `.=` | Append with / without a space, at parse time | `IMAGE_FSTYPES +=`, `BBFILES +=`, `BBPATH .=`, `FILES:${PN} +=` (Lab 13) |
| `:append` / `:prepend` | Append / prepend at the end of parsing, after all `=`, `?=`, `+=`; needs a leading space for lists | `MACHINE_FEATURES:append`, `IMAGE_BOOT_FILES:append`, `SRC_URI:append`, `CFLAGS:append` |
| `:remove` | Remove words from a list, applied last | `MACHINE_FEATURES:remove = "efi"` |
| `VAR:<override>` | Value used only when the override is active (machine, distro, arch, `pn-<recipe>`); for per-package variables the override is the package name | `PREFERRED_PROVIDER_virtual/kernel:beagley-ai` (Lab 2); `files/beagley-custom/` lookup (see `FILESOVERRIDES`); `FILES:${PN}`, `SYSTEMD_SERVICE:${PN}` (Lab 13) |
| `VAR[flag]` | A flag of a variable or task | `SRC_URI[sha256sum]`, `do_image_wic[depends]` |
| `${VAR}` | Expand another variable | everywhere |
| `${@ <python> }` | Inline Python expression, evaluated when the variable is expanded; `d.getVar()` reads other variables | `BEAGLEY_KERNEL_OVERLAYS` builds the kernel overlay list from `KERNEL_DEVICETREE` (Lab 15) |
| `require` / `include` | Include another `.conf`/`.inc`/`.bb`; `require` fails if the file is missing | `require conf/machine/beagley-ai.conf`, `require conf/distro/poky.conf`, `require recipes-core/images/core-image-minimal.bb` |
| `inherit` | Use a class (`.bbclass`) | `inherit deploy` in `extlinux-conf`, `inherit systemd` in `usb-gadget-network` (Lab 13) |

---

## Layer configuration (`conf/layer.conf`, `bblayers.conf`)

| Variable | What it is for | How we use it |
|---|---|---|
| `LAYERDIR` | Path of the layer being parsed (valid only in `layer.conf`) | base for `BBPATH`, `BBFILES`, `BBFILE_PATTERN` |
| `BBPATH` | Search path for `conf/` and `classes/` files | `BBPATH .= ":${LAYERDIR}"` lets BitBake find our `conf/machine/*.conf` and `conf/distro/*.conf` |
| `BBFILES` | Glob patterns of recipes and appends | `recipes-*/*/*.bb` and `*.bbappend`: recipes must be exactly two levels below the layer root |
| `BBFILE_COLLECTIONS` | Internal name of the layer (its collection); chosen by the author, need not match the directory; all `layer.conf` files are parsed into one datastore, so per-layer variables carry it as a suffix | `meta-beagley-ai`; in our build `poky/meta` is `core`, `meta-oe` is `openembedded-layer`, `meta-poky` is `yocto` (Lab 19) |
| `BBFILE_PATTERN_<layer>` | Regex that tells which recipe files belong to the layer | `^${LAYERDIR}/` |
| `BBFILE_PRIORITY_<layer>` | Priority when several layers provide the same recipe | `6` |
| `LAYERDEPENDS_<layer>` | Collections that must be present; only checked after parsing, never adds a layer | `core meta-ti-bsp meta-beagle` |
| `LAYERRECOMMENDS_<layer>` | Collections that should be present; a missing one is skipped silently | `meta-ti-bsp` recommends `openembedded-layer`, the only link to `meta-oe` in our build (Lab 19) |
| `BBFILES_DYNAMIC` | `<collection>:<glob>` entries added to `BBFILES` only when that collection is enabled (`dynamic-layers/<collection>/`) | `meta-ti-bsp` adds a `u-boot-ti-%.bbappend` when `meta-oe` is present; it does not match our `u-boot-bb.org` (Lab 19) |
| `LAYERSERIES_COMPAT_<layer>` | Compatible Yocto releases | `scarthgap` |
| `LICENSE_PATH` | Extra directories with license texts for `LICENSE` names unknown to Poky; the copied text is named `generic_<name>` in `deploy/licenses` | `meta-ti-bsp` and `meta-ti-extras` add their `licenses/`: `generic_TI-TSPA` of `cc33xx-fw` (Lab 20) |
| `METATIBASE` | meta-ti variable without a layer suffix, set with `:=` in both `meta-ti-bsp` and `meta-ti-extras` `layer.conf` | the last parsed layer wins (`/work/meta-ti/meta-ti-extras`); unused, but shows why per-layer names carry the collection suffix (Lab 20) |
| `LAYERSERIES_CORENAMES` | Release names of the core layer, set only by `core`; every `LAYERSERIES_COMPAT_*` is checked against it | `scarthgap` from `poky/meta/conf/layer.conf` (Lab 19) |
| `LAYERVERSION_<layer>` | Version of the layer (optional) | generated by `bitbake-layers create-layer` (Lab 4) |
| `BBLAYERS` | List of enabled layers, in `build/conf/bblayers.conf`; the only thing that enables a layer | edited by hand in Lab 1, generated by kas since Lab 9; `meta-yocto-bsp` removed in Lab 19 |

---

## Build configuration (`local.conf`, kas)

| Variable | What it is for | How we use it |
|---|---|---|
| `MACHINE` | Target board; selects `conf/machine/${MACHINE}.conf` | `beagley-ai` (Labs 1–5), `beagley-custom` since Lab 6 (`machine:` in kas) |
| `DISTRO` | Distribution; selects `conf/distro/${DISTRO}.conf` | `poky` (Labs 1–8), `beagley-distro` since Lab 9 (`distro:` in kas) |
| `TZ` | Time zone of the build tasks; `bitbake.conf` exports `UTC` | why `__TIMESTAMP__` markers in our overlays show UTC (Lab 15) |
| `TOPDIR` | The build directory | `${TOPDIR}/../meta` paths in `bblayers.conf` (Lab 1) |
| `INHERIT` | Classes applied globally | `rm_work` (Lab 1, saves disk), `buildhistory` (planned) |
| `EXTRA_IMAGE_FEATURES` | Image features added from `local.conf` for every image | `debug-tweaks` in Lab 1 |
| `PACKAGE_CLASSES` | Package format(s): `package_rpm`, `package_ipk`, `package_deb` | Poky default `package_rpm`; that is why the packages are `.rpm`; TI sets `package_ipk` in its `local.conf` template, not in the Arago distro (Lab 19) |
| `PREFERRED_PROVIDER_<virtual>` | Which recipe provides a virtual target | see the "Machine" section |

---

## Machine (`conf/machine/beagley-custom.conf` and meta-ti)

| Variable | What it is for | How we use it |
|---|---|---|
| `MACHINE_FEATURES` | Hardware features of the board; recipes and packagegroups react to them | `:append = " usbhost vfat serial"`; `:remove = "efi"` drops GRUB and switches the WKS (Lab 10) |
| `PREFERRED_PROVIDER_virtual/kernel` | Recipe that provides the kernel | `linux-bb.org` (BeagleBoard.org kernel 6.12) |
| `IMAGE_FSTYPES` | Output image formats | `+= "tar.xz wic"`: `tar.xz` for NFS, `wic` for the SD card (meta-ti adds `wic.xz wic.bmap`) |
| `IMAGE_BOOT_FILES` | Files copied from `DEPLOY_DIR_IMAGE` to the FAT boot partition; `src;dst` renames; with a `*` in `src`, `dst` is a directory | `:append` adds `Image`, the DTB to `dtb/ti/` and `extlinux.conf` to `extlinux/` (Lab 10), `uEnv.txt` to the root (Lab 14), the kernel overlays to `dtb/overlays/` and `devicetree/*.dtbo;dtb/beagley-overlays` (Lab 15) |
| `BEAGLEY_KERNEL_OVERLAYS` | Our own variable: `<name>.dtbo;dtb/overlays/<name>.dtbo` for every `.dtbo` in `KERNEL_DEVICETREE` | added to `IMAGE_BOOT_FILES`; a `*.dtbo` glob would also take the two versioned symlinks of each file (Lab 15) |
| `WKS_FILE` | wic kickstart file that describes the SD card partitions | not set by us; `k3.inc` picks `sdimage-2part.wks` because `efi` is removed |
| `EFI_PROVIDER` | EFI bootloader used when `efi` is in `MACHINE_FEATURES` | `grub-efi` from `k3.inc`; no longer used since Lab 10 |
| `KERNEL_DEVICETREE` | DTBs and DTBOs built with the kernel; only these are built and deployed | from `beagley-ai.conf`: `k3-am67a-beagley-ai.dtb` and 40 overlays, a fixed list for bb_org-6_12; source of `BEAGLEY_KERNEL_OVERLAYS` (Lab 15) |
| `MACHINE_ESSENTIAL_EXTRA_RDEPENDS` | Packages every image of the machine must contain | `kernel-image-image` (`k3.inc`) and `kernel-devicetree` (`ti-soc.inc`): the second copy of kernel and DTBs in `/boot` |
| `MACHINE_ARCH` | Package architecture specific to this machine: `MACHINE` with `-` → `_` (`bitbake.conf:187`) | `beagley_custom`; `PACKAGE_ARCH` of `extlinux-conf` and of every kernel module, e.g. `lcd1602-marquee` (Lab 16) |
| `DEFAULTTUNE` | CPU tune of the machine; selects `TUNE_PKGARCH` and the compiler flags | `aarch64` from meta-ti `k3.inc:6`: user space is built for generic ARMv8-A, so there is no `cortexa53` package directory (Lab 16) |
| `TUNE_PKGARCH` | Package architecture of the tune; the default `PACKAGE_ARCH` (`??=` in `bitbake.conf:186`) | `aarch64`: `ninvaders`, `dropbear` in `build/tmp/work/aarch64-poky-linux/` (Lab 16) |
| `PACKAGE_EXTRA_ARCHS` / `PACKAGE_ARCHS` | Architectures whose packages fit the machine, by rising priority: `all any noarch ${PACKAGE_EXTRA_ARCHS} ${MACHINE_ARCH}` | `all any noarch aarch64 beagley_custom`: the `build/tmp/deploy/rpm/` directories the rootfs is built from (Lab 16) |
| `TI_COMMON_DEPLOY` | meta-ti common deploy directory for the A53 and R5 builds | why everything lands in `build/deploy-ti/` |
| `${MACHINE}-k3r5` | Not a variable: the name the meta-ti `k3r5` multiconfig looks up | requires `conf/machine/beagley-custom-k3r5.conf` (Lab 6) |

---

## Distro (`conf/distro/beagley-distro.conf`)

| Variable | What it is for | How we use it |
|---|---|---|
| `DISTRO` | Distribution identifier | `beagley-distro`, set **after** `require conf/distro/poky.conf` so it is not overwritten (Lab 9) |
| `DISTRO_NAME` / `DISTRO_VERSION` | Human-readable name and version (`/etc/os-release`) | `BeagleY-AI Custom Lab Distribution`, `1.0` |
| `DISTRO_FEATURES` | Software features of the distribution | `:append = " pam"` |
| `INIT_MANAGER` | Init system | `systemd`; also adds `systemd usrmerge` to `DISTRO_FEATURES` |
| `VIRTUAL-RUNTIME_<name>` | Distro choice of the package that fills a runtime role; packagegroups and recipes list the variable, not the package (defaults in poky `default-providers.inc`) | `VIRTUAL-RUNTIME_base-utils-syslog = ""`: no syslog daemon; the default `busybox-syslog` took `/dev/log` away from journald (Lab 17) |

---

## Image (`recipes-core/images/beagley-ai-image.bb`)

| Variable | What it is for | How we use it |
|---|---|---|
| `IMAGE_INSTALL` | Packages installed into the rootfs | `:append` with `dropbear`, `openssh-sftp-server`, `kernel-modules`, `ninvaders`, `usb-gadget-network` (Lab 13), `lcd1602-marquee` (Lab 16: the meta-package that pulls our module; `kernel-modules` pulls only the kernel recipe's modules), `power-watcher` (Lab 18); `cc33xx-fw`, `iw`, `iwd`, `wlan-mac`, `wlan-client`, `iperf3` (Lab 20) |
| `IMAGE_FEATURES` | Named feature sets of the image | `debug-tweaks`: root login without a password |
| `IMAGE_OVERHEAD_FACTOR` | Multiplier for the rootfs size when the ext4 image/partition is created | Poky default; a smaller rootfs gives a smaller partition (Lab 11) |
| `REPRODUCIBLE_TIMESTAMP_ROOTFS` | Fixed modification time of all rootfs files for reproducible images (`??= "1520598896"`, 2018-03-09, `bitbake.conf:688`) | in the TI Edge AI image every file newer than 2018-03-09 was changed after the Yocto build (Lab 19) |

---

## Recipe metadata

| Variable | What it is for | How we use it |
|---|---|---|
| `PN` / `PV` | Package name and version, taken from the file name `<PN>_<PV>.bb` | `ninvaders` / `0.1.1`; `${PV}` in the nInvaders `SRC_URI` |
| `BPN` | `PN` without prefixes and suffixes like `-native` | `linux-bb.org`; part of the devtool build directory `${WORKDIR}/${BPN}-${PV}` (Lab 12); `${includedir}/${BPN}/Module.symvers` of `lcd1602-marquee` (Lab 16) |
| `SUMMARY` / `DESCRIPTION` | Short and long description | all our recipes and the kernel bbappend |
| `HOMEPAGE` | Project URL | nInvaders |
| `SECTION` | Software category | `console/games` |
| `LICENSE` | SPDX license identifier | `GPL-2.0-only` (nInvaders, `lcd1602-marquee`: `MODULE_LICENSE("GPL")` means GPL v2), `MIT` (image, `extlinux-conf`, `usb-gadget-network`) |
| `LIC_FILES_CHKSUM` | File with the license text and its MD5; detects license changes; `beginline=` / `endline=` checksum only those lines | `nInvaders.c;md5=...`; `${COMMON_LICENSE_DIR}/MIT` for our own files; `lcd1602-marquee.c;beginline=1;endline=1` — only the SPDX line, so code edits keep the checksum (Lab 16) |
| `COMMON_LICENSE_DIR` | Directory with the standard license texts in Poky | MIT license checksum in `extlinux-conf` and `usb-gadget-network` |
| `LICENSE_FLAGS` | Marks a recipe with a restricted license (for example `commercial`); the build stops unless the flag is in `LICENSE_FLAGS_ACCEPTED` (`base.bbclass:531`) | not set in meta-ti `cc33xx-fw` (`TI-TSPA`), so it builds without accepting anything (Lab 20) |
| `COMPATIBLE_MACHINE` | Regex of machines the recipe may be built for; others skip it | `beagley-custom` in `beagley-overlays`: `devicetree.bbclass` defaults to `"^$"`, no machine (Lab 15) |
| `PROVIDES` | Extra names the recipe can be requested by | `devicetree.bbclass` adds `virtual/dtb` to `beagley-overlays` (Lab 15) |

---

## Sources and file lookup

| Variable | What it is for | How we use it |
|---|---|---|
| `SRC_URI` | What to fetch: archives, git, local `file://` | nInvaders tarball; `file://extlinux.conf`; `file://enable-extra-options.cfg` and `file://disable-unused.cfg` via `:append`; the `tps65219` kernel patch added by `devtool finish` (Lab 12); the script, unit and `.network` files of `usb-gadget-network` (Lab 13); `file://uEnv.txt` in `extlinux-conf` and the U-Boot fragment `file://net-fast-arp.cfg` (Lab 14); `file://lcd1602-marquee`, a whole directory, unpacked to `${WORKDIR}/lcd1602-marquee` (Lab 16); two more kernel patches from `devtool finish`, `sa2ul` and `cc33xx` (Lab 20) |
| `SRC_URI[sha256sum]` | Checksum of a downloaded archive | nInvaders tarball |
| `SOURCEFORGE_MIRROR` | Base URL of the SourceForge downloads | nInvaders `SRC_URI` |
| `MIRRORS` | Mirrors tried **after** the original `SRC_URI` fails (`regex replacement` pairs); `PREMIRRORS` are tried before it | `meta-ti-bsp` maps `git://git.ti.com/...` to `github.com/TexasInstruments/BASENAME` (`layer.conf:40–42`); works only for repositories TI mirrors there, not for `cc33xx-fw` or `meta-edgeai` (Lab 19) |
| `THISDIR` | Directory of the file being parsed | `${THISDIR}/files` in the bbappends |
| `FILESEXTRAPATHS` | Extra directories to search for `file://` entries | `:prepend := "${THISDIR}/files:"` in the kernel, `base-files`, U-Boot (Lab 14) and `systemd-conf` (Lab 17) bbappends |
| `FILESPATH` | Final search list for `file://`, built from `FILESEXTRAPATHS` and `FILESOVERRIDES` | explains why our files win over the originals (Lab 5); `devtool modify` prepends `workspace/sources/<recipe>/oe-local-files`, so the fragment copies there are used instead of the layer ones (Lab 12) |
| `FILESOVERRIDES` | Override names tried as subdirectories (`files/<override>/`) | `files/beagley-distro/motd` (distro), `files/beagley-custom/fstab` (machine) |

---

## Work directories

| Variable | What it is for | How we use it |
|---|---|---|
| `WORKDIR` | Work directory of a recipe in `tmp/work/` | where `file://` sources are unpacked; source of `extlinux.conf` in `do_deploy`; kernel fragments as `${WORKDIR}/*.cfg` in `KERNEL_CONFIG_FRAGMENTS` |
| `S` | Unpacked source directory | `${WORKDIR}` for `extlinux-conf`, `usb-gadget-network` and `beagley-overlays` (set by `devicetree.bbclass`); `ninvaders-0.1.1/` for nInvaders; `${WORKDIR}/lcd1602-marquee` (Lab 16: a `file://` directory inside `S` makes `devtool finish` copy the edited file back as well as write a patch) |
| `RECIPE_SYSROOT_NATIVE` | Sysroot with the host (`-native`) tools of a recipe | the `wic-tools` one is passed to `wic ls -n` / `wic cp -n` (Lab 15) |
| `B` | Build directory (objects) | kernel `.config` in `build/` (Lab 5); `${WORKDIR}/${BPN}-${PV}` while the kernel is in the devtool workspace (Lab 12) |
| `EXTERNALSRC` | `externalsrc.bbclass`: build the recipe from a local source tree instead of fetching | set by `devtool modify` in `workspace/appends/linux-bb.org_%.bbappend` to `workspace/sources/linux-bb.org` (Lab 12) |
| `D` | Install destination, packaged afterwards (`image/` in `WORKDIR`) | `${D}${bindir}` in nInvaders and `usb-gadget-network` `do_install`; `MODLIB=${D}${nonarch_base_libdir}/modules/${KERNEL_VERSION}` in `module.bbclass` (Lab 16); `devtool deploy-target` copies it to the board |
| `nonarch_base_libdir` | `/lib`, or `/usr/lib` with `usrmerge` | modules go to `/usr/lib/modules/6.12.57-beagley-ti/` (Lab 16); `cc33xx-fw` installs to `${nonarch_base_libdir}/firmware/ti-connectivity/` (Lab 20) |
| `sysconfdir` | `/etc` | `${sysconfdir}/iwd/main.conf` from `wlan-client` (Lab 20) |
| `includedir` | `/usr/include` | `module.bbclass` installs our `Module.symvers` to `${includedir}/${BPN}/` (`-dev` package, Lab 16) |
| `bindir` | `/usr/bin` | install path of `ninvaders` and `usb-gadget-network` |
| `systemd_system_unitdir` | `/usr/lib/systemd/system`, where packages install systemd units | `usb-gadget-network.service` (Lab 13) |
| `systemd_unitdir` | `/usr/lib/systemd` | `${systemd_unitdir}/network/70-usb-gadget.network`: networkd configuration shipped by a package (Lab 13); `${systemd_unitdir}/journald.conf.d/10-beagley.conf` from the `systemd-conf` bbappend (Lab 17); `${systemd_unitdir}/network/80-wlan0.network` from `wlan-client` (Lab 20) |
| `ROOT_HOME` | Home directory of root in the image: `/home/root` (`bitbake.conf:87`), `/root` with systemd (`init-manager-systemd.inc:9`) | `${D}${ROOT_HOME}/scripts/power-watcher` → `/root/scripts/power-watcher` (Lab 18); `/root/scripts/wlan-mac` (Lab 20) |
| `DEPLOYDIR` | Output directory of `do_deploy`, copied to `DEPLOY_DIR_IMAGE` | `extlinux-conf` deploys `extlinux.conf` and `uEnv.txt` (Lab 14) there |
| `DEPLOY_DIR_IMAGE` | Where images, bootloaders, kernel and DTBs are deployed | `build/deploy-ti/images/beagley-custom/`; wic builds the FAT partition from it |

---

## Compiling and packaging

| Variable | What it is for | How we use it |
|---|---|---|
| `DEPENDS` | Build-time dependencies (headers and libraries in `recipe-sysroot`) | `ncurses` for nInvaders |
| `CC` | Cross compiler with sysroot and machine flags | passed to the nInvaders Makefile; `$CC` from the SDK (Lab 8) |
| `CFLAGS` / `LDFLAGS` | Compiler and linker flags | `CFLAGS:append = " -std=gnu17 -fcommon"` fixes old C code |
| `EXTRA_OEMAKE` | Extra arguments for `make` in `oe_runmake` | overrides the hard-coded `CC=gcc` and `CFLAGS` of the nInvaders Makefile; `module.bbclass` adds `KERNEL_SRC=${STAGING_KERNEL_DIR}` (Lab 16) |
| `PACKAGE_ARCH` | Architecture of the produced package: which devices it is valid for and who may share it from sstate (`all`, `TUNE_PKGARCH`, `MACHINE_ARCH`) | `${MACHINE_ARCH}` for `extlinux-conf` (board-specific file); set by `module-base.bbclass:27` for kernel modules: a module fits one machine's kernel (Lab 16); `all` from `inherit allarch` for the `power-watcher` shell script, shown as `noarch` in the rpm manifest (Lab 18) |
| `RPROVIDES` | Extra runtime names a package answers to | `kernel-module-lcd1602-marquee` added by `kernel-module-split.bbclass` to the versioned module package; not written in our recipe (Lab 16) |
| `RDEPENDS` | Runtime dependencies of a package; the automatic ones come from `DT_NEEDED` of the ELF files, so a `dlopen()` must be listed by hand | the empty meta-package `lcd1602-marquee` `RDEPENDS` on `kernel-module-lcd1602-marquee-6.12.57-beagley-ti` (Lab 16); `wlan-client` on `iwd`, `wlan-mac` on `cc33xx-fw`, and `+= "libgcc"` in our `iperf3_%.bbappend` because glibc `dlopen()`s `libgcc_s.so.1` for `pthread_cancel()` (Lab 20) |
| `RRECOMMENDS` | Weak runtime dependencies: installed if available, skipped without an error if empty or excluded | `packagegroup-core-boot` recommends `${VIRTUAL-RUNTIME_base-utils-syslog}`; checked with `bitbake -e` after emptying the variable (Lab 17) |
| `FILES` | Which installed files go into which package; a file in `${D}` that no package takes fails QA with `installed-vs-shipped` | `FILES:${PN} += "${systemd_unitdir}/network"` in `usb-gadget-network` (Lab 13); `FILES:${PN} = "${ROOT_HOME}/scripts/power-watcher"` (Lab 18: the home of root is in no default `FILES`); `${sysconfdir}/iwd` in `wlan-client`, `${nonarch_base_libdir}/firmware/ti-connectivity/*` in meta-ti `cc33xx-fw` (the default `FILES:${PN}` has no firmware directory) (Lab 20) |
| `PACKAGES` | Packages a recipe splits `${D}` into, in this order; a file goes to the first one whose `FILES` matches (`bitbake.conf:327`: `${PN}-src -dbg -staticdev -dev -doc -locale ${PACKAGE_BEFORE_PN} ${PN}`) | not changed by us; `cc33xx-fw` gives `cc33xx-fw` with the three files and empty `-dev` / `-dbg` rpms (`ALLOW_EMPTY`) (Lab 20) |
| `CONFFILES` | Files of a package that the package manager treats as configuration: an update keeps local changes | `${sysconfdir}/iwd/main.conf` in `wlan-client` (Lab 20) |

---

## Tasks, classes and task flags

| Name | What it is for | How we use it |
|---|---|---|
| `do_compile` / `do_install` | Build, then install into `${D}` (→ package → rootfs) | nInvaders `do_install` |
| `do_deploy` (`inherit deploy`) | Put files into `DEPLOY_DIR_IMAGE`, outside the rootfs | `extlinux-conf`: file goes to the FAT partition, not to the rootfs |
| `inherit systemd` | `systemd.bbclass`: packages the units listed in `SYSTEMD_SERVICE` and enables them in the rootfs | `usb-gadget-network` (Lab 13) |
| `SYSTEMD_SERVICE` | Units of a package handled by `systemd.bbclass` | `SYSTEMD_SERVICE:${PN} = "usb-gadget-network.service"` |
| `SYSTEMD_AUTO_ENABLE` | `enable` (default) or `disable`: whether `systemctl enable` runs for the units at `do_rootfs` | `enable`: creates the symlink in `usb-gadget.target.wants/` from `WantedBy=` |
| `inherit allarch` | `allarch.bbclass`: the recipe produces architecture-independent packages (`PACKAGE_ARCH = "all"`), built once for every machine | `power-watcher`: a shell script (Lab 18); `wlan-mac` (Lab 20) |
| `do_rootfs` | Image task that installs the packages into the rootfs and runs their offline post-install steps | `systemctl enable` of our unit runs here; `bitbake <recipe>` alone does not update the rootfs tarball (Lab 13) |
| `addtask` | Add a task to the task graph | `addtask deploy after do_compile before do_build` |
| `do_image_wic[depends]` | Extra dependency of the wic image task | `+= "extlinux-conf:do_deploy beagley-overlays:do_deploy"`: neither is an image package; without it the recipe is not built and the `IMAGE_BOOT_FILES` glob silently matches nothing (Lab 15) |
| `inherit devicetree` | `devicetree.bbclass`: preprocess `.dts`/`.dtso` with `cpp`, compile with `dtc`, deploy to `${DEPLOY_DIR_IMAGE}/devicetree/` | `beagley-overlays` (Lab 15) |
| `do_configure` (kernel) | Creates the kernel `.config` | for `linux-bb.org` the meta-ti version in `setup-defconfig.inc`: defconfig + `merge_config.sh -m`; `bitbake -c configure [-f] virtual/kernel` checks fragments in seconds (Lab 11) |
| `do_menuconfig` / `do_diffconfig` | Interactive Kconfig menu / write the changes since `menuconfig` to `${WORKDIR}/fragment.cfg` (`cml1.bbclass`) | needs a tmux shell in the container; source of exact option names for a fragment (Lab 11) |

---

## Kernel

| Name | What it is for | How we use it |
|---|---|---|
| `KERNEL_CONFIG_FRAGMENTS` | meta-ti list of `.cfg` fragments merged into `.config` by `merge_config.sh` (`setup-defconfig.inc`); `SRC_URI` alone only fetches them | `${WORKDIR}/enable-extra-options.cfg` and `${WORKDIR}/disable-unused.cfg` (Lab 11) |
| `KERNEL_LOCALVERSION` | Suffix passed to the kernel build, added after `CONFIG_LOCALVERSION` | `-ti` from `setup-defconfig.inc`; gives `6.12.57-beagley-ti`; exported as `LOCALVERSION`, so a devtool build gets no `+` and the rootfs modules still load (Lab 12) |
| `SOURCE_DATE_EPOCH` | Fixed timestamp for reproducible builds, from the source (git commit date) | becomes the kernel `KBUILD_BUILD_TIMESTAMP` shown in `/proc/version`; computed once per devtool workspace, so it is not a build time (Lab 12); this is why `uname -v` cannot tell two kernel builds apart (Lab 14) |
| `CONFIG_PREEMPT_RT` / `CONFIG_PREEMPT` | Fully preemptible real-time kernel / low-latency desktop preemption | `PREEMPT_RT=y` from `bb.org_defconfig`; with RT the atomic power-off I2C write failed, with `PREEMPT` it worked (Lab 12) |
| `CONFIG_I2C_CHARDEV` | `/dev/i2c-*` for user space | in `enable-extra-options.cfg`; also enabled by `bb.org_defconfig` |
| `CONFIG_DYNAMIC_DEBUG` | Runtime-switchable kernel debug messages | in `enable-extra-options.cfg`; also enabled by `bb.org_defconfig` |
| `CONFIG_LOCALVERSION` | String appended to the kernel release (`uname -r`, `/lib/modules/<release>`) | `-beagley` in `enable-extra-options.cfg`: proves the fragment is applied (Lab 11) |
| `CONFIG_IKCONFIG_PROC` | Kernel configuration readable at `/proc/config.gz` | from `bb.org_defconfig`; checks the configuration on the board |
| `CONFIG_DEFAULT_HOSTNAME` | Hostname the kernel uses before user space sets one | temporary `"lab14-tftp"` marker in a fragment to tell the TFTP kernel from the SD one in `/proc/config.gz`, then removed (Lab 14) |
| `CONFIG_MEDIA_SUPPORT_FILTER` | Makes the `MEDIA_*_SUPPORT` options selectable; without it they are forced on | `=y` in `disable-unused.cfg` to drop TV, radio and SDR (Lab 11) |
| `# CONFIG_X is not set` | Fragment syntax that disables an option; `CONFIG_X=n` is read the same way, but this is the form kconfig writes | 101 lines in `disable-unused.cfg`; a line for an option without a prompt is dropped silently (Lab 11); a malformed line silently becomes a comment (Lab 13) |
| `CONFIG_DUMMY` | Dummy network driver; built in, it creates `dummy0` at boot | `=y` in `bb.org_defconfig`, off in `disable-unused.cfg` (Lab 13) |
| `CONFIG_USB_DWC3_DUAL_ROLE`, `CONFIG_USB_ROLE_SWITCH` | DWC3 host and device support, USB role switch class | from `bb.org_defconfig`; with `usb-role-switch` in the DTS the USB-C port starts in the `device` role (Lab 13) |
| `CONFIG_ROOT_NFS`, `CONFIG_IP_PNP` | Root filesystem over NFS, kernel IP configuration | built in; needed for NFS root (Lab 2, the `nfs` label of Lab 13) |
| `CONFIG_VFAT_FS` | FAT filesystem | built in; mounts `/boot/firmware` (Lab 10) |
| `CONFIG_CPUFREQ_DT` / `CONFIG_CPUFREQ_DT_PLATDEV` | Generic cpufreq driver for CPUs with an OPP table in the DT / creates its device when CPU 0 has `operating-points-v2` | `=m` / `=y` in our kernel (not set by our fragments); bound by our cpufreq overlay, `ti,j722s` is in no TI list (Lab 18) |
| `CONFIG_CPU_FREQ_DEFAULT_GOV_PERFORMANCE` | Default cpufreq governor (a Kconfig `choice`; `cpufreq.default_governor=` overrides it at boot) | kept: `performance` won over `schedutil` on our RT kernel (Lab 18) |
| `CONFIG_CPU_FREQ_THERMAL` / `CONFIG_THERMAL_EMULATION` | CPUs as a cooling device (`cpufreq-cpuN`) / writable `emul_temp` in a thermal zone | both `=y`; passive trip at 95 °C tested with fake temperatures (Lab 18) |
| `CONFIG_CC33XX` / `CONFIG_CC33XX_SDIO` | TI CC33xx Wi-Fi driver / its SDIO transport | both `=m` from `bb.org_defconfig`; firmware from meta-ti `cc33xx-fw`, our patch for RX aggregation (Lab 20) |
| `CONFIG_EXTRA_FIRMWARE` | Firmware files built into `Image`; `request_firmware()` finds them before `/lib/firmware` | `regulatory.db regulatory.db.p7s cadence/mhdp8546.bin` from `bb.org_defconfig`: the image needs no `wireless-regdb-static` (Lab 20) |
| `CONFIG_NL80211_TESTMODE` | nl80211 command for factory calibration tools ("Say N") | not set: `cc33calibrator` cannot work, `testmode.o` of `cc33xx` is not built (Lab 20) |
| `CONFIG_CRYPTO_DEV_SA2UL` | TI SA2UL crypto accelerator; its `sha*-sa2ul` have priority 400, over 200 of `sha*-ce` | `=y`; freeing an unused tfm oopsed the kernel (`iwd` over `AF_ALG`), fixed by our `sa2ul` patch (Lab 20) |
| `CONFIG_CRYPTO_MANAGER_DISABLE_TESTS` | Skip the crypto self-tests at algorithm registration | `=y`: no tfm is created at boot, so the SA2UL bug showed up only with `iwd` (Lab 20) |

---

## Kernel modules (Lab 16)

| Name | What it is for | How we use it |
|---|---|---|
| `inherit module` | `module.bbclass`: builds an out-of-tree module with kbuild (`make` → default target, `do_install` → `modules_install`) and splits it into `kernel-module-*` packages | `lcd1602-marquee`; example in `poky/meta-skeleton/recipes-kernel/hello-mod/` |
| `STAGING_KERNEL_DIR` | Shared kernel sources, `tmp/work-shared/<machine>/kernel-source` | passed as `KERNEL_SRC` to our `Makefile` |
| `STAGING_KERNEL_BUILDDIR` | Shared kernel build tree, `tmp/work-shared/<machine>/kernel-build-artifacts`: `.config`, `include/generated/`, `Module.symvers`, `kernel-abiversion` | passed as `O=`; filled by the kernel `do_shared_workdir`, which has no sstate, so the first module build recompiles the kernel |
| `KERNEL_SRC` | Not a BitBake variable: the `make` variable our module `Makefile` reads the kernel tree from | `KERNEL_SRC ?= /lib/modules/$(shell uname -r)/build` keeps the Makefile working on the board |
| `KERNEL_VERSION` | Kernel release of the image, read from `kernel-abiversion` (`module-base.bbclass`) | `6.12.57-beagley-ti`, the same as `uname -r`; in `MODLIB` and in the module package name |
| `KERNEL_MODULE_PACKAGE_SUFFIX` | Suffix of module package names, default `-${KERNEL_VERSION}` | `kernel-module-lcd1602-marquee-6.12.57-beagley-ti` |
| `KERNEL_MODULE_PROVIDE_VIRTUAL` | `1` (default): each module package also `RPROVIDES` its name without the suffix | lets the image ask for `kernel-module-lcd1602-marquee` without the kernel version |
| `updates/` (`INSTALL_MOD_DIR`) | Directory of external modules under `/lib/modules/<release>/`; `depmod` searches it first | `updates/lcd1602-marquee.ko.xz` |
| `MODULE_DEVICE_TABLE(of, ...)` | Puts the `compatible` strings into the module as `alias of:N*T*C<compatible>`; `depmod` copies them to `modules.alias` at `do_rootfs` | udev's `kmod load` finds `lcd1602_marquee` by the device `MODALIAS` |
| `CONFIG_MODULE_COMPRESS_XZ` / `CONFIG_MODULE_COMPRESS_ALL` | `modules_install` compresses every module | all modules of our image, ours too, are `.ko.xz` |
| `CONFIG_MODVERSIONS` | Stores and checks a CRC per exported symbol | not set: CRCs are `0x00000000`, a module is matched to the kernel by `vermagic` only |

---

## Device Tree overlays (Lab 15)

| Name | What it is for | How we use it |
|---|---|---|
| `KERNEL_INCLUDE` | `devicetree.bbclass`: kernel include paths for `cpp` and `dtc` (`#include <dt-bindings/...>`); non-empty adds a dependency on `virtual/kernel:do_configure` | default in `beagley-overlays`; why its first build re-ran the kernel unpack and configure; `#include <dt-bindings/thermal/thermal.h>` for `THERMAL_NO_LIMIT` in the cpufreq overlay (Lab 18) |
| `DTC_FLAGS` / `DTC_OFLAGS` | `devicetree.bbclass` flags of `dtc`: common / overlays only (`DTC_BFLAGS` for full DTBs) | defaults: `-R 8 -b 0` and `-p 0 -@ -H epapr` |
| `DT_FILES` | `devicetree.bbclass`: which sources to build; empty = every `.dts` and every `/plugin/` file in `DT_FILES_PATH` (`${S}`) | not set: both `.dtso` are built |
| `/plugin/;` | Marks a DT source as an overlay; `dtc` generates `__fixups__` | both overlays; `devicetree.bbclass` detects overlays by this line |
| `&label { }` / `&{/path} { }` | Short overlay syntax: a fragment with `target` + `__fixups__` / with `target-path` | `&mcu_i2c0` (LCD1602), `&{/leds}`, `&{/chosen}` |
| `__symbols__` | Label → path table, generated by `dtc -@` | resolves `&mcu_i2c0`; the overlay's own label `lcd1602` is added to it at apply time |
| `__fixups__` | Where to write the phandle of each external label (`<node>:<property>:<offset>`) | `mcu_i2c0 = "/fragment@1:target:0"`; `cpu0`…`cpu3` in `cooling-device` of the cpufreq overlay: a phandle inside a value needs a label, a path works only as a target (Lab 18) |
| `/chosen/overlays` + `__TIMESTAMP__` | BeagleBoard.org convention: each overlay adds a property named after itself, valued with the source file mtime (`cpp` macro) | markers `k3-am67a-beagley-ai-*.layer`, seen in `/proc/device-tree/chosen/overlays/` |
| `linux,default-trigger` | Initial trigger of an LED | `mmc1` for `led-0` (`PWR`), `activity` for `led-1` (`ACT`) |
| `label` / `function` / `color` (LEDs) | Name of an LED in `/sys/class/leds/`: `label` wins, else `<color>:<function>` | `PWR` / `ACT` from `k3-am67a-beagley-ai-pinmux.dtsi` |
| `#address-cells` / `#size-cells` | Cells of the children's `reg`; `dtc` cannot see the parent of an overlay node and assumes 2 / 1 | repeated as `1` / `0` under `&mcu_i2c0` |
| `status` | `"okay"` (default when absent) / `"disabled"` | not set on the new `lcd1602@27` node |
| `operating-points-v2` / `opp-table` | OPP table of a CPU: `opp-hz`, `clock-latency-ns`; `opp-shared` = one policy for all CPUs that point to it; `opp-suspend` = frequency for system suspend | `a53_opp_table` 200 MHz … 1.4 GHz in `k3-am67a-beagley-ai-cpufreq.dtso`, without `opp-supported-hw` (Lab 18) |
| `#cooling-cells` | Makes a node a cooling device; the two cells of a reference are its min and max state | `<2>` on `cpu@0`…`cpu@3` (Lab 18) |
| `trips` / `cooling-maps` | Trip points of a thermal zone (`temperature`, `hysteresis`, `type`: `active`, `passive`, `critical`) and which cooling devices serve them (`trip`, `cooling-device = <&dev min max>`, `THERMAL_NO_LIMIT`) | `trip-passive` 95 °C / 2 °C and `map-cpu` added to `main0-thermal` (Lab 18) |

---

## U-Boot configuration (Lab 14)

| Name | What it is for | How we use it |
|---|---|---|
| `*.cfg` in the U-Boot `SRC_URI` | Kconfig fragments merged into the U-Boot `.config` by `u-boot-configure.inc` (`merge_config.sh -m`); no separate list variable, rejected values are dropped silently | `net-fast-arp.cfg` from `recipes-bsp/u-boot/u-boot-bb.org_%.bbappend`; check `build/.config` of `u-boot-bb.org` |
| `CONFIG_ARP_TIMEOUT` / `CONFIG_NET_RETRY_COUNT` | Wait before an ARP request is repeated (ms) / number of tries | `5000` / `5` by default; `500` / `20` in `net-fast-arp.cfg`: the first ARP after link-up is lost, so each network file cost 5 s |
| `CONFIG_ENV_IS_NOWHERE` | No storage for the environment: every boot uses the compiled-in default, `saveenv` cannot save | default of `u-boot-bb.org`; why we keep `netboot` in `uEnv.txt` |
| `CONFIG_TFTP_BLOCKSIZE` / `CONFIG_TFTP_WINDOWSIZE` | TFTP data block size / blocks sent before waiting for an ACK | `1468` (fits a 1500-byte MTU) / `1`: one ACK per block, ~10 MB/s on our link |

---

## kas (`kas-project.yml`)

| Key | What it is for | How we use it |
|---|---|---|
| `header.version` | kas configuration format version | `14` |
| `machine` / `distro` | Become `MACHINE` / `DISTRO` in the generated `local.conf` | `beagley-custom` / `beagley-distro` |
| `target` | Default BitBake target | `beagley-ai-image` |
| `repos` | Layer repositories; an entry without `url` is this repository | `poky`, `meta-openembedded`, `meta-arm`, `meta-ti` |
| `url` / `refspec` / `layers` | Where to clone, which branch, which layers to add to `BBLAYERS` | all `scarthgap`; commits pinned in `kas-project.lock.yml`; `meta-ti-extras` added to the `meta-ti` layers without a new repository (Lab 20) |

---

## U-Boot environment, extlinux and PXE (Labs 10, 14)

| Name | What it is for | How we use it |
|---|---|---|
| `bootcmd` | Command run when autoboot is not stopped | default: `run envboot; bootflow scan -lb` (plus LED commands) |
| `envboot` / `uenvcmd` | `envboot` imports `uEnv.txt` from the FAT partition before `bootflow scan` and runs `uenvcmd` if set | our `uEnv.txt` defines only `netboot`, so the normal boot is unchanged; `run envboot` by hand after stopping autoboot (Lab 14) |
| `netboot` | Our own command in `uEnv.txt`, not a U-Boot variable | `setenv ipaddr ...; setenv serverip ...; pxe get && pxe boot` (Lab 14) |
| `boot_targets` | Boot devices scanned by `bootflow scan` | `mmc1` (SD card); `ethernet` to scan the network (Lab 14) |
| `bootmeths` | Boot methods tried on each partition, in order | `script extlinux efi pxe`; while it is set, `bootflow scan <label>` fails silently, `setenv bootmeths` deletes the order (Lab 14) |
| `fdtfile` | Default DTB name | `ti/k3-am67a-beagley-ai.dtb` |
| `kernel_addr_r` / `fdt_addr_r` / `fdtoverlay_addr_r` | RAM load addresses for kernel, DTB and overlays | used by extlinux; and by `load` / `tftp` + `booti` for a manual boot (Lab 14) |
| `pxefile_addr_r` | RAM address for the PXE menu file | `0x80100000`, used by `pxe get` (Lab 14) |
| `bootargs` | Kernel command line passed by `booti` (written to `/chosen/bootargs`) | set by hand for a manual SD or NFS boot (Lab 14) |
| `ipaddr` / `serverip` | Board IP / TFTP server IP | `10.42.0.100` / `10.42.0.1`, set by hand or by `dhcp` (Lab 14) |
| `autoload` | Whether `dhcp` also downloads the boot file by TFTP | `no` before `dhcp` (Lab 14) |
| `bootfile` | Boot file name; its directory is the base for relative PXE menu paths | not set: menu paths start at the TFTP root, `pxe get` prints `Config file '<NULL>' found` (Lab 14) |
| `MENU TITLE` | Enables the interactive boot menu | `BeagleY-AI boot menu`; `BeagleY-AI network boot (TFTP + NFS)` in the PXE menu (Lab 14) |
| `TIMEOUT` / `DEFAULT` | Menu timeout (tenths of a second) / default label | `30` / `beagley`; PXE menu `50` / `tftp-nfs-beagley` (Lab 18); a `DEFAULT` that names no label prints `Missing default:` and the first label boots by chance |
| `LABEL` / `MENU LABEL` | Boot entry and its menu text | `beagley`, `safe`, `nfs` (Lab 13); `tftp-nfs-beagley`, `tftp-nfs-safe` in the PXE menu (Lab 18) |
| `KERNEL` / `FDT` / `APPEND` | Kernel, DTB and kernel command line | `../Image`, `../dtb/ti/k3-am67a-beagley-ai.dtb`, `root=/dev/mmcblk1p2 ...`; `beagley/Image` relative to the TFTP root in the PXE menu (Lab 14) |
| `FDTOVERLAYS` | Space-separated `.dtbo` list applied to the DTB | label `beagley`: our overlays from `../dtb/beagley-overlays/` (`leds-monitor`, `lcd1602`, Lab 15; `cpufreq`, Lab 18), kernel overlays from `../dtb/overlays/`; PXE `tftp-nfs-beagley`: the same three from `beagley/devicetree/` (Lab 18) |
| `root=/dev/nfs`, `nfsroot=`, `ip=` | Kernel command line for an NFS root: server and path, static IP (`<client>:<server>:<gw>:<mask>:<host>:<dev>:off`) | `APPEND` of the `nfs` label; the `<server>` field is empty because `systemd-network-generator` reads it as `<peer>` (Lab 13) |

---

## systemd units and networkd (Lab 13)

| Name | What it is for | How we use it |
|---|---|---|
| `Type=oneshot` + `RemainAfterExit=yes` | The service runs a command once and is then shown as `active (exited)`, so `ExecStop=` runs on stop | `usb-gadget-network.service`: create the gadget at start, remove it at stop |
| `[Install] WantedBy=` | Target that pulls the unit in when it is enabled (symlink in `<target>.wants/`) | `usb-gadget.target` |
| `usb-gadget.target` | systemd target started by udev when a UDC appears (`99-systemd.rules`) | starts our gadget service at boot |
| `[Match] Name=` | Which interfaces a `.network` file applies to | `usb0` in `70-usb-gadget.network`; `wlan0` in `80-wlan0.network` (Lab 20: works only while `iwd` keeps the driver's interface, see `DefaultInterface`) |
| `RequiredForOnline=` | Whether the link counts for `network-online.target` | `no` for `usb0`: the host cable is optional; `no` for `wlan0` (Lab 20) |
| `RouteMetric=` (`[DHCP]`) | Metric of the routes from DHCP; the lower one wins | `20` for `wlan0`: the default route stays on `eth0` (10, or 0 for the kernel `ip=` route with NFS root) (Lab 20) |
| `[DriverQuirks] DefaultInterface=` (`/etc/iwd/main.conf`) | Drivers (glob list) whose default interface `iwd` keeps instead of deleting it and creating its own | `cc33xx_driver`: the name stays `wlan0` after a driver restart (Lab 20) |
| `DHCPServer=` | Run the networkd DHCP server on the link | `yes` on `usb0`, address `192.168.7.2/24` |
| `EmitRouter=` / `EmitDNS=` (`[DHCPServer]`) | Send a default router / DNS server to the clients (both default to `yes`) | `no`: the host must not route its traffic through the board |
| `[DHCPServerStaticLease]` | Fixed address for a client MAC | `02:be:ac:00:00:01` → `192.168.7.1` |
| `KeepConfiguration=` | Keep addresses when networkd stops or reconfigures | not set by us; `yes` by default when `/` is on NFS, so the generated `70-eth0.network` is safe |

---

## journald configuration (Lab 17)

| Name | What it is for | How we use it |
|---|---|---|
| `journald.conf.d/*.conf` | Drop-in files of journald, read in name order after `/etc/systemd/journald.conf`; a later file overrides an earlier one | poky `systemd-conf` ships `00-systemd-conf.conf`; our `10-beagley.conf` overrides it |
| `ForwardToSyslog=` | Send a copy of every message to `/run/systemd/journal/syslog` for a syslog daemon | `no`: there is no syslog daemon; with busybox syslogd every forward was lost (`missed`) |
| `Audit=` | Whether journald switches kernel auditing on (`yes`, default) or off at start; does not stop collecting audit records | `no`: there is no `auditd`, the records only reached the UART console |
