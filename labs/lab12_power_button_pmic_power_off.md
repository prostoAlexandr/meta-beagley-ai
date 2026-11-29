In this lab we find out why our image does not switch the board off: after `poweroff` (or the power button) the board stays at 5 V / 0.75 A, gets hot, and the button does not power it on again. The BeagleBoard.org Debian and the TI Edge AI SDK images power off correctly. We follow the power-off chain from the button to the PMIC, debug the kernel with `devtool` after the console has stopped working, compare the three kernels, and fix the TPS65219 driver with a patch in our layer.

---

# Lab No. 12: Power button and PMIC power-off

### Objectives

1. Split the power-off chain on the board and find the link that fails.
2. Compare our image with the Debian and TI images without guessing: versions, DTB, PMIC registers, kernel config.
3. Debug a kernel driver with `devtool modify` and a temporary `DEBUG:` patch, also after the console has gone silent.
4. Understand the cause (runtime PM, TI-SCI, `PREEMPT_RT`) and why the other images work.
5. Fix `tps65219.c`, save the patch into our layer with `devtool finish` and rebuild the image.

---

### Theoretical introduction

**The power-off chain:** button → PMIC IRQ → `tps65219-pwrbutton` (`KEY_POWER`, `/dev/input/event0`) → `systemd-logind` (`HandlePowerKey=poweroff`) → `systemd-shutdown` → `reboot(2)` → `kernel_power_off()` → the PMIC cuts the rails. The TPS65219 is on `wkup_i2c0` (bus 2, address `0x30`); power-off is bit 0 `I2C_OFF_REQ` of register `0x29` `MFP_CTRL`. From OFF, the PMIC wakes up on a button press.

**`kernel_power_off()`** (`kernel/reboot.c`) runs in this order:

```text
kernel_shutdown_prepare()      reboot notifiers, device_shutdown()
do_kernel_power_off_prepare()  SYS_OFF_MODE_POWER_OFF_PREPARE handlers: task context, IRQs on, may sleep
migrate_to_reboot_cpu(), syscore_shutdown(), "reboot: Power down", pr_flush(), kmsg_dump()
machine_power_off()            local_irq_disable(), smp_send_stop(), SYS_OFF_MODE_POWER_OFF handlers: atomic
```

Drivers register handlers with `devm_register_sys_off_handler(dev, mode, priority, callback, data)`; `devm_register_power_off_handler()` is the short form for `SYS_OFF_MODE_POWER_OFF`, `SYS_OFF_PRIO_DEFAULT`. On our board the atomic chain is `tps65219_power_off_handler` (I2C write), then PSCI `SYSTEM_OFF` (TF-A → TI-SCI).

**K3 power management:** Linux does not power peripherals itself. A device's PM domain (`pd:107` for `wkup_i2c0`, `ti_sci_pm_domains`) is switched by a TI-SCI message to the TIFS firmware, sent through the secure proxy (`ti-msgmgr`); the reply comes back with an **interrupt**. `i2c-omap` runtime-suspends the controller after 1 s idle (`autosuspend_delay_ms`), and genpd then switches the domain off.

**`PREEMPT_RT`** (on in `bb.org_defconfig`): IRQ handlers run in threads, `spinlock_t` becomes a sleeping `rt_mutex`, and `spin_lock_irq()` / `spin_unlock_irq()` no longer touch the CPU IRQ flag. Legacy consoles (our 8250 UART) are written only by a printk kthread.

---

### Step 1. Split the chain on the board

```sh
dmesg | grep -i -E 'tps65219|pwrbutton'       # input: tps65219-pwrbutton ... input0
cat /proc/bus/input/devices                    # H: Handlers=kbd event0, B: KEY=10000000000000 0 (KEY_POWER)
journalctl -b -u systemd-logind | grep buttons # Watching system buttons on /dev/input/event0
systemctl poweroff                             # ... reboot: Power down; current stays 0.75 A
```

A button press gives exactly the same log. So the button, logind and systemd work; the failing link is after `reboot: Power down`, in the kernel power-off handlers.

---

### Step 2. Compare with the Debian image, on the host

Read the Debian card in a card reader: kernel `7.1.13-arm64-k3-r22` (`PREEMPT_RT`), TF-A `v2.14.1`, U-Boot `2026.01`, TIFS `11.02.08`; ours: `6.12.57` TI + BeagleBoard.org, TF-A `v2.13`, U-Boot `2025.10-ti`, TIFS `11.02.14`. The journal can be read on the host with `journalctl -D <rootfs>/var/log/journal/<id>`.

Decompile both DTBs. `dtc-native` from the sysroot needs the uninative loader to run on the host:

```sh
cd build
tmp/sysroots-uninative/x86_64-linux/lib/ld-linux-x86-64.so.2 \
    --library-path tmp/sysroots-components/x86_64/dtc-native/usr/lib:tmp/sysroots-uninative/x86_64-linux/lib \
    tmp/sysroots-components/x86_64/dtc-native/usr/bin/dtc -I dtb -O dts <file>.dtb > <file>.dts
```

The `pmic@30` and `wkup_i2c0` nodes are identical. Then compare the PMIC state on both boards:

```sh
cat /sys/kernel/debug/regmap/2-0030/registers
```

Byte-for-byte identical (`0x29` = `0x10`). So neither the DT nor the bootloaders configure the PMIC differently.

---

### Step 3. Send the OFF request by hand

`i2c-tools` is not in our image and there is no network yet: build it and copy it through the FAT partition (it has no symlinks and no exec bit, hence `cp -L` and the copy to `/tmp`):

```sh
kas-container shell kas-project.yml -c "bitbake i2c-tools"
cd build/tmp/work/aarch64-poky-linux/i2c-tools/*/image
cp -L usr/sbin/i2cget usr/sbin/i2cset usr/lib/libi2c.so.0 /run/media/$USER/<boot>/i2c/
# on the board
cp -r /boot/firmware/i2c /tmp/ && chmod +x /tmp/i2c/i2c* && export LD_LIBRARY_PATH=/tmp/i2c
/tmp/i2c/i2cget -f -y 2 0x30 0x29                      # 0x10
sync; /tmp/i2c/i2cset -f -y -m 0x01 2 0x30 0x29 0x01   # board off at ~10 mA
```

The button powers the board on again. The PMIC is fine; the kernel's own write at power-off time does not reach it.

---

### Step 4. Debug kernel with devtool

```sh
kas-container shell kas-project.yml
devtool modify linux-bb.org          # sources: build/workspace/sources/linux-bb.org (git)
```

* `externalsrc` builds in `${WORKDIR}/${BPN}-${PV}`: the new kernel is `tmp/work/beagley_custom-poky-linux/linux-bb.org/6.12.57+git/linux-bb.org-6.12.57+git/arch/arm64/boot/Image`. `${WORKDIR}/build/` still holds the old one.
* `devtool modify` copies the local `SRC_URI` files (our fragments) to `oe-local-files/` and puts that directory first in `FILESPATH`. Test edits of a fragment go there; `devtool finish` would write them back to the layer.
* `/proc/version` is not a build time: it shows `KBUILD_BUILD_TIMESTAMP`, taken from `SOURCE_DATE_EPOCH`, which devtool computes once. Check the kernel with `md5sum` or `strings Image | grep <debug text>`.
* The release stays `6.12.57-beagley-ti` (`kernel.bbclass` exports `LOCALVERSION=${KERNEL_LOCALVERSION}`), so the rootfs modules still load.

Boot it without touching the normal labels: copy the `Image` to `Image-debug` on the FAT partition and add a third `LABEL` (a copy of `safe` with `KERNEL ../Image-debug`).

---

### Step 5. Get output after the console stops

The first `DEBUG:` commit had `pr_emerg()` lines in the `tps65219`, `ti_sci` and PSCI handlers, and nothing printed after `reboot: Power down`. On RT the UART is written by the printk kthread, which cannot run after `machine_power_off()` has disabled IRQs. `panic()` prints directly, including everything still in the log buffer. Debug patch v2 (`git commit -a --amend`):

```c
	pr_emerg("tps65219: power-off handler, sending I2C_OFF_REQ\n");
	ret = tps65219_soft_shutdown(data->cb_data);
	mdelay(100);	/* if the write worked, the power is gone by now */
	panic("DEBUG: tps65219 still powered 100 ms after I2C_OFF_REQ, ret=%d", ret);
```

Result:

```text
[195.437096] tps65219: power-off handler, sending I2C_OFF_REQ
[196.522423] ti-sci 44043000.system-controller: Mbox timedout in resp(caller: ti_sci_cmd_get_device_exclusive+0x20/0x38)
[196.522453] ti-sci 44043000.system-controller: Mbox send fail -110
[196.622477] Kernel panic - not syncing: DEBUG: tps65219 still powered 100 ms after I2C_OFF_REQ, ret=-110
```

The I2C core uses `omap_i2c_xfer_polling()` with IRQs off, but it first calls `pm_runtime_get_sync()` on the suspended controller. genpd powers on `pd:107` with `ti_sci_cmd_get_device_exclusive()`, and the reply never arrives (1 s timeout of `ti,k2g-sci`). No byte is sent on the bus.

---

### Step 6. Experiments: why do the other images work?

| Experiment | Result |
|---|---|
| Ours: `echo on > /sys/bus/platform/devices/2b200000.i2c/power/control` (keeps the controller awake), then `poweroff` | **off, 1.5 mA**: the atomic write works if the controller is awake |
| TI image: `power/runtime_status` before `poweroff` | `suspended`, and the board still powers off |
| Ours with the TI `tiboot3.bin`, `tispl.bin`, `u-boot.img` (TF-A 2.12, U-Boot 2025.01) | still 0.75 A: the firmware is not the difference |
| Ours built with `CONFIG_PREEMPT=y` instead of RT (fragment in `oe-local-files/`) | **off, ~10 mA** |
| `grep -B1 -A1 2b200000 /sys/kernel/debug/pm_genpd/pm_genpd_summary` | ours and TI: `pd:107 off-0`; Debian: `pd:107 on` |

The TI kernel sources (`github.com/goat-hill/linux`, commit `336b1a0a004d`, found in `edge-ai-image-builder/setup-sdk.sh`) have the same code on this path. The differences are in the runtime behaviour:

| Image | Kernel | Why the PMIC write works or not |
|---|---|---|
| TI Edge AI SDK | 6.12.33 TI, `PREEMPT` | `__rpm_callback()` does `spin_unlock_irq()` around the resume callback; without RT this re-enables IRQs on CPU0, the secure proxy reply arrives |
| Debian | 7.1.13 mainline, `PREEMPT_RT` | genpd `stay_on`: `ti_sci_pm_domains` starts the domain in its boot state (`ti_sci_pm_pd_is_on()`), and a domain that was on stays on until `sync_state`, which apparently never happens; no TI-SCI call is needed |
| Ours | 6.12.57 TI + bb.org, `PREEMPT_RT` | neither: IRQs stay off, the domain is off → `-110` |

Both working images rely on a side effect, not on a fix.

---

### Step 7. The fix

Resume the I2C controller in the prepare phase (IRQs on) and keep it active, so the atomic write in `tps65219_power_off_handler` finds it awake. In `drivers/mfd/tps65219.c`, as a new commit on top of `DEBUG:`:

```c
#include <linux/pm_runtime.h>

static int tps65219_power_off_prepare(struct sys_off_data *data)
{
	struct tps65219 *tps = data->cb_data;
	struct i2c_client *client = to_i2c_client(tps->dev);
	int ret;

	ret = pm_runtime_resume_and_get(client->adapter->dev.parent);
	if (ret)
		dev_err(tps->dev, "cannot resume I2C controller: %d\n", ret);
	return NOTIFY_DONE;
}

	/* in tps65219_probe(), after devm_register_power_off_handler() */
	ret = devm_register_sys_off_handler(tps->dev,
					    SYS_OFF_MODE_POWER_OFF_PREPARE,
					    SYS_OFF_PRIO_DEFAULT,
					    tps65219_power_off_prepare, tps);
```

Tested with the debug kernel: `systemctl poweroff` and the button both power the board off (~10 mA), and the button powers it on.

Alternatives we compared:

* **Write `I2C_OFF_REQ` in `POWER_OFF_PREPARE`** (one line: change the mode of the existing registration). This is what mainline PMIC drivers do (`rk8xx-core.c`, `odroid-go-ultra-poweroff.c`, `pfuze100-regulator.c`), but it cuts the power before `syscore_shutdown()` and `reboot: Power down`. Our variant keeps the power cut at the very end; the "prepare for the atomic chain" idea is also used by `imx_rproc.c`.
* **Keep the domain on, like Debian:** a backport of genpd `stay_on` / `sync_state` (much code), or `power/control=on` forever. It keeps the controller powered all the time for one event at the end.
* **Turn off `PREEMPT_RT`:** works, but relies on the same side effect as TI.

---

### Step 8. Save the patch into the layer

In `kas-container shell kas-project.yml`, in `/work/build/workspace/sources/linux-bb.org`:

```sh
git log --oneline -3                  # <fix>, DEBUG: trace power-off handlers, 2eea568f445a (base)
git rebase --onto HEAD~2 HEAD~1       # drop DEBUG:, replay the fix on the base
```

Clean up the commit before export: move `#include <linux/pm_runtime.h>` up to the other includes, give the comment block the ` *` style, and write a real message:

```sh
git config user.name "<your name>"; git config user.email "<your email>"
git commit -a --amend --reset-author
```

```text
mfd: tps65219: resume the I2C controller before power-off

The power-off handler runs with IRQs disabled. If the I2C controller is
runtime-suspended by then, resuming it on K3 needs a TI-SCI message whose
reply (secure proxy IRQ) never arrives on PREEMPT_RT, and I2C_OFF_REQ fails
with -ETIMEDOUT: the board stays powered. Resume the controller from a
POWER_OFF_PREPARE handler and keep it active until the power is cut.

Upstream-Status: Pending
Signed-off-by: <your name> <<your email>>
```

Check: `git show --stat HEAD` lists only `drivers/mfd/tps65219.c`; `oe-local-files/enable-extra-options.cfg` has no test lines. Then:

```sh
devtool finish linux-bb.org /repo
```

`devtool finish` writes `0001-mfd-tps65219-resume-the-I2C-controller-before-power-off.patch` into the layer, adds it to `SRC_URI` in `linux-bb.org_%.bbappend` and removes the recipe from the workspace. Check with `git status` and `git diff` in the repository.

---

### Step 9. Build, flash, check

```sh
kas-container build kas-project.yml
grep -l tps65219 build/tmp/work/beagley_custom-poky-linux/linux-bb.org/6.12.57+git/temp/log.do_patch*
sudo bmaptool copy build/deploy-ti/images/beagley-custom/beagley-ai-image-beagley-custom.rootfs.wic.xz /dev/sdX
```

Reflashing also removes `Image-debug`, its label and the TI boot files from the card. On the board: `uname -v` shows `PREEMPT_RT`, `systemctl poweroff` and the button switch the board off (~10 mA), and the button powers it on.

---

### Pitfalls on the way

* **Wrong `Image`:** with `devtool`, the build directory is `${BPN}-${PV}/`, not `build/`.
* **`/proc/version` as a check:** `SOURCE_DATE_EPOCH` is fixed, so the time does not change between devtool builds. Use `md5sum`.
* **Silent debug prints:** on RT a `printk()` after `local_irq_disable()` stays in the buffer; use `panic()` (or keep the experiment before the atomic phase).
* **Firmware first:** swapping the TI TF-A / U-Boot / TIFS changed nothing; the cause was in the kernel.
* **The obvious diff is not the answer:** the TI kernel code on this path is the same as ours; the difference was the preemption model and the genpd state at run time.

---

🎯 The board now powers off from `poweroff` and from the power button and powers on again from the button. We traced the failure to an I2C write that needs TI-SCI with IRQs off on a `PREEMPT_RT` kernel, explained why the TI and Debian images work, and ship the fix as a kernel patch in our layer.
