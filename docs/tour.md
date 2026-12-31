# Tour durch Konfiguration und Code

Diese Tour führt an die Stellen im Repository, an denen das System entsteht. Sie folgt zwei Wegen:

1. **Konfiguration:** vom Yocto-Layer bis zum Dienst, der auf dem Board läuft.
2. **Code:** von einem RTP-Paket am Socket bis zum Sample am DAC, am Beispiel von `rtp-play`. Zwei Abzweige führen durch `rtp-tx` und `rtp-rx`.

Das *Warum* steht im Handbuch (`docs/handbuch/handbuch.pdf`), die Messungen stehen im Laborbuch (`docs/aes67.md`). Die Tour zeigt das *Wo*. Jede Station nennt Datei und Zeilen. Die Links öffnen in VS Code die Datei an der richtigen Zeile, wenn man sie mit Strg+Klick anklickt oder in der Markdown-Vorschau anklickt.

Stand der Zeilennummern: 30.12.2026, Commit 6ebaf74. Ändert sich der Code, helfen die Namen der Funktionen beim Suchen.

---

## Weg 1: Konfiguration

### 1.1 Eigene Einstellungen des Builds

[conf/local.inc](../conf/local.inc#L1)

Die einzige Datei des Builds, die unter Versionskontrolle steht. `local.conf` im Build-Verzeichnis (`~/bitbake-builds/poky-wrynose/build/conf/`) bindet sie nur ein.

- [Zeilen 1–3](../conf/local.inc#L1): parallele Aufgaben, Dropbear und `gdbserver` nur für `bbb-image`.
- [Zeile 7](../conf/local.inc#L7): der RT-Kernel. Ohne diese Zeile baut Yocto wieder den Standard-Kernel, die Fragmente gelten für beide.

Maschine und Distribution kommen nicht von hier, sondern als Fragmente von `bitbake-setup` (Handbuch, Abschnitt 5.2).

### 1.2 Die beiden eigenen Layer

- [meta-bbb/conf/layer.conf](../meta-bbb/conf/layer.conf#L12): hängt von OE-Core und `meta-oe` ab ([Zeile 12](../meta-bbb/conf/layer.conf#L12)), passt zu Wrynose ([Zeile 13](../meta-bbb/conf/layer.conf#L13)). [Zeile 16](../meta-bbb/conf/layer.conf#L16) setzt `BBB_VERSION`, die im Image unter `/etc/bbb-version` landet und im Update steht.
- [meta-bbb-swupdate/conf/layer.conf](../meta-bbb-swupdate/conf/layer.conf#L12): hängt zusätzlich von `meta-bbb` und `meta-swupdate` ab. [Zeile 16](../meta-bbb-swupdate/conf/layer.conf#L16): `HW_REVISION`, gegen die SWUpdate jedes Update prüft.

Faustregel: `meta-bbb` beschreibt, was auf dem Board läuft. `meta-bbb-swupdate` beschreibt, wie es dorthin kommt und wie es startet.

### 1.3 Der Kernel

- [linux-yocto-rt_%.bbappend](../meta-bbb/recipes-kernel/linux/linux-yocto-rt_%25.bbappend#L4): [Zeilen 4–5](../meta-bbb/recipes-kernel/linux/linux-yocto-rt_%25.bbappend#L4) erlauben den BeagleBone für den RT-Kernel. OE-Core lässt dort nur qemu zu. [Zeile 8](../meta-bbb/recipes-kernel/linux/linux-yocto-rt_%25.bbappend#L8) hängt die drei Fragmente an.
- [linux-yocto_%.bbappend](../meta-bbb/recipes-kernel/linux/linux-yocto_%25.bbappend#L1): dieselben Fragmente für den Kernel ohne RT, damit der Rückweg offen bleibt.
- Die Fragmente:
  - [cpts.cfg](../meta-bbb/recipes-kernel/linux/files/cpts.cfg#L1): PHC und Hardware-Zeitstempel für PTP.
  - [mqprio.cfg](../meta-bbb/recipes-kernel/linux/files/mqprio.cfg#L3): eigene TX-Queues.
  - [usb-audio.cfg](../meta-bbb/recipes-kernel/linux/files/usb-audio.cfg#L2): Treiber für den UCA202, als Modul.

### 1.4 Das Image

- [bbb-image.bb](../meta-bbb/recipes-core/images/bbb-image.bb#L2): baut auf `core-image-minimal` auf ([Zeile 2](../meta-bbb/recipes-core/images/bbb-image.bb#L2)). [Zeile 4](../meta-bbb/recipes-core/images/bbb-image.bb#L4) ist die Liste der eigenen Pakete. Dort steht auch `kernel-module-snd-usb-audio`, weil `core-image-minimal` von sich aus keine Module installiert. [Zeilen 6–9](../meta-bbb/recipes-core/images/bbb-image.bb#L6) schreiben `/etc/bbb-version`.
- [bbb-image.bbappend](../meta-bbb-swupdate/recipes-core/images/bbb-image.bbappend#L1) in `meta-bbb-swupdate` ergänzt das Image um alles für Updates:
  - [Zeile 1](../meta-bbb-swupdate/recipes-core/images/bbb-image.bbappend#L1): die Pakete für SWUpdate.
  - [Zeile 3](../meta-bbb-swupdate/recipes-core/images/bbb-image.bbappend#L3): das Partitionslayout.
  - [Zeilen 5–9](../meta-bbb-swupdate/recipes-core/images/bbb-image.bbappend#L5): die Einhängepunkte `/uboot` und `/data`.
  - [Zeile 22](../meta-bbb-swupdate/recipes-core/images/bbb-image.bbappend#L22): die Dateien für die Partition `boot`, darunter das Update-System.
  - [Zeilen 29–31](../meta-bbb-swupdate/recipes-core/images/bbb-image.bbappend#L29): Das Root-Dateisystem ist immer 256 MiB groß; der Bau bricht ab, wenn es nicht mehr passt.
  - Nebenbei: [Zeilen 11–20](../meta-bbb-swupdate/recipes-core/images/bbb-image.bbappend#L11) bauen auf Wunsch ein absichtlich kaputtes Image, um den Rückfall zu testen.

### 1.5 Die Partitionen

[bbb-image.wks](../meta-bbb-swupdate/files/wic/bbb-image.wks#L9): vier Zeilen, vier Partitionen ([Zeilen 9–12](../meta-bbb-swupdate/files/wic/bbb-image.wks#L9)). Keine hat den Einhängepunkt `/`, denn welche Seite läuft, entscheidet erst das Bootskript. Die Kommentare oben erklären das.

### 1.6 PTP: Rezept, Konfiguration, Dienste

- [linuxptp_%.bbappend](../meta-bbb/recipes-connectivity/linuxptp/linuxptp_%25.bbappend#L2) ergänzt das Rezept aus `meta-oe`:
  - [Zeile 2](../meta-bbb/recipes-connectivity/linuxptp/linuxptp_%25.bbappend#L2): eigene Konfiguration und zwei Init-Skripte.
  - [Zeilen 8–10](../meta-bbb/recipes-connectivity/linuxptp/linuxptp_%25.bbappend#L8): ein eigenes Paket für das Skript von `phc2sys`.
  - [Zeilen 13–17](../meta-bbb/recipes-connectivity/linuxptp/linuxptp_%25.bbappend#L13): die Startreihenfolge, `ptp4l` bei S20 und `phc2sys` bei S30.
- [ptp4l.conf](../meta-bbb/recipes-connectivity/linuxptp/files/ptp4l.conf#L2): sieben Einstellungen. Die wichtigste ist `step_threshold 0.01` in [Zeile 11](../meta-bbb/recipes-connectivity/linuxptp/files/ptp4l.conf#L11), mit Begründung darüber.
- [Init-Skript ptp4l](../meta-bbb/recipes-connectivity/linuxptp/files/ptp4l#L8): [Zeile 21](../meta-bbb/recipes-connectivity/linuxptp/files/ptp4l#L21) startet den Dienst im Hintergrund mit PID-Datei. `set_prio` in [Zeilen 9–17](../meta-bbb/recipes-connectivity/linuxptp/files/ptp4l#L9) wartet auf die PID-Datei und setzt dann FIFO 40.
- [Init-Skript phc2sys](../meta-bbb/recipes-connectivity/linuxptp/files/phc2sys#L19): [Zeile 25](../meta-bbb/recipes-connectivity/linuxptp/files/phc2sys#L25) enthält alle Optionen. Der Kommentar in [Zeilen 19–24](../meta-bbb/recipes-connectivity/linuxptp/files/phc2sys#L19) erklärt den Versatz von 10⁹ s.

### 1.7 TX-Queues

- [eth-queues.bb](../meta-bbb/recipes-connectivity/eth-queues/eth-queues.bb#L10): startet bei S15, nach dem Netz und vor `ptp4l` ([Zeilen 10–12](../meta-bbb/recipes-connectivity/eth-queues/eth-queues.bb#L10)). [Zeile 14](../meta-bbb/recipes-connectivity/eth-queues/eth-queues.bb#L14) zieht `ethtool` und `tc` ins Image.
- [Skript eth-queues](../meta-bbb/recipes-connectivity/eth-queues/files/eth-queues#L1): Der Kopf in [Zeilen 1–16](../meta-bbb/recipes-connectivity/eth-queues/files/eth-queues#L1) fasst den Fund aus Kapitel 4 zusammen. [Zeile 19](../meta-bbb/recipes-connectivity/eth-queues/files/eth-queues#L19) ist die Tabelle von der Socket-Priorität zur Klasse. Die eigentliche Arbeit machen zwei Befehle in [Zeilen 23–25](../meta-bbb/recipes-connectivity/eth-queues/files/eth-queues#L23).

### 1.8 Prioritäten der Interrupt-Threads

- [irq-prio.bb](../meta-bbb/recipes-core/irq-prio/irq-prio.bb#L10): startet bei S16 und braucht `chrt` ([Zeile 13](../meta-bbb/recipes-core/irq-prio/irq-prio.bb#L13)).
- [Skript irq-prio](../meta-bbb/recipes-core/irq-prio/files/irq-prio#L1): Der Kopf erklärt beide Funde, USB-Host und USB-DMA. `set_irq_prio` in [Zeilen 19–25](../meta-bbb/recipes-core/irq-prio/files/irq-prio#L19) sucht die Threads über ihren Namen in `/proc/*/comm`. Mit `status` zeigt das Skript auf dem Board die Prioritäten aller Interrupt-Threads.

### 1.9 Start und Update

- [u-boot_%.bbappend](../meta-bbb-swupdate/recipes-bsp/u-boot/u-boot_%25.bbappend#L2): bringt das Bootskript, die Lage der Umgebung und zwei Optionen für U-Boot mit.
- [boot.cmd](../meta-bbb-swupdate/recipes-bsp/u-boot/files/boot.cmd#L1) ist das Herz des A/B-Starts:
  - [Zeilen 4–14](../meta-bbb-swupdate/recipes-bsp/u-boot/files/boot.cmd#L4): Standardwerte für `rootpart`, `ab_limit` und `ab_count`.
  - [Zeilen 18–30](../meta-bbb-swupdate/recipes-bsp/u-boot/files/boot.cmd#L18): die drei Auslöser für das Update-System.
  - [Zeilen 57–70](../meta-bbb-swupdate/recipes-bsp/u-boot/files/boot.cmd#L57): Zählen und Rückfall, solange `ustate = 1` ist.
  - [Zeilen 79–98](../meta-bbb-swupdate/recipes-bsp/u-boot/files/boot.cmd#L79): erst die aktive Seite laden, sonst die andere. [Zeile 96](../meta-bbb-swupdate/recipes-bsp/u-boot/files/boot.cmd#L96) ist die Kommandozeile des Kernels mit `panic=5` und dem Watchdog.
- [fw_env.config](../meta-bbb-swupdate/recipes-bsp/u-boot/files/fw_env.config#L1): Unter Linux liegt die U-Boot-Umgebung als Datei in `/uboot`.
- [update-image.bb](../meta-bbb-swupdate/recipes-core/images/update-image.bb#L7) und [sw-description](../meta-bbb-swupdate/recipes-core/images/files/sw-description#L38): Das Update enthält das Root-Dateisystem einmal und kennt drei Ziele, `factory` (beide Seiten), `root_a` und `root_b` ([Zeilen 38–82](../meta-bbb-swupdate/recipes-core/images/files/sw-description#L38)).
- Die Wahl der Seite: [30-ab-select](../meta-bbb-swupdate/recipes-support/swupdate-ab-select/files/30-ab-select#L1) ergänzt beim Start von SWUpdate `-e` um die freie Seite, die [updatepartdetect](../meta-bbb-swupdate/recipes-support/swupdate-ab-select/files/updatepartdetect) ermittelt. [updateallowed](../meta-bbb-swupdate/recipes-support/swupdate-ab-select/files/updateallowed#L3) lehnt ein Update ab, solange das vorige noch im Test ist.
- Die Bestätigung: [update-confirm](../meta-bbb-swupdate/recipes-extended/update-confirm/files/update-confirm#L5) läuft als letzter Dienst (S99). Bei `ustate = 1` führt es die Prüfungen aus und setzt `ustate` und `ab_count` auf 0.

### 1.10 Ergebnis auf dem Board

So fügt sich alles in `/etc/rc5.d` zusammen:

| Start | Dienst | kommt aus |
| --- | --- | --- |
| S10 | `dropbear` | `conf/local.inc` (Image-Feature) |
| S15 | `eth-queues` | `meta-bbb/recipes-connectivity/eth-queues` |
| S16 | `irq-prio` | `meta-bbb/recipes-core/irq-prio` |
| S20 | `ptp4l` (FIFO 40) | `meta-bbb/recipes-connectivity/linuxptp` |
| S30 | `phc2sys` (FIFO 40) | ebenda, Paket `linuxptp-phc2sys-init` |
| S70 | `swupdate` | `meta-swupdate`, Auswahl der Seite aus `meta-bbb-swupdate` |
| S99 | `update-confirm` | `meta-bbb-swupdate/recipes-extended/update-confirm` |

Die eigenen Programme startet noch kein Dienst. Sie liegen unter `/data` und kommen in Schritt 7 als Rezept ins Image.

---

## Weg 2: Code, vom Paket bis zum DAC

Der Weg folgt `rtp-play` von oben nach unten durch [apps/rtp-play/main.cpp](../aes67/apps/rtp-play/main.cpp#L1). An jeder Station geht es in die Plattform (`platform/linux/`) oder den Kern (`core/`) und wieder zurück.

### 2.1 Die Idee in 20 Zeilen

[main.cpp, Zeilen 1–21](../aes67/apps/rtp-play/main.cpp#L1): Der Kopfkommentar enthält das ganze Verfahren, also Ziel, Verzögerung, Drift, Regler und Resync. Es lohnt sich, ihn zuerst zu lesen.

Darunter stehen die Konstanten ([Zeilen 52–71](../aes67/apps/rtp-play/main.cpp#L52)), jede mit dem Grund für ihren Wert. Zwei davon stammen aus Störungen: `kControlErrorLimit` und `kAheadPeriods`.

### 2.2 Welcher Strom?

- [main.cpp, Zeilen 171–184](../aes67/apps/rtp-play/main.cpp#L171): Das SDP kommt aus einer Datei (`-f`) oder aus SAP (`-n`).
- In der Plattform: [SapListener::open](../aes67/platform/linux/src/stream_source.cpp#L11) tritt der Gruppe `239.255.255.255:9875` bei. [sdp_from_sap](../aes67/platform/linux/src/stream_source.cpp#L45) wartet auf die erste passende Ankündigung, [SapListener::poll](../aes67/platform/linux/src/stream_source.cpp#L16) gibt jedes Paket an `parse_sap()` und das Verzeichnis im Kern.
- Der Parser im Kern: [parse_sdp](../aes67/core/src/sdp.cpp#L198) füllt die Struktur [Sdp](../aes67/core/include/aes67/sdp.hpp#L36).
- Achtung: `sap` bleibt bis zum Ende von `main()` offen. Das ist die Abhilfe gegen den IGMP-Fehler des SG250 (Entscheidung E10).

### 2.3 Der Socket

[main.cpp, Zeilen 200–204](../aes67/apps/rtp-play/main.cpp#L200) ruft [MulticastReceiver::open](../aes67/platform/linux/src/udp.cpp#L34):

- [Zeile 61](../aes67/platform/linux/src/udp.cpp#L61): `SO_TIMESTAMPNS`, der Kernel stempelt jedes Paket beim Empfang (gegen die Systemuhr).
- [Zeile 63](../aes67/platform/linux/src/udp.cpp#L63): `SO_RXQ_OVFL`, Zähler für Pakete, die der Kernel wegen eines vollen Puffers verworfen hat.
- [Zeilen 69–74](../aes67/platform/linux/src/udp.cpp#L69): `bind()` an die Gruppenadresse, nicht an `INADDR_ANY`. So kommen nur Pakete dieser Gruppe an.
- [Zeilen 76–81](../aes67/platform/linux/src/udp.cpp#L76): `IP_ADD_MEMBERSHIP`, und der Kernel schickt den IGMP-Report.

### 2.4 Die Ausgabe öffnen

[main.cpp, Zeilen 210–221](../aes67/apps/rtp-play/main.cpp#L210) ruft [AlsaOutput::open](../aes67/platform/linux/src/alsa.cpp#L39) und [configure](../aes67/platform/linux/src/alsa.cpp#L57):

- Nicht blockierend: Die Hauptschleife wartet mit `poll()`, nicht in ALSA.
- [Zeile 65](../aes67/platform/linux/src/alsa.cpp#L65): `set_rate_resample(0)`. ALSA soll nicht selbst die Abtastrate wandeln, das macht der eigene Resampler.
- [Zeile 87](../aes67/platform/linux/src/alsa.cpp#L87): Die Wiedergabe startet erst, wenn der Puffer voll ist. Deshalb füllt `fill_silence()` ihn beim Start.

### 2.5 Die PTP-Zeit

- [main.cpp, Zeilen 223–236](../aes67/apps/rtp-play/main.cpp#L223): Der Versatz zwischen Systemuhr und PHC wird gemessen, danach einmal pro Sekunde.
- [Phc::offset_by_ioctl](../aes67/platform/linux/src/phc.cpp#L80): das Sandwich-Verfahren über `PTP_SYS_OFFSET_EXTENDED`. Von fünf Messungen gewinnt die mit dem kürzesten Fenster.
- [target_ts, Zeilen 263–269](../aes67/apps/rtp-play/main.cpp#L263): die zentrale Zeile der Wiedergabe. PTP-Zeit jetzt plus Verzögerung minus Latenz, umgerechnet in einen RTP-Zeitstempel mit [rtp_timestamp](../aes67/core/src/rtp_time.cpp#L14).

### 2.6 Echtzeit

[main.cpp, Zeilen 238–248](../aes67/apps/rtp-play/main.cpp#L238): Mit `-r 70` sperrt `rtp-play` seinen Speicher (`mlockall`) und läuft mit SCHED_FIFO. Das geschieht erst nach dem Öffnen von Socket, ALSA und PHC.

### 2.7 Puffer, Resampler, Regler

[main.cpp, Zeilen 250–258](../aes67/apps/rtp-play/main.cpp#L250):

- `PlayoutStorage` liegt statisch, der Puffer bekommt seinen Speicher vom Aufrufer ([playout.hpp, Zeile 80](../aes67/core/include/aes67/playout.hpp#L80)).
- `DriftController(T, 0,7, 500e-6)`: Zeitkonstante, Dämpfung und Grenze.

### 2.8 Anlauf

[main.cpp, Zeilen 271–298](../aes67/apps/rtp-play/main.cpp#L271): Der Kommentar erklärt die Anlaufphase. `begin_warmup` füllt ALSA mit Stille ([fill_silence](../aes67/platform/linux/src/alsa.cpp#L99)) und setzt die Zähler zurück. Dieselbe Funktion läuft nach jedem Underrun, Stillstand und Geräteverlust.

### 2.9 Die Hauptschleife

[main.cpp, Zeile 343](../aes67/apps/rtp-play/main.cpp#L343): `poll()` wartet höchstens 100 ms auf den Socket und auf die Deskriptoren von ALSA ([Zeilen 317–320](../aes67/apps/rtp-play/main.cpp#L317)). Danach kommen zwei Seiten, das Netz und die Ausgabe.

### 2.10 Seite des Netzes: vom Paket in den Puffer

[main.cpp, Zeilen 349–386](../aes67/apps/rtp-play/main.cpp#L349):

1. [MulticastReceiver::receive](../aes67/platform/linux/src/udp.cpp#L85) holt das Paket mit `recvmsg()` ([Zeile 104](../aes67/platform/linux/src/udp.cpp#L104)) und liest Zeitstempel und Verlustzähler aus den Kontrolldaten.
2. [parse_rtp](../aes67/core/src/rtp.cpp#L17) zerlegt den Kopf in ein [RtpPacket](../aes67/core/include/aes67/rtp.hpp#L10). `payload` zeigt dabei in `pkt`, nichts wird kopiert.
3. [l24_to_int32](../aes67/core/src/l24.cpp#L5) macht aus je 3 Byte einen vorzeichenrichtigen 32-Bit-Wert.
4. [Zeilen 368–374](../aes67/apps/rtp-play/main.cpp#L368): Es werden zwei Kanäle ausgewählt, ein Mono-Strom geht auf beide.
5. [PlayoutBuffer::write](../aes67/core/src/playout.cpp#L42) legt die Frames an die Stelle ihres Zeitstempels und meldet `Ok`, `Partial`, `Late` oder `TooEarly`.

### 2.11 Seite der Ausgabe: vom Puffer zum DAC

[main.cpp, Zeilen 388–483](../aes67/apps/rtp-play/main.cpp#L388), einmal pro Periode von 48 Frames:

1. [Zeilen 393–401](../aes67/apps/rtp-play/main.cpp#L393): Hat ALSA Platz für eine Periode? Ein negativer Wert ist ein Fehler, dann folgen Wiederherstellung und Anlauf.
2. [Zeilen 403–404](../aes67/apps/rtp-play/main.cpp#L403): [AlsaOutput::delay](../aes67/platform/linux/src/alsa.cpp#L140), also `snd_pcm_delay`.
3. [Zeile 405](../aes67/apps/rtp-play/main.cpp#L405): [input_needed](../aes67/core/src/resampler.cpp#L24) sagt, wie viele Eingangsframes der Resampler für 48 Ausgangsframes braucht, meist 48, manchmal 47 oder 49.
4. [Zeilen 407–408](../aes67/apps/rtp-play/main.cpp#L407): `err`, die Leseposition minus Ziel, abzüglich der Verzögerung des Resamplers ([lag](../aes67/core/src/resampler.cpp#L69)).
5. [Zeilen 409–433](../aes67/apps/rtp-play/main.cpp#L409): In der Anlaufphase springt die Leseposition aufs Ziel ([shift](../aes67/core/src/playout.cpp#L85)), bis die Verzögerung stabil ist und die nächste Periode vollständig im Puffer liegt ([valid_frames](../aes67/core/src/playout.cpp#L104)).
6. [Zeilen 436–455](../aes67/apps/rtp-play/main.cpp#L436): Resync bei mehr als 10 ms Fehler, oder wenn die Leseposition 10 Perioden lang den Daten voraus ist. Nur der Rest nach dem Sprung geht in den Regler.
7. [Zeile 465](../aes67/apps/rtp-play/main.cpp#L465): [PlayoutBuffer::read](../aes67/core/src/playout.cpp#L69) liest und leert. Leere Stellen liefern Nullen, also Stille.
8. [Zeile 466](../aes67/apps/rtp-play/main.cpp#L466): [Resampler::process](../aes67/core/src/resampler.cpp#L39) interpoliert mit einem Catmull-Rom-Spline über vier Frames ([Zeile 48](../aes67/core/src/resampler.cpp#L48)).
9. [Zeile 472](../aes67/apps/rtp-play/main.cpp#L472): [int32_to_s16](../aes67/core/src/l24.cpp#L36) kürzt auf 16 Bit, ohne Dither.
10. [Zeile 474](../aes67/apps/rtp-play/main.cpp#L474): `snd_pcm_writei`. Ab hier übernehmen ALSA, `snd-usb-audio` und der USB-Host, dessen Interrupt-Thread mit FIFO 80 die Pakete jede Millisekunde nachlegt.

### 2.12 Wenn etwas hakt

- [Zeilen 485–510](../aes67/apps/rtp-play/main.cpp#L485): Erkennung eines Stillstands (100 ms ohne geschriebene Periode) und die Bremse gegen Leerlauf mit hoher Priorität. Der Kommentar nennt den Watchdog.
- [Zeilen 328–341](../aes67/apps/rtp-play/main.cpp#L328) und [511–527](../aes67/apps/rtp-play/main.cpp#L511): Das Gerät ist weg. Es wird geschlossen und jede Sekunde neu geöffnet, dann folgt der Anlauf.
- In der Plattform: [recover](../aes67/platform/linux/src/alsa.cpp#L114) und [restart](../aes67/platform/linux/src/alsa.cpp#L122).

### 2.13 Einmal pro Sekunde: der Regler

[main.cpp, Zeilen 529–559](../aes67/apps/rtp-play/main.cpp#L529):

- Den Versatz zur PHC neu messen.
- [Zeilen 533–541](../aes67/apps/rtp-play/main.cpp#L533): Nur ungestörte Sekunden gehen in den Regler, mit `err` begrenzt auf ±0,5 ms.
- [DriftController::update](../aes67/core/src/resampler.cpp#L82): PI-Regler mit Anti-Windup ([Zeile 85](../aes67/core/src/resampler.cpp#L85)). Das Modell dahinter steht im Kommentar in [resampler.hpp, Zeilen 51–56](../aes67/core/include/aes67/resampler.hpp#L51).
- Die Statuszeile, die im Lauf über Nacht im Log steht.

### 2.14 Der Abspielpuffer im Detail

[core/src/playout.cpp](../aes67/core/src/playout.cpp#L12):

- [Konstruktor, Zeile 16](../aes67/core/src/playout.cpp#L16): rundet die Kapazität auf eine Zweierpotenz ab. Das ist die Lehre aus dem Fehler beim Überlauf des Zeitstempels.
- [index(), playout.hpp Zeile 66](../aes67/core/include/aes67/playout.hpp#L66): Zeitstempel modulo Kapazität, als Bitmaske.
- [write](../aes67/core/src/playout.cpp#L42), [read](../aes67/core/src/playout.cpp#L69), [shift](../aes67/core/src/playout.cpp#L85): je knapp 20 Zeilen. Beim Zurückspringen räumt `shift()` die Plätze auf, die noch Daten vom anderen Ende des Fensters enthalten.

### 2.15 Zeitrechnung im Kern

[core/src/rtp_time.cpp](../aes67/core/src/rtp_time.cpp#L5):

- [samples_since_epoch](../aes67/core/src/rtp_time.cpp#L5) rundet ab, [sample_time](../aes67/core/src/rtp_time.cpp#L20) rundet auf. So passen beide zueinander.
- [rtp_timestamp](../aes67/core/src/rtp_time.cpp#L14): Modulo 2³² ergibt sich von selbst aus dem Überlauf von `uint32_t`.

---

## Abzweig A: rtp-tx, vom Sinus auf die Leitung

[apps/rtp-tx/main.cpp](../aes67/apps/rtp-tx/main.cpp#L1)

1. [Kopfkommentar, Zeilen 1–14](../aes67/apps/rtp-tx/main.cpp#L1): Sendezeit, Zeitstempel und Schlaf in Kurzform.
2. [Zeilen 55 und 58](../aes67/apps/rtp-tx/main.cpp#L55): DSCP 34 und Socket-Priorität 5.
3. [monotonic_for_realtime, Zeilen 115–131](../aes67/apps/rtp-tx/main.cpp#L115): rechnet eine Zeit der Systemuhr auf MONOTONIC um. Die Lesung von MONOTONIC liegt zwischen zwei Lesungen der Systemuhr. Liegen diese mehr als 5 µs auseinander, wird neu gelesen.
4. [StepDetector, Zeilen 133–164](../aes67/apps/rtp-tx/main.cpp#L133): der `timerfd`, der nie abläuft und nur Steps meldet.
5. [MulticastSender::open](../aes67/platform/linux/src/udp.cpp#L159) setzt `IP_TOS` ([Zeilen 186–188](../aes67/platform/linux/src/udp.cpp#L186)), danach setzt [set_priority](../aes67/platform/linux/src/udp.cpp#L205) `SO_PRIORITY`. Die Reihenfolge ist wichtig, siehe [main.cpp, Zeilen 427–428](../aes67/apps/rtp-tx/main.cpp#L427).
6. [Zeile 452](../aes67/apps/rtp-tx/main.cpp#L452): Timer-Spielraum 1 ns statt 50 µs.
7. Die Hauptschleife ab [Zeile 514](../aes67/apps/rtp-tx/main.cpp#L514):
   - [Zeile 515](../aes67/apps/rtp-tx/main.cpp#L515): Sollzeit = Zeit von Sample _n_ + 48 plus Versatz.
   - [Zeilen 519–526](../aes67/apps/rtp-tx/main.cpp#L519): Plausibilität, sonst Resync ([resync, Zeile 478](../aes67/apps/rtp-tx/main.cpp#L478)).
   - [Zeilen 530–543](../aes67/apps/rtp-tx/main.cpp#L530): `clock_nanosleep` auf MONOTONIC.
   - [Zeilen 544–547](../aes67/apps/rtp-tx/main.cpp#L544): Step erkannt?
   - [Zeilen 550–561](../aes67/apps/rtp-tx/main.cpp#L550): Sinus, Kopf ([write_rtp_header](../aes67/core/src/rtp.cpp#L63)), L24, `send()`.
   - [Zeilen 573–582](../aes67/apps/rtp-tx/main.cpp#L573): Sendezeitstempel aus der Fehler-Queue ([read_tx_timestamp](../aes67/platform/linux/src/udp.cpp#L217)). Bei `-T` hält [Zeile 581](../aes67/apps/rtp-tx/main.cpp#L581) den Trace an ([TraceStopper](../aes67/apps/rtp-tx/main.cpp#L168)).
   - [Zeile 590](../aes67/apps/rtp-tx/main.cpp#L590): Wechselt der Grandmaster, steigt die Version im SDP, und es geht eine neue Ankündigung hinaus.

## Abzweig B: rtp-rx, empfangen und vermessen

[apps/rtp-rx/main.cpp](../aes67/apps/rtp-rx/main.cpp#L1)

- [Zeile 45](../aes67/apps/rtp-rx/main.cpp#L45): 500 ms Stille, dann gilt eine neue SSRC.
- [Zeile 248](../aes67/apps/rtp-rx/main.cpp#L248): die Statistik nach RFC 3550, [RtpStats](../aes67/core/include/aes67/rtp_stats.hpp#L1) im Kern.
- [Zeilen 275–291](../aes67/apps/rtp-rx/main.cpp#L275): Pakete einer fremden SSRC werden verworfen; erst nach 500 ms Stille der alten folgt der Wechsel auf die neue.
- [Zeilen 302–305](../aes67/apps/rtp-rx/main.cpp#L302): Status jedes Pakets und Paketalter ([rtp_age_ns](../aes67/core/src/rtp_time.cpp#L40)).

---

## Bauen und Testen

- [CMakeLists.txt, Zeilen 8–10](../aes67/CMakeLists.txt#L8): Ohne geladenes SDK bricht das Preset `bbb` ab, statt still für den PC zu bauen. [Zeile 23](../aes67/CMakeLists.txt#L23): Warnungen für alles.
- [core/CMakeLists.txt, Zeile 18](../aes67/core/CMakeLists.txt#L18): `-fno-exceptions -fno-rtti` nur für den Kern.
- [CMakePresets.json](../aes67/CMakePresets.json#L5): `native`, `bbb`, `bbb-debug`.
- Tests: [tests/check.hpp](../aes67/tests/check.hpp#L1) statt eines Frameworks, [tests/pcapng.hpp](../aes67/tests/pcapng.hpp#L1) liest die Mitschnitte. Ein guter Einstieg ist [test_playout.cpp](../aes67/tests/test_playout.cpp#L1), er liest sich wie eine Beschreibung des Puffers.

```
cd aes67
cmake --preset native && cmake --build --preset native && ctest --preset native
```
