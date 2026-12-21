FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
SRC_URI += "file://ptp4l.conf file://ptp4l"

inherit update-rc.d

INITSCRIPT_NAME = "ptp4l"
INITSCRIPT_PARAMS = "start 20 2 3 4 5 . stop 80 0 1 6 ."

do_install:append() {
    install -m 0644 ${UNPACKDIR}/ptp4l.conf ${D}${sysconfdir}/linuxptp/ptp4l.conf
    install -d ${D}${sysconfdir}/init.d
    install -m 0755 ${UNPACKDIR}/ptp4l ${D}${sysconfdir}/init.d/
}
