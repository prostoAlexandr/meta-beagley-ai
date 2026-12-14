SUMMARY = "Show or choose the MAC address of the CC33xx Wi-Fi: factory, set or random"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = "file://wlan-mac"

S = "${WORKDIR}"

# A shell script: the same package for every machine
inherit allarch

# The driver needs its firmware to come back after the restart
RDEPENDS:${PN} = "cc33xx-fw"

do_install() {
    install -Dm 0755 ${S}/wlan-mac ${D}${ROOT_HOME}/scripts/wlan-mac
}

# The home of root is not in the default FILES:${PN}
FILES:${PN} = "${ROOT_HOME}/scripts/wlan-mac"