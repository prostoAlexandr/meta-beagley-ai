# Shortcuts for building the image and serving it to the board over the network.
# Run `make` or `make help` for the list of targets.

SHELL := /bin/bash

REPO      := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
KAS       := kas-container
KAS_FILE  := $(REPO)/kas-project.yml
DEPLOY    := $(REPO)/build/deploy-ti/images/beagley-custom
ROOTFS    := $(DEPLOY)/beagley-ai-image-beagley-custom.rootfs.tar.xz
WIC       := $(DEPLOY)/beagley-ai-image-beagley-custom.rootfs.wic

TFTP_DIR  ?= /srv/tftp/beagley
NFS_DIR   := $(REPO)/nfs
NFS_LINK  ?= /nfs

.DEFAULT_GOAL := help
.PHONY: help kernel bb distro runcon deploy deploy-tftp deploy-nfs nfs-link undeploy sd

help:
	@echo "make kernel         rebuild only the kernel (linux-bb.org) in kas-container"
	@echo "make bb CMD=\"...\"   one bitbake command in kas-container, e.g. CMD=\"-c cleansstate <recipe>\""
	@echo "make distro         full build of the image (kas-container build)"
	@echo "make runcon         interactive shell in kas-container (bitbake, devtool, ...)"
	@echo "make deploy         serve the build to the board: TFTP (kernel, DTBs) + /nfs (rootfs)"
	@echo "                    board must be powered off"
	@echo "make undeploy       unmount the TFTP directory"
	@echo "make sd SD=sdX      write the image to the SD card /dev/sdX, then power the card off"

# Kernel only: Image, DTBs and overlays in $(DEPLOY). Enough for a new
# built-in driver or kernel option; a change to modules also needs `make distro`
# and `make deploy`, because the modules live in the rootfs.
kernel:
	$(KAS) shell $(KAS_FILE) -c "bitbake linux-bb.org"

# One BitBake command in kas-container: make bb CMD="<bitbake arguments>".
# BitBake options (-c, -e, -k) cannot be passed as make arguments, make takes
# them as its own. CMD reaches the recipe through the environment ($$CMD, not
# $(CMD)), so quotes and pipes in it get to the container shell unchanged:
#   make bb CMD="-e <recipe> | grep ^VAR="
bb:
	@test -n "$$CMD" || { echo 'Usage: make bb CMD="<recipe>" (or "-c <task> <recipe>", "-e <recipe> | grep ^VAR=")'; exit 1; }
	$(KAS) shell $(KAS_FILE) -c "bitbake $$CMD"

# Full image: rootfs tarball for /nfs, wic for the SD card, bootloaders.
distro:
	$(KAS) build $(KAS_FILE)

# Interactive shell with the BitBake environment set up; leave it with `exit`.
runcon:
	$(KAS) shell $(KAS_FILE)

# Serve the current build for a network boot:
#   - TFTP: the deploy directory is bind-mounted read-only at $(TFTP_DIR), so
#     every later rebuild is served at once (no copy, nothing stale);
#   - NFS: the rootfs tarball is unpacked into nfs/ in the repository (not
#     tracked by git); $(NFS_LINK) is a symlink to it, created if missing.
# The mount does not survive a host reboot: run `make deploy` again.
#
# Then boot the board over the network. In the U-Boot console (stop autoboot
# with SPACE first):
#   run envboot; run netboot    # import uEnv.txt from the SD card FAT partition;
# pxe get && pxe boot: menu, kernel and DTB over TFTP, rootfs over NFS
deploy: deploy-tftp deploy-nfs

deploy-tftp:
	@test -d "$(DEPLOY)" || { echo "No $(DEPLOY): run 'make distro' first"; exit 1; }
	@if mountpoint -q "$(TFTP_DIR)"; then \
		echo "$(TFTP_DIR) is already mounted"; \
	else \
		sudo mkdir -p "$(TFTP_DIR)" && \
		sudo mount --bind -o ro "$(DEPLOY)" "$(TFTP_DIR)" && \
		echo "Mounted $(DEPLOY) at $(TFTP_DIR) (read-only)"; \
	fi

# Replacing the rootfs under a running board detaches its /proc, /sys, /dev and
# /run (Lab 13), so refuse while an NFS client is connected and ask first.
deploy-nfs: nfs-link
	@test -f "$(ROOTFS)" || { echo "No $(ROOTFS): run 'make distro' first"; exit 1; }
	@if ss -Htn state established '( sport = :2049 )' | grep -q .; then \
		echo "An NFS client is connected: power the board off first"; exit 1; \
	fi
	@read -r -p "Replace the rootfs in $(NFS_DIR)? The board must be powered off [y/N] " ans; \
		[ "$$ans" = y ] || { echo "Skipped"; exit 1; }
	mkdir -p "$(NFS_DIR)"
	sudo find "$(NFS_DIR)" -mindepth 1 -delete
	sudo tar xpf "$(ROOTFS)" -C "$(NFS_DIR)"

# $(NFS_LINK) -> nfs/ in the repository. Create it if missing; never replace
# an existing directory or a link that points elsewhere.
nfs-link:
	@if [ -L "$(NFS_LINK)" ] && [ "$$(readlink -f "$(NFS_LINK)")" = "$(NFS_DIR)" ]; then \
		:; \
	elif [ -e "$(NFS_LINK)" ] || [ -L "$(NFS_LINK)" ]; then \
		echo "$(NFS_LINK) exists and is not a link to $(NFS_DIR): fix it by hand"; exit 1; \
	else \
		mkdir -p "$(NFS_DIR)" && sudo ln -s "$(NFS_DIR)" "$(NFS_LINK)" && \
		echo "Created $(NFS_LINK) -> $(NFS_DIR)"; \
	fi

undeploy:
	@if mountpoint -q "$(TFTP_DIR)"; then \
		sudo umount "$(TFTP_DIR)" && echo "Unmounted $(TFTP_DIR)"; \
	else \
		echo "$(TFTP_DIR) is not mounted"; \
	fi

# Write the current wic image to an SD card and power the card off, ready to be
# removed. SD is the card's whole disk from `lsblk` (sdb or /dev/sdb, not a
# partition). Refuses anything that is not a removable, USB or MMC disk or that
# holds the host root filesystem, and asks before erasing. bmaptool writes only
# the mapped blocks and verifies them against the .bmap checksums.
sd:
	@test -n "$(SD)" || { echo "Usage: make sd SD=sdX (the card's disk, see lsblk)"; exit 1; }
	@test -f "$(WIC)" && test -f "$(WIC).bmap" || { echo "No $(WIC): run 'make distro' first"; exit 1; }
	@set -e; dev="/dev/$(notdir $(SD))"; \
	test -b "$$dev" || { echo "$$dev is not a block device"; exit 1; }; \
	read -r type removable hotplug tran <<< "$$(lsblk -dnro TYPE,RM,HOTPLUG,TRAN "$$dev")"; \
	[ "$$type" = disk ] || { echo "$$dev is a $$type, not a whole disk"; exit 1; }; \
	[ "$$removable" = 1 ] || [ "$$hotplug" = 1 ] || [ "$$tran" = usb ] || [ "$$tran" = mmc ] || \
		{ echo "$$dev is not a removable, USB or MMC disk: refusing"; exit 1; }; \
	if lsblk -lnpo NAME "$$dev" | grep -qxF "$$(findmnt -nro SOURCE /)"; then \
		echo "$$dev holds the host root filesystem: refusing"; exit 1; \
	fi; \
	lsblk -po NAME,SIZE,MODEL,FSTYPE,LABEL,MOUNTPOINTS "$$dev"; \
	echo "Image: $$(readlink -f "$(WIC)")"; \
	read -r -p "Erase $$dev and write the image? [y/N] " ans; \
	[ "$$ans" = y ] || { echo "Skipped"; exit 1; }; \
	for p in $$(lsblk -lnpo NAME "$$dev"); do \
		if findmnt -n -S "$$p" >/dev/null; then sudo umount -A "$$p" && echo "Unmounted $$p"; fi; \
	done; \
	sudo bmaptool copy --bmap "$(WIC).bmap" "$(WIC)" "$$dev"; \
	sync; \
	if udisksctl power-off -b "$$dev"; then \
		echo "$$dev is powered off: remove the card"; \
	else \
		echo "Could not power off $$dev: run 'sudo eject $$dev' or just remove the card"; \
	fi
