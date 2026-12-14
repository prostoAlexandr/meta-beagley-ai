FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
SRC_URI:append = " file://net-fast-arp.cfg"
SRC_URI += "file://0001-net-phy-dp83867-restart-the-PHY-only-once.patch"

