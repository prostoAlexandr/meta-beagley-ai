In this lab we bring up the Wi-Fi of the BeagleY-AI. The CC33xx driver is already in our kernel and loads, but without its firmware it fails with `FW download failed` and there is no `wlan0` (Lab 19, Step 6). The firmware comes from `meta-ti-extras`, a second layer of the `meta-ti` repository that kas already clones. We add the layer, pick the one recipe out of four that we need, connect to a WPA2 network with `iwd` and systemd-networkd, and write a script that chooses the MAC address. On the way `iwd` crashes the kernel and the download speed is a fifth of the radio rate: both turn out to be bugs in TI's drivers, fixed by two kernel patches in our layer. The network name and password never enter the repository.

---

# Lab No. 20: Wi-Fi: the CC33xx module through meta-ti-extras

### Objectives

1. Add the `meta-ti-extras` layer and check what it changes in the build.
2. Read the four CC33xx recipes and choose the ones we need.
3. Get `wlan0` with its firmware, and look inside the driver through debugfs.
4. Choose the Wi-Fi MAC address (factory, own or random) with a script of our layer.
5. Connect to a WPA2 network at boot without credentials in the repository; compare `wpa_supplicant` and `iwd`.
6. Find and fix the kernel oops that `iwd` triggers.
7. Measure the throughput and find why the download is slow.

---

### Theoretical introduction

**The Wi-Fi chain.** The CC3301 (in the BM3301 module) is a separate chip with its own CPU, on the SDIO bus of `sdhci2` (`mmc@fa20000`). From the hardware up:

```text
CC3301 ── SDIO ── sdhci2 (fa20000.mmc), DT: wlcore@2 { compatible = "ti,cc3300" }
  → cc33xx_sdio     SDIO transport (CONFIG_CC33XX_SDIO=m)
  → cc33xx          chip driver, loads the firmware into the chip (CONFIG_CC33XX=m)
  → mac80211        common "soft MAC" layer
  → cfg80211        wireless configuration API: nl80211, regulatory rules
  → wlan0
  → iwd / wpa_supplicant   scan, WPA2 authentication (user space)
  → systemd-networkd       DHCP and routes, as for eth0 (Lab 13)
```

**Firmware.** The chip has no flash for its program: at every probe the driver loads it with `request_firmware()` from `/lib/firmware/ti-connectivity/`: `cc33xx_2nd_loader.bin` and `cc33xx_fw.bin` (`boot.h:15–16`, both fatal if missing), the radio configuration `cc33xx-conf.bin` (antennas, power limits, regulatory domain, BLE on/off; if missing or of a wrong size the driver falls back to built-in defaults, `main.c:5610–5655`) and the optional `cc33xx-nvs.bin` (only a MAC address, see Step 5).

**Regulatory database.** The allowed channels and power depend on the country. cfg80211 reads `regulatory.db` and its signature `regulatory.db.p7s`; in our kernel both are built into `Image` (`CONFIG_EXTRA_FIRMWARE="regulatory.db regulatory.db.p7s ..."`, from `bb.org_defconfig`), and `request_firmware()` takes a built-in file before looking into `/lib/firmware` (`firmware_request_builtin_buf()`, `drivers/base/firmware_loader/main.c:757`). So the poky package `wireless-regdb-static` is not needed: with its two files moved away, `iw reg reload` and `iw reg set DE` still give `country DE: DFS-ETSI` without errors. The CC3301 works on 2.4 GHz only: the driver registers 5 GHz only if the chip does not report `disable_5g` in its eFuse (`boot.c:273`).

**`iw` and nl80211.** `ip link` uses `rtnetlink` and knows any interface (up/down, MAC, addresses). Everything radio-specific goes through the `nl80211` netlink family of cfg80211; `iw` is a thin console client of it, and `iwd`, `wpa_supplicant` and `hostapd` use the same interface. `iw` objects: `phy` (the chip and what it can do), `dev` (an interface on it: `wlan0`, `type managed` = client) and `reg` (the regulatory domain). `iw` connects only to open networks; WPA2 needs `wpa_supplicant` or `iwd`.

**Recipe and package.** `IMAGE_INSTALL` lists packages, not recipes. `do_install` fills `${D}`, `do_package` splits it into the packages of `PACKAGES` (`bitbake.conf:327`: `${PN}-src -dbg -staticdev -dev -doc -locale` and `${PN}`) by `FILES:<pkg>` into `packages-split/`, `do_package_write_rpm` writes `tmp/deploy/rpm/<arch>/*.rpm`, and the image's `do_rootfs` installs them with `dnf` together with their `RDEPENDS`. Automatic runtime dependencies come from the `DT_NEEDED` entries of the ELF files, so a library opened with `dlopen()` is invisible to them (Step 9).

---

### Step 1. Add `meta-ti-extras`

**1.1.** In `kas-project.yml`, add the layer to the `meta-ti` repository. It is in the same repository, so `kas-project.lock.yml` does not change:

```yaml
  meta-ti:
    url: "https://git.yoctoproject.org/meta-ti"
    refspec: "scarthgap"
    layers:
      meta-ti-bsp:
      meta-beagle:
      meta-ti-extras:
```

**1.2.** What the layer changes:

```sh
make runcon
bitbake-layers show-layers | grep meta-ti
bitbake-layers show-appends | grep -i meta-ti-extras
bitbake-layers show-overlayed
bitbake-layers show-recipes 'cc33*'
```

`meta-ti-extras  /work/build/../meta-ti/meta-ti-extras  6`; no `.bbappend` and `No overlayed files found.`; four recipes: `cc33calibrator 1.0.0.50`, `cc33conf 1.7.0.120`, `cc33xx-fw 1.7.0.323`, `cc33xx-target-scripts git`. Its `layer.conf` has `LAYERDEPENDS = "meta-ti-bsp"` and `LICENSE_PATH += "${LAYERDIR}/licenses"`.

**1.3.** One global variable changes anyway. Both `meta-ti-bsp/conf/layer.conf:3` and `meta-ti-extras/conf/layer.conf:3` set `METATIBASE := '${@os.path.normpath("${LAYERDIR}/")}'`. All `layer.conf` files are parsed into one datastore in `BBLAYERS` order, and `:=` expands `LAYERDIR` at once, so the last layer wins:

```sh
make bb CMD="-e | grep ^METATIBASE="
```

`METATIBASE="/work/meta-ti/meta-ti-extras"`. Nothing reads it (`grep -rn METATIBASE meta-ti` finds only the two lines), but it shows why per-layer variables carry the collection as a suffix (`BBFILE_PATTERN_meta-beagley-ai`).

---

### Step 2. Four recipes: what we need

**2.1.** Build them without the image and list what each one installs:

```sh
make bb CMD="cc33xx-fw cc33conf cc33calibrator cc33xx-target-scripts"
make runcon
for p in cc33xx-fw cc33conf cc33calibrator cc33xx-target-scripts; do echo "== $p"; oe-pkgdata-util list-pkg-files $p; done
ls /work/build/tmp/deploy/licenses/aarch64/cc33xx-fw/
```

**2.2.** The choice. `cc33conf` and `cc33calibrator` come from the same `cc33xx-utils.git` at different `SRCREV`s: one git mirror in `downloads/`, two checkouts.

| Recipe | Installs | Decision |
|---|---|---|
| `cc33xx-fw` (`TI-TSPA`) | `/usr/lib/firmware/ti-connectivity/`: `cc33xx-conf.bin`, `cc33xx_2nd_loader.bin`, `cc33xx_fw.bin` | **yes**: the three files the driver needs; the default `cc33xx-conf.bin` matches our driver (magic `0x10e100ca`, version 1.7.0.316 as in `conf.h`) |
| `cc33conf` (BSD) | `/usr/sbin/cc33conf/`: `cc33xxconf` plus `README`, `conf.h`, `.ini` | no: rewrites `cc33xx-conf.bin` (antennas, power); for board makers. Wrong values pass the driver check (size and magic only) |
| `cc33calibrator` (BSD) | `/usr/bin/cc33calibrator` | no: factory RF tests (PLT mode, continuous TX) over `NL80211_CMD_TESTMODE`; our kernel has no `CONFIG_NL80211_TESTMODE` ("Say N", `net/wireless/Kconfig:41–53`), so `testmode.o` is not even built |
| `cc33xx-target-scripts` (BSD) | 24 files flattened into `/usr/share/cc33xx/`, all `0755` | no: demo scripts without systemd (`wpa_supplicant ... &`, `udhcpc`, `hostapd` on `wlan1`); the useful part, the SDIO rebind, is two `echo` lines (Step 4) |

The license: `TI-TSPA` allows redistribution of the unmodified binary, only with TI devices, with the license text attached; no reverse engineering. The recipe has no `LICENSE_FLAGS` and our distro no `INCOMPATIBLE_LICENSE`, so nothing has to be accepted; the text lands in `deploy/licenses/aarch64/cc33xx-fw/` (`LICENCE`, `generic_TI-TSPA` from `LICENSE_PATH`, `recipeinfo`). Licenses are sorted by package architecture there.

The layer stays: copying the 22-line recipe into our layer would lose TI's firmware updates (and with the layer still enabled give two `cc33xx-fw` at the same priority 6). After every `meta-ti` update, repeat `bitbake-layers show-appends`.

---

### Step 3. Firmware in the image, `wlan0`

**3.1.** In `beagley-ai-image.bb`, add `cc33xx-fw \` and `iw \` to `IMAGE_INSTALL:append` (the client and the rest come in Step 6), `make distro`, `make deploy`, boot.

**3.2.** On the board:

```sh
dmesg | grep -i -E 'cc33|regulatory|cfg80211'
ip link show wlan0
iw dev
iw reg get
iw phy phy0 info | grep -E 'Band|MHz' | head -n 20
ip link set wlan0 up
iw wlan0 scan | grep -E 'SSID|freq|signal' | head -n 30
```

```text
[   13.091182] cfg80211: Loading compiled-in X.509 certificates for regulatory database
[   15.447014] cc33xx_driver cc33xx.7.auto: Direct firmware load for ti-connectivity/cc33xx-nvs.bin failed with error -2
4: wlan0: <BROADCAST,MULTICAST> mtu 1500 qdisc noop qlen 1000
    link/ether 10:ca:bf:da:31:e4 brd ff:ff:ff:ff:ff:ff
```

No `FW download failed` any more; `-2` for the optional NVS file is harmless (the same on the TI image). `iw dev` shows `type managed`, `iw reg get` the world domain `country 00`. A new interface is administratively down (no `UP`, `qdisc noop`) and nobody brings it up yet, so the scan first fails with `command failed: Network is down (-100)` (`ENETDOWN`): `ip link set wlan0 up` before it.

---

### Step 4. Inside the driver: debugfs and a restart without reboot

**4.1.** The debugfs part of the driver is always built (`debugfs.o`), about 30 files in `/sys/kernel/debug/ieee80211/phy0/cc33xx/` (`debugfs.c:1898–1939`). The firmware version is printed only at the `DEBUG_BOOT` level (`main.c:5509`), so read it here:

```sh
D=/sys/kernel/debug/ieee80211/$(ls /sys/kernel/debug/ieee80211/ | head -n 1)/cc33xx
ls $D
cat $D/get_versions
```

**4.2.** Restart the driver: unbind and bind the SDIO controller. This powers the chip off, so it boots its firmware again. Put the interface down first:

```sh
ip link set wlan0 down
echo fa20000.mmc > /sys/bus/platform/drivers/sdhci-am654/unbind
echo fa20000.mmc > /sys/bus/platform/drivers/sdhci-am654/bind
dmesg | grep -i -E 'mmc2|cc33'
ip link show wlan0
```

`mmc2: card 0001 removed`, then `mmc2: new high speed SDIO card at address 0001`; `wlan0` comes back as a new interface (higher ifindex, down). Without the `down`, the unbind marks the card removed first, then the driver's `remove` closes the running interface and sends `cmd_role_disable` to the chip; the MMC core refuses it (`mmc_card_removed()` → `-ENOMEDIUM`, `core/core.c:343–344`), and `WARN_ON(ret)` in `cc33xx_sdio_raw_write()` (`sdio.c:106`) prints `WARNING ...`, `sdio write failed (-123)`. Harmless, but avoidable. `modprobe -r` / `modprobe` alone does not work: the chip stays powered and the second loader times out (`boot IRQ timeout`, `FW download failed`).

---

### Step 5. `wlan-mac`: factory, own or random MAC

The NVS file holds only a MAC address, exactly 6 bytes (`cc33xx_derive_mac_addresses()`, `main.c:5015–5101`): no file → the factory address from the chip eFuse (`get_device_info()`, `boot.c:255–281`); `00:00:00:00:00:01` → a random address at every probe; any other 6 bytes → that address; another size → ignored with a warning. From the base address the driver derives three Wi-Fi addresses (`CC33XX_NUM_MAC_ADDRESSES`; the 2nd and 3rd with the locally administered bit) and the Bluetooth address (base + 1, `cmd_set_bd_addr()`). The file is read only at probe, so the script writes it and restarts the driver as in 4.2.

**5.1.** `recipes-scripts/wlan-mac/files/wlan-mac` (the full script is in the layer):

```sh
# Write a MAC address as 6 raw bytes
write_nvs() {
	mkdir -p "${NVS%/*}"
	bytes=
	for h in $(echo "$1" | tr ':' ' '); do
		bytes="$bytes\\$(printf '%03o' $((0x$h)))"
	done
	printf "$bytes" > "$NVS"
}
```

`wlan-mac` shows the address and the mode; `factory` removes the file, `random` writes `...:01`, `set XX:XX:XX:XX:XX:XX` writes the address and refuses the two reserved values and multicast addresses (odd first byte). The bytes are written with POSIX octal escapes: our busybox has `printf` and `hexdump -e`, but no `xxd` and only a reduced `od`. Before the rebind the script stops `wpa_supplicant@wlan0` if it runs and puts the interface down, after it restores both (`IFF_UP` from `/sys/class/net/wlan0/flags`).

**5.2.** `recipes-scripts/wlan-mac/wlan-mac_1.0.bb` follows `power-watcher`: `inherit allarch`, `install -Dm 0755 ... ${D}${ROOT_HOME}/scripts/wlan-mac`, `FILES:${PN} = "${ROOT_HOME}/scripts/wlan-mac"`, and `RDEPENDS:${PN} = "cc33xx-fw"`. The NVS file itself belongs to no package: it is the state of one board.

**5.3.** With the image of Step 8:

```text
root@beagley-custom:~# /root/scripts/wlan-mac random
wlan0: b2:0b:5f:fe:db:d5, mode: random (NVS 00:00:00:00:00:01)
root@beagley-custom:~# /root/scripts/wlan-mac factory
wlan0: 10:ca:bf:da:31:e4, mode: factory (no /lib/firmware/ti-connectivity/cc33xx-nvs.bin)
```

---

### Step 6. Client at boot: `wpa_supplicant`, then `iwd`

The credentials are created on the board only. With `wpa_supplicant` we generated the configuration with `wpa_passphrase "<SSID>"` (password from stdin, then `sed -i '/#psk=/d'` removes the plain-text line), started it by hand, and then enabled the `wpa_supplicant@wlan0` instance from our recipe: a symlink in `multi-user.target.wants` (the template belongs to `wpa-supplicant`, so `SYSTEMD_SERVICE` of our recipe cannot enable it) and a drop-in with `ConditionPathExists=` so the unit is skipped cleanly without a configuration. Then we switched to `iwd` and kept it:

| | `wpa_supplicant` | `iwd` |
|---|---|---|
| Connect to a new network | `wpa_passphrase` → file, restart the unit | `iwctl`, interactive |
| Password stored in | `/etc/wpa_supplicant/wpa_supplicant-wlan0.conf` | `/var/lib/iwd/<SSID>.psk` |
| Our recipe needs | `.network`, instance symlink, drop-in | `.network` only, `iwd.service` is enabled by its recipe |
| Crypto | OpenSSL in user space | the kernel, through `AF_ALG` (Step 7) |

**6.1.** `recipes-connectivity/wlan-client/files/80-wlan0.network`:

```ini
# Wi-Fi client on wlan0 (CC33xx): DHCP from the access point
[Match]
Name=wlan0

[Link]
# Wi-Fi is optional: do not hold network-online.target without it
RequiredForOnline=no

[Network]
DHCP=yes

[DHCP]
# Higher than Ethernet (10, or 0 for the kernel ip= route with NFS root): the default route stays on eth0
RouteMetric=20
```

`80-wired.network` of systemd matches only `Type=ether`, so `wlan0` needs its own file. `wlan-client_1.0.bb` installs it to `${systemd_unitdir}/network/` with `RDEPENDS:${PN} = "iwd"` (no `wireless-regdb-static`, see the introduction); the image gets `iwd \` and `wlan-client \`.

**6.2.** Connect once, interactively; `iwd` keeps the network and reconnects at boot, and networkd gives the address:

```text
[iwd]# station wlan0 scan
[iwd]# station wlan0 get-networks
[iwd]# station wlan0 connect "<SSID>"
Passphrase: ********
[iwd]# station wlan0 show
```

At this point `iwd` did not start at all: Step 7.

---

### Step 7. `iwd` crashes the kernel: SA2UL

**7.1.** At boot: `[FAILED] Failed to start Wireless service` six times, and each time a kernel oops in the context of `iwd`; systemd sees `status=11/SEGV` and gives up (`Start request repeated too quickly`):

```text
Unable to handle kernel paging request at virtual address ffff0abac0000140
Internal error: Oops: 0000000096000145 [#2] PREEMPT_RT SMP
CPU: 0 UID: 0 PID: 320 Comm: iwd Tainted: G      D            6.12.57-beagley-ti #1
pc : dcache_inval_poc+0x28/0x58
x2 : 0000000000000040 x1 : ffff0abac0000140 x0 : ffff0abac0000000
Call trace:
 dcache_inval_poc+0x28/0x58
 dma_unmap_page_attrs+0x230/0x258
 sa_free_ctx_info+0xa8/0xd8
 sa_sha_cra_exit+0xe8/0xf8
 crypto_destroy_tfm+0xe8/0x110
 hash_release+0x1c/0x30
 alg_bind+0xe0/0x150
 __sys_bind+0x104/0x118
```

**7.2.** Reading it from the bottom: at start-up `iwd` probes the kernel hashes through an `AF_ALG` socket; `bind()` creates a hash object (tfm) and frees it unused. The highest-priority `sha256` is `sha256-sa2ul` (400, `sa2ul.c:3062`) of the SA2UL crypto accelerator (`CONFIG_CRYPTO_DEV_SA2UL=y`), against 200 for `sha256-ce`. In TI's `drivers/crypto/sa2ul.c` `sa_init_ctx_info()` (`:1160–1180`) takes the context buffer from a `mempool` without a DMA mapping (`sc_phys` stays 0); it is mapped only on first use, in `sa_init_sc()` (`:1125`). `sa_free_ctx_info()` (`:1152–1157`) unmaps unconditionally: `dma_unmap_single(dev, 0, SA_CTX_MAX_SZ, ...)`. SA2UL is not DMA-coherent, so the kernel invalidates the cache of "physical 0"; the DDR starts at `0x80000000`, address 0 is not in the linear map: `x0 = ffff0abac0000000`, size `0x160`. `wpa_supplicant` (OpenSSL) never hit this, and the kernel creates no such tfm at boot because the crypto self-tests are off (`CONFIG_CRYPTO_MANAGER_DISABLE_TESTS=y`).

**7.3.** A fix to pick? The bug came with TI's `92421691f077` "PENDING: drivers: crypto: sa2ul: Change dma_alloc_pool to mempool" (2025-07-21). `sa2ul.c` of BeagleBoard `v6.12.57-ti-arm64-r65` and TI `ti-linux-6.12.y` / `-cicd` is identical to ours; TI `ti-linux-6.18.y` and mainline still use `dma_pool_alloc()`, which returns the DMA address at once. Nothing to cherry-pick, and reverting would cross 15 later TI commits, so: a patch of our own. Optional check without a rebuild: `systemctl mask iwd`, reboot, `echo 40900000.crypto > /sys/bus/platform/drivers/saul-crypto/unbind`, `systemctl unmask iwd; systemctl start iwd` → `active`.

**7.4.** The patch, with `devtool` as in Lab 12:

```sh
make runcon
devtool modify linux-bb.org
cd /work/build/workspace/sources/linux-bb.org
```

```c
	if (ctx->sc) {
		memzero_explicit(ctx->sc, SA_CTX_MAX_SZ);
		/* sa_init_sc() maps the context on first use: a tfm freed before it has no mapping */
		if (ctx->sc_phys) {
			dma_unmap_single(dev, ctx->sc_phys, SA_CTX_MAX_SZ, DMA_BIDIRECTIONAL);
			ctx->sc_phys = 0;
		}
		mempool_free(ctx->sc, data->sc_pool);
		ctx->sc = NULL;
	}
```

A DMA address of SA2UL is never 0 (no IOMMU, DDR above `0x80000000`). Commit with a message that explains the chain and `Upstream-Status: Pending`, then `devtool finish linux-bb.org /repo`: it writes `recipes-kernel/linux/files/0001-crypto-sa2ul-do-not-unmap-a-context-that-was-never-m.patch` (numbered from 1 again, name cut by `git format-patch`) and adds it to `SRC_URI` of `linux-bb.org_%.bbappend`. After `make distro` and `make deploy`: 0 oops, `sha256-sa2ul` still registered with `priority : 400`, `iwd` `active`.

---

### Step 8. `iwd` re-creates the interface

**8.1.** After a rebind (Step 4, `wlan-mac`) the interface came back as `wlan2`, then `wlan3`, plus a `P2P-device`: by default `iwd` deletes the interface the driver created and creates its own. `80-wlan0.network` did not match, there was no address, and `iperf3` silently went over `eth0` (`ip route get 192.168.3.187` → `via 10.42.0.1 dev eth0`).

**8.2.** `iwd` 2.16 can keep the default interface: `[General] UseDefaultInterface=true` for all adapters (`src/manager.c:896–898`), or `[DriverQuirks] DefaultInterface=<driver>` for one driver (`src/wiphy.c:1920–1935`; the name comes from `/sys/class/ieee80211/phyN/device/driver`, `cc33xx_driver`). `iwd` already does it for `brcmfmac`, `rtl88*` and others (`wiphy.c:93–100`). We take the narrow one, `recipes-connectivity/wlan-client/files/main.conf`:

```ini
# iwd destroys the interface created by the driver and creates its own, and the new
# name (wlan2, wlan3...) does not match 80-wlan0.network after a driver restart
# (rebind of the SDIO controller). Keep the default interface for cc33xx.
[DriverQuirks]
DefaultInterface=cc33xx_driver
```

In `wlan-client_1.0.bb`:

```sh
    install -Dm 0644 ${S}/main.conf ${D}${sysconfdir}/iwd/main.conf

FILES:${PN} += "${systemd_unitdir}/network ${systemd_system_unitdir} ${sysconfdir}/iwd"

# A configuration file: a package update must not overwrite local changes
CONFFILES:${PN} += "${sysconfdir}/iwd/main.conf"
```

The `iwd` package ships no `/etc/iwd/main.conf`, so there is no conflict. The journal shows `Driver Flags: DefaultInterface` and `Wiphy phyN will only use the default interface`; after any number of rebinds the interface is `wlan0` and `routable (configured)`.

---

### Step 9. Throughput

**9.1.** `iperf3` from `meta-oe` in the image; on the host `iperf3 -s`. The first run ended after 9 s with `libgcc_s.so.1 must be installed for pthread_cancel to work` and `Aborted`: `iperf3` 3.18 stops its stream threads with `pthread_cancel()` (`iperf_client_api.c:758`, `:799`), and glibc `dlopen()`s `libgcc_s.so.1` for the stack unwinding. A `dlopen()` is not in `DT_NEEDED`, so no automatic dependency. `recipes-benchmark/iperf3/iperf3_%.bbappend`, as `libsoc` and `multipath-tools` in `meta-oe` do it:

```sh
# glibc dlopen()s libgcc_s.so.1 for pthread_cancel(), which iperf3 uses to stop
# its stream threads; a dlopen() dependency is not detected from DT_NEEDED
RDEPENDS:${PN} += "libgcc"
```

The manifest gets `libgcc1 aarch64 13.5.0` (the rpm name of `libgcc`).

**9.2.** On the board (`-R`: the host sends), check the route first with `ip route get`:

```sh
iperf3 -c 10.42.0.1 -t 10
iperf3 -c 10.42.0.1 -t 10 -R
iperf3 -c 192.168.3.187 -t 10
iperf3 -c 192.168.3.187 -t 10 -R
```

| Path (`receiver`, Mbit/s) | Board → host | Host → board |
|---|---|---|
| `eth0` → host USB-Ethernet adapter on USB 2.0 | 363 | 361 |
| `eth0` → host USB-Ethernet adapter on USB 3 (IPv6 link-local) | 927 | 869 |
| `usb0` → `192.168.7.1` (USB gadget, Lab 13) | 336 | 311 |
| `wlan0` → `192.168.3.187`, original driver | 34 | 15 |
| `wlan0`, with the patch of 9.4 | 50 | 36 |

Ethernet: a flat 363 with `Retr 0` is a fixed bottleneck, and `usb0` shows the same shelf. The host adapter `enx00e04c408328` links at 1000 Mbit/s (`r8152`), but sits on USB 2.0 (`cat $(readlink -f /sys/class/net/enx00e04c408328/device/..)/speed` → `480`) because of its cable: 300–380 Mbit/s is the USB 2.0 ceiling, not the board. On the second adapter of the host (`enx00e04c6800b7`, `speed` = `5000`) the board gives 927 Mbit/s up, the line rate of gigabit Ethernet for TCP over IPv6, and 869 down. That adapter has no `10.42.0.1` (only a link-local IPv4 from the host's netplan), so the test used IPv6 link-local addresses, which every interface has without any configuration, with SSH over `usb0` (`192.168.7.2`):

```sh
iperf3 -c fe80::2e0:4cff:fe68:b7%eth0 -t 10
iperf3 -c fe80::2e0:4cff:fe68:b7%eth0 -t 10 -R
```

`%eth0` is the scope: a link-local address is valid only on one link. Receiving costs the board more than sending: during `-R`, `top` shows 27 % `sirq` and the CPSW interrupt thread `irq/251-8000000` (on `PREEMPT_RT` interrupt handlers run as threads) at 21 %.

**9.3.** Wi-Fi download at a fifth of the radio rate. The radio was fine (`signal: -45 dBm`, `rx bitrate: 86.0 MBit/s HE-MCS 7`, channel 11, 20 MHz; the host is on 5 GHz, so the two hops share no airtime). Ruled out: mac80211 power save (`iw wlan0 set power_save off`), the chip's own ELP sleep (`sleep_auth` 2 → 0 in debugfs), the CPU (90 % idle), the SDIO bus (50 MHz, 4 bit, `/sys/kernel/debug/mmc2/ios`), TCP (UDP at 60 Mbit/s: 22 received, 58 % lost; 4 streams: the same). Left: the MAC layer. Without RX aggregation (A-MPDU) every frame goes alone with its preamble, gaps and ACK, ~20–30 Mbit/s of 86. TX aggregation is managed by the firmware (`main.c:4604–4613`), RX by the host, and `drivers/net/wireless/ti/cc33xx/init.c:65–67` refuses it:

```c
	/* BA is supported in STA/AP modes */
	wlvif->ba_support = (wlvif->bss_type != BSS_TYPE_AP_BSS &&
				wlvif->bss_type != BSS_TYPE_STA_BSS);
```

The expression is inverted against its comment and against `wlcore` (`wlcore/init.c:488–493`), which this driver derives from. With `ba_support` false, `cc33xx_op_ampdu_action()` returns `-EOPNOTSUPP` for `IEEE80211_AMPDU_RX_START` (`main.c:4556–4559`) and mac80211 declines the ADDBA of the access point.

**9.4.** Test before patching: a module built out of tree against the finished kernel build, in a scratch directory (no change to the kernel sources):

```sh
#!/bin/sh
set -e
W=/work/build/tmp/work/beagley_custom-poky-linux/linux-bb.org/6.12.57+git
export PATH=$W/recipe-sysroot-native/usr/bin/aarch64-poky-linux:$W/recipe-sysroot-native/usr/bin:$PATH
make -C $W/build M=/repo/lab20-logs/cc33xx-ba ARCH=arm64 CROSS_COMPILE=aarch64-poky-linux- \
	CC="aarch64-poky-linux-gcc -fuse-ld=bfd" LD=aarch64-poky-linux-ld.bfd modules
xz -f --check=crc32 --lzma2=dict=1MiB -k /repo/lab20-logs/cc33xx-ba/cc33xx.ko
```

`modinfo -F vermagic` must equal the kernel's (`6.12.57-beagley-ti SMP preempt_rt mod_unload aarch64`); the `.ko.xz` replaces the one in `/lib/modules/.../cc33xx/` (keep a copy), then the rebind of 4.2. The download went from 15 to 36 Mbit/s, UDP from 22 to 53, the upload from 34 to 50, without errors. Then the patch with `devtool` as in 7.4:

```c
	wlvif->ba_support = (wlvif->bss_type == BSS_TYPE_AP_BSS ||
				wlvif->bss_type == BSS_TYPE_STA_BSS);
```

**9.5.** Is it known? Our driver is identical to TI `ti-linux-6.12.y`; `ti-linux-6.18.y` and `-cicd` differ only in style and the new mac80211 API, with the same bug; mainline has no `cc33xx` (TI's series v1–v5 of 2024 was not merged). But TI ships the driver separately, as the CC33XX-LINUX-MPU package (an archive on ti.com, not a recipe and not a git repository), and its 1.0.2.17 (driver 1.7.4.257, firmware 1.7.14.389) has exactly this change (seen in the public port chargebyte/linux#34). So the patch is a backport: `Upstream-Status: Backport [TI CC33XX-LINUX-MPU 1.0.2.17]`, `0001-wifi-cc33xx-allow-RX-block-ack-sessions-in-STA-and-A.patch`, the third entry in `SRC_URI`. The newer firmware cannot be taken alone: 1.0.2.17 adds `vht_enable` to the configuration, its `cc33xx-conf.bin` is 1283 bytes, and our driver rejects anything but 1282 (`main.c:5624`).

---

### Dead ends

* **`head -30` on the board:** `head: invalid option -- '3'`. Busybox `head` knows only `head -n 30`.
* **Scanning a down interface:** `Network is down (-100)`; a fresh interface is down until a client or networkd brings it up.
* **`modprobe -r` to restart the driver:** the chip stays powered, `boot IRQ timeout`. Only the SDIO rebind powers it off.
* **`do_rootfs` failed with exit code 134:** `path mismatch [15 links]` in the pseudo log. Bitbake removes the old rootfs (`do_rootfs[cleandirs]`, `image.bbclass:272`) outside pseudo, the inode number was reused for the new `rootfs` directory, and pseudo aborted (128 + `SIGABRT`) rather than give it the owner of an old path. `make bb CMD="-c clean beagley-ai-image"`, then `make distro`.
* **Wi-Fi numbers over Ethernet:** after `iwd` renamed the interface, the "Wi-Fi" test gave 361 Mbit/s through `eth0`. Check `ip route get` before measuring.

---

🎯 The CC33xx Wi-Fi works from our image: one firmware recipe out of the four in `meta-ti-extras` (the rest is RF tuning, factory tests and demo scripts), `iwd` with a networkd `.network` file and a driver quirk that keeps the name `wlan0`, the credentials only on the board, and `wlan-mac` to choose a factory, own or random address through the 6-byte NVS file. Two kernel bugs of TI's vendor tree showed up on the way and are fixed by patches in our layer: SA2UL unmapped a DMA buffer it had never mapped, which oopsed the kernel as soon as `iwd` probed `AF_ALG`; and the cc33xx driver refused RX aggregation because of an inverted condition, a fix TI ships only in its separate driver package, which more than doubled the download rate. Ethernet reaches 927 Mbit/s once the host adapter runs at USB 3 speed; the first 363 Mbit/s were the USB 2.0 cable of the host.
