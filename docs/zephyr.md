# Laborbuch: Polenta unter Zephyr auf dem NUCLEO-H753ZI

Gemessene Werte und Stolperstellen zu `PLAN-zephyr.md`. Der Aufbau und die Gründe stehen im Handbuch, Kapitel 11.

Hardware: NUCLEO-H753ZI (STM32H753ZI, Cortex-M7, 480 MHz, 2 MB Flash, 1 MB RAM), Pmod I2S2, Logikanalysator. Am SG250 wie der BBB, Grandmaster ist der Dante AVIO.

## 1. Arbeitsumgebung

### Vorhandenes aufgeräumt

Eine ältere Einrichtung lag auf der Windows-Seite: Workspace `C:\Users\jande\Dev\zephyrproject` mit Zephyr `main` vom 30.10.2026 (`v4.5.0-962-g0534e997eac`), 10 GB, darin nur eine Test-App für `native_sim`. Gelöscht, samt Eintrag in `~/.cmake/packages/Zephyr`. Builds über `/mnt/c` sind unter WSL2 sehr langsam.

Das Zephyr SDK 1.0.1 in `~/zephyr-sdk-1.0.1` passt zu `main` (`SDK_VERSION` = 1.0.1) und bleibt. Von den Compilern ist nur `arm-zephyr-eabi` übrig, die anderen (RISC-V, Xtensa, ARC, ...) sind gelöscht: 11 GB → 2 GB.

```bash
~/zephyr-sdk-1.0.1/gnu/arm-zephyr-eabi/bin/arm-zephyr-eabi-gcc --version
# arm-zephyr-eabi-gcc (Zephyr SDK 1.0.1) 14.3.0
```

### Workspace

Der Workspace liegt in `~/zephyr-ws`, mit eigenem Klon von polenta-aes67 als Manifest-Repository (Handbuch, E36).

```bash
python3 -m venv ~/zephyr-ws/.venv
. ~/zephyr-ws/.venv/bin/activate
pip install west                                  # west 1.5.0
cd ~/zephyr-ws
git clone https://github.com/polaris/polenta-aes67.git
# west.yml in polenta-aes67 anlegen (Zephyr a9bbd57, Allowlist cmsis, cmsis_6, hal_stm32)
west init -l polenta-aes67
west update --narrow -o=--depth=1                 # 37 s
pip install -r zephyr/scripts/requirements-base.txt
```

Ergebnis von `west list`:

| Projekt | Pfad | Commit |
| --- | --- | --- |
| zephyr | `zephyr` | `a9bbd57eb6ae` |
| cmsis | `modules/hal/cmsis` | `512cc7e895e8` |
| cmsis_6 | `modules/hal/cmsis_6` | `1c1840af7a7e` |
| hal_stm32 | `modules/hal/stm32` | `33c37c1c6e7c` |

Größe: Zephyr 768 MB, Module 1,4 GB, davon 1,3 GB `hal_stm32`. Die volle Modulliste von Zephyr hätte 82 Einträge.

Stolperstein: `west` steht nur in der venv. Ohne `. ~/zephyr-ws/.venv/bin/activate` heißt es `west: command not found`.

### Erster Build

```bash
west build -p -b nucleo_h753zi -d build/hello zephyr/samples/hello_world        # 18 s
west build -p -b nucleo_h753zi -d build/polenta polenta-aes67/apps/zephyr
```

| Abbild | Flash | RAM |
| --- | --- | --- |
| `hello_world` | 19 684 B | 4 480 B |
| `apps/zephyr` (C++17, Shell, IPv4, DHCP, Net-Shell) | 163 824 B | 38 560 B |

Beide ohne Warnung. Der Speicher des H753 erscheint in Regionen: `RAM` (512 KB AXI-SRAM), `DTCM` 128 KB, `ITCM` 64 KB, `SRAM1` bis `SRAM4`. `SRAM3` ist schon zur Hälfte belegt (16 KB): Dort liegen die DMA-Deskriptoren (192 B, `.eth_stm32_desc`) und Puffer (12 KB, `.eth_stm32_buf`) des Ethernet. `soc/st/stm32/stm32h7x/mpu_regions.c` richtet diese 16 KB über die MPU ohne Cache ein, damit DMA und CPU dieselben Daten sehen.

Die MAC-Adresse steht nicht im Devicetree des Boards. Der Treiber bildet sie aus der UID des Chips (`drivers/ethernet/dwc_mac/eth_stm32_dwc.h`): OUI von ST mit Bit für lokal verwaltete Adressen, dann drei Byte aus CRC32 der UID. Sie bleibt also gleich.

### ST-LINK in WSL

Auf Windows (PowerShell als Administrator):

```powershell
winget install usbipd
usbipd list                              # BUSID des ST-LINK
usbipd bind --busid <BUSID>              # einmalig
usbipd attach --wsl --busid <BUSID>      # nach jedem Einstecken
```

In WSL:

```bash
sudo apt install -y usbutils
sudo cp ~/zephyr-sdk-1.0.1/hosttools/sysroots/x86_64-pokysdk-linux/usr/share/openocd/contrib/60-openocd.rules /etc/udev/rules.d/
sudo udevadm control --reload && sudo udevadm trigger
lsusb | grep -i st
# Bus 001 Device 002: ID 0483:374e STMicroelectronics STLINK-V3
ls -l /dev/bus/usb/001/002 /dev/ttyACM0
# crw-rw---- 1 root plugdev ... /dev/bus/usb/001/002
# crw-rw---- 1 root plugdev ... /dev/ttyACM0
```

Die Gruppe `dialout` (`usermod -aG dialout`) war nicht nötig: Die Regeln von OpenOCD geben auch `/dev/ttyACM0` der Gruppe `plugdev`.

### Flashen, Konsole, Netz

```bash
west flash -d build/polenta --runner openocd
# wrote 163840 bytes from file build/polenta/zephyr/zephyr.hex in 3.135375s (51.031 KiB/s)
```

Ohne `--runner openocd` nähme `west` den STM32CubeProgrammer (erster Eintrag in `board.cmake`), der nicht installiert ist.

Konsole auf `/dev/ttyACM0` mit 115 200 Baud (mitgeschnitten mit pyserial aus der venv):

```
*** Booting Zephyr OS build a9bbd57eb6ae ***
[00:00:00.051,000] <inf> polenta: Polenta on nucleo_h753zi/stm32h753xx
[00:00:01.752,000] <inf> phy_mii: PHY (0) Link speed 100 Mb, full duplex
[00:00:06.860,000] <inf> polenta: address 192.168.178.105, lease 864000 s
```

`net iface` in der Shell: MAC `02:80:E1:79:2F:1E` (OUI von ST `00:80:E1` mit Bit für lokal verwaltet), 100 Mbit/s Vollduplex, `192.168.178.105/24`, Gateway und DHCP-Server `192.168.178.1`, Lease 10 Tage. Auffällig: `IPv4 multicast addresses (max 1)`. Für SAP und RTP braucht es mindestens zwei (`CONFIG_NET_IF_MCAST_IPV4_ADDR_COUNT`, Schritt 2).

| Test | Ergebnis |
| --- | --- |
| `ping -c 5` vom PC | 0 % Verlust, 0,34/0,45/0,62 ms |
| `ping -c 5` vom BBB | 0 % Verlust, 0,46/0,77/1,34 ms |
| `net ping -c 3 192.168.178.115` vom Nucleo | 0 % Verlust (Anzeige in ganzen ms: 0 ms) |
| Reset über OpenOCD (`reset run`) | nach 10 s noch keine Antwort, nach 20 s wieder da |

Nach dem Reset dauerte DHCP länger als nach dem Flashen. Ursache nicht untersucht; beobachten.

### Debuggen

```bash
west debugserver -d build/polenta --runner openocd &      # GDB-Server auf :3333
arm-zephyr-eabi-gdb -q build/polenta/zephyr/zephyr.elf \
    -ex "target extended-remote :3333" -ex "monitor reset halt" \
    -ex "break main" -ex "continue"
# Breakpoint 1, main () at .../apps/zephyr/src/main.cpp:32
```

Stolperstein: `monitor resume` vor `detach` bei noch gesetztem Haltepunkt ließ OpenOCD „halted due to breakpoint, current mode: Handler SecureFault, pc 0x00000007“ melden. Das Board lief trotzdem weiter (`ping` ging). Sauberer: erst `delete`, dann `detach`.

Prüfen von Schritt 0 bestanden: Adresse per DHCP, `ping` in beide Richtungen, Shell antwortet, Haltepunkt in `main()`. Nicht geprüft: Aus- und Einschalten (USB neu einstecken verlangt ein neues `usbipd attach`).
