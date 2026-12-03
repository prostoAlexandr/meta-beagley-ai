# Shortcuts for building the image and serving it to the board over the network.
# Run `make` or `make help` for the list of targets.

SHELL := /bin/bash

REPO      := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
KAS       := kas-container
KAS_FILE  := $(REPO)/kas-project.yml
DEPLOY    := $(REPO)/build/deploy-ti/images/beagley-custom
ROOTFS    := $(DEPLOY)/beagley-ai-image-beagley-custom.rootfs.tar.xz

TFTP_DIR  ?= /srv/tftp/beagley
NFS_DIR   := $(REPO)/nfs
NFS_LINK  ?= /nfs

.DEFAULT_GOAL := help
.PHONY: help kernel distro runcon deploy deploy-tftp deploy-nfs nfs-link undeploy

help:
	@echo "make kernel         rebuild only the kernel (linux-bb.org) in kas-container"
	@echo "make distro         full build of the image (kas-container build)"
	@echo "make runcon         interactive shell in kas-container (bitbake, devtool, ...)"
	@echo "make deploy         serve the build to the board: TFTP (kernel, DTBs) + /nfs (rootfs)"
	@echo "                    board must be powered off"
	@echo "make undeploy       unmount the TFTP directory"

# Kernel only: Image, DTBs and overlays in $(DEPLOY). Enough for a new
# built-in driver or kernel option; a change to modules also needs `make distro`
# and `make deploy`, because the modules live in the rootfs.
kernel:
	$(KAS) shell $(KAS_FILE) -c "bitbake linux-bb.org"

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
#   run envboot netboot    # import uEnv.txt from the SD card FAT partition;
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
