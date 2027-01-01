SUMMARY = "Kernel settings from /etc/sysctl.conf, applied at boot"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = "file://sysctl file://sysctl.conf"
S = "${UNPACKDIR}"

inherit update-rc.d allarch

# procps ships its own /etc/sysctl.conf and init script. It is not in the
# image; if it ever comes in, drop this recipe and put the setting into
# /etc/sysctl.d/ instead.
RCONFLICTS:${PN} = "procps"

# Before networking (S01) in runlevel 5; nothing in the network stack
# may join a multicast group before the IGMP version is set.
INITSCRIPT_NAME = "sysctl"
INITSCRIPT_PARAMS = "start 00 2 3 4 5 ."

do_install() {
    install -d ${D}${sysconfdir}/init.d
    install -m 0755 ${UNPACKDIR}/sysctl ${D}${sysconfdir}/init.d/sysctl
    install -m 0644 ${UNPACKDIR}/sysctl.conf ${D}${sysconfdir}/sysctl.conf
}
