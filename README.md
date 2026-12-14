# meta-beagley-ai

A custom Yocto layer (scarthgap, Yocto 5.0 LTS) for the **BeagleY-AI** board, built with
[kas](https://kas.readthedocs.io/). The repository is both the layer and the kas project.

The purpose is **learning**: the layer grows lab by lab, from a first Yocto build to our own machine,
distro, image, kernel configuration, Device Tree overlays, an out-of-tree driver and vendor firmware.
Each lab is written up in [`labs/`](labs/).

## The board

BeagleY-AI (BeagleBoard.org) with the TI **AM67A** (J722S) SoC: 4× Cortex-A53 for Linux, Cortex-R5F
cores (one runs TI's Device Manager firmware), C7x DSPs with matrix accelerators for AI, a PowerVR
GPU, the CC33xx Wi-Fi / Bluetooth LE module and a Raspberry Pi compatible 40-pin header.
Documentation: <https://docs.beagleboard.org/>.

## What the layer builds

| kas setting | Value | What it is |
|---|---|---|
| `machine` | `beagley-custom` | Our machine on top of meta-ti's `beagley-ai` |
| `distro` | `beagley-distro` | Poky with systemd |
| `target` | `beagley-ai-image` | A minimal image based on `core-image-minimal` |

What we add on top of the vendor BSP:

* **Boot:** U-Boot with an extlinux menu instead of GRUB EFI, with a `safe` entry; boot from the SD card
  or over the network (TFTP + NFS root).
* **Kernel:** the BeagleBoard.org kernel (`linux-bb.org` 6.12, PREEMPT_RT) trimmed and extended with config
  fragments, plus our own fixes as patches.
* **Hardware:** our Device Tree overlays, an out-of-tree driver for an LCD1602 display, Wi-Fi.
* **System:** SSH access, a tuned set of boot services, CPU power management tools.

The recipes and configuration files are commented; read them for the details.

### Boot: why everything is on the FAT partition

The SD card has a FAT boot partition and an ext4 root partition. The TI boot ROM loads the first
bootloader only from the **active** partition, and U-Boot then looks for `extlinux.conf` only on active
partitions. So the active flag stays on the FAT partition, and `extlinux.conf`, the kernel, the DTBs and
the overlays are installed there, not in the rootfs `/boot`. See Lab 10.

## Labs

| Topic | Labs |
|---|---|
| Yocto basics: builds, recipes, layers, bbappends, machine, devtool, SDK, kas | [1](labs/lab1_yocto_first_build.md), [2](labs/lab2_advanced_yocto_config.md), [3](labs/lab3_custom_app_recipe.md), [4](labs/lab4_creation_of_yocto_layer.md), [5](labs/lab5_creation_of_bbappend.md), [6](labs/lab6_creation_of_machine_conf_file.md), [7](labs/lab7_fast_dev_patching_cycle.md), [8](labs/lab8_poky_sdk_usage.md), [9](labs/lab9_yocto_kas_build.md) |
| Boot and Device Tree: extlinux, U-Boot console, network boot, overlays | [10](labs/lab10_extlinux_boot_and_dt_overlays.md), [13](labs/lab13_nfs_root_and_usb_network.md), [14](labs/lab14_manual_boot_and_tftp.md), [15](labs/lab15_custom_dt_overlays.md) |
| Kernel and drivers: config fragments, PMIC power-off, an out-of-tree driver | [11](labs/lab11_kernel_config_fragments.md), [12](labs/lab12_power_button_pmic_power_off.md), [16](labs/lab16_lcd1602_out_of_tree_driver.md) |
| System: boot services, CPU power management | [17](labs/lab17_boot_services_audit.md), [18](labs/lab18_cpu_power_management.md) |
| Vendor BSP and firmware: layer map, Wi-Fi | [19](labs/lab19_layer_map.md), [20](labs/lab20_wifi_cc33xx.md) |

Also in `labs/`: [`planned_labs.md`](labs/planned_labs.md) (next labs and known issues),
[`references.md`](labs/references.md) (reading list) and [`yocto_glossary.md`](labs/yocto_glossary.md)
(the variables we use, by category).

## Getting started

Requirements: Docker or Podman and `kas-container` (kas ≥ 4). The `Makefile` wraps the common commands
(`make help` lists them).

```sh
make distro          # build the image (hours and tens of GB the first time)
make sd SD=sdX       # write it to an SD card (asks before erasing)
make deploy          # or serve it to the board over TFTP + NFS
make runcon          # a shell with bitbake and devtool
```

All build results are in `build/deploy-ti/images/beagley-custom/` (meta-ti redirects the deploy
directory there). The host files changed for the network boot (dnsmasq, NFS export, PXE menu, SSH config) are in
[`host-config/`](host-config/).

## Dependencies

All on the **scarthgap** branch; kas clones them into the repository root and pins the commits in
`kas-project.lock.yml`.

| Repository | Layers |
|---|---|
| [poky](https://git.yoctoproject.org/poky) | `meta`, `meta-poky` |
| [meta-openembedded](https://git.openembedded.org/meta-openembedded) | `meta-oe` |
| [meta-arm](https://git.yoctoproject.org/meta-arm) | `meta-arm`, `meta-arm-toolchain` |
| [meta-ti](https://git.yoctoproject.org/meta-ti) | `meta-ti-bsp`, `meta-beagle`, `meta-ti-extras` |

## License

The layer is MIT licensed, see `COPYING.MIT`. Recipes build third-party software under its own licenses
(see `LICENSE` in each recipe).
