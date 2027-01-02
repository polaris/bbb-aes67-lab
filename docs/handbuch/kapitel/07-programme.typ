#import "../vorlage.typ": *

= Senden, Empfangen, Wiedergabe <kap-programme>

Drei Programme bilden den Kern der Anwendung: `rtp-tx` sendet einen Strom, `rtp-rx` empfängt und vermisst einen, `rtp-play` spielt einen ab. Dieses Kapitel beschreibt ihre Abläufe so, wie sie im Code stehen. Die Zahlen stammen aus dem Laborbuch, Abschnitte 4, 6, 7 und 8.

== rtp-tx: senden

`rtp-tx` sendet je Kanal einen Sinuston als AES67-Strom und kündigt ihn per SAP an. Kanal _c_ (ab 1 gezählt) bekommt _c_ mal die Grundfrequenz, also 440 Hz links und 880 Hz rechts, bei −12 dBFS.

Ohne Optionen sendet es, was AES67 von jedem Gerät verlangt: L24, 48 kHz, 1 ms, 2 Kanäle. Mit Optionen deckt es auch die empfohlenen Formate ab, damit sich die Empfänger damit prüfen lassen:

```
/data/rtp-tx [-c 1..8] [-e L16|L24] [-t 125|250|333|1000|4000] [-R 48000|96000]
             [-o offset] [-f Hz] [-l dBFS] [-r prio] [-L] ...
```

- `-e` wählt das Format. Bei L16 kürzt `rtp-tx` die 24-Bit-Samples mit Dither auf 16 Bit (@kap-programme-dither).
- `-t` wählt die Paketzeit in µs. Die Zahl der Samples pro Paket ist Abtastrate mal Paketzeit, gerundet: 6 bei 125 µs, 16 bei 333 µs, 192 bei 4 ms. Ins SDP kommt die Paketzeit, die zu dieser Zahl gehört, bei 333 µs also `a=ptime:0.333`.
- `-R` wählt 48 oder 96 kHz.
- `-o` setzt den Versatz in `a=mediaclk:direct=`. Der RTP-Zeitstempel ist dann die Nummer des Samples plus diesem Wert. Damit lässt sich prüfen, ob Empfänger den Versatz beachten.
- Ein Strom muss in einen Ethernet-Rahmen passen. Mehr als 1440 Byte Nutzlast lehnt `rtp-tx` beim Start ab, zum Beispiel 4 ms mit 8 Kanälen in L24.

Die Beschreibung unten nimmt die Standardwerte an: 48 Samples pro Paket, 1000 Pakete pro Sekunde. Bei anderen Werten ändern sich nur diese Zahlen.

=== Wann ein Paket hinausgeht

#figure(
  cetz.canvas(length: 1cm, {
    import cetz.draw: *
    let ms = 6.0 // cm per ms
    line((-0.3, 0), (8.6, 0), stroke: 0.9pt + luma(80), mark: (end: ">"))
    content((8.75, 0), text(size: 8.5pt)[PTP-Zeit], anchor: "west")
    rect((0, 0.2), (ms, 0.9), fill: hell(farbe.rtp), stroke: 0.6pt + farbe.rtp)
    content((ms / 2, 0.55), text(size: 8.5pt)[Samples _n_ bis _n_ + 47 (1 ms)])
    line((0, -0.1), (0, 0.1), stroke: 1pt)
    content((0, -0.4), text(size: 8pt)[_t_(_n_)])
    line((ms, -0.1), (ms, 1.25), stroke: 1.2pt + farbe.ptp)
    content((ms, 1.5), text(size: 8pt, fill: farbe.ptp)[Soll: _t_(_n_ + 48)])
    line((ms + 0.035 * ms, -0.1), (ms + 0.035 * ms, -0.75), stroke: 0.8pt + luma(60))
    content((ms + 0.035 * ms - 0.1, -1.0), text(size: 8pt)[aufwachen, +35 µs], anchor: "east")
    line((ms + 0.18 * ms, -0.1), (ms + 0.18 * ms, -1.4), stroke: 0.8pt + luma(60))
    content((ms + 0.18 * ms + 0.1, -1.65), text(size: 8pt)[Treiber, +0,18 ms], anchor: "west")
    line((ms + 0.2 * ms, 0.1), (ms + 0.2 * ms, 0.75), stroke: 0.8pt + farbe.rtp, mark: (end: ">"))
    content((ms + 0.2 * ms + 0.1, 0.95), text(size: 8pt, fill: farbe.rtp)[beim Empfänger, Alter 1,2 ms], anchor: "west")
  }),
  caption: [Zeitachse eines Pakets. Es enthält die Samples _n_ bis _n_ + 47 und geht hinaus, sobald die PTP-Zeit das Sample _n_ + 48 erreicht. Die Abstände sind die typischen Messwerte.],
) <abb-tx-zeit>

Paket _k_ trägt die Samples _n_ bis _n_ + 47, sein RTP-Zeitstempel ist _n_. Es geht hinaus, wenn die PTP-Zeit das Sample _n_ + 48 erreicht, wenn also alle seine Samples „existieren“ (@abb-tx-zeit). `sample_time()` rechnet die Nummer in eine PTP-Zeit um, plus dem gemessenen Versatz ergibt das den Sollzeitpunkt auf der Systemuhr.

#entscheidung(
  [Senden, wenn das letzte Sample existiert],
  lage: [Der Sender erzeugt seine Samples selbst und könnte sie jederzeit verschicken.],
  optionen: [Senden zur Zeit des ersten Samples; senden zur Zeit nach dem letzten Sample.],
  wahl: [Zur Zeit von Sample _n_ + 48, wie ein Gerät, das Audio aufnimmt: Es kann ein Paket erst schicken, wenn die Samples aufgenommen sind.],
  beleg: [Das Paketalter beim Empfänger liegt dann bei 1,2 ms, wie bei den Paketen des AVIO (1,1 bis 1,25 ms). Ein Empfänger, der mit einem echten Gerät rechnet, rechnet auch mit diesem Sender richtig.],
)

=== Die Schleife

#figure(
  diagram(
    spacing: (7mm, 5.5mm),
    node-stroke: 0.7pt,
    node-inset: 5pt,
    node-corner-radius: 2pt,
    node-shape: rect,
    edge-stroke: 0.9pt,
    label-size: 8pt,
    node((0, 0), align(center)[Soll = Zeit von _n_ + 48 \ #klein[auf der Systemuhr]], name: <t>, width: 40mm),
    node((0, 1), align(center)[plausibel? \ #klein[höchstens 10 ms voraus, 200 ms zurück]], name: <p>, width: 40mm, shape: fletcher.shapes.hexagon),
    node((1.4, 1), align(center)[Resync \ #klein[nächster Paketrand]], name: <rs>, width: 26mm, fill: hell(farbe.ptp)),
    node((0, 2), align(center)[schlafen bis Soll \ #klein[`clock_nanosleep`, MONOTONIC]], name: <s>, width: 40mm),
    node((0, 3), align(center)[Systemuhr gestellt? \ #klein[`timerfd`, `CANCEL_ON_SET`]], name: <st>, width: 40mm, shape: fletcher.shapes.hexagon),
    node((1.4, 3), align(center)[Versatz neu, \ Resync wenn nötig], name: <rs2>, width: 26mm, fill: hell(farbe.ptp)),
    node((0, 4), align(center)[Paket bauen und senden \ #klein[Sinus, L24, Kopf]], name: <send>, width: 40mm, fill: hell(farbe.rtp)),
    node((0, 5), align(center)[Sendezeitstempel holen \ #klein[Fehler-Queue des Sockets]], name: <ts>, width: 40mm),
    node((1.4, 5), align(center)[jede Sekunde: Versatz, Ausgabe \ #klein[alle 30 s: SAP, Grandmaster]], name: <per>, width: 30mm),
    edge(<t>, <p>, "-|>"),
    edge(<p>, <rs>, "-|>", [nein]),
    edge(<p>, <s>, "-|>", [ja], label-side: left),
    edge(<s>, <st>, "-|>"),
    edge(<st>, <rs2>, "-|>", [ja]),
    edge(<st>, <send>, "-|>", [nein], label-side: left),
    edge(<send>, <ts>, "-|>"),
    edge(<ts>, <per>, "-|>"),
    edge(<ts>, (-0.9, 5), (-0.9, 0), <t>, "-|>", [_n_ += 48], label-side: left),
  ),
  caption: [Hauptschleife von `rtp-tx` (`apps/rtp-tx/main.cpp`). Nach einem Resync beginnt sie von oben.],
) <abb-tx-schleife>

Die Schleife (@abb-tx-schleife) läuft einmal pro Paket, bei 1 ms also 1000-mal pro Sekunde, bei 125 µs 8000-mal:

+ *Soll berechnen und prüfen.* Liegt der Sollzeitpunkt mehr als 10 ms in der Zukunft oder mehr als 200 ms in der Vergangenheit, ist die PTP-Zeit gesprungen. Dann misst `rtp-tx` den Versatz neu und beginnt am nächsten Paketrand der aktuellen Zeit (Resync).
+ *Schlafen.* Der Sollzeitpunkt auf der Systemuhr wird in einen Zeitpunkt auf `CLOCK_MONOTONIC` umgerechnet, und `clock_nanosleep()` schläft bis dahin. MONOTONIC wird dazu zwischen zwei Lesungen der Systemuhr gelesen. Liegen diese mehr als 5 µs auseinander, hat ein Interrupt dazwischen gelegen, und `rtp-tx` liest neu.
+ *Step prüfen.* Ein `timerfd` mit `TFD_TIMER_CANCEL_ON_SET`, ein Jahr in die Zukunft gestellt, meldet jeden Step der Systemuhr (`ClockStepDetector` aus `platform/linux/clock.hpp`, auch von `rtp-play` genutzt). Dann misst `rtp-tx` den Versatz neu. Ändert sich die PTP-Zeit dabei um weniger als 100 ms, läuft der Strom ohne Sprung weiter, sonst folgt ein Resync.
+ *Senden.* Samples aus der Tabelle holen (`SineSource::fill()`), in L16 oder L24 wandeln (`encode_samples()`), Kopf davor, `send()`. Der Socket hat DSCP 34, TTL 32 und `SO_PRIORITY` 5 für die eigene TX-Queue.
+ *Sendezeitstempel holen.* Der Kernel meldet über die Fehler-Queue des Sockets (`SO_TIMESTAMPING` mit `OPT_ID`), wann der Treiber jedes Paket an die Hardware gegeben hat. Ein Ring merkt sich die Sollzeit der letzten 256 Pakete, so passt jeder Zeitstempel zu seinem Paket.
+ *Nebenbei.* Jede Sekunde misst `rtp-tx` den Versatz und gibt eine Zeile aus. Alle 30 s kündigt es per SAP an und fragt `ptp4l` nach dem Grandmaster. Wechselt der, steigt die Version im SDP, und es geht sofort eine neue Ankündigung hinaus. Beim Beenden schickt es eine SAP-Löschung.

#entscheidung(
  [Schlafen mit `clock_nanosleep` auf MONOTONIC, Steps über `timerfd` erkennen],
  lage: [Die erste Fassung schlief mit einem `timerfd` auf der Systemuhr, der bei einem Step abbricht. Unter PREEMPT_RT laufen solche Timer aber im Thread `ktimers/0` mit SCHED_FIFO 1 ab: `rtp-tx` mit FIFO 60 wachte unter Last bis zu 2,2 ms zu spät auf.],
  optionen: [`ktimers/0` höher stellen (alle weichen Timer aller Prozesse liefen dann mit hoher Priorität); `clock_nanosleep` auf der Systemuhr (ein Step zurück verlängert den Schlaf um den Sprung); `clock_nanosleep` auf MONOTONIC mit getrennter Erkennung von Steps.],
  wahl: [`clock_nanosleep` auf MONOTONIC. Aus einer Echtzeit-Task bekommt dieser Schlaf automatisch einen harten Timer. Der `timerfd` dient nur noch als Melder für Steps.],
  beleg: [Der späteste Wake sank von 2,2 ms auf 0,24 ms unter `scp` und auf 0,07 ms ohne Last. Die Probe mit `date -s` zeigt, dass Steps weiter erkannt werden (Laborbuch, Abschnitt 6).],
)

#entscheidung(
  [Sinus aus einer Tabelle],
  lage: [Bei 125 µs mit 8 Kanälen schaffte `rtp-tx` nur rund 6300 statt 8000 Pakete pro Sekunde und brauchte jede Sekunde einen Resync. `SineSource::at()` rechnete für jedes Sample die Phase mit einer 64-Bit-Modulo-Operation aus und dann `sin()` in double. Der Cortex-A8 kann 64 Bit nicht in Hardware teilen; jede Modulo-Operation ist ein Aufruf in die Bibliothek.],
  optionen: [Phase als Gleitkommazahl weiterzählen (die Rundungsfehler wachsen mit der Zeit); Tabelle über eine Periode mit Index in Ganzzahlen.],
  wahl: [Eine Tabelle mit allen Werten, die vorkommen können. Ein Ton mit _f_ Hz wiederholt sich bei der Rate _r_ nach _r_ / ggT(_r_, _f_) Samples, bei 440 Hz und 48 kHz nach 600. Der Konstruktor rechnet sie einmal aus. `fill()` rechnet die Modulo-Operation einmal pro Paket und zählt danach in 32 Bit weiter.],
  beleg: [Danach 8000 Pakete pro Sekunde mit 8 Kanälen, auch bei 96 kHz, im Mittel 24 µs Verspätung beim Aufwachen. Ein Test prüft, dass `fill()` dieselben Werte liefert wie `at()` und höchstens um 1 von der Formel abweicht (Laborbuch, Abschnitt 8).],
)

=== Messwerte

#figure(
  table(
    columns: (1fr, auto),
    table.header[Messung][Ergebnis],
    [Dauerlauf 5,9 h, Standard-Kernel], [21 392 533 Pakete, 0 Sendefehler, 0 Resyncs],
    [Aufwachen nach dem Soll (ohne Last)], [25 bis 50 µs bei 96,7 % der Pakete],
    [Treiber nach dem Soll (ohne Last)], [150 bis 200 µs bei 94,6 % der Pakete],
    [Unter `scp`, RT-Kernel, `-r 60`, eigene TX-Queue], [Treiber spätestens 0,62 ms nach dem Soll],
    [Im Dante Controller], [Erscheint als Sender, der AVIO spielt den Strom ab],
    [125 µs, 8 Kanäle, 48 und 96 kHz, allein auf dem Board], [8000 Pakete pro Sekunde ohne Resync],
  ),
  caption: [Messwerte von `rtp-tx`.],
)

== rtp-rx: empfangen und vermessen

`rtp-rx` holt das SDP aus SAP (`-n` mit einem Teil des Namens) oder aus einer Datei (`-f`), tritt der Gruppe bei und wertet jedes Paket aus. Auf Wunsch schreibt es das Audio in eine WAV-Datei (`-o`). Es nimmt L16 und L24 an, jede Paketzeit und Abtastrate, die das SDP nennt, und beachtet den Versatz in `a=mediaclk`. `decode_samples()` bringt beide Formate auf 24 Bit, die WAV-Datei hat deshalb immer 24 Bit.

#figure(
  diagram(
    spacing: (6mm, 6mm),
    node-stroke: 0.7pt,
    node-inset: 5pt,
    node-corner-radius: 2pt,
    node-shape: rect,
    edge-stroke: 0.9pt,
    label-size: 8pt,
    node((0, 0), align(center)[Socket \ #klein[Zeitstempel beim \ Empfang]], name: <sock>, width: 24mm),
    node((1, 0), align(center)[`parse_rtp()`], name: <parse>, width: 24mm),
    node((2, 0), align(center)[richtiger \ Strom? \ #klein[PT, SSRC]], name: <chk>, width: 22mm),
    node((3, 0), align(center)[`RtpStats` \ #klein[Folge, Jitter]], name: <stats>, width: 24mm),
    node((4, 0), align(center)[WAV \ #klein[Lücken als Stille]], name: <wav>, width: 24mm, fill: hell(farbe.rtp)),
    node((3, 1.1), align(center)[Paketalter \ #klein[`rtp_age_ns()`]], name: <age>, width: 24mm),
    edge(<sock>, <parse>, "-|>"),
    edge(<parse>, <chk>, "-|>"),
    edge(<chk>, <stats>, "-|>"),
    edge(<stats>, <wav>, "-|>"),
    edge(<chk>, <age>, "-|>"),
  ),
  caption: [Weg eines Pakets in `rtp-rx` (`apps/rtp-rx/main.cpp`).],
) <abb-rx>

*Folge der Pakete.* `RtpStats` (`core/rtp_stats.hpp`) setzt den Algorithmus aus RFC 3550, Anhang A.1 um. Jedes Paket bekommt einen Status: das erste, in Folge, nach einer Lücke, verspätet, doppelt oder ungültig. Sprünge bis 3000 Pakete vorwärts zählen als Verlust, bis 64 rückwärts als verspätet. Zwei ungültige Pakete hintereinander starten die Statistik an dieser Stelle neu. In die WAV-Datei kommen nur Pakete in Folge. Für fehlende Pakete schreibt `rtp-rx` Stille, damit die Datei ihre Länge behält, verspätete verwirft es.

*Jitter.* Der Jitter nach RFC 3550, Anhang A.8, misst, wie stark die Abstände der Ankunft schwanken, in Einheiten des Zeitstempels. Beim AVIO liegt er bei 0,009 ms.

*Paketalter.* Für jedes Paket rechnet `rtp-rx` die Empfangszeit auf die PTP-Zeit um (Zeitstempel des Kernels minus Versatz) und zieht die PTP-Zeit des ersten Samples ab. Beim AVIO sind das 1,08 bis 1,25 ms: 1 ms Paketlänge plus der Weg durchs Netz und den Kernel.

*Neue SSRC.* Startet der Sender neu, kommt der Strom mit einer neuen SSRC. `rtp-rx` wechselt auf sie, sobald die alte 500 ms lang still war, und beginnt die Statistik neu. Bis dahin zählen Pakete einer anderen SSRC als „wrong stream“. Die Regel steckt im Kernmodul `SsrcFilter` (`core/ssrc_filter.hpp`), das auch `rtp-play` nutzt. Pakete der fremden Quelle verlängern die Frist nicht, sonst könnte ein Störer die eigentliche Quelle nach deren Neustart dauerhaft aussperren.

*SAP bleibt offen.* `rtp-rx` hört weiter auf SAP und meldet, wenn sein Strom gelöscht, geändert oder neu angekündigt wird. Folgen kann es einer neuen Adresse noch nicht.

*Formate geprüft.* Gegen `rtp-tx` auf demselben Board (Multicast-Loopback, je 5 s) ging kein Paket verloren: L16 und L24, 2 und 8 Kanäle, Versatz 0x12345678 und 4 000 000 000, 250 µs, 333 µs, 4 ms und 96 kHz. Das Paketalter liegt jeweils knapp über der Paketzeit, bei 250 µs etwa bei 0,31 ms. Nur bei 125 µs mit 8 Kanälen fiel der Sender zurück, solange `rtp-rx` mitlief (@kap-echtzeit). Die Tabelle steht in `aes67/docs/aes67-konformitaet.md`.

Eine Zeile pro Sekunde fasst zusammen:

```
[   3 s] pkts 3001 lost 0 dup 0 late 0 ts-jump 0 drops 0 jitter 0.009 ms age 1.080/1.086/1.114 ms peak -3.0 -3.0 dBFS
```

`drops` zählt, was der Kernel verworfen hat, weil der Puffer des Sockets voll war (`SO_RXQ_OVFL`). `peak` ist der höchste Pegel je Kanal.

== rtp-play: abspielen

`rtp-play` spielt einen Strom über ALSA ab, mit fester Latenz zur PTP-Zeit: Das Sample der PTP-Zeit _t_ soll zur Zeit _t_ + _L_ am Ausgang sein, Standard _L_ = 10 ms.

=== Zwei Seiten einer Schleife

Eine Schleife mit `poll()` wartet auf zwei Dinge: Pakete am Socket und Platz im ALSA-Puffer (@abb-play-fluss).

#figure(
  diagram(
    spacing: (8mm, 9mm),
    node-stroke: 0.7pt,
    node-inset: 5pt,
    node-corner-radius: 2pt,
    node-shape: rect,
    edge-stroke: 0.9pt,
    label-size: 8pt,
    node((0, 0), align(center)[Socket], name: <sock>, width: 18mm),
    node((1, 0), align(center)[`parse_rtp()` \ #klein[L16/L24, 2 Kanäle]], name: <parse>, width: 26mm),
    node((2, 0), align(center)[*Abspielpuffer* \ #klein[nach Zeitstempel]], name: <buf>, width: 28mm, fill: hell(farbe.ptp)),
    node((3, 0), align(center)[*Resampler* \ #klein[kubisch, Dither 16 Bit]], name: <rs>, width: 24mm),
    node((4, 0), align(center)[ALSA \ #klein[`hw:CODEC`]], name: <alsa>, width: 20mm, fill: hell(farbe.usb)),
    node((2, 1), align(center)[*Ziel* \ #klein[PTP jetzt + _d_ − _L_]], name: <target>, width: 28mm),
    node((3, 1), align(center)[*Regler* \ #klein[PI, jede Sekunde]], name: <ctl>, width: 24mm),
    edge(<sock>, <parse>, "-|>", stroke: 0.9pt + farbe.rtp),
    edge(<parse>, <buf>, "-|>", stroke: 0.9pt + farbe.rtp),
    edge(<buf>, <rs>, "-|>"),
    edge(<rs>, <alsa>, "-|>", stroke: 0.9pt + farbe.usb),
    edge(<alsa>, (4, 1.75), (2, 1.75), <target>, "--", [Verzögerung _d_ (`snd_pcm_delay`)], label-side: left, label-pos: 0.5),
    edge(<target>, <buf>, "--", [Resync], label-side: left),
    edge(<target>, <ctl>, "--", [`err`]),
    edge(<ctl>, <rs>, "-|>", [Verhältnis], label-side: right),
  ),
  caption: [Datenfluss in `rtp-play` (`apps/rtp-play/main.cpp`). Oben der Weg der Samples, unten die Zeitrechnung: `err` ist die Leseposition minus Ziel, daraus springt die Leseposition beim Resync, und der Regler stellt das Verhältnis des Resamplers.],
) <abb-play-fluss>

*Seite des Netzes.* Jedes Paket wird gelesen und muss zur Quelle passen: Payload-Typ aus dem SDP und dieselbe SSRC wie bisher (`SsrcFilter`, wie bei `rtp-rx`). So mischen sich zwei Sender auf derselben Adresse nie im Puffer. Startet der Sender neu, übernimmt `rtp-play` die neue SSRC nach 500 ms Stille; einen Resync braucht es dafür nicht, denn mit `mediaclk:direct` passen auch die Zeitstempel der neuen Quelle. `RtpStats` zählt nebenbei die Verluste über die Sequenznummern. Dann wird das Paket mit `decode_samples()` aus L16 oder L24 auf 24 Bit gebracht, die beiden gewünschten Kanäle ausgewählt (`-c`, ein Mono-Strom geht auf beide Ausgänge) und an der Stelle seines Zeitstempels in den Abspielpuffer geschrieben.

*Seite der Ausgabe.* Hat ALSA Platz für eine Periode (48 Frames, 1 ms), passiert der Reihe nach:

+ `snd_pcm_delay()` liefert die Verzögerung _d_ bis zum Ausgang.
+ Das Ziel ist der RTP-Zeitstempel des Samples zur PTP-Zeit „jetzt + _d_ − _L_“. `err` ist die Leseposition minus Ziel, abzüglich der Verzögerung des Resamplers (3 Frames minus Bruchteil).
+ Ist `err` größer als die Resync-Grenze (10 ms), springt die Leseposition aufs Ziel.
+ Der Resampler bekommt genau so viele Frames aus dem Puffer, wie er für 48 Ausgangsframes braucht, meist 48, manchmal 47 oder 49.
+ Die Ausgabe wird mit Dither auf 16 Bit gekürzt und an ALSA geschrieben.

=== PTP-Zeit und Steps der Systemuhr <kap-programme-play-zeit>

`rtp-play` braucht die PTP-Zeit in jeder Periode. Es rechnet sie als Systemuhr minus Versatz zur PHC, denn die PHC zu lesen kostet unter RT etwa 20 µs (@kap-zeit). Den Versatz misst es jede Sekunde neu. Stellt `phc2sys` die Systemuhr per Step um, stimmt der alte Versatz bis zur nächsten Messung nicht mehr, und das Ziel springt um die Größe des Steps.

Beim ersten Kaltstart mit dem Dienst war das zu hören. `phc2sys` stellte die Systemuhr 20 s nach dem Beginn der Wiedergabe um 18,6 s. Das Ziel sprang um −18 646 ms, `rtp-play` machte einen Resync, und bei der nächsten Messung des Versatzes sprang es um +18 646 ms zurück: zwei Resyncs, 332 verspätete Pakete, 0,33 s Stille.

Seit Polenta 0.1.0 liest `rtp-play` in seiner Schleife einen `ClockStepDetector`. Das ist derselbe `timerfd` mit `TFD_TIMER_CANCEL_ON_SET`, den `rtp-tx` schon hatte, jetzt in der Plattformschicht. Sein Dateideskriptor steht nicht im `poll()`, `rtp-play` liest ihn nach jedem Aufwachen ohne Blockieren. Meldet er einen Step, misst `rtp-play` den Versatz sofort neu und meldet `system clock was set, PTP offset measured again`. Die Zusammenfassung am Ende zählt die Steps (`clock steps`).

#entscheidung(
  [Versatz bei jedem Step sofort neu messen],
  lage: [`rtp-play` rechnete nach einem Step der Systemuhr bis zu einer Sekunde mit dem alten Versatz und machte zwei Resyncs.],
  optionen: [Den Versatz öfter messen, etwa jede Periode; die PHC direkt lesen; Steps über einen `timerfd` erkennen; `rtp-play` erst nach `phc2sys` starten.],
  wahl: [Den `ClockStepDetector` aus `rtp-tx` in die Plattformschicht ziehen und in beiden Programmen nutzen.],
  beleg: [Der Kernel meldet jeden Step, auch einen mit `date -s`. Die Messung kostet nur dann etwas, wenn wirklich ein Step kam. Die PHC in jeder Periode zu lesen kostet 20 µs pro Millisekunde. Ein späterer Start hilft nicht beim Neustart des AVIO, der ebenfalls Steps auslöst. Mit `date -s` und `phc2sys` getestet: alle Steps erkannt, 0 Resyncs.],
)

=== Dither beim Kürzen auf 16 Bit <kap-programme-dither>

Der UCA202 nimmt nur 16 Bit an. Schneidet man die unteren 8 Bit einfach ab, hängt der Fehler vom Signal ab. Bei leisen Tönen wird er zu einer Verzerrung mit Obertönen statt zu einem gleichmäßigen Rauschen. Dither addiert vor dem Runden ein kleines Zufallssignal, dann ist der Fehler vom Signal unabhängig und klingt wie leises Rauschen.

`Dither16` (`core/pcm.hpp`) nutzt TPDF-Dither: die Differenz zweier gleichverteilter Zufallszahlen, zusammen ±1 LSB der 16-Bit-Stufe, also ±256 in der 24-Bit-Skala. Danach wird gerundet und auf den Bereich von 16 Bit begrenzt. Die Zufallszahlen kommen aus einem Xorshift-Generator mit 32 Bit Zustand, der keinen Speicher anfordert und pro Zahl nur drei Schiebeoperationen braucht. `rtp-play` dithert vor ALSA, `rtp-tx` beim Senden in L16. Der Test prüft, dass der Fehler höchstens 1 LSB beträgt, im Mittel null ist und nur einen Teil der Samples ändert.

#entscheidung(
  [TPDF-Dither ohne Noise Shaping],
  lage: [Die erste Fassung schnitt beim Kürzen auf 16 Bit einfach ab. Seit L16 als Sendeformat dazukam, kürzt auch `rtp-tx`.],
  optionen: [Abschneiden; Rechteck-Dither (RPDF, ±0,5 LSB, die Stärke des Rauschens hängt dann noch vom Signal ab); TPDF; TPDF mit Noise Shaping (schiebt das Rauschen zu hohen Frequenzen, braucht ein Filter mit Zustand pro Kanal).],
  wahl: [TPDF. Es ist die einfachste Form, bei der Mittelwert und Stärke des Fehlers nicht vom Signal abhängen, und kostet pro Sample zwei Zufallszahlen.],
  beleg: [Test `test-pcm`; `rtp-play` lief damit fehlerfrei mit L16 und L24 (Laborbuch, Abschnitt 8).],
)

=== Der Abspielpuffer

#figure(
  cetz.canvas(length: 1cm, {
    import cetz.draw: *
    rect((0, 0), (12, 0.8), stroke: 0.7pt + luma(90))
    rect((0, 0), (2.1, 0.8), fill: hell(farbe.rtp), stroke: none)
    for x in range(1, 12) { line((x, 0), (x, 0.8), stroke: 0.3pt + luma(170)) }
    rect((0, 0), (12, 0.8), stroke: 0.7pt + luma(90))
    line((0, -0.2), (0, 1.25), stroke: 1.4pt + farbe.ptp)
    content((0, 1.5), text(size: 8pt, fill: farbe.ptp)[Leseposition])
    line((2.1, -0.2), (2.1, 1.25), stroke: 1pt + farbe.rtp)
    content((2.1, 1.5), text(size: 8pt, fill: farbe.rtp)[Ende der neuesten Daten], anchor: "west")
    content((1.05, 0.4), text(size: 7.5pt)[Vorrat])
    content((7, 0.4), text(size: 8pt)[noch leer: Pakete, die erst kommen])
    line((0, -0.55), (12, -0.55), stroke: 0.7pt, mark: (start: "|", end: "|"))
    content((6, -0.85), text(size: 8pt)[Fenster: 8192 Frames = 171 ms])
    content((-0.2, 0.4), text(size: 8pt)[verspätet], anchor: "east")
    content((12.2, 0.4), text(size: 8pt)[zu früh], anchor: "west")
  }),
  caption: [Das Fenster des Abspielpuffers. Pakete vor der Leseposition sind verspätet, Pakete hinter dem Fenster zu früh; beide werden verworfen. Der Vorrat (`fill`) liegt bei 10 ms Latenz bei 1,5 bis 2,7 ms.],
) <abb-puffer>

Der Puffer (`core/playout.hpp`) ist ein Ring mit 8192 Frames. Ein Paket landet an der Stelle seines Zeitstempels modulo 8192. Weil 8192 eine Zweierpotenz ist, bleibt diese Stelle auch beim Überlauf des Zeitstempels bei 2#super[32] stetig. Was gelesen wird, wird geleert. Bleibt ein Paket aus, kommt an seiner Stelle Stille heraus, ohne dass jemand sie einfügen muss. Ein Feld mit Flags merkt sich, welche Frames Daten haben. Daraus zählt `rtp-play` die stillen Frames, und die Anlaufphase prüft, ob die nächste Periode vollständig ist.

=== Zustände <kap-programme-play-zustaende>

#figure(
  diagram(
    spacing: (16mm, 9mm),
    node-stroke: 0.7pt,
    node-inset: 6pt,
    node-corner-radius: 4pt,
    node-shape: rect,
    edge-stroke: 0.9pt,
    label-size: 8pt,
    node((0, 0), align(center)[*Anlauf* \ #klein[Ausgabe still, \ Leseposition = Ziel]], name: <warm>, width: 32mm, fill: hell(farbe.ptp)),
    node((1.6, 0), align(center)[*Wiedergabe* \ #klein[Strom am Ausgang]], name: <play>, width: 32mm, fill: hell(farbe.rtp)),
    node((0.8, 1.4), align(center)[*Gerät weg* \ #klein[jede Sekunde neu öffnen]], name: <lost>, width: 32mm, fill: hell(farbe.sap)),
    edge(<warm>, <play>, "-|>", bend: 18deg, [Verzögerung stabil, \ Periode vollständig]),
    edge(<play>, <warm>, "-|>", bend: 18deg, [Underrun, Stillstand], label-side: left),
    edge(<play>, <lost>, "-|>", [`DISCONNECTED`], label-side: left),
    edge(<lost>, <warm>, "-|>", [wieder da], label-side: left),
  ),
  caption: [Zustände von `rtp-play`.],
) <abb-zustaende>

*Start.* Bevor die Schleife beginnt, öffnet `rtp-play` das ALSA-Gerät und die PHC, sperrt seinen Speicher (`mlockall`) und setzt die Priorität. Erst danach tritt es der Gruppe bei. Bis Polenta 0.1.0 war es umgekehrt: Der Socket nahm schon Pakete an, während die langsamen Schritte liefen. Beim Booten, mit kaltem Seiten-Cache und viel Last, dauerten sie länger, als der Puffer des Sockets reicht (`rmem_default` 180 KB, etwa 80 Pakete). So gingen bei jedem Boot 7 bis 34 Pakete verloren, von Hand gestartet keines. Die Zahl der verlorenen Pakete war jedes Mal gleich den `RcvbufErrors` in `/proc/net/snmp`; ein Messskript beim Booten legte die Verluste in die erste Sekunde nach dem Beitritt. Seit 0.1.1 gehen beim Booten keine Pakete mehr verloren.

*Anlauf.* Beim Start füllt `rtp-play` den ALSA-Puffer mit Stille, das startet die Wiedergabe. In den ersten Perioden wächst `snd_pcm_delay` von 2 bis 3 ms auf 7 ms, weil `snd-usb-audio` seine USB-Warteschlange füllt. Solange bleibt die Ausgabe still, und die Leseposition folgt dem Ziel. Umgeschaltet wird, wenn die Verzögerung 8 Perioden lang nicht mehr gewachsen ist und die nächste Periode vollständig im Puffer liegt. Das dauert meist 14 Perioden.

*Stillstand.* Nimmt ALSA 100 ms lang keine Daten, gilt die Ausgabe als stehend: `rtp-play` meldet den Zustand von ALSA und startet die Ausgabe neu. Meldet ALSA mehr als zehnmal hintereinander „bereit“, ohne dass geschrieben wird, wartet die Schleife 1 ms. Ohne diese Bremse liefe sie mit hoher Priorität im Kreis, und der Watchdog setzte das Board zurück. Das ist einmal passiert.

*Gerät weg.* Meldet ALSA `DISCONNECTED`, etwa nach einem Spannungseinbruch am USB-Port, schließt `rtp-play` das Gerät und versucht jede Sekunde, es neu zu öffnen. Pakete nimmt es weiter an. Ist das Gerät zurück, folgt der Anlauf.

=== Der Regelkreis

#figure(
  diagram(
    spacing: (9mm, 7mm),
    node-stroke: 0.7pt,
    node-inset: 5pt,
    node-corner-radius: 2pt,
    node-shape: rect,
    edge-stroke: 0.9pt,
    label-size: 8pt,
    node((0, 0), align(center)[`err` \ #klein[Mittel je Sekunde, \ ±0,5 ms begrenzt]], name: <err>, width: 28mm),
    node((1, 0), align(center)[*PI-Regler* \ #klein[_T_ = 10 s, _ζ_ = 0,7]], name: <pi>, width: 26mm),
    node((2, 0), align(center)[Resampler \ #klein[Schritt = 1 + _u_]], name: <rs>, width: 26mm),
    node((3, 0), align(center)[Verbrauch \ des Puffers], name: <use>, width: 24mm),
    node((3, 1.2), align(center)[Takt des Adapters \ #klein[+43 ppm gegen PTP]], name: <dist>, width: 30mm, fill: hell(farbe.quarz)),
    edge(<err>, <pi>, "-|>"),
    edge(<pi>, <rs>, "-|>", [_u_]),
    edge(<rs>, <use>, "-|>"),
    edge(<dist>, <use>, "-|>", [Störung]),
    edge(<use>, (3, -0.9), (0, -0.9), <err>, "-|>", [Leseposition gegen Ziel]),
  ),
  caption: [Regelkreis gegen die Drift. Gestörte Sekunden (Resync, Anlauf, Gerät weg) gehen nicht in den Regler.],
) <abb-regler>

Ohne Regler läuft die Leseposition dem Ziel davon, um den Taktunterschied zwischen Adapter und PTP (43 ppm, gemessen über 30 min). Der Regler (`DriftController` in `core/resampler.hpp`) beobachtet einmal pro Sekunde das Mittel von `err` und stellt das Verhältnis des Resamplers ein (@abb-regler):

$ u = -(k_p dot e + k_i dot integral e dif t), #h(2em) k_i = omega^2, #h(1em) k_p = 2 zeta omega, #h(1em) omega = 1 / T $

Mit _T_ = 10 s und _ζ_ = 0,7 schwingt er in etwa 12 s auf −43 ppm ein, `err` erreicht dabei höchstens etwa 0,25 ms. Der I-Anteil lernt den Taktunterschied, der P-Anteil zieht `err` auf null. _u_ ist auf ±500 ppm begrenzt.

Zwei Schutzmaßnahmen kamen nach einem Test mit absichtlich gestörtem USB dazu. Sekunden mit Resync, Anlauf oder Geräteverlust gehen nicht in den Regler, und sein Eingang ist auf ±0,5 ms begrenzt. Sonst trieben große Sprünge das Integral an die Grenze. Und liegt die nächste Periode 10 Perioden lang nicht vollständig im Puffer, während die Leseposition mehr als 0,5 ms vor dem Ziel liegt, springt sie aufs Ziel. Vorher führte genau das nach einer Störung zu 14 s Stille.

#entscheidung(
  [Latenz zur PTP-Zeit statt Füllstand des Puffers],
  lage: [Ein Empfänger kann auf einen festen Füllstand seines Puffers regeln oder auf eine feste Verzögerung zur PTP-Zeit.],
  optionen: [Füllstand halten (einfach, aber die Verzögerung hängt dann von Netz und Treiber ab); Ausgabezeitpunkt = PTP-Zeit des Samples + Latenz.],
  wahl: [Feste Latenz zur PTP-Zeit, mit `snd_pcm_delay` als Maß für den Weg durch ALSA und USB.],
  beleg: [So spielen zwei Empfänger mit gleicher Latenz gleichzeitig, und die Latenz ist eine bekannte Zahl (Kapitel 1). Über eine Stunde blieb das Mittel von `err` je Sekunde zwischen −0,07 und +0,04 ms.],
)

#entscheidung(
  [Drift mit Resampler und Regler ausgleichen],
  lage: [Der Adapter folgt dem Quarz des BBB, nicht PTP. Sein Takt lässt sich nicht stellen: Er ist ein `ADAPTIVE`-Gerät am USB-Rahmentakt.],
  optionen: [Samples einfügen oder weglassen (einfach, aber hörbar); den Takt des Geräts an PTP koppeln (geht mit diesem Adapter nicht); die Abtastrate in Software wandeln.],
  wahl: [Kubischer Resampler im Kern, dessen Verhältnis ein PI-Regler einstellt. Er braucht keine Bibliothek und läuft später auch auf dem STM32.],
  beleg: [Eine Stunde mit 10 ms Latenz ohne Stille und ohne Resync, `ratio` −42,9 ppm bei einem gemessenen Taktunterschied von 43 ppm (Laborbuch, Abschnitt 7).],
)

=== Optionen und Messwerte

```
rtp-play [-i eth0] [-n name | -f file.sdp] [-D hw:CODEC] [-l ms] [-c first]
         [-P frames] [-B periods] [-R ms] [-T s] [-d seconds] [-r prio]
```

Standard: Latenz 10 ms, Perioden von 48 Frames, 4 Perioden im ALSA-Puffer, Resync ab 10 ms, Zeitkonstante des Reglers 10 s (`-T 0` schaltet ihn ab). Auf dem Board läuft `rtp-play` mit `-r 70`, seit Image 0.3.0 als Dienst, der es beim Booten startet und nach einem Ende neu startet (@kap-plattform-dienst). `-c` wählt den ersten von zwei Kanälen, bei einem Strom mit 8 Kanälen etwa `-c 6` für die Kanäle 7 und 8.

*Latenz und Paketzeit.* Ein Paket ist bei der Ankunft schon so alt wie seine Paketzeit, dazu kommen etwa 7 ms in ALSA und USB. Die Latenz muss deshalb größer sein als Paketzeit + 7 ms, mit etwas Reserve. Bei 1 ms reichen die 10 ms der Voreinstellung. Bei 4 ms waren 12 ms zu wenig (1486 von 5003 Paketen teilweise verspätet), 20 ms gingen fehlerfrei. Seit Polenta 0.1.0 warnt `rtp-play` einmal, wenn die Latenz unter Paketzeit + gemessener Verzögerung der Ausgabe + 1 ms liegt. Es rechnet mit der gemessenen Verzögerung, nicht mit festen 7 ms; ein anderer Adapter kann mehr oder weniger puffern. Die Warnung kommt, sobald die Ausgabe läuft, oder wenn sie nach 2000 Perioden immer noch anläuft. Bei 1 ms Paketzeit warnte es bei 8 und 8,5 ms, bei 10 ms nicht.

#figure(
  table(
    columns: (1fr, auto),
    table.header[Messung][Ergebnis],
    [Drift ohne Regler, 30 min], [43,12 ppm, Abweichung von der Geraden ±0,033 ms],
    [Eine Stunde mit Regler, 10 ms Latenz], [0 Stille, 0 Underruns, 0 Resyncs, `ratio` −42,89 ppm],
    [Mittel von `err` je Sekunde (1 h)], [−0,070 bis +0,037 ms],
    [Sechs Starts hintereinander], [0 verspätete Pakete, 0 Stille],
    [Gerät getrennt und wieder angebunden], [nach 5 s wieder da, danach ohne Stille],
    [Langzeitlauf, 11 h 55 min], [42 916 007 Pakete, 0 verspätet, 0 Stille, 0 Underruns, 0 Resyncs],
    [L16 und L24, 1 ms, 2 und 8 Kanäle, Versatz ungleich 0], [0 verspätet, 0 Stille, 0 Underruns],
    [4 ms, Latenz 20 ms / 12 ms], [fehlerfrei / 1486 von 5003 Paketen teilweise verspätet],
    [250 und 333 µs, Sender auf demselben Board], [Underruns, Stille, Resyncs (@kap-echtzeit)],
    [Neustart des Senders (neue SSRC)], [Wechsel nach 1,06 s Stille, 0 verspätet, 0 Underruns, kein Resync],
    [Zweiter Sender auf derselben Adresse], [alle 5999 fremden Pakete abgewiesen],
    [Als Dienst nach dem Booten, 149 s], [19 Pakete verloren in den ersten Sekunden, danach keines; 0 Underruns],
    [Als Dienst nach dem Booten, Beitritt zur Gruppe zuletzt (seit Polenta 0.1.1), vier Boots], [0 Pakete verloren, 0 `RcvbufErrors`],
    [Kaltstart, Step der Systemuhr um 18,6 s (0.3.0)], [2 Resyncs, 332 verspätet, 0,33 s Stille],
    [Steps mit `date -s` und `phc2sys` (seit Polenta 0.1.0)], [alle erkannt, 0 Resyncs, 0 Stille],
  ),
  caption: [Messwerte von `rtp-play`.],
)

#fragen(
  [Warum sendet `rtp-tx` ein Paket erst, wenn die PTP-Zeit das Sample nach seinem letzten erreicht hat?],
  [Wozu braucht `rtp-tx` neben `clock_nanosleep` noch einen `timerfd`?],
  [Woran erkennt `rtp-rx` einen Paketverlust, und warum schreibt es dann Stille in die WAV-Datei?],
  [Warum kommt im Abspielpuffer ein verlorenes Paket als Stille heraus, ohne dass jemand Stille einfügt?],
  [Warum wächst `snd_pcm_delay` in den ersten Perioden, und was hätte das ohne Anlaufphase zur Folge?],
  [Welche Größe regelt der Regler, welche stellt er, und was ist die Störung?],
)
