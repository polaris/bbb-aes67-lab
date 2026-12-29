SUMMARY = "Separate TX queues on eth0 for PTP, RTP and other traffic"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = "file://eth-queues"
S = "${UNPACKDIR}"

inherit update-rc.d allarch

# After networking (S01), before ptp4l (S20).
INITSCRIPT_NAME = "eth-queues"
INITSCRIPT_PARAMS = "start 15 2 3 4 5 . stop 85 0 1 6 ."

RDEPENDS:${PN} = "ethtool iproute2-tc"

do_install() {
    install -d ${D}${sysconfdir}/init.d
    install -m 0755 ${UNPACKDIR}/eth-queues ${D}${sysconfdir}/init.d/
}
