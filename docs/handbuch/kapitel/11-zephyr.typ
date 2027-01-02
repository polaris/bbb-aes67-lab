#import "../vorlage.typ": *

= Plattform Zephyr <kap-zephyr>

Dieses Kapitel beschreibt die zweite Plattform: Polenta unter Zephyr auf einem NUCLEO-H753ZI. Es wächst mit den Schritten aus `PLAN-zephyr.md`. Stand: Schritt 0, die Arbeitsumgebung, ist abgeschlossen. Die einzelnen Befehle mit ihren Ausgaben stehen im Laborbuch `docs/zephyr.md`, hier geht es um den Aufbau und die Gründe, wie in Kapitel 5 für den BBB.

Auf dem Mikrocontroller gibt es kein Betriebssystem, auf dem Programme laufen. Zephyr, der Netzwerkstack, der Kern von Polenta und die eigene Verdrahtung werden zu einem einzigen Abbild gebunden und auf das Board geflasht. Dieses Abbild heißt bei Zephyr *Anwendung*. Sie entspricht beim BBB dem Image aus `meta-bbb` und den Programmen aus `apps/` zusammen.

== Was wohin gehört <kap-zephyr-aufbau>

#figure(
  table(
    columns: (auto, 1fr, 1fr),
    table.header[Datei in polenta-aes67][Inhalt][Gegenstück beim BBB],
    [`west.yml`], [Welcher Commit von Zephyr und welche Module gebaut werden.], [`SRCREV`, die Layer in `bblayers.conf`],
    [`apps/zephyr/CMakeLists.txt`], [Bindet Zephyr ein (`find_package(Zephyr)`) und nennt die Quellen.], [Rezept mit `inherit cmake`],
    [`apps/zephyr/prj.conf`], [Kconfig: welche Teile von Zephyr drin sind (C++, Shell, Netzwerk, DHCP) und wie groß Puffer und Stacks sind.], [`local.inc`, Kernel-Fragmente, `IMAGE_INSTALL`],
    [`apps/zephyr/boards/<board>.overlay`], [Devicetree: Pins, Takte, PPS, später die Partitionen. Kommt mit dem Pmod in Schritt 4.], [Devicetree im Kernel],
    [`apps/zephyr/src/`], [Threads und Befehle in der Shell, die den Kern verdrahten.], [`apps/`, Init-Skripte],
    [`zephyr/module.yml`, `platform/zephyr/`], [Polenta als Zephyr-Modul und die Plattformschicht. Kommen in Schritt 2.], [`platform/linux/`],
  ),
  caption: [Die Teile für Zephyr in polenta-aes67.],
)

#entscheidung(
  [Die Anwendung liegt im Stack],
  lage: [Die Firmware für das Nucleo braucht einen Ort: Manifest, Kconfig, Devicetree, etwas Code.],
  optionen: [Ein eigenes Repository `polenta-zephyr`, das polenta-aes67 als Modul holt; `apps/zephyr/` in polenta-aes67.],
  wahl: [`apps/zephyr/` in polenta-aes67, dazu `west.yml` im Wurzelverzeichnis. polenta-aes67 ist damit das Manifest-Repository.],
  beleg: [Die Anwendung hat kaum eigenen Code; alles Portable liegt im Kern und in `platform/zephyr/`. Eine Änderung am Kern und die passende an der Anwendung landen in einem Commit, eine CI baut beides. Wer den Stack unter Linux nutzt, braucht `west` nicht. Ein eigenes Repository lohnt sich erst für eigene Hardware.],
)

== Workspace und Manifest <kap-zephyr-west>

Zephyr besteht aus vielen Git-Repositories: dem Kernel, den HALs der Hersteller, Bibliotheken, MCUboot. `west` holt sie nach einem *Manifest* (`west.yml`) in einen *Workspace* und führt Build, Flashen und Debuggen aus. Das Manifest nennt für jedes Repository einen festen Commit, wie `SRCREV` im Yocto-Rezept.

```
manifest:
  self:
    path: polenta-aes67
  remotes:
    - name: zephyrproject-rtos
      url-base: https://github.com/zephyrproject-rtos
  projects:
    - name: zephyr
      remote: zephyrproject-rtos
      revision: a9bbd57eb6ae42f0a814e9462ef1813f7612a2b1
      import:
        name-allowlist: [cmsis, cmsis_6, hal_stm32]
```

#figure(
  table(
    columns: (auto, 1fr),
    table.header[Zeile][Warum],
    [`self: path`], [polenta-aes67 ist das Manifest-Repository und liegt im Workspace unter diesem Namen. Zephyr nennt diese Anordnung Topologie T2.],
    [`revision`], [Ein fester Commit auf `main` vom 02.01.2027. Das Release 4.5.1 reicht nicht, siehe die Entscheidung unten.],
    [`import`], [Zephyr bringt selbst ein Manifest mit 82 Modulen mit. `import` übernimmt es, die Allowlist lässt nur die drei durch, die der Build für den STM32H7 braucht: CMSIS (Kern des Cortex-M, beide Fassungen) und die HAL von ST. MCUboot kommt in Schritt 8 dazu.],
  ),
  caption: [Die Zeilen von `west.yml`.],
)

Den Workspace legen drei Befehle an: `west init -l polenta-aes67` macht den Ordner darüber zum Workspace, `west update --narrow -o=--depth=1` holt Zephyr und die Module ohne ihre Geschichte, und `pip install -r zephyr/scripts/requirements-base.txt` installiert die Python-Pakete, die der Build braucht. Das dauerte 37 s und belegt 2,2 GB: 768 MB Zephyr, 1,4 GB Module (fast alles davon die HAL von ST für alle Reihen).

#figure(
  table(
    columns: (auto, 1fr),
    table.header[Pfad][Inhalt],
    [`~/zephyr-ws/.venv/`], [Python mit `west` 1.5.0 und den Paketen für den Build.],
    [`~/zephyr-ws/.west/config`], [Merkt sich, wo das Manifest liegt.],
    [`~/zephyr-ws/polenta-aes67/`], [Klon von polenta-aes67, das Manifest-Repository. Hier entstehen die Teile für Zephyr.],
    [`~/zephyr-ws/zephyr/`, `modules/`], [Von `west update` geholt, nicht von Hand ändern.],
    [`~/zephyr-ws/build/`], [Build-Verzeichnisse, eines pro Anwendung und Board.],
    [`~/zephyr-sdk-1.0.1/`], [Compiler für ARM, OpenOCD und weitere Werkzeuge. CMake findet das SDK über `~/.cmake/packages/Zephyr-sdk`.],
  ),
  caption: [Workspace und SDK.],
)

#entscheidung(
  [Zephyr auf einem Commit von `main`],
  lage: [Der Build braucht eine feste Version von Zephyr. Das neueste Release ist 4.5.1 vom 17.12.2026.],
  optionen: [Release 4.5.1; ein fester Commit auf `main`; immer der neueste Stand von `main`.],
  wahl: [Ein fester Commit auf `main`. Beim nächsten Release (4.6) wechselt das Manifest auf dieses.],
  beleg: [In 4.5.1 fehlt die Schwelle für Steps im PTP-Regler (`PTP_SERVO_STEP_THRESHOLD_MS`). Ohne sie zieht der Regler einen Sprung der PTP-Zeit nur langsam nach, und bei ARB springt die Zeit bei jedem Neustart des AVIO (@kap-zeit). Ein fester Commit baut morgen dasselbe; der neueste Stand von `main` würde still wechseln, wie `AUTOREV` in Yocto.],
)

#entscheidung(
  [Workspace außerhalb des Labors, mit eigenem Klon],
  lage: [`west` legt Zephyr und die Module in den Ordner über dem Manifest-Repository. Im Labor ist polenta-aes67 das Submodul `aes67/`.],
  optionen: [Das Submodul als Manifest-Repository nutzen; einen eigenen Workspace mit eigenem Klon von polenta-aes67 anlegen.],
  wahl: [Workspace `~/zephyr-ws` mit eigenem Klon. Das Submodul im Labor bleibt, was es war: der gepinnte Stand für Yocto und die Doku.],
  beleg: [Mit dem Submodul als Manifest landeten 2,2 GB Zephyr und Module mitten im Labor, neben `meta-bbb`. Der Preis sind zwei Arbeitskopien desselben Repositories. Sie werden über GitHub abgeglichen, so wie bisher Submodul und Rezept.],
)

*Werkzeuge.* Das Zephyr SDK 1.0.1 ist die Version, die `main` verlangt (Datei `SDK_VERSION`). Es enthielt Compiler für rund 30 Architekturen, 11 GB; übrig sind nur `arm-zephyr-eabi` (GCC 14.3) und die Host-Werkzeuge, 2 GB. Beide Boards im Labor, das Nucleo und das nRF52840-DK, sind ARM. CMake 4.2, Ninja und `dtc` kommen aus Ubuntu.

== Die Anwendung <kap-zephyr-app>

*Kconfig oder Devicetree?* Zephyr trennt zwei Arten von Einstellungen. Kconfig (`prj.conf`) sagt, welche Software im Abbild ist und wie sie eingestellt ist: `CONFIG_NETWORKING=y`, die Größe des Heaps, die Zahl der Netzwerkpuffer. Der Devicetree sagt, welche Hardware es gibt und wie sie angeschlossen ist: welcher Pin LRCK ist, welcher Takt SAI1 speist. Das Board bringt seinen Devicetree mit (`boards/st/nucleo_h753zi/nucleo_h753zi.dts`); die Anwendung ändert ihn mit einem Overlay, ohne Zephyr anzufassen.

#figure(
  table(
    columns: (1fr, 1.2fr),
    table.header[Zeilen in `prj.conf`][Wofür],
    [`CONFIG_CPP`, `CONFIG_STD_CPP17`], [C++17 wie der Kern. Ausnahmen und RTTI sind bei Zephyr von sich aus aus.],
    [`CONFIG_LOG`, `CONFIG_SHELL`], [Meldungen und Shell auf der seriellen Schnittstelle des ST-LINK.],
    [`CONFIG_NETWORKING`, `CONFIG_NET_IPV4`, `CONFIG_NET_UDP`, `CONFIG_NET_ARP`], [Netzwerk mit IPv4 und UDP, IPv6 aus.],
    [`CONFIG_NET_DHCPV4`, `CONFIG_NET_MGMT_EVENT`], [Adresse per DHCP und eine Meldung, wenn sie gebunden ist.],
    [`CONFIG_NET_SHELL`], [`net iface`, `net ping`, `net arp` in der Shell.],
    [`CONFIG_NET_HOSTNAME`], [Name `polenta` in der DHCP-Anfrage, damit der Router das Board benennt.],
  ),
  caption: [Kconfig der Anwendung in Schritt 0.],
)

`src/main.cpp` startet DHCP auf der Schnittstelle und meldet sich über einen Rückruf von `net_mgmt`, sobald die Adresse gebunden ist. Danach endet `main()`; Netzwerk und Shell laufen in eigenen Threads von Zephyr weiter.

*Die MAC-Adresse.* Der Devicetree des Boards nennt keine. Der Treiber bildet sie dann aus der Seriennummer des Chips: CRC32 über die 12 Byte der UID, davor das OUI von ST mit gesetztem Bit für lokal verwaltete Adressen (`drivers/ethernet/dwc_mac/eth_stm32_dwc.h`). Sie bleibt also bei jedem Start gleich, und der Router vergibt dieselbe IP-Adresse.

*Bauen.* `west build -b nucleo_h753zi -d build/polenta polenta-aes67/apps/zephyr` konfiguriert mit CMake und baut mit Ninja. Der Build läuft ohne Warnung.

#figure(
  table(
    columns: (1fr, auto, auto),
    table.header[Abbild][Flash][RAM],
    [`samples/hello_world`], [19,7 KB], [4,5 KB],
    [`apps/zephyr`, Schritt 0 (Netzwerk, DHCP, Shell, C++)], [160 KB], [38 KB],
    [verfügbar auf dem STM32H753ZI], [2 MB], [512 KB AXI-SRAM, dazu DTCM und SRAM1 bis 4],
  ),
  caption: [Größe der Abbilder. Die Slots für MCUboot im Devicetree des Boards sind je 256 KB groß; Schritt 8 muss sie vergrößern, sobald die Anwendung wächst.],
)

== Flashen und Konsole <kap-zephyr-flash>

Der ST-LINK des Nucleo (STLINK-V3, USB-ID `0483:374e`) ist Programmiergerät und serielle Schnittstelle zugleich. Er hängt am USB-Port CN1 oben auf dem Board.

*USB unter WSL2.* WSL2 ist eine virtuelle Maschine und sieht USB-Geräte des PCs nicht von selbst. `usbipd-win` reicht ein Gerät über das Netz an WSL durch (USB/IP). Das braucht drei Schritte auf der Windows-Seite und zwei in WSL:

#figure(
  table(
    columns: (auto, auto, 1fr),
    table.header[Wo][Befehl][Wozu],
    [PowerShell (Admin)], [`winget install usbipd`], [Einmal: `usbipd-win` installieren.],
    [PowerShell (Admin)], [`usbipd list`], [Die BUSID des ST-LINK finden.],
    [PowerShell (Admin)], [`usbipd bind --busid <BUSID>`], [Einmal: das Gerät zum Teilen freigeben.],
    [PowerShell], [`usbipd attach --wsl --busid <BUSID>`], [Nach jedem Einstecken: an WSL durchreichen. Windows sieht das Gerät dann nicht mehr.],
    [WSL], [udev-Regeln, siehe unten], [Einmal: Rechte für den ST-LINK und seine serielle Schnittstelle.],
    [WSL], [`sudo apt install usbutils`], [Einmal: bringt `lsusb`.],
    [WSL], [`lsusb`], [Prüfen: `STMicroelectronics STLINK-V3` erscheint.],
  ),
  caption: [Den ST-LINK an WSL2 durchreichen.],
)

Die udev-Regeln liefert das SDK mit OpenOCD. Sie geben den ST-LINK und seine serielle Schnittstelle `/dev/ttyACM0` der Gruppe `plugdev`, zu der der Benutzer schon gehört. Ohne sie bräuchten OpenOCD und das Terminal `sudo`:

```
sudo cp ~/zephyr-sdk-1.0.1/hosttools/sysroots/x86_64-pokysdk-linux/\
        usr/share/openocd/contrib/60-openocd.rules /etc/udev/rules.d/
sudo udevadm control --reload && sudo udevadm trigger
```

Die Gruppe `dialout`, die man für serielle Geräte oft braucht, ist hier nicht nötig: Die Regeln von OpenOCD geben `/dev/ttyACM0` der Gruppe `plugdev`.

*Flashen.* `west flash -d build/polenta --runner openocd` schreibt das Abbild in 3 s (164 KB, 51 KB/s). OpenOCD kommt aus dem SDK. Ohne `--runner` versucht `west` den STM32CubeProgrammer, den die Datei `board.cmake` des Boards als Erstes nennt; der ist nicht installiert und wird nicht gebraucht.

*Konsole.* Die Shell läuft mit 115 200 Baud auf `/dev/ttyACM0`. Ein Terminal wie `picocom` oder `python -m serial.tools.miniterm` aus der venv genügt. Nach dem Flashen meldet sich das Board so:

```
*** Booting Zephyr OS build a9bbd57eb6ae ***
<inf> polenta: Polenta on nucleo_h753zi/stm32h753xx
<inf> phy_mii: PHY (0) Link speed 100 Mb, full duplex     (nach 1,8 s)
<inf> polenta: address 192.168.178.105, lease 864000 s   (nach 6,9 s)
```

`net iface` in der Shell zeigt Adresse, Gateway und DHCP-Zustand. Dabei fällt eine Grenze für später auf: „IPv4 multicast addresses (max 1)“. Für SAP und RTP braucht das Board zwei Gruppen; Schritt 2 stellt das in Kconfig um.

*Debuggen.* `west debugserver -d build/polenta --runner openocd` startet den GDB-Server von OpenOCD auf Port 3333, `arm-zephyr-eabi-gdb` aus dem SDK verbindet sich mit `target extended-remote :3333`. Ein Haltepunkt auf `main` hält in `main.cpp`, Zeile 32. `west debug` verbindet beides in einem Schritt; VS Code mit der Erweiterung Cortex-Debug nutzt denselben Server.

Geprüft in Schritt 0: `ping` vom PC (0,45 ms im Mittel) und vom BBB (0,77 ms) ohne Verlust, `net ping` vom Board zum BBB, Haltepunkt in `main()`.

#fragen(
  [Was entspricht beim Nucleo dem Image des BBB, und warum gibt es kein Gegenstück zu den Programmen unter `/usr/bin`?],
  [Wozu dient die Allowlist im Manifest, und was geschähe ohne sie?],
  [Wohin gehört die Belegung der Pins des Pmod, wohin die Größe des Heaps, und warum?],
)
