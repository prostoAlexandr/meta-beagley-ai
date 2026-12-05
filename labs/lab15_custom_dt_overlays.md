In this lab we write our own Device Tree overlays, build them with our layer and enable them at boot. Lab 10 enabled ready-made kernel overlays and Lab 14 applied them by hand with `fdt apply`; now the overlays are ours: the board LEDs show SD card and CPU activity, and an LCD1602 display is described on the header I2C bus. We compare path and label references, test the overlays on the host with `fdtoverlay`, build them with `inherit devicetree`, try them over the network and put them, together with all kernel overlays, on the FAT partition of the SD image.

---

# Lab No. 15: Custom Device Tree overlays

### Objectives

1. Compile overlays on the host and read `__fixups__`, `__symbols__`, `target` and `target-path`.
2. Apply overlays on the host with `fdtoverlay` and see the mistakes that `dtc` does not catch.
3. Build the overlays with a recipe of our layer (`inherit devicetree`).
4. Test them over the network, then put them on the FAT partition of the SD image.
5. Put all kernel overlays on the FAT partition too, so any of them is enabled with one line in `extlinux.conf`.

---

### Theoretical introduction

**Overlay format.** A `.dtbo` is a tree of fragments. Each `fragment@N` has a target and an `__overlay__` node that is merged into the target:

| Reference in the source | In the `.dtbo` | Resolved by |
|---|---|---|
| `&{/leds} { ... }` (path) | `target-path = "/leds"` | the path in the base DTB; no `__symbols__` needed |
| `&mcu_i2c0 { ... }` (label) | `target = <0xffffffff>` + `__fixups__ { mcu_i2c0 = "/fragment@1:target:0"; }` | `/__symbols__/mcu_i2c0` of the base DTB → node → its `phandle` written into `target` |

A label exists in the binary only as an entry of `/__symbols__` (label → path), which `dtc -@` generates. The kernel builds our base DTB with `-@` (`DTC_FLAGS := -@` in `arch/arm64/boot/dts/ti/Makefile`). For a `/plugin/` file `dtc` always creates `__fixups__`; `-@` adds `__symbols__` for the overlay's own labels, which U-Boot merges into the base so later overlays can reference them. The short syntax `&label { }` / `&{/path} { }` is sugar: `dtc` generates the same `fragment@N` (numbered in file order) as an explicit `fragment@0 { target = <&label>; __overlay__ { ... }; };`.

**The nodes we change.** One node is built from several files: `k3-am67a-beagley-ai.dts` defines `leds` with `gpios`, `default-state` and the `heartbeat` trigger, and the included `k3-am67a-beagley-ai-pinmux.dtsi` adds `color` and `label`:

| Node | GPIO | `label` (sysfs name) | Default trigger |
|---|---|---|---|
| `/leds/led-0` | `main_gpio0 11`, active low, red | `PWR` | none, `default-state = "off"` |
| `/leds/led-1` | `main_gpio0 12`, green | `ACT` | `heartbeat` |
| `&mcu_i2c0` = `/bus@f0000/bus@4000000/i2c@4900000` | header pins 3/5 | — | Linux `i2c-1` |

`label` wins over `color` / `function` for the sysfs name. `/sys/class/leds/mmc1::` and `mmc2::` are not board LEDs: SDHCI registers one LED class per MMC host, with the trigger `mmcN`; `mmc1` is the SD card.

**`devicetree.bbclass`** (`poky/meta/classes-recipe/`): runs every source through `cpp` (`#include <dt-bindings/...>` from `KERNEL_INCLUDE`, macros such as `__TIMESTAMP__`), detects an overlay by a line `/plugin/;`, compiles it with `DTC_FLAGS` + `DTC_OFLAGS = "-p 0 -@ -H epapr"` and deploys it to `${DEPLOY_DIR_IMAGE}/devicetree/`. It sets `COMPATIBLE_MACHINE ?= "^$"`, `PROVIDES = "virtual/dtb"`, `S = "${WORKDIR}"`.

---

### Step 1. Compile and read overlays on the host

`dtc` is not installed on the host; Yocto's `dtc-native` (`dtc`, `fdtget`, `fdtoverlay`) runs inside kas-container. Copy the overlay sources and the base DTB to `build/dt-test/` (not tracked), then:

```sh
make runcon
export PATH=/work/build/tmp/sysroots-components/x86_64/dtc-native/usr/bin:$PATH
cd /work/build/dt-test
dtc -@ -I dts -O dtb -o leds.dtbo beagley-leds-monitor.dts
dtc -@ -I dts -O dtb -o lcd.dtbo  lcd1602_overlay.dts
dtc -I dtb -O dts lcd.dtbo
```

`leds.dtbo` has `target-path = "/leds"` and neither `__fixups__` nor `__symbols__`. `lcd.dtbo`:

```dts
fragment@0 {
	target = <0xffffffff>;
	__overlay__ {
		#address-cells = <0x01>;
		#size-cells = <0x00>;
		lcd1602@27 { compatible = "custom,lcd1602-marquee"; reg = <0x27>; phandle = <0x01>; };
	};
};
__symbols__ { lcd1602_node = "/fragment@0/__overlay__/lcd1602@27"; };
__fixups__ { mcu_i2c0 = "/fragment@0:target:0"; };
```

Without `-@` the same file has `__fixups__` but no `__symbols__` and no `phandle`: `-@` gives every labelled node a phandle so it can be referenced. `fdtget` reads one node or property of a binary DTB (the host-side `/proc/device-tree`): `-t s` decodes the value as a string (a DTB stores untyped bytes), `-l` lists subnodes, `-p` lists properties:

```sh
fdtget -t s base.dtb /__symbols__ mcu_i2c0     # /bus@f0000/bus@4000000/i2c@4900000
fdtget -l base.dtb /leds                       # led-0 led-1
fdtget -p base.dtb /leds/led-1                 # color label gpios linux,default-trigger function default-state
```

`color` and `label` come first: `pinmux.dtsi` is included before the `leds` node of the `.dts`. Later definitions add properties to the same node and win on equal names; an overlay follows the same rule.

---

### Step 2. Apply on the host: what `dtc` does not catch

`fdtoverlay` uses the same libfdt as U-Boot:

```sh
fdtoverlay -i base.dtb -o merged.dtb leds.dtbo lcd.dtbo
fdtget merged.dtb /leds/led-1 linux,default-trigger              # activity
fdtget -l merged.dtb /bus@f0000/bus@4000000/i2c@4900000          # lcd1602@27
fdtget -t s merged.dtb /__symbols__ lcd1602_node                 # /bus@f0000/bus@4000000/i2c@4900000/lcd1602@27
```

The overlay's label now points to the real path in the base. Three mistakes:

| Mistake | `dtc` | Applying |
|---|---|---|
| `&{/led}` instead of `&{/leds}` | OK | `Failed to apply 'bad-path.dtbo': FDT_ERR_NOTFOUND` (`overlay_get_target()`; same code as a missing label in Lab 14) |
| `led-2 {` instead of `led-1 {` | OK | **applied**: a new node `led-2` with only `linux,default-trigger`, inserted before `led-0`. An overlay cannot tell "modify" from "add" |
| no `#address-cells` / `#size-cells` | `Warning (reg_format): ... (#address-cells == 2, #size-cells == 1)` + `Failed prerequisite` | unchanged |

`dtc` cannot see the parent of an overlay node and checks `reg` against the spec defaults (2 and 1). I2C overlays repeat the controller's cells (`1` / `0`, as in the kernel's `k3-am67a-beagley-ai-i2c1-rtc-rv3028.dtso`); the values must match the base, or the overlay overwrites them there.

---

### Step 3. Overlay sources in the layer

Kernel-style names, so the same files could go into the kernel tree. Each overlay adds a marker to `/chosen/overlays`, as the BeagleBoard.org overlays do: the kernel receives an already merged DTB, so this is the only way to see on the board which overlays were applied. `__TIMESTAMP__` is a `cpp` macro: the modification time of the source file.

`recipes-bsp/beagley-overlays/files/k3-am67a-beagley-ai-leds-monitor.dtso`:

```dts
// SPDX-License-Identifier: MIT
/dts-v1/;
/plugin/;

&{/chosen} {
	overlays {
		k3-am67a-beagley-ai-leds-monitor.layer = __TIMESTAMP__;
	};
};

&{/leds} {
	led-0 {
		linux,default-trigger = "mmc1";        /* red: SD card activity */
	};

	led-1 {
		linux,default-trigger = "activity";    /* green: CPU activity instead of heartbeat */
	};
};
```

`recipes-bsp/beagley-overlays/files/k3-am67a-beagley-ai-lcd1602.dtso` (same header and `/chosen` marker):

```dts
&mcu_i2c0 {
	/* Repeat the controller's cells: dtc cannot see the base DTB */
	#address-cells = <1>;
	#size-cells = <0>;

	lcd1602: lcd1602@27 {
		compatible = "custom,lcd1602-marquee";
		reg = <0x27>;
	};
};
```

No `status`: a node without it is enabled (`dts-coding-style.rst`: "by default "okay", thus it can be omitted"). In DT `status = "okay"` reads as "enable a node disabled elsewhere", and `lcd1602@27` is new. After `cpp -nostdinc -undef -D__DTS__ -x assembler-with-cpp -P` and `dtc -@`, the marker is `fragment@0` (`target-path = "/chosen"`) and the LCD is `fragment@1` with `__fixups__ { mcu_i2c0 = "/fragment@1:target:0"; }`.

---

### Step 4. The `beagley-overlays` recipe

`recipes-bsp/beagley-overlays/beagley-overlays_1.0.bb`:

```sh
SUMMARY = "Custom Device Tree overlays for BeagleY-AI"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

inherit devicetree

SRC_URI = " \
    file://k3-am67a-beagley-ai-leds-monitor.dtso \
    file://k3-am67a-beagley-ai-lcd1602.dtso \
"

# devicetree.bbclass defaults to "^$" (no machine): the overlays target our board
COMPATIBLE_MACHINE = "beagley-custom"
```

`DT_FILES` is not set: the class builds every overlay in `${S}`. The package (`/boot/devicetree/`) is not added to `IMAGE_INSTALL`: the overlays are needed only on the FAT partition. A new Makefile target runs one BitBake command in the container; `CMD` reaches the container shell through the environment (`$$CMD`), so quotes and pipes in it work:

```sh
make bb CMD="beagley-overlays"
ls build/deploy-ti/images/beagley-custom/devicetree/    # k3-am67a-beagley-ai-lcd1602.dtbo  k3-am67a-beagley-ai-leds-monitor.dtbo
make bb CMD="-e beagley-overlays | grep -E '^(S|B|DTC_FLAGS|DTC_OFLAGS|KERNEL_INCLUDE|COMPATIBLE_MACHINE|PROVIDES)='"
```

`log.do_compile` shows, per file, `gcc -E -nostdinc -undef -D__DTS__ -x assembler-with-cpp -I... -o <name>.dtso.pp` and `dtc -R 8 -b 0 -p 0 -@ -H epapr -i... -o <name>.dtbo`. The long `-I` list is `KERNEL_INCLUDE` with its glob `arch/arm64/boot/dts/*` expanded; `scripts/dtc/include-prefixes/dt-bindings` is where `#include <dt-bindings/...>` comes from. `-p 0`: an overlay needs no padding, a base DTB gets `-p 0x3000` for the U-Boot fixups.

The first build also ran `linux-bb.org` `do_unpack`, `do_patch` and `do_configure`: with a non-empty `KERNEL_INCLUDE` the class adds `do_compile[depends] += "virtual/kernel:do_configure"`, and that task has no sstate. We keep the default: overlays for real hardware usually need `dt-bindings` macros.

---

### Step 5. Test over the network and on the board

With the TFTP bind mount of Lab 14 (`findmnt /srv/tftp/beagley || make deploy`), new overlays are served at once from `beagley/devicetree/`. Add a label to `/srv/tftp/pxelinux.cfg/default`:

```text
LABEL tftp-nfs-custom
    MENU LABEL Same + our overlays (leds-monitor, lcd1602)
    KERNEL beagley/Image
    FDT beagley/k3-am67a-beagley-ai.dtb
    FDTOVERLAYS beagley/devicetree/k3-am67a-beagley-ai-leds-monitor.dtbo beagley/devicetree/k3-am67a-beagley-ai-lcd1602.dtbo
    APPEND console=ttyS2,115200n8 root=/dev/nfs rw nfsroot=10.42.0.1:/nfs,nfsvers=3,tcp ip=10.42.0.100::10.42.0.1:255.255.255.0:beagley-custom:eth0:off
```

Boot with `run envboot; run netboot` and choose `tftp-nfs-custom`. On the board:

```sh
for l in /sys/class/leds/*; do echo "$l: $(grep -o '\[[^]]*\]' $l/trigger)"; done   # PWR: [mmc1], ACT: [activity]
dd if=/dev/mmcblk1 of=/dev/null bs=1M count=300       # red blinks (the rootfs is on NFS)
cat /sys/bus/i2c/devices/1-0027/modalias; echo        # of:Nlcd1602T(null)Ccustom,lcd1602-marquee
ls /sys/bus/i2c/devices/1-0027/driver                 # missing: no driver yet
for f in /proc/device-tree/chosen/overlays/*; do echo "$(basename $f): $(cat $f)"; done
# k3-am67a-beagley-ai-lcd1602.layer: Sat Dec  5 14:50:39 2026
# k3-am67a-beagley-ai-leds-monitor.layer: Sat Dec  5 13:12:41 2026
cat /proc/device-tree/chosen/base_dtb_timestamp; echo  # Tue Dec  1 18:30:07 2026
```

`1-0027` is created from the DT even without a display: only a driver's `probe()` would talk to the chip. The markers:

* They equal the modification time of the files in the layer (`do_unpack` keeps the mtime of `file://` sources), but in **UTC**: BitBake exports `TZ = 'UTC'` (`bitbake.conf`). The same file through `cpp` in `make runcon` gave the local time.
* `touch` on a source does not rebuild the recipe (task signatures hash the file contents); a real edit rebuilds it and changes the marker.
* `base_dtb_timestamp` comes from `pinmux.dtsi` in the kernel sources, which come from git: its date is the time of the unpack, not of a change. Kernel-built markers say "when the sources were unpacked", ours say "when the file was edited".

---

### Step 6. Break it on the board: an overlay that adds a node

Serve `bad-child.dtbo` from Step 2 (`led-2` without `gpios`) from `/srv/tftp/` with its own PXE label. U-Boot applies it without an error. On the board:

```sh
dmesg | grep leds-gpio
# leds-gpio leds: error -ENOENT: Failed to get GPIO '/leds/led-2'
# leds-gpio leds: probe with driver leds-gpio failed with error -2
ls /sys/class/leds/                          # mmc1:: mmc2:: only: PWR and ACT are gone
```

`gpio_leds_create()` (`drivers/leds/leds-gpio.c`) returns on the first child without a GPIO, so `probe()` of the whole `leds` device fails and **both** LEDs disappear; the pins stay as the bootloader left them (green on). A broken trigger would leave `ACT` in `/sys/class/leds/`. Remove the label and the file afterwards.

---

### Step 7. Overlays on the FAT partition

The FAT partition gets one `dtb/` directory; the subdirectory tells where a file comes from:

```text
/dtb/ti/k3-am67a-beagley-ai.dtb      base DTB
/dtb/overlays/*.dtbo                 the 40 kernel overlays from KERNEL_DEVICETREE (~176 KiB)
/dtb/beagley-overlays/*.dtbo         overlays of this layer
```

A `*.dtbo` glob cannot pick the kernel overlays: the deploy directory holds every file three times (two versioned symlinks, Lab 10). Inline Python builds the list from `KERNEL_DEVICETREE`, as meta-ti does for `DEVICETREE_FILES`. Our overlays are one file each in `devicetree/`, so a glob works there. `conf/machine/beagley-custom.conf`:

```sh
BEAGLEY_KERNEL_OVERLAYS = "${@' '.join(['%s;dtb/overlays/%s' % (os.path.basename(f), os.path.basename(f)) for f in d.getVar('KERNEL_DEVICETREE').split() if f.endswith('.dtbo')])}"

IMAGE_BOOT_FILES:append = " \
    Image \
    k3-am67a-beagley-ai.dtb;dtb/ti/k3-am67a-beagley-ai.dtb \
    ${BEAGLEY_KERNEL_OVERLAYS} \
    devicetree/*.dtbo;dtb/beagley-overlays \
    extlinux.conf;extlinux/extlinux.conf \
    uEnv.txt \
"
do_image_wic[depends] += "extlinux-conf:do_deploy beagley-overlays:do_deploy"
```

`recipes-bsp/extlinux-conf/files/extlinux.conf`, label `beagley` (`safe` and `nfs` stay without overlays):

```text
    # Kernel overlays are in ../dtb/overlays/, e.g. ../dtb/overlays/k3-am67a-beagley-ai-i2c1-400000.dtbo
    FDTOVERLAYS ../dtb/beagley-overlays/k3-am67a-beagley-ai-leds-monitor.dtbo ../dtb/beagley-overlays/k3-am67a-beagley-ai-lcd1602.dtbo
```

Check the expanded list (count only in `IMAGE_BOOT_FILES`: `bitbake -e` prints `BEAGLEY_KERNEL_OVERLAYS` expanded as well):

```sh
make bb CMD="-e beagley-ai-image | grep '^IMAGE_BOOT_FILES='" | tr ' ' '\n' | grep -c 'dtbo;dtb/overlays/'   # 40
make bb CMD="-e beagley-ai-image | grep '^IMAGE_BOOT_FILES='" | tr ' ' '\n' | grep -v '^$' | sort | uniq -d  # nothing
```

**Why the dependency.** Without `beagley-overlays:do_deploy`, `bitbake -c cleansstate beagley-overlays && bitbake beagley-ai-image` succeeds with no warning: nothing depends on the recipe, so nobody builds it, and the glob silently matches nothing. The board would print `Failed loading overlay` and boot without them.

Inspect the image: `wic ls` / `wic cp` need `parted` and `mtools` from the `wic-tools` native sysroot (`-n`):

```sh
make runcon
bitbake wic-tools
NS=$(bitbake -e wic-tools | sed -n 's/^RECIPE_SYSROOT_NATIVE="\(.*\)"$/\1/p')
W=/work/build/deploy-ti/images/beagley-custom/beagley-ai-image-beagley-custom.rootfs.wic
wic ls -n $NS $W:1/dtb                          # beagley-overlays overlays ti
wic ls -n $NS $W:1/dtb/overlays | grep -c dtbo  # 40
```

---

### Step 8. Flash and check

`make distro`, `make sd SD=sdX`, boot the default label `beagley`. The checks of Step 5 pass, and the red LED now blinks by itself (the rootfs is on the SD card). The label `safe` boots without `/chosen/overlays`, with the `heartbeat` LED and no `1-0027`. A kernel overlay is now one edit, without copying it from the rootfs:

```sh
ls /boot/firmware/dtb/overlays/*.dtbo | wc -l                       # 40
vi /boot/firmware/extlinux/extlinux.conf     # append ../dtb/overlays/k3-am67a-beagley-ai-i2c1-400000.dtbo to FDTOVERLAYS
reboot
ls /proc/device-tree/chosen/overlays/        # + k3-am67a-beagley-ai-i2c1-400000.kernel
hexdump -C /proc/device-tree/bus@f0000/bus@4000000/i2c@4900000/clock-frequency   # 00 06 1a 80 = 400000
```

---

### Dead ends

* **`wic ls` → `ERROR: Can't find executable parted`.** Unlike `wic create`, `wic ls` / `wic cp` do not build `wic-tools`; without `-n` they search only `$PATH` and `/bin:/usr/bin:/usr/sbin:/sbin` (`Disk.__init__()` in `poky/scripts/lib/wic/engine.py`), and kas-container has no `parted`.
* **`grep -E '^(BEAGLEY_KERNEL_OVERLAYS|IMAGE_BOOT_FILES)='` counted 80 overlays.** Both lines carry the same expanded list.
* **`dmesg | grep -i led`** matches `enabled`, `failed`, `compiled`: grep for the driver name.
* **Overlays in the kernel tree** (`devtool modify`, a `.dtso` and a `dtb-y` line in the kernel `Makefile`, `KERNEL_DEVICETREE:append`, a composite `<name>-dtbs := base.dtb overlay.dtbo` that applies the overlay at build time) were left for the kernel update lab. For bb_org-6_12 meta-ti sets `KERNEL_DEVICETREE` as a fixed list (`KERNEL_DEVICETREE_PREFIX` is empty), so a new `.dtso` in the kernel tree is not deployed by itself.

---

🎯 Our layer builds its own Device Tree overlays with `inherit devicetree` and puts them, with all 40 kernel overlays, on the FAT partition under `dtb/`: any overlay is enabled with one `extlinux.conf` line, and `/chosen/overlays` shows on the board which ones were applied and from which source version. The LEDs show SD card and CPU activity, and the LCD1602 is described on `i2c-1` as `1-0027`, ready for its driver. On the way we read `__fixups__` and `__symbols__`, saw that `dtc` checks neither paths nor node names and that an overlay that adds a node can take a whole driver down, and found why the image needs an explicit dependency on the overlay recipe.
