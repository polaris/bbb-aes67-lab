#import "../vorlage.typ": *

= Plattform <kap-plattform>

Dieses Kapitel beschreibt, worauf der Stack läuft und wie er dorthin kommt: Yocto baut Kernel und Image, SWUpdate spielt es auf eine von zwei Systempartitionen, U-Boot startet die richtige, und der eigene Code kommt über das SDK auf das Board. Die Schritte zum Nachbauen stehen in `docs/anleitung.md`, hier geht es um den Aufbau und die Gründe.

== Zwei Wege aufs Board

#figure(
  diagram(
    spacing: (10mm, 7mm),
    node-stroke: 0.7pt,
    node-inset: 5pt,
    node-corner-radius: 2pt,
    node-shape: rect,
    edge-stroke: 0.9pt,
    label-size: 8pt,
    node((0, 0), align(center)[*Repository* \ #klein[`meta-bbb`, `meta-bbb-swupdate`, \ `conf/local.inc`]], name: <repo>, width: 36mm),
    node((1, 0), align(center)[*bitbake* \ #klein[Yocto 6.0]], name: <bb>, width: 22mm),
    node((2, 0), align(center)[`update-image.swu` \ #klein[Root-Dateisystem]], name: <swu>, width: 30mm),
    node((3, 0), align(center)[*SWUpdate* \ #klein[HTTP, Port 8080]], name: <swupd>, width: 26mm, fill: hell(farbe.rtp)),
    node((3, 1.1), align(center)[freie Seite \ A oder B], name: <side>, width: 26mm, fill: hell(farbe.rtp)),
    node((0, 2.2), align(center)[*Code* \ #klein[`polenta-aes67`, \ Submodul `aes67/`]], name: <code>, width: 36mm),
    node((1, 2.2), align(center)[*SDK* \ #klein[CMake]], name: <sdk>, width: 22mm),
    node((2, 2.2), align(center)[Programme \ #klein[ARM]], name: <bin>, width: 30mm),
    node((3, 2.2), align(center)[`/data` \ #klein[eMMC]], name: <data>, width: 26mm, fill: hell(farbe.rtp)),
    edge(<repo>, <bb>, "-|>"),
    edge(<bb>, <swu>, "-|>"),
    edge(<swu>, <swupd>, "-|>", [`curl`]),
    edge(<swupd>, <side>, "-|>", [schreibt, \ Neustart]),
    edge(<code>, <sdk>, "-|>"),
    edge(<sdk>, <bin>, "-|>"),
    edge(<bin>, <data>, "-|>", [`scp`]),
    edge(<bb>, <sdk>, "--", [`populate_sdk`], label-side: right),
    edge(<code>, <bb>, "-|>", [Rezept, \ fester Commit], label-side: left, bend: 25deg),
  ),
  caption: [Zwei Wege aufs Board. Oben das Image: Kernel, Systemdateien, Dienste und seit Schritt 7 auch der Stack, den das Rezept per Git holt. Unten der eigene Code während der Entwicklung.],
) <abb-wege>

Das *Image* enthält Kernel, Systemdateien und Dienste. Es ändert sich selten und kommt als Update-Datei über SWUpdate aufs Board (@abb-wege). Der *eigene Code* ändert sich oft. Während der Entwicklung übersetzt ihn das SDK, und `scp` kopiert ihn nach `/data`. Diese Partition überlebt jedes Update. Einen festen Stand des Stacks bringt das Rezept `polenta-aes67` ins Image, nach `/usr/bin` (@kap-plattform-rezept).

#entscheidung(
  [Eigene Programme vorerst unter `/data`],
  lage: [Der Stack entsteht schrittweise und ändert sich oft. Ein neues Image dauert Minuten und startet das Board neu.],
  optionen: [Jede Änderung als Rezept ins Image bauen; Programme mit dem SDK bauen und nach `/data` kopieren.],
  wahl: [SDK und `/data`, solange der Stack wächst. Seit Schritt 7 kommt zusätzlich ein fester Stand als Rezept ins Image; `/data` bleibt der Weg zum Ausprobieren.],
  beleg: [Ein Durchlauf aus Bauen, Kopieren und Starten dauert Sekunden. `/data` überlebt den Wechsel zwischen A und B.],
)

== Yocto: Layer und Einstellungen

Gebaut wird mit Yocto 6.0 („Wrynose“). `bitbake-setup` hat den Build unter `~/bitbake-builds/poky-wrynose` angelegt (Anleitung, Abschnitt 3). Die eigenen Layer liegen im Repository und sind dort per symbolischem Link eingebunden.

#figure(
  table(
    columns: (auto, 1fr),
    table.header[Layer][Inhalt],
    [`openembedded-core/meta`], [Grundlage: Kernel-Rezepte, Images, Werkzeuge.],
    [`meta-yocto-bsp`], [Die Maschine `beaglebone-yocto`.],
    [`meta-poky`], [Die Distribution Poky.],
    [`meta-oe`], [Zusätzliche Pakete, darunter `linuxptp`.],
    [`meta-swupdate`], [SWUpdate.],
    [`meta-bbb`], [Eigener Layer: Kernel (RT, Fragmente), Image `bbb-image`, PTP-Dienste, `eth-queues`, `irq-prio`, der Stack `polenta-aes67`.],
    [`meta-bbb-swupdate`], [Eigener Layer: A/B-Partitionen, Bootskript, Update-Image, Bestätigung, Update-System vom USB-Stick.],
  ),
  caption: [Die Layer des Builds.],
)

Die Maschine und einige Grundeinstellungen kommen als Konfigurations-Fragmente, seit Yocto 6.0 der Ersatz für viele Zeilen in `local.conf`: `distro/poky`, `machine/beaglebone-yocto`, `core/yocto/root-login-with-empty-password` und `core/yocto/sstate-mirror-cdn`. Eigene Einstellungen stehen unter Versionskontrolle in `conf/local.inc`, die `local.conf` bindet sie nur ein:

```
BB_NUMBER_THREADS = "8"
PARALLEL_MAKE = "-j 8"
EXTRA_IMAGE_FEATURES:append:pn-bbb-image = " ssh-server-dropbear tools-debug"
PREFERRED_PROVIDER_virtual/kernel = "linux-yocto-rt"
```

#merke[`root-login-with-empty-password` ist bequem im Labor, aber nichts für ein Gerät im Netz. Spätestens vor einer Veröffentlichung muss das anders werden.]

== Der Kernel

Der Kernel ist Linux 6.18 mit PREEMPT_RT. Für 32-Bit-ARM ist RT in Linux 6.18 noch nicht freigegeben. `linux-yocto-rt` aus OE-Core baut aber einen Branch, in dem der Patch „ARM: Allow to enable RT“ steckt. Das Rezept erlaubt nur qemu-Maschinen. Ein `bbappend` in `meta-bbb` schaltet den BeagleBone frei:

```
COMPATIBLE_MACHINE:beaglebone-yocto = "beaglebone-yocto"
KMACHINE:beaglebone-yocto ?= "beaglebone"
SRC_URI += "file://cpts.cfg file://mqprio.cfg file://usb-audio.cfg"
```

Drei Fragmente ergänzen die Konfiguration. Beide Kernel-Rezepte binden sie ein, also auch der Kernel ohne RT, falls man zurück will:

#figure(
  table(
    columns: (auto, auto, 1fr),
    table.header[Fragment][Option][Wofür],
    [`cpts.cfg`], [`CONFIG_PTP_1588_CLOCK`, `CONFIG_TI_CPTS`], [Hardware-Uhr und Zeitstempel für PTP (Kapitel 3).],
    [`mqprio.cfg`], [`CONFIG_NET_SCH_MQPRIO`], [Eigene TX-Queues für PTP und RTP (Kapitel 4).],
    [`usb-audio.cfg`], [`CONFIG_SND_USB_AUDIO=m`], [Treiber für den UCA202.],
  ),
  caption: [Kernel-Fragmente in `meta-bbb/recipes-kernel/linux/files/`.],
)

Die Kommandozeile setzt das Bootskript: `console=ttyS0,115200 panic=5 omap_wdt.early_enable=1 root=PARTUUID=…`. `panic=5` startet nach einer Kernel-Panic nach 5 s neu, statt für immer zu warten. `omap_wdt.early_enable=1` lässt den Watchdog laufen, den U-Boot gestartet hat. Bekommt er 60 s lang kein Lebenszeichen, setzt er das Board zurück. Das ist einmal passiert, als `rtp-play` mit hoher Priorität im Kreis lief (Kapitel zur Wiedergabe).

== Das Image

`bbb-image` baut auf `core-image-minimal` auf. Dazu kommen:

#figure(
  table(
    columns: (1.1fr, 1fr),
    table.header[Paket][Wofür],
    [`ethtool`, `iproute2-tc`], [Netzwerk: Kanäle, Zeitstempel, `mqprio`.],
    [`linuxptp`, `linuxptp-phc2sys-init`], [PTP mit Konfiguration und beiden Diensten.],
    [`util-linux-chrt`], [Echtzeitprioritäten in den Init-Skripten, BusyBox hat kein `chrt`.],
    [`eth-queues`, `irq-prio`], [Eigene Init-Skripte: TX-Queues, Prioritäten der Interrupt-Threads.],
    [`alsa-utils`, `kernel-module-snd-usb-audio`], [Audio über USB.],
    [`polenta-aes67`], [Der Stack: `sap-list`, `rtp-rx`, `rtp-play`, `rtp-tx`, `clock-info` in `/usr/bin` (@kap-plattform-rezept).],
    [`rtp-play-service`, `rtp-tx-service`], [Dienste für `rtp-play` (startet beim Booten) und `rtp-tx` (abgeschaltet), aus dem Rezept `polenta-services` (@kap-plattform-dienst).],
    [`sysctl-conf`], [Kernel-Einstellungen aus `/etc/sysctl.conf` beim Booten, derzeit IGMP in Version 2 (@kap-plattform-sysctl).],
    [`swupdate`, `swupdate-www`, `u-boot-env`, `libubootenv-bin`, `hwrevision`, `swupdate-ab-select`, `update-confirm`], [Updates (aus `meta-bbb-swupdate`).],
    [`ssh-server-dropbear`, `tools-debug`], [Zugang und `gdbserver` (aus `local.inc`).],
  ),
  caption: [Was `bbb-image` zu `core-image-minimal` hinzufügt.],
)

Das Modul für USB-Audio muss ausdrücklich in die Liste. Die Maschine empfiehlt zwar `kernel-modules`, das wirkt aber nur über `packagegroup-base`, und die ist in `core-image-minimal` nicht enthalten. Die Version des Images steht in `/etc/bbb-version` (`BBB_VERSION` in `meta-bbb/conf/layer.conf`). 0.2.0 ist die erste mit dem Stack im Image, 0.3.0 die erste, die `rtp-play` als Dienst startet. 0.4.0 bringt Polenta 0.1.0 mit der Erkennung von Steps in `rtp-play` und stellt IGMP auf Version 2. 0.5.0 bringt Polenta 0.1.1 ohne Verluste beim Start und den Dienst für `rtp-tx`.

Das System startet mit `sysvinit`. Die Skripte in `/etc/init.d` laufen im Runlevel 5 nach ihren Namen sortiert:

#figure(
  table(
    columns: (auto, 1fr),
    table.header[Link][Dienst],
    [`S00sysctl`], [Kernel-Einstellungen aus `/etc/sysctl.conf`, vor dem Netzwerk (@kap-plattform-sysctl).],
    [`S01networking`], [Netzwerk.],
    [`S10dropbear`], [SSH-Server.],
    [`S15eth-queues`], [Drei TX-Queues mit `mqprio` (einmalig).],
    [`S16irq-prio`], [USB und USB-DMA auf SCHED_FIFO 80 (einmalig).],
    [`S20ptp4l`, `S20syslog`], [PTP-Client mit FIFO 40; Syslog in `/var/log` (RAM).],
    [`S30phc2sys`], [Systemuhr nach der PHC, FIFO 40.],
    [`S40rtp-play`, `S41rtp-tx`], [Wiedergabe und Sender als Dienste; `rtp-play` mit FIFO 70, `rtp-tx` mit 60 und nur, wenn eingeschaltet (@kap-plattform-dienst).],
    [`S70swupdate`], [Update-Server.],
    [`S99update-confirm`], [Bestätigt ein frisch eingespieltes Update.],
  ),
  caption: [Startreihenfolge in `/etc/rc5.d` (Auswahl).],
)

Die eigenen Init-Skripte folgen dem Muster von Dropbear: `start-stop-daemon -S -b -m -p /var/run/<name>.pid`. `-b` schickt das Programm in den Hintergrund, sonst bliebe der Start stehen. `-m -p` legt die PID-Datei an, über die `stop` den richtigen Prozess findet. Danach setzt `chrt -f -p 40` die Priorität. Ein Stolperstein dabei: BusyBox schreibt die PID-Datei bei `-b` womöglich erst nach der Rückkehr, das Skript wartet deshalb kurz darauf.

== Das Rezept für den Stack <kap-plattform-rezept>

Das Rezept `meta-bbb/recipes-multimedia/polenta-aes67/polenta-aes67_git.bb` holt den Stack aus seinem eigenen Repository und baut ihn mit der Klasse `cmake`:

```
LICENSE = "MIT"
LIC_FILES_CHKSUM = "file://LICENSE;md5=7ffc3c21..."
SRC_URI = "git://github.com/polaris/polenta-aes67.git;protocol=https;branch=master"
SRCREV = "57fa503ec1630561d78420e5c68272e9348a327e"
PV = "0.1.1"
DEPENDS = "alsa-lib"
inherit cmake
EXTRA_OECMAKE = "-DAES67_BUILD_TESTS=OFF -DCMAKE_BUILD_TYPE=RelWithDebInfo"
```

#figure(
  table(
    columns: (auto, 1fr),
    table.header[Zeile][Warum],
    [`LIC_FILES_CHKSUM`], [Prüfsumme der Lizenzdatei. Ändert sich der Text, bricht der Build ab, und jemand muss die neue Lizenz ansehen.],
    [`SRC_URI`, `SRCREV`], [Öffentliches Repository über HTTPS, also ohne SSH-Schlüssel im Build. Der Commit ist fest, siehe die Entscheidung unten.],
    [`PV`], [Version aus `project()` in CMake. `SRCREV` ist der Commit eines Releases (seit Image 0.5.0 `v0.1.1`), deshalb ohne `+git`. Bis Image 0.3.0 baute das Rezept einen Stand zwischen zwei Releases, damals `0.1.0+git`; im Paket stand daraus `0.1.0+git0+c67b8ba7c0`.],
    [`DEPENDS`], [`rtp-play` braucht die Header und die Bibliothek von ALSA zum Bauen. Die Abhängigkeit zur Laufzeit (`alsa-lib`, `libstdc++`) findet Yocto selbst.],
    [`inherit cmake`], [Konfigurieren, bauen und `cmake --install` mit der Toolchain von Yocto. Die Install-Regel in `apps/CMakeLists.txt` legt die Programme nach `/usr/bin`.],
    [`EXTRA_OECMAKE`], [Derselbe Build-Typ wie das Preset `bbb`, also dieselbe Optimierung wie bei den gemessenen Programmen. Die Tests schalten sich beim Cross-Build selbst ab; die Zeile sagt es ausdrücklich.],
  ),
  caption: [Die Zeilen des Rezepts.],
)

`S` fehlt im Rezept. Seit Yocto 5.2 entpackt der Git-Fetcher nach `${UNPACKDIR}/${BP}`, und genau dort sucht `S` ohnehin. Ältere Anleitungen setzen noch `S = "${WORKDIR}/git"`.

Yocto teilt das Ergebnis in Pakete. `polenta-aes67` enthält die fünf Programme, gestrippt zusammen etwa 380 KB; die Debug-Informationen aus `-g` landen in `polenta-aes67-dbg`. `bitbake polenta-aes67` baut es ohne Warnungen von Compiler und QA.

#entscheidung(
  [Fester Commit im Rezept],
  lage: [Das Rezept muss sagen, welchen Stand des Stacks es baut.],
  optionen: [`SRCREV = "${AUTOREV}"` (immer der neueste Commit); fester `SRCREV`; `externalsrc` auf das Submodul im Labor.],
  wahl: [Fester `SRCREV`. Ein neuer Stand des Stacks ist eine bewusste Änderung im Labor: erst im Submodul pushen, dann `SRCREV` nachziehen. Seit Image 0.4.0 ist `SRCREV` der Commit eines Releases. Das Submodul `aes67/` zeigt auf den Stand, auf den sich die Doku bezieht; es darf mit Commits vorauslaufen, die den Linux-Build nicht ändern (CI, Doku, Zephyr), seit Januar 2027 etwa mit `apps/zephyr/`.],
  beleg: [Dasselbe Labor baut morgen dasselbe Image. `AUTOREV` fragt bei jedem Parsen GitHub und baut still einen anderen Stand; `externalsrc` hinge vom Arbeitsverzeichnis ab, auch von nicht committeten Änderungen.],
)

*Releases.* Der Stack bekommt auf GitHub Releases (@kap-architektur-ci). Das Rezept baut den Commit eines Releases, wenn es einen gibt: Dann sagt die Version im Paket, welcher Stand läuft, und der Changelog des Releases, was er kann. Den Tag selbst kann `SRCREV` nicht nennen. Ein Tag ließe sich verschieben, und bitbake müsste bei jedem Parsen GitHub fragen, auf welchen Commit er zeigt. Deshalb steht der Hash im Rezept und der Tag im Kommentar.

Die Programme unter `/usr/bin` findet die Shell über `PATH`. Neuere Stände aus der Entwicklung liegen weiter unter `/data` und werden mit vollem Pfad gestartet, also `/data/rtp-play`. So ist immer klar, welcher Stand läuft.

== Die Dienste rtp-play und rtp-tx <kap-plattform-dienst>

Ein frisch gestartetes Board soll ohne Anmeldung abspielen und auf Wunsch senden. Das Rezept `meta-bbb/recipes-multimedia/polenta-services` baut dafür drei Pakete: `polenta-services` mit den gemeinsamen Skripten, `rtp-play-service` und `rtp-tx-service` mit je einem Init-Skript, einem kleinen Startskript und den Voreinstellungen. Bis Image 0.4.0 hieß das Rezept `rtp-play-service` und kannte nur `rtp-play`.

#figure(
  table(
    columns: (auto, 1fr),
    table.header[Datei][Aufgabe],
    [`/usr/libexec/polenta-service`], [Gemeinsam. Startet ein Programm und nach einem Ende 5 s später neu. Verteilt die Ausgabe auf Syslog und Statusdatei.],
    [`/usr/libexec/polenta-init`], [Gemeinsam. `start`, `stop`, `restart` und `status`, von beiden Init-Skripten eingebunden.],
    [`/etc/init.d/rtp-play`, `/etc/init.d/rtp-tx`], [Init-Skripte, je fünf Zeilen: Einstellungen lesen, Namen setzen, `polenta-init` aufrufen. `rtp-play` startet als S40 nach `ptp4l` und `phc2sys` und stoppt als K15, solange Netz und PTP noch laufen; `rtp-tx` als S41 und K14.],
    [`/usr/libexec/rtp-play-service`, `/usr/libexec/rtp-tx-service`], [Übersetzen die Einstellungen in Optionen und übergeben mit `exec` an `polenta-service`. `exec` behält die PID, die das Init-Skript in seiner PID-Datei hat.],
    [`/etc/default/rtp-play`, `/etc/default/rtp-tx`], [Voreinstellungen. `/data/rtp-play.conf` und `/data/rtp-tx.conf` werden danach gelesen und überschreiben einzelne Werte.],
  ),
  caption: [Die Dateien der Dienste.],
)

Die Einstellungen sind Shell-Variablen, die `rtp-play-service` in Optionen übersetzt:

#figure(
  table(
    columns: (auto, auto, 1fr),
    table.header[Variable][Voreinstellung][Bedeutung],
    [`RTP_PLAY_ENABLED`], [`yes`], [Alles andere schaltet den Dienst ab.],
    [`RTP_PLAY_NAME`], [`AVIO`], [Erster SAP-Strom, dessen Name den Text enthält (`-n`).],
    [`RTP_PLAY_SDP`], [leer], [SDP aus einer Datei (`-f`); hat Vorrang vor dem Namen.],
    [`RTP_PLAY_DEVICE`], [`hw:CODEC`], [ALSA-Gerät (`-D`).],
    [`RTP_PLAY_LATENCY_MS`], [`10`], [Latenz (`-l`).],
    [`RTP_PLAY_CHANNEL`], [`0`], [Erster Kanal des Stroms (`-c`).],
    [`RTP_PLAY_PRIO`], [`70`], [SCHED_FIFO (`-r`), über den Interrupt-Threads, unter USB.],
    [`RTP_PLAY_IFACE`], [`eth0`], [Netzwerkschnittstelle (`-i`).],
    [`RTP_PLAY_ARGS`], [leer], [Weitere Optionen, etwa `-T 10`.],
    [`RTP_PLAY_BIN`], [`/usr/bin/rtp-play`], [Das Programm; zum Ausprobieren etwa `/data/rtp-play`.],
  ),
  caption: [Einstellungen in `/etc/default/rtp-play` und `/data/rtp-play.conf`.],
)

Für `rtp-tx` gilt dasselbe mit dem Präfix `RTP_TX_`:

#figure(
  table(
    columns: (auto, auto, 1fr),
    table.header[Variable][Voreinstellung][Bedeutung],
    [`RTP_TX_ENABLED`], [`no`], [Der Sender ist abgeschaltet. Er sendet einen Testton und nimmt `rtp-play` auf dem einen Kern Zeit weg.],
    [`RTP_TX_NAME`, `RTP_TX_GROUP`], [`BBB rtp-tx`, `239.69.100.1`], [Name in SAP (`-n`) und Gruppe (`-a`), Port 5004.],
    [`RTP_TX_CHANNELS`, `RTP_TX_ENCODING`], [`2`, `L24`], [Kanäle (`-c`) und Format (`-e`).],
    [`RTP_TX_PTIME_US`, `RTP_TX_RATE`], [`1000`, `48000`], [Paketzeit (`-t`) und Abtastrate (`-R`).],
    [`RTP_TX_PRIO`], [`60`], [SCHED_FIFO (`-r`), unter `rtp-play`, über den Interrupt-Threads.],
    [`RTP_TX_IFACE`, `RTP_TX_ARGS`, `RTP_TX_BIN`], [`eth0`, leer, `/usr/bin/rtp-tx`], [Wie bei `rtp-play`; in `RTP_TX_ARGS` etwa `-f 1000 -l -20` für Ton und Pegel.],
  ),
  caption: [Einstellungen in `/etc/default/rtp-tx` und `/data/rtp-tx.conf`.],
)

*Neu starten.* `rtp-play` beendet sich, wenn nach 70 s keine passende SAP-Ankündigung kam, wenn sich das ALSA-Gerät nicht öffnen lässt oder die PHC fehlt. Beim Booten kann jedes davon eintreten: Der AVIO startet vielleicht später, der Adapter steckt nicht. `rtp-tx` beendet sich, wenn `ptp4l` noch nicht antwortet oder `eth0` noch keine Adresse hat; bei S41 ist DHCP oft noch nicht fertig, dann scheitert der erste Start mit `Cannot assign requested address`. `polenta-service` startet beide deshalb nach 5 s neu, so lange, bis der Dienst gestoppt wird. Was während des Laufs passiert, etwa ein verlorenes Gerät oder ein neuer Sender, regelt `rtp-play` selbst (@kap-programme-play-zustaende).

*Ausgabe.* `rtp-play` schreibt jede Sekunde eine Statuszeile und eine Zeile für jedes Ereignis. Statuszeilen beginnen mit `[`. `polenta-service` liest die Ausgabe über eine Named Pipe und schreibt die Statuszeile nach `/var/run/<name>.status`, die Ereignisse mit `logger` und dem Namen des Dienstes ins Syslog. `rtp-tx` schreibt seine Statuszeilen im selben Format. 86 400 Statuszeilen am Tag würden das Syslog im RAM füllen und die Meldungen von `ptp4l` verdrängen. `/etc/init.d/rtp-play status` zeigt die letzte Statuszeile.

*Stoppen.* `stop` schickt TERM an `polenta-service`, das Skript gibt es an das Programm weiter. Zwei Stolpersteine der Shell: Sie führt einen Trap erst aus, wenn der laufende Befehl fertig ist. Ein `sleep 5` in der Wartezeit hätte das Stoppen um bis zu 5 s verzögert; `sleep 5 & wait` lässt sich dagegen sofort unterbrechen. Und das Signal bricht auch das `read` ab, das gerade auf die nächste Zeile wartet. Ohne Gegenmittel fehlte die Zusammenfassung, die `rtp-play` beim Beenden schreibt; das Skript liest deshalb weiter, bis `rtp-play` wirklich beendet ist. `stop` braucht so 0,2 bis 0,3 s.

#entscheidung(
  [Neustart im Skript, Einstellungen in zwei Dateien],
  lage: [`rtp-play` soll beim Booten starten, nach einem Fehler wieder anlaufen, und die Einstellungen sollen ein Update überleben.],
  optionen: [Neustart durch `init` (`respawn` in `/etc/inittab`); durch ein Überwachungsskript; `rtp-play` selbst warten und wiederholen lassen. Einstellungen nur in `/etc`, nur in `/data` oder in beiden.],
  wahl: [Ein kleines Skript startet neu, das Init-Skript folgt dem Muster der anderen Dienste. Voreinstellungen in `/etc/default/rtp-play` (Image), eigene Werte in `/data/rtp-play.conf`.],
  beleg: [Das Skript fängt jeden Grund für ein Ende ab, auch einen Absturz, und lässt sich mit `start` und `stop` steuern wie alles andere. `respawn` in `inittab` passt nicht zu den übrigen Init-Skripten und pausiert nach zu schnellen Neustarts 5 min. Voreinstellungen im Image kommen mit jedem Update mit; `/data` überlebt das Update.],
)

#entscheidung(
  [Ein gemeinsames Skript für beide Dienste],
  lage: [`rtp-tx` brauchte dieselben Dienste wie `rtp-play`: Neustart, Statusdatei, Syslog, sauberes Stoppen.],
  optionen: [Das Skript von `rtp-play` kopieren und anpassen; ein gemeinsames Skript mit einem Startskript pro Programm; ein einziges Skript, das beide Programme kennt.],
  wahl: [`polenta-service` und `polenta-init` gemeinsam, pro Programm nur die Übersetzung der Einstellungen und fünf Zeilen Init-Skript. Zwei Pakete aus einem Rezept.],
  beleg: [Die beiden Stolpersteine beim Stoppen (Trap nach `sleep`, abgebrochenes `read`) sind nur an einer Stelle gelöst. Die Einstellungen bleiben sprechende Variablen je Programm. Ein Image kann jeden Dienst einzeln aufnehmen.],
)

Getestet auf dem Board (0.3.0; ab „Start beim Booten (0.4.0)“ mit 0.4.0 und 0.5.0):

#figure(
  table(
    columns: (1fr, auto),
    table.header[Fall][Ergebnis],
    [Start beim Booten], [spielt nach dem Einrasten von PTP, FIFO 70; 19 Pakete verloren in den ersten Sekunden, danach in 149 s keines],
    [`rtp-play` mit `kill -9` beendet], [nach 5 s neu gestartet, spielt wieder],
    [Kein Gerät (`hw:NONE`)], [alle 5 s ein Versuch, Meldung im Syslog],
    [`stop` beim Abspielen, beim Warten auf SAP, in der Wartezeit], [0,2 bis 0,3 s, Zusammenfassung im Syslog, keine Reste],
    [`RTP_PLAY_ENABLED=no`], [startet nicht],
    [Start beim Booten (0.4.0), nach Update / Kaltstart], [spielt ohne Anmeldung; in den ersten Sekunden 10 Pakete und 1 Underrun / 34 Pakete verloren, danach keine],
    [`restart` beim Abspielen (0.4.0)], [kein Abriss mehr, beim längsten Lauf 45 s ohne Verlust (@kap-netz-igmp)],
    [Systemuhr um 30 s vorgestellt, `phc2sys` stellt zurück (0.4.0)], [2 Steps erkannt, 0 Resyncs, 0 Stille, 0 Verluste],
    [Start beim Booten, vier Boots (drei mit dem Fix aus `/data`, einer mit 0.5.0)], [0 Pakete verloren, 0 `RcvbufErrors`; zweimal fiel der Step von `phc2sys` in die Wiedergabe, ohne Resync (@kap-programme-play-zustaende)],
    [`rtp-tx` ausgeschaltet / eingeschaltet, `start`], [meldet `disabled` / sendet, `rtp-play` läuft weiter (beim Start des Senders 28 stille Frames)],
    [`rtp-tx`: `stop`, `restart`, `kill -9`], [0,08 s mit Zusammenfassung im Syslog, keine Reste / läuft wieder / nach 5 s neu gestartet],
    [Neustart mit eingeschaltetem `rtp-tx`], [beide starten; `rtp-tx` zweimal ohne Adresse auf `eth0`, nach 10 s sendet es; `rtp-play` 0 Verluste],
  ),
  caption: [Tests des Dienstes.],
)

== Kernel-Einstellungen beim Start <kap-plattform-sysctl>

Einige Einstellungen des Kernels gehören zum System, etwa die Version von IGMP (@kap-netz-igmp). Das Rezept `meta-bbb/recipes-connectivity/sysctl-conf` bringt dafür zwei Dateien ins Image:

#figure(
  table(
    columns: (auto, 1fr),
    table.header[Datei][Aufgabe],
    [`/etc/sysctl.conf`], [Die Einstellungen, derzeit nur `net.ipv4.conf.all.force_igmp_version = 2`.],
    [`/etc/init.d/sysctl`], [Liest die Datei beim Booten mit `sysctl -p` ein. Startet als S00 vor dem Netzwerk, damit kein Programm einer Gruppe mit Version 3 beitritt.],
  ),
  caption: [Die Dateien von `sysctl-conf`.],
)

`all` wirkt auf alle Schnittstellen, auch auf später angelegte. In `/proc/net/igmp` steht danach für `eth0` die Version `V2`. BusyBox bringt `sysctl` mit. Das Paket `procps` würde eine eigene `/etc/sysctl.conf` und ein eigenes Init-Skript mitbringen. Es ist nicht im Image, und `RCONFLICTS` im Rezept meldet es, falls es einmal dazukommt.

== Partitionen, Start und Updates

Die eMMC hat vier Partitionen (`meta-bbb-swupdate/files/wic/bbb-image.wks`):

#figure(
  block(width: 100%)[
    #set text(size: 8.5pt)
    #grid(
      columns: (64fr, 256fr, 256fr, 128fr),
      rows: 13mm,
      gutter: 2pt,
      block(fill: hell(farbe.sap), stroke: 0.6pt + farbe.sap, width: 100%, height: 100%, inset: 3pt,
        align(center + horizon)[*boot* \ FAT, 64 MiB]),
      block(fill: hell(farbe.rtp), stroke: 0.6pt + farbe.rtp, width: 100%, height: 100%, inset: 3pt,
        align(center + horizon)[*root_a* (`mmcblk0p2`) \ ext4, 256 MiB, mit `/boot`]),
      block(fill: hell(farbe.rtp), stroke: 0.6pt + farbe.rtp, width: 100%, height: 100%, inset: 3pt,
        align(center + horizon)[*root_b* (`mmcblk0p3`) \ ext4, 256 MiB, mit `/boot`]),
      block(fill: hell(farbe.usb), stroke: 0.6pt + farbe.usb, width: 100%, height: 100%, inset: 3pt,
        align(center + horizon)[*data* (`mmcblk0p4`) \ ext4, 128 MiB]),
    )
  ],
  kind: image,
  caption: [Partitionen der eMMC, Breite nach Größe. `boot` enthält MLO, U-Boot, das Bootskript `boot.scr`, die Umgebung `uboot.env` und das Update-System. Jede Systemseite trägt ihren eigenen Kernel und Device Tree.],
) <abb-partitionen>

=== Der Start

ROM, MLO und U-Boot (Version 2026.01, auf der eMMC) laden das Bootskript `boot.scr` aus der Partition `boot`. Es entscheidet, was startet (@abb-boot):

#figure(
  diagram(
    spacing: (8mm, 6mm),
    node-stroke: 0.7pt,
    node-inset: 5pt,
    node-corner-radius: 2pt,
    node-shape: rect,
    edge-stroke: 0.9pt,
    label-size: 8pt,
    node((0, 0), [`boot.scr`], name: <s>, width: 24mm),
    node((0, 1), align(center)[Auslöser für das \ Update-System?], name: <q1>, width: 34mm, shape: fletcher.shapes.hexagon),
    node((1.6, 1), align(center)[Update-System \ #klein[initramfs aus `boot`]], name: <rescue>, width: 30mm, fill: hell(farbe.ptp)),
    node((0, 2), align(center)[Update im Test? \ #klein[`ustate = 1`]], name: <q2>, width: 34mm, shape: fletcher.shapes.hexagon),
    node((1.6, 2), align(center)[`ab_count` + 1 \ #klein[über 3: andere Seite, \ `ustate = 3`]], name: <count>, width: 30mm),
    node((0, 3), align(center)[Kernel und DTB \ von `rootpart` laden], name: <load>, width: 34mm),
    node((1.6, 3), align(center)[andere Seite \ versuchen], name: <other>, width: 30mm),
    node((0, 4), align(center)[`bootz`, \ `root=PARTUUID`], name: <boot>, width: 34mm, fill: hell(farbe.rtp)),
    edge(<s>, <q1>, "-|>"),
    edge(<q1>, <rescue>, "-|>", [ja]),
    edge(<q1>, <q2>, "-|>", [nein], label-side: left),
    edge(<q2>, <count>, "-|>", [ja]),
    edge(<count>, <load>, "-|>"),
    edge(<q2>, <load>, "-|>", [nein], label-side: left),
    edge(<load>, <other>, "-|>", [scheitert]),
    edge(<load>, <boot>, "-|>", [klappt], label-side: left),
    edge(<other>, <boot>, "-|>"),
  ),
  caption: [Entscheidungen im Bootskript (`meta-bbb-swupdate/recipes-bsp/u-boot/files/boot.cmd`). Auslöser für das Update-System sind `rescue=1`, ein abgebrochenes Update oder `update.swu` auf einem USB-Stick.],
) <abb-boot>

Welche Seite aktiv ist, steht in der U-Boot-Variable `rootpart` (2 = A, 3 = B). Linux liest und schreibt die Umgebung mit `fw_printenv` und `fw_setenv`, sie liegt als Datei `uboot.env` in der Partition `boot`.

=== Ein Update

#figure(
  table(
    columns: (auto, 1fr, auto, auto, auto),
    table.header[Schritt][Was geschieht][`rootpart`][`ustate`][`ab_count`],
    [1], [Das Board läuft auf A.], [2], [0], [0],
    [2], [`curl -F "file=@update-image.swu" http://<Board>:8080/upload`. SWUpdate wählt die freie Seite (`swupdate-ab-select`), schreibt das Root-Dateisystem nach B und setzt die Variablen aus `sw-description`.], [3], [1], [0],
    [3], [SWUpdate startet das Board neu (`-p /sbin/reboot`). `boot.scr` zählt, weil `ustate = 1`.], [3], [1], [1],
    [4a], [B kommt bis zum Login. `update-confirm` (S99) prüft und bestätigt.], [3], [0], [0],
    [4b], [B startet nicht oder hängt (Watchdog, Panic). Nach mehr als 3 Versuchen schaltet `boot.scr` zurück auf A.], [2], [3], [0],
  ),
  caption: [Ablauf eines Updates mit den Variablen in der U-Boot-Umgebung. Solange `ustate = 1` ist, lehnt SWUpdate weitere Updates ab (`updateallowed`).],
)

SWUpdate setzt `ustate = 1` selbst, zählen und zurückschalten muss der Bootloader. So beschreibt es SWUpdate in „Best Practice“, und so macht es `boot.cmd`. Eine Folge im Alltag: Jede Seite hat ihren eigenen SSH-Schlüssel für Dropbear. Nach jedem Update meldet `ssh` einen geänderten Schlüssel. Die Entwicklung arbeitet deshalb mit einer eigenen `known_hosts`-Datei, aus der der alte Eintrag nach dem Seitenwechsel entfernt wird.

Fällt beides aus, bleibt das *Update-System*: ein kleines Linux im RAM (initramfs) in der Partition `boot`. Es startet, wenn ein USB-Stick mit `update.swu` steckt, und schreibt beide Seiten neu (Auswahl `factory`). Abschnitt 23 der Anleitung beschreibt es.

== SDK und eigener Code

Das SDK entsteht aus dem Image (`bitbake bbb-image -c populate_sdk`) und liegt unter `~/sdk/bbb-6.0.4`. Es enthält den Cross-Compiler `arm-poky-linux-gnueabi-g++`, CMake und ein Abbild des Boards mit allen Bibliotheken und Headern der Pakete im Image, etwa `alsa-lib`. Kommt ein Paket mit Bibliothek dazu, braucht es ein neues SDK. Ein Skript setzt die Umgebung:

```
. ~/sdk/bbb-6.0.4/environment-setup-cortexa8hf-neon-poky-linux-gnueabi
```

CMake hat drei Presets (`aes67/CMakePresets.json`):

#figure(
  table(
    columns: (auto, 1fr),
    table.header[Preset][Zweck],
    [`native`], [Auf dem PC, Debug. Nur hier laufen die Tests (`ctest --preset native`).],
    [`bbb`], [Für das Board mit dem SDK, `RelWithDebInfo`. Ohne geladenes SDK bricht CMake ab (`AES67_REQUIRE_CROSS`), statt still für den PC zu bauen.],
    [`bbb-debug`], [Für das Board, `-O0 -g` zum Debuggen.],
  ),
  caption: [Die CMake-Presets.],
)

Der Ablauf bei einer Änderung: übersetzen und testen auf dem PC, übersetzen mit dem SDK, `scp` nach `/data`, auf dem Board starten. Zum Debuggen startet `gdbserver :2345 /data/<programm>` auf dem Board, und `gdb` aus dem SDK verbindet sich mit `set sysroot $SDKTARGETSYSROOT`. In VS Code erledigt F5 alles in einem Zug („Debug on BBB“).

== Werkzeuge auf dem Board

#figure(
  table(
    columns: (auto, 1fr),
    table.header[Werkzeug][Wofür im Projekt],
    [`pmc`, `phc_ctl`], [PTP abfragen: Zustand, Grandmaster, Vergleich PHC und Systemuhr.],
    [`ethtool`, `tc`], [Zeitstempel-Fähigkeiten, Kanäle, Queues und ihre Zähler.],
    [`chrt`], [Prioritäten ansehen und setzen.],
    [`aplay`, `amixer`], [Adapter prüfen, Lautstärke.],
    [`/sys/kernel/tracing`], [`ftrace` ohne `trace-cmd`: Ereignisse, Function-Tracer. Die Funde zur qdisc und zum USB-Weg stammen von hier.],
    [`fw_printenv`, `fw_setenv`], [U-Boot-Umgebung: Seite, Update-Status.],
    [`gdbserver`], [Debuggen vom PC aus.],
    [`clock-info`, `sap-list`, `rtp-rx`], [Eigene Werkzeuge zur Diagnose, aus dem Paket `polenta-aes67`.],
  ),
  caption: [Werkzeuge auf dem Board.],
)

BusyBox stellt die meisten Grundbefehle. Einige Optionen fehlen, etwa `timeout`, `ps -o` oder `head -c`, und `/var/log` liegt im RAM. Nach einem Neustart sind die Meldungen des Kernels weg. Wer sie für eine Fehlersuche braucht, sichert sie vorher, mit normaler Priorität (Kapitel zum Netz).

#fragen(
  [Warum kommt der eigene Code heute über `scp` aufs Board und nicht über das Image?],
  [Was steht in `conf/local.inc`, und warum dort und nicht in `local.conf`?],
  [Was passiert, wenn ein Update auf B nicht bis zum Login kommt? Welche Variablen ändern sich?],
  [Warum musste das USB-Audio-Modul ausdrücklich ins Image?],
  [Warum ändert sich nach jedem Update der SSH-Schlüssel des Boards?],
  [Wann braucht es ein neues SDK?],
  [Warum baut das Rezept einen festen Commit und nicht immer den neuesten?],
  [Warum liegen die Einstellungen von `rtp-play` in zwei Dateien?],
)
