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