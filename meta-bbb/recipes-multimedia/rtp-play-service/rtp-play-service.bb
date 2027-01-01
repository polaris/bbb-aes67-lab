SUMMARY = "Starts rtp-play at boot and keeps it running"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = "file://rtp-play.init \
           file://rtp-play-service \
           file://rtp-play.default"
S = "${UNPACKDIR}"

inherit update-rc.d allarch

# After ptp4l (S20) and phc2sys (S30). Stopped early, while the network
# and PTP are still up.
INITSCRIPT_NAME = "rtp-play"
INITSCRIPT_PARAMS = "start 40 2 3 4 5 . stop 15 0 1 6 ."

RDEPENDS:${PN} = "polenta-aes67"

do_install() {
    install -d ${D}${sysconfdir}/init.d ${D}${sysconfdir}/default ${D}${libexecdir}
    install -m 0755 ${UNPACKDIR}/rtp-play.init ${D}${sysconfdir}/init.d/rtp-play
    install -m 0755 ${UNPACKDIR}/rtp-play-service ${D}${libexecdir}/rtp-play-service
    install -m 0644 ${UNPACKDIR}/rtp-play.default ${D}${sysconfdir}/default/rtp-play
}
