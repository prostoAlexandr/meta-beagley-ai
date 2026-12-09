In this lab we let Linux manage the A53 cores of the BeagleY-AI. First we split the idle current by source without a rebuild, then we read which speed grade our AM67A is and what the firmware allows. We enable frequency scaling (cpufreq) with a Device Tree overlay of our own, measure the current, speed and frequency behaviour of the governors, find out why there are no idle states deeper than `WFI`, and add the CPUs as a passive cooling device of the thermal zone. The measurement helper becomes a small recipe of the image.

---

# Lab No. 18: CPU power management: cpufreq, cpuidle and thermal

### Objectives

1. Split the idle current above U-Boot by source (fan, Ethernet PHY, cores, peripherals).
2. Find the speed grade of the chip and the highest allowed A53 frequency.
3. Enable cpufreq with an overlay in `beagley-overlays`, without a kernel patch.
4. Measure current, speed and frequency statistics per frequency and governor, and choose the default governor.
5. Check what the PSCI firmware offers for cpuidle.
6. Add the CPUs as a passive cooling device of the `main0` thermal zone and test it.
7. Ship the measurement script in the image.

---

### Theoretical introduction

**Power.** `P ≈ C·V²·f + leakage`. An OPP (operating performance point) is a frequency with its voltage. Here the voltage is fixed: `VDD_CORE` of the SoC comes from a separate TPS62872 buck (0.85 V at boot, BeagleBoard.org *Design and Specifications*), which Linux does not control (no DT node, no `cpu-supply`), and the AM67A has no dynamic voltage scaling. So only the frequency changes, and only the dynamic part of the cores' power scales with it.

**Speed grade.** The J722S/AM67A has two bins: J (0.75 V, up to 1.25 GHz) and K (0.85 V, up to 1.4 GHz). The bin is not in the eFuse, so it is fixed in the DT (upstream patch "arm64: dts: ti: k3-j722s: add OPP table", M. Walle, 2025: 200–1250 MHz in `k3-j722s.dtsi`, plus 1.4 GHz in `k3-am67a-beagley-ai.dts`). Our kernel 6.12.57 does not have it: the CPU nodes of `k3-j722s.dtsi:46–105` have no `operating-points-v2` and no `#cooling-cells`; the cores run at a fixed 1.2 GHz set by the boot chain.

**Who changes the frequency:**

| Part | What it is | Here |
|---|---|---|
| Scheduler | decides which task runs on which core and tracks the load of each core | — |
| cpufreq governor | the algorithm that **chooses** the frequency | `performance` (always max) by default; `schedutil`, `ondemand`, `powersave`, `userspace` at run time |
| Policy | a group of CPUs with one common frequency and its settings: governor, current frequency, limits `scaling_min_freq`/`scaling_max_freq`; `/sys/devices/system/cpu/cpufreq/policyN` | one `policy0` for CPUs 0–3 (one PLL, `opp-shared`) |
| OPP table | allowed frequencies in the DT | our overlay: 200 MHz … 1.4 GHz |
| cpufreq driver | **executes** the choice: sets the clock | `cpufreq-dt` (`=m`, loaded by udev) |
| `clk` + `sci-clk` | clock framework and the driver that turns a rate into TI SCI messages | 3 messages per change: `get_best_match_freq`, `set_freq`, `get_freq` (`sci-clk.c:182`, `:218`, `:148`) |
| TI SCI | message protocol to the firmware, through the secure proxy mailbox (IRQ 19) | — |
| Device Manager (DM) | firmware on the WKUP R5F core; owns clocks and power of the SoC and reprograms the A53 PLL | Linux only asks |

**Who watches the temperature:**

| Part | What it is | Here |
|---|---|---|
| Sensor and thermal zone | a sensor of the SoC and its zone with trip points from the DT | `main0`: 40/48/60 °C fan levels, 95 °C CPU (added in Step 8), 125 °C shutdown |
| Thermal governor | the zone's algorithm: how much to cool at each poll | `step_wise` |
| Cooling device | active: adds cooling; passive: reduces heat | `pwm-fan` (states 0–4), `cpufreq-cpu0` (states 0–6) |

The chains meet in the policy: the frequency is the cpufreq governor's choice, capped by `scaling_max_freq`, which the thermal side lowers.

**How `cpufreq-dt` gets bound.** `cpufreq_dt_platdev_init()` (`drivers/cpufreq/cpufreq-dt-platdev.c:215–240`) creates the `cpufreq-dt` device if CPU 0 has `operating-points-v2` and the root compatible is not in the blocklist (`:105`). Our root is `"beagle,am67a-beagley-ai", "ti,j722s"`: not in the blocklist and not in `ti-cpufreq.c` either, so an OPP table in an overlay is enough. Do not copy the AM62P table (`k3-am62p5.dtsi:103–145`): its OPPs carry `opp-supported-hw`, and without `ti-cpufreq` setting `supported_hw` they are all dropped (`drivers/opp/of.c:571–581`).

---

### Step 1. Test bench and baseline

Same conditions as Lab 17: SD card, only USB-UART and power through a USB-C tester, no Ethernet cable; wait until the temperature is steady before reading the tester. Raw logs go to `lab18-logs/` (not in git). On the board, write the script of Step 10.1 to `~/lab18/pm` (`cat > ~/lab18/pm << 'EOF'` … `EOF`, `chmod +x`): one line with governor, frequency, `clk:135:0`, three temperatures, fan level and rpm.

**1.1.** [board] Boot the label `safe`, wait ~5 min, then idle, 4 cores loaded, and a fixed piece of work:

```sh
~/lab18/pm
for i in 1 2 3 4; do yes > /dev/null & done
sleep 60; ~/lab18/pm
killall yes
time sh -c 'dd if=/dev/zero bs=1M count=2048 2>/dev/null | md5sum'
```

| State (1.2 GHz, no cpufreq) | A | W | °C zone 0/1/2 | fan |
|---|---|---|---|---|
| U-Boot prompt | 0.51–0.52 | — | — | — |
| Linux idle, steady | 0.87 | 4.43 | 49 / 50.3 / 51.2 | 2, ~4430 rpm |
| 4×`yes` | 0.97 | 4.93 | — | 2 |
| `dd \| md5sum`: `real` 31.19 s (`user` 25.81, `sys` 13.86: ~1.3 cores) | 0.91 | ~4.6 | — | 2 |

---

### Step 2. Where the idle current goes

The effects are tens of mA, as much as one fan level, so the fan is fixed at level 2 for the measurements (`cur_state` is writable, `drivers/thermal/thermal_sysfs.c:542–561`). While the zone is `disabled` the kernel does not watch the temperature, so no load; a reboot enables it again.

**2.1.** [board] Fix the fan:

```sh
Z=$(dirname $(grep -l main0 /sys/class/thermal/thermal_zone*/type))
for c in /sys/class/thermal/cooling_device*; do [ "$(cat $c/type)" = pwm-fan ] && F=$c; done
echo disabled > $Z/mode
echo 2 > $F/cur_state
```

**2.2.** [board] Switch things off one by one, 60 s each, then undo:

```sh
ip link set eth0 down
for n in 1 2 3; do echo 0 > /sys/devices/system/cpu/cpu$n/online; done
D=$(readlink -f /sys/bus/platform/devices/f900000.usb/driver); echo f900000.usb > $D/unbind
```

| Off | A | Δ |
|---|---|---|
| nothing (reference) | 0.87 | — |
| `eth0` down (DP83867 PHY) | 0.80 | **−70 mA** |
| CPUs 1–3 offline (`psci: CPUn killed`) | 0.87 | < 10 mA |
| USB0 `f900000.usb` | 0.87 | < 10 mA |

Of the ~350 mA above U-Boot: PHY 70 mA, fan 50–60 mA (Lab 17); the cores are not a consumer in idle: in `WFI` their clock is stopped, and even switching them off (`CPU_OFF`, `k3_psci.c:86`) saves less than the tester resolution. The PCIe controller cannot be unbound (`.suppress_bind_attrs = true`, `pci-j721e.c:754`: no `unbind` file). Unbinding USB1 (`cdns3-ti`) crashed the kernel in `kfree()` from `device_link_release_fn`: moved to the planned lab "Kernel bugs".

---

### Step 3. Chip bin and firmware

**3.1.** [U-Boot] Linux sees `BUCK3 1100000` in `/sys/class/regulator`, but that is the LPDDR4 rail, not the core. Read the TPS62872 on `wkup_i2c0` (read only; `i2c mw` would change the core voltage):

```text
=> i2c dev 0
=> i2c probe
Valid chip addresses: 30 40 50 68
=> i2c md 0x40 0x0 0x5
0000: 5a 2a 09 00 02
```

`VSET` = `0x5a` = 90, `CTRL2[3:2]` = `10` → 5 mV steps from 0.4 V (`tps6287x-regulator.c:20–45`): 0.4 + 90 × 0.005 = **0.85 V, bin K, 1.4 GHz**. `i2c bus` lists only `30` and `50`: it shows devices bound to a U-Boot driver; the RTC at `68` is in the DT but `CONFIG_DM_RTC` is off, and `40` is in no DT at all.

**3.2.** [board] What the PSCI firmware (TF-A) supports:

```sh
cat /sys/kernel/debug/psci
```

```text
PSCIv1.1
SMC Calling Convention v1.5
PSCI_FEATURES(CPU_SUSPEND) error (-1)
Trusted OS migration not required
MIGRATE_INFO_TYPE is supported
MIGRATE_INFO_UP_CPU is supported
```

`-1` is `NOT_SUPPORTED`: there is no `CPU_SUSPEND` and no `SYSTEM_SUSPEND` (see Step 7).

---

### Step 4. The OPP overlay

**4.1.** [host] `recipes-bsp/beagley-overlays/files/k3-am67a-beagley-ai-cpufreq.dtso` (the thermal part is added in Step 8):

```dts
// SPDX-License-Identifier: MIT
#include <dt-bindings/thermal/thermal.h>
/dts-v1/;
/plugin/;

&{/chosen} {
	overlays {
		k3-am67a-beagley-ai-cpufreq.layer = __TIMESTAMP__;
	};
};

&{/} {
	a53_opp_table: opp-table {
		compatible = "operating-points-v2";
		opp-shared;

		opp-200000000 {
			opp-hz = /bits/ 64 <200000000>;
			clock-latency-ns = <6000000>;
		};
		/* the same for 400, 600, 800 and 1000 MHz */
		opp-1250000000 {
			opp-hz = /bits/ 64 <1250000000>;
			clock-latency-ns = <6000000>;
			opp-suspend;
		};
		/* speed grade K (VDD_CORE 0.85 V) only */
		opp-1400000000 {
			opp-hz = /bits/ 64 <1400000000>;
			clock-latency-ns = <6000000>;
		};
	};
};

&{/cpus/cpu@0} {
	operating-points-v2 = <&a53_opp_table>;
	#cooling-cells = <2>;
};
/* the same for cpu@1, cpu@2, cpu@3 */
```

`clock-latency-ns` of 6 ms comes from the AM62P table: the governors keep 6 ms + 50 % = 9 ms between changes (`cpufreq_policy_transition_delay_us()`, `cpufreq.c:586–599`). Add `file://k3-am67a-beagley-ai-cpufreq.dtso` to `SRC_URI` of `beagley-overlays_1.0.bb`, and a temporary extlinux label `pm` (the `safe` label + `FDTOVERLAYS ../dtb/beagley-overlays/k3-am67a-beagley-ai-cpufreq.dtbo`).

**4.2.** [host] Build and apply the overlay to the base DTB without the board. `dtc-native` runs only in the kas container: its ELF interpreter is `/work/build/tmp/sysroots-uninative/…/ld-linux-x86-64.so.2` (see "Dead ends"):

```sh
make bb CMD="beagley-overlays"
kas-container shell kas-project.yml -c '
T=/work/build/tmp/sysroots-components/x86_64/dtc-native/usr/bin
B=/work/build/deploy-ti/images/beagley-custom
$T/fdtoverlay -i $B/k3-am67a-beagley-ai.dtb -o /repo/lab18-logs/merged.dtb $B/devicetree/k3-am67a-beagley-ai-cpufreq.dtbo &&
$T/dtc -I dtb -O dts /repo/lab18-logs/merged.dtb 2>/dev/null | grep -B2 -A3 "operating-points-v2\|opp-1400000000"
'
make distro
make sd SD=sdX
```

---

### Step 5. cpufreq on the board

[board] Boot the label `pm`:

```sh
cd /sys/devices/system/cpu/cpufreq/policy0
grep . scaling_driver related_cpus scaling_available_frequencies cpuinfo_transition_latency scaling_governor scaling_cur_freq
grep -E "clk:13[5-8]:0 " /sys/kernel/debug/clk/clk_summary
```

`cpufreq-dt`, `0 1 2 3`, `200000 … 1250000 1400000`, `6000000`, `performance`, `1400000`; all four clocks at `1400000000`, so the DM really switched the PLL. `dmesg`: `CPU0: Running at unlisted initial frequency: 1200000 KHz, changing to: 1250000 KHz` (`cpufreq.c:1529–1532`), then `performance` goes to the top.

---

### Step 6. Measurements and the default governor

Fan fixed at level 2 as in 2.1. Statistics: `echo 1 > stats/reset`, then `stats/time_in_state` (10 ms units), `stats/total_trans`, `stats/trans_table`.

**6.1.** [board] `performance` at 1.4 GHz against the 1.2 GHz baseline: idle 0.87 A, 4×`yes` 0.99 A, the `dd` work **26.75 s** (31.19 / 26.75 = 1.167 = 1400 / 1200) at the same ~0.91 A: about 14 % less energy per task. The idle current does not change.

**6.2.** [board] `schedutil` in idle, 70 s: 35.0 s at 200 MHz, 34.6 s at 1.4 GHz, **5697 changes (~80/s)**. `/proc/interrupts` over 10 s shows the cost: `19` (TI SCI mailbox) ~240/s = 3 × 80, `IPI5` (irq_work waking the `sugov:0` thread, `cpufreq-dt` has no fast switch) ~92/s. The cause: with an RT task runnable and no uclamp, `effective_cpu_util()` asks for the maximum (`kernel/sched/fair.c:8275–8280`, `CONFIG_UCLAMP_TASK` off), and on `PREEMPT_RT` IRQ handlers (`irq/NN-…`) and timers of normal tasks (`ktimers/N`, `hrtimer.c:1613–1618`) are FIFO threads.

**6.3.** [board] Idle with fewer changes, 60 s each:

| governor | changes/s | time at 200 MHz | IRQ `19` /s | W |
|---|---|---|---|---|
| `powersave` | 0 | 100 % | 0 | ~4.4 (0.86–0.87 A) |
| `ondemand` | ~18.5 | 88 % (+12 % at 400) | ~55 | same |
| `schedutil` | ~80 | 51 % | ~235 | same |

Neither the frequency nor the switching changes the idle power within the tester resolution.

**6.4.** [board] `schedutil` under load: one `yes` already gives 1.4 GHz on all cores (one policy, the busiest CPU decides); four `yes` land on CPUs 0–3 (field 39 of `/proc/PID/stat`), 0.99 A; the `dd` work 26.85 s. A partial load (`dd count=3000` + `sleep 0.02` in a loop) gives intermediate frequencies, ~27 % of the time at 1.0 and 1.25 GHz: `f = f_max × 1.25 × util` rounded up to an OPP (`get_next_freq()`, `cpufreq_schedutil.c:194–209`), but every period starts with an RT wake-up at 1.4 GHz.

**6.5.** [board] The same partial load, 60 s each, read in W: `performance` 4.52, `schedutil` 4.50, `performance` again 4.52. `schedutil` saves ~20 mW only on partial load; it costs ~80 PLL changes and ~240 DM messages per second and a ramp-up delay after idle, on an RT kernel. **Decision: `performance` stays the default** (`CONFIG_CPU_FREQ_DEFAULT_GOV_PERFORMANCE=y`, no kernel change).

---

### Step 7. cpuidle: why there is none

`current_driver` is `none`, there is no `cpu0/cpuidle`. TF-A adds `CPU_SUSPEND` to its capabilities only with a platform `pwr_domain_suspend` (`lib/psci/psci_setup.c:264–271`), and the K3 code clears it when the DM reports no low-power mode (`k3_psci.c:330–335`). Even with it, standby would be the same `wfi` (`k3_psci.c:26–40`) and power-down a suspend of the whole system (`:251–283`). The upper bound of any deeper state was measured in 2.2: < 10 mA. Nothing to configure.

---

### Step 8. CPUs as passive cooling

The fan is the real cooler: the cores add ≤ 0.5 W of ~4.9 W. The passive trip is a safety net for a stopped fan or a closed case, before the 125 °C shutdown; 95 °C with 2 °C hysteresis as `main0_alert` of the AM62 (`k3-am62-thermal.dtsi:15–19`).

**8.1.** [host] At the end of the overlay. The target is a path; inside `cooling-device` a phandle of the base DTB is needed, so labels: `dtc` writes them to `__fixups__`, U-Boot resolves them from the base DTB's `__symbols__`:

```dts
&{/thermal-zones/main0-thermal} {
	trips {
		main0_passive: trip-passive {
			temperature = <95000>;
			hysteresis = <2000>;
			type = "passive";
		};
	};

	cooling-maps {
		map-cpu {
			trip = <&main0_passive>;
			cooling-device = <&cpu0 THERMAL_NO_LIMIT THERMAL_NO_LIMIT>,
					 <&cpu1 THERMAL_NO_LIMIT THERMAL_NO_LIMIT>,
					 <&cpu2 THERMAL_NO_LIMIT THERMAL_NO_LIMIT>,
					 <&cpu3 THERMAL_NO_LIMIT THERMAL_NO_LIMIT>;
		};
	};
};
```

Rebuild and check as in 4.2: `trip-passive` comes **first** in `trips` (libfdt adds a new subnode before the existing ones), `cooling-device = <0x02 0xffffffff 0xffffffff …>`.

**8.2.** [board] Test without heat: `CONFIG_THERMAL_EMULATION=y` lets us fake the zone temperature. Never write 125000 or more (critical trip). `step_wise` steps up only while the temperature rises, so +1 °C per second:

```sh
Z=/sys/class/thermal/thermal_zone0
for c in /sys/class/thermal/cooling_device*; do [ "$(cat $c/type)" = cpufreq-cpu0 ] && C=$c; done
cd /sys/devices/system/cpu/cpufreq/policy0
for i in 1 2 3 4; do yes > /dev/null & done
for t in 96000 97000 98000 99000 100000 101000 102000; do echo $t > $Z/emul_temp; sleep 1; echo "$t: state=$(cat $C/cur_state) max=$(cat scaling_max_freq)"; done
echo 0 > $Z/emul_temp; sleep 2; echo "back: state=$(cat $C/cur_state) max=$(cat scaling_max_freq)"
killall yes
```

| `emul_temp`, °C | 96 | 97 | 98 | 99 | 100 | 101+ | reset |
|---|---|---|---|---|---|---|---|
| state | 1 | 2 | 3 | 4 | 5 | 6 | 0 |
| `scaling_max_freq`, MHz | 1250 | 1000 | 800 | 600 | 400 | 200 | 1400 |

The fan goes to level 3 at the same time (60 °C trip of the zone). How it works (`thermal_core.c:428–478`, `gov_step_wise.c:30–66`): at 95 °C mitigation starts and the zone is polled every 250 ms instead of 500 ms; above `95 − 2 = 93` °C each poll with a rising reading lowers the cap by one OPP, a stable or falling reading keeps it; below 93 °C with a falling reading the cap is removed at once, not step by step.

---

### Step 9. Boot menus

The temporary label `pm` is removed; the cpufreq overlay goes to `FDTOVERLAYS` of the `beagley` label in `extlinux.conf`, and to the TFTP menu `host-config/srv/tftp/pxelinux.cfg/default` (labels `tftp-nfs-beagley` with our three overlays from `beagley/devicetree/`, `tftp-nfs-safe` without). `DEFAULT` must name an existing label: otherwise U-Boot prints `Missing default:` (`boot/pxe_utils.c:1509–1518`) and boots the first label by chance (`:1594`). `make deploy` does not overwrite an installed menu:

```sh
sudo cp host-config/srv/tftp/pxelinux.cfg/default /srv/tftp/pxelinux.cfg/default
```

---

### Step 10. `power-watcher` in the image

**10.1.** [host] `recipes-scripts/power-watcher/files/power-watcher`; with an argument it repeats every N seconds:

```sh
#!/bin/sh
# power-watcher: one status line of the A53 cpufreq policy, temperatures and fan.
# Usage: power-watcher [interval_s] - without an argument prints one line.
mount | grep -q debugfs || mount -t debugfs none /sys/kernel/debug

line() {
	p=/sys/devices/system/cpu/cpufreq/policy0
	gov=$(cat $p/scaling_governor 2>/dev/null || echo none)
	cur=$(cat $p/scaling_cur_freq 2>/dev/null || echo -)
	max=$(cat $p/scaling_max_freq 2>/dev/null || echo -)
	clk=$(awk '$1 == "clk:135:0" { print $5; exit }' /sys/kernel/debug/clk/clk_summary)
	t=$(cat /sys/class/thermal/thermal_zone[0-2]/temp | tr '\n' ' ')
	fan=-
	for c in /sys/class/thermal/cooling_device*; do
		[ "$(cat $c/type)" = pwm-fan ] && fan=$(cat $c/cur_state)
	done
	rpm=$(cat /sys/class/hwmon/hwmon*/fan1_input 2>/dev/null)
	echo "$(date +%T) gov=$gov cur=$cur max=$max clk135=$clk temp=$t fan=$fan rpm=$rpm"
}

if [ -z "$1" ]; then
	line
	exit 0
fi
while :; do
	line
	sleep "$1"
done
```

A script, not a shell function: it needs no `.` after every login, and its variables do not leak into the session. Cooling devices are found by `type`: their numbers follow the module load order.

**10.2.** [host] `recipes-scripts/power-watcher/power-watcher_1.0.bb`:

```sh
SUMMARY = "One status line of the A53 cpufreq policy, temperatures and fan"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = "file://power-watcher"

S = "${WORKDIR}"

# A shell script: the same package for every machine
inherit allarch

do_install() {
    install -Dm 0755 ${S}/power-watcher ${D}${ROOT_HOME}/scripts/power-watcher
}

# The home of root is not in the default FILES:${PN}
FILES:${PN} = "${ROOT_HOME}/scripts/power-watcher"
```

`ROOT_HOME` is `/root` with systemd (`init-manager-systemd.inc:9`), `/home/root` otherwise (`bitbake.conf:87`). Add `power-watcher` to `IMAGE_INSTALL:append` of `beagley-ai-image.bb`, `make distro`, `make sd`. The manifest lists `power-watcher noarch 1.0`; on the board:

```text
root@beagley-custom:~# /root/scripts/power-watcher
08:44:46 gov=performance cur=1400000 max=1400000 clk135=1400000000 temp=48371 50158 50824  fan=2 rpm=4394
```

The file date `Mar 9 2018` is `REPRODUCIBLE_TIMESTAMP_ROOTFS` (`bitbake.conf:688`).

---

### Dead ends

* **BUCK3 taken for the core rail.** `BUCK3 1100000` matched neither bin: it feeds the LPDDR4. The core rail is a separate TPS62872 that Linux does not see; check rails against the board documentation, not by name.
* **`dtc-native` on the host:** `zsh: no such file or directory` although `ls` shows the file. Yocto native tools use the *uninative* loader at a container path (`/work/...`); `execve()` fails on the missing interpreter. Run them in `kas-container`.
* **One `cat scaling_cur_freq` after `sleep`** shows 1.4 GHz even in idle: the `sleep` wake-up goes through the RT `ktimers` thread, which raises `schedutil` to the maximum just before the read. Read `stats/time_in_state` instead.
* **Idle measured 1.5 min after a cold boot:** 0.85 A at 45 °C with the fan at level 1, against 0.87 A when steady. Fan level and leakage both move with temperature: wait for a steady state, or fix the fan.

---

🎯 The A53 cores now scale from 200 MHz to 1.4 GHz from an overlay of our own, without a kernel patch: the chip is bin K (0.85 V read from the TPS62872), the generic `cpufreq-dt` driver binds because `ti,j722s` is in no TI list, and the Device Manager switches the PLL on request. The measurements show where the power goes: ~4.4 W of static board power, with the cores in `WFI` costing almost nothing in idle, so frequency and governors change only the load part. 1.4 GHz is 17 % faster and 14 % cheaper per task than 1.2 GHz; `schedutil` saves 20 mW on partial load at the price of ~80 PLL changes per second on our RT kernel, so `performance` stays. cpuidle has nothing to offer: the firmware has no `CPU_SUSPEND`. The CPUs are a passive cooling device at 95 °C, tested with emulated temperatures, and `power-watcher` in the image shows the whole picture in one line.
