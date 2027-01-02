# Plan: Polenta unter Zephyr auf dem STM32

Ziel: Der Kern von Polenta läuft unter Zephyr auf einem STM32 mit Ethernet. Das Board synchronisiert sich per PTP auf den Dante AVIO, empfängt einen AES67-Strom, spielt ihn über einen I2S-DAC zur PTP-Zeit ab und sendet einen eigenen Strom. Anders als auf dem BeagleBone folgt der Audiotakt dort direkt PTP: Eine PLL des STM32 wird nachgestellt, ein Resampler ist dann nicht mehr nötig.

Der BeagleBone bleibt die Referenz unter Linux und die Gegenstelle. Grundlage ist `PLAN-aes67.md` mit den Schritten 0 bis 7 und das Handbuch, Kapitel 10 (Ausblick).

## Was vorab geklärt ist

Stand 02.01.2027, geprüft im Quellcode von Zephyr (`main`, Commit `a9bbd57`, und Release `v4.5.1`).

| Frage | Ergebnis |
| --- | --- |
| Welche STM32 haben unter Zephyr PTP-Zeitstempel? | Treiber `PTP_CLOCK_STM32_HAL` für die Reihen F7, H5, H7, H7RS und N6 (`drivers/ethernet/Kconfig.stm32_hal`). Programmierbare Pulse (FlexPPS, `PTP_CLOCK_STM32_HAL_OUTPUT`) gibt es nur beim H5. Den festen PPS mit 1 Hz legt beim H7 die Pin-Einstellung des PTP-Knotens auf einen Pin; das PTP-Beispiel tut das für das `nucleo_h753zi` auf PB5. |
| Kann der PTP-Stack von Zephyr, was AES67 braucht? | Weitgehend, aber als `EXPERIMENTAL` markiert. IEEE 1588-2019, Ordinary Clock, UDP über IPv4, E2E, Domäne 0 bis 127, nur Empfänger (`PTP_TIME_RECEIVER_ONLY`), PI-Regler, der den PTP-Takt des MAC über die Frequenz stellt. Kein Unicast. |
| Reicht das Release 4.5.1? | Nein. Die Schwelle für Steps (`PTP_SERVO_STEP_THRESHOLD_MS`) und die Einstellungen des PTP-Beispiels für die Nucleo-Boards (mit dem PPS-Pin) gibt es nur in `main`. Die Step-Schwelle ist wegen der Zeitskala ARB des AVIO Pflicht (Handbuch, E5). Zephyr 4.6 ist für etwa Februar 2027 zu erwarten. |
| Welches Board? | **NUCLEO-H753ZI**, schon vorhanden: Cortex-M7 mit 480 MHz, 2 MB Flash, 1 MB RAM, Ethernet mit PHY (LAN8742), ST-LINK zum Flashen und Debuggen. Das README des PTP-Beispiels nennt `nucleo_h743zi` und `nucleo_h745zi_q` als geeignete Boards, getestet ist es dort nur auf dem `nucleo_h563zi`. Eine Einstellung für `nucleo_h753zi` bringt das Beispiel mit. Die Partitionen für MCUboot stehen im Devicetree, die Slots sind aber nur je 256 KB groß (Schritt 8). Das NUCLEO-H563ZI wäre die Alternative: das Hauptboard der PTP-Tests von Zephyr, mit FlexPPS. Das nRF52840-DK hat kein Ethernet und scheidet aus. |
| Lässt sich der Audiotakt nachstellen? | PLL2 und PLL3 des H7 haben einen Bruchteil-Teiler (FRACN, 13 Bit), den der Taktreiber von Zephyr kennt (`clock_stm32_ll_h7.c`). Zephyr setzt ihn nur beim Start; im Betrieb muss die Anwendung das Register selbst schreiben. Ob das ohne Aussetzer geht und wie fein, klärt Schritt 6 mit dem Referenzhandbuch (RM0433). |
| Audio-Ausgang? | Das Nucleo hat keinen Codec. Der SAI-Treiber von Zephyr ist nicht auf bestimmte Reihen beschränkt, der H7 hat SAI1 bis SAI4. Das Beispiel `samples/drivers/i2s/output` nutzt beim H7 (`nucleo_h723zg`) I2S3 über SPI; beides geht. Vorhanden ist ein **Pmod I2S2** von Digilent: DAC CS4344 (Line-Ausgang) und ADC CS5343 (Line-Eingang), je 24 Bit, 3,3 V, Klinkenbuchsen. Keine Konfiguration über I2C, also kein Treiber nötig. Beide Wandler brauchen einen Mastertakt (MCLK) vom Board, bei 48 kHz etwa 256 × 48 kHz = 12,288 MHz; SAI kann ihn ausgeben. Der ADC arbeitet als Master oder Slave, umgeschaltet mit Jumper JP1; hier Slave, dann kommen alle Takte vom STM32. Damit folgen DAC und ADC der PLL3. |
| Speicher im Kern? | SDP, SAP und das PTP-Management nutzen `std::string` und `std::vector`. Unter Zephyr geht das mit einem Heap und der C++-Bibliothek. Das PTP-Management (Abfrage von `ptp4l`) braucht es dort nicht. Entscheidung in Schritt 2. |
| Updates? | MCUboot mit zwei Slots auf dem internen Flash, wie A/B beim BBB. Signierte Abbilder, Rückfall, wenn das neue Abbild sich nicht bestätigt. |

## Hardware

| Teil | Wofür | Stand |
| --- | --- | --- |
| NUCLEO-H753ZI | Das Board. | vorhanden |
| Pmod I2S2 | Line-Ausgang und Line-Eingang. | vorhanden |
| Steckboard, Steckbrücken | Pmod an den Morpho-Stecker. | vorhanden |
| Logikanalysator, für sigrok/PulseView | PPS, MCLK, LRCK und SCLK nebeneinander sehen. Bei 24 MHz Abtastrate 42 ns Auflösung, genug für Versätze im µs-Bereich; MCLK mit 12,288 MHz liegt darüber und lässt sich nur teilen oder zählen. | vorhanden |
| Oszilloskop | Verzögerung zwischen Ausgang des AVIO und des Pmod messen (offen seit Schritt 6 des AES67-Plans). | später |

Ein zweites Ethernet-Kabel und ein freier Port am SG250 sind nötig. Der Port bekommt dieselbe QoS wie der des BBB.

## Spielregeln

- Alles Neue kommt nach `polenta-aes67`, kein weiteres Repository:
  - `zephyr/module.yml` macht Polenta zu einem Zephyr-Modul, `platform/zephyr/` ist die Plattformschicht. Der Kern bleibt unverändert oder wird nur so geändert, dass er weiter unter Linux läuft. Die Tests auf dem PC und die CI bleiben grün.
  - `apps/zephyr/` ist die Anwendung, also die ganze Firmware für das Board: `prj.conf`, `boards/nucleo_h753zi.overlay`, `src/` mit Threads und Befehlen in der Shell, später `sysbuild.conf` für MCUboot. Sie entspricht beim BBB dem Image aus `meta-bbb` und den Programmen aus `apps/` zusammen.
  - `west.yml` im Wurzelverzeichnis holt Zephyr mit festem Commit, wie `SRCREV` im Yocto-Rezept. polenta-aes67 ist das Manifest-Repository (Topologie T2): `west init -m https://github.com/polaris/polenta-aes67` legt den Workspace an. Unter Linux wird `west` nicht gebraucht.
  - Dieses Labor bindet polenta-aes67 wie bisher als Submodul `aes67/` ein und bekommt das Laborbuch `docs/zephyr.md`.
- Ein eigenes Repository lohnt sich erst, wenn daraus eigene Hardware wird (Ausblick).
- Zephyr auf einem festen Commit von `main`, bis 4.6 erscheint. Ein Wechsel ist eine bewusste Änderung im Manifest.
- Der Kern bekommt Puffer und Zeitstempel, keine Sockets (Regeln aus `PLAN-aes67.md`). Was unter Linux ein eigenes Programm war, wird unter Zephyr ein Befehl in der Zephyr-Shell (`polenta sap`, `polenta rx`, ...).
- Commit-Nachrichten nach Conventional Commits.
- Jeder Schritt beginnt mit **Was**, **Ziel**, **Am Ende** und **Warum an dieser Stelle**, endet mit „Prüfen“ und hat Lernfragen. Erst weitergehen, wenn die Prüfung klappt.
- Nach jedem Schritt das Ergebnis ins Laborbuch (`docs/zephyr.md`) und ins Handbuch.

## Schritt 0: Arbeitsumgebung

- **Was:** Zephyr mit `west` und dem Zephyr SDK unter WSL2 einrichten, das Nucleo über den ST-LINK flashen und debuggen, das Netzwerk in Betrieb nehmen.
- **Ziel:** Eigener Code kommt in unter einer Minute auf das Board, und es antwortet im Labornetz.
- **Am Ende:** In polenta-aes67 ein `west.yml` und unter `apps/zephyr/` eine Anwendung, die über die Zephyr-Shell auf der seriellen Konsole antwortet, per DHCP eine Adresse bekommt und auf `ping` antwortet. Ein Haltepunkt im Debugger hält das Programm an.
- **Warum an dieser Stelle:** Wie beim BBB: Fehler in Werkzeugen und Netz sollen nicht mit Fehlern im eigenen Code zusammenfallen.

Lesen:
- Zephyr-Dokumentation, „Getting Started Guide“ und „West (Zephyr’s meta-tool)“, Abschnitt zu Manifesten.
- Seite des Boards `nucleo_h753zi` in der Zephyr-Dokumentation: Flashen, Debuggen, Pins. Dazu das User Manual der Nucleo-144-Boards (UM2407) für die Stecker und Lötbrücken.
- Zephyr-Dokumentation, „Networking with the host system“: nur der Teil zu echten Boards.

Aufgaben:
1. Zephyr SDK 1.0.1 liegt schon in `~/zephyr-sdk-1.0.1` (nur noch mit dem Compiler für ARM). `west` in einer venv installieren, den Workspace auf der Linux-Seite anlegen, nicht unter `/mnt/c` (dort sind Builds unter WSL2 sehr langsam). Der ST-LINK muss unter WSL2 sichtbar sein: `usbipd` auf Windows, `attach` in WSL. Prüfen mit `lsusb`.
2. `samples/hello_world` und `samples/subsys/shell/shell_module` bauen, flashen, auf der Konsole ansehen.
3. In polenta-aes67: `west.yml` mit Zephyr auf einem festen Commit (nur die Module, die gebraucht werden: `hal_stm32`, `cmsis`, später `mcuboot`), `apps/zephyr/` mit Shell und Netzwerk (DHCP). Workspace mit `west init -m` auf der Linux-Seite anlegen, bauen mit `west build -b nucleo_h753zi apps/zephyr`.
4. Am SG250 einen Port wie den des BBB einstellen (DSCP auf Queues). Adresse per DHCP, `ping` vom PC.
5. Debuggen: `west debug` oder VS Code mit Cortex-Debug über den ST-LINK.

Prüfen: Nach dem Einschalten meldet das Board seine Adresse auf der Konsole und antwortet auf `ping`. Ein Haltepunkt in `main()` hält.

Lernfragen:
1. Was macht `west` anders als ein Git-Submodul, und warum nutzt Zephyr ein Manifest?
2. Was steht im Devicetree, was in Kconfig? Wo würdest du die Pins des DAC eintragen, wo die Größe des Heaps?
3. Wie viel Flash und RAM belegt die Anwendung mit Netzwerk und Shell (`west build -t rom_report`, `ram_report`)?

## Schritt 1: PTP auf dem Nucleo

- **Was:** Den PTP-Stack von Zephyr als reinen Empfänger auf den AVIO einrasten lassen und vermessen, auch beim Neustart des AVIO und unter Netzlast.
- **Ziel:** Wissen, wie genau und wie robust der PTP-Takt des Nucleo dem Grandmaster folgt, bevor Audio daran hängt.
- **Am Ende:** Eine Tabelle wie im Handbuch, Kapitel 3: Versatz rms/max ohne Last, mit Strom, unter Last; Verhalten beim Neustart des AVIO. Der PPS-Ausgang des Nucleo ist auf einem Pin und im Logikanalysator zu sehen.
- **Warum an dieser Stelle:** Alles Weitere rechnet mit diesem Takt. Der Stack ist experimentell; Fehler darin sollen jetzt auffallen, nicht erst als Knacksen im Audio.

Lesen:
- Zephyr-Dokumentation, „Precision Time Protocol (PTP)“ und das Beispiel `samples/net/ptp` mit seinem README.
- Handbuch, Kapitel 3: Zeitskala ARB, Step-Schwelle, die Messwerte des BBB.
- RM0433 (Referenzhandbuch des STM32H742/743/750/753), Kapitel zum Ethernet: „IEEE 1588 timestamp support“, grob.

Aufgaben:
1. `samples/net/ptp` für `nucleo_h753zi` bauen: Domäne 0, nur Empfänger, UDP über IPv4, DSCP 46 für PTP, falls einstellbar. Der AVIO sendet Sync im Takt des Media Profile; prüfen, ob der Stack das annimmt.
2. Zeitskala ARB: Was macht der Stack mit der Meldung des AVIO? Die Step-Schwelle auf 10 ms setzen (wie beim BBB) und einen Neustart des AVIO beobachten. Wie lange bis zum Einrasten?
3. Versatz über 30 min mitschreiben: ohne Strom, mit abonniertem Strom (vom BBB aus geht das per `rtp-rx` nicht, also später mit Schritt 3 wiederholen), unter Last (`iperf` zum Nucleo, falls Zephyr es mitbringt).
4. PPS auf PB5 legen (Einstellung aus dem Beispiel; SPI1 ist dafür abgeschaltet) und mit dem Logikanalysator ansehen. Optional: PPS des BBB (CPTS) daneben und den Versatz der beiden Boards zueinander messen. Das wäre die erste Messung, die nicht nur den eigenen Angaben eines Stacks glaubt.
5. Was fehlt dem Stack für AES67? Mit der Konformitätsliste abgleichen, Lücken als Issue bei Zephyr oder als eigene Notiz festhalten.

Prüfen: Das Nucleo bleibt eine Stunde im Zustand des Empfängers. Nach einem Neustart des AVIO rastet es von allein wieder ein. Die Werte stehen im Laborbuch.

Lernfragen:
1. Wo liegt der Regler von PTP beim BBB (`ptp4l` stellt die PHC) und wo beim Nucleo? Was entspricht `phc2sys`, und braucht es das überhaupt?
2. Warum braucht es die Step-Schwelle wegen ARB, und was wäre ohne sie nach einem Neustart des AVIO?
3. Was zeigt der PPS-Ausgang, was die Angaben des Stacks nicht zeigen können?

## Schritt 2: Der Kern als Zephyr-Modul

- **Was:** Polenta als Zephyr-Modul einbinden: `zephyr/module.yml`, CMake für Zephyr, eine Plattformschicht `platform/zephyr/` mit Sockets und Uhr. SAP empfangen und die Ströme auflisten.
- **Ziel:** Der unveränderte Kern läuft auf dem Nucleo. Die Plattformschicht zeigt, wie viel Linux in ihm steckt.
- **Am Ende:** `polenta sap` in der Shell listet den Strom des AVIO wie `sap-list`. Die CI von `polenta-aes67` baut zusätzlich für Zephyr (`native_sim` und `nucleo_h753zi`).
- **Warum an dieser Stelle:** SAP braucht nur Multicast und Parser, keine Zeit. Das ist der kleinste Schritt, der den Kern unter Zephyr zeigt.

Lesen:
- Zephyr-Dokumentation, „Modules (External projects)“: `module.yml`, CMake und Kconfig eines Moduls.
- Zephyr-Dokumentation, „C++ Language Support“: Standardbibliothek, Exceptions, RTTI, Heap.
- Zephyr-Dokumentation, „BSD Sockets“: Multicast (`IP_ADD_MEMBERSHIP`), `poll`.
- Handbuch, Kapitel 6: Regeln für den Kern, welche Module Speicher anfordern.

Aufgaben:
1. Entscheidung zum Speicher: `std::string` und `std::vector` in SDP und SAP mit Heap behalten oder auf feste Puffer umstellen. Abwägen: Aufwand, Risiko der Fragmentierung, Lesbarkeit, Tests. Die Entscheidung als Kasten ins Handbuch.
2. `zephyr/module.yml` und eine `CMakeLists.txt` für Zephyr, die `aes67-core` als Zephyr-Bibliothek baut, mit denselben Regeln (`-fno-exceptions -fno-rtti`).
3. `platform/zephyr/`: UDP-Empfang mit Multicast, monotone Uhr, PTP-Uhr lesen (`ptp_clock_get`). Die Schnittstellen wie unter Linux, damit Anwendungen gleich aussehen.
4. Befehl `polenta sap` in der Shell.
5. CI: ein Job, der mit dem Docker-Image von Zephyr für `native_sim` und `nucleo_h753zi` baut. Optional die Tests des Kerns unter `native_sim` mit `twister`.

Prüfen: `polenta sap` zeigt den AVIO mit denselben Feldern wie `sap-list` auf dem BBB. Die CI ist grün, die Tests auf dem PC unverändert.

Lernfragen:
1. Welche Teile des Kerns mussten sich ändern, und warum? Das ist die Antwort auf die zweite Lernfrage von Schritt 7 des AES67-Plans.
2. Was kostet die C++-Standardbibliothek an Flash, und was davon kommt von `std::string`?
3. Warum ist ein Heap auf dem Mikrocontroller riskanter als unter Linux?

## Schritt 3: RTP empfangen

- **Was:** Den Strom empfangen und auswerten wie `rtp-rx`: Verluste, Jitter, Alter jedes Pakets gegen die PTP-Zeit.
- **Ziel:** Wissen, ob Netz und Empfang auf dem Nucleo 1000 Pakete pro Sekunde ohne Verlust schaffen, und wie alt ein Paket beim Eintreffen ist.
- **Am Ende:** `polenta rx` zeigt jede Sekunde eine Zeile wie `rtp-rx`. Ein Lauf über 30 min ohne Verlust.
- **Warum an dieser Stelle:** Vor dem Ton muss der Datenweg stimmen. Das Paketalter prüft zugleich die PTP-Zeit aus Schritt 1 gegen den AVIO.

Lesen:
- Handbuch, Kapitel 7: `rtp-rx`, Paketalter, `SsrcFilter`.
- Zephyr-Dokumentation zu Netzwerkpuffern (`net_pkt`, Anzahl der RX-Puffer) und zu Zeitstempeln beim Empfang.
- Beim H7 liegen die DMA-Deskriptoren des Ethernet in einem Bereich ohne Cache. Seite des Boards und `eth_stm32_hal` dazu lesen, bevor Puffer vergrößert werden.

Aufgaben:
1. Empfangszeit: Zeitstempel des MAC beim Empfang nutzen, wenn Zephyr ihn für UDP-Pakete liefert, sonst die PTP-Uhr direkt nach dem Empfang lesen. Den Unterschied messen.
2. `polenta rx` mit `RtpStats`, `SsrcFilter` und Paketalter aus dem Kern.
3. Die Puffer des Netzwerks so einstellen, dass kein Paket verloren geht. Verluste im Treiber und im Socket getrennt zählen, wie `RcvbufErrors` beim BBB.
4. PTP mit abonniertem Strom messen (Nachtrag zu Schritt 1).

Prüfen: 30 min ohne Verlust. Paketalter beim AVIO etwa wie beim BBB (1,1 ms).

Lernfragen:
1. Warum kann das Paketalter auf dem Nucleo genauer sein als auf dem BBB?
2. Wo gehen unter Zephyr Pakete verloren, wenn die Anwendung nicht nachkommt?

## Schritt 4: Audio über SAI

- **Was:** Das Pmod I2S2 an SAI1 (oder I2S3) anschließen und einen Sinus aus dem Kern (`SineSource`) mit 48 kHz ausgeben, über DMA und die I2S-API von Zephyr. Danach den Line-Eingang zurück auf den Ausgang schleifen.
- **Ziel:** Ein sauberer Ton, und wissen, wie viel Verzögerung die Ausgabe hat und wie Zephyr die Puffer verwaltet.
- **Am Ende:** 440 Hz auf dem Kopfhörer, ohne Knacksen über 10 min. LRCK, BCK und DIN im Logikanalysator, Frequenz von LRCK gemessen.
- **Warum an dieser Stelle:** Ausgabe und Netz getrennt in Betrieb nehmen. Erst danach beides über die PTP-Zeit verbinden.

Lesen:
- Zephyr-Dokumentation, „I2S“ (API: `i2s_configure`, `i2s_write`, Speicherblöcke).
- Beispiel `samples/drivers/i2s/output` mit den Einstellungen für `nucleo_h723zg` (I2S3, H7) und `nucleo_h563zi` (SAI1 mit PLL3, als Vorlage für SAI).
- Reference Manual des Pmod I2S2 (Digilent): Belegung des Steckers J1, Jumper JP1, Tabelle der MCLK-Frequenzen.
- Datenblätter CS4344 und CS5343: Format (I2S, 24 Bit), Verhältnis MCLK zu LRCK, Timing im Slave-Betrieb.
- RM0433: SAI, Taktquellen für SAI1 (PLL1Q, PLL2P, PLL3P), PLL3, grob.

Aufgaben:
1. Entscheiden: SAI1 oder I2S3. SAI ist für Audio gebaut und hat eigene Taktteiler; für I2S3 gibt es ein Beispiel für den H7. PLL3 für 48 kHz einstellen (das Beispiel für SAI ist für 44,1 kHz). Pins im Devicetree der Anwendung, nicht im Board, und gegen die Belegung des Nucleo prüfen (Ethernet belegt einige Pins von Port A, B, C und G).
2. Sinus ausgeben. Blockgröße wählen (1 ms = 48 Frames) und die Zahl der Blöcke in der Warteschlange.
3. Verzögerung bestimmen: Wie viele Blöcke stehen zwischen `i2s_write` und dem Pin? Gibt es ein Gegenstück zu `snd_pcm_delay`?
4. LRCK messen. Abweichung von 48 000 Hz notieren: Das ist der Gangunterschied des Quarzes, den Schritt 6 ausregelt.

Prüfen: 10 min Ton ohne Aussetzer, der Logikanalysator zeigt durchgehend Daten.

Lernfragen:
1. Warum folgen DAC und ADC des Pmod der PLL3, und was hieße es, wenn das Pmod einen eigenen Quarz hätte wie der UCA202?
2. Was bestimmt die Latenz der Ausgabe, und wie klein kann sie werden?

## Schritt 5: Wiedergabe zur PTP-Zeit

- **Was:** Empfang und Ausgabe verbinden wie `rtp-play`: Abspielpuffer, Ziel aus PTP-Zeit minus Latenz, Regler. Zuerst mit dem Resampler aus dem Kern, genau wie auf dem BBB.
- **Ziel:** Der Strom des AVIO ist auf dem Nucleo zu hören, mit fester Latenz zur PTP-Zeit.
- **Am Ende:** Eine Stunde ohne Stille und ohne Resync. Der Regler zeigt den Gangunterschied des Quarzes in ppm.
- **Warum an dieser Stelle:** Der bewährte Weg zuerst. So gibt es einen Vergleich für Schritt 6, und Fehler in Puffer oder Zeitrechnung fallen getrennt von der PLL auf.

Lesen:
- Handbuch, Kapitel 7: Abspielpuffer, Zustände, Regelkreis.

Aufgaben:
1. Threads und Prioritäten: Netz, Wiedergabe, PTP. Die Regel aus Kapitel 8 (erst Gerät, dann Daten, dann Netz) auf Zephyr übertragen.
2. Ziel und `err` wie in `rtp-play`, mit der Verzögerung aus Schritt 4.
3. Resampler und `DriftController` aus dem Kern.
4. Langzeitlauf und Neustart des AVIO.

Prüfen: Eine Stunde mit 10 ms Latenz ohne Stille und ohne Resync.

Lernfragen:
1. Was ist auf dem Nucleo einfacher als auf dem BBB, was schwerer?
2. Warum zeigt der Regler hier einen anderen Wert als auf dem BBB?

## Schritt 6: Den Audiotakt an PTP koppeln

- **Was:** Statt des Resamplers stellt der Regler den Bruchteil von PLL3. LRCK läuft dann im Mittel genau mit 48 kHz der PTP-Zeit.
- **Ziel:** Kein Resampler mehr, also keine Dämpfung über 10 kHz (Handbuch, Kapitel 7) und weniger Rechenzeit. Das ist der eigentliche Gewinn eigener Hardware gegenüber dem USB-Adapter.
- **Am Ende:** LRCK und PPS im Logikanalysator: Die Zahl der LRCK-Flanken zwischen zwei PPS ist im Mittel 48 000, die Phase bleibt stehen. Dieselbe Stunde wie in Schritt 5, ohne Resampler.
- **Warum an dieser Stelle:** Erst wenn die Wiedergabe mit Resampler läuft, lässt sich zeigen, was die PLL besser macht.

Lesen:
- RM0433: PLL3, Register `RCC_PLL3FRACR` und Bit `PLL3FRACEN` in `RCC_PLLCFGR`, Abschnitt dazu, wie der Bruchteil im Betrieb geändert wird.
- Application Note von ST zum Nachführen eines Audiotakts (Stichwort „audio clock synchronization“), falls vorhanden.

Aufgaben:
1. Schrittweite ausrechnen: Wie viel ppm ändert ein Schritt von FRACN bei der gewählten Einstellung? Reicht das für den Regler (Gangunterschied etwa 40 ppm, gewünschte Auflösung unter 1 ppm)?
2. Den Bruchteil im Betrieb ändern und prüfen, dass SAI ohne Aussetzer weiterläuft (Logikanalysator).
3. Regler: derselbe `DriftController`, Ausgang auf FRACN statt auf das Verhältnis des Resamplers. Die Phase des Ausgangs gegen die PTP-Zeit regeln, nicht nur die Frequenz.
4. Vergleich mit Schritt 5: Rechenzeit, Verhalten bei Störungen, Frequenzgang (Sinus bei 10 und 15 kHz).

Prüfen: Eine Stunde ohne Resampler, ohne Stille, ohne Resync. LRCK steht zum PPS.

Lernfragen:
1. Warum ist eine Frequenzregelung allein nicht genug, und was regelt man stattdessen?
2. Was passiert mit der PLL, wenn PTP ausfällt, und wie soll das Gerät sich dann verhalten?
3. Warum geht das auf dem BBB mit dem UCA202 nicht?

## Schritt 7: Senden

- **Was:** Einen Strom senden wie `rtp-tx`: zuerst einen Sinus, dann den Line-Eingang des Pmod, getaktet von der PTP-Zeit, per SAP angekündigt.
- **Ziel:** Der AVIO spielt den Strom des Nucleo, und er erscheint im Dante Controller. Der BBB empfängt ihn mit `rtp-rx`.
- **Am Ende:** Ein Lauf über 30 min ohne Sendefehler, Paketalter beim BBB gemessen.
- **Warum an dieser Stelle:** Senden braucht nur PTP und das Netz, aber der Vergleich mit dem BBB ist erst sinnvoll, wenn Empfang und Wiedergabe laufen.

Lesen:
- Handbuch, Kapitel 7: `rtp-tx`, Sendezeitpunkt, Resync.

Aufgaben:
1. Line-Eingang: Die Samples des ADC kommen im Takt der PLL3, die schon an PTP hängt (Schritt 6). Der RTP-Zeitstempel ergibt sich dann aus der PTP-Zeit des ersten Samples eines Blocks; ein Resampler ist auch beim Senden nicht nötig.
2. Sendezeitpunkt: Timer oder Thread, der zur PTP-Zeit aufwacht. Kann der PTP-Takt des MAC einen Interrupt zu einer Zielzeit auslösen (Target Time)? Das wäre genauer als ein Timer des Kernels.
3. DSCP 34, SAP-Ankündigung, SAP-Löschung beim Stoppen.
4. Gegenprobe: `rtp-rx` auf dem BBB misst Verluste und Paketalter.

Prüfen: Der AVIO spielt den Ton des Nucleo 30 min ohne Aussetzer.

Lernfragen:
1. Welche Fehlerquellen hat der Sendezeitpunkt auf dem Nucleo, welche hatte er auf dem BBB?

## Schritt 8: Betrieb und Updates

- **Was:** Einstellungen dauerhaft speichern, MCUboot mit zwei Slots, Updates über das Netz, Dauerlauf.
- **Ziel:** Das Nucleo startet ohne Handarbeit, spielt ab und lässt sich über das Netz aktualisieren, mit Rückfall bei einem kaputten Abbild.
- **Am Ende:** Ein signiertes Abbild kommt per `mcumgr` über das Netz aufs Board. Ein absichtlich kaputtes Abbild führt zum Rückfall. 12 h Wiedergabe ohne Fehler.
- **Warum an dieser Stelle:** Wie beim BBB: Updates und Betrieb erst, wenn klar ist, was das Gerät können muss.

Lesen:
- MCUboot-Dokumentation: Swap mit Bestätigung, Signatur, `imgtool`.
- Zephyr-Dokumentation, „MCU Manager“ (SMP über UDP) und „Settings“.
- `PLAN-swupdate.md` und Handbuch, Kapitel 5: dieselben Ideen unter Linux.

Aufgaben:
1. Einstellungen (Strom, Latenz, Kanal) mit dem Subsystem `settings` im Flash, änderbar über die Shell.
2. Partitionen: Die Slots im Devicetree des Boards sind je 256 KB groß (0x20000 bis 0x60000 und 0x60000 bis 0xC0000). Mit Netzwerk, Shell und C++ wird das knapp. Die Größe aus Schritt 0 nehmen und die Partitionen in der Anwendung neu festlegen, in ganzen Sektoren zu 128 KB. MCUboot mit `sysbuild`, eigener Schlüssel, Swap und Bestätigung nach erfolgreichem Start (wie `update-confirm`).
3. Update über das Netz mit `mcumgr`.
4. Dauerlauf 12 h, dabei PTP, Verluste und Regler mitschreiben.

Prüfen: Update über das Netz, Rückfall bei kaputtem Abbild, 12 h ohne Fehler.

Lernfragen:
1. Was entspricht beim Nucleo den Seiten A und B, was `/data`?
2. Wer bestätigt ein Update, und wann ist der richtige Zeitpunkt?

## Schritt 9: Aufräumen und veröffentlichen

- **Was:** Die Teile für Zephyr in polenta-aes67 vorzeigbar machen: README, Anleitung, CI, Release.
- **Ziel:** Jemand mit einem NUCLEO-H753ZI und einem Pmod I2S2 baut das Gerät nach.
- **Am Ende:** Ein Release von polenta-aes67 mit Zephyr-Teil, Laborbuch und Handbuch nachgezogen, die Konformitätsliste um das Nucleo ergänzt.

Prüfen: Ein frischer Klon baut mit `west`, das Nucleo spielt nach dem Flashen ohne Handarbeit.

Lernfragen:
1. Was unterscheidet das Nucleo jetzt noch von einem Gerät, das man verkaufen könnte?

## Ausblick: eigene Hardware

Nach Schritt 9 steht fest, was ein Gerät braucht: STM32 mit Ethernet und PTP, ein DAC (und vielleicht ein ADC), Stromversorgung. Das ist die Grundlage für die Frage, ob daraus eigene Hardware wird: zuerst eine Platine, die auf das Nucleo gesteckt wird (DAC, Klinke, später ADC), danach vielleicht ein eigenes Board. Vorher prüfen, was es schon gibt (Module und Referenzdesigns für AES67 und Dante) und wofür jemand ein kleines offenes AES67-Gerät kaufen würde.

## Übernahme ins Laborbuch

Nach jedem Schritt einen Abschnitt in `docs/zephyr.md`, im Stil von `docs/aes67.md`. Das Handbuch bekommt eine Plattform Zephyr: Kapitel 5 (Plattform), 8 (Echtzeit) und 10 (Ausblick) werden ergänzt, die Funde und Entscheidungen in Kapitel 9 weitergezählt.

| Schritt | Abschnitt in `docs/zephyr.md` |
| --- | --- |
| 0 | 1. Arbeitsumgebung |
| 1 | 2. PTP |
| 2 | 3. Der Kern als Modul |
| 3 | 4. RTP empfangen |
| 4 | 5. Audio über SAI |
| 5 | 6. Wiedergabe |
| 6 | 7. Audiotakt an PTP |
| 7 | 8. Senden |
| 8 | 9. Betrieb und Updates |
| 9 | 10. Aufräumen |

## Quellen

- Zephyr, Quellcode `main` (Commit `a9bbd57`, 02.01.2027) und `v4.5.1`: `drivers/ethernet/Kconfig.stm32_hal`, `drivers/ethernet/eth_stm32_hal_ptp.c`, `subsys/net/lib/ptp/Kconfig`, `samples/net/ptp/README.rst` und `boards/nucleo_h753zi.overlay`, `samples/drivers/i2s/output/boards/` (`nucleo_h723zg`, `nucleo_h563zi`), `boards/st/nucleo_h753zi/`, `drivers/i2s/Kconfig.stm32`, `dts/arm/st/h7/stm32h7.dtsi`, `drivers/audio/`, `drivers/clock_control/clock_stm32_ll_h7.c`, `SDK_VERSION` (1.0.1).
- Zephyr-Releases auf GitHub: 4.5.0 (28.10.2026), 4.5.1 (17.12.2026).
