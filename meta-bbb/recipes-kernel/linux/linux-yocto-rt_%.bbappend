# Enable the PREEMPT_RT kernel for the BeagleBone Black.
# OE-Core lists only qemu machines; the kernel cache already has
# bsp/beaglebone/beaglebone-preempt-rt.scc.
COMPATIBLE_MACHINE:beaglebone-yocto = "beaglebone-yocto"
KMACHINE:beaglebone-yocto ?= "beaglebone"

FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
SRC_URI += "file://cpts.cfg file://mqprio.cfg file://usb-audio.cfg"
