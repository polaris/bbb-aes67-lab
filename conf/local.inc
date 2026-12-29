BB_NUMBER_THREADS = "8"
PARALLEL_MAKE = "-j 8"
EXTRA_IMAGE_FEATURES:append:pn-bbb-image = " ssh-server-dropbear tools-debug"

# PREEMPT_RT kernel (meta-bbb/recipes-kernel/linux/linux-yocto-rt_%.bbappend).
# Remove this line to go back to the standard linux-yocto kernel.
PREFERRED_PROVIDER_virtual/kernel = "linux-yocto-rt"
