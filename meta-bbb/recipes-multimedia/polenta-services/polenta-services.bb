SUMMARY = "Init scripts that run rtp-play and rtp-tx of the stack as services"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = "file://polenta-service \
           file://polenta-init \
           file://rtp-play.init \
           file://rtp-play-service \
           file://rtp-play.default \
           file://rtp-tx.init \
           file://rtp-tx-service \
           file://rtp-tx.default"
S = "${UNPACKDIR}"

inherit update-rc.d allarch

# One package per service, so an image can take either. The common
# scripts stay in the main package, which both pull in.
PACKAGES =+ "rtp-play-service rtp-tx-service"
FILES:rtp-play-service = "${sysconfdir}/init.d/rtp-play ${sysconfdir}/default/rtp-play \
                          ${libexecdir}/rtp-play-service"
FILES:rtp-tx-service = "${sysconfdir}/init.d/rtp-tx ${sysconfdir}/default/rtp-tx \
                        ${libexecdir}/rtp-tx-service"
FILES:${PN} = "${libexecdir}/polenta-service ${libexecdir}/polenta-init"
CONFFILES:rtp-play-service = "${sysconfdir}/default/rtp-play"
CONFFILES:rtp-tx-service = "${sysconfdir}/default/rtp-tx"
RDEPENDS:rtp-play-service = "${PN} polenta-aes67"
RDEPENDS:rtp-tx-service = "${PN} polenta-aes67"
# Both after ptp4l (S20) and phc2sys (S30), stopped early while the
# network and PTP are still up. rtp-tx does nothing unless enabled.
INITSCRIPT_PACKAGES = "rtp-play-service rtp-tx-service"
INITSCRIPT_NAME:rtp-play-service = "rtp-play"
INITSCRIPT_PARAMS:rtp-play-service = "start 40 2 3 4 5 . stop 15 0 1 6 ."
INITSCRIPT_NAME:rtp-tx-service = "rtp-tx"
INITSCRIPT_PARAMS:rtp-tx-service = "start 41 2 3 4 5 . stop 14 0 1 6 ."

do_install() {
    install -d ${D}${sysconfdir}/init.d ${D}${sysconfdir}/default ${D}${libexecdir}
    install -m 0755 ${UNPACKDIR}/polenta-service ${D}${libexecdir}/polenta-service
    install -m 0644 ${UNPACKDIR}/polenta-init ${D}${libexecdir}/polenta-init
    for s in rtp-play rtp-tx; do
        install -m 0755 ${UNPACKDIR}/$s.init ${D}${sysconfdir}/init.d/$s
        install -m 0755 ${UNPACKDIR}/$s-service ${D}${libexecdir}/$s-service
        install -m 0644 ${UNPACKDIR}/$s.default ${D}${sysconfdir}/default/$s
    done
}
