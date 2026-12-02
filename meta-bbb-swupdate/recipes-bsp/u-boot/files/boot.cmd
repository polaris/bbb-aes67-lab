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

# Auslöser für das Update-System prüfen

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

# Reihenfolge der Versuche: mit Auslöser zuerst das Update-System, sonst
# zuerst A/B. Der jeweils andere Weg bleibt als Ersatz, falls der erste
# nicht startet. Ein erfolgreiches bootz kehrt nicht zurück.
if test -n "${rescue_reason}"; then
    setenv ab_steps "rescue ab"
else
    setenv ab_steps "ab rescue"
fi

for ab_step in ${ab_steps}; do

    if test "${ab_step}" = "rescue"; then
        if test -z "${rescue_reason}"; then
            setenv rescue_reason "no bootable side"
        fi
        echo "A/B: Update system: ${rescue_reason}"
        if load ${devtype} ${devnum}:1 ${kernel_addr_r} zImage && load ${devtype} ${devnum}:1 ${fdt_addr_r} ${fdtfile} && load ${devtype} ${devnum}:1 ${ramdisk_addr_r} swupdate-image.cpio.gz.u-boot; then
            setenv bootargs console=ttyS0,115200n8 panic=5 omap_wdt.early_enable=1
            bootz ${kernel_addr_r} ${ramdisk_addr_r} ${fdt_addr_r}
        fi
        echo "A/B: Update system: failed to start"
    fi

    if test "${ab_step}" = "ab"; then
        # Rückfall nach zu vielen Starts im Test (Schritt 7)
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

        if test "${rootpart}" = "2"; then
            setenv otherpart 3
        else
            setenv otherpart 2
        fi

        # Erst die aktive Seite, dann die andere
        for ab_part in ${rootpart} ${otherpart}; do
            echo "A/B: booting from ${devtype} ${devnum}:${ab_part}"
            if load ${devtype} ${devnum}:${ab_part} ${kernel_addr_r} /boot/zImage && load ${devtype} ${devnum}:${ab_part} ${fdt_addr_r} /boot/${fdtfile} && part uuid ${devtype} ${devnum}:${ab_part} rootuuid; then
                if test "${ab_part}" != "${rootpart}"; then
                    # Aktive Seite lädt nicht: dauerhaft auf die andere
                    # wechseln, ein Update im Test gilt als gescheitert
                    echo "A/B: rootpart ${rootpart} not loadable, switching to rootpart ${ab_part}"
                    setenv rootpart ${ab_part}
                    if test "${ustate}" = "1"; then
                        setenv ustate 3
                    fi
                    setenv ab_count 0
                    saveenv
                fi
                # panic=5: nach einer Kernel-Panic neu starten (Kernel-Vorgabe: für immer warten)
                # omap_wdt.early_enable=1: Watchdog von U-Boot weiterlaufen lassen, der Treiber
                #   schaltet ihn sonst beim Laden ab
                setenv bootargs console=ttyS0,115200 panic=5 omap_wdt.early_enable=1 root=PARTUUID=${rootuuid} rootwait
                bootz ${kernel_addr_r} - ${fdt_addr_r}
            fi
            echo "A/B: ${devtype} ${devnum}:${ab_part} failed to start"
        done
    fi

done

echo "A/B: nothing bootable"
