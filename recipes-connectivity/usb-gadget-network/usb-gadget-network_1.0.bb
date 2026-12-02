SUMMARY = "USB NCM network gadget on the BeagleY-AI USB-C port (configfs)"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = " \
    file://usb-gadget-network.sh \
    file://usb-gadget-network.service \
    file://70-usb-gadget.network \
"

S = "${WORKDIR}"

inherit systemd

SYSTEMD_SERVICE:${PN} = "usb-gadget-network.service"
SYSTEMD_AUTO_ENABLE:${PN} = "enable"

do_install() {
    install -Dm 0755 ${S}/usb-gadget-network.sh ${D}${bindir}/usb-gadget-network
    install -Dm 0644 ${S}/usb-gadget-network.service ${D}${systemd_system_unitdir}/usb-gadget-network.service
    install -Dm 0644 ${S}/70-usb-gadget.network ${D}${systemd_unitdir}/network/70-usb-gadget.network
}

# /usr/lib/systemd/network is not in the default FILES:${PN}
FILES:${PN} += "${systemd_unitdir}/network"