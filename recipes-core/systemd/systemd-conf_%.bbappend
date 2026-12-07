FILESEXTRAPATHS:prepend := "${THISDIR}/files:"

SRC_URI:append = " file://journald-beagley.conf"

do_install:append() {
	install -D -m0644 ${WORKDIR}/journald-beagley.conf ${D}${systemd_unitdir}/journald.conf.d/10-beagley.conf
}