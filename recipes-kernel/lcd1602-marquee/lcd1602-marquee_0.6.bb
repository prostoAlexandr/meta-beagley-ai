SUMMARY = "LCD1602 (HD44780 behind a PCF8574 I2C expander) driver with marquee"
DESCRIPTION = "Out-of-tree I2C driver: /dev/lcd1602, scrolling text, sysfs backlight and scroll_delay_ms"
LICENSE = "GPL-2.0-only"
LIC_FILES_CHKSUM = "file://lcd1602-marquee.c;beginline=1;endline=1;md5=fcab174c20ea2e2bc0be64b493708266"

inherit module

SRC_URI = "file://lcd1602-marquee \
           "
S = "${WORKDIR}/lcd1602-marquee"