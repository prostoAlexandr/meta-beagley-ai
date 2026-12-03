In this lab we boot Linux by hand from the U-Boot console, without `extlinux.conf`: every step that `bootflow scan` normally does is a command we type. Then we move the kernel, the DTB and the overlays from the SD card to the host and load them over TFTP, with the rootfs over NFS as in Lab 13. A boot menu on the host (PXE) and a `uEnv.txt` from our layer make the network boot one command, and a U-Boot config fragment removes a 5-second delay from every file. Testing a new kernel or DTB no longer needs an SD card reflash: rebuild and reboot.

---

# Lab No. 14: Manual boot and network boot from the U-Boot console

### Objectives

1. Trace the boot chain: which file is loaded, from where, by whom and to which address.
2. Boot Linux from the SD card by hand with `load`, `bootargs` and `booti`.
3. Apply a DT overlay by hand (`fdt resize`, `fdt apply`) and see how libfdt handles a failure.
4. Serve the build output over TFTP and boot the kernel and DTB from the host, the rootfs over NFS.
5. Keep the network boot without `saveenv`: a PXE menu on the host and `uEnv.txt` from our layer.
6. Use DHCP and the bootstd Ethernet path; measure the per-file network delay and fix it with a U-Boot config fragment.

---

### Theoretical introduction

**Boot chain.** Read from the UART log of a normal boot:

```text
ROM (in the SoC)    loads tiboot3.bin from the active FAT partition (prints nothing)
TIFS                SYSFW, checks the signatures of every next stage
WKUP R5F            R5 SPL (tiboot3.bin): DDR init, loads tispl.bin (FIT, 5 × "Authentication passed"):
                    TF-A, OP-TEE, DM firmware, A53 SPL and its DTB; then runs DM firmware
A53 EL3 / S-EL1     TF-A BL31, OP-TEE
A53 EL2             A53 SPL → u-boot.img (FIT, 2 × "Authentication passed") → U-Boot 2025.10
U-Boot              bootcmd: envboot (uEnv.txt) → bootflow scan → extlinux.conf → Image + DTB → Linux
```

**U-Boot environment.** U-Boot is built with `CONFIG_ENV_IS_NOWHERE=y`: there is no storage for the environment, so every boot starts from the default compiled into `u-boot.img` (`Loading Environment from nowhere... OK`) and `saveenv` has nowhere to write. Load addresses from `include/env/ti/ti_common.env`:

| Variable | Address | What goes there |
|---|---|---|
| `kernel_addr_r` | `0x82000000` | `Image`, 35 703 296 bytes, up to `0x8420ca00` |
| `fdt_addr_r` | `0x88000000` | base DTB |
| `fdtoverlay_addr_r` | `0x89000000` | one `.dtbo` at a time |
| `pxefile_addr_r` | `0x80100000` | PXE menu file |

**bootstd** tries pairs of *bootdev* (where: `mmc@fa00000.bootdev`, `port@1.bootdev`) × *bootmeth* (how: `script`, `extlinux`, `efi`, `pxe`). `boot_targets` lists the bootdevs (`mmc1` by default), `bootmeths` the order of the methods. Each method first checks whether it can use the device (`extlinux` needs a block device, `pxe` a network one).

---

### Step 1. Manual boot from the SD card

Stop autoboot with **space** (`Press SPACE to abort autoboot`), then:

```sh
load mmc 1:1 ${kernel_addr_r} /Image                  # 35703296 bytes read in 379 ms (89.8 MiB/s)
load mmc 1:1 ${fdt_addr_r} /dtb/ti/k3-am67a-beagley-ai.dtb
setenv bootargs console=ttyS2,115200n8 root=/dev/mmcblk1p2 rootwait rw rootfstype=ext4
booti ${kernel_addr_r} - ${fdt_addr_r}                # "-": no initramfs
```

`Loading Device Tree to 00000000fce9c000 ... OK`: `booti` copies the DTB to the top of RAM and adds `/chosen/bootargs`, the `/memory` nodes and the MAC address (fixups). On the board, `cat /proc/device-tree/chosen/bootargs` shows the string U-Boot wrote. `mmc 1:1` is device 1, partition 1; the SPL calls the same card `MMC2` (boot device number).

---

### Step 2. TFTP server on the host

```sh
sudo apt install tftpd-hpa tftp-hpa          # TFTP_DIRECTORY="/srv/tftp", TFTP_OPTIONS="--secure"
sudo mkdir -p /srv/tftp/beagley
```

The server must always see the current build. A symlink into `build/` does not work: `--secure` makes the server `chroot` into `/srv/tftp`, where an absolute path `/data/...` does not exist (`Error code 1: File not found`). A read-only bind mount of the deploy directory does; the relative symlinks inside it (`Image -> Image--6.12.57...bin`) keep working. The mount lasts until the host reboots; mount it again when needed:

```sh
sudo mount --bind -o ro build/deploy-ti/images/beagley-custom /srv/tftp/beagley
tftp 127.0.0.1 -c get beagley/Image && cmp Image /srv/tftp/beagley/Image && echo OK
sudo ufw allow in on enx00e04c408328 from 10.42.0.0/24 to any port 69 proto udp   # only if no rule yet
```

---

### Step 3. Kernel and DTB over TFTP, rootfs over NFS

The modules in `/nfs` must come from the same kernel build as the `Image` on TFTP. File dates do not tell it: `Image` is written by the kernel's `do_deploy`, the rootfs tarball later by the image, and inside the rootfs every file has the reproducible date `2018-03-09`. Compare the content instead: `kernel-image-image` puts a copy of the same `Image` into the rootfs `/boot`:

```sh
cmp nfs/boot/Image-6.12.57-beagley-ti build/deploy-ti/images/beagley-custom/Image && echo SAME
```

In U-Boot:

```sh
setenv ipaddr 10.42.0.100
setenv serverip 10.42.0.1
tftp ${kernel_addr_r} beagley/Image
tftp ${fdt_addr_r} beagley/k3-am67a-beagley-ai.dtb
setenv bootargs console=ttyS2,115200n8 root=/dev/nfs rw nfsroot=10.42.0.1:/nfs,nfsvers=3,tcp ip=10.42.0.100::10.42.0.1:255.255.255.0:beagley-custom:eth0:off
booti ${kernel_addr_r} - ${fdt_addr_r}
```

Before every network command U-Boot prints `Waiting for PHY auto negotiation ... done`, and the first measurement was poor: `Image` ≈ 8.5 s (4 MiB/s), the 97 KiB DTB ≈ 5.2 s (18.6 KiB/s), against 0.4 s from the SD card. A constant ~5 s per file: explained and fixed in Step 9. U-Boot answers no ping from the host: it handles the network only while a network command runs.

---

### Step 4. DT overlay by hand

`k3-am67a-beagley-ai-i2c1-400000.dtbo` changes `clock-frequency` of `mcu_i2c0` (the 40-pin header I2C) from 100 kHz to 400 kHz and marks itself in `/chosen/overlays`. Load the kernel and the DTB as in Step 3, then:

```sh
fdt addr ${fdt_addr_r}
fdt print /bus@f0000/bus@4000000/i2c@4900000 clock-frequency   # <0x000186a0>
fdt resize 0x100000                                            # free space for new properties
tftp ${fdtoverlay_addr_r} beagley/k3-am67a-beagley-ai-i2c1-400000.dtbo
fdt apply ${fdtoverlay_addr_r}
fdt print /bus@f0000/bus@4000000/i2c@4900000 clock-frequency   # <0x00061a80>
```

`booti` as in Step 3. On the board (BusyBox `od` has no `-A`/`-t`, use `hexdump`):

```sh
hexdump -C /proc/device-tree/bus@f0000/bus@4000000/i2c@4900000/clock-frequency   # 00 06 1a 80
ls /proc/device-tree/chosen/overlays/
```

extlinux does the same in `label_boot_fdtoverlay()` (`boot/pxe_utils.c`): `fdt_shrink_to_minimum(working_fdt, 8192)`, load each `.dtbo` to `fdtoverlay_addr_r`, `fdt_overlay_apply_verbose()`.

**Break it.** Without `fdt resize`, `fdt apply` fails with `FDT_ERR_NOSPACE`. An overlay that references a missing label needs a real `.dtbo` (any other file fails the header check with `FDT_ERR_BADMAGIC`). `dtc` is not on the host, but Yocto built `dtc-native`; it runs only inside kas-container (its interpreter is the uninative loader under `/work/build/tmp/`):

```sh
printf '/dts-v1/;\n/plugin/;\n\n&no_such_label {\n    status = "okay";\n};\n' > build/bad-label.dtso
kas-container shell kas-project.yml -c "/work/build/tmp/sysroots-components/x86_64/dtc-native/usr/bin/dtc -@ -I dts -O dtb -o /work/build/bad-label.dtbo /work/build/bad-label.dtso"
sudo cp build/bad-label.dtbo /srv/tftp/
```

```text
=> fdt apply ${fdtoverlay_addr_r}
failed on fdt_overlay_apply(): FDT_ERR_NOTFOUND
=> fdt print /chosen
libfdt fdt_path_offset() returned FDT_ERR_BADMAGIC
=> md.b ${fdt_addr_r} 10
88000000: ff ff ff ff 00 11 90 00 00 00 00 38 00 01 5f 98  ...........8.._.
```

`NOTFOUND` comes from `overlay_fixup_one_phandle()`: the label from the overlay's `__fixups__` is not in `/__symbols__` of the base DTB. On **any** error `fdt_overlay_apply()` (`scripts/dtc/libfdt/fdt_overlay.c`, label `err:`) erases the magic of both blobs, because the base may be half-merged. Only the magic is gone (`totalsize = 0x119000` = DTB + 1 MiB, page-aligned), but the base DTB must be loaded again. On success, only the overlay's magic is erased.

---

### Step 5. PXE: the boot menu on the host

`pxe get` downloads a menu in `extlinux.conf` syntax over TFTP, `pxe boot` runs it (the same `pxe_utils.c`). Paths are relative to the TFTP root:

```sh
sudo mkdir -p /srv/tftp/pxelinux.cfg
sudo tee /srv/tftp/pxelinux.cfg/default <<'EOF'
MENU TITLE BeagleY-AI network boot (TFTP + NFS)
TIMEOUT 50
DEFAULT tftp-nfs

LABEL tftp-nfs
    MENU LABEL Kernel+DTB over TFTP, rootfs over NFS
    KERNEL beagley/Image
    FDT beagley/k3-am67a-beagley-ai.dtb
    APPEND console=ttyS2,115200n8 root=/dev/nfs rw nfsroot=10.42.0.1:/nfs,nfsvers=3,tcp ip=10.42.0.100::10.42.0.1:255.255.255.0:beagley-custom:eth0:off

LABEL tftp-nfs-i2c400
    MENU LABEL Same + overlay i2c1-400000
    KERNEL beagley/Image
    FDT beagley/k3-am67a-beagley-ai.dtb
    FDTOVERLAYS beagley/k3-am67a-beagley-ai-i2c1-400000.dtbo
    APPEND console=ttyS2,115200n8 root=/dev/nfs rw nfsroot=10.42.0.1:/nfs,nfsvers=3,tcp ip=10.42.0.100::10.42.0.1:255.255.255.0:beagley-custom:eth0:off
EOF
sudo ln -s default /srv/tftp/pxelinux.cfg/01-04-25-e8-3b-dd-9c     # board MAC: found on the first try
```

`pxe get` searches from the most specific name to the most general (`cmd/pxe.c`): UUID (`pxeuuid`), `01-<MAC>`, the IP in hex shortened one digit at a time (`0A2A0064` … `0`), `default-arm-k3-beagley-ai`, `default-arm-k3`, `default-arm`, `default`. Without the MAC file that is 13 failed attempts, over a minute. `Config file '<NULL>' found` is not an error: the message prints `env_get("bootfile")`, the directory menu paths are relative to, not the file name. Ours is empty, so paths start at the TFTP root.

---

### Step 6. `uEnv.txt` from our layer

`bootcmd` runs `envboot` before `bootflow scan`: it imports `uEnv.txt` from the FAT partition and runs `uenvcmd` if it is set. Without `uenvcmd` the normal boot does not change, and the file can carry commands to run by hand. (`boot.scr` would not do: the `script` method comes before `extlinux` and would run on every boot.)

`recipes-bsp/extlinux-conf/files/uEnv.txt`:

```text
netboot=setenv ipaddr 10.42.0.100; setenv serverip 10.42.0.1; pxe get && pxe boot
```

`recipes-bsp/extlinux-conf/extlinux-conf_1.0.bb`:

```diff
-SRC_URI = "file://extlinux.conf"
+SRC_URI = "file://extlinux.conf file://uEnv.txt"
 do_deploy() {
     install -m 0644 ${WORKDIR}/extlinux.conf ${DEPLOYDIR}/extlinux.conf
+    install -m 0644 ${WORKDIR}/uEnv.txt ${DEPLOYDIR}/uEnv.txt
 }
```

In `conf/machine/beagley-custom.conf`, add `uEnv.txt \` to `IMAGE_BOOT_FILES:append` (no rename: `envboot` looks for it in the root of the FAT partition). Build and check the image:

```sh
kas-container shell kas-project.yml -c "bitbake beagley-ai-image"
LOOP=$(sudo losetup -P --show -f build/deploy-ti/images/beagley-custom/beagley-ai-image-beagley-custom.rootfs.wic)
sudo mount -o ro ${LOOP}p1 /mnt && cat /mnt/uEnv.txt; sudo umount /mnt && sudo losetup -d $LOOP
```

A normal boot shows `Loaded env from uEnv.txt` and goes on to the SD menu (`## Error: "uenvcmd" not defined` is harmless: `test -n $uenvcmd` without quotes). For a network boot, stop autoboot (so `envboot` has not run yet):

```sh
run envboot
run netboot
```

---

### Step 7. A new kernel without reflashing

`uname -v` cannot tell two builds apart: the build time is `SOURCE_DATE_EPOCH`, the commit date. A temporary marker in `recipes-kernel/linux/files/enable-extra-options.cfg` can:

```ini
CONFIG_DEFAULT_HOSTNAME="lab14-tftp"
```

```sh
kas-container shell kas-project.yml -c "bitbake linux-bb.org"
ls -lL /srv/tftp/beagley/Image                    # new time: the bind mount shows it at once
```

`run envboot; run netboot` → `zcat /proc/config.gz | grep DEFAULT_HOSTNAME` gives `"lab14-tftp"`; a normal boot from the SD card still gives `"(none)"`. Remove the line and rebuild. This cycle is enough for built-in code; a change to modules also needs the image rebuilt and `/nfs` redeployed (Lab 13).

---

### Step 8. DHCP and bootstd over Ethernet

U-Boot gets an address only when asked: `dhcp`, or the `pxe` method of `bootflow scan` (`dhcp_run()` in `boot/bootmeth_pxe.c`). `autoload no` stops `dhcp` from downloading a boot file right away: dnsmasq gives none, and U-Boot would try `0A2A0058.img`.

```sh
setenv autoload no
dhcp                                         # DHCP client bound to address 10.42.0.88
printenv ipaddr serverip netmask gatewayip   # 10.42.0.88, 10.42.0.1 (siaddr), 255.255.255.0, 10.42.0.1
```

**Pin the board address.** `.88` is a random lease: Linux booted from the SD card gets it too (networkd DHCP on `eth0`), while U-Boot, the NFS `ip=` and `~/.ssh/config` use the static `10.42.0.100`, which is inside the dnsmasq range (`--dhcp-range=10.42.0.10,10.42.0.254`) and could go to another device. NetworkManager starts its dnsmasq with `--conf-dir=/etc/NetworkManager/dnsmasq-shared.d`, so one line reserves `.100` for the board MAC. The connection goes down for a moment: power the board off or boot it from the SD card first.

```sh
sudo tee /etc/NetworkManager/dnsmasq-shared.d/beagley.conf <<'EOF'
# BeagleY-AI: same address as in U-Boot (uEnv.txt), the kernel ip= and ~/.ssh/config
dhcp-host=04:25:e8:3b:dd:9c,10.42.0.100,beagley
EOF
nmcli con down "Wired connection 1"
sudo sed -i '/04:25:e8:3b:dd:9c/d' /var/lib/NetworkManager/dnsmasq-enx00e04c408328.leases   # drop the old .88 lease
nmcli con up "Wired connection 1"
```

Now the board has `10.42.0.100` however it boots, and `ssh beagley-eth` (Lab 13) always reaches it.

`bootflow scan -lae ethernet` printed an **empty** table. A label sets `BOOTFLOWIF_SKIP_GLOBAL`, and with an explicit method order (`bootmeths`), `bootmeth_setup_iter_order()` does not support skipping global methods: `-EPERM`, turned into `-ENODEV` by `bootflow_scan_first()`, so the loop in `cmd/bootflow.c` never runs and nothing is printed. Two ways around it:

```sh
setenv boot_targets ethernet; bootflow scan -lae      # no label: the bootcmd path
setenv bootmeths; bootflow scan -lae ethernet         # no method order: the label works
```

| Method | Result |
|---|---|
| `script` | `err=-22`: `boot_script_dhcp` not set, no network access |
| `extlinux` | `err=-524` (`-ENOTSUPP`): block devices only |
| `efi` | `err=-2`: DHCP, then TFTP of `0A2A0058.img` → `File not found` |
| `pxe` | **ready**: DHCP + `pxe get` (`Filename` shows `extlinux/extlinux.conf` whatever the real menu name) |

`bootflow scan -lb ethernet` (after `setenv bootmeths`) boots the PXE menu. The first DHCP after the link comes up needed 2 to 5 broadcasts (264–3808 ms): packets are lost right after link-up. That is the next step.

---

### Step 9. The 5-second delay on every network file

Two causes, from the U-Boot sources:

* `am65_cpsw_start()` → `phy_config()` → `dp83867_config()` writes `DP83867_SW_RESTART` on **every** network command: the link drops and renegotiates (~2.6 s), the host logs `carrier off` / `carrier on`.
* `tftp_start()` clears `net_server_ethaddr`, so every file starts with a new ARP request. If it is lost, the retry comes after `CONFIG_ARP_TIMEOUT=5000` ms.

Check it on the host while U-Boot loads the DTB:

```sh
journalctl -kf -o short-precise | grep enx00e04c408328
sudo tcpdump -ni enx00e04c408328 -tttt 'arp or udp'
```

```text
00:19:53           carrier on
00:19:58.565758    ARP, Request who-has 10.42.0.1 tell 10.42.0.100     first packet seen, ~5 s later
00:19:58.565788    ARP, Reply 10.42.0.1 is-at 00:e0:4c:40:83:28        30 µs
00:19:58.565948    RRQ "beagley/k3-am67a-beagley-ai.dtb" ... blksize 1468
00:19:58.576884    last DATA block: the whole DTB in 11 ms
```

The first ARP request never reached the host. TFTP itself is fast: 1468-byte blocks, one ACK each (`CONFIG_TFTP_WINDOWSIZE=1`), ~110 µs per block, ~9–12 MB/s. U-Boot's rate timer starts before ARP, so "18.6 KiB/s" was 5 s of waiting. Retry ARP every 0.5 s instead, from our layer:

`recipes-bsp/u-boot/files/net-fast-arp.cfg`:

```ini
CONFIG_ARP_TIMEOUT=500
CONFIG_NET_RETRY_COUNT=20
```

`recipes-bsp/u-boot/u-boot-bb.org_%.bbappend`:

```bitbake
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
SRC_URI:append = " file://net-fast-arp.cfg"
```

The U-Boot recipe merges every `*.cfg` in `SRC_URI` itself (`u-boot-configure.inc`, `merge_config.sh -m`); no list like `KERNEL_CONFIG_FRAGMENTS` is needed. `-m` drops rejected values silently, so check `.config`:

```sh
kas-container shell kas-project.yml -c "bitbake u-boot-bb.org"
grep -E 'CONFIG_(ARP_TIMEOUT|NET_RETRY_COUNT)=' build/tmp/work/beagley_custom-poky-linux/u-boot-bb.org/2025.10+git/build/.config
```

Replace only `u-boot.img` on the FAT partition (keep a copy: `cp /boot/firmware/u-boot.img /boot/firmware/u-boot.img.orig`). Now the DTB shows `188.5 KiB/s`: 99 253 bytes / 188.5 KiB/s = 0.514 s = one lost ARP + 0.5 s retry + 10 ms of transfer. A full `run netboot` with the overlay:

| | Before | After |
|---|---|---|
| Overhead per file (end of one file → end of the next) | ~8.6 s | ~4.0 s: 1.1 s command switch, 2.6 s PHY, 0.3 s ARP |
| Menu + `Image` + DTB + `.dtbo` | ~35 s | ~17 s |

The PHY restart stays: removing it needs a driver patch, or fewer files (one FIT image).

---

### Pitfalls on the way

* **Boot without `bootargs`:** silence after `Starting kernel ...`, not a visible panic. Without `console=` the kernel printed nothing, and `CONFIG_PANIC_TIMEOUT=0` waits forever.
* **`load` overwrote a loaded DTB:** a DTB at `0x83000000` was destroyed by loading `Image` to `0x82000000` (`FDT_ERR_BADMAGIC`). U-Boot protects only the lmb `reserved` regions, not files loaded before.
* **`fdt apply` after a reset:** `FDT_ERR_BADMAGIC` comes from the check of the overlay itself: after a reset there is no `.dtbo` at `fdtoverlay_addr_r`. `md.b ${fdtoverlay_addr_r} 10` must start with `d0 0d fe ed`.
* **Ctrl-C during `pxe get`:** it stopped the PHY negotiation halfway (`phy_startup failed`), and every later attempt failed with `phy_config failed: -110`. `reset` and start again.

---

🎯 We can boot the board by hand from the U-Boot console, from the SD card or entirely from the host: kernel and DTB over TFTP from a read-only bind mount of the deploy directory, rootfs over NFS, overlays applied with `fdt apply`. A PXE menu on the host and `netboot` from our layer's `uEnv.txt` make it one command, so a new kernel is a `bitbake linux-bb.org` and a reboot. We saw how libfdt invalidates a DTB after a failed overlay, why `bootflow scan <label>` stays silent with `bootmeths` set, and, with `tcpdump`, why every network file cost 5 extra seconds; a U-Boot config fragment in our layer halved the network boot time.
