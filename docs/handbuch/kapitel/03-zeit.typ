#import "../vorlage.typ": *

= Zeit auf dem BBB <kap-zeit>

Alles in AES67 hängt an der PTP-Zeit. Dieses Kapitel zeigt, wie sie auf den BBB kommt, in welchen Uhren sie dort steckt und wie die Programme sie lesen. Dazu gehört ein Sonderfall, der viele Entscheidungen geprägt hat: Der AVIO zählt seine Zeit ab dem Einschalten, und bei jedem Neustart springt sie zurück.

== Die Uhren

#figure(
  table(
    columns: (auto, 1fr, auto),
    table.header[Uhr][Was sie zählt][Wer sie stellt],
    [PHC `/dev/ptp0`], [Die Hardware-Uhr im Netzwerkteil (CPTS). Sie läuft auf der Zeit des Grandmasters, bei ARB also ab dem Einschalten des AVIO.], [`ptp4l`: Frequenz und Step],
    [`CLOCK_REALTIME`], [Die Systemuhr: PHC plus 10#super[9] s. Das Datum lautet deshalb 2001-09-09 plus die Laufzeit des AVIO.], [`phc2sys`: Frequenz und Step],
    [`CLOCK_MONOTONIC`], [Zeit seit dem Start des BBB. Sie bekommt dieselbe Frequenzkorrektur wie die Systemuhr, springt aber nie.], [Kernel],
    [`CLOCK_TAI`], [Wie `CLOCK_REALTIME`, der Kernel kennt keinen TAI-Versatz (bei ARB meldet der Grandmaster keinen).], [Kernel],
    [RTC], [Uhr des AM335x ohne Batterie. Nach einer Stromunterbrechung beginnt sie bei 2000-01-01.], [beim Herunterfahren],
  ),
  caption: [Die Uhren auf dem BBB.],
)

Eine Momentaufnahme mit `clock-info` zeigt, wie sie zusammenhängen:

```
CLOCK_REALTIME     1000013679.277443400 s
CLOCK_TAI          1000013679.277673889 s
CLOCK_MONOTONIC          5887.801866897 s
PHC                     13679.278627035 s
RTP timestamp at 48 kHz (offset 0): 102105300
REALTIME - PHC   clock_gettime 1000000000000026145 ns (delay 52123 ns)
                 ioctl         1000000000000011938 ns (delay 20541 ns)
```
#text(size: 9pt, fill: luma(80))[Die letzte Zeile ist zum Druck umbrochen.]

Der AVIO lief seit 13 679 s (3,8 h), der BBB seit 5888 s. Die Systemuhr liegt genau 10#super[9] s vor der PHC. Der RTP-Zeitstempel zu dieser Zeit ist ⌊13 679,28 · 48 000⌋ modulo 2#super[32].

== Die Kette

#figure(
  diagram(
    spacing: (14mm, 11mm),
    node-stroke: 0.7pt,
    node-inset: 6pt,
    node-corner-radius: 3pt,
    node-shape: rect,
    edge-stroke: 0.9pt,
    label-size: 8pt,
    node((0, 0), align(center)[*AVIO* \ #klein[Grandmaster, \ eigener Quarz]], name: <gm>, width: 26mm,
      fill: hell(farbe.ptp)),
    node((1, 0), align(center)[*CPTS* \ #klein[PHC `/dev/ptp0`]], name: <phc>, width: 27mm),
    node((1, 1.4), align(center)[*ptp4l* \ #klein[FIFO 40]], name: <ptp4l>, width: 24mm),
    node((2, 0), align(center)[*Systemuhr* \ #klein[`CLOCK_REALTIME` \ = PHC + 10#super[9] s]], name: <rt>,
      width: 30mm),
    node((2, 1.4), align(center)[*phc2sys* \ #klein[FIFO 40]], name: <phc2sys>, width: 24mm),
    node((3, 0), align(center)[*Programme* \ #klein[`rtp-rx`, `rtp-tx`, \ `rtp-play`]], name: <app>, width: 28mm,
      fill: hell(farbe.rtp)),
    node((3, 1.4), align(center)[`CLOCK_MONOTONIC` \ #klein[springt nie]], name: <mono>, width: 30mm,
      stroke: (paint: luma(120), dash: "dashed")),
    edge(<gm>, <phc>, "-|>", stroke: 0.9pt + farbe.ptp, [PTP]),
    edge(<phc>, <ptp4l>, "-|>", bend: 35deg, [Zeitstempel], label-side: left),
    edge(<ptp4l>, <phc>, "-|>", bend: 35deg, [Frequenz, \ Step], label-side: left),
    edge(<phc>, <phc2sys>, "-|>", [lesen], label-side: left),
    edge(<phc2sys>, <rt>, "-|>", [Frequenz, \ Step], label-side: right),
    edge(<rt>, <mono>, "--", [gleiche \ Frequenz], label-side: left),
    edge(<rt>, <app>, "-|>", [Uhrzeit]),
    edge(<phc>, <app>, "--", bend: 28deg, [Versatz zur Systemuhr messen, jede Sekunde], label-side: left),
  ),
  caption: [Wie die PTP-Zeit vom AVIO zu den Programmen kommt. Zwei Regelkreise: `ptp4l` stellt die PHC nach dem Grandmaster, `phc2sys` die Systemuhr nach der PHC.],
) <abb-uhrenkette>

Zwei Regelkreise arbeiten hintereinander (@abb-uhrenkette). `ptp4l` vergleicht die Zeitstempel der CPTS mit denen des Grandmasters und stellt die PHC nach, meist über die Frequenz, bei großem Versatz per Step. `phc2sys` liest PHC und Systemuhr fast gleichzeitig und stellt die Systemuhr ebenso nach, über `clock_adjtime()`. Die Programme lesen die Systemuhr und messen den Versatz zur PHC selbst nach (@kap-zeit-programme).

== ptp4l

`ptp4l` aus linuxptp ist der PTP-Client. Er läuft als Dienst (`/etc/init.d/ptp4l`, Start S20) mit SCHED_FIFO 40: über normalen Prozessen, unter den Interrupt-Threads (50), die ihm die Pakete liefern. Die Konfiguration `/etc/linuxptp/ptp4l.conf` kommt aus `meta-bbb/recipes-connectivity/linuxptp/files/`:

#figure(
  table(
    columns: (auto, 1fr),
    table.header[Einstellung][Bedeutung],
    [`clientOnly 1`], [Der BBB folgt nur, er wird nie Grandmaster.],
    [`priority1 255`], [Schlechtester Wert für den BMCA, zur Sicherheit zusätzlich.],
    [`dscp_event 46`, `dscp_general 46`], [Eigene Nachrichten (Delay_Req) mit DSCP 46 senden, wie AES67 empfiehlt.],
    [`summary_interval 6`], [Eine Zusammenfassung alle 2#super[6] s = 64 s ins Syslog statt einer Zeile pro Sync.],
    [`step_threshold 0.01`], [Ab 10 ms Versatz per Step stellen statt über die Frequenz ziehen (siehe unten).],
    [`[eth0]`], [Die Schnittstelle. Hardware-Zeitstempel sind Standard (`time_stamping hardware`).],
  ),
  caption: [Die Konfiguration von `ptp4l`.],
)

Eine Zusammenfassung im Syslog sieht so aus:

```
ptp4l: [5849.021] rms 54 max 300 freq +42745 +/- 68 delay 7100 +/- 23
```

`rms` und `max` sind der Versatz der PHC zum Grandmaster in ns. `delay` ist die mittlere Laufzeit zum Grandmaster in ns, hier 7,1 µs. `freq` ist die Ausgabe des Reglers in ppb. Vorsicht beim Vorzeichen: linuxptp wendet sie umgekehrt an (`clockadj_set_freq(c->clkid, -adj)` in `clock.c`). +42 745 ppb heißt also: Die PHC wird um 42,7 ppm gebremst, der Quarz des BBB läuft gegenüber dem AVIO so viel zu schnell. Genau diesen Wert hat später der Regler von `rtp-play` gefunden.

#entscheidung(
  [Step-Schwelle 10 ms für `ptp4l` und `phc2sys`],
  lage: [Nach einem Neustart des AVIO lag die PHC 44 027 s daneben. linuxptp stellt standardmäßig nur beim Start per Step (`step_threshold 0.0`), danach zieht es über die Frequenz nach. Die CPTS schafft höchstens 1000 ppm, für 44 027 s wären das etwa 1,4 Jahre.],
  optionen: [Steps nur beim Start (Standard); Steps ab einer Schwelle; `ptp4l` bei jedem Neustart des AVIO neu starten.],
  wahl: [`step_threshold 0.01` in `ptp4l.conf`, `-S 0.01` für `phc2sys`. Die Schwelle liegt weit über dem größten Versatz im Betrieb (0,29 ms unter voller Netzlast) und weit unter jedem Sprung durch einen Neustart.],
  beleg: [Mit der Schwelle stellt `ptp4l` die PHC sofort um und ist nach einer Minute wieder bei 39 ns rms. Laborbuch, Abschnitt 5, „Neustart des AVIO“.],
)

== phc2sys

`phc2sys` stellt die Systemuhr nach der PHC. Es läuft als Dienst (`/etc/init.d/phc2sys`, Start S30), ebenfalls mit SCHED_FIFO 40:

```
phc2sys -s eth0 -c CLOCK_REALTIME -w -O 1000000000 -S 0.01 -u 60
```

#figure(
  table(
    columns: (auto, 1fr),
    table.header[Option][Bedeutung],
    [`-s eth0`], [Quelle ist die PHC von `eth0`.],
    [`-c CLOCK_REALTIME`], [Ziel ist die Systemuhr.],
    [`-w`], [Warten, bis `ptp4l` synchron ist, und den UTC-Versatz vom Grandmaster holen (bei ARB: 0).],
    [`-O 1000000000`], [Fester Versatz: Systemuhr = PHC + 10#super[9] s.],
    [`-S 0.01`], [Ab 10 ms per Step stellen, wie bei `ptp4l`.],
    [`-u 60`], [Eine Zusammenfassung pro 60 Messungen, also eine pro Minute.],
  ),
  caption: [Die Optionen von `phc2sys`.],
)

#entscheidung(
  [Systemuhr mit festem Versatz von 10#super[9] s],
  lage: [Bei ARB beginnt die PTP-Zeit beim Einschalten des AVIO. Läuft der AVIO kürzer als der BBB, müsste `phc2sys` die Systemuhr unter `CLOCK_MONOTONIC` stellen. Das lehnt der Kernel ab (`timekeeping_inject_offset()` in `kernel/time/timekeeping.c`): `phc2sys` meldete `failed to step clock: Invalid argument` und versuchte es alle 2 s neu.],
  optionen: [Systemuhr gar nicht stellen und überall die PHC lesen; die Systemuhr mit festem Versatz stellen; den AVIO dauerhaft laufen lassen und hoffen.],
  wahl: [`phc2sys -O 1000000000`. Die Systemuhr liegt damit immer weit über `CLOCK_MONOTONIC`, ein Step zurück ist erlaubt. Das Datum 2001 ist so wenig echt wie vorher 1970, aber die Systemuhr bleibt im PTP-Takt. Die Programme verlassen sich trotzdem nicht darauf, sondern messen den Versatz selbst.],
  beleg: [Dritter Versuch im Laborbuch, Abschnitt 5: Nach dem Neustart des AVIO stellt `phc2sys` die Systemuhr ohne Fehler um.],
)

== Der Teil im Kernel

Die CPTS braucht zwei Kernel-Optionen, die das Fragment `meta-bbb/recipes-kernel/linux/files/cpts.cfg` setzt: `CONFIG_PTP_1588_CLOCK` (die PHC-Schnittstelle) und `CONFIG_TI_CPTS` (der Treiber). `ptp4l` bekommt die Zeitstempel über die Socket-Option `SO_TIMESTAMPING`.

Die CPTS stempelt beim Empfang nur PTPv2-Ereignisnachrichten. `ethtool -T eth0` zeigt als Filter nur `none` und `ptpv2-event`. Für RTP gibt es deshalb keine Hardware-Zeitstempel. `rtp-rx` nimmt Software-Zeitstempel (`SO_TIMESTAMPNS`), die der Kernel beim Empfang im Netzwerkstapel setzt, gegen die Systemuhr. `rtp-tx` misst den Sendezeitpunkt ebenfalls in Software (`SOF_TIMESTAMPING_TX_SOFTWARE`).

== Wie die Programme die PTP-Zeit lesen <kap-zeit-programme>

Die Programme rechnen so:

$ "PTP-Zeit" = "CLOCK_REALTIME" - ("REALTIME" - "PHC") $

Den Versatz in der Klammer messen sie einmal pro Sekunde selbst (`Phc::offset_by_ioctl()` in `platform/linux/src/phc.cpp`). Dazwischen lesen sie nur die Systemuhr, das kostet fast nichts. Socket-Zeitstempel liefert der Kernel ohnehin gegen die Systemuhr.

Gemessen wird nach dem Sandwich-Verfahren: Systemuhr lesen, PHC lesen, Systemuhr lesen. Man nimmt an, dass die PHC in der Mitte gelesen wurde. Die Länge des Fensters begrenzt die Genauigkeit (@abb-sandwich).

#figure(
  cetz.canvas(length: 1cm, {
    import cetz.draw: *
    line((0, 0), (11, 0), stroke: 0.9pt + luma(80), mark: (end: ">"))
    content((11.2, 0), text(size: 8.5pt)[Zeit], anchor: "west")
    for (x, t, c) in ((1.5, [Systemuhr _a_], farbe.rtp), (5.5, [PHC _p_], farbe.ptp), (9.5, [Systemuhr _b_], farbe.rtp)) {
      line((x, -0.15), (x, 0.55), stroke: 1.4pt + c)
      content((x, 0.85), text(size: 8.5pt, t))
    }
    line((1.5, -0.55), (9.5, -0.55), stroke: 0.7pt, mark: (start: "|", end: "|"))
    content((5.5, -0.85), text(size: 8.5pt)[Fenster _b_ − _a_])
    content((5.5, -1.45), text(size: 8.5pt)[Versatz = (_a_ + _b_) / 2 − _p_])
  }),
  caption: [Sandwich-Verfahren. Wird die PHC nicht genau in der Mitte gelesen, irrt der Versatz um bis zu das halbe Fenster.],
) <abb-sandwich>

Es gibt zwei Wege. Mit `clock_gettime()` dreimal nacheinander liegt viel Software im Fenster. Mit `ioctl(PTP_SYS_OFFSET_EXTENDED)` liest der Treiber die Systemuhr direkt vor und nach dem Zugriff auf die Hardware. `phc2sys` nutzt denselben Weg. Die PHC selbst ist eine dynamische POSIX-Uhr: Der Dateideskriptor von `/dev/ptp0`, umgerechnet mit `FD_TO_CLOCKID`, dient als Uhren-ID für `clock_gettime()`.

#figure(
  table(
    columns: (auto, auto, auto),
    table.header[Weg][ohne RT (Schritt 4)][mit RT (jetzt)],
    [Fenster mit `clock_gettime()`], [7,3 µs], [52 µs],
    [Fenster mit `ioctl`], [0,58 µs], [20 µs],
    [Streuung des Versatzes mit `ioctl`], [−35 … +23 ns], [−16 … +12 µs],
    [`phc2sys`: Versatz der Systemuhr (rms je Minute)], [26–31 ns], [0,3–5 µs],
  ),
  caption: [Lesen der PHC. Mit dem RT-Kernel dauert der Zugriff viel länger.],
) <tab-phc-lesen>

Mit dem RT-Kernel ist das Fenster 35-mal so lang (@tab-phc-lesen). Im Treiber umfasst es nur zwei Registerzugriffe in `spin_lock_irqsave()` (`cpts_update_cur_time()` in `drivers/net/ethernet/ti/cpts.c`). Unter PREEMPT_RT sperrt `spin_lock_irqsave()` auf einem gewöhnlichen `spinlock_t` die Interrupts nicht mehr, der Abschnitt ist unterbrechbar. Die Fenster sind aber sehr gleichmäßig (19,8 bis 20,5 µs), was eher nach festen Kosten aussieht. Die Ursache ist nicht untersucht. Für das Audio ist es gleichgültig: Ein Sample dauert 20,8 µs, und die Programme rechnen in Millisekunden.

#entscheidung(
  [PTP-Zeit als Systemuhr minus gemessenem Versatz],
  lage: [Die Programme brauchen die PTP-Zeit oft, bei `rtp-play` in jeder Periode. Socket-Zeitstempel kommen gegen die Systemuhr. `phc2sys` kann hinterherhängen, vor allem um einen Step herum.],
  optionen: [Der Systemuhr vertrauen (minus 10#super[9] s); für jeden Zeitpunkt die PHC lesen; die Systemuhr lesen und den Versatz zur PHC regelmäßig selbst messen.],
  wahl: [Systemuhr lesen, Versatz einmal pro Sekunde per `ioctl` messen. Billig im Betrieb, und richtig, auch wenn `phc2sys` noch nicht nachgezogen hat.],
  beleg: [Beim Neustart des AVIO stimmte das Paketalter, sobald `ptp4l` die PHC gestellt hatte, schon bevor `phc2sys` nachzog. Falsch war nur die eine Sekunde, in der der Step der Systemuhr fiel (Laborbuch, Abschnitt 5).],
)

== Steps und der Neustart des AVIO

Der AVIO hängt per USB am PC. Fehlt die USB-Versorgung kurz, startet er neu, und seine Zeit beginnt wieder bei null. Mit den Einstellungen oben läuft das so ab (gemessen mit `rtp-rx`):

#figure(
  table(
    columns: (auto, 1fr),
    table.header[Zeit][Ereignis],
    [0 s], [Der AVIO verstummt.],
    [24 s], [Er sendet wieder, mit neuer SSRC. `rtp-rx` wechselt nach 500 ms Stille der alten SSRC auf die neue und beginnt die Statistik neu.],
    [24–29 s], [Das Paketalter beträgt 7691 s, die alte Laufzeit des AVIO. Die Zeitstempel kommen schon auf der neuen Skala, die PHC steht noch auf der alten. Die Werte stimmen: Der BBB ist noch nicht synchron.],
    [etwa 29 s], [`ptp4l` stellt die PHC per Step um. Das Paketalter ist wieder 1,1 ms.],
    [kurz danach], [`phc2sys` stellt die Systemuhr per Step um. In dieser einen Sekunde stimmt der Versatz von `rtp-rx` nicht, weil es ihn nur einmal pro Sekunde misst.],
  ),
  caption: [Neustart des AVIO, beobachtet mit `rtp-rx` (Laborbuch, Abschnitt 5).],
)

Die Programme gehen damit unterschiedlich um:

- *`rtp-rx`* misst den Versatz jede Sekunde neu und wechselt auf die neue SSRC.
- *`rtp-tx`* merkt einen Step der Systemuhr über einen `timerfd` mit `TFD_TIMER_CANCEL_ON_SET` (`ClockStepDetector` in der Plattformschicht) und misst den Versatz sofort neu. Springt dabei die PTP-Zeit selbst, beginnt es am nächsten Paketrand der neuen Zeit (Kapitel zum Senden).
- *`rtp-play`* misst den Versatz nach einem Step der Systemuhr ebenso sofort neu, mit demselben `ClockStepDetector`. Springt die PTP-Zeit selbst, springt es mit der Leseposition hinterher (Resync, Kapitel zur Wiedergabe).

== Zeit beim Start

Der BBB hat keine Uhr mit Batterie. Bis `ptp4l` und `phc2sys` synchron sind, stammt die Zeit aus drei Quellen:

+ Die RTC des AM335x läuft nach einer Stromunterbrechung ab 2000-01-01, bei einem Neustart ohne Stromunterbrechung weiter.
+ `bootmisc.sh` liest `/etc/timestamp` und stellt die Uhr vor, nie zurück. Ein frisch eingespieltes Image enthält dort den festen Wert aus dem Build, den 2018-03-09 (`REPRODUCIBLE_TIMESTAMP_ROOTFS`).
+ `save-rtc.sh` schreibt beim Herunterfahren die aktuelle Zeit nach `/etc/timestamp`.

Programme, die die PTP-Zeit brauchen, sollten deshalb erst nach der Synchronisation starten. Die Dienste starten in dieser Reihenfolge: `ptp4l` (S20), `phc2sys` (S30), wobei `phc2sys -w` auf `ptp4l` wartet. Seit Image 0.3.0 startet `rtp-play` als Dienst mit S40. Es wartet auf die SAP-Ankündigung, nicht auf `phc2sys`. Beim ersten Kaltstart stellte `phc2sys` die Systemuhr erst 20 s nach dem Beginn der Wiedergabe um 18,6 s, weil die Uhr bis dahin auf dem Wert aus `/etc/timestamp` stand. `rtp-play` maß den Versatz damals nur einmal pro Sekunde und sprang zweimal um 18,6 s: 332 Pakete verspätet, 0,33 s Stille. Seit 0.4.0 misst es bei jedem Step sofort neu; bei zwei Steps während der Wiedergabe blieb es ohne Resync und ohne Stille (@kap-programme-play-zeit).

== Genauigkeit in Zahlen

#figure(
  table(
    columns: (1fr, auto),
    table.header[Größe][Wert],
    [Versatz der PHC zum Grandmaster, ohne Last (rms / max)], [38 ns / 113 ns],
    [Laufzeit zum Grandmaster (`delay`)], [7,1 µs],
    [Versatz der PHC unter voller Netzlast (`scp`), rms / max], [131 µs / 363 µs],
    [Versatz der PHC, während der BBB einen Strom abonniert hat, rms (Median der Minuten) / max], [2,3 µs / 32 µs],
    [Versatz der Systemuhr zur PHC (`phc2sys`), ohne RT / mit RT], [26–31 ns / 0,3–5 µs],
    [Gangunterschied des BBB-Quarzes zum AVIO], [etwa 43 ppm, mit der Temperatur 42,7 bis 43,2 ppm],
  ),
  caption: [Genauigkeit der Zeit. Quellen: Laborbuch, Abschnitte 1, 5 und 7; Syslog von `ptp4l` und `phc2sys`.],
)

Zwei Werte sind erklärungsbedürftig. Unter voller Netzlast wartet die Sync-Nachricht im Switch hinter großen Paketen. Die Rechnung von PTP setzt gleich lange Wege hin und zurück voraus, deshalb hält sie die Wartezeit für einen Versatz der Uhr (Kapitel zum Netz). Hat der BBB einen Strom abonniert, wechseln die Minuten zwischen etwa 40 ns und 2 bis 3 µs. Ein Vergleich in vier Phasen zeigt, dass schon das Abonnement den Unterschied macht: Mit `rtp-rx` allein, ohne Ton und ohne Echtzeitpriorität, liegt der Median bei 2,35 µs, mit `rtp-play` dazu bei 2,39 µs, ohne Abonnement davor und danach bei 36 bis 37 ns. Der AVIO sendet den Strom in allen Phasen, nur der Weg vom Switch zum BBB ändert sich. Vermutlich wartet eine PTP-Nachricht dort ab und zu, bis ein Paket des Stroms fertig gesendet ist. Das dauert etwa 28 µs und passt zu den größten Abweichungen von 23 bis 32 µs. Direkt gemessen ist das nicht. Für die Wiedergabe spielt es keine Rolle, bei 10 ms Latenz gehen einige µs unter (Laborbuch, Abschnitt 7).

#fragen(
  [Welche Uhren gibt es auf dem BBB, und wer stellt welche?],
  [Warum steht das Datum auf 2001, und was wäre ohne den Versatz von 10#super[9] s beim Neustart des AVIO passiert?],
  [Was bedeutet `freq +42745` in einer Zeile von `ptp4l`, und warum ist das Vorzeichen tückisch?],
  [Warum lesen die Programme nicht einfach die PHC, wenn sie die PTP-Zeit brauchen?],
  [Wovon hängt ab, wie genau das Sandwich-Verfahren ist?],
  [Was passiert in den ersten 30 s nach einem Neustart des AVIO, und warum zeigt `rtp-rx` dabei ein Paketalter von über zwei Stunden?],
)
