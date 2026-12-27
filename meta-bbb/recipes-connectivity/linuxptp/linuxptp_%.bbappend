FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
SRC_URI += "file://ptp4l.conf file://ptp4l file://phc2sys"

inherit update-rc.d

# Zusätzliches Paket nur für das Init-Skript von phc2sys.
# =+ fügt vorne an, damit es die Datei vor ${PN} bekommt.
PACKAGES =+ "${PN}-phc2sys-init"
FILES:${PN}-phc2sys-init = "${sysconfdir}/init.d/phc2sys"
RDEPENDS:${PN}-phc2sys-init = "${PN}"

# update-rc.d für beide Pakete
INITSCRIPT_PACKAGES = "${PN} ${PN}-phc2sys-init"
INITSCRIPT_NAME:${PN} = "ptp4l"
INITSCRIPT_PARAMS:${PN} = "start 20 2 3 4 5 . stop 75 0 1 6 ."
INITSCRIPT_NAME:${PN}-phc2sys-init = "phc2sys"
INITSCRIPT_PARAMS:${PN}-phc2sys-init = "start 30 2 3 4 5 . stop 70 0 1 6 ."

do_install:append() {
    install -m 0644 ${UNPACKDIR}/ptp4l.conf ${D}${sysconfdir}/linuxptp/ptp4l.conf
    install -d ${D}${sysconfdir}/init.d
    install -m 0755 ${UNPACKDIR}/ptp4l ${D}${sysconfdir}/init.d/
    install -m 0755 ${UNPACKDIR}/phc2sys ${D}${sysconfdir}/init.d/
}
