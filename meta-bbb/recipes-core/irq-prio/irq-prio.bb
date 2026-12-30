SUMMARY = "Priorities of IRQ threads on the PREEMPT_RT kernel"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = "file://irq-prio"
S = "${UNPACKDIR}"

inherit update-rc.d allarch

INITSCRIPT_NAME = "irq-prio"
INITSCRIPT_PARAMS = "start 16 2 3 4 5 ."

RDEPENDS:${PN} = "util-linux-chrt"

do_install() {
    install -d ${D}${sysconfdir}/init.d
    install -m 0755 ${UNPACKDIR}/irq-prio ${D}${sysconfdir}/init.d/
}
