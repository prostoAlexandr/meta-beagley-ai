In this lab we take a full snapshot of the running system before changing anything: the UART boot log, the journal, the systemd units, the loaded modules and the CPU, clock and power-domain state. Then we read it file by file, find what runs without our choice, and fix it in the layer. The snapshot showed three logging paths that fight over `/dev/log`, kernel messages stored twice, lost syslog forwards and kernel audit records on the console that nobody asked for. We remove the busybox syslog daemons through a distro variable and configure journald with a drop-in from a `.bbappend`.

---

# Lab No. 17: Boot-time services audit and logging

### Objectives

1. Take a reproducible snapshot of the system on the board: logs, units, modules, CPU and power state.
2. Read each file of the snapshot: where the data comes from, what to look for, what our board shows.
3. Find out where the `audit:` lines on the console and the duplicated kernel messages come from, with the source lines that explain them.
4. Fix it with Yocto means (distro variable, `.bbappend`), not by editing the rootfs, and verify on the board.

---

### Theoretical introduction

**A snapshot first, changes later.** Every claim about the system is checked against a file taken from the board and against the source line that explains it. The board runs the current image unchanged, with fixed conditions (SD card, extlinux label `safe`, only UART and power connected), and everything is written to files, so the analysis does not depend on one terminal session.

**Logging in a systemd system.** journald is the collector: it reads the kernel log (`/dev/kmsg`), the stdout/stderr of services, and `syslog()` messages from programs through `/dev/log`, a symlink to its socket `/run/systemd/journal/dev-log`. A classic syslog daemon is meant to sit **behind** journald: journald forwards copies (`ForwardToSyslog=yes`) to `/run/systemd/journal/syslog` (`syslog.socket`), and the daemon receives that socket from systemd (`sd_listen_fds()`). rsyslog and syslog-ng do this; busybox syslogd does not. What our image did:

```text
program ── syslog() ──► /dev/log ──► /run/systemd/journal/dev-log
                                       ├─ before syslogd starts: journald socket ──► journal
                                       └─ after: busybox syslogd socket ──► /var/log/messages
services ── stdout/stderr ──► journald ──► journal
kernel ── /dev/kmsg ──► journald ──► journal ("kernel:")
kernel ── busybox klogd ── syslog() ──► /dev/log ──► journal again ("kernel[296]:")
journald ── ForwardToSyslog=yes ──► /run/systemd/journal/syslog ──► nobody reads: "missed"
```

busybox syslogd and klogd come from the `busybox-syslog` package, which we never chose: `default-providers.inc:31` sets `VIRTUAL-RUNTIME_base-utils-syslog ?= "busybox-syslog"` and `packagegroup-core-boot.bb:38` puts it into `RRECOMMENDS`. Both the journal (`/run/log/journal`) and `/var/log` (a symlink to `volatile/log` on tmpfs) live in RAM.

**Kernel audit.** The audit subsystem logs security events ("who did what"). It starts disabled (`audit_enabled=0`). journald turns it on: `Audit=` defaults to `yes` (`journald-server.c:2468`), and after joining the audit socket it sends `AUDIT_SET` (`journald-audit.c:544–549`). With no `auditd` registered, the kernel prints every record with `kauditd_printk_skb()` (`kernel/audit.c:540`) at `KERN_NOTICE`, and console level 7 sends it to the UART. Our records: `1334` (systemd loads and unloads BPF programs for cgroup device control) and, at login, `1006 LOGIN` + `1300 SYSCALL` (`write` to `/proc/self/loginuid`) + `1327 PROCTITLE`. Audit itself is the topic of a planned lab.

---

### Step 1. Test bench and UART capture

Write the current image to the card (`make sd SD=sdX`). Connect only the USB-UART and power: an Ethernet cable changes the system state (link up, PHY active). Capture the console to a file from the first line:

```sh
mkdir -p lab17-logs
minicom -D /dev/ttyUSB0 -b 115200 -C lab17-logs/uart-boot-before.log
```

`Ctrl-A N` in minicom adds timestamps. Boot with the extlinux label `safe` (base DTB, no overlays: no LCD driver, no LED changes), so the snapshot does not depend on our overlays. Log in and leave the board idle for 2 minutes.

---

### Step 2. Take the snapshot

All files go to `~/lab17/before/` on the SD card, in the same boot. `systemd-analyze` is not in the image, but systemd writes `Startup finished in ...` to the journal. If `/sys/kernel/debug` is empty, run `mount -t debugfs none /sys/kernel/debug` first.

**2.1.** [board] Logs and boot time:

```sh
mkdir -p ~/lab17/before && cd ~/lab17/before
cat /proc/cmdline > cmdline.txt
uname -a > uname.txt
dmesg > dmesg.txt
journalctl -b -o short-monotonic --no-pager > journal.txt
journalctl -b --no-pager | grep 'Startup finished' > startup.txt
cat /proc/sys/kernel/printk > printk.txt
ls -l /etc/systemd/journald.conf /etc/systemd/journald.conf.d /usr/lib/systemd/journald.conf.d > journald-files.txt 2>&1
cat /etc/systemd/journald.conf /usr/lib/systemd/journald.conf.d/* > journald-conf.txt 2>&1
systemctl status systemd-journald systemd-journald-audit.socket --no-pager > journald-status.txt 2>&1
ls /var/log > varlog.txt 2>&1
```

**2.2.** [board] Units, processes and modules:

```sh
systemctl list-unit-files --no-pager > unit-files.txt
systemctl list-unit-files --state=enabled --no-pager > enabled.txt
systemctl list-units --all --no-pager > units-all.txt
systemctl list-units --type=service --state=running --no-pager > running.txt
systemctl --failed --no-pager > failed.txt
ls -l /etc/systemd/system/*.wants /usr/lib/systemd/system/*.wants > wants.txt
top -b -n 1 > top.txt
lsmod > lsmod.txt
```

**2.3.** [board] CPU, clocks, power domains, remote cores, temperature, interrupts:

```sh
ls -R /sys/devices/system/cpu/cpufreq > cpufreq.txt 2>&1
ls -R /sys/devices/system/cpu/cpuidle /sys/devices/system/cpu/cpu0/cpuidle > cpuidle.txt 2>&1
cat /sys/devices/system/cpu/cpuidle/current_driver >> cpuidle.txt 2>&1
cat /sys/kernel/debug/clk/clk_summary > clk_summary.txt 2>&1
cat /sys/kernel/debug/pm_genpd/pm_genpd_summary > pm_genpd_summary.txt 2>&1
grep . /sys/class/remoteproc/remoteproc*/name /sys/class/remoteproc/remoteproc*/state /sys/class/remoteproc/remoteproc*/firmware > remoteproc.txt 2>&1
grep . /sys/class/thermal/thermal_zone*/type /sys/class/thermal/thermal_zone*/temp > thermal.txt 2>&1
cat /proc/interrupts > interrupts.txt
sleep 10; cat /proc/interrupts > interrupts-10s.txt
```

The difference of the two `/proc/interrupts` copies shows what wakes the CPUs in idle. Divide by the real interval, taken from the file times (`ls --full-time` on the host), not by 10 (see "Dead ends").

**2.4.** [board] → [host] `sync; poweroff`, then copy the snapshot from the card's rootfs, mounted read-only:

```sh
sudo mount -o ro /dev/sdX2 /mnt
cp -r /mnt/home/root/lab17/before lab17-logs/
sudo umount /mnt
```

---

### Step 3. Read the snapshot

| File | What it shows | What our board showed |
|---|---|---|
| `cmdline.txt` | kernel command line from extlinux `APPEND` | `root=/dev/mmcblk1p2 ... console=ttyS2,115200n8`: no `audit=`, no `loglevel=`, so both are at their defaults |
| `uname.txt` | kernel version and build flags | `6.12.57-beagley-ti #1 SMP PREEMPT_RT` |
| `startup.txt` | systemd's own boot time | `4.721s (kernel) + 5.607s (userspace) = 10.328s` |
| `printk.txt` | console level, default level, minimum, boot level | `7 4 1 7`: everything except `KERN_DEBUG` goes to the UART, so `KERN_NOTICE` audit records do too |
| `dmesg.txt` | kernel ring buffer | audit: `initializing netlink subsys (disabled)`, then `type=1334` records; firmware not found for the C7x/R5F cores and `cc33xx` Wi-Fi (next labs) |
| `journal.txt` | all sources of this boot, time from kernel start | every kernel message **twice**: 537 lines `kernel:` (journald reads `/dev/kmsg`) and 594 lines `kernel[296]:`; PID 296 is `/usr/sbin/klogd -n` in `top.txt` |
| `journald-conf.txt` | effective journald settings | `journald.conf` all commented out; one drop-in `/usr/lib/systemd/journald.conf.d/00-systemd-conf.conf` from poky `systemd-conf`: `ForwardToSyslog=yes`, `RuntimeMaxUse=64M` |
| `journald-status.txt` | journald, its sockets, last lines | `TriggeredBy: systemd-journald-audit.socket` (`Listen: audit 1 (Netlink)`); `Forwarding to syslog missed 208 messages` |
| `varlog.txt` | file logs | `messages`: a third copy, from busybox syslogd |
| `enabled.txt` | units that start without us | 19, among them `busybox-syslog`, `busybox-klogd`, `systemd-journald-audit.socket`, `getty@` (tty1 = HDMI), networkd/resolved/timesyncd, our `usb-gadget-network` |
| `wants.txt` | `*.wants/` symlinks: who pulls a unit | `systemd-journald.service.wants/systemd-journald-audit.socket` (static, from the systemd package) |
| `units-all.txt` | every loaded unit, including `not-found` | `not-found` `auditd.service`, `plymouth-*` etc.: references from other units' `After=`/`Wants=`, not errors |
| `failed.txt`, `top.txt` | failed units, CPU use | nothing failed; 97 % idle, nothing spins |
| `lsmod.txt` | modules loaded by udev from DT `MODALIAS` | 53 of 2224 installed: Wi-Fi, Bluetooth, HDMI audio, VPU/JPEG, remoteproc, OP-TEE, `pwm_fan` |
| `cpufreq.txt` … `interrupts*.txt` | CPU frequency and idle, clocks, power domains, remote cores, temperature, interrupt rate | the input data of the planned lab "CPU frequency scaling and idle states" (the numbers are there) |

So the snapshot points at two problems in the logging: kernel messages twice in the journal, and lost forwards.

---

### Step 4. Find where `syslog()` goes

**4.1.** [board] Where `/dev/log` points and where the logs are stored:

```sh
ls -l /dev/log                       # -> /run/systemd/journal/dev-log
mount | grep /var/volatile           # tmpfs
wc -l /var/log/messages              # 8
```

**4.2.** [board] Send one message through `syslog()` and look for it in both places:

```sh
logger -t lab17 "syslog test"
grep lab17 /var/log/messages          # found
journalctl -b -t lab17 --no-pager     # -- No entries --
cat /var/log/messages                 # "syslogd started", then only login/PAM (authpriv) lines
journalctl -b -u systemd-journald --no-pager | grep -i missed
```

The cause is in `busybox-1.36.1/sysklogd/syslogd.c:961–985` (`create_socket()`): syslogd follows the `/dev/log` symlink (`xmalloc_follow_symlinks()`), **unlinks** journald's socket and binds its own in its place. It never calls `sd_listen_fds()`, so `Sockets=syslog.socket` in `busybox-syslog.service` gives it nothing. After syslogd starts, login, PAM and dropbear messages reach only `/var/log/messages`. klogd, started earlier, had already sent the whole kernel buffer to journald: the 594 duplicates. Nobody reads `syslog.socket`, so `sendmsg()` returns `EAGAIN` and journald counts a miss (`journald-syslog.c:79–86`) for every forward, until power-off.

---

### Step 5. Decide what stays

| What | Package | Pulled by | Decision |
|---|---|---|---|
| `busybox-syslog.service` (syslogd) | `busybox-syslog` | `packagegroup-core-boot` `RRECOMMENDS` via `VIRTUAL-RUNTIME_base-utils-syslog` | remove: takes `/dev/log` away from journald |
| `busybox-klogd.service` | `busybox-syslog` | `Also=` in `busybox-syslog.service` | remove: duplicates `/dev/kmsg` |
| kernel audit (`Audit=yes`) | `systemd` | journald default | `Audit=no`: no `auditd`, records only reach the console |
| `ForwardToSyslog=yes` | `systemd-conf` | poky drop-in | `no`: no syslog daemon left |
| networkd, resolved, timesyncd | `systemd` | poky | keep: NFS, Ethernet, USB gadget |
| Wi-Fi, BT, audio, VPU, remoteproc modules | `kernel-modules` | our image + udev | keep: the TI firmware lab needs them |

---

### Step 6. Fix it in the layer

**6.1.** [host] No busybox syslog daemons. At the end of `conf/distro/beagley-distro.conf`:

```sh
# Use the systemd journal only: busybox syslogd takes /dev/log away from journald
VIRTUAL-RUNTIME_base-utils-syslog = ""
```

Check that `busybox-syslog` is gone from the packagegroup:

```sh
make bb CMD="-e packagegroup-core-boot | grep ^RRECOMMENDS:packagegroup-core-boot="
```

**6.2.** [host] A journald drop-in. `recipes-core/systemd/files/journald-beagley.conf`:

```ini
[Journal]
# No auditd on the board: do not let journald switch kernel auditing on
Audit=no
# No syslog daemon in the image
ForwardToSyslog=no
```

`recipes-core/systemd/systemd-conf_%.bbappend`:

```sh
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"

SRC_URI:append = " file://journald-beagley.conf"

do_install:append() {
	install -D -m0644 ${WORKDIR}/journald-beagley.conf ${D}${systemd_unitdir}/journald.conf.d/10-beagley.conf
}
```

Drop-ins are read in name order and a later one overrides an earlier one, so `10-beagley.conf` beats `ForwardToSyslog=yes` of `00-systemd-conf.conf`. `FILES:${PN}` of `systemd-conf_1.0.bb` already takes the whole `journald.conf.d/`.

**6.3.** [host] Build and check:

```sh
make bb CMD="systemd-conf"
ls build/tmp/work/beagley_custom-poky-linux/systemd-conf/1.0/image/usr/lib/systemd/journald.conf.d/
# 00-systemd-conf.conf  10-beagley.conf
make distro
grep -c busybox-syslog build/deploy-ti/images/beagley-custom/beagley-ai-image-beagley-custom.rootfs.manifest
# 0
```

---

### Step 7. Check on the board

Write the new image to the card, boot `safe` and repeat the test of Step 4:

```sh
ls -l /var/log/messages                           # No such file or directory
logger -t lab17 "syslog test"
journalctl -b -t lab17 --no-pager                 # lab17[355]: syslog test
journalctl -b --no-pager | grep -c 'kernel\['     # 0
journalctl -b --no-pager | grep -iE 'missed|audit'
```

The last command prints only five lines: the two kernel lines at 0.08 s (`initializing netlink subsys (disabled)`, `type=2000 ... audit_enabled=0`), the systemd version line (`-AUDIT`), `Listening on Journal Audit Socket.` and `Collecting audit messages is enabled.`. The audit socket stays: `Audit=no` switches kernel auditing off, it does not stop journald from collecting (`journald-server.c:2652–2657`, `man journald.conf`). No `BPF`, `1006` or `1300` records, no `missed`. The UART console after login is clean.

---

### Dead ends

* **Waiting for a `type=1305` record** (audit configuration change) to prove that journald switched audit on: there is none. `audit_do_config_change()` (`kernel/audit.c:402–417`) logs only if audit is **already** on, and at the OFF → ON switch it is still off. journald logs its `AUDIT_SET` only at `debug` level.
* **The fan "spun at 6000 rpm":** 2057 tachometer interrupts between the two `/proc/interrupts` copies, divided by 10 s. The file times showed 13.9 s (`sleep 10` plus typing): 148 per second, ~4440 rpm, the same as `fan1_input`. Always take the interval from the timestamps, not from the `sleep`.

---

🎯 We took a full snapshot of the board in one boot and read it file by file, each finding tied to the source line that explains it. The image ran three logging paths at once: busybox syslogd took `/dev/log` away from journald, klogd stored every kernel message twice, journald lost every forward to a socket nobody read, and journald switched on kernel audit whose records went only to the console. Now `VIRTUAL-RUNTIME_base-utils-syslog = ""` in our distro and a journald drop-in from a `systemd-conf` `.bbappend` leave one collector and one complete journal, with a clean console. The current and CPU data of the snapshot moved to the planned lab on CPU frequency scaling and idle states.
