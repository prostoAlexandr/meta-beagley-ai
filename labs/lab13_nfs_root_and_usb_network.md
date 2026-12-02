In this lab we bring back the fast development cycle of Lab 2: the board boots the rootfs over NFS from the host, chosen from the U-Boot boot menu, so a rootfs change needs no SD card reflash. We look at who configures the network when the rootfs is on NFS and drop the useless `dummy0` interface from the kernel. Then we turn the USB-C port into a USB network device (gadget): our own configfs gadget, packaged as a recipe, with fixed MAC addresses and a DHCP server, so the host gets a network connection to the board over the same cable that powers it.

---

# Lab No. 13: NFS root from the boot menu and networking over USB-C

### Objectives

1. Add an `nfs` entry to `extlinux.conf`: kernel and DTB from the SD card, rootfs over NFS.
2. Understand who configures `eth0` on an NFS root: the kernel `ip=`, `systemd-network-generator` and networkd.
3. Remove `dummy0` with a kernel fragment and see why a built-in driver needs a new `Image`, not a new rootfs.
4. Find out which role the USB-C port (DWC3) takes and test it with the legacy `g_ether`.
5. Build our own configfs NCM gadget with fixed MAC addresses, started by `usb-gadget.target`, as a recipe in our layer.
6. Give the host an address over USB automatically with the networkd DHCP server.

---

### Theoretical introduction

**NFS root and the network.** With `root=/dev/nfs`, the kernel itself configures the interface from the `ip=` parameter (`CONFIG_IP_PNP`) before it mounts the rootfs. Later, systemd's `systemd-network-generator` reads the same `ip=` and writes `/run/systemd/network/70-eth0.network`, so networkd manages `eth0` too. When `/` is a network filesystem, networkd sets `KeepConfiguration=yes` by default and never removes the addresses the rootfs depends on. The two parsers read the second field of `ip=` differently: the kernel as `<server-ip>`, the generator (dracut syntax) as `<peer>`.

**USB gadget.** A UDC (USB Device Controller, `/sys/class/udc/`) is a controller in device mode. A gadget is a USB device described in software: the legacy way is a ready-made module (`g_ether`), the modern way is configfs (`/sys/kernel/config/usb_gadget/<name>/`): `mkdir` creates objects (gadget, strings, configuration, function), files hold the descriptors, a symlink puts a function into a configuration, and writing the UDC name into the `UDC` file binds the gadget to the controller. Only then does the controller pull up D+ and the host start enumeration.

**Who reacts to the cable.** The gadget is created once. Connect, disconnect and reset events are handled by the kernel: the DWC3 interrupts and the `ncm` function switch the carrier of `usb0`, as a cable does for `eth0`. User space sees it through netlink (networkd) or the UDC `state` file.

---

### Step 1. Boot menu entry `nfs`

The NFS server on the host and the `/nfs` export are set up as in Lab 2 (`10.42.0.0/24`, host `10.42.0.1`). Here `/nfs` is a symlink to `nfs/` in the repository root, which is listed in `.gitignore`.

Add a label to `recipes-bsp/extlinux-conf/files/extlinux.conf`, leaving `DEFAULT beagley`, `beagley` and `safe` as they are:

```text
LABEL nfs
    MENU LABEL BeagleY-AI (rootfs over NFS from 10.42.0.1)
    KERNEL ../Image
    FDT ../dtb/ti/k3-am67a-beagley-ai.dtb
    APPEND root=/dev/nfs rw nfsroot=10.42.0.1:/nfs,nfsvers=3,tcp ip=10.42.0.100::10.42.0.1:255.255.255.0:beagley-custom:eth0:off console=ttyS2,115200n8
```

* `ip=<client>:<server>:<gateway>:<netmask>:<hostname>:<device>:off`: static address, no DHCP in the kernel. The second field is **empty** on purpose: the kernel takes the server from `nfsroot=`, and `systemd-network-generator` would turn a value there into a second address `10.42.0.100 peer 10.42.0.1/32`.
* The kernel and the DTB still come from the FAT partition; only the rootfs comes over the network.

---

### Step 2. Remove `dummy0`

`networkctl list` showed a `dummy0` interface that matched `80-wired.network` (`Type=ether`, from poky's `systemd-conf`) and stayed in `configuring` forever. It comes from `CONFIG_DUMMY=y` in `bb.org_defconfig`: the built-in driver creates one dummy interface at boot. Nothing `select`s `DUMMY`, so a fragment line sticks (see Lab 11). At the end of `recipes-kernel/linux/files/disable-unused.cfg`:

```ini
# 20. Dummy network device: CONFIG_DUMMY=y creates dummy0 at boot,
#     and systemd's 80-wired.network (Type=ether) runs DHCP on it forever
# CONFIG_DUMMY is not set
```

```sh
kas-container shell kas-project.yml -c "bitbake linux-bb.org"
grep 'CONFIG_DUMMY[ =]' build/tmp/work/beagley_custom-poky-linux/linux-bb.org/6.12.57+git/build/.config
```

The driver was built in (`=y`), not a module, so a new rootfs alone cannot remove it: the new `Image` must reach the FAT partition. `CONFIG_X=n` would work the same (kconfig reads both forms as `n`), but a malformed `# ... is not set` line silently becomes a comment.

---

### Step 3. One build for the SD card and `/nfs`

```sh
kas-container build kas-project.yml
D=build/deploy-ti/images/beagley-custom
sudo bmaptool copy $D/beagley-ai-image-beagley-custom.rootfs.wic.xz /dev/sdX
sudo rm -rf /nfs/*
sudo tar xpf $D/beagley-ai-image-beagley-custom.rootfs.tar.xz -C /nfs
```

`Image` on the FAT partition and `/usr/lib/modules` in `/nfs` must come from the same build: the release string is `6.12.57-beagley-ti` in every build, so the kernel would not notice a mismatch. Pick `nfs` in the U-Boot menu. On the board:

```sh
cat /proc/cmdline                                # root=/dev/nfs ... nfsroot=10.42.0.1:/nfs
mount | grep ' / '                               # 10.42.0.1:/nfs on / type nfs (vers=3,proto=tcp)
zcat /proc/config.gz | grep 'CONFIG_DUMMY[ =]'   # # CONFIG_DUMMY is not set
networkctl list                                  # lo and eth0 only; eth0 routable / configured
networkctl status eth0                           # Network File: /run/systemd/network/70-eth0.network
```

`eth0` is `configured`, not `unmanaged`: `80-wired.network` does not match (`KernelCommandLine=!nfsroot`), but the generated `70-eth0.network` does. This is safe: it has `DHCP=no`, and on a network root networkd keeps the configuration (`KeepConfiguration=yes`, `path_is_network_fs("/")` in `networkd-manager.c`).

**Never replace `/nfs` while the board runs from it.** Switch the board off first (`poweroff`). Adding or editing a single file under a running board is fine.

---

### Step 4. The role of the USB-C port

`usb0` (USB-C) is a DWC3 controller (`snps,dwc3` at `0x31000000`, wrapper `ti,am62-usb`) with `dr_mode = "otg"` and `usb-role-switch` in the board DTS. The kernel has `CONFIG_USB_DWC3_DUAL_ROLE=y` and `CONFIG_USB_ROLE_SWITCH=y`. On the board:

```sh
ls /sys/class/udc/                                    # 31000000.usb
ls -l /sys/class/usb_role/                            # 31000000.usb-role-switch
ls /sys/bus/platform/devices/31000000.usb/of_node     # ... dr_mode ... usb-role-switch
cat /sys/kernel/debug/usb/31000000.usb/mode           # device
cat /sys/class/udc/31000000.usb/state                 # not attached
```

With `usb-role-switch`, `dwc3_setup_role_switch()` (`drivers/usb/dwc3/drd.c`) registers a role switch and sets the default role, `device` (no `role-switch-default-mode` in the DTS). There is no Type-C controller to change it later, so no `dr_mode = "peripheral"` override is needed. There is no `role` file in the role switch directory: the `usb_role` class shows it only when the driver sets `allow_userspace_control`, and dwc3 does not. The current role is in the dwc3 debugfs `mode` file. The UDC stays `not attached` until a gadget driver is bound.

---

### Step 5. Quick test with `g_ether`

On the host, keep `sudo dmesg -w` open. On the board:

```sh
modprobe g_ether                          # UDC state: configured; usb0  gadget  unmanaged
modprobe -r g_ether                       # free the UDC: it serves one gadget at a time
```

The host shows `0525:a4a2`, `cdc_ether` and a new `enx<MAC>` with a random MAC on every load. `usb0` is `unmanaged`: networkd matches `Type=` against the device type, which is `gadget` (`u_ether.c`), not `ether`.

---

### Step 6. Our own gadget through configfs

New recipe `recipes-connectivity/usb-gadget-network/`. The core of `files/usb-gadget-network.sh` (`start`; `stop` undoes it in reverse order, because configfs does not remove non-empty directories):

```sh
G=/sys/kernel/config/usb_gadget/beagley
DEV_ADDR=02:be:ac:00:00:02      # board side (usb0)
HOST_ADDR=02:be:ac:00:00:01     # PC side

mkdir "$G" && cd "$G"
echo 0x1d6b > idVendor          # Linux Foundation
echo 0x0104 > idProduct         # Multifunction Composite Gadget
mkdir strings/0x409             # serialnumber, manufacturer, product
mkdir configs/c.1 configs/c.1/strings/0x409
mkdir functions/ncm.usb0
echo "$DEV_ADDR" > functions/ncm.usb0/dev_addr
echo "$HOST_ADDR" > functions/ncm.usb0/host_addr
ln -s functions/ncm.usb0 configs/c.1/
echo "$(ls /sys/class/udc | head -n 1)" > UDC   # bind: the host sees the device from here on
```

* **`ncm`** needs no extra drivers on Linux, macOS and Windows 10/11.
* **Fixed MACs**, locally administered (`0x02`) unicast: the host interface is always `enx02beac000001`, so host-side settings (NAT, firewall) are written once.
* **`UDC`** is handled by `gadget_dev_desc_UDC_store()` (`drivers/usb/gadget/configfs.c`): a name binds (`usb_gadget_register_driver()`), an empty string unbinds, a second bind gives `-EBUSY`.

`files/usb-gadget-network.service`:

```ini
[Unit]
Description=USB NCM network gadget on the USB-C port
Requires=sys-kernel-config.mount
After=sys-kernel-config.mount

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/bin/usb-gadget-network start
ExecStop=/usr/bin/usb-gadget-network stop

[Install]
WantedBy=usb-gadget.target
```

`usb-gadget-network_1.0.bb`:

```bitbake
SUMMARY = "USB NCM network gadget on the BeagleY-AI USB-C port (configfs)"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = " \
    file://usb-gadget-network.sh \
    file://usb-gadget-network.service \
"
S = "${WORKDIR}"

inherit systemd
SYSTEMD_SERVICE:${PN} = "usb-gadget-network.service"
SYSTEMD_AUTO_ENABLE:${PN} = "enable"

do_install() {
    install -Dm 0755 ${S}/usb-gadget-network.sh ${D}${bindir}/usb-gadget-network
    install -Dm 0644 ${S}/usb-gadget-network.service ${D}${systemd_system_unitdir}/usb-gadget-network.service
}
```

Add `usb-gadget-network` to `IMAGE_INSTALL:append` in `beagley-ai-image.bb`. Build the image, switch the board off, unpack the rootfs into `/nfs` (Step 3, no SD card reflash: the kernel did not change) and boot `nfs`. On the board:

```sh
systemctl status usb-gadget-network --no-pager        # active (exited)
cat /sys/kernel/config/usb_gadget/beagley/UDC         # 31000000.usb
ip link show usb0                                     # link/ether 02:be:ac:00:00:02
```

On the host: `lsusb | grep 1d6b:0104`, `cdc_ncm` in `dmesg` and `enx02beac000001`, the same after every reboot.

---

### Step 7. How the service and the cable are connected

The service runs once at boot and exits:

```text
dwc3 probe → UDC 31000000.usb → uevent → udev 99-systemd.rules:
  SUBSYSTEM=="udc", TAG+="systemd", ENV{SYSTEMD_WANTS}+="usb-gadget.target"
→ usb-gadget.target → /etc/systemd/system/usb-gadget.target.wants/usb-gadget-network.service
→ usb-gadget-network start → configfs → bind → exit
```

The symlink in `usb-gadget.target.wants/` is created at `do_rootfs` by `systemctl enable` (`inherit systemd`, `SYSTEMD_AUTO_ENABLE`), from `WantedBy=` in `[Install]`. Check it with `udevadm info /sys/class/udc/31000000.usb | grep -E 'TAGS|SYSTEMD_WANTS'`.

Then watch the link while you unplug and plug the **dock → host** cable. Do not unplug the USB-C cable from the board: it also powers it.

```sh
watch -n 1 'cat /sys/class/udc/31000000.usb/state; cat /sys/class/net/usb0/carrier'
```

| Cable dock → host | UDC `state` | `usb0` carrier | In the kernel |
|---|---|---|---|
| plugged | `configured` | `1` | `ncm_set_alt()` → `gether_connect()` → `netif_carrier_on()` |
| unplugged | `not attached` | `0` | `DWC3_DEVICE_EVENT_DISCONNECT` → `ncm_disable()` → `gether_disconnect()` |

`usb0` never disappears and the service status does not change: only the carrier does.

---

### Step 8. Addresses over USB: the networkd DHCP server

`files/70-usb-gadget.network`:

```ini
[Match]
Name=usb0

[Link]
RequiredForOnline=no

[Network]
Address=192.168.7.2/24
DHCPServer=yes

[DHCPServer]
EmitRouter=no
EmitDNS=no

[DHCPServerStaticLease]
MACAddress=02:be:ac:00:00:01
Address=192.168.7.1
```

* `DHCPServerStaticLease`: the host MAC is fixed, so the host always gets `192.168.7.1`.
* `EmitRouter=no`, `EmitDNS=no`: both default to `yes`, and the host would route its default traffic through the board.
* `RequiredForOnline=no`: without the host cable, `usb0` must not hold `network-online.target`.

Test it before packaging: copy the file into `/nfs/etc/systemd/network/` on the host and run `networkctl reload` on the board. Then add it to the recipe:

```bitbake
SRC_URI += "file://70-usb-gadget.network"
# in do_install
install -Dm 0644 ${S}/70-usb-gadget.network ${D}${systemd_unitdir}/network/70-usb-gadget.network

# /usr/lib/systemd/network is not in the default FILES:${PN}
FILES:${PN} += "${systemd_unitdir}/network"
```

Without the `FILES` line the build stops with the QA error `installed-vs-shipped`. Rebuild **the image**, check the tarball (`tar tJf $D/beagley-ai-image-beagley-custom.rootfs.tar.xz | grep 70-usb-gadget`), switch the board off and redeploy `/nfs`. Then:

```sh
networkctl status usb0                    # board: Network File: /usr/lib/systemd/network/70-usb-gadget.network
ip -4 addr show enx02beac000001           # host: inet 192.168.7.1/24
ip route | grep -E 'default|192\.168\.7'  # host: no default route via 192.168.7.2
ssh root@192.168.7.2
```

---

### Step 9. SSH host key after every deployment

After each `/nfs` redeploy, `ssh` refuses with `REMOTE HOST IDENTIFICATION HAS CHANGED`. The image has no host key: poky's `dropbearkey.service` creates `/etc/dropbear/dropbear_rsa_host_key` at first boot, and unpacking the rootfs removes it. The SD rootfs has its own key on the same `192.168.7.2`. For a board on a direct cable, do not store its key on the host. In `~/.ssh/config` (not in the repository):

```text
Host beagley-usb
    HostName 192.168.7.2
Host beagley-eth
    HostName 10.42.0.100
Host beagley-usb beagley-eth 192.168.7.2 10.42.0.100
    User root
    StrictHostKeyChecking no
    UserKnownHostsFile /dev/null
    LogLevel ERROR
```

This turns off the man-in-the-middle check for these addresses only: never put it under `Host *`.

---

### Pitfalls on the way

* **`rm -rf /nfs/*` under a running board:** the directories `proc`, `sys`, `dev`, `run` became new objects on the server, the NFS client invalidated them and the kernel detached the filesystems mounted on them. `/proc` was empty and `systemctl` said `System has not been booted with systemd`. Recovery: `reboot -ff` or `echo b > /proc/sysrq-trigger`.
* **`bitbake <recipe>` is not a new image:** the package had the `.network` file, but the rootfs tarball was still the old one. Check the tarball before unpacking.
* **`find /proc/device-tree` finds nothing:** it is a symlink to `/sys/firmware/devicetree/base`, and `find` does not follow a symlink given as the start point. Use `/sys/bus/platform/devices/<dev>/of_node`.
* **`Driver: g_ether` on our configfs `usb0`:** `u_ether.c` reports this name for every gadget network interface; it is not the legacy module.

---

🎯 The board boots its rootfs over NFS from a menu entry, so a rootfs change is a rebuild and an unpack instead of an SD card reflash, and the kernel no longer creates `dummy0`. The USB-C port is a USB network device built from configfs by a recipe of our layer: the host always sees the same `enx02beac000001` interface, gets `192.168.7.1` from the board's DHCP server, and `ssh` works over USB and Ethernet.
