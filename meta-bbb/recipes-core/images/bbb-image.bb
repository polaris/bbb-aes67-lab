SUMMARY = "Image für das AES67-Labor"
require recipes-core/images/core-image-minimal.bb

IMAGE_INSTALL:append = " ethtool linuxptp linuxptp-phc2sys-init util-linux-chrt eth-queues alsa-utils kernel-module-snd-usb-audio irq-prio polenta-aes67 rtp-play-service rtp-tx-service sysctl-conf"

add_bbb_version_to_rootfs() {
    echo "${BBB_VERSION}" > ${IMAGE_ROOTFS}${sysconfdir}/bbb-version
}
ROOTFS_POSTPROCESS_COMMAND += "add_bbb_version_to_rootfs"
