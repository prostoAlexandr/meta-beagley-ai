#!/bin/sh
# Create (start) or remove (stop) the USB NCM network gadget on the USB-C port via configfs.

G=/sys/kernel/config/usb_gadget/beagley

# Fixed locally administered unicast MACs: the PC always sees the same interface (enx02beac000001)
DEV_ADDR=02:be:ac:00:00:02      # board side (usb0)
HOST_ADDR=02:be:ac:00:00:01     # PC side

start() {
    [ -d "$G" ] && return 0
    udc=$(ls /sys/class/udc | head -n 1)
    [ -n "$udc" ] || { echo "no UDC found" >&2; return 1; }

    mkdir "$G" && cd "$G" || return 1
    echo 0x1d6b > idVendor          # Linux Foundation
    echo 0x0104 > idProduct         # Multifunction Composite Gadget
    echo 0x0100 > bcdDevice
    echo 0x0200 > bcdUSB

    mkdir strings/0x409
    echo "0001" > strings/0x409/serialnumber
    echo "meta-beagley-ai" > strings/0x409/manufacturer
    echo "BeagleY-AI USB network" > strings/0x409/product

    mkdir configs/c.1 configs/c.1/strings/0x409
    echo "NCM" > configs/c.1/strings/0x409/configuration
    echo 250 > configs/c.1/MaxPower

    mkdir functions/ncm.usb0
    echo "$DEV_ADDR" > functions/ncm.usb0/dev_addr
    echo "$HOST_ADDR" > functions/ncm.usb0/host_addr
    ln -s functions/ncm.usb0 configs/c.1/

    echo "$udc" > UDC               # bind: the PC sees the device from here on
}

stop() {
    [ -d "$G" ] || return 0
    cd "$G" || return 1
    echo "" > UDC 2>/dev/null       # unbind (fails if not bound, that is fine)
    rm -f configs/c.1/ncm.usb0
    rmdir configs/c.1/strings/0x409 configs/c.1 functions/ncm.usb0 strings/0x409
    cd / && rmdir "$G"
}

case "$1" in
    start) start ;;
    stop)  stop ;;
    *)     echo "Usage: $0 {start|stop}" >&2; exit 1 ;;
esac