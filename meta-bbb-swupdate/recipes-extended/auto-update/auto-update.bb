SUMMARY = "Automatically starts the rescue update of the A/B partitions"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://${COMMON_LICENSE_DIR}/MIT;md5=0835ade698e0bcf8506ecda2f7b4f302"

SRC_URI = "file://auto-update"

# Keine Quellen zum Auspacken, nur einzelne Dateien
S = "${UNPACKDIR}"

inherit allarch update-rc.d

# Als letzter Dienst starten
INITSCRIPT_NAME = "auto-update"
INITSCRIPT_PARAMS = "start 99 2 3 4 5 ."

do_configure[noexec] = "1"
do_compile[noexec] = "1"

do_install() {
    install -d ${D}${sysconfdir}/init.d
    install -m 0755 ${UNPACKDIR}/auto-update ${D}${sysconfdir}/init.d/
}

RDEPENDS:${PN} += "swupdate libubootenv-bin"
