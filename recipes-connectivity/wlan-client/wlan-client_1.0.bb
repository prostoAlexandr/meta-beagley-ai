SUMMARY = "Wi-Fi client on wlan0"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = " \
    file://80-wlan0.network \
    file://main.conf \
"

S = "${WORKDIR}"

# No wireless-regdb-static: regulatory.db and its signature are built into the kernel
# (CONFIG_EXTRA_FIRMWARE), and request_firmware() takes the built-in copy first
RDEPENDS:${PN} = "iwd"

do_install() {
    install -Dm 0644 ${S}/80-wlan0.network ${D}${systemd_unitdir}/network/80-wlan0.network
    install -Dm 0644 ${S}/main.conf ${D}${sysconfdir}/iwd/main.conf
}

FILES:${PN} += "${systemd_unitdir}/network ${sysconfdir}/iwd"

# A configuration file: a package update must not overwrite local changes
CONFFILES:${PN} += "${sysconfdir}/iwd/main.conf"