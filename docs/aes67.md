# AES67 auf dem BeagleBone Black

Dez 28, 2026 · @Jan Deinhard

Ziel: ein eigener AES67-Stack in C++, zuerst unter Linux auf dem BeagleBone Black, später unter Zephyr auf einem STM32. Grundlage ist das Image aus `docs/anleitung.md` mit PTP (Abschnitte 11 bis 15) und SWUpdate (Abschnitte 16 bis 23). Der Plan dazu steht in `PLAN-aes67.md`.

## 1. Arbeitsumgebung

Nach dem Einschalten läuft PTP ohne Handarbeit: `ptp4l` und `phc2sys` starten als Dienste. Eigener Code wird mit einem Yocto-SDK übersetzt und per `scp` nach `/data` kopiert.

### ptp4l mit Konfigurationsdatei

`ptp4l` liest eine Konfigurationsdatei nur mit `-f`. Jede Option der Datei gibt es auch als lange Option auf der Kommandozeile, die Kommandozeile gewinnt. Was fehlt, nimmt den eingebauten Standard (gleich `configs/default.cfg` im Quellcode). In der Datei steht deshalb nur, was vom Standard abweicht:

```ini
[global]
clientOnly          1
priority1           255
dscp_event          46
dscp_general        46
verbose             0
summary_interval    6

[eth0]
```

- `clientOnly 1` ersetzt `-s`. Der alte Name `slaveOnly` geht noch, gibt aber eine Warnung aus.
- `priority1 255` wie in Abschnitt 15 der Anleitung.
- `dscp_event` und `dscp_general` 46 (EF) passen zur Queue 8 im Switch (Abschnitt 13 der Anleitung). Standard ist 0.
- `summary_interval 6`: eine Zusammenfassung alle 2⁶ = 64 s statt jede Sekunde. Der Wert ist ein Zweierlogarithmus, `ptp4l` rechnet die Zahl der Messungen aus dem Sync-Intervall des Masters aus.
- Der Abschnitt `[eth0]` ersetzt `-i eth0`.
- `time_stamping hardware` ist Standard und fehlt deshalb.

Die Datei ersetzt in `linuxptp_%.bbappend` die mitgelieferte `/etc/linuxptp/ptp4l.conf` (eine Kopie von `default.cfg`).

### Init-Skripte

Das Rezept `linuxptp` aus `meta-oe` bringt nur systemd-Units mit, das Image nutzt sysvinit. Ein `bbappend` reicht, ein eigenes Rezept ist nicht nötig. `meta-bbb/recipes-connectivity/linuxptp/` enthält:

| Datei | Zweck |
| --- | --- |
| `linuxptp_%.bbappend` | Konfiguration und beide Init-Skripte installieren, `update-rc.d` |
| `files/ptp4l.conf` | Konfiguration wie oben |
| `files/ptp4l` | Init-Skript für `ptp4l` |
| `files/phc2sys` | Init-Skript für `phc2sys` |

Beide Skripte folgen dem Muster von Dropbear: `start-stop-daemon -S -b -m -p /var/run/<name>.pid`. `-b` schickt das Programm in den Hintergrund. Das ist nötig, weil die rc-Skripte nacheinander laufen und ein Programm im Vordergrund den Start blockiert. `-m -p` legt die PID-Datei an, über die `stop` den richtigen Prozess beendet.

`update-rc.d` kennt pro Paket nur ein `INITSCRIPT_NAME`. Für zwei Skripte bekommt `phc2sys` ein eigenes Paket:

```bitbake
PACKAGES =+ "${PN}-phc2sys-init"
FILES:${PN}-phc2sys-init = "${sysconfdir}/init.d/phc2sys"
RDEPENDS:${PN}-phc2sys-init = "${PN}"

INITSCRIPT_PACKAGES = "${PN} ${PN}-phc2sys-init"
INITSCRIPT_NAME:${PN} = "ptp4l"
INITSCRIPT_PARAMS:${PN} = "start 20 2 3 4 5 . stop 75 0 1 6 ."
INITSCRIPT_NAME:${PN}-phc2sys-init = "phc2sys"
INITSCRIPT_PARAMS:${PN}-phc2sys-init = "start 30 2 3 4 5 . stop 70 0 1 6 ."
```

- `=+` hängt das Paket vorne an. Das erste Paket, dessen `FILES` passt, bekommt die Datei, sonst landete sie in `${PN}`.
- `update-rc.d.bbclass` hängt beim Verpacken den Paketnamen an `OVERRIDES` an. Dadurch greifen `INITSCRIPT_NAME:<paket>` und `INITSCRIPT_PARAMS:<paket>`.
- Kein `inherit allarch` wie in `auto-update.bb`: Das schaltet den Cross-Compiler ab, und linuxptp ist C-Code (Fehler `errno.h: No such file or directory`).
- Reihenfolge: `phc2sys` startet nach `ptp4l` (S30 nach S20) und endet vorher (K70 vor K75). `ptp4l` endet vor dem Netz (K75 vor `K80networking`). Bei gleicher Nummer entscheidet der Name, `K80networking` liefe sonst vor `K80ptp4l`.

Im Image `bbb-image.bb`:

```bitbake
IMAGE_INSTALL:append = " ethtool linuxptp linuxptp-phc2sys-init"
```

Prüfen auf dem Board:

```bash
ls /etc/rc5.d /etc/rc0.d            # S20ptp4l S30phc2sys, K70phc2sys K75ptp4l
pgrep ptp4l; cat /var/run/ptp4l.pid
pmc -u -b 0 'GET PORT_DATA_SET' | grep portState
/etc/init.d/phc2sys restart          # neue PID
```

Die Meldungen stehen in `/var/log/messages`. BusyBox-syslogd schreibt in eine Datei, `logread` findet deshalb keinen Puffer. Er rotiert bei 200 KB und behält eine alte Datei.

### phc2sys und die Zeitskala ARB

Das Init-Skript startete in Schritt 0:

```bash
phc2sys -s eth0 -c CLOCK_REALTIME -w -u 60
```

Seit Schritt 4 kommen `-O 1000000000 -S 0.01` dazu, und `ptp4l.conf` setzt `step_threshold 0.01`. Die Systemuhr steht damit nicht mehr auf 1970, sondern auf 2001-09-09 plus der Laufzeit des AVIO. Die Gründe stehen in Abschnitt 5 unter „Neustart des AVIO“. Dieser Abschnitt beschreibt den Stand von Schritt 0.

- `-w` wartet, bis `ptp4l` `SLAVE` meldet, und holt den UTC-Versatz vom Grandmaster. Läuft `ptp4l` noch nicht, schreibt `phc2sys` jede Sekunde „Waiting for ptp4l...“ und versucht es weiter.
- `-u 60` schreibt eine Zusammenfassung pro 60 Messungen, also eine Zeile pro Minute.

Der AVIO meldet die Zeitskala ARB statt PTP:

```
$ pmc -u -b 0 'GET TIME_PROPERTIES_DATA_SET'
	currentUtcOffset      0
	ptpTimescale          0
	timeSource            0xa0
```

Weitere Werte des Grandmasters `001dc1.fffe.502785`: `priority1` 249, `clockClass` 248 (keine externe Referenz), `stepsRemoved` 1.

Bei ARB nimmt `phc2sys -w` den Versatz 0 (`pmc_agent.c`). `CLOCK_REALTIME` ist damit gleich der PTP-Zeit des AVIO, und die beginnt beim letzten Start des AVIO:

```
$ date
Thu Jan  1 02:16:59 UTC 1970
```

Ein `date -s` auf ein anderes Datum holt `phc2sys` sofort zurück. Der Kernel kennt keinen TAI-Versatz, `CLOCK_TAI` ist auf dem Board gleich `CLOCK_REALTIME`. Auf einem PC mit NTP liegen beide 37 s auseinander.

Gemessen am Aufbau mit SG250 und AVIO:

| Wert | Bedeutung | gemessen |
| --- | --- | --- |
| rms / max | Versatz Systemuhr zur PHC in ns | 26–31 / ca. 70 |
| freq | Frequenzkorrektur der Systemuhr in ppb | ca. +43 300 (`ptp4l`: ca. +42 800) |
| delay | Dauer des Auslesens der PHC in ns | ca. 600 |
| `phc_ctl eth0 cmp` | PHC gegen `CLOCK_REALTIME` | 21 ns |

Die erste Zusammenfassung von `phc2sys` enthält den Sprung der Systemuhr auf 1970 und zeigt deshalb ein riesiges `max` (zum Beispiel 1,52·10¹⁸ ns für einen Sprung von 2018 auf 1970).

Folgen des Datums 1970:

- Syslog und Dateizeiten tragen 1970. Ein Log lässt sich nur über die Laufzeit des Kernels (`[84.904]`) einem Ereignis zuordnen.
- Zertifikate (TLS) und zeitabhängige Signaturen gelten 1970 nicht. Das betrifft spätere Updates über das Netz.
- Die PTP-Zeit des ganzen Netzes beginnt bei jedem Start des AVIO neu. Er hängt per USB am PC: Ein Neustart des PCs oder ein Abbruch der USB-Versorgung setzt die PTP-Zeit zurück, und die RTP-Zeitstempel springen mit. Deshalb den AVIO über ein USB-Netzteil versorgen.

### Zeit beim Start

Das Board hat keine gepufferte Uhr. Die Zeit vor der Synchronisation kommt aus drei Quellen:

1. Die RTC des AM335x startet nach einer Stromunterbrechung bei `2000-01-01 00:00:00` (`dmesg | grep rtc`). Bei einem Neustart ohne Stromunterbrechung läuft sie weiter.
2. `bootmisc.sh` liest `/etc/timestamp` und stellt die Uhr darauf, wenn der Wert später liegt. Zurück stellt es nie.
3. `save-rtc.sh` (S25 in `rc0` und `rc6`) schreibt beim Herunterfahren die aktuelle Uhrzeit nach `/etc/timestamp`.

Ein frisch eingespieltes rootfs enthält in `/etc/timestamp` den Wert aus dem Build: Poky setzt `REPRODUCIBLE_TIMESTAMP_ROOTFS` auf 1520598896, also `2018-03-09 12:34:56`. Der erste Start nach einem Update beginnt deshalb 2018. Nach einem Herunterfahren mit Synchronisation steht dort 1970. Das ignoriert `bootmisc.sh`, und die Uhr startet mit dem Wert der RTC.

### SDK

```bash
bitbake bbb-image -c populate_sdk
tmp/deploy/sdk/poky-glibc-x86_64-bbb-image-cortexa8hf-neon-beaglebone-yocto-toolchain-6.0.4.sh -y -d ~/sdk/bbb-6.0.4
```

Ohne `-d` installiert das Skript nach `/opt/poky/6.0.4` und braucht `sudo`. Ein installiertes SDK darf nicht verschoben werden, die Pfade sind beim Installieren fest eingetragen. Ein symbolischer Link auf das Verzeichnis geht.

Das SDK passt zu `bbb-image`: Sein Sysroot enthält die Bibliotheken und Header der Pakete im Image. Ein SDK aus `core-image-minimal` übersetzt den Code auch, kennt aber zum Beispiel später `alsa-lib` nicht.

In jeder neuen Shell:

```bash
. ~/sdk/bbb-6.0.4/environment-setup-cortexa8hf-neon-poky-linux-gnueabi
which cmake          # ~/sdk/bbb-6.0.4/sysroots/x86_64-pokysdk-linux/usr/bin/cmake
echo $CXX            # arm-poky-linux-gnueabi-g++ -mfpu=neon -mfloat-abi=hard -mcpu=cortex-a8 ...
```

Das Skript setzt `CMAKE_TOOLCHAIN_FILE`. CMake liest diese Umgebungsvariable von sich aus.

### CMake-Gerüst

Der Code liegt unter `aes67/`. Seit Schritt 7 ist das ein Submodul, das Repository heißt `polenta-aes67` (Abschnitt 8):

| Verzeichnis | Inhalt |
| --- | --- |
| `core/` | `aes67-core`: portables C++17 ohne Header des Betriebssystems, ohne Exceptions und RTTI |
| `platform/linux/` | Uhren über `clock_gettime`, später Sockets und ALSA |
| `apps/clock-info/` | zeigt die Uhren und den RTP-Zeitstempel bei 48 kHz |
| `tests/` | Tests für den Kern, laufen auf dem PC |

Die erste Funktion im Kern rechnet den RTP-Zeitstempel zu einer PTP-Zeit aus: (Samples seit der PTP-Epoche + Offset aus `a=mediaclk:direct=`) mod 2³².

Bauen auf dem PC mit Tests:

```bash
cd aes67
cmake --preset native
cmake --build --preset native
ctest --preset native
```

Bauen für das Board und starten:

```bash
. ~/sdk/bbb-6.0.4/environment-setup-cortexa8hf-neon-poky-linux-gnueabi
cmake --preset bbb
cmake --build --preset bbb
scp build/bbb/apps/clock-info root@<Board-IP>:/data/
ssh root@<Board-IP> /data/clock-info
```

Ohne geladenes SDK bricht das Preset `bbb` ab (`Not cross-compiling`), statt still für den PC zu bauen. Mit dem SDK sind die Tests abgeschaltet.

```
$ file build/native/apps/clock-info build/bbb/apps/clock-info
build/native/apps/clock-info: ELF 64-bit LSB pie executable, x86-64, ... interpreter /lib64/ld-linux-x86-64.so.2
build/bbb/apps/clock-info:    ELF 32-bit LSB pie executable, ARM, EABI5 ... interpreter /lib/ld-linux-armhf.so.3
```

`scp` braucht etwa 0,3 s. `/data` überlebt den Wechsel zwischen A und B.

### Debuggen mit gdbserver

`gdbserver` kommt über `tools-debug` ins Image, `arm-poky-linux-gnueabi-gdb` liegt im SDK. Das SDK setzt `CXXFLAGS=-O2 -g`, und CMake hängt bei `Debug` nur `-g` an. Das Preset `bbb-debug` setzt deshalb `CMAKE_CXX_FLAGS_DEBUG` auf `-O0 -g`. Bei GCC gewinnt die letzte Angabe.

Auf dem Board:

```bash
gdbserver :2345 /data/clock-info
```

Auf dem PC:

```bash
. ~/sdk/bbb-6.0.4/environment-setup-cortexa8hf-neon-poky-linux-gnueabi
cmake --preset bbb-debug && cmake --build --preset bbb-debug
$GDB -q build/bbb-debug/apps/clock-info \
    -ex "set sysroot $SDKTARGETSYSROOT" \
    -ex "target remote <Board-IP>:2345"
```

`set sysroot` sagt `gdb`, wo die Bibliotheken des Boards liegen, sonst findet es die Symbole von `ld-linux` und `libc` nicht. Die Warnung „could not convert … to UTF-32“ kommt vom `gdb` aus dem SDK und stört nicht.

In VS Code (Erweiterung C/C++) macht F5 mit „Debug on BBB“ alles in einem Zug: bauen, nach `/data` kopieren, `gdbserver` per `ssh` starten, verbinden. Board und Programm stehen in `.vscode/settings.json` (`aes67.board`, `aes67.boardIp`, `aes67.debugApp`). Die Tasks schalten die Prüfung des Host-Schlüssels ab, weil jede Seite (A und B) einen eigenen Dropbear-Schlüssel hat.

### Prüfen

Nach einem Kaltstart, ohne Anmeldung:

```bash
pmc -u -b 0 'GET PORT_DATA_SET' | grep portState    # SLAVE
pgrep -l phc2sys
date                                                # 2001-09-09 + Laufzeit des AVIO
```

In einem Fall dauerte es nach dem Einschalten etwa eine Minute, bis das Board eine IPv4-Adresse hatte und per `ssh` erreichbar war. Die Ursache ist nicht untersucht.

### Offen: PHY fehlt nach dem Einschalten

Nach manchen Kaltstarts findet der Kernel den Ethernet-PHY (SMSC LAN8710A) nicht:

```
mdio_bus 4a101000.mdio: MDIO device at address 0 is missing.
cpsw-switch 4a100000.switch: phy "/ocp/.../mdio@1000/ethernet-phy@0" not found on slave 0
```

Erkennbar ist der Fehler so:

- `eth0` hat keine IPv4-Adresse, `ptp4l` bleibt in `LISTENING`.
- `ip link` zeigt `UP,LOWER_UP` und `ethtool eth0` „Link detected: yes“, aber keine Zeile `Speed`. Ohne PHY kennt der Treiber weder Geschwindigkeit noch Duplex.
- `udhcpc` läuft, bekommt aber keine Antwort. Es schreibt nur nach stderr, im Syslog steht nichts.

Im fehlerfreien Fall steht dort:

```
davinci_mdio 4a101000.mdio: phy[0]: device 4a101000.mdio:00, driver SMSC LAN8710/LAN8720
```

Was bekannt ist:

- Der LAN8710A liest seine Adresse beim Einschalten von Strap-Pins, die zugleich RX-Datenleitungen sind. Liegen dort die falschen Pegel an, meldet er sich nicht unter Adresse 0.
- Das Board ist Revision C (`printenv board_rev` in U-Boot: `00C0`). Der Device Tree des Kernels (`am335x-bone-common.dtsi`) setzt den PHY über `reset-gpios = <&gpio1 8 ...>` zurück. Diese Leitung ist erst ab Revision C3 mit dem PHY verbunden und wirkt hier nicht.
- Ein Neustart mit `reboot` behebt den Fehler nicht. Nur eine weitere Stromunterbrechung hilft.
- Unter Linux lässt sich das EEPROM mit der Revision nicht lesen: Der Treiber `CONFIG_EEPROM_AT24` fehlt im Kernel, BusyBox hat keine `i2c`-Werkzeuge.

Nächster Schritt beim nächsten Auftreten: in U-Boot `mdio list` ansehen. Antwortet der PHY unter einer anderen Adresse, kommen zwei Abhilfen in Frage: die Adresse im Device Tree anpassen oder den PHY in U-Boot per MDIO zurücksetzen.

## 2. Verkehr analysieren

Der AVIO sendet einen AES67-Strom, mitgeschnitten mit Wireshark unter Windows. Die Mitschnitte liegen unter `aes67/tests/data/` und sind die Testdaten für die eigenen Parser:

| Datei | Inhalt |
| --- | --- |
| `ptp-sap.pcapng` | PTP und SAP, 72 s, Mitschnittfilter `udp port 319 or udp port 320 or udp port 9875` |
| `rtp-flow2-2s.pcapng` | RTP, die ersten 2000 Pakete (2 s) eines Mitschnitts von 70 s, Filter `dst host 239.69.18.158` |
| `avio-flow2.sdp` | das SDP aus der SAP-Ankündigung, unverändert mit CRLF |

Mitschnittfilter (BPF, Startseite von Wireshark) und Anzeigefilter (grüne Zeile) haben verschiedene Syntax: `udp port 319` gegen `udp.port == 319`.

Port Mirroring am SG250 war nicht nötig. IGMP Snooping ist aus, der Switch flutet allen Multicast an alle Ports. PTP (auch Delay_Req und Delay_Resp), SAP und RTP kommen damit am Port des PCs an. Mirroring braucht es erst für Unicast zwischen anderen Geräten.

### Strom im Dante Controller

Geräteansicht des AVIO-USB (Firmware 4.2.4.1, 192.168.178.111, 100 Mbit/s):

| Reiter | Einstellung |
| --- | --- |
| RTP-Konfiguration | RTP-Modus AES67, Multicast-Präfix 239.69.x.x |
| Senden | „RTP-Multicast-Fluss 2“: Left, Right an `239.69.18.158:5004`. Das (i) zeigt das SDP |
| Gerätekonfiguration | 48 kHz (im AES67-Modus fest), PCM 24, Latenz 5 ms, Unicast-Verzögerungsanfragen deaktiviert |

Ohne Audio vom PC über USB meldet der Status „Stummschaltung: Aktiv“. Die RTP-Pakete laufen trotzdem, mit Nullen als Inhalt.

### PTP

| Nachricht | Quelle | Intervall | DSCP | TTL |
| --- | --- | --- | --- | --- |
| Sync (v2) | AVIO | 250 ms (`logMessageInterval` −2) | 46 | 16 |
| Follow_Up (v2) | AVIO | 250 ms | 46 | 16 |
| Announce (v2) | AVIO | 1 s (`logMessageInterval` 0) | 46 | 16 |
| Delay_Req (v2) | Board | etwa 1 s (zufällig verteilt) | 46 | 1 |
| Delay_Resp (v2) | AVIO | auf jede Delay_Req | 46 | 16 |
| Sync, Follow_Up (v1) | AVIO | 250 ms | 56 (Port 319), 46 (Port 320) | 1 |

- Alles geht an `224.0.1.129`, Ereignisse an Port 319, die übrigen Nachrichten an Port 320. Domäne 0.
- Two-step: Sync trägt das Flag `twoStepFlag` (Flags `0x0200`), der genaue Sendezeitpunkt kommt im Follow_Up nach.
- Die Delay_Req des Boards tragen DSCP 46. Das bestätigt `dscp_event 46` aus der `ptp4l.conf`. Die TTL 1 ist der Standard von `ptp4l` (`udp_ttl`), der AVIO sendet mit 16.
- PTPv1 ist die alte Dante-Uhr. `ptp4l` ignoriert sie.

Announce des AVIO:

| Feld | Wert | Bedeutung |
| --- | --- | --- |
| `grandmasterPriority1` / `Priority2` | 249 / 120 | |
| `clockClass` | 248 | Standard, keine externe Referenz |
| `clockAccuracy` | 0xFE | unbekannt |
| `offsetScaledLogVariance` | 0xF060 | |
| `grandmasterIdentity` | `001dc1.fffe.502785` | aus der MAC des AVIO, Port 3 |
| `stepsRemoved` | 0 | der AVIO selbst ist der Grandmaster |
| `timeSource` | 0xA0 | interner Oszillator |
| Flags | `0x0000` | `ptpTimescale` 0 (ARB), `currentUtcOffsetValid` 0 |

### SAP

| Feld | Wert |
| --- | --- |
| Ziel | `239.255.255.255:9875`, DSCP 0, TTL 255 |
| Kopf | Version 1, IPv4, Ankündigung (keine Löschung), ohne Verschlüsselung und Kompression, ohne Authentisierung |
| Hash | `0x7bc2`, Ursprung 192.168.178.111 |
| Payload-Typ | `application/sdp` |
| Abstand | 30,0 s |

Das SDP (301 Byte, Zeilenende CRLF) ist dasselbe wie im Dante Controller:

```
v=0
o=- 852826 853754 IN IP4 192.168.178.111
s=AVIOUSB-502785Test : 2
i=2 channels: Left, Right
c=IN IP4 239.69.18.158/32
t=0 0
a=keywds:Dante
a=recvonly
m=audio 5004 RTP/AVP 97
a=rtpmap:97 L24/48000/2
a=ptime:1
a=ts-refclk:ptp=IEEE1588-2008:00-1D-C1-FF-FE-50-27-85:0
a=mediaclk:direct=0
```

- `c=` mit `/32`: Das ist die TTL, keine Netzmaske. Sie passt zur TTL der RTP-Pakete.
- `a=rtpmap:97 L24/48000/2`: dynamischer Payload-Typ 97, 24 Bit, 48 kHz, 2 Kanäle.
- `a=ts-refclk`: PTPv2 mit genau diesem Grandmaster, Domäne 0.
- `a=mediaclk:direct=0`: RTP-Zeitstempel = Samples seit der PTP-Epoche + 0, mod 2³².
- `a=recvonly` ist eine Eigenheit von Dante. Für einen reinen Sender wäre `sendonly` zu erwarten. Der Parser muss beides hinnehmen.

### RTP

| Feld | Wert |
| --- | --- |
| Quelle | `192.168.178.111:61440` → `239.69.18.158:5004` |
| DSCP / TTL | 34 (AF41) / 32, Don't Fragment gesetzt |
| RTP-Kopf | Version 2, ohne Padding, Erweiterung und CSRC, Marker nie gesetzt |
| Payload-Typ | 97 |
| SSRC | `0x029e38ec`, fest |
| Nutzlast | 288 Byte, Rahmen 342 Byte |
| Paketrate | 1000/s |
| Sequenznummer | +1, in 70 471 Paketen keine Lücke |
| Zeitstempel | +48 pro Paket |

Aufbau der Nutzlast: 48 Abtastzeitpunkte nacheinander, pro Zeitpunkt erst Left, dann Right, jedes Sample 3 Byte, Big Endian, Zweierkomplement. 48 × 2 × 3 = 288 Byte. Das nächste Paket trägt den Zeitstempel + 48. Mit Ethernet-, IP-, UDP- und RTP-Kopf sind es 342 Byte pro Paket (ohne Präambel und FCS), also etwa 2,7 Mbit/s.

Die Zeitstempel des Mitschnitts taugen nicht zum Messen des Jitters: Windows liefert die Pakete in Gruppen, mehr als die Hälfte der Abstände liegt unter 1 ms, der größte bei 6,8 ms. Im Mittel sind es genau 1,0000 ms. Über 70 s weicht die Uhr des PCs um −2,9 ppm von der des AVIO ab. Wireshark zeigt als Jitter 0, weil es ohne SDP im selben Mitschnitt die Taktrate von Payload-Typ 97 nicht kennt.

Grobe Probe für `a=mediaclk:direct=0` über beide Mitschnitte:

| | PTP-Mitschnitt | RTP-Mitschnitt | Differenz |
| --- | --- | --- | --- |
| Uhr des PCs | 1798441524,828 s | 1798441904,009 s | 379,181 s |
| PTP-Zeit | Follow_Up: 4359,234 s | Zeitstempel 227443202 / 48000 = 4738,400 s | 379,166 s |

Die Differenzen stimmen auf 15 ms überein. Die Uhr des PCs folgt nicht PTP. Die genaue Prüfung kommt in Schritt 4 auf dem Board. Die PTP-Zeit von 4359 s zeigt auch: Der AVIO lief beim Mitschnitt seit etwa 1 h 13 min.

## 3. SAP und SDP

Das erste eigene Programm `sap-list` lauscht auf SAP, zerlegt das SDP und listet die angekündigten Ströme. Zerlegen und Verwalten liegen im Kern, das Empfangen in der Plattformschicht.

### Aufbau

| Datei | Inhalt |
| --- | --- |
| `core/include/aes67/sap.hpp` | SAP-Kopf (RFC 2974): Version, Ankündigung oder Löschung, Message ID Hash, Quelladresse, optionaler Payload-Typ |
| `core/include/aes67/sdp.hpp` | SDP-Struktur: `o=`, `s=`, `i=`, `c=`, erstes `m=audio`, `rtpmap`, `ptime`, `ts-refclk`, `mediaclk` |
| `core/include/aes67/sap_directory.hpp` | Liste der Ströme mit Ablauf, die Zeit kommt vom Aufrufer |
| `platform/linux/include/aes67/linux/udp.hpp` | `MulticastReceiver`: Socket, `SO_REUSEADDR`, Bind an die Gruppe, `IP_ADD_MEMBERSHIP` |
| `apps/sap-list/main.cpp` | Programm: empfangen, zerlegen, Änderungen ausgeben |

Regeln, die der Parser umsetzt:

- Die SAP-Gruppe ist `239.255.255.255`, Port 9875. Das ist die Gruppe für den administrativen Bereich `239.255.0.0/16` aus RFC 2974.
- Der Payload-Typ im SAP-Kopf ist optional. Fehlt er, beginnt die Nutzlast direkt mit `v=0`. Verschlüsselte und komprimierte Pakete werden abgewiesen.
- `c=`, `ts-refclk` und `mediaclk` dürfen auf Sitzungs- und auf Medienebene stehen. Die Medienebene gewinnt.
- Unbekannte Zeilen und Attribute werden ignoriert. Pflicht sind `v=0`, `o=`, `s=`, `c=`, `m=audio` und ein `rtpmap` zum Payload-Typ.
- `ptime` wird in Mikrosekunden gespeichert, damit auch `0.125` passt.
- Ein Strom ist eindeutig durch Quelladresse und Message ID Hash. Bei Hash 0 entscheidet die `o=`-Zeile (Benutzer, Sitzungs-ID, Adresse). Neuer Hash mit derselben `o=`-Sitzung bedeutet: Strom geändert.
- Eine Löschung darf statt des ganzen SDP nur die `o=`-Zeile tragen.
- Ablauf: Ohne Ankündigung wird ein Strom nach dem Zehnfachen des Ankündigungsabstands entfernt, mindestens aber nach einer Stunde (RFC 2974, Abschnitt 4). `-t` setzt das Minimum herab.
- Die Zeit kommt aus `CLOCK_MONOTONIC`. `CLOCK_REALTIME` springt, wenn phc2sys die Uhr stellt.

### Bauen und testen

```
cd aes67
cmake --preset native && cmake --build --preset native && ctest --preset native
```

Die Tests prüfen das SDP des AVIO aus Schritt 1, die beiden SAP-Pakete aus `ptp-sap.pcapng`, fehlende und fehlerhafte Felder, alle abgeschnittenen Anfänge des SDP und den Lebenslauf eines Stroms (neu, aufgefrischt, geändert, gelöscht, abgelaufen). Den Mitschnitt liest der Test-Helfer `tests/pcapng.hpp`. Stolperstelle: Wireshark speichert Zeitstempel in Nanosekunden (`if_tsresol` 9), nicht in Mikrosekunden.

Einmal mit Sanitizern prüfen, weil `std::string_view` leicht ins Leere zeigt:

```
cmake -S . -B /tmp/asan -G Ninja -DCMAKE_BUILD_TYPE=Debug \
    -DCMAKE_CXX_FLAGS="-fsanitize=address,undefined -fno-sanitize-recover=all"
cmake --build /tmp/asan && ctest --test-dir /tmp/asan
```

Für das Board:

```
. ~/sdk/bbb-6.0.4/environment-setup-cortexa8hf-neon-poky-linux-gnueabi
cmake --preset bbb && cmake --build --preset bbb
scp build/bbb/apps/sap-list root@192.168.178.115:/data/
```

### Auf dem Board

```
root@beaglebone-yocto:~# /data/sap-list -v
listening on 239.255.255.255:9875 (eth0), timeout max(10 x interval, 3600 s)
[     1.7 s] new       192.168.178.111 #7bc2 "AVIOUSB-502785Test : 2"
             239.69.18.158:5004 ttl 32, L24/48000/2, ptime 1 ms, PT 97
             ptp IEEE1588-2008 gm 00-1D-C1-FF-FE-50-27-85 domain 0, mediaclk direct=0
...
[    31.7 s] refreshed 192.168.178.111 #7bc2 after 30.0 s
```

`-v` zeigt zusätzlich das SDP, Auffrischungen und abgewiesene Pakete.

Strom im Dante Controller gelöscht und neu angelegt:

```
root@beaglebone-yocto:~# /data/sap-list -t 60
[    11.2 s] new       192.168.178.111 #7bc2 "AVIOUSB-502785Test : 2"
             239.69.18.158:5004 ttl 32, L24/48000/2, ptime 1 ms, PT 97
             ...
[    52.4 s] deleted   192.168.178.111 #7bc2 "AVIOUSB-502785Test : 2"
             0 session(s)
[    63.6 s] new       192.168.178.111 #ab8f "AVIOUSB-502785Test : 2"
             239.69.166.161:5004 ttl 32, L24/48000/2, ptime 1 ms, PT 97
             ...
```

Beobachtungen:

- Dante kündigt alle 30 s an. RFC 2974 verlangt mindestens 300 s. Mit dem Standard-Timeout würde ein Strom ohne Löschung erst nach einer Stunde verschwinden.
- Beim Löschen schickt Dante sofort eine SAP-Löschung. Der Strom verschwindet ohne Wartezeit.
- Ein neu angelegter Strom hat einen neuen Hash und eine neue Multicast-Adresse, obwohl der Name gleich bleibt. Ein Empfänger muss Gruppe und Port deshalb aus dem aktuellen SDP nehmen, nicht fest einstellen. Die Datei `tests/data/avio-flow2.sdp` beschreibt den alten Strom und bleibt als Testdatei.

## 4. RTP empfangen

`rtp-rx` holt sich das SDP per SAP (oder aus einer Datei), tritt der Multicast-Gruppe bei, wandelt L24 um, schreibt eine WAV-Datei und zeigt jede Sekunde Verluste, Jitter und Pegel.

### Aufbau

| Datei | Inhalt |
| --- | --- |
| `core/include/aes67/rtp.hpp` | RTP-Kopf (RFC 3550, 5.1) als Sicht auf den Empfangspuffer. CSRC und Erweiterung werden übersprungen, Padding wird abgezogen |
| `core/include/aes67/l24.hpp` | L24 (big endian, verschachtelt) nach `int32_t`, und `int32_t` nach 24 Bit little endian für WAV |
| `core/include/aes67/rtp_stats.hpp` | Sequenznummern nach RFC 3550, A.1, Jitter nach A.8, Prüfung der Zeitstempel |
| `core/include/aes67/wav.hpp` | WAV-Kopf mit 44 Byte (RIFF, `fmt `, `data`) |
| `platform/linux/include/aes67/linux/udp.hpp` | Empfang mit `recvmsg`: Empfangszeit (`SO_TIMESTAMPNS`) und Zähler verworfener Pakete (`SO_RXQ_OVFL`) |
| `apps/rtp-rx/main.cpp` | Programm |

Regeln in `RtpStats`:

- Vorwärtssprung um weniger als 3000: Die fehlenden Pakete zählen als verloren. Kleinere Nummer als zuvor heißt Überlauf bei 65535.
- Rückwärts um weniger als 64: Ein 64-Bit-Verlauf entscheidet, ob das Paket verspätet ist (füllt eine Lücke) oder doppelt.
- Weiter weg: ungültig. Kommen zwei solche Pakete hintereinander, hat der Sender neu angefangen, und die Zählung beginnt dort neu (Resync).
- Verloren = erwartet − eindeutig empfangen, nie negativ.
- Der Zeitstempel muss um die Samples der Pakete dazwischen steigen, sonst zählt `ts-jump`.
- Jitter: Die Empfangszeit wird in Zeitstempel-Einheiten umgerechnet, `D` ist die Änderung der Laufzeit zwischen zwei Paketen, `J += (|D| − J) / 16`. Gerechnet wird in Festkomma wie im RFC.

In der WAV-Datei werden verlorene Pakete zu Stille, damit die Länge stimmt. Verspätete Pakete werden verworfen.

### Bedienung

```
/data/rtp-rx [-i eth0] [-n name | -f file.sdp] [-d seconds] [-o file.wav] [-b rcvbuf]
```

Ohne `-n` nimmt `rtp-rx` den ersten Strom, den SAP ankündigt. Das dauert bis zu 30 s, so lange ist der Abstand der Ankündigungen von Dante. `-d 0` läuft bis Ctrl-C, die WAV-Datei wird auch dann richtig abgeschlossen.

Damit Pakete nicht nur Nullen enthalten: Unter Windows den AVIO als Wiedergabegerät wählen und etwas abspielen.

### Auf dem Board

```
root@beaglebone-yocto:~# /data/rtp-rx -d 10
waiting for SAP announcement ...
stream "AVIOUSB-502785Test : 2": 239.69.166.161:5004, L24/48000/2, PT 97
receiving on eth0, SO_RCVBUF 180224 bytes
[   1 s] pkts 973 lost 0 dup 0 late 0 ts-jump 0 jitter 0.009 ms drops 0 peak -5.0 -5.0 dBFS
...
[  10 s] pkts 9973 lost 0 dup 0 late 0 ts-jump 0 jitter 0.009 ms drops 0 peak -4.5 -4.5 dBFS
done: 9973 packets, 0 lost, 0 duplicate, 0 late, 0 invalid, 0 resync, 0 wrong stream, 0 bad, socket drops 0
/tmp/rtp-rx.wav: 2872224 bytes of audio = 9.973 s
```

Die Datei zum PC holen und anhören:

```
scp root@192.168.178.115:/tmp/rtp-rx.wav .
```

Gemessen:

| | ohne Last | 10 × `scp` mit 30 MB parallel |
| --- | --- | --- |
| Verluste, Socket-Drops | 0, 0 | 0, 0 |
| Jitter | 0,009 ms | bis 0,14 ms |
| CPU-Zeit `rtp-rx` (60 s) | 3,8 s (6 %) | 7,0 s (12 %), vor allem `sys` |
| CPU gesamt | etwa 3 % | etwa 99 % (dropbear verschlüsselt) |

Über 5 Minuten (`-d 300`): 299 978 Pakete, 0 verloren, 0 Socket-Drops, `RcvbufErrors` 0, WAV-Datei 299,978 s lang.

Die WAV-Datei hat 2 Kanäle, 24 Bit, 48 kHz und keine Aussetzer. Links und rechts sind gleich, weil Windows ein Monosignal auf beide Kanäle gibt.

Wo Pakete verloren gehen können und woran man es sieht:

| Ort | Zähler |
| --- | --- |
| Socket-Puffer voll | `drops` in `rtp-rx` (`SO_RXQ_OVFL`), `RcvbufErrors` in `/proc/net/snmp` |
| Netzwerkkarte, Treiber | `ip -s link show eth0` (dropped, overrun), `ethtool -S eth0` |
| Switch, Kabel | Lücke in den Sequenznummern, ohne dass einer der Zähler oben steigt |

Stolperstellen:

- `SO_RXQ_OVFL` liefert den Zähler nur, wenn er nicht 0 ist. Das `RxInfo` muss deshalb über alle Aufrufe erhalten bleiben.
- Der Zeitstempel eines RTP-Pakets muss kein Vielfaches von 48 sein. Die Paketgrenzen liegen nicht auf ganzen Millisekunden der PTP-Zeit, das erste Paket im Mitschnitt hat den Zeitstempel 227443202 (Rest 2).
- BusyBox-`top` zeigt beim ersten Durchlauf überall 0 % CPU. `top -bn2 -d 5` oder `time` verwenden.
- BusyBox hat kein `timeout`. `rtp-rx -d` begrenzt die Laufzeit selbst.
- Wer `rtp-rx` per ssh im Hintergrund startet, sollte für jeden Lauf eine eigene Logdatei nehmen. Sonst überschreibt der zweite Lauf das Log des ersten, und der erste läuft unbemerkt weiter.

## 5. Zeitbezug

Mit `a=mediaclk:direct=<offset>` steht jeder RTP-Zeitstempel für einen absoluten Zeitpunkt der PTP-Uhr: Zeitstempel = (PTP-Zeit in Samples + Offset) mod 2³². `rtp-rx` rechnet das zurück und misst das Paketalter, also die Zeit zwischen dem ersten Sample eines Pakets und der Ankunft des Pakets am Board.

### Rechnung im Kern

`core/include/aes67/rtp_time.hpp`:

- `rtp_timestamp(t, rate, offset)`: PTP-Zeit → Zeitstempel.
- `rtp_age_ns(now, ts, rate, offset)`: `now` minus PTP-Zeit des Samples `ts`. Von allen Zeitpunkten mit diesem Zeitstempel (er wiederholt sich alle 2³² Samples, bei 48 kHz alle 24,9 h) gilt der nächste an `now`. Der Abstand in Samples wird dazu als vorzeichenbehaftete 32-Bit-Zahl genommen. Gültig für ±12 h.
- `rtp_to_ptp(ts, near, rate, offset)`: die Umkehrung, PTP-Zeit des Samples nahe `near`.

Die Tests prüfen feste Zahlen, Zeitpunkte zwischen zwei Samples, den Überlauf bei 2³² und den Offset.

### PHC direkt lesen

`platform/linux/include/aes67/linux/phc.hpp` öffnet `/dev/ptp0` und benutzt den Dateideskriptor als Uhr (`FD_TO_CLOCKID`, wie in `testptp.c`). `clock-info` vergleicht damit `CLOCK_REALTIME` und PHC auf zwei Wegen:

```
root@beaglebone-yocto:~# /data/clock-info -n 3
CLOCK_REALTIME          29027.867600793 s
CLOCK_TAI               29027.867852615 s
CLOCK_MONOTONIC         27214.726000054 s
PHC                     29027.868072767 s
RTP timestamp at 48 kHz (offset 0): 1393337670
REALTIME - PHC   clock_gettime   2073 ns (delay  7375 ns)   ioctl      9 ns (delay   583 ns)
REALTIME - PHC   clock_gettime   2184 ns (delay  7833 ns)   ioctl     23 ns (delay   583 ns)
REALTIME - PHC   clock_gettime   2063 ns (delay  7333 ns)   ioctl      7 ns (delay   625 ns)
```

- `clock_gettime`: `CLOCK_REALTIME`, PHC, `CLOCK_REALTIME` nacheinander lesen, die PHC in der Mitte annehmen. Das Auslesen dauert 7,3 µs, und der Zugriff auf die Hardware liegt nicht in der Mitte. Es bleibt ein scheinbarer Versatz von 2 µs.
- `ioctl(PTP_SYS_OFFSET_EXTENDED)`: Der Treiber liest die Systemuhr direkt vor und nach dem Zugriff auf die CPTS. Fenster 583 ns, Versatz −35 bis +23 ns. Das passt zu `phc_ctl eth0 cmp` (21 ns) und `delay` 600 ns bei `phc2sys` aus Abschnitt 1, denn `phc2sys` nutzt dasselbe ioctl.

`CLOCK_REALTIME` folgt der PHC also auf einige 10 ns. Für das Paketalter in Millisekunden reicht `CLOCK_REALTIME`.

### Hardware-Zeitstempel für RTP?

```
root@beaglebone-yocto:~# ethtool -T eth0
...
Hardware Receive Filter Modes:
	none
	ptpv2-event
```

Die CPTS stempelt beim Empfang nur PTPv2-Event-Nachrichten (Sync, Delay_Req), kein RTP. `rtp-rx` nimmt deshalb Software-Zeitstempel (`SO_TIMESTAMPNS`). Die setzt der Kernel beim Empfang im Netzwerkstapel, nach Interrupt und NAPI, gegen `CLOCK_REALTIME`.

### Paketalter

```
root@beaglebone-yocto:~# /data/rtp-rx -d 15 -o ""
...
[   1 s] pkts 982 lost 0 dup 0 late 0 ts-jump 0 drops 0 jitter 0.009 ms age 1.101/1.107/1.181 ms peak -3.9 -3.9 dBFS
...
packet age min/mean/max 1.100/1.107/1.210 ms
```

`age` zeigt Minimum, Mittelwert und Maximum pro Sekunde. 1,107 ms setzen sich zusammen aus:

- 1 ms Paketdauer: Der AVIO kann das Paket erst senden, wenn das letzte der 48 Samples da ist.
- etwa 0,1 ms für Senden im AVIO, Switch, Empfang und Kernel bis zum Zeitstempel.

Über 10 Minuten mit Last, Mittelwert pro 20 s:

| Phase | min | Mittel | max | Jitter |
| --- | --- | --- | --- | --- |
| ohne Last | 1,079 ms | 1,108 ms | 1,34 ms | 0,016 ms |
| 2 × `yes > /dev/null` | 1,070 ms | 1,108 ms | 1,36 ms | 0,016 ms |
| `scp` in Schleife (30 MB) | 0,914 ms | 1,16–1,20 ms | 11,1 ms | 0,15 ms |

Erste und letzte Sekunde: 1,108 ms und 1,103 ms. Das Paketalter bleibt positiv und läuft nicht weg, Board und AVIO hängen am selben Takt. Keine Verluste in 599 980 Paketen.

Unter CPU-Last ändert sich nichts. Unter `scp` sinkt das Minimum unter 1 ms. Das ist physikalisch unmöglich und zeigt: Nicht das Paket war schneller, sondern die Uhr des Boards ging nach. Die Logs von `ptp4l` und `phc2sys` aus derselben Zeit:

```
ptp4l:   rms 95544 max 292115 freq +43119 +/- 111680 delay 14543 +/- 14575
phc2sys: CLOCK_REALTIME rms 53847 max 139412 freq +45149 +/- 47847 delay 607 +/- 21
```

Ohne Last sind es bei `ptp4l` rms 37 ns und `delay` 7,1 µs. Unter `scp` schwankt die gemessene Laufzeit zum Grandmaster um ±15 µs, und der Versatz zum Master springt bis 0,29 ms. Die Ursache: Der Datenstrom von `scp` belegt den Switch-Port zum Board (100 Mbit/s), und die Sync-Nachrichten kommen unterschiedlich spät an. Die Hardware-Zeitstempel sind genau, aber die Laufzeit ist nicht mehr symmetrisch. Mehr dazu im nächsten Unterabschnitt. Eine Minute nach dem Ende der Last ist `phc2sys` wieder bei rms 24 ns.

Folgen:

- Das Paketalter ist nur so genau wie die PTP-Synchronisation. Wer es misst, misst auch `ptp4l`.
- Vorrang im Switch hilft nur zum Teil. Der SG250 bevorzugt PTP bereits, der Rest des Fehlers liegt an der 100-Mbit/s-Leitung (nächster Unterabschnitt).
- Einzelne Pakete mit 11 ms Alter: Bei `scp` kommt der Prozess manchmal spät dran. Für die Wiedergabe braucht es einen Puffer, der solche Ausreißer abfängt.
- BusyBox hat kein `chrt`. Echtzeitpriorität für `ptp4l`, `phc2sys` und die Wiedergabe ist ein Kandidat für Schritt 6.

### PTP unter Last und QoS im Switch

Liegt der Fehler unter `scp` daran, dass der Switch PTP nicht bevorzugt? Die Einstellungen des SG250 (Abschnitt 13 der Anleitung) sagen nein:

| Einstellung | Wert |
|---|---|
| QoS-Modus, Trust Mode | Basic, DSCP |
| Scheduling | Strict Priority für alle 8 Queues |
| DSCP 46 (PTPv2) und 56 (PTPv1 von Dante) | Queue 8, die höchste |
| DSCP 34 (RTP) | Queue 7 |
| DSCP 0 (`scp`, SAP) | Queue 2 |
| Energy Efficient Ethernet | aus |

Die Pakete tragen die Werte auch. Ein Mitschnitt zeigt PTPv2 vom AVIO und die Delay_Req des Boards mit DSCP 46, RTP mit 34 und SAP mit 0. Der AVIO sendet zusätzlich Dantes eigenes PTPv1 mit DSCP 56 (Event) und 46 (General).

Am Board kommt Flusskontrolle als Ursache nicht in Frage. `ethtool eth0` zeigt 100 Mbit/s Vollduplex, `ethtool -a eth0` zeigt RX und TX aus. Das Board sendet also keine PAUSE-Rahmen, die den Port samt Queue 8 anhalten würden.

Messung mit `ptp4l -m --summary_interval=0` (eine Zusammenfassung pro Sekunde), dazu `scp` mit 50 MB in Schleife vom PC zum Board:

| Phase | Versatz rms | Versatz max | `delay` |
|---|---|---|---|
| ohne Last, 100 s | 38 ns | 113 ns | 7,08–7,12 µs |
| mit Last, 98 s | 131 µs | 363 µs | 4,8–130 µs |
| 30 s nach der Last | 22 µs | 150 µs | 7,0–78 µs |

Der Versatz springt mit dem Beginn der Last sofort auf etwa 220 µs.

Ob der Switch EF wirklich bevorzugt, zeigt ein Ping vom PC zum Board unter derselben Last, einmal mit EF (`ping -Q 0xb8`) und einmal ohne Markierung:

| Ping | Mittel | Max |
|---|---|---|
| EF, ohne Last | 0,42 ms | 0,59 ms |
| EF, mit Last | 0,47 ms | 1,01 ms |
| DSCP 0, mit Last | 0,82 ms | 2,71 ms |

EF bleibt nahe am Wert ohne Last, DSCP 0 wird deutlich langsamer. Die CPU des Boards bremst beide gleich, den Unterschied macht der Switch. Einschränkung: Der PC sendet aus WSL2 mit NAT, ob Windows das DSCP-Feld unverändert lässt, ist nicht geprüft. Der Unterschied spricht dafür.

Warum bleibt trotzdem ein Fehler? Strict Priority wählt nur den nächsten Rahmen aus. Einen Rahmen, der schon gesendet wird, unterbricht sie nicht. Bei 100 Mbit/s dauert ein Rahmen mit 1518 Byte etwa 123 µs (1538 Byte mit Präambel und Pause × 8 bit / 100 Mbit/s). Ein Sync, der in diesem Moment ankommt, wartet so lange. Die Delay_Req in der Gegenrichtung warten nicht, dort ist die Leitung frei. `ptp4l` nimmt aber eine symmetrische Laufzeit an und hält die Asymmetrie für einen Versatz. Dass die Sprünge eher bei 220 µs als bei 123 µs liegen, ist nicht geklärt. Vermutlich steht im Ausgangsport des Switches schon ein zweiter Rahmen bereit.

Was helfen würde:

- Gigabit am Empfänger: Die Wartezeit pro Rahmen sinkt auf etwa 12 µs. Der BBB hat nur einen 100-Mbit/s-PHY (LAN8710A).
- Ein Switch mit Transparent Clock (IEEE 1588), der die Verweilzeit misst und in die Nachricht schreibt. Der SG250 kann das nicht.
- Die Leitung zum Empfänger nicht volllaufen lassen. Im Labor heißt das: kein `scp` während Messungen.

363 µs sind bei 48 kHz etwa 17 Samples. Für die Wiedergabe in Schritt 6 heißt das: Der Puffer muss neben dem Netz auch diesen Uhrenfehler abdecken.

### Neustart des AVIO

Der AVIO hängt per USB am PC. Trennt man ihn kurz, beginnt seine ARB-Zeit wieder bei 0. Die RTP-Zeitstempel springen mit, und der Strom bekommt eine neue SSRC. Drei Versuche waren nötig, bis das Board dem folgte.

**1. Versuch, Einstellungen aus Schritt 0:** ptp4l erkennt den neuen Master, stellt die PHC aber nicht per Step um:

```
ptp4l: rms 44027089433744 max 44027119947991 freq +1000000 +/-   0 delay 74008 +/- 15358
```

`step_threshold` steht in linuxptp standardmäßig auf 0.0. Dann wird nur beim Start per Step gestellt, danach immer über die Frequenz nachgezogen. Die CPTS schafft höchstens 1000 ppm (`freq +1000000`), für 44 027 s wären das rund 1,4 Jahre. Abhilfe: `step_threshold 0.01` in `ptp4l.conf` und `-S 0.01` für phc2sys. Ab 10 ms Versatz wird gestellt statt gezogen. Unter `scp` lag der größte Versatz bei 0,29 ms, das reicht als Abstand.

**2. Versuch, mit Step-Schwelle:** ptp4l stellt die PHC jetzt sofort um und ist nach einer Minute wieder bei rms 39 ns. phc2sys scheitert:

```
phc2sys: failed to step clock: Invalid argument
```

Die Systemuhr sollte von 1077 s auf 155 s zurück, das Board lief aber schon 728 s (`CLOCK_MONOTONIC`). Der Kernel lehnt jeden Step ab, nach dem `CLOCK_REALTIME` kleiner wäre als `CLOCK_MONOTONIC` (`timekeeping_inject_offset()` in `kernel/time/timekeeping.c`). Mit ARB passiert das immer, wenn der AVIO kürzer läuft als das Board. phc2sys versucht es alle 2 s erneut und füllt das Syslog.

**3. Versuch, phc2sys mit festem Versatz:**

```bash
phc2sys -s eth0 -c CLOCK_REALTIME -w -O 1000000000 -S 0.01 -u 60
```

`-O N` regelt auf `CLOCK_REALTIME = PHC + N s` (`get_sync_offset()` in `phc2sys.c`). Mit N = 10⁹ liegt die Systemuhr immer weit über `CLOCK_MONOTONIC`, ein Step zurück ist erlaubt. Das Datum zeigt 2001-09-09 01:46:40 plus die Laufzeit des AVIO. Es ist so wenig echt wie 1970, aber die Systemuhr bleibt am PTP-Takt, und Programme müssen den Versatz abziehen.

`rtp-rx` verlässt sich deshalb nicht auf die Systemuhr. Es misst jede Sekunde `REALTIME − PHC` per ioctl (`PTP_SYS_OFFSET_EXTENDED`) und rechnet die Empfangszeit damit auf PTP-Zeit um. Der Neustart mit diesen Einstellungen:

```
[   3 s] pkts 2299 lost 0 ... age 1.093/1.098/1.162 ms ...
[   4 s] pkts 2299 lost 0 ... age - ...
[  19.2 s] SAP: stream updated, now 239.69.166.161
SSRC 0x00080af6 -> 0x0217e7ff after 24542 ms without packets, old stream: 2299 packets, 0 lost
[  27 s] pkts 136 lost 0 ... age 7691237.540/7691237.543/7691237.604 ms ...
REALTIME - PHC = 1000007691236.441 ms, packet age uses the PHC
[  32 s] pkts 5136 lost 0 ... age 1.096/1.101/1.183 ms ...
REALTIME - PHC = 1000000000000.000 ms, packet age uses the PHC
[  33 s] pkts 6136 lost 0 ... age 1.097/12198038.117/30803124.947 ms ...
[  34 s] pkts 7136 lost 0 ... age 1.096/1.101/1.170 ms ...
```

Ablauf:

1. Der AVIO ist 24 s lang still, dann sendet er mit neuer SSRC. `rtp-rx` wechselt nach 500 ms Stille der alten SSRC auf die neue und beginnt die Statistik neu.
2. Etwa 5 s lang ist das Paketalter 7691 s, die alte Laufzeit des AVIO. Die Zeitstempel kommen schon auf der neuen Skala, die PHC ist noch auf der alten. Diese Werte sind richtig: Das Board ist noch nicht synchron.
3. ptp4l stellt die PHC per Step um, das Alter ist wieder 1,1 ms.
4. phc2sys stellt die Systemuhr per Step um, diesmal ohne Fehler. In dieser einen Sekunde stimmt der gemessene Versatz nicht, weil `rtp-rx` ihn nur einmal pro Sekunde misst. Der Mittelwert dieser Sekunde ist deshalb falsch.

### SAP-Socket offen lassen

Ein Fehler, der erst ohne ein zweites Programm auffiel: `rtp-rx` schloss den SAP-Socket, als das SDP da war, und trat sofort danach der RTP-Gruppe bei. Dann kamen genau 2711 Pakete an, also 2,7 s, danach keines mehr. Mit dem SDP aus einer Datei, oder während ein `sap-list` die SAP-Gruppe offen hielt, lief der Strom durch. Ebenso, wenn zwischen dem Verlassen der SAP-Gruppe und dem Beitritt zur RTP-Gruppe einige 10 ms lagen. Vermutlich verarbeitet der SG250 das IGMP-Leave und den Join, die innerhalb einer Millisekunde kommen, nicht richtig. Belegt ist das ohne Mitschnitt nicht. `rtp-rx` lässt den SAP-Socket jetzt offen und meldet, wenn sein Strom gelöscht, geändert oder neu angekündigt wird.

## 6. Senden

`rtp-tx` erzeugt einen Sinuston, schickt ihn als AES67-Strom und kündigt ihn per SAP an. Der AVIO nimmt den Strom an, im Dante Controller lässt er sich wie ein Dante-Sender auf die Eingänge legen.

### Aufbau

| Datei | Inhalt |
| --- | --- |
| `core/include/aes67/sdp.hpp` | `format_sdp()`: schreibt ein SDP in der Reihenfolge des AVIO. Ein Test schreibt das SDP des AVIO bis auf `a=keywds:Dante` Zeile für Zeile identisch zurück |
| `core/include/aes67/sap.hpp` | `build_sap()` und `sap_hash()` (FNV-1a, auf 16 Bit gefaltet, nie 0) |
| `core/include/aes67/rtp.hpp`, `l24.hpp` | `write_rtp_header()`, `int32_to_l24()` |
| `core/include/aes67/rtp_time.hpp` | `sample_time()`: PTP-Zeit eines Samples, die Umkehrung von `samples_since_epoch()` |
| `core/include/aes67/sine.hpp` | Sinus aus der absoluten Sample-Nummer |
| `core/include/aes67/ptp_mgmt.hpp` | PTP-Management-Nachricht GET `PARENT_DATA_SET` bauen und die Antwort lesen (IEEE 1588-2008, Abschnitt 15) |
| `platform/linux/include/aes67/linux/udp.hpp` | `MulticastSender`: DSCP über `IP_TOS`, TTL, Interface, TX-Zeitstempel des Treibers |
| `platform/linux/include/aes67/linux/pmc.hpp` | `PmcClient`: fragt ptp4l über dessen Unix-Socket, wie `pmc -u` |
| `apps/rtp-tx/main.cpp` | Programm |

### Zeitrechnung

Paket k trägt die Samples n bis n+47, also 1 ms bei 48 kHz. Sein RTP-Zeitstempel ist n mod 2³² (`a=mediaclk:direct=0`: Samples seit der PTP-Epoche). Gesendet wird, wenn die PTP-Zeit das Sample n+48 erreicht. Erst dann gibt es alle Samples des Pakets, so wie bei einem Gerät, das Audio aufnimmt. Ein Empfänger misst deshalb mindestens 1 ms Paketalter, wie beim AVIO.

`sample_time()` rechnet n in Sekunden und Nanosekunden um. n × 10⁹ würde bei einer PTP-Zeit nach TAI schon nach etwa 4 Tagen bei 48 kHz 64 Bit sprengen, deshalb werden zuerst die ganzen Sekunden abgetrennt. Gerundet wird aufwärts, damit nie vor dem Sample gesendet wird.

Der Sinus hängt nur von n ab: Phase = (n × f) mod 48000, ganzzahlig und damit exakt. Der Ton bleibt stetig, auch nach einem Sprung der PTP-Zeit, und es gibt keinen Zustand, der weglaufen kann.

Die PTP-Zeit kommt wie bei `rtp-rx` von der PHC: `rtp-tx` misst jede Sekunde `REALTIME − PHC` und rechnet den Sendezeitpunkt in `CLOCK_REALTIME` um.

### Warten und Steps der Systemuhr

Der Plan sah `clock_nanosleep(CLOCK_REALTIME, TIMER_ABSTIME, …)` vor. Das Problem: Stellt phc2sys die Systemuhr per Step zurück, etwa nach einem Neustart des AVIO, schläft `clock_nanosleep` bis zum alten Zeitpunkt, also unter Umständen Stunden.

Die erste Fassung von `rtp-tx` wartete deshalb mit einem `timerfd` auf `CLOCK_REALTIME` mit `TFD_TIMER_ABSTIME | TFD_TIMER_CANCEL_ON_SET` (`man 2 timerfd_create`). `read()` kehrt dann mit `ECANCELED` zurück, sobald die Uhr gestellt wird. Ein Step mit `clock_adjtime(ADJ_SETOFFSET)`, wie ihn phc2sys macht, zählt dazu (`clock_was_set()` in `kernel/time/timekeeping.c`). Unter PREEMPT_RT ist dieser Timer aber zu langsam, siehe „PREEMPT_RT“ unten.

Heute trennt `rtp-tx` Warten und Erkennen:

- **Warten:** `clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, …)`. Der Sollzeitpunkt bleibt in `CLOCK_REALTIME` gerechnet. Vor dem Schlafen rechnet `rtp-tx` ihn in `CLOCK_MONOTONIC` um: jetzt auf MONOTONIC plus die verbleibende Zeit auf REALTIME. Die Restzeit ist kürzer als 10 ms, ein Gangunterschied der beiden Uhren spielt keine Rolle. Ein Step der Systemuhr verlängert den Schlaf so nicht. MONOTONIC wird zwischen zwei Lesungen von REALTIME gelesen. Liegen diese mehr als 5 µs auseinander, hat ein Interrupt dazwischen gelegen, und `rtp-tx` liest neu. Ohne diese Probe wachte `rtp-tx` unter `scp` einzelne Male bis zu 43 µs zu früh auf.
- **Erkennen:** Ein `timerfd` mit `TFD_TIMER_CANCEL_ON_SET`, ein Jahr in die Zukunft gestellt, wird nie fällig. Nach jedem Aufwachen liest `rtp-tx` ihn nicht-blockierend. `ECANCELED` heißt: Die Uhr wurde gestellt. Danach wird der Timer neu gestellt.

Nach einem Step misst `rtp-tx` den Versatz neu:

- Hat sich nur die Systemuhr bewegt und die PTP-Zeit nicht, läuft der Strom ohne Sprung weiter.
- Ist die PTP-Zeit gesprungen (ptp4l hat die PHC gestellt), beginnt `rtp-tx` am nächsten Paketrand der neuen Zeit und meldet `resync`.

Probe auf dem Board: Während `rtp-tx -r 60` läuft, stellt `date -s @$(( $(date +%s) + 5 ))` die Uhr um 5 s vor. phc2sys stellt sie etwa eine Sekunde später zurück. `rtp-tx` meldet keinen Resync, der Strom läuft durch. Ohne Erkennung hätte der alte Versatz das Ziel 5 s in die Vergangenheit gelegt, und `rtp-tx` hätte „too far behind“ gemeldet.

Dazu kommt `prctl(PR_SET_TIMERSLACK, 1)`. Standardmäßig darf der Kernel einen Timer bis zu 50 µs später auslösen, um Weckvorgänge zusammenzulegen.

### Grandmaster aus ptp4l

`a=ts-refclk` braucht die ID des Grandmasters. `rtp-tx` fragt sie wie `pmc -u -b 0 'GET PARENT_DATA_SET'` über den Unix-Socket von ptp4l ab. ptp4l bietet zwei Sockets an, `/var/run/ptp4l` und `/var/run/ptp4lro`. Der zweite beantwortet nur GET, das reicht hier. Der Client bindet einen eigenen Socket `/var/run/rtp-tx.<pid>`, damit ptp4l antworten kann.

Die Anfrage wiederholt `rtp-tx` mit jeder SAP-Ankündigung, ohne auf die Antwort zu warten. Die Antwort holt die Hauptschleife später ab. Wechselt der Grandmaster, erhöht `rtp-tx` die Version in `o=`, berechnet den Hash neu und kündigt sofort an.

### SAP

Ziel `239.255.255.255:9875`, TTL 255, DSCP 0 wie beim AVIO. Ankündigung alle 30 s wie bei Dante (`-s`). RFC 2974 verlangt eigentlich mindestens 300 s, Abschnitt 3 dieser Anleitung. Beim Beenden durch Ctrl-C, SIGTERM oder `-d` geht eine Löschung mit demselben Hash und demselben SDP raus. Im Dante Controller verschwindet der Strom dann sofort statt nach dem Timeout.

### Bedienung

```
/data/rtp-tx [-i eth0] [-n name] [-a group] [-c channels] [-f Hz] [-l dBFS]
             [-d seconds] [-s sap-interval] [-r prio] [-T ms] [-L]
```

Standard: „BBB rtp-tx“, `239.69.100.1:5004`, 2 Kanäle, L24, 48 kHz, 1 ms, PT 97, DSCP 34, TTL 32. Kanal c bekommt c × f, also 440 Hz links und 880 Hz rechts bei −12 dBFS. `-r` setzt SCHED_FIFO mit der angegebenen Priorität und sperrt den Speicher (`mlockall`). `-L` schaltet `IP_MULTICAST_LOOP` ein, dann empfangen `rtp-rx` und `sap-list` auf dem Board den eigenen Strom. `-T` hält ftrace an, sobald ein TX-Zeitstempel später als die angegebene Zeit kommt, siehe „Sendeverzögerung mit ftrace“.

Gegenprobe auf dem Board:

```
root@beaglebone-yocto:/data# ./rtp-tx -L -s 2 -d 18 > /tmp/tx.log &
root@beaglebone-yocto:/data# ./rtp-rx -n "BBB rtp-tx" -d 10 -o /tmp/tx.wav
stream "BBB rtp-tx": 239.69.100.1:5004, L24/48000/2, PT 97
[   2 s] pkts 2001 lost 0 dup 0 late 0 ts-jump 0 drops 0 jitter 0.060 ms age 1.172/1.203/1.844 ms peak -12.0 -12.0 dBFS
...
done: 10002 packets, 0 lost, 0 duplicate, 0 late, 0 invalid, 0 resync, 0 wrong stream, 0 bad, 0 SSRC changes, socket drops 0
```

Die WAV-Datei enthält 440 Hz und 880 Hz mit genau −12,0 dBFS. Die nächsten Linien im Spektrum liegen bei −160 dBFS.

### Im Dante Controller

Der Strom erscheint als Sender „BBB rtp-tx“ mit den Kanälen 01 und 02 und lässt sich auf Left und Right des AVIO legen. Die Empfangslatenz des AVIO steht auf 5 ms. Bei 1 ms kämen vermutlich alle Pakete zu spät, weil sie beim Absenden schon 1,2 ms alt sind. Ausprobiert ist das nicht.

Am PC erscheint der Strom als Aufnahmegerät „Dante USB Receive“. Hören lässt er sich über `mmsys.cpl` → Aufnahme → Dante USB Receive → Abhören, mit Wiedergabe über den UCA222 („USB Audio CODEC“). Dabei sind Aussetzer zu hören, die wie Paketverluste klingen. Sie entstehen aber erst beim Abhören: Der AVIO läuft im PTP-Takt, der UCA222 mit seinem eigenen Quarz, und Windows gleicht den Unterschied aus, indem es Samples verwirft oder verdoppelt. Eine Aufnahme mit Audacity direkt von „Dante USB Receive“ klingt sauber und enthält in 21 s keinen einzigen Sprung im Sinus.

Nach dem Beenden von `rtp-tx` verschwindet der Strom sofort aus dem Dante Controller.

### Wie genau gesendet wird

`rtp-tx` misst zwei Zeiten, jeweils relativ zum Sollzeitpunkt:

- **wake:** wann das Programm nach dem Schlafen wieder läuft (`CLOCK_REALTIME` direkt danach)
- **tx:** wann der Treiber das Paket an die Hardware gibt, als Software-Zeitstempel (`SO_TIMESTAMPING` mit `SOF_TIMESTAMPING_TX_SOFTWARE`). Die CPTS stempelt beim Senden nur PTP-Nachrichten, für RTP gibt es keinen Hardware-Zeitstempel. Der Kernel liefert den Zeitstempel über die Fehler-Queue des Sockets. Mit `SOF_TIMESTAMPING_OPT_ID` sind die Pakete durchnummeriert, so lässt er sich dem Soll zuordnen.

Dauerlauf ohne Last über 5,9 h, 21 392 533 Pakete, 0 Sendefehler, 0 Resyncs:

| Abstand zum Soll | wake | tx |
| --- | --- | --- |
| 25–50 µs | 96,73 % | – |
| 150–200 µs | – | 94,59 % |
| 200–500 µs | 0,33 % | 5,18 % |
| 0,5–1 ms | 0,065 % | 0,21 % |
| 1–5 ms | 0,001 % | 0,018 % |
| über 5 ms | 78 Pakete | 82 Pakete |

Der Weg vom Aufwachen bis zum Treiber kostet also etwa 0,15 ms: UDP, IP, Queue und Treiber auf dem Cortex-A8 mit 1 GHz.

Je 60 s unter Last, mit normaler Planung und mit `-r 50` (SCHED_FIFO), noch mit dem Standard-Kernel und der `timerfd`-Fassung. `scp` kopiert 50 MB in Schleife vom PC zum Board. Die CPU-Last sind zwei Shell-Schleifen `while :; do :; done`:

| Last | `-r` | wake mittel / max | tx mittel / max | tx > 1 ms | tx > 2 ms | tx > 5 ms |
| --- | --- | --- | --- | --- | --- | --- |
| keine | – | 0,038 / 10,1 ms | 0,187 / 10,3 ms | 45 | 22 | 14 |
| keine | 50 | 0,031 / 1,70 ms | 0,178 / 1,92 ms | 3 | 0 | 0 |
| `scp` | – | 0,850 / 14,5 ms | 1,123 / 15,3 ms | 26 831 | 7 777 | 478 |
| `scp` | 50 | 0,114 / 0,82 ms | 0,366 / 1,14 ms | 23 | 0 | 0 |
| CPU | – | 2,695 / 20,0 ms | 2,846 / 20,2 ms | 30 639 | 26 036 | 14 154 |
| CPU | 50 | 0,046 / 0,35 ms | 0,200 / 0,55 ms | 0 | 0 | 0 |

Folgen:

- Ohne Echtzeitpriorität teilt sich `rtp-tx` die CPU mit den Schleifen nach CFS. Fast jedes vierte Paket ist dann mehr als 5 ms zu spät und kommt beim AVIO bei 5 ms Latenz nicht mehr rechtzeitig an.
- Mit SCHED_FIFO verdrängt `rtp-tx` normale Prozesse sofort. Unter CPU-Last ist es dann sogar etwas schneller als ohne Last. Vermutlich, weil die CPU nicht in einen Schlafzustand fällt, aus dem sie erst aufwachen muss. Geprüft ist das nicht.
- Unter `scp` bleibt mit `-r 50` ein Rest von bis zu 1,1 ms. Der Empfang läuft in Softirqs. Die laufen vor jedem Thread, auch vor einem SCHED_FIFO-Thread, solange sie nicht an `ksoftirqd` abgegeben werden. Dazu kommt die volle Leitung zum Board, Abschnitt 5.
- Auch ohne Last gibt es einzelne Pakete mit 10 ms Verspätung. Mit `-r 50` verschwinden sie. Ein normaler Prozess oder Kernel-Thread hat die CPU so lange belegt, welcher es war, ist nicht untersucht.
- Ein Kernel mit PREEMPT_RT lässt Interrupts und Softirqs als Threads mit eigener Priorität laufen. Das folgt im nächsten Abschnitt.

### PREEMPT_RT

Seit Linux 6.12 ist PREEMPT_RT im Mainline-Kernel. In 6.18 setzen aber nur x86, arm64, riscv und loongarch `ARCH_SUPPORTS_RT` (`kernel/Kconfig.preempt`). Für 32-Bit-ARM fehlt die Freigabe noch. OE-Core bringt das Rezept `linux-yocto-rt_6.18.bb` mit. Es baut den Branch `v6.18/standard/preempt-rt/base`, und dort schaltet der Patch „ARM: Allow to enable RT“ (`select ARCH_SUPPORTS_RT` in `arch/arm/Kconfig`) ARM frei. Das Rezept erlaubt nur qemu-Maschinen. Die Kernel-Beschreibung für den BeagleBone (`bsp/beaglebone/beaglebone-preempt-rt.scc`) liegt aber schon im yocto-kernel-cache.

Eingeschaltet wird der RT-Kernel mit zwei Dateien:

```
# meta-bbb/recipes-kernel/linux/linux-yocto-rt_%.bbappend
COMPATIBLE_MACHINE:beaglebone-yocto = "beaglebone-yocto"
KMACHINE:beaglebone-yocto ?= "beaglebone"
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
SRC_URI += "file://cpts.cfg"

# conf/local.inc
PREFERRED_PROVIDER_virtual/kernel = "linux-yocto-rt"
```

`cpts.cfg` muss im RT-bbappend noch einmal stehen, weil `linux-yocto_%.bbappend` nur für das Rezept `linux-yocto` gilt. Ohne die Zeile in `local.inc` baut Yocto wieder den normalen Kernel. Der Kernel liegt im Root-Dateisystem, deshalb kommt er mit dem normalen SWUpdate-Image aufs Board. Schlägt das fehl, bleibt die andere Seite A/B als Rückfall.

```
root@beaglebone-yocto:~# uname -a
Linux beaglebone-yocto 6.18.54-rt6-yocto-preempt-rt #1 PREEMPT_RT ... armv7l GNU/Linux
```

Mit RT laufen die Interrupts des CPSW als Threads `irq/32-4a100000.switch` bis `irq/34-…` mit SCHED_FIFO 50. Auch die Netz-Softirqs laufen in diesen Threads. Die Init-Skripte setzen ptp4l und phc2sys mit `chrt -f -p 40` auf SCHED_FIFO 40. Das liegt über normalen Prozessen und unter den IRQ-Threads, die ihnen die Pakete liefern. `chrt` stammt aus `util-linux-chrt`, BusyBox hat es nicht.

#### timerfd unter RT

Unter PREEMPT_RT laufen hrtimer, die nicht ausdrücklich als „hard“ markiert sind, im Softirq ab (`__hrtimer_setup()` in `kernel/time/hrtimer.c`). Dafür gibt es den Thread `ktimers/0`, und der läuft mit SCHED_FIFO 1 (`ktimerd_setup()` in `kernel/softirq.c`). Ein `timerfd` gehört dazu. `rtp-tx` mit `-r 60` wartet also auf einen Thread mit Priorität 1. Unter `scp` laufen die IRQ-Threads mit 50 davor, und das Aufwachen verzögert sich. Ein Schlaf mit `clock_nanosleep` aus einer Task mit SCHED_FIFO bekommt dagegen automatisch einen harten Timer (`__hrtimer_setup_sleeper()`, gleiche Datei). Er läuft im Interrupt ab und weckt `rtp-tx` direkt.

#### Messung mit RT

Je 60 s wie oben. Bei RT läuft `rtp-tx` mit `-r 60`, also über den IRQ-Threads. Die Spalte „Warten“ nennt die Fassung von `rtp-tx`. „ktimers 61“ heißt: `ktimers/0` war für den Lauf mit `chrt -f -p 61` über `rtp-tx` gestellt.

| Kernel | Warten | Last | `-r` | wake mittel / max | tx mittel / max | tx > 1 ms | tx > 2 ms |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Standard | timerfd | keine | – | 0,038 / 10,1 ms | 0,187 / 10,3 ms | 45 | 22 |
| RT | timerfd | keine | – | 0,037 / 0,97 ms | 0,182 / 1,34 ms | 77 | 0 |
| RT | nanosleep | keine | – | 0,036 / 1,32 ms | 0,176 / 1,50 ms | 27 | 0 |
| Standard | timerfd | keine | 50 | 0,031 / 1,70 ms | 0,178 / 1,92 ms | 3 | 0 |
| RT | timerfd | keine | 60 | 0,044 / 1,11 ms | 0,189 / 1,29 ms | 4 | 0 |
| RT | nanosleep | keine | 60 | 0,021 / 0,07 ms | 0,157 / 0,46 ms | 0 | 0 |
| Standard | timerfd | `scp` | – | 0,850 / 14,5 ms | 1,123 / 15,3 ms | 26 831 | 7 777 |
| RT | timerfd | `scp` | – | 17,3 / 90,4 ms | 17,7 / 90,6 ms | 32 829 | 27 882 |
| Standard | timerfd | `scp` | 50 | 0,114 / 0,82 ms | 0,366 / 1,14 ms | 23 | 0 |
| RT | timerfd | `scp` | 60 | 0,110 / 2,19 ms | 0,391 / 4,51 ms | 1 332 | 144 |
| RT | timerfd, ktimers 61 | `scp` | 60 | 0,071 / 0,32 ms | 0,338 / 4,46 ms | 776 | 110 |
| RT | nanosleep | `scp` | 60 | 0,058 / 0,24 ms | 0,311 / 4,50 ms | 600 | 64 |
| Standard | timerfd | CPU | 50 | 0,046 / 0,35 ms | 0,200 / 0,55 ms | 0 | 0 |
| RT | timerfd | CPU | 60 | 0,062 / 0,82 ms | 0,213 / 1,01 ms | 1 | 0 |
| RT | timerfd, ktimers 61 | CPU | 60 | 0,044 / 0,20 ms | 0,191 / 0,44 ms | 0 | 0 |
| RT | nanosleep | CPU | 60 | 0,035 / 0,07 ms | 0,178 / 0,45 ms | 0 | 0 |

Folgen:

- Ohne Last verschwindet mit RT der seltene 10-ms-Ausreißer, auch ohne Priorität. Lange Abschnitte mit gesperrten Interrupts und lange Softirqs gibt es unter RT nicht mehr.
- Ohne Priorität ist RT unter Netzlast viel schlechter: bis zu 90 ms. Die Netzverarbeitung läuft jetzt in IRQ-Threads mit SCHED_FIFO 50 und damit vor jedem normalen Prozess. Unter RT braucht ein Echtzeitprogramm eine Priorität.
- Mit `timerfd` wacht `rtp-tx` trotz `-r 60` bis zu 2,2 ms zu spät auf, weil `ktimers/0` nur Priorität 1 hat. Hebt man `ktimers/0` an oder wartet mit `clock_nanosleep`, sinkt der späteste Wake auf 0,2–0,3 ms. `clock_nanosleep` braucht keinen Eingriff am System. `ktimers` höher zu stellen, würde alle weichen Timer aller Prozesse mit hoher Priorität ablaufen lassen.
- Mit `clock_nanosleep` liegt der späteste Wake bei RT ohne Last und unter CPU-Last unter 0,1 ms, beim Standard-Kernel mit `timerfd` waren es 1,7 bzw. 0,35 ms.
- Unter `scp` wacht `rtp-tx` pünktlich auf, der TX-Zeitstempel kommt aber bis zu 4,5 ms zu spät, beim Standard-Kernel waren es 1,1 ms. Die Ursache klärt der nächste Abschnitt.
- Für die 5 ms Latenz des AVIO ist auch mit RT kein Paket zu spät.

#### Sendeverzögerung mit ftrace

Der RT-Kernel hat Event-Tracing (`CONFIG_EVENT_TRACING`) und den Function-Tracer, aber keine Histogramme und kein `trace-cmd`. Es reicht die Schnittstelle in `/sys/kernel/tracing`:

```
T=/sys/kernel/tracing
mount -t tracefs nodev $T          # falls noch nicht eingehängt
echo 4096 > $T/buffer_size_kb      # Ringpuffer, ältere Einträge werden überschrieben
for e in net:net_dev_queue net:net_dev_start_xmit net:net_dev_xmit \
         qdisc:qdisc_enqueue qdisc:qdisc_dequeue \
         sched:sched_switch sched:sched_waking sched:sched_wakeup sched:sched_pi_setprio \
         irq:irq_handler_entry irq:irq_handler_exit \
         irq:softirq_raise irq:softirq_entry irq:softirq_exit napi:napi_poll; do
  echo $e >> $T/set_event
done
echo 1 > $T/tracing_on
/data/rtp-tx -r 60 -T 2 -d 60      # unter scp
cat $T/trace
```

Mit `-T 2` schreibt `rtp-tx` beim ersten TX-Zeitstempel, der mehr als 2 ms zu spät kommt, eine Zeile nach `trace_marker` und schreibt `0` nach `tracing_on`. Im Ringpuffer steht dann, was vor dem Ausreißer geschah. RTP-Pakete erkennt man an `len=342` (14 Ethernet + 20 IP + 8 UDP + 12 RTP + 288 Audio).

Der Weg des verspäteten Pakets, gekürzt:

```
rtp-tx-635       6535.401373: net_dev_queue: skbaddr=1209348d len=342
rtp-tx-635       6535.401380: qdisc_enqueue: skbaddr=1209348d
rtp-tx-635       6535.401435: sched_switch: rtp-tx prev_state=S ==> irq/33-4a100000
  ... IRQ-Threads und sftp-server wechseln sich ab ...
dropbear-630     6535.402100: qdisc_dequeue: skbaddr=1209348d
dropbear-630     6535.402154: sched_switch: dropbear prev_state=R+ ==> rtp-tx
  ... rtp-tx, IRQ-Threads, sftp-server, rcuc/0, ktimers/0 ...
dropbear-630     6535.402723: net_dev_start_xmit: skbaddr=1209348d
  ... wieder verdrängt ...
dropbear-630     6535.403629: net_dev_xmit: skbaddr=1209348d len=342 rc=0
rtp-tx-635       6535.404525: tracing_mark_write: rtp-tx: packet 147 ... late 2.481 ms
```

`rtp-tx` legt das Paket nur in die qdisc und schläft wieder. An den Treiber gibt es erst 2,3 ms später `dropbear` weiter, der SSH-Server, über den `scp` läuft, mit normaler Priorität.

Der Grund: `eth0` hatte `mq` mit einer einzigen TX-Queue und darunter `pfifo_fast`. Eine qdisc arbeitet immer nur ein Thread ab. Wer sie nicht bekommt, legt sein Paket hinein und kehrt zurück, der Besitzer schickt es mit. `qdisc_run_begin()` versucht es nur einmal (`spin_trylock()` bzw. ein Statusbit, `include/net/sch_generic.h`). `rtp-tx` wartet also nicht, und deshalb erbt `dropbear` auch keine Priorität. Ohne RT läuft die qdisc mit gesperrten Softirqs und lässt sich nicht unterbrechen, der Besitzer ist nach wenigen µs fertig. Unter RT ist auch dieser Abschnitt unterbrechbar: Im Trace steht das Flag `b` (BH gesperrt), trotzdem folgt `sched_switch`. `dropbear` wird mitten in der qdisc verdrängt, sogar von `sftp-server` mit gleicher Priorität.

#### Eigene TX-Queues

Abhilfe: RTP bekommt eine eigene TX-Queue mit eigener qdisc, die `dropbear` nie besetzt. Der CPSW hat 8 TX-Kanäle (`ethtool -l eth0`), genutzt war einer. Der Treiber bildet TX-Queue i auf den DMA-Kanal 7 − i ab (`cpsw_ethtool.c`), und der CPDMA bedient die Kanäle in fester Priorität, Kanal 7 zuerst (`davinci_cpdma.c`, `CPDMA_TX_PRIO_FIXED`). `mqprio` lädt der Treiber in die Hardware (`cpsw_set_mqprio()` in `cpsw_priv.c`), Klasse 0 bekommt dabei den höchsten FIFO des Switch-Ports. Queue 0 hat also überall die höchste Priorität.

Die Klasse eines Pakets ergibt sich aus der Socket-Priorität (`skb->priority`). Die setzt `SO_PRIORITY`. `IP_TOS` überschreibt sie aber mit `rt_tos2priority()` (`net/ipv4/ip_sockglue.c`), einer Tabelle aus der Zeit der alten TOS-Bits (`ip_tos2prio` in `net/ipv4/route.c`):

| DSCP | IP_TOS | Priorität |
| --- | --- | --- |
| 0 | 0x00 | 0 |
| 34 (RTP) | 0x88 | 2 |
| 46 (PTP) | 0xB8 | 4 |

ptp4l setzt über UDP nur `IP_TOS`, `socket_priority` in `ptp4l.conf` gilt nur für den Layer-2-Transport (`raw.c`). PTP landet also bei Priorität 4. `rtp-tx` setzt nach `IP_TOS` noch `SO_PRIORITY` 5, ein Wert, den `IP_TOS` nie erzeugt.

Das Init-Skript `/etc/init.d/eth-queues` (Rezept `meta-bbb/recipes-connectivity/eth-queues`, Start S15 vor ptp4l) richtet ein:

```
ethtool -L eth0 tx 3
tc qdisc replace dev eth0 root handle 100: mqprio num_tc 3 \
    map 2 2 2 2 0 1 2 2 2 2 2 2 2 2 2 2 queues 1@0 1@1 1@2 hw 1
```

| Priorität | Klasse | TX-Queue | DMA-Kanal | Verkehr |
| --- | --- | --- | --- | --- |
| 4 | 0 | 0 | 7 | PTP |
| 5 | 1 | 1 | 6 | RTP |
| alle anderen | 2 | 2 | 5 | Rest, auch `dropbear` |

Dazu kommen `CONFIG_NET_SCH_MQPRIO=y` (`meta-bbb/recipes-kernel/linux/files/mqprio.cfg`) und `iproute2-tc` im Image, BusyBox hat kein `tc`.

Nach einem Lauf unter `scp` zeigt `tc -s qdisc show dev eth0`, dass die Trennung wirkt: Die qdisc der Klasse 1 hat genau die 60 000 RTP-Pakete verschickt, die der Klasse 0 die 97 PTP-Pakete, alles andere ging über Klasse 2.

Je 60 s, RT-Kernel, `rtp-tx -r 60` mit `clock_nanosleep`:

| Last | TX-Queues | wake mittel / max | tx mittel / max | tx > 0,5 ms | tx > 1 ms | tx > 2 ms |
| --- | --- | --- | --- | --- | --- | --- |
| `scp` | eine | 0,058 / 0,24 ms | 0,311 / 4,50 ms | 6 428 | 600 | 64 |
| `scp` | drei | 0,059 / 0,34 ms | 0,251 / 0,62 ms | 29 | 0 | 0 |
| keine | drei | 0,021 / 0,09 ms | 0,157 / 0,29 ms | 0 | 0 | 0 |
| CPU | drei | 0,034 / 0,08 ms | 0,175 / 0,37 ms | 0 | 0 | 0 |

Folgen:

- Mit eigener Queue kommt unter `scp` kein Paket mehr als 0,62 ms nach dem Soll beim Treiber an. Mit dem Standard-Kernel und `-r 50` waren es 1,14 ms. Erst RT-Kernel, Priorität, `clock_nanosleep` und eigene Queue zusammen ergeben das.
- Der Rest von etwa 0,1 ms gegenüber dem Lauf ohne Last bleibt. Ihn verursachen vermutlich die Hard-IRQs des Empfangs und der gemeinsame Weg durch IP und Treiber. Untersucht ist das nicht.
- Die volle Leitung zum Board bleibt ein Problem für PTP (Abschnitt 5). Die Queues ordnen nur, was das Board sendet.

## 7. Wiedergabe über USB-Audio

Schritt 6 des Plans: Der empfangene Strom kommt mit fester Verzögerung zur PTP-Zeit aus einem USB-Audio-Adapter, einem Behringer UCA202.

### Kernel und Image

Der Kernel hatte `# CONFIG_SND_USB_AUDIO is not set`. Das Fragment `meta-bbb/recipes-kernel/linux/files/usb-audio.cfg` setzt `CONFIG_SND_USB_AUDIO=m`. Beide Kernel-bbappends binden es ein, also auch der RT-Kernel.

Ins Image kommen `alsa-utils` (zieht `alsa-lib` mit) und `kernel-module-snd-usb-audio`. Das Modul muss ausdrücklich in `IMAGE_INSTALL` stehen. Die Maschine empfiehlt zwar `MACHINE_EXTRA_RRECOMMENDS = "kernel-modules"`, das wirkt aber nur über `packagegroup-machine-base` (`packagegroup-base.bb`). `core-image-minimal` installiert nur `packagegroup-core-boot`. Ohne den Eintrag lagen im Image nur ein paar Netz-Module.

Danach ein neues SDK bauen und installieren, damit `alsa/asoundlib.h` und `libasound.so` im Sysroot liegen (Abschnitt 1, SDK). Ein installiertes SDK lässt sich nicht verschieben, das alte habe ich vorher umbenannt:

```bash
bitbake bbb-image -c populate_sdk
mv ~/sdk/bbb-6.0.4 ~/sdk/bbb-6.0.4.old
tmp/deploy/sdk/poky-glibc-x86_64-bbb-image-cortexa8hf-neon-beaglebone-yocto-toolchain-6.0.4.sh -y -d ~/sdk/bbb-6.0.4
```

### Der Adapter

```
root@beaglebone-yocto:~# aplay -l
card 0: CODEC [USB Audio CODEC], device 0: USB Audio [USB Audio]
root@beaglebone-yocto:~# cat /proc/asound/card0/stream0
Burr-Brown from TI USB Audio CODEC at usb-musb-hdrc.1-1, full speed : USB Audio
Playback:
  Interface 1
    Altset 1
    Format: S16_LE
    Channels: 2
    Endpoint: 0x02 (2 OUT) (ADAPTIVE)
    Rates: 32000, 44100, 48000
...
Capture:
    Endpoint: 0x84 (4 IN) (ASYNC)
```

Zwei Angaben sind wichtig:

- **Nur 16 Bit.** Die L24-Samples werden auf 16 Bit gekürzt (`int32_to_s16`, ohne Dither).
- **Wiedergabe `ADAPTIVE`.** Der Adapter richtet seinen DAC-Takt nach der Datenmenge, die pro USB-Rahmen (1 ms, SOF) ankommt. Den Rahmentakt erzeugt der USB-Controller des BBB aus seinem Quarz. Der Ausgang läuft also im Takt des BBB-Quarzes, nicht im PTP-Takt.

`aplay -D plughw:0,0` spielt die WAV-Datei aus Abschnitt 6 sauber ab. Der Mixer `PCM` steht auf −20 dB (`amixer -c 0 scontents`).

Gegenprobe der Abtastrate: 30, 60 und 120 s Stille mit `aplay -D hw:CODEC` dauern, gemessen mit `/proc/uptime`, 30,16, 60,18 und 120,16 s. Mit Perioden von 48 Frames und 192 Frames Puffer dauern 10 und 40 s jeweils 0,05 s länger. Der Überschuss ist ein fester Anlaufaufwand. `/proc/uptime` hat nur 10 ms Auflösung, die Messung schließt also eine Abweichung von 1000 ppm sicher aus, feiner ist sie nicht.

### Aufbau von rtp-play

- **Kern:** `PlayoutBuffer` (`playout.hpp`). Pakete werden an der Stelle ihres RTP-Zeitstempels abgelegt, die Ausgabe liest fortlaufend und leert dabei. Ein verlorenes Paket kommt so als Stille heraus, verspätete Pakete (vor der Leseposition) und zu frühe (jenseits der Kapazität) werden verworfen. Den Speicher stellt der Aufrufer (`PlayoutStorage`), es gibt keine Speicheranforderung. Die Kapazität muss eine Zweierpotenz sein: Mit `ts % capacity` und zum Beispiel 48 Plätzen springt der Platz beim Überlauf des Zeitstempels bei 2^32. Das hat der Test `test_wrap` gefunden.
- **Plattform:** `AlsaOutput` (`alsa.hpp`) öffnet `hw:CODEC` direkt, ohne Plug-Schicht und ohne Wandlung der Rate, 16 Bit, nicht blockierend. Es steckt in einer eigenen Bibliothek `aes67-alsa`, damit nur Abspieler an `libasound` hängen. Den SAP/SDP-Teil von `rtp-rx` gibt es jetzt als `stream_source.hpp` für beide Programme.
- **App:** Eine Schleife mit `poll()` auf dem RTP-Socket und den Deskriptoren von ALSA. Pakete landen im Puffer, und sobald ALSA Platz für eine Periode hat, geht eine Periode hinaus.

Die Zeitrechnung: `snd_pcm_delay` sagt, wie viele Frames noch vor dem nächsten geschriebenen Frame liegen (d). Der nächste Frame erreicht den Ausgang also zur PTP-Zeit „jetzt + d / Rate“. Bei fester Latenz L muss er das Sample der PTP-Zeit „jetzt + d / Rate − L“ sein. Dessen RTP-Zeitstempel (`a=mediaclk:direct`) ist das Ziel. `rtp-play` misst für jede Periode `err` = Leseposition − Ziel. Beim Start füllt es den ALSA-Puffer mit Stille, das startet die Wiedergabe, und schaltet nach einer Anlaufphase auf den Strom um (siehe „Sauberer Start“). Liegt `err` über der Resync-Grenze, springt die Leseposition zurück aufs Ziel. Verschwindet das Gerät, öffnet `rtp-play` es jede Sekunde neu (siehe „Gerät verloren“).

```
/data/rtp-play [-i eth0] [-n name | -f file.sdp] [-D hw:CODEC] [-l ms] [-c first]
               [-P frames] [-B periods] [-R ms] [-T s] [-d seconds] [-r prio]
```

Standard: Latenz 10 ms, Perioden von 48 Frames (1 ms), 4 Perioden Puffer, Resync bei 10 ms, Zeitkonstante des Reglers 10 s (`-T 0` schaltet ihn ab). `-c` wählt den ersten von zwei Kanälen eines Stroms mit mehr Kanälen, ein Mono-Strom geht auf beide Ausgänge. Auf dem Board läuft es mit `-r 70`.

### USB-IRQ unter PREEMPT_RT

Der erste Test sah aus wie eine Drift von etwa 1000 ppm: `err` fiel um rund 1 ms pro Sekunde, und `rtp-play` schrieb in 20 s nur 959 232 Frames statt 960 000. Mit `aplay` lief derselbe Adapter genau. Der Unterschied war die Priorität. Der USB-Host-Controller des AM335x (musb) legt jedes isochrone Paket aus seinem Interrupt-Thread nach. Unter RT läuft der Thread `irq/37-musb-hdrc.1` mit SCHED_FIFO 50, `rtp-play` (70) und `rtp-tx` (60) laufen davor. Verpasst der Thread einen USB-Rahmen, verschiebt sich der Strom, und der Adapter bekommt weniger als 48 000 Samples pro Sekunde.

Je 15 s mit `rtp-tx -L` als Quelle auf dem Board:

| Prioritäten | err min / mittel / max |
| --- | --- |
| `rtp-tx` 60, `rtp-play` 70, musb-IRQ 50 | −10,6 / −4,9 / 0,3 ms, Resync |
| alle normal | −0,8 / 0,9 / 1,4 ms, aber 7 872 Frames Stille |
| `rtp-tx` 60, `rtp-play` 70, musb-IRQ 80 | 0,06 / 0,49 / 0,83 ms |

Zum Weg gehört noch ein zweiter Interrupt. Der USB-Teil des AM335x überträgt die Daten mit einem eigenen DMA-Controller (CPPI 4.1), und auch jedes USB-Paket schließt über dessen Interrupt ab. `/proc/interrupts` zählte für `47400000.dma-controller` 529 521 Interrupts, für `musb-hdrc.1` 530 162. Die Abschlussfunktion von `snd-usb-audio` (`snd_complete_urb`) läuft im musb-Thread, einmal pro Millisekunde. Das zeigt der Function-Tracer mit `set_ftrace_filter`.

Das Init-Skript `/etc/init.d/irq-prio` (Rezept `meta-bbb/recipes-core/irq-prio`, Start S16) setzt beide Threads auf FIFO 80. Damit gilt: USB-Host und USB-DMA 80 > `rtp-play` 70 > `rtp-tx` 60 > übrige IRQ-Threads 50 > ptp4l, phc2sys 40. `/etc/init.d/irq-prio status` zeigt die Prioritäten aller IRQ-Threads. Warum der DMA-Thread dazugehört, zeigt „Last und Prioritäten“.

### Drift ohne Ausgleich

30 min AVIO-Strom, `rtp-play -l 100 -R 200 -T 0`: 100 ms Latenz, Resync und Regler aus.

| Zeitraum | Drift | err | Füllstand |
| --- | --- | --- | --- |
| 0–300 s | 43,13 ppm | 0,96 → 13,43 ms | 91,6 → 78,6 ms |
| 600–900 s | 43,11 ppm | 26,40 → 39,29 ms | 65,6 → 52,6 ms |
| 1500–1800 s | 43,16 ppm | 65,18 → 78,11 ms | 27,6 → 14,6 ms |
| gesamt | 43,12 ppm | Abweichung von der Geraden ±0,033 ms | −77 ms |

Kein Paket verloren oder verspätet, keine Stille außer beim Start, bis der Puffer bis zur Latenz gefüllt war.

Der Strom kommt mit genau 48 000 Samples pro PTP-Sekunde. Der Adapter verbraucht 43 ppm mehr, die Leseposition läuft dem Ziel davon, der Füllstand sinkt um 2,6 ms pro Minute. ptp4l und phc2sys melden die ganze Zeit `freq` +43 110 bis +43 158 ppb. Diesen Wert wendet linuxptp mit umgekehrtem Vorzeichen an (`clockadj_set_freq(c->clkid, -adj)` in `clock.c`, ebenso in `phc2sys.c`): PHC und Systemuhr werden um 43 ppm gebremst, der Quarz des BBB läuft also gegenüber dem AVIO 43 ppm zu schnell. Der Adapter hängt über den USB-Rahmentakt am selben Quarz.

### Ausgleich: Resampler und Regler

Beide liegen im Kern (`resampler.hpp`), ohne Speicheranforderung und ohne Bibliothek, damit sie später auf dem STM32 laufen.

**Resampler.** Kubische Interpolation (Catmull-Rom) über vier Eingangsframes. Die Schrittweite (Eingangsframes pro Ausgangsframe) und die Position laufen in Festkomma mit 32 Bit Nachkommastellen. Deshalb sagt `input_needed()` vorab genau, wie viele Eingangsframes eine Periode braucht, und die Leseposition des Puffers bleibt frame-genau. Die Ausgabe hängt dem Eingang um `lag()` = 3 − Bruchteil Frames nach, das rechnet `err` mit ein.

Größter Fehler eines Sinus mit −6 dBFS, schlechtester Bruchteil eingeschlossen (`test_resampler`):

| Frequenz | 1 kHz | 5 kHz | 10 kHz | 15 kHz |
| --- | --- | --- | --- | --- |
| Fehler | −94,9 dBFS | −52,0 dBFS | −30,5 dBFS | −18,1 dBFS |

Zu hohen Frequenzen hin wird die kubische Interpolation deutlich schlechter. Nachgerechnet ist der Fehler eine reine Dämpfung, ohne Phasenfehler, am größten beim Bruchteil 0,5 (Frequenzgang der vier Gewichte gegen eine ideale Verzögerung):

| Frequenz | 5 kHz | 10 kHz | 15 kHz | 20 kHz |
| --- | --- | --- | --- | --- |
| Dämpfung beim Bruchteil 0,5 | 0,02 dB | 0,53 dB | 2,53 dB | 8,41 dB |

Beim Bruchteil 0 ist die Dämpfung null. Bei 43 ppm wandert der Bruchteil einmal in etwa 0,5 s durch, die Höhen schwanken also langsam um diese Werte. Gehört habe ich das mit Sprache nicht. Besser wäre ein Polyphasen-FIR mit gefenstertem Sinc, das kostet mehr Rechenzeit und eine Tabelle.

**Regler.** `err` in Sekunden ändert sich mit de/dt = δ + u. Dabei ist δ der Taktunterschied (hier +43 ppm) und u = Schrittweite − 1. Ein PI-Regler setzt u = −(kp · e + ki · ∫e). Abgeleitet ergibt das e″ + kp · e′ + ki · e = 0, also ω = √ki und ζ = kp / (2√ki). Gewählt sind T = 1/ω = 10 s und ζ = 0,7, also ki = 0,01 s⁻² und kp = 0,14 s⁻¹. u ist auf ±500 ppm begrenzt. Eine Periode von 48 Frames braucht damit höchstens 49 Eingangsframes. Der Regler bekommt einmal pro Sekunde das Mittel von `err`. In der Simulation (`test_controller_converges`) erreicht `err` beim Einschwingen höchstens 0,20 ms, nach 120 s ist u = −43,01 ppm.

### Prüfung über eine Stunde

AVIO-Strom, `rtp-play -r 70 -l 10 -d 3600`, Regler an, noch ohne Anlaufphase und ohne die Änderungen weiter unten:

| Größe | Wert |
| --- | --- |
| Pakete | 3 600 028, 21 verspätet (alle beim Start) |
| Stille, Underruns, Stillstände, Resyncs | 0 |
| `ratio` (u) nach dem Einschwingen | −42,89 ppm, Streuung 1,48 ppm |
| Mittel von `err` je Sekunde | −0,070 bis +0,037 ms, Streuung 0,010 ms |
| `err` je Periode | −0,764 bis +0,260 ms |
| Füllstand des Puffers | nie unter 1,46 ms |

ptp4l meldete am Ende `freq` +42 843 bis +42 876 ppb. Der Regler bildet also den Taktunterschied ab, auch als er sich seit der Messung ohne Ausgleich um 0,3 ppm verändert hatte. Beim Einschwingen erreichte `err` höchstens 0,26 ms, wie in der Simulation.

Die einzelnen Werte von `err` je Periode bis −0,76 ms sind vermutlich Messrauschen: `snd-usb-audio` schätzt die Verzögerung in ganzen USB-Rahmen (`frame_diff * rate / 1000` in `snd_usb_pcm_delay()`, `sound/usb/pcm.c`), also mit einer Auflösung von 1 ms. Das Mittel je Sekunde bleibt davon unberührt.

Abgehört: Ton sauber, keine Aussetzer.

### Sauberer Start

Die erste Fassung setzte die Leseposition gleich nach dem Start der Wiedergabe. Je nach Lauf gab es danach einige verspätete Pakete (21 im Lauf über eine Stunde) oder Stille am Anfang (914 Frames, also 19 ms). Der Grund: `snd-usb-audio` füllt seine USB-Warteschlange erst in den ersten Perioden. `snd_pcm_delay` wächst dabei in etwa sechs Perioden von 2 bis 3 ms auf 7 ms und bleibt dann dort:

```
output started after 14 periods, delay 3.0 4.0 5.0 5.0 6.0 7.0 7.0 7.0 7.0 7.0 7.0 7.0 7.0 7.0 ms
```

Eine Leseposition, die mit 3 ms gesetzt wird, liegt also um bis zu 4 ms falsch.

Jetzt läuft `rtp-play` zuerst in einer Anlaufphase. Die Ausgabe ist still, die Leseposition wird in jeder Periode aufs Ziel gesetzt, und der Resampler bekommt schon den Strom, damit seine Vorgeschichte stimmt. Umgeschaltet wird, wenn `snd_pcm_delay` acht Perioden lang nicht mehr gewachsen ist und die nächste Periode vollständig im Puffer liegt (`PlayoutBuffer::valid_frames()`). In der Anlaufphase zählen verspätete Pakete nicht, denn alte Pakete aus der Socket-Warteschlange sind dort zu erwarten. Dieselbe Anlaufphase folgt auf jeden Underrun, Stillstand oder Geräteverlust.

Sechs Starts hintereinander, je 6 s:

| Starts | Anlauf | verspätet | Stille | err in Sekunde 1 |
| --- | --- | --- | --- | --- |
| 1 bis 6 | 14 bis 15 Perioden | 0 | 0 | −0,13 bis +0,10 ms |

Danach steigt `err` noch auf etwa 0,2 ms, bis der Regler die 43 ppm gelernt hat. Das ist das Einschwingen aus der Simulation.

### Stromversorgung und VBUS

Bei einem Lasttest blieb ALSA erneut stehen, diesmal mit Kernel-Meldungen:

```
musb-hdrc musb-hdrc.1: VBUS_ERROR in a_host (89, <AValid), retry #1, port1 00000107
WARNING: ... at drivers/usb/musb/musb_host.c:114 musb_h_tx_flush_fifo+0x11c/0x120
musb-hdrc musb-hdrc.1: Could not flush host TX10 fifo: csr: 2003
  ... snd_pcm_drop ... sys_ioctl   (Comm: rtp-play)
usb 1-1: USB disconnect, device number 2
usb 1-1: new full-speed USB device number 3 using musb-hdrc
```

Die 5 V (VBUS) an der USB-Host-Buchse waren unter die Gültigkeitsschwelle gefallen, etwa 15 s nachdem `dd` ins RAM die CPU voll ausgelastet hatte. Der Adapter meldete sich ab und wieder an. Der Treiber beschreibt `VBUS_ERROR` als Spannungseinbruch unter 4,4 V durch Stromspitzen und nennt als Abhilfe Geräte mit eigener Stromversorgung (`musb_handle_intr_vbuserr()` in `drivers/usb/musb/musb_core.c`). `rtp-play` blieb dabei mehrere Sekunden in `snd_pcm_drop` hängen. Beim Abbruch versucht `musb_h_tx_flush_fifo()` bis zu 1000-mal mit `mdelay(1)`, den FIFO zu leeren, und wartet damit aktiv bis zu 1 s pro Versuch. Ein FIXME-Kommentar dort beschreibt das Problem für das Abziehen eines Geräts am AM335x. Nach einem weiteren Anmeldeversuch markierte der Kernel den Port als überlastet (`retry #3, port1 0008010f`, Bit 0x0008), und der Adapter ließ sich bis zum Neustart nicht mehr einrichten (`can't set config #1, error -110`).

Woher der BBB versorgt wird, steht im PMIC (TPS65217, I2C-Bus 0, Adresse 0x24). Den Treiber für die Stromquelle hat der Kernel nicht, und BusyBox hat kein `i2cget`. Ein kleines Leseprogramm über `/dev/i2c-0` (`I2C_RDWR`) zeigte:

| Register | vorher | nachher |
| --- | --- | --- |
| STATUS (0x0A) | 0x84: `ACPWR=0 USBPWR=1` | 0x88: `ACPWR=1 USBPWR=0` |
| PPATH (0x01) | 0x3f: `IUSB=1800 mA`, `IAC=2500 mA` | gleich |

Der BBB hing am Mini-USB, versorgt von einem Port eines USB-Hubs. Der PMIC selbst begrenzt dort nicht auf 500 mA. Die Grenze setzten der Hub-Port und das dünne Kabel, über die das ganze Board und zusätzlich der UCA202 liefen. Abhilfe: ein Netzteil mit 5 V und 1,2 A an der Hohlbuchse P1. Seitdem gab es keinen `VBUS_ERROR` mehr, auch nicht unter voller CPU-Last (nächster Abschnitt). Den DT 770 PRO (250 Ω) am Ausgang kann man dabei vernachlässigen: Für 1 mW braucht er 0,5 V und 2 mA.

### Last und Prioritäten

Je 60 s Last während der Wiedergabe, Versorgung über die Hohlbuchse, musb auf FIFO 80, der USB-DMA noch auf 50:

| Phase | Last | Resyncs | Stille | Mittel von `err` je Sekunde |
| --- | --- | --- | --- | --- |
| A | keine | 0 | 0 | −0,04 … +0,05 ms |
| B | `dd` auf die eMMC (`/data`) mit `sync` | 0 | 0 | −0,08 … +0,05 ms |
| C | `dd` ins RAM (`/tmp`), volle CPU | 0 | 0 | −0,11 … +0,06 ms |
| D | Logger (`dmesg -c >> /data/…; sync; sleep 1`), normale Priorität | 0 | 0 | −0,04 … +0,02 ms |
| E | derselbe Logger mit FIFO 60 | jede Sekunde, −32 bis −35 ms | ja | bis −9,3 ms |

Schreiben auf die eMMC und volle CPU stören also nicht. Der Logger stört nur mit FIFO 60. Ein Trace von `sched_switch` über drei Durchläufe zeigt seinen Bedarf: zusammen etwa 24 ms pro Durchlauf, davon 22 ms in der Shell (`sh`, mit `fork` und `exec` der Kinder), 1,5 ms in `sync`, am Stück bis 7,2 ms. Mit FIFO 60 liegt er über allen IRQ-Threads (50). Solange er rechnet, laufen weder der USB-DMA noch der Netzempfang. Mit normaler Priorität verdrängen die IRQ-Threads ihn.

Mit dem USB-DMA auf FIFO 80 verschwanden die Resyncs. Dann zeigte sich dieselbe Ursache beim Netz: Einmal pro Sekunde kamen etwa 55 Pakete zu spät (`fill` bis −42 ms), weil der Logger die IRQ-Threads des Netzwerk-Controllers verdrängte. Die Regel daraus: Ein Prozess oberhalb der IRQ-Threads darf nie länger am Stück rechnen. Unter RT legt er sonst alles lahm, was an Interrupts hängt.

Die ersten Beobachtungen mit dem Logger (FIFO 90 und 60) gingen also auf zwei Ursachen zurück: die knappe Versorgung und die Priorität des Loggers. Die Vermutung, das Schreiben auf die eMMC störe, war falsch.

### Regler bei Störungen

Phase E brachte einen Fehler im Regler ans Licht. Die großen negativen Fehler vor jedem Resync gingen ins Integral, und `ratio` lief auf +500 ppm. Nach der Störung verbrauchte `rtp-play` deshalb zu viel vom Strom, und die Leseposition überholte die Daten. `err` blieb mit etwa +2,6 ms unter der Resync-Grenze von 10 ms, obwohl die Reserve auf dieser Seite nur etwa 1,8 ms beträgt. Die Folge waren 14 s fast nur Stille.

Drei Änderungen:

- Eine Sekunde mit Resync, Anlaufphase oder Geräteverlust geht gar nicht in den Regler. Gestörte Sekunden sagen nichts über die langsame Drift.
- Das Mittel je Sekunde wird für den Regler auf ±0,5 ms begrenzt. Für große Fehler ist der Resync da.
- Sicherheitsnetz: Liegt die nächste Periode zehn Perioden lang nicht vollständig im Puffer, während die Leseposition mehr als 0,5 ms vor dem Ziel liegt, springt sie aufs Ziel.

Gegenprobe mit derselben Störung, absichtlich herbeigeführt (USB-DMA auf 50, Logger mit FIFO 60 für 60 s): `ratio` stieg während der Störung nur bis +49 ppm, vorher bis +331 ppm. Nach dem Ende der Störung gab es keine Stille mehr, und `ratio` war nach etwa 30 s wieder bei −42 ppm.

### Gerät verloren

Ist das Gerät weg (ALSA-Zustand `DISCONNECTED`) oder scheitert die Wiederherstellung nach einem Underrun oder Stillstand, schließt `rtp-play` das Gerät und versucht jede Sekunde, es neu zu öffnen. Pakete nimmt es weiter an. Ist das Gerät zurück, folgt die Anlaufphase. Die eigenen Meldungen von alsa-lib bei jedem Versuch schaltet `AlsaOutput` mit `snd_lib_error_set_handler()` ab, es meldet Fehler selbst.

Probe: den Adapter während der Wiedergabe vom Treiber trennen und wieder anbinden (`echo 1-1 > /sys/bus/usb/drivers/usb/unbind`, 4 s später `bind`):

```
ALSA stalled for 101 ms, state DISCONNECTED, avail 0
ALSA device lost (disconnected), reopening every second
ALSA device back after 5000 ms
output started after 14 periods, delay 3.0 4.0 5.0 5.0 6.0 7.0 7.0 7.0 7.0 7.0 7.0 7.0 7.0 7.0 ms
```

Danach: 0 Stille, 0 Resyncs.

### Verzögerung auf dem Weg

Gemessen mit 10 ms Latenz:

| Station | Verzögerung | Quelle |
| --- | --- | --- |
| Netz: Alter des ersten Samples beim Empfang | 1,08 ms (min) bis 1,25 ms (Mittel) | `rtp-rx`: 1 ms Paketlänge plus Weg |
| Reserve im eigenen Puffer | 1,5–2,7 ms | `fill` in `rtp-play` |
| ALSA-Puffer | 3 ms | 192 Frames, beim Schreiben ist eine Periode frei |
| USB: Pakete im Flug | 4 ms | `snd_pcm_delay` (7 ms) minus ALSA-Puffer |
| Adapter: FIFO und DAC-Filter | nicht gemessen | dafür bräuchte es ein Oszilloskop (Aufgabe 7) |

Die 4 ms im Flug bestätigt `/proc/asound/card0/pcm0p/sub0/status` bei vollem ALSA-Puffer: `delay 384`, `avail 0`, also 192 Frames im Puffer und 192 im USB. Die Reserve von mindestens 1,5 ms und der ALSA-Puffer ließen sich verkleinern. Ausprobiert habe ich das nicht.

### Lauf über 12 Stunden

`rtp-play -f /data/avio.sdp -r 70 -l 10 -d 50400`, Stand von Commit 3d498c5, Netzteil an P1, UCA202 direkt am BBB. Eine Schleife mit normaler Priorität hat jede Minute `dmesg -c` nach `/data` geschrieben. Geplant waren 14 h. Nach 11 h 55 min habe ich den Lauf mit SIGINT beendet, weil der AVIO am USB des PCs hängt und das Herunterfahren des PCs seine Versorgung unterbrochen hätte.

| Größe | Wert |
| --- | --- |
| Dauer | 42 916 s (11 h 55 min) |
| Pakete | 42 916 007, je Sekunde 999 bis 1001, keine Lücke |
| Verspätet, zu früh, Stille, Underruns, Stillstände, Neuöffnungen, Resyncs | 0 |
| Kernel-Meldungen | keine |
| `ratio` nach den ersten 120 s | −42,86 ppm, Streuung 1,37 ppm |
| Mittel von `err` je Sekunde nach 120 s | −0,095 bis +0,035 ms, Streuung 0,009 ms |
| `err` je Periode | −0,770 bis +0,228 ms, über +0,06 ms nur in den ersten 5 s |
| Füllstand des Puffers | nie unter 1,06 ms |
| ALSA-Verzögerung | 7,00 ms in jeder Sekunde außer der ersten |

Gegenprobe gegen PTP: In allen 72 Zehn-Minuten-Fenstern stimmt das Mittel von −`ratio` mit dem `freq`-Wert von ptp4l auf ±0,04 ppm überein. Beide messen denselben Quarz des BBB gegen den AVIO, ptp4l über Zeitstempel, `rtp-play` über den Füllstand. Der Quarz ging über den Tag zwischen 42,75 und 43,10 ppm vor. Auch die Schlusszeile passt: 2 060 056 464 Frames abgespielt, aber nur 42 916 007 × 48 = 2 059 968 336 empfangen. Die 88 128 Frames Unterschied (1,84 s, 42,8 ppm) hat der Resampler erzeugt.

Rohdaten auf dem Board: `/data/night.log`, `/data/night-syslog.log` (Meldungen von ptp4l und phc2sys), `/data/night-kmsg.log` (leer).

### PTP während der Wiedergabe

ptp4l und phc2sys melden alle 64 s eine Zusammenfassung. Aus dem Syslog der Nacht:

| | ptp4l rms (Median) | Anteil über 1 µs | größte Abweichung | phc2sys rms (Median) |
| --- | --- | --- | --- | --- |
| während des Laufs (670 Werte) | 2,3 µs | 61 % | 32 µs | 3,7 µs |
| 4 min nach dem Ende | 35–37 ns | 0 % | 0,1 µs | 114–143 ns |

Während des Laufs streute auch die gemessene Laufzeit bis ±1,8 µs innerhalb einer Minute, danach ±8 ns. Die schlechten Minuten kommen in Gruppen von 1, 2 oder 4 Minuten, dazwischen liegt fast immer genau eine gute Minute.

Gegenprobe am 31.12. mit dem neuen Image: vier Phasen zu je 10 min, jeweils ohne das erste 64-s-Fenster nach dem Wechsel (Skript `/data/ptp-test.sh`, Zeitpunkte in `/data/ptp-test.log`):

| Phase | ptp4l rms (Median) | Fenster über 1 µs | größte Abweichung |
| --- | --- | --- | --- |
| A: nichts abonniert | 37 ns | 0 von 9 | 0,12 µs |
| B: nur `rtp-rx -o ""`, ohne RT und ohne Ton | 2,35 µs | 6 von 8 | 23 µs |
| C: `rtp-rx` und `rtp-play` | 2,39 µs | 5 von 9 | 26 µs |
| D: nichts abonniert | 36 ns | 0 von 8 | 0,12 µs |

Das Abonnement allein macht den Unterschied, `rtp-play` mit seiner Echtzeitlast fügt nichts hinzu. Der AVIO sendet den Strom in allen Phasen. Abonniert der BBB ihn, leitet der SG250 ihn nur zusätzlich auf den Port des BBB. Die Ursache liegt also auf dem Weg vom Switch zum BBB. ptp4l rechnet mit Zeitstempeln aus der Hardware, Wartezeiten im BBB hinter dem MAC zählen deshalb nicht.

Naheliegende Erklärung, aber nicht direkt gemessen: Eine PTP-Nachricht wartet am Ausgang des Switches ab und zu, bis ein Paket des Stroms fertig gesendet ist. Ein Paket mit 1 ms Audio ist 346 Byte lang und braucht bei 100 Mbit/s etwa 28 µs. Das passt zu den größten Abweichungen von 23 und 26 µs. QoS hilft dagegen nicht: Ein Paket, das schon gesendet wird, kann der Switch nicht unterbrechen. Bei 1 Gbit/s wäre die Wartezeit zehnmal kürzer, der BBB kann aber nur 100 Mbit/s.

Bei phc2sys kommt unter PREEMPT_RT das Fenster beim Lesen der PHC dazu (`PTP_SYS_OFFSET_EXTENDED`): etwa 20 µs statt 0,58 µs ohne RT.

Für die Wiedergabe spielt das keine Rolle. Abweichungen von einigen µs gehen bei 10 ms Latenz unter.

### Stolpersteine

- **Stillstand und Watchdog.** Im ersten Lauf über eine Stunde nahm ALSA nach 178 s keine Daten mehr an. `poll()` meldete ALSA weiter als bereit, `avail` blieb aber unter einer Periode. `rtp-play` lief mit FIFO 70 ohne Pause im Kreis und verdrängte die Netz-IRQ-Threads und `watchdogd` (beide FIFO 50), erst recht ssh mit normaler Priorität. Nach 60 s setzte der Watchdog das Board zurück (`omap_wdt: initial timeout 60 sec`). Seitdem erkennt `rtp-play` einen Stillstand nach 100 ms, meldet den ALSA-Zustand und startet die Ausgabe neu. Meldet ALSA mehr als zehnmal hintereinander „bereit“, ohne dass geschrieben wird, wartet es 1 ms. Die Kernel-Meldungen dieses Falls waren nach dem Neustart weg, weil `/var/log` im RAM liegt. Vermutlich war es derselbe VBUS-Einbruch wie im Abschnitt „Stromversorgung und VBUS“.
- **Logger mit Echtzeitpriorität.** Ein Logger mit FIFO 60 oder 90, der jede Sekunde `dmesg -c` und `sync` ausführt, blockiert die IRQ-Threads und damit USB-DMA und Netzempfang (Abschnitt „Last und Prioritäten“). Mit normaler Priorität ist derselbe Logger harmlos.
- **IGMP beim Neustart.** Beendet man `rtp-play` und startet es gleich wieder, leitet der SG250 die Gruppe nach etwa 4 s nicht mehr weiter, wie in Abschnitt 4 beschrieben. Abhilfe beim Testen: Ein `rtp-rx -d 0 -o ""` im Hintergrund hält die Gruppe offen.

### Offen

- Ob der Stillstand nach 178 s im ersten Lauf ebenfalls ein VBUS-Einbruch war. Die Logs sind verloren.
- Das Einschwingen des Reglers nach dem Start (`err` bis etwa 0,2 ms). Idee, nicht ausprobiert: Beim UCA202 hängt der Takt am Quarz des BBB, dessen Abweichung phc2sys schon als Frequenzkorrektur der Systemuhr eingestellt hat (`adjtimex`). Dieser Wert wäre ein guter Startwert für das Integral.
- Ob die PTP-Abweichungen mit abonniertem Strom wirklich vom Warten am Ausgang des Switches kommen. Prüfen ließe sich das mit einem Mitschnitt per Port-Spiegelung oder mit einem Empfänger am Gigabit-Port zum Vergleich.
- Ein besserer Resampler für hohe Frequenzen.
- Aufgabe 7: die Verzögerung zwischen dem Ausgang des AVIO und dem des Adapters mit einem Oszilloskop messen.

## 8. Aufräumen und veröffentlichen

### Abgleich mit AES67

Die Norm selbst lag nicht vor. Die Anforderungen stammen aus Quellen, die sie zitieren: vor allem dem Vortrag von Andreas Hildebrand auf der NAB 2014 und dem Papier der AIMS zu AES67 und ST 2110 von 2019. Die vollständige Liste mit Quellen, Stand und Testergebnissen steht in [`aes67-konformitaet.md`](../aes67/docs/aes67-konformitaet.md) und wird dort weitergeführt.

Die wichtigsten Ergebnisse:

- **L16:** Empfänger müssen L16 und L24 annehmen, Sender brauchen eines davon. Das war die einzige Pflichtlücke mit kleinem Aufwand.
- **Unicast mit SIP:** Pflicht, aber ein großer Brocken, und es fehlt ein Gegenüber zum Testen. Vorerst zurückgestellt.
- **RTCP:** Nur empfohlen. Pflicht ist, es zu tolerieren.
- **Paketzeiten außer 1 ms und 44,1/96 kHz:** empfohlen.

### L16 und Dither

Neues Modul `pcm` im Kern:

- `Encoding` (L16, L24), `parse_encoding()` ohne Unterschied zwischen Groß- und Kleinschreibung (RFC 4855).
- `decode_samples()` bringt beide Formate auf dieselbe 24-Bit-Skala. Alles danach bleibt unverändert.
- `Dither16`: TPDF-Dither mit ±1 LSB vor dem Runden auf 16 Bit, Zufallszahlen aus einem Xorshift-Generator ohne Allokation. `rtp-play` nutzt ihn für den UCA202, `rtp-tx` für L16.

Die alte Funktion `int32_to_s16()`, die einfach abschnitt, ist entfernt.

### Sender mit Optionen

`rtp-tx` kann jetzt mehr:

- `-e L16|L24`: Format
- `-t 125|250|333|1000|4000`: Paketzeit in µs (333 steht für 16 Samples bei 48 kHz)
- `-R 48000|96000`: Abtastrate
- `-o`: Offset in `a=mediaclk:direct`

Ströme mit mehr als 1440 Byte Nutzlast lehnt er ab, zum Beispiel 4 ms mit 8 Kanälen in L24.

Bei 125 µs mit 8 Kanälen fiel der Sender anfangs zurück: rund 6300 statt 8000 Pakete pro Sekunde, und jede Sekunde ein Resync. Die Ursache war `SineSource::at()`. Es rechnete für jedes Sample eine 64-Bit-Modulo-Operation, auf dem Cortex-A8 ein Bibliotheksaufruf, dazu `sin()` in double. Jetzt erzeugt der Konstruktor eine Tabelle mit rate/ggT(rate, f) Werten (600 bei 440 Hz und 48 kHz). `fill()` rechnet die Modulo-Operation einmal pro Paket und zählt danach in 32 Bit weiter. Danach liefen 8000 Pakete pro Sekunde mit im Mittel 24 µs Verspätung beim Aufwachen, auch bei 96 kHz.

`top` und `/proc/stat` taugen bei solchen Messungen nicht. Der Kernel bucht CPU-Zeit per Abtastung im Takt-Interrupt, und ein streng periodisch aufwachendes Programm verzerrt diese Abtastung.

### Prüfungen

Alle Tests liefen mit dem eigenen Sender auf demselben Board über Multicast-Loopback. Die Tabellen stehen in [`aes67-konformitaet.md`](../aes67/docs/aes67-konformitaet.md#prüfungen). Kurz:

- Bei 1 ms sind alle Pflichtfälle fehlerfrei: L16 und L24, 8 Kanäle mit Kanalwahl in `rtp-play`, Offsets ungleich 0.
- Bei 4 ms braucht `rtp-play` mehr Latenz als Paketzeit + 7 ms. 20 ms reichen, 12 ms nicht.
- Bei 250 und 333 µs reicht die CPU nicht für Sender und `rtp-play` auf einem Kern. Wie viel `rtp-play` allein schafft, ist offen.

### rtp-play als Dienst: eine Quelle, gezählte Verluste

Entscheidung: `rtp-rx` bleibt das Diagnosewerkzeug (WAV, Jitter, Paketalter, läuft ohne Audiogerät und ohne Echtzeitpriorität). `rtp-play` übernimmt nur, was ein Dienst braucht:

- **Eine Quelle.** Bisher prüfte `rtp-play` nur den Payload-Typ. Zwei Sender auf derselben Adresse hätten in denselben Puffer geschrieben. Die Logik aus `rtp-rx` ist jetzt das Kernmodul `ssrc_filter`: Es bleibt bei der ersten SSRC und nimmt eine andere erst, wenn die bisherige 500 ms still war. Pakete der fremden Quelle verlängern die Frist nicht. `rtp-rx` nutzt dasselbe Modul.
- **Verluste.** `rtp-play` führt `RtpStats` mit und zeigt pro Sekunde `lost`, am Ende auch vertauschte und doppelte Pakete, SSRC-Wechsel und abgewiesene Pakete.

Nach einem Neustart des Senders braucht `rtp-play` keinen Resync: Mit `mediaclk:direct` passen die Zeitstempel der neuen Quelle in den Puffer, nur die Sequenznummern beginnen neu.

Test auf dem Board (Sender A, nach 10 s ein zweiter Sender B für 6 s, dann Neustart von A):

- Ohne B: Wechsel nach 1062 ms Stille, 0 verspätet, 0 Underruns, kein Resync. Die 50 880 stillen Frames sind genau die Lücke beim Neustart.
- Mit B, nur `rtp-play`: alle 5999 Pakete von B abgewiesen, 19 Pakete teilweise verspätet.
- Mit B und zusätzlich `rtp-rx`: B abgewiesen, aber 1152 verspätete Pakete und 2 Underruns, `rtp-rx` verwirft 8202 Pakete im Socket. Das ist die Last von zwei Sendern und zwei Empfängern auf einem Kern.

Eine Falle beim Testen: Startet ein Empfänger mit `-n` erst nach dem Sender, verpasst er dessen SAP-Ankündigung und wartet auf die nächste, bis zu 30 s. Im ersten Versuch fanden die Empfänger deshalb erst den neu gestarteten Sender A und sahen weder den alten A noch B. Tests mit mehreren Sendern lesen das SDP deshalb aus einer Datei (`-f`).

### Eigenes Repository: polenta-aes67

Der Stack liegt jetzt in <https://github.com/polaris/polenta-aes67>, öffentlich, MIT-Lizenz. Der Name: Guido da Polenta, Herr von Ravenna, nahm Dante in seinen letzten Jahren auf. „Ravenna“ selbst ist vergeben (RAVENNA von ALC NetworX, ebenfalls AES67), „Dante“ ist eine Marke von Audinate.

Vorgehen:

1. Frische Kopie des Labors, dann `git filter-repo --path aes67/ --path docs/aes67-konformitaet.md --path-rename aes67/:`. Es bleiben 16 Commits. Commits, die auch Yocto-Teile änderten, enthalten nur noch ihren Teil unter `aes67/`; ihre Nachricht ist dadurch etwas zu breit. Die Commit-IDs sind neu.
2. README und LICENSE ergänzt, Verweise auf das Laborbuch zeigen ausdrücklich auf dieses Repository.
3. Im Labor `aes67/` entfernt und als Submodul am selben Pfad eingebunden (`https://github.com/polaris/polenta-aes67.git`). Pfade in `.vscode/`, Tour und Handbuch stimmen weiter. Die alte Historie des Labors bleibt unverändert.

Was gleich blieb: CMake-Projekt, Namespace und Include-Pfad heißen weiter `aes67`, das beschreibt den Code. Die Konformitätsliste zog mit um, weil sie den Stack beschreibt und mit ihm wächst; Laborbuch, Handbuch und Tour bleiben hier, weil sie das ganze System mit Board, Yocto und Messungen beschreiben.

Für die Arbeit heißt das: Änderungen am Stack werden im Submodul committet und gepusht, danach im Labor der neue Stand des Submoduls. Klonen mit `git clone --recurse-submodules`.

### Rezept polenta-aes67 und Image 0.2.0

Das Rezept `meta-bbb/recipes-multimedia/polenta-aes67/polenta-aes67_git.bb` holt den Stack per HTTPS aus GitHub, mit festem `SRCREV` (gleich dem Stand des Submoduls, `c67b8ba`), und baut ihn mit `inherit cmake`. `DEPENDS = "alsa-lib"` für `rtp-play`; Build-Typ `RelWithDebInfo` wie das Preset `bbb`; Tests aus. `S` braucht es unter Wrynose nicht mehr, der Git-Fetcher entpackt nach `${UNPACKDIR}/${BP}`.

- `bitbake polenta-aes67`: ohne Warnungen von Compiler und QA. Das Paket enthält die fünf Programme in `/usr/bin`, gestrippt zusammen 380 KB, Laufzeitabhängigkeiten `alsa-lib`, `glibc`, `libgcc`, `libstdc++`.
- `bbb-image` installiert das Paket, `BBB_VERSION` steht auf 0.2.0. Die Update-Datei hat 39 MB.
- Auf dem Board (Seite A, 0.2.0): `sap-list` findet den AVIO, `rtp-rx -f /data/avio.sdp -d 5` 4975 Pakete ohne Verlust, Paketalter 1,09 bis 1,15 ms. `rtp-play -f /data/avio.sdp -d 20 -r 70` 19 986 Pakete, 0 verloren, 0 Underruns.

Entscheidung: fester `SRCREV` statt `AUTOREV` oder `externalsrc`. Dasselbe Labor baut so dasselbe Image; ein neuer Stand des Stacks wird bewusst nachgezogen, zusammen mit dem Submodul. Neuere Stände zum Ausprobieren kommen weiter per `scp` nach `/data` und werden mit vollem Pfad gestartet.

Zwei Funde dabei:

- **Update hing an der seriellen Konsole.** Der erste Upload blieb stehen: Der Webserver von SWUpdate lief mit 100 % CPU, auf die freie Partition wurde nichts geschrieben. `stop` beendete ihn nicht; erst `kill -9` und ein Neustart des Dienstes halfen, danach ging der Upload in 8 s durch. Der anschließende Neustart blieb in `rc 6` bei `stty onlcr` hängen (`set_termios` wartet, bis die Ausgabe leer ist). Die UART sendete nicht mehr: Der Zähler in `/proc/tty/driver/serial` stand bei `tx:7901`, am Empfang liefen Breaks ein (`brk:245`, jeder löst eine SysRq-Hilfe aus). `tcflow(TCOON)` half nicht, es war also kein XOFF. Der Neustart ging dann per SysRq `s`, `u`, `b`. Ursache offen; Kandidaten sind die Empfangsleitung des seriellen Adapters und der Treiber der UART unter RT. Der USB-Seriell-Adapter steckte die ganze Zeit, aber kein Programm auf dem PC hatte ihn geöffnet (PuTTY kam erst später dazu), und jemand hat zwischendurch die Kabel angefasst. Beides kann Breaks auf der Empfangsleitung erklären. Beim nächsten Update stand der Zähler nicht, das Update ging glatt durch.
- **rtp-play direkt nach rtp-rx.** Gleich nach dem Ende von `rtp-rx` gestartet, bekam `rtp-play` nach 2,4 s keine Pakete mehr. Vermutlich hat der Switch das IGMP-Leave von `rtp-rx` nach dem Join von `rtp-play` verarbeitet. Mit 5 s Pause lief es sauber. Nicht weiter geprüft.

### rtp-play als Dienst (Image 0.3.0)

Neues Rezept `meta-bbb/recipes-multimedia/rtp-play-service` mit drei Dateien:

- `/etc/init.d/rtp-play`: `start`, `stop`, `restart`, `status`; S40 nach `ptp4l` (S20) und `phc2sys` (S30), K15.
- `/usr/libexec/rtp-play-service`: startet `rtp-play` und nach einem Ende 5 s später neu. Die Ausgabe kommt über eine Named Pipe: Statuszeilen (beginnen mit `[`) nach `/var/run/rtp-play.status`, alles andere mit `logger` ins Syslog.
- `/etc/default/rtp-play`: Voreinstellungen (`RTP_PLAY_NAME=AVIO`, `RTP_PLAY_DEVICE=hw:CODEC`, Latenz 10 ms, FIFO 70, ...). `/data/rtp-play.conf` wird danach gelesen und überlebt Updates.

Warum neu starten: `rtp-play` beendet sich, wenn nach 70 s keine SAP-Ankündigung kam, das ALSA-Gerät fehlt oder die PHC. Beim Booten ist das alles möglich. Warum nicht `respawn` in `inittab`: passt nicht zu den übrigen Init-Skripten, und `init` pausiert nach zu schnellen Neustarts 5 min.

Zwei Stolpersteine der Shell (BusyBox `ash`):

- Ein Trap läuft erst nach dem laufenden Befehl. `sleep 5` in der Wartezeit verzögerte `stop` um bis zu 5 s. Lösung: `sleep 5 & wait $!`, `wait` kehrt bei einem Signal sofort zurück.
- TERM bricht auch das `read` ab, das auf die nächste Zeile wartet. Dann fehlte die Zusammenfassung von `rtp-play` im Syslog. Lösung: nach einem Stopp weiterlesen, bis `rtp-play` beendet ist.

Tests auf dem Board, zuerst mit den Dateien von Hand installiert, dann mit Image 0.3.0:

- Start beim Booten: spielt nach dem Einrasten von PTP, FIFO 70. 19 Pakete verloren in den ersten Sekunden, danach in 149 s keines. Von Hand gestartet waren es 0; Ursache nicht untersucht.
- `kill -9` auf `rtp-play`: nach 5 s neu gestartet, spielt wieder.
- `RTP_PLAY_DEVICE=hw:NONE`: alle 5 s ein Versuch mit Meldung im Syslog.
- `stop` beim Abspielen, beim Warten auf SAP und in der Wartezeit: 0,2 bis 0,3 s, keine Prozesse oder Dateien übrig, Zusammenfassung im Syslog.
- `RTP_PLAY_ENABLED=no`: startet nicht.

Das Update auf 0.3.0 ging in 8 s hoch und startete sauber neu; die serielle Konsole sendete dabei normal. Noch offen ist der Kaltstart (Strom aus und ein).


### Kaltstart, Steps der Systemuhr und IGMPv2 (Image 0.4.0)

**Kaltstart mit 0.3.0.** Strom aus und ein: PHY und Netz da, `rtp-play` startete ohne Anmeldung. Aber `phc2sys` stellte die Systemuhr 20 s nach dem Beginn der Wiedergabe um 18,6 s (bis dahin stand sie auf `/etc/timestamp`). `rtp-play` misst den Versatz REALTIME−PHC nur einmal pro Sekunde und sprang deshalb zweimal: Resync −18 646 ms, dann +18 646 ms. Zusammen 332 verspätete Pakete, 16 046 stille Frames (0,33 s).

**Korrektur (Polenta 0.1.0).** Der `StepDetector` aus `rtp-tx` ist als `ClockStepDetector` in `platform/linux/clock.hpp` gezogen (timerfd auf `CLOCK_REALTIME`, ein Jahr in der Zukunft, `TFD_TIMER_ABSTIME | TFD_TIMER_CANCEL_ON_SET`, nicht blockierend). `rtp-play` liest ihn nach jedem `poll()` und misst bei einem Step sofort neu. Die Zusammenfassung zählt `clock steps`.

- `date -s` +5 s und −3 s während der Wiedergabe, `phc2sys` stellt jeweils zurück: 4 Steps erkannt, 0 Resyncs, 0 verspätet.
- `rtp-tx` mit dem gemeinsamen Detektor: verhält sich bei einem Step wie vorher, 0 Resyncs.

**Warnung bei kleiner Latenz.** `rtp-play` warnt einmal, wenn die Latenz unter Paketzeit + gemessener Verzögerung der Ausgabe + 1 ms liegt; geprüft wird beim Start der Ausgabe und, falls sie nie startet, nach 2000 Perioden Anlauf. Bei 1 ms Paketzeit: Warnung bei 8 und 8,5 ms, keine bei 10 ms.

**IGMPv3 gegen IGMPv2.** Der Abriss nach `rtp-rx` (oben) kam auch bei `restart` des Dienstes. Versuch: `rtp-play` mit SDP-Datei, Neustart nach etwa 1 s, Pakete 4 s und 10 s danach.

| IGMP | Lauf 1 | Lauf 2 | Lauf 3 |
| --- | --- | --- | --- |
| v3 (Voreinstellung) | 3035 / 4253, abgerissen | 3021 / 4560, abgerissen | – |
| v2 über `eth0` | 3016 / 10 016 | 3021 / 10 021 | – |
| v2 über `all` | 3014 / 10 014 | 3031 / 9031 | 3022 / 10 022 |

Mit v2 kein Abriss. Ob Kernel oder SG250 bei v3 falsch liegt, bleibt ohne Mitschnitt offen (kein `tcpdump` auf dem Board). AES67 verlangt ohnehin IGMPv2. Neues Rezept `meta-bbb/recipes-connectivity/sysctl-conf`: `/etc/sysctl.conf` mit `net.ipv4.conf.all.force_igmp_version = 2`, eingelesen von `/etc/init.d/sysctl` als S00 vor dem Netzwerk. `procps` ist nicht im Image (es brächte eine eigene `/etc/sysctl.conf`), `RCONFLICTS` meldet es.

**CI und Release.** polenta-aes67 hat eine CI auf GitHub Actions: GCC, Clang, GCC mit ASan/UBSan und ein Cross-Build für armhf in Debian trixie mit Tests unter `qemu-arm`, Warnungen als Fehler. Lokal an einem frischen Klon geprüft, auf GitHub alle vier Jobs grün, unter einer Minute. Ein Tag `vX.Y.Z` startet den Release-Workflow: CI, Prüfung gegen die Version in `CMakeLists.txt`, Notizen aus `CHANGELOG.md`. Erstes Release: Polenta 0.1.0 (`ef308dc`). Stolperstein: Der Token von `gh` brauchte das Recht `workflow`, sonst lehnt GitHub Pushes unter `.github/workflows/` ab.

**Image 0.4.0.** Rezept `polenta-aes67` mit `SRCREV` des Releases und `PV = "0.1.0"`, dazu `sysctl-conf`. Update in 15 s hochgeladen, startet auf Seite A. Auf dem Board:

- `/etc/rc5.d/S00sysctl` vor `S01networking`; `force_igmp_version` = 2, `/proc/net/igmp` zeigt für `eth0` `V2`.
- Start beim Booten: spielt, 10 Pakete verloren und 1 Underrun in den ersten Sekunden, danach keine. Der Step von `phc2sys` lag diesmal vor dem Fund der SAP-Ankündigung, fiel also nicht in die Wiedergabe.
- `restart` mehrfach: kein Abriss mehr; die Wartezeit bis zur nächsten SAP-Ankündigung (bis 30 s) bestimmt, wann die Wiedergabe beginnt. Längster Lauf 45 s, 0 verloren.
- Systemuhr um 30 s vorgestellt, `phc2sys` stellt zurück: 2 Steps erkannt, 0 Resyncs, 0 Stille, 0 verloren.

**Kaltstart mit 0.4.0**, neues Netzteil 5 V / 2 A an der Hohlbuchse: PHY und Netz sofort da, kein VBUS-Fehler in `dmesg`, IGMP `V2`. `rtp-play` spielt ohne Anmeldung, nach 83 s: 34 Pakete verloren (alle am Anfang), 0 verspätet, 0 Stille, 0 Underruns, kein Resync. `ptp4l` wurde nach 26 s SLAVE, `phc2sys` stellte die Uhr gleich danach; die SAP-Ankündigung des AVIO kam erst später. Der Step fiel also wieder vor die Wiedergabe. Ob er in die Wiedergabe fällt, hängt davon ab, wann der AVIO ankündigt (alle 30 s), und lässt sich beim Kaltstart nicht steuern. Der Fall selbst ist mit `date -s` nachgestellt, in beide Richtungen (siehe oben).

### Dienst für rtp-tx, Verluste beim Start, Polenta 0.1.1 (Image 0.5.0)

**Gemeinsame Dienste.** Das Rezept `rtp-play-service` heißt jetzt `polenta-services` und baut drei Pakete: `polenta-services` mit `/usr/libexec/polenta-service` (Neustart, FIFO, Statusdatei, Syslog; vorher `rtp-play-service`) und `/usr/libexec/polenta-init` (`start`, `stop`, `restart`, `status`), dazu `rtp-play-service` und `rtp-tx-service` mit Init-Skript (fünf Zeilen), Startskript (Einstellungen → Optionen, dann `exec polenta-service NAME BIN ...`) und `/etc/default/NAME`. `exec` behält die PID aus der PID-Datei. `rtp-tx` startet als S41, stoppt als K14, ist aber abgeschaltet (`RTP_TX_ENABLED=no`); Voreinstellungen: `BBB rtp-tx`, 239.69.100.1, 2 Kanäle, L24, 1 ms, 48 kHz, FIFO 60.

Tests mit 0.5.0:

- `rtp-tx` aus: `start` meldet `disabled (set RTP_TX_ENABLED=yes in /data/rtp-tx.conf)`.
- Eingeschaltet: sendet, Statuszeile `[  40 s] pkts 39999 wake ... tx ...`. `rtp-play` lief weiter, beim Start des Senders 28 stille Frames (0,6 ms), danach keine.
- `stop` 0,08 s mit Zusammenfassung im Syslog, keine Reste in `/var/run`; `restart` läuft; `kill -9` → nach 5 s neu gestartet (`ended with 137`).
- Neustart mit eingeschaltetem Sender: beide starten. `rtp-tx` scheiterte zweimal mit `eth0: Cannot assign requested address` (bei S41 ist DHCP noch nicht fertig), nach 10 s sendete es. `rtp-play` 0 Verluste.

**Verluste beim Start.** Bisher 19, 10, 34 Pakete pro Boot, von Hand gestartet 0. Drei Neustarts mit Blick auf `/proc/net/snmp`:

| Boot | `lost` | `RcvbufErrors` |
| --- | --- | --- |
| 1 | 7 | 7 |
| 2 | 25 | 25 |
| 3 | 24 | 24 |

Also Überlauf des Socket-Puffers, nicht Netz oder IGMP. Ein Messskript als S39 (vorübergehend, danach entfernt) schrieb alle 0,2 s Laufzeit, `RcvbufErrors` und Statuszeile: 8 Verluste zwischen 36,84 und 37,22 s, vor der ersten Statuszeile, die mit `pkts 1081` 81 Pakete Rückstau zeigte. Ursache: `rtp-play` trat der Gruppe bei und öffnete danach ALSA und PHC, rief `mlockall` auf und setzte die Priorität. Beim Booten (kalter Seiten-Cache, Last) dauert das länger, als `rmem_default` (180 224 Byte, etwa 80 Pakete) reicht.

Korrektur: Beitritt zur Gruppe direkt vor der Hauptschleife. Drei Boots mit dem Programm aus `/data`, einer mit 0.5.0: jeweils 0 verloren, 0 `RcvbufErrors`. Zweimal fiel dabei der Step von `phc2sys` in die Wiedergabe, beide erkannt, ohne Resync.

**Polenta 0.1.1.** `fix(rtp-play): join the multicast group after the slow setup steps`, `ci: update actions/checkout to v7` (v4 lief auf Node.js 20; v5 bis v7 ändern sonst nur `pull_request_target` und `workflow_run`), `chore(release): 0.1.1`. CI grün, Release über den Tag `v0.1.1`. Das Rezept baut `57fa503`, `PV = "0.1.1"`; das Submodul steht auf demselben Commit.

Die README des Labors hat jetzt einen kurzen Weg vom Klon zum Image (bitbake-setup, zwei Layer klonen, zwei Symlinks, Fragmente, `add-layer`, `require`).
