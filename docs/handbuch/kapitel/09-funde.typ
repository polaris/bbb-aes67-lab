#import "../vorlage.typ": *

// The two tables are longer than a page: let them break.
#show figure.where(kind: table): set block(breakable: true)

= Funde und Entscheidungen <kap-funde>

Dieses Kapitel sammelt zum Nachschlagen, was die übrigen Kapitel ausführlich erklären: die Entscheidungen, die das System prägen, und die Funde, die zu ihnen geführt haben. Jede Zeile nennt das Kapitel, in dem es steht. Die Messwerte dazu stehen im Laborbuch `docs/aes67.md`.

== Entscheidungen

#figure(
  table(
    columns: (auto, 1fr, 1.2fr, auto),
    table.header[Nr.][Entscheidung][Wichtigster Grund][Kap.],
    table.cell(colspan: 4, text(weight: "bold")[Aufbau]),
    [E1], [Portabler Kern ohne Betriebssystem, dünne Plattformschicht, ein Programm pro Schritt.], [Der Kern soll unverändert unter Zephyr laufen.], [6],
    [E2], [Eigene Programme vorerst per `scp` unter `/data`.], [Schnelle Durchläufe; `/data` überlebt Updates. Seit Schritt 7 zusätzlich ein fester Stand im Image (E28).], [5],
    [E3], [Stack zu Beginn von Schritt 7 in ein eigenes Repository.], [Rezept holt ihn per Git, Zephyr bindet ihn als Modul ein.], [1],
    [E4], [Mitschnitte aus Wireshark als Testdaten.], [Prüft die Parser gegen echten Verkehr.], [6],
    table.cell(colspan: 4, text(weight: "bold")[Zeit]),
    [E5], [Step-Schwelle 10 ms für `ptp4l` und `phc2sys`.], [Sonst bräuchte die PHC nach einem Neustart des AVIO über ein Jahr.], [3],
    [E6], [Systemuhr mit festem Versatz von 10#super[9] s.], [Sonst verweigert der Kernel den Step unter `CLOCK_MONOTONIC`.], [3],
    [E7], [PTP-Zeit als Systemuhr minus selbst gemessenem Versatz.], [Billig im Betrieb, richtig auch während `phc2sys` nachzieht.], [3],
    table.cell(colspan: 4, text(weight: "bold")[Netz]),
    [E8], [Vorrang im Switch nach DSCP mit Strict Priority.], [PTP vor RTP vor allem anderen.], [4],
    [E9], [Eigene TX-Queues mit `mqprio`.], [Sonst schickt ein Prozess normaler Priorität die RTP-Pakete mit.], [4],
    [E10], [SAP-Socket offen lassen, beim Testen die Gruppe halten.], [Leave und Join kurz hintereinander bringen den SG250 aus dem Tritt.], [4],
    table.cell(colspan: 4, text(weight: "bold")[Echtzeit]),
    [E11], [PREEMPT_RT.], [Bestes Ergebnis unter Last, sobald die Prioritäten stimmen.], [8],
    [E12], [Prioritätenplan: USB 80, `rtp-play` 70, `rtp-tx` 60, Interrupts 50, PTP 40.], [Was das Gerät füttert, vor dem, was die Daten erzeugt, vor dem, was sie liefert.], [8],
    [E13], [Schlafen mit `clock_nanosleep` auf MONOTONIC, Steps über `timerfd`.], [Harter Timer statt `ktimers/0` mit FIFO 1.], [7, 8],
    table.cell(colspan: 4, text(weight: "bold")[Senden und Wiedergabe]),
    [E14], [Senden, wenn das letzte Sample eines Pakets existiert.], [Verhält sich wie ein aufnehmendes Gerät, Paketalter wie beim AVIO.], [7],
    [E15], [Feste Latenz zur PTP-Zeit, gemessen mit `snd_pcm_delay`.], [Mehrere Empfänger spielen gleichzeitig; die Latenz ist bekannt.], [7],
    [E16], [Drift mit kubischem Resampler und PI-Regler ausgleichen.], [Der Takt des Adapters lässt sich nicht stellen; läuft auch auf dem STM32.], [7],
    [E17], [Anlaufphase vor der Wiedergabe.], [Die Verzögerung wächst in den ersten Perioden von 3 auf 7 ms.], [7],
    [E18], [Gerät nach einem Verlust jede Sekunde neu öffnen.], [Ein Aussetzer am USB soll das Programm nicht beenden.], [7],
    [E19], [Regler in gestörten Sekunden anhalten, Eingang begrenzen, Sicherheitsnetz.], [Sonst läuft das Integral hoch und es folgt lange Stille.], [7],
    table.cell(colspan: 4, text(weight: "bold")[Hardware]),
    [E20], [BBB über ein Netzteil an der Hohlbuchse versorgen.], [Über Mini-USB brach unter Last die Spannung am USB-Port ein.], [5],
    table.cell(colspan: 4, text(weight: "bold")[Audio]),
    [E21], [Beim Kürzen auf 16 Bit TPDF-Dither, ohne Noise Shaping.], [Fehler unabhängig vom Signal, zwei Zufallszahlen pro Sample.], [7],
    [E22], [Sinus des Senders aus einer Tabelle über eine Periode.], [Keine 64-Bit-Division pro Sample; 8000 Pakete pro Sekunde möglich.], [7],
    table.cell(colspan: 4, text(weight: "bold")[AES67]),
    [E23], [Von den Pflichtlücken zuerst L16 schließen, Unicast mit SIP zurückstellen.], [L16 war klein; für SIP fehlt ein Gegenüber zum Testen.], [1, 2],
    [E24], [`rtp-tx` deckt mit Optionen auch die empfohlenen Formate ab.], [Die Empfänger lassen sich ohne fremden Sender prüfen.], [7],
    [E25], [Stand der Konformität in `aes67/docs/aes67-konformitaet.md`, nach jeder Änderung nachgezogen.], [Eine Liste mit Quellen statt verstreuter Notizen.], [1],
    [E26], [`rtp-rx` bleibt Diagnosewerkzeug; `rtp-play` übernimmt nur SSRC-Filter und Verlustzählung, beide aus dem Kern.], [Ein Dienst braucht eine feste Quelle und Zahlen zu Verlusten, aber keine WAV-Dateien und kein Paketalter.], [7],
    table.cell(colspan: 4, text(weight: "bold")[Repositories]),
    [E27], [Stack als eigenes Repository `polenta-aes67`, mit Historie, im Labor als Submodul am alten Pfad `aes67/`.], [Rezept und später Zephyr holen den Stack, ohne die Yocto-Teile; alle Pfade im Labor bleiben gültig.], [1, 10],
    [E28], [Rezept `polenta-aes67` mit festem `SRCREV`, gleich dem Stand des Submoduls.], [Reproduzierbare Images; ein neuer Stand des Stacks ist eine bewusste Änderung.], [5],
    [E29], [`rtp-play` als Dienst: Init-Skript, Skript mit Neustart, Voreinstellungen im Image und eigene Werte in `/data`.], [Fängt jeden Grund für ein Ende ab; Einstellungen überleben Updates; Syslog bleibt klein.], [5],
    [E30], [CI mit GCC, Clang, Sanitizern und armhf unter QEMU; Releases aus Tags mit Notizen aus dem Changelog, ohne Binärdateien.], [Deckt ab, was von Hand untergeht; Binärdateien aus Debian passen nicht sicher zum Image.], [6],
    [E31], [IGMP fest auf Version 2 (`force_igmp_version`), eingelesen vor dem Netzwerk.], [Mit v3 riss der Strom nach jedem schnellen Neustart ab; AES67 verlangt v2.], [4],
    [E32], [`rtp-play` misst den Versatz bei jedem Step der Systemuhr sofort neu (`ClockStepDetector` in der Plattformschicht).], [Der Step beim Kaltstart kostete zwei Resyncs; der Kernel meldet Steps kostenlos.], [7],
    [E33], [Ein gemeinsames Skript für die Dienste `rtp-play` und `rtp-tx`, zwei Pakete aus dem Rezept `polenta-services`; `rtp-tx` abgeschaltet.], [Die Stolpersteine beim Stoppen sind nur an einer Stelle gelöst; jeder Dienst lässt sich einzeln ins Image nehmen.], [5],
  ),
  caption: [Alle Entscheidungen. Die mit eigenem Kasten in den Kapiteln: E2, E5 bis E7, E9, E11, E13 bis E16, E21, E22, E28 bis E33.],
)

== Funde

Stand: *gelöst* heißt, eine Änderung behebt die Ursache. *Umgangen* heißt, das System kommt damit zurecht, die Ursache bleibt. *Offen* heißt, die Ursache ist nicht geklärt.

#figure(
  table(
    columns: (1fr, 1fr, auto, auto),
    table.header[Fund][Folge][Stand][Kap.],
    table.cell(colspan: 4, text(weight: "bold")[Zeit und PTP]),
    [Der AVIO meldet die Zeitskala ARB und beginnt nach jedem Start bei null.], [Steps beim Neustart, Datum 2001, Programme messen den Versatz selbst.], [umgangen], [2, 3],
    [Der Kernel verweigert einen Step der Systemuhr unter `CLOCK_MONOTONIC`.], [`phc2sys -O 1000000000`.], [gelöst], [3],
    [linuxptp stellt nach dem Start nur über die Frequenz nach (höchstens 1000 ppm).], [`step_threshold 0.01`, `-S 0.01`.], [gelöst], [3],
    [linuxptp wendet `freq` mit umgekehrtem Vorzeichen an.], [+43 ppm heißt: Der Quarz des BBB läuft zu schnell.], [Wissen], [3],
    [Die CPTS stempelt nur PTPv2-Ereignisse.], [Software-Zeitstempel für RTP.], [Wissen], [3],
    [Unter Netzlast wartet die Sync-Nachricht hinter großen Rahmen.], [Versatz bis 363 µs; PTP hält die Wartezeit für einen Versatz der Uhr.], [umgangen], [4],
    [Sprünge bei 220 µs statt der berechneten 123 µs.], [--], [offen], [4],
    [Unter RT dauert das Lesen der PHC 20 µs statt 0,6 µs.], [`phc2sys` hält die Systemuhr nur auf einige µs genau.], [offen], [3],
    [Hat der BBB einen Strom abonniert, wechselt `ptp4l` zwischen etwa 40 ns und 2 bis 3 µs, auch ohne `rtp-play`.], [Für Audio belanglos. Vermutlich wartet PTP am Ausgang des Switches hinter Paketen des Stroms.], [offen], [3],
    [Der Quarz des BBB läuft 39 bis 47 ppm schneller als der AVIO, je nach Temperatur.], [Der Regler muss nachführen, nicht nur einmal lernen.], [Wissen], [3, 7],
    table.cell(colspan: 4, text(weight: "bold")[Netz]),
    [Nach Leave und Join kurz hintereinander kommt der Strom nur noch 2 bis 4 s an, nur mit IGMPv3.], [IGMP fest auf Version 2 (E31). Ob Kernel oder Switch bei v3 falsch liegt, ist ohne Mitschnitt offen.], [gelöst], [4],
    [Eine gemeinsame qdisc wird von `dropbear` abgearbeitet und unter RT verdrängt.], [Eigene TX-Queues.], [gelöst], [4],
    [`IP_TOS` überschreibt `SO_PRIORITY`.], [`SO_PRIORITY` nach `IP_TOS` setzen.], [gelöst], [4],
    table.cell(colspan: 4, text(weight: "bold")[Echtzeit]),
    [Ein `timerfd` läuft unter RT in `ktimers/0` mit FIFO 1 ab.], [`clock_nanosleep()`.], [gelöst], [8],
    [Ohne Priorität kommt `rtp-tx` unter RT und Netzlast bis 90 ms zu spät.], [Echtzeitpriorität für alles im Zeitpfad.], [gelöst], [8],
    [Ein Interrupt zwischen zwei Uhrenzugriffen verfälscht die Umrechnung.], [MONOTONIC zwischen zwei Lesungen der Systemuhr lesen.], [gelöst], [7],
    [Der Interrupt-Thread des USB-Hosts muss vor `rtp-play` laufen.], [`irq-prio`: FIFO 80.], [gelöst], [8],
    [Auch der DMA-Interrupt des USB-Teils liegt im Weg.], [`irq-prio`: FIFO 80.], [gelöst], [8],
    [Ein Logger mit FIFO 60 blockiert USB-DMA und Netz.], [Logger mit normaler Priorität.], [gelöst], [8],
    [Eine Schleife ohne Pause mit FIFO 70 löst den Watchdog aus.], [Stillstandserkennung und Bremse.], [gelöst], [7, 8],
    [Der Cortex-A8 teilt 64 Bit nur per Bibliotheksaufruf; der Sinus rechnete das pro Sample.], [Bei 125 µs mit 8 Kanälen kam `rtp-tx` nicht hinterher. Tabelle.], [gelöst], [7, 8],
    [Sender und `rtp-play` auf einem Kern schaffen 250 und 333 µs nicht.], [Kurze Paketzeiten mit `rtp-play` nur gegen einen fremden Sender prüfbar.], [offen], [8],
    [`top` und `/proc/stat` messen periodische RT-Tasks falsch.], [Last an eingehaltenen Terminen messen.], [Wissen], [8],
    table.cell(colspan: 4, text(weight: "bold")[Audio und USB]),
    [Der UCA202 ist ein `ADAPTIVE`-Gerät mit 16 Bit.], [Sein Takt folgt dem BBB-Quarz; Kürzen auf 16 Bit mit Dither.], [Wissen], [7],
    [`rtp-play` braucht eine Latenz größer als Paketzeit + 7 ms.], [Bei 4 ms reichen 12 ms nicht, 20 ms schon. `rtp-play` warnt seit Polenta 0.1.0.], [Wissen], [7],
    [`snd_pcm_delay` wächst nach dem Start von 3 auf 7 ms.], [Anlaufphase.], [gelöst], [7],
    [`snd-usb-audio` schätzt die Verzögerung in ganzen USB-Rahmen (1 ms).], [Einzelwerte von `err` streuen, das Mittel nicht.], [Wissen], [7],
    [Über Mini-USB versorgt, bricht die Spannung am USB-Port ein (`VBUS_ERROR`).], [Netzteil an der Hohlbuchse.], [gelöst], [5],
    [Beim Abbruch leert der musb-Treiber seinen FIFO mit bis zu 1000 × `mdelay(1)`.], [Ein Stillstand kann das Programm bis zu 1 s blockieren.], [Wissen], [5],
    [Der Regler lief bei Störungen bis +500 ppm hoch.], [Anhalten in gestörten Sekunden, Begrenzung, Sicherheitsnetz.], [gelöst], [7],
    [Die kubische Interpolation dämpft hohe Frequenzen (0,5 dB bei 10 kHz).], [Mit Sprache nicht hörbar; besseres Verfahren möglich.], [offen], [7],
    table.cell(colspan: 4, text(weight: "bold")[Plattform]),
    [`linux-yocto-rt` erlaubt den BeagleBone nicht, RT für ARM gibt es nur im RT-Branch.], [`bbappend` mit `COMPATIBLE_MACHINE`.], [gelöst], [5],
    [`core-image-minimal` installiert keine Kernel-Module.], [Modul ausdrücklich ins Image.], [gelöst], [5],
    [Jede Seite A und B hat ihren eigenen SSH-Schlüssel.], [Eigene `known_hosts` beim Entwickeln.], [umgangen], [5],
    [`/var/log` liegt im RAM.], [Meldungen sind nach einem Neustart weg.], [Wissen], [5],
    [Beim Update auf 0.2.0 sendete die serielle Konsole nicht mehr (Sendezähler stand, Breaks am Empfang). Alles, was nach `/dev/console` schrieb, blieb hängen: zuerst der Webserver von SWUpdate, dann der Neustart bei `stty onlcr`.], [SWUpdate von Hand neu gestartet, Neustart per SysRq `s`, `u`, `b`. Nach dem Neustart sendet die Konsole wieder. Der USB-Seriell-Adapter steckte, aber kein Programm hatte ihn geöffnet; jemand hat dabei die Kabel angefasst.], [offen], [5],
    [Direkt nach dem Ende von `rtp-rx` gestartet, bekam `rtp-play` nach 2,4 s keine Pakete mehr; ebenso nach `restart` des Dienstes.], [Tritt nur mit IGMPv3 auf. Seit 0.4.0 mit v2 kein Abriss mehr (E31).], [gelöst], [4],
    [Als Dienst nach dem Booten verlor `rtp-play` in den ersten Sekunden 7 bis 34 Pakete, danach keines; von Hand gestartet 0.], [Der Puffer des Sockets lief über (`RcvbufErrors`), weil `rtp-play` der Gruppe vor den langsamen Schritten beitrat. Seit Polenta 0.1.1 tritt es zuletzt bei: 0 Verluste.], [gelöst], [5, 7],
    [Beim Kaltstart stellte `phc2sys` die Systemuhr 20 s nach dem Beginn der Wiedergabe um 18,6 s.], [`rtp-play` rechnete bis zur nächsten Messung mit dem alten Versatz: 2 Resyncs, 0,33 s Stille. Jetzt misst es bei jedem Step sofort neu (E32).], [gelöst], [3, 7],
    [Der Abspielpuffer verlor beim Überlauf des Zeitstempels den Anschluss.], [Kapazität als Zweierpotenz; gefunden durch einen Test.], [gelöst], [6],
    table.cell(colspan: 4, text(weight: "bold")[AES67]),
    [Der Stack deckte nur den Teil von AES67 ab, den Dante braucht.], [Abgleich mit Quellen zur Norm: L16 ist nachgerüstet, Unicast mit SIP fehlt noch.], [offen], [1],
    [Die Norm selbst lag nicht vor.], [Anforderungen aus Vorträgen und Papieren, die sie zitieren; einige Parameter widersprechen sich.], [umgangen], [1],
    [Ob AES67 die Zeitskala ARB zulässt, ist nicht geprüft.], [--], [offen], [2],
    [`rtp-play` prüfte nur den Payload-Typ, nicht die SSRC.], [Zwei Sender auf einer Adresse hätten sich im Puffer gemischt. `SsrcFilter`.], [gelöst], [7],
    [Ein Empfänger mit `-n`, der nach dem Sender startet, wartet bis zu 30 s auf die nächste SAP-Ankündigung.], [Tests mit mehreren Sendern lesen das SDP aus einer Datei.], [Wissen], [7],
  ),
  caption: [Funde. Die offenen Punkte sammelt das nächste Kapitel.],
)

#fragen(
  [Welche drei Entscheidungen hängen direkt daran, dass der AVIO die Zeitskala ARB nutzt?],
  [Welche Funde hat erst `ftrace` möglich gemacht?],
  [Welche gelösten Funde wären ohne PREEMPT_RT gar nicht aufgetreten?],
)
