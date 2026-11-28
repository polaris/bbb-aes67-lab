# A/B-Bootskript
# rootpart: 2 = root_a, 3 = root_b (gesetzt von SWUpdate oder fw_setenv)

if test -z "${rootpart}"; then
    setenv rootpart 2
fi

if test -z "${ab_limit}"; then
    setenv ab_limit 3
fi

if test -z "${ab_count}"; then
    setenv ab_count 0
fi

# Auslöser prüfen -> falls ja: Update-System laden, bootz

setenv rescue_reason
if test "${rescue}" = "1"; then
    setenv rescue_reason "rescue=1"
fi
if test "${recovery_status}" = "in_progress"; then
    setenv rescue_reason "recovery_status=in_progress"
fi
if test -z "${rescue_reason}"; then
    usb start
    if test -e usb 0:1 update.swu; then
        setenv rescue_reason "update.swu on USB"
    fi
fi
if test -n "${rescue_reason}"; then
    echo "A/B: Update system: ${rescue_reason}"
    load ${devtype} ${devnum}:1 ${kernel_addr_r} zImage
    load ${devtype} ${devnum}:1 ${fdt_addr_r} ${fdtfile}
    load ${devtype} ${devnum}:1 ${ramdisk_addr_r} swupdate-image.cpio.gz.u-boot
    setenv bootargs console=ttyS0,115200n8 panic=5 omap_wdt.early_enable=1
    bootz ${kernel_addr_r} ${ramdisk_addr_r} ${fdt_addr_r}
    echo "A/B: Update system: bootz failed, falling back to A/B"
fi

if test "${ustate}" = "1"; then
    setexpr ab_count ${ab_count} + 1
    if test "${ab_count}" -gt "${ab_limit}"; then
        if test "${rootpart}" = "2"; then
            setenv rootpart 3
        else
            setenv rootpart 2
        fi
        echo "A/B: ab_count ${ab_count} > ab_limit ${ab_limit}, switching to rootpart ${rootpart}"
        setenv ab_count 0
        setenv ustate 3
    fi
    saveenv
fi

echo "A/B: booting from ${devtype} ${devnum}:${rootpart}"

load ${devtype} ${devnum}:${rootpart} ${kernel_addr_r} /boot/zImage
load ${devtype} ${devnum}:${rootpart} ${fdt_addr_r} /boot/${fdtfile}

part uuid ${devtype} ${devnum}:${rootpart} rootuuid

# panic=5: nach einer Kernel-Panic neu starten (Kernel-Vorgabe: für immer warten)
# omap_wdt.early_enable=1: Watchdog von U-Boot weiterlaufen lassen, der Treiber
#   schaltet ihn sonst beim Laden ab
setenv bootargs console=ttyS0,115200 panic=5 omap_wdt.early_enable=1 root=PARTUUID=${rootuuid} rootwait

bootz ${kernel_addr_r} - ${fdt_addr_r}
