#import "../vorlage.typ": *

= Senden, Empfangen, Wiedergabe <kap-programme>

Drei Programme bilden den Kern der Anwendung: `rtp-tx` sendet einen Strom, `rtp-rx` empfängt und vermisst einen, `rtp-play` spielt einen ab. Dieses Kapitel beschreibt ihre Abläufe so, wie sie im Code stehen. Die Zahlen stammen aus dem Laborbuch, Abschnitte 4, 6 und 7.

== rtp-tx: senden

`rtp-tx` sendet je Kanal einen Sinuston als AES67-Strom und kündigt ihn per SAP an. Kanal _c_ (ab 1 gezählt) bekommt _c_ mal die Grundfrequenz, also 440 Hz links und 880 Hz rechts, bei −12 dBFS.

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

Die Schleife (@abb-tx-schleife) läuft einmal pro Paket, also 1000-mal pro Sekunde:

+ *Soll berechnen und prüfen.* Liegt der Sollzeitpunkt mehr als 10 ms in der Zukunft oder mehr als 200 ms in der Vergangenheit, ist die PTP-Zeit gesprungen. Dann misst `rtp-tx` den Versatz neu und beginnt am nächsten Paketrand der aktuellen Zeit (Resync).
+ *Schlafen.* Der Sollzeitpunkt auf der Systemuhr wird in einen Zeitpunkt auf `CLOCK_MONOTONIC` umgerechnet, und `clock_nanosleep()` schläft bis dahin. MONOTONIC wird dazu zwischen zwei Lesungen der Systemuhr gelesen. Liegen diese mehr als 5 µs auseinander, hat ein Interrupt dazwischen gelegen, und `rtp-tx` liest neu.
+ *Step prüfen.* Ein `timerfd` mit `TFD_TIMER_CANCEL_ON_SET`, ein Jahr in die Zukunft gestellt, meldet jeden Step der Systemuhr. Dann misst `rtp-tx` den Versatz neu. Ändert sich die PTP-Zeit dabei um weniger als 100 ms, läuft der Strom ohne Sprung weiter, sonst folgt ein Resync.
+ *Senden.* Samples berechnen (`SineSource`), in L24 wandeln, Kopf davor, `send()`. Der Socket hat DSCP 34, TTL 32 und `SO_PRIORITY` 5 für die eigene TX-Queue.
+ *Sendezeitstempel holen.* Der Kernel meldet über die Fehler-Queue des Sockets (`SO_TIMESTAMPING` mit `OPT_ID`), wann der Treiber jedes Paket an die Hardware gegeben hat. Ein Ring merkt sich die Sollzeit der letzten 256 Pakete, so passt jeder Zeitstempel zu seinem Paket.
+ *Nebenbei.* Jede Sekunde misst `rtp-tx` den Versatz und gibt eine Zeile aus. Alle 30 s kündigt es per SAP an und fragt `ptp4l` nach dem Grandmaster. Wechselt der, steigt die Version im SDP, und es geht sofort eine neue Ankündigung hinaus. Beim Beenden schickt es eine SAP-Löschung.

#entscheidung(
  [Schlafen mit `clock_nanosleep` auf MONOTONIC, Steps über `timerfd` erkennen],
  lage: [Die erste Fassung schlief mit einem `timerfd` auf der Systemuhr, der bei einem Step abbricht. Unter PREEMPT_RT laufen solche Timer aber im Thread `ktimers/0` mit SCHED_FIFO 1 ab: `rtp-tx` mit FIFO 60 wachte unter Last bis zu 2,2 ms zu spät auf.],
  optionen: [`ktimers/0` höher stellen (alle weichen Timer aller Prozesse liefen dann mit hoher Priorität); `clock_nanosleep` auf der Systemuhr (ein Step zurück verlängert den Schlaf um den Sprung); `clock_nanosleep` auf MONOTONIC mit getrennter Erkennung von Steps.],
  wahl: [`clock_nanosleep` auf MONOTONIC. Aus einer Echtzeit-Task bekommt dieser Schlaf automatisch einen harten Timer. Der `timerfd` dient nur noch als Melder für Steps.],
  beleg: [Der späteste Wake sank von 2,2 ms auf 0,24 ms unter `scp` und auf 0,07 ms ohne Last. Die Probe mit `date -s` zeigt, dass Steps weiter erkannt werden (Laborbuch, Abschnitt 6).],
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
  ),
  caption: [Messwerte von `rtp-tx`.],
)

== rtp-rx: empfangen und vermessen

`rtp-rx` holt das SDP aus SAP (`-n` mit einem Teil des Namens) oder aus einer Datei (`-f`), tritt der Gruppe bei und wertet jedes Paket aus. Auf Wunsch schreibt es das Audio in eine WAV-Datei (`-o`).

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

*Neue SSRC.* Startet der Sender neu, kommt der Strom mit einer neuen SSRC. `rtp-rx` wechselt auf sie, sobald die alte 500 ms lang still war, und beginnt die Statistik neu.

*SAP bleibt offen.* `rtp-rx` hört weiter auf SAP und meldet, wenn sein Strom gelöscht, geändert oder neu angekündigt wird. Folgen kann es einer neuen Adresse noch nicht.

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
    node((1, 0), align(center)[`parse_rtp()` \ #klein[L24, 2 Kanäle]], name: <parse>, width: 26mm),
    node((2, 0), align(center)[*Abspielpuffer* \ #klein[nach Zeitstempel]], name: <buf>, width: 28mm, fill: hell(farbe.ptp)),
    node((3, 0), align(center)[*Resampler* \ #klein[kubisch, 16 Bit]], name: <rs>, width: 24mm),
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

*Seite des Netzes.* Jedes Paket wird gelesen, die beiden gewünschten Kanäle ausgewählt (`-c`, ein Mono-Strom geht auf beide Ausgänge) und an der Stelle seines Zeitstempels in den Abspielpuffer geschrieben.

*Seite der Ausgabe.* Hat ALSA Platz für eine Periode (48 Frames, 1 ms), passiert der Reihe nach:

+ `snd_pcm_delay()` liefert die Verzögerung _d_ bis zum Ausgang.
+ Das Ziel ist der RTP-Zeitstempel des Samples zur PTP-Zeit „jetzt + _d_ − _L_“. `err` ist die Leseposition minus Ziel, abzüglich der Verzögerung des Resamplers (3 Frames minus Bruchteil).
+ Ist `err` größer als die Resync-Grenze (10 ms), springt die Leseposition aufs Ziel.
+ Der Resampler bekommt genau so viele Frames aus dem Puffer, wie er für 48 Ausgangsframes braucht, meist 48, manchmal 47 oder 49.
+ Die Ausgabe wird auf 16 Bit gekürzt und an ALSA geschrieben.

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

=== Zustände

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
/data/rtp-play [-i eth0] [-n name | -f file.sdp] [-D hw:CODEC] [-l ms] [-c first]
               [-P frames] [-B periods] [-R ms] [-T s] [-d seconds] [-r prio]
```

Standard: Latenz 10 ms, Perioden von 48 Frames, 4 Perioden im ALSA-Puffer, Resync ab 10 ms, Zeitkonstante des Reglers 10 s (`-T 0` schaltet ihn ab). Auf dem Board läuft `rtp-play` mit `-r 70`.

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
