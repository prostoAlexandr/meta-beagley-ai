# Yocto glossary

The Yocto / BitBake variables, operators, tasks and classes we use: one line each, what it is for and one example from this repository (or from the vendor layer when we do not set it ourselves). The details and the stories are in the labs.

To see the final value of a variable and where it was set: `bitbake-getvar -r <recipe> VAR`, or `bitbake -e <recipe> | less` and search for `^# \$VAR`. The full reference is the Yocto [Variables Glossary](https://docs.yoctoproject.org/5.0/ref-manual/variables.html).

---

## Core

The variables of almost every recipe and configuration file.

| Name | What it is for | Example |
|---|---|---|
| `MACHINE` | Target board; selects `conf/machine/${MACHINE}.conf` | `machine: beagley-custom` (kas) |
| `DISTRO` | Distribution; selects `conf/distro/${DISTRO}.conf` | `DISTRO = "beagley-distro"` |
| `MACHINE_FEATURES` | Hardware features of the board; recipes react to them | `MACHINE_FEATURES:remove = "efi"` |
| `DISTRO_FEATURES` | Software features of the distribution | `DISTRO_FEATURES:append = " pam"` |
| `PREFERRED_PROVIDER_virtual/kernel` | Which recipe provides the kernel | `PREFERRED_PROVIDER_virtual/kernel ?= "linux-bb.org"` |
| `IMAGE_INSTALL` | Packages installed into the rootfs | `IMAGE_INSTALL:append = " dropbear kernel-modules iwd ..."` |
| `IMAGE_FEATURES` | Named feature sets of the image | `IMAGE_FEATURES += " debug-tweaks"` |
| `IMAGE_FSTYPES` | Output image formats | `IMAGE_FSTYPES += "tar.xz wic"` |
| `IMAGE_BOOT_FILES` | Files copied to the FAT boot partition; `src;dst` renames | `extlinux.conf;extlinux/extlinux.conf` |
| `KERNEL_DEVICETREE` | DTBs and overlays built and deployed with the kernel | meta-beagle: `ti/k3-am67a-beagley-ai.dtb` and 40 `.dtbo` |
| `KERNEL_CONFIG_FRAGMENTS` | meta-ti: `.cfg` fragments merged into the kernel `.config` | `${WORKDIR}/disable-unused.cfg` |
| `PN` / `PV` | Recipe name and version, from `<PN>_<PV>.bb` | `ninvaders-${PV}.tar.gz` in `ninvaders_0.1.1.bb` |
| `SUMMARY` / `DESCRIPTION` | Short / long description of the recipe | `SUMMARY = "Wi-Fi client on wlan0"` |
| `LICENSE` | SPDX license of the recipe | `LICENSE = "GPL-2.0-only"` |
| `LIC_FILES_CHKSUM` | License text and its checksum; detects license changes | `file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade6...` |
| `SRC_URI` | What to fetch: archives, git, local `file://` | `SRC_URI = "file://extlinux.conf file://uEnv.txt"` |
| `SRC_URI[sha256sum]` | Checksum of a downloaded archive | nInvaders tarball |
| `FILESEXTRAPATHS` | Extra directories searched for `file://` | `FILESEXTRAPATHS:prepend := "${THISDIR}/files:"` |
| `WORKDIR` | Work directory of a recipe; `file://` sources are unpacked here | `${WORKDIR}/extlinux.conf` |
| `S` | Source directory | `S = "${WORKDIR}/lcd1602-marquee"` |
| `D` | Install destination, packaged afterwards | `${D}${bindir}/usb-gadget-network` |
| `DEPENDS` | Build-time dependencies | `DEPENDS = "ncurses"` |
| `RDEPENDS` | Runtime dependencies of a package | `RDEPENDS:${PN} += "libgcc"` |
| `FILES` | Which installed files go into which package | `FILES:${PN} += "${systemd_unitdir}/network"` |
| `inherit` | Use a class (`.bbclass`) | `inherit module` |
| `do_install` | Task that installs the built files into `${D}` | `install -Dm 0755 ${S}/wlan-mac ${D}${ROOT_HOME}/scripts/wlan-mac` |
| `DEPLOY_DIR_IMAGE` | Where images, bootloaders, kernel and DTBs are deployed | `build/deploy-ti/images/beagley-custom/` |

---

## Operators and syntax

| Syntax | Meaning | Example |
|---|---|---|
| `=` | Assign; expanded when used | `DISTRO_VERSION = "1.0"` |
| `?=` | Assign only if not set yet | `PREFERRED_PROVIDER_virtual/kernel ?= "linux-bb.org"` |
| `??=` | Weak default; any other assignment wins | poky: `EFI_PROVIDER ??= "grub-efi"` |
| `:=` | Expand immediately, at parse time | `FILESEXTRAPATHS:prepend := "${THISDIR}/files:"` |
| `+=` / `.=` | Append with / without a space, at parse time | `BBPATH .= ":${LAYERDIR}"` |
| `:append` / `:prepend` | Append / prepend after all other assignments; lists need a leading space | `SRC_URI:append = " file://net-fast-arp.cfg"` |
| `:remove` | Remove words from a list, applied last | `MACHINE_FEATURES:remove = "efi"` |
| `VAR:<override>` | Value used only when the override is active (machine, distro, package name) | `SYSTEMD_SERVICE:${PN} = "usb-gadget-network.service"` |
| `VAR[flag]` | A flag of a variable or task | `do_image_wic[depends] += "extlinux-conf:do_deploy"` |
| `${@ ... }` | Inline Python, evaluated on expansion | `BEAGLEY_KERNEL_OVERLAYS = "${@' '.join(...)}"` |
| `require` / `include` | Include a file; `require` fails if it is missing | `require conf/distro/poky.conf` |

---

## Layer configuration

| Name | What it is for | Example |
|---|---|---|
| `LAYERDIR` | Path of the layer being parsed (only in `layer.conf`) | `^${LAYERDIR}/` |
| `BBPATH` | Search path for `conf/` and `classes/` | `BBPATH .= ":${LAYERDIR}"` |
| `BBFILES` | Glob patterns of recipes and appends | `${LAYERDIR}/recipes-*/*/*.bb` |
| `BBFILE_COLLECTIONS` | Internal name of the layer | `BBFILE_COLLECTIONS += "meta-beagley-ai"` |
| `BBFILE_PATTERN_<layer>` | Regex of the recipe files of the layer | `BBFILE_PATTERN_meta-beagley-ai = "^${LAYERDIR}/"` |
| `BBFILE_PRIORITY_<layer>` | Priority when several layers provide the same recipe | `BBFILE_PRIORITY_meta-beagley-ai = "6"` |
| `LAYERDEPENDS_<layer>` | Layers that must be present (checked, never added) | `"core meta-ti-bsp meta-beagle"` |
| `LAYERRECOMMENDS_<layer>` | Layers that should be present; skipped silently if missing | meta-ti-bsp: `openembedded-layer` |
| `LAYERSERIES_COMPAT_<layer>` | Compatible Yocto releases | `LAYERSERIES_COMPAT_meta-beagley-ai = "scarthgap"` |
| `LAYERSERIES_CORENAMES` | Release names of the core layer; `LAYERSERIES_COMPAT_*` are checked against it | poky: `scarthgap` |
| `LAYERVERSION_<layer>` | Version of the layer (optional) | written by `bitbake-layers create-layer` |
| `BBFILES_DYNAMIC` | Recipes added only when another layer is present | meta-ti-bsp: `openembedded-layer:${LAYERDIR}/dynamic-layers/openembedded-layer/...` |
| `LICENSE_PATH` | Extra directories with license texts | meta-ti: its `licenses/` (`TI-TSPA`) |
| `BBLAYERS` | Enabled layers, in `build/conf/bblayers.conf` | generated by kas from `repos` |

---

## Build configuration and kas

| Name | What it is for | Example |
|---|---|---|
| `TOPDIR` | The build directory | `${TOPDIR}/deploy-ti` (meta-ti) |
| `INHERIT` | Classes applied to every recipe | `INHERIT += "rm_work"` (saves disk; not in our build) |
| `EXTRA_IMAGE_FEATURES` | Image features from `local.conf` for every image | `debug-tweaks` |
| `PACKAGE_CLASSES` | Package format | poky default `package_rpm` |
| `header.version` (kas) | kas configuration format | `version: 14` |
| `machine` / `distro` / `target` (kas) | `MACHINE`, `DISTRO` and the default BitBake target | `target: beagley-ai-image` |
| `repos` / `url` / `refspec` / `layers` (kas) | Layer repositories, branch and the layers added to `BBLAYERS` | `refspec: "scarthgap"`; `meta-ti-extras` under `meta-ti` |

---

## Machine

| Name | What it is for | Example |
|---|---|---|
| `BEAGLEY_KERNEL_OVERLAYS` | Ours: `<name>.dtbo;dtb/overlays/<name>.dtbo` for every overlay of `KERNEL_DEVICETREE` | added to `IMAGE_BOOT_FILES` |
| `WKS_FILE` | wic kickstart file: the SD card partitions | k3.inc: `sdimage-2part.wks` without `efi` |
| `MACHINE_ESSENTIAL_EXTRA_RDEPENDS` | Packages every image of the machine must contain | k3.inc: `kernel-image-image` |
| `MACHINE_ARCH` | Machine-specific package architecture | `beagley_custom` |
| `DEFAULTTUNE` | CPU tune: compiler flags and package architecture | k3.inc: `DEFAULTTUNE ?= "aarch64"` |
| `TUNE_PKGARCH` | Package architecture of the tune | `aarch64` |
| `PACKAGE_ARCHS` | Package architectures that fit the machine, by priority | `all any noarch aarch64 beagley_custom` |
| `TI_COMMON_DEPLOY` | meta-ti: deploy directory shared by the A53 and R5 builds | `${TOPDIR}/deploy-ti` |

---

## Distro and image

| Name | What it is for | Example |
|---|---|---|
| `DISTRO_NAME` / `DISTRO_VERSION` | Name and version in `/etc/os-release` | `DISTRO_VERSION = "1.0"` |
| `INIT_MANAGER` | Init system; also sets the matching `DISTRO_FEATURES` | `INIT_MANAGER = "systemd"` |
| `VIRTUAL-RUNTIME_<role>` | Package that fills a runtime role | `VIRTUAL-RUNTIME_base-utils-syslog = ""` |
| `IMAGE_OVERHEAD_FACTOR` | Free space multiplier of the rootfs partition | poky default `1.3` |
| `REPRODUCIBLE_TIMESTAMP_ROOTFS` | Fixed mtime of all rootfs files | poky: `1520598896` (2018-03-09) |

---

## Recipe metadata and sources

| Name | What it is for | Example |
|---|---|---|
| `BPN` | `PN` without prefixes and suffixes like `-native` | `linux-bb.org` |
| `HOMEPAGE` / `SECTION` | Project URL / software category | `SECTION = "console/games"` |
| `COMMON_LICENSE_DIR` | Standard license texts in poky | `${COMMON_LICENSE_DIR}/MIT` |
| `LICENSE_FLAGS` | Restricted license that must be accepted in `LICENSE_FLAGS_ACCEPTED` | not set by meta-ti `cc33xx-fw` |
| `COMPATIBLE_MACHINE` | Machines the recipe may be built for | `COMPATIBLE_MACHINE = "beagley-custom"` |
| `PROVIDES` | Extra names the recipe can be requested by | `devicetree.bbclass`: `virtual/dtb` |
| `THISDIR` | Directory of the file being parsed | `${THISDIR}/files` |
| `FILESPATH` | Final search list for `file://` | built from `FILESEXTRAPATHS` and `FILESOVERRIDES` |
| `FILESOVERRIDES` | Overrides tried as subdirectories of `files/` | `files/beagley-custom/fstab` |
| `SOURCEFORGE_MIRROR` | SourceForge download base URL | `${SOURCEFORGE_MIRROR}/ninvaders/...` |
| `PREMIRRORS` / `MIRRORS` | Mirrors tried before / after the original `SRC_URI` | meta-ti-bsp: `git.ti.com` → `github.com/TexasInstruments` |

---

## Directories and paths

| Name | What it is for | Example |
|---|---|---|
| `B` | Build directory (objects) | kernel: `${WORKDIR}/build` |
| `DEPLOYDIR` | Output of `do_deploy`, copied to `DEPLOY_DIR_IMAGE` | `${DEPLOYDIR}/extlinux.conf` |
| `RECIPE_SYSROOT_NATIVE` | Host tools of a recipe | the `wic-tools` one for `wic ls -n` |
| `EXTERNALSRC` | Build from a local source tree (set by `devtool modify`) | `workspace/sources/linux-bb.org` |
| `bindir` / `sysconfdir` / `includedir` | `/usr/bin` / `/etc` / `/usr/include` | `${D}${sysconfdir}/iwd/main.conf` |
| `nonarch_base_libdir` | `/lib`, or `/usr/lib` with `usrmerge` | `${nonarch_base_libdir}/firmware/` (cc33xx-fw) |
| `systemd_unitdir` / `systemd_system_unitdir` | `/usr/lib/systemd` / `/usr/lib/systemd/system` | `${D}${systemd_system_unitdir}/usb-gadget-network.service` |
| `ROOT_HOME` | Home of root in the image (`/root` with systemd) | `${D}${ROOT_HOME}/scripts/power-watcher` |

---

## Compiling and packaging

| Name | What it is for | Example |
|---|---|---|
| `CC` | Cross compiler with sysroot and flags | `CC="${CC}"` in `EXTRA_OEMAKE` |
| `CFLAGS` / `LDFLAGS` | Compiler / linker flags | `CFLAGS:append = " -std=gnu17 -fcommon"` |
| `EXTRA_OEMAKE` | Extra arguments of `make` in `oe_runmake` | `EXTRA_OEMAKE = 'CC="${CC}" CFLAGS="${CFLAGS}" ...'` |
| `PACKAGE_ARCH` | Architecture of the package (`all`, tune, machine) | `PACKAGE_ARCH = "${MACHINE_ARCH}"` |
| `PACKAGES` | Packages a recipe splits `${D}` into, in order | poky: `${PN}-src ${PN}-dbg ... ${PN}-dev ${PN}-doc ${PN}` |
| `RRECOMMENDS` | Weak runtime dependencies | poky: `packagegroup-core-boot` → `${VIRTUAL-RUNTIME_base-utils-syslog}` |
| `RPROVIDES` | Extra runtime names of a package | `kernel-module-lcd1602-marquee` (added by the class) |
| `CONFFILES` | Configuration files kept on a package update | `CONFFILES:${PN} += "${sysconfdir}/iwd/main.conf"` |

---

## Tasks and classes

| Name | What it is for | Example |
|---|---|---|
| `do_compile` / `do_configure` | Build / configure the sources | kernel `do_configure`: defconfig + `merge_config.sh` |
| `do_deploy` (`inherit deploy`) | Put files into `DEPLOY_DIR_IMAGE`, outside the rootfs | `extlinux-conf` |
| `addtask` | Add a task to the task graph | `addtask deploy after do_compile before do_build` |
| `do_rootfs` | Image task: install packages, enable services | `systemctl enable` of our units runs here |
| `do_image_wic[depends]` | Extra dependency of the wic task | `+= "extlinux-conf:do_deploy beagley-overlays:do_deploy"` |
| `do_menuconfig` / `do_diffconfig` | Kconfig menu / its changes as `fragment.cfg` | `bitbake -c diffconfig virtual/kernel` |
| `inherit systemd` | Package and enable the units of `SYSTEMD_SERVICE` | `usb-gadget-network` |
| `SYSTEMD_SERVICE` / `SYSTEMD_AUTO_ENABLE` | Units of a package / enable them at `do_rootfs` | `SYSTEMD_AUTO_ENABLE:${PN} = "enable"` |
| `inherit allarch` | Architecture-independent package, built once | `power-watcher`, `wlan-mac` |
| `inherit devicetree` | Build `.dts` / `.dtso` with `cpp` + `dtc` | `beagley-overlays` |
| `inherit module` | Build an out-of-tree kernel module | `lcd1602-marquee` |

---

## Kernel, modules and U-Boot

| Name | What it is for | Example |
|---|---|---|
| `KERNEL_LOCALVERSION` | Suffix of the kernel release | meta-ti: `-ti` → `6.12.57-beagley-ti` |
| `SOURCE_DATE_EPOCH` | Fixed timestamp for reproducible builds | the date in the kernel `uname -v` |
| `KERNEL_VERSION` | Kernel release, for module paths and package names | `6.12.57-beagley-ti` |
| `STAGING_KERNEL_DIR` / `STAGING_KERNEL_BUILDDIR` | Shared kernel source / build tree for modules | `tmp/work-shared/beagley-custom/kernel-source` |
| `KERNEL_MODULE_PACKAGE_SUFFIX` | Suffix of module package names | `kernel-module-lcd1602-marquee-6.12.57-beagley-ti` |
| `KERNEL_MODULE_PROVIDE_VIRTUAL` | Module packages also provide the name without the suffix | `kernel-module-lcd1602-marquee` |
| `KERNEL_INCLUDE` | `devicetree.bbclass`: include paths for `dt-bindings` | default in `beagley-overlays` |
| `DTC_FLAGS` / `DTC_OFLAGS` | `devicetree.bbclass`: `dtc` flags / overlay-only flags | default `-p 0 -@ -H epapr` |
| `DT_FILES` | `devicetree.bbclass`: which sources to build (empty = all) | not set |
| `*.cfg` in U-Boot `SRC_URI` | U-Boot Kconfig fragments, merged without a list variable | `SRC_URI:append = " file://net-fast-arp.cfg"` |
