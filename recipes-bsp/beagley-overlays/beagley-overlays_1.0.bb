SUMMARY = "Custom Device Tree overlays for BeagleY-AI"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

# Preprocesses every file with cpp (kernel dt-bindings includes), compiles
# overlays with -@ and deploys them to ${DEPLOY_DIR_IMAGE}/devicetree/
inherit devicetree

SRC_URI = " \
    file://k3-am67a-beagley-ai-leds-monitor.dtso \
    file://k3-am67a-beagley-ai-lcd1602.dtso \
    file://k3-am67a-beagley-ai-cpufreq.dtso \
"

# devicetree.bbclass defaults to "^$" (no machine): the overlays target our board
COMPATIBLE_MACHINE = "beagley-custom"
