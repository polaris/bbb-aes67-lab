SUMMARY = "Polenta, a small AES67 audio-over-IP stack"
DESCRIPTION = "Receives, plays and sends AES67 streams: sap-list, rtp-rx, \
rtp-play, rtp-tx and clock-info."
HOMEPAGE = "https://github.com/polaris/polenta-aes67"
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://LICENSE;md5=7ffc3c218f5d10b53c3e4db4e86b8ab9"

SRC_URI = "git://github.com/polaris/polenta-aes67.git;protocol=https;branch=master"
# Fixed revision: an update of the stack is a deliberate change here.
# Keep it in step with the submodule aes67/ of the lab repository.
# This is the commit of the release v0.1.0 (Yocto needs the hash, a tag
# name would make the fetcher ask the network at every parse).
SRCREV = "ef308dcc55c745ca743e05010665392c49227c7d"
PV = "0.1.0"

# rtp-play outputs through ALSA.
DEPENDS = "alsa-lib"

inherit cmake

# Same build type as the preset bbb. The tests switch themselves off
# when cross-compiling; say it anyway.
EXTRA_OECMAKE = "-DAES67_BUILD_TESTS=OFF -DCMAKE_BUILD_TYPE=RelWithDebInfo"
