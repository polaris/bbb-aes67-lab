#import "../vorlage.typ": *

= Echtzeit unter Linux <kap-echtzeit>

Audio verzeiht keine Verspätung: Ein Paket muss jede Millisekunde hinaus, eine Periode jede Millisekunde in den Adapter. Dieses Kapitel fasst zusammen, was der Echtzeit-Kernel ändert, wie die Prioritäten verteilt sind und in welche Fallen das Projekt gelaufen ist. Fast jede Falle hat eine Regel hinterlassen.

== Was PREEMPT_RT ändert

Seit Linux 6.12 ist PREEMPT_RT Teil des Kernels. Der BBB nutzt `linux-yocto-rt` 6.18 (Kapitel 5). RT macht fast den ganzen Kernel unterbrechbar und ordnet ihn nach Prioritäten:

#figure(
  table(
    columns: (auto, 1fr, 1fr),
    table.header[Bereich][ohne RT][mit RT],
    [Interrupts], [Der Handler läuft sofort, mit gesperrten Interrupts.], [Ein kurzer Teil weckt einen Thread `irq/<n>-<name>` mit SCHED_FIFO 50, der die Arbeit macht.],
    [Softirqs (Netz, Timer)], [Laufen nach dem Interrupt oder in `ksoftirqd`, nicht unterbrechbar.], [Laufen im Thread, der sie auslöst, meist im Interrupt-Thread. Abschnitte mit gesperrten Softirqs sind unterbrechbar.],
    [Spinlocks], [Aktives Warten, Verdrängung gesperrt.], [Schlafende Sperren (`rt_mutex`) mit Vererbung der Priorität. Nur `raw_spinlock` sperrt noch.],
    [Hochauflösende Timer], [Laufen im Interrupt ab.], [Laufen im Thread `ktimers/0` ab (SCHED_FIFO 1), außer sie sind als „hard“ markiert. Der Schlaf einer Echtzeit-Task bekommt das automatisch.],
  ),
  caption: [Was PREEMPT_RT ändert. Quellen: `kernel/time/hrtimer.c`, `kernel/softirq.c`, `include/linux/spinlock_rt.h`.],
)

Die Folge: Was zählt, ist die Priorität. Ein Prozess mit SCHED_FIFO 60 verdrängt auch den Kernel, solange der nicht über ihm arbeitet. Das ist die Stärke von RT, aber es verschiebt die Verantwortung. Ohne RT ordnet der Kernel vieles selbst, weil Interrupts und Softirqs ohnehin vor allem anderen laufen. Mit RT muss jemand festlegen, wer vor wem läuft.

== Wann RT hilft

Gemessen mit `rtp-tx`, je 60 s, ab dem Soll bis zum Treiber (tx) und bis zum Aufwachen (wake):

#figure(
  table(
    columns: (auto, auto, auto, auto, auto, auto),
    table.header[Kernel][Warten][Last][Priorität][wake max][tx max],
    [ohne RT], [`timerfd`], [keine], [normal], [10,1 ms], [10,3 ms],
    [RT], [`timerfd`], [keine], [normal], [0,97 ms], [1,34 ms],
    [ohne RT], [`timerfd`], [keine], [FIFO 50], [1,70 ms], [1,92 ms],
    [RT], [`nanosleep`], [keine], [FIFO 60], [0,07 ms], [0,46 ms],
    [ohne RT], [`timerfd`], [`scp`], [normal], [14,5 ms], [15,3 ms],
    [RT], [`timerfd`], [`scp`], [normal], [*90,4 ms*], [*90,6 ms*],
    [ohne RT], [`timerfd`], [`scp`], [FIFO 50], [0,82 ms], [1,14 ms],
    [RT], [`timerfd`], [`scp`], [FIFO 60], [2,19 ms], [4,51 ms],
    [RT], [`nanosleep`], [`scp`], [FIFO 60], [0,24 ms], [4,50 ms],
    [RT], [`nanosleep`, 3 TX-Queues], [`scp`], [FIFO 60], [0,34 ms], [*0,62 ms*],
    [ohne RT], [`timerfd`], [CPU], [FIFO 50], [0,35 ms], [0,55 ms],
    [RT], [`nanosleep`], [CPU], [FIFO 60], [0,07 ms], [0,45 ms],
  ),
  caption: [Auswahl aus den Messungen mit und ohne RT (Laborbuch, Abschnitt 6).],
) <tab-rt>

Die Tabelle erzählt die Geschichte des Projekts:

- Ohne Last beseitigt RT die seltenen Ausreißer von 10 ms, auch ohne Priorität. Lange Abschnitte mit gesperrten Interrupts gibt es nicht mehr.
- Ohne Priorität wird es unter Netzlast mit RT *schlechter*: 90 ms. Die Netzverarbeitung läuft jetzt in Threads mit FIFO 50 und damit vor jedem normalen Prozess.
- Mit Priorität, aber `timerfd`, wacht `rtp-tx` trotzdem bis 2,2 ms zu spät auf (Falle 1). Mit `clock_nanosleep` sind es 0,24 ms.
- Unter `scp` bleibt der Weg zum Treiber bis 4,5 ms langsam (Falle 2). Erst eigene TX-Queues bringen ihn auf 0,62 ms, besser als ohne RT (1,14 ms).

#entscheidung(
  [PREEMPT_RT verwenden],
  lage: [Ohne RT gab es auch ohne Last einzelne Pakete mit 10 ms Verspätung, unter `scp` mit Priorität noch 1,1 ms. Schritt 6 (Wiedergabe) braucht Echtzeit ohnehin.],
  optionen: [Standard-Kernel mit `CONFIG_PREEMPT` behalten; PREEMPT_RT, mit sorgfältig verteilten Prioritäten.],
  wahl: [PREEMPT_RT. Es kostete einen Prioritätenplan, eigene TX-Queues und das Wissen um weiche Timer, bringt aber das beste Ergebnis unter Last.],
  beleg: [Unter `scp` spätestens 0,62 ms bis zum Treiber statt 1,14 ms; ohne Last 0,46 ms statt 1,92 ms. Die Wiedergabe lief eine Stunde ohne Aussetzer (Kapitel 7).],
)

== Der Prioritätenplan

#figure(
  cetz.canvas(length: 1cm, {
    import cetz.draw: *
    let y(p) = p / 99.0 * 8.0
    line((0, -0.6), (0, y(99) + 0.2), stroke: 1pt + luma(80), mark: (end: ">"))
    content((0, y(99) + 0.55), text(size: 8pt)[SCHED_FIFO])
    for p in (1, 40, 50, 60, 70, 80, 99) {
      line((-0.12, y(p)), (0.12, y(p)), stroke: 0.8pt + luma(80))
      content((-0.25, y(p)), text(size: 8pt)[#p], anchor: "east")
    }
    let eintrag(p, body, c) = {
      rect((0.4, y(p) - 0.27), (9.6, y(p) + 0.27), fill: c.lighten(80%), stroke: 0.6pt + c, radius: 0.08)
      content((0.6, y(p)), text(size: 8.5pt, body), anchor: "west")
    }
    eintrag(80, [*80*: USB-Host `irq/37-musb-hdrc.1` und USB-DMA (`irq-prio`)], farbe.usb)
    eintrag(70, [*70*: `rtp-play` (`-r 70`)], farbe.rtp)
    eintrag(60, [*60*: `rtp-tx` (`-r 60`)], farbe.rtp)
    eintrag(50, [*50*: übrige Interrupt-Threads (Netz, eMMC, …), `watchdogd`], farbe.sap)
    eintrag(40, [*40*: `ptp4l`, `phc2sys` (Init-Skripte)], farbe.ptp)
    eintrag(1, [*1*: `ktimers/0` (weiche Timer), `rcuc/0`], luma(120))
    content((0.6, -0.45), text(size: 8.5pt)[darunter SCHED_OTHER: `dropbear`, `scp`, Shell, Logger, `rtp-rx`], anchor: "west")
  }),
  caption: [Der Prioritätenplan. Wer höher steht, verdrängt alle darunter.],
) <abb-prio>

Jede Stufe hat einen Grund (@abb-prio):

- *USB-Host und USB-DMA (80)* stehen über allem, was Audio macht. Ihr Thread muss in jedem 1-ms-Rahmen die nächsten Pakete nachlegen. Kommt er zu spät, stockt der Adapter (Fallen 3 und 4).
- *`rtp-play` (70)* steht über `rtp-tx`, weil eine Lücke am Ausgang hörbar ist, ein verspätetes Paket im Netz aber vom Puffer des Empfängers aufgefangen wird.
- *`rtp-tx` (60)* steht über den Interrupt-Threads, damit Netzlast seine Pakete nicht verzögert.
- *Die übrigen Interrupt-Threads (50)* liefern die Pakete. Wer über ihnen läuft, muss kurz bleiben (Falle 5).
- *`ptp4l` und `phc2sys` (40)* stehen unter den Interrupt-Threads, denn sie warten auf deren Pakete. Über ihnen bekämen sie nichts schneller, sie würden nur die Zustellung behindern. Die Zeitstempel macht ohnehin die Hardware.
- *Alles andere* läuft normal. Dazu gehören Werkzeuge wie `rtp-rx` und jeder Logger.

Festgelegt wird das an drei Stellen: in den Init-Skripten von `ptp4l` und `phc2sys` (`chrt -f -p 40`), im Skript `irq-prio` für die beiden USB-Threads und in den Programmen selbst (`-r`, mit `sched_setscheduler()`). Programme mit Echtzeitpriorität sperren außerdem ihren Speicher (`mlockall()`), damit kein Seitenfehler sie aufhält, und setzen den Spielraum ihrer Timer auf 1 ns (`PR_SET_TIMERSLACK`). Standardmäßig darf der Kernel sie bis zu 50 µs später wecken, um Weckvorgänge zusammenzulegen.

== Fallen

#figure(
  table(
    columns: (auto, 1fr, 1fr, 1fr),
    table.header[Nr.][Anzeichen][Ursache][Abhilfe],
    [1], [`rtp-tx` mit FIFO 60 wacht unter Last bis 2,2 ms zu spät auf.], [Ein `timerfd` ist ein weicher Timer und läuft in `ktimers/0` mit FIFO 1 ab, hinter den Interrupt-Threads.], [`clock_nanosleep()`: Aus einer Echtzeit-Task bekommt der Schlaf einen harten Timer.],
    [2], [Unter `scp` erreichen RTP-Pakete den Treiber bis 4,5 ms zu spät.], [Eine gemeinsame qdisc: `dropbear` mit normaler Priorität arbeitet sie ab und wird dabei verdrängt.], [Eigene TX-Queues mit `mqprio` (Kapitel 4).],
    [3], [Der Adapter verbraucht scheinbar 1000 ppm zu wenig.], [Der Interrupt-Thread des USB-Hosts (FIFO 50) läuft hinter `rtp-play` und `rtp-tx` und verpasst USB-Rahmen.], [`irq-prio`: USB-Host auf FIFO 80.],
    [4], [Ein Prozess mit FIFO 60 legt die USB-Ausgabe jede Sekunde für etwa 30 ms lahm.], [Auch der DMA-Controller des USB-Teils ist im Weg, sein Thread lief mit 50.], [`irq-prio`: USB-DMA ebenfalls auf FIFO 80.],
    [5], [Derselbe Prozess verzögert Pakete aus dem Netz um bis zu 40 ms.], [Er rechnet pro Durchlauf etwa 24 ms über den Interrupt-Threads des Netzes.], [Werkzeuge und Logger mit normaler Priorität laufen lassen.],
    [6], [Das Board startet nach 60 s ohne Lebenszeichen neu.], [`rtp-play` mit FIFO 70 lief in einer Schleife ohne Pause; `watchdogd` (FIFO 50) kam nicht mehr dran.], [Erkennung eines Stillstands und Bremse in der Schleife (Kapitel 7).],
    [7], [Ohne Priorität kommt `rtp-tx` unter Netzlast bis 90 ms zu spät.], [Die Netzverarbeitung läuft unter RT in Threads mit FIFO 50, vor jedem normalen Prozess.], [Echtzeitpriorität für alles im Zeitpfad.],
  ),
  caption: [Fallen unter PREEMPT_RT, in die das Projekt gelaufen ist.],
)

Eine Nebenwirkung von RT ist beobachtet, aber noch nicht verstanden: Das Lesen der PHC dauert 20 µs statt 0,6 µs, weshalb `phc2sys` die Systemuhr nur noch auf einige Mikrosekunden genau hält (Kapitel 3). Eine zweite Beobachtung stand zuerst im selben Verdacht: `ptp4l` wird während der Wiedergabe ungenauer. Das liegt aber am Netz, nicht an RT, denn schon das Abonnieren des Stroms ohne Echtzeitpriorität macht den Unterschied (Kapitel 3). Für das Audio ist beides belanglos.

== Grenzen der Rechenzeit

Der BBB hat einen Kern. Alles im Zeitpfad teilt sich ihn, und mit der Paketzeit wächst die Arbeit pro Sekunde: Bei 1 ms laufen Sender und Empfänger je 1000-mal pro Sekunde, bei 125 µs je 8000-mal. Jeder Durchlauf kostet einen Weckvorgang, einen Systemaufruf und den Weg durch den Netzstapel, unabhängig davon, wie wenige Samples im Paket stecken.

#figure(
  table(
    columns: (1fr, auto),
    table.header[Aufbau (alles auf einem BBB)][Ergebnis],
    [`rtp-tx` allein, 125 µs, 8 Kanäle, 48 und 96 kHz], [sauber, 8000 Pakete pro Sekunde],
    [`rtp-tx` und `rtp-rx`, bis 250 µs], [sauber, kein Verlust],
    [`rtp-tx` und `rtp-rx`, 125 µs, 8 Kanäle], [Sender fällt zurück],
    [`rtp-tx` und `rtp-play`, 1 ms und 4 ms], [sauber],
    [`rtp-tx` und `rtp-play`, 333 µs], [verspätete Pakete, Resyncs],
    [`rtp-tx` und `rtp-play`, 250 µs], [Underruns, Stille, auch wenn der Sender Vorrang hat],
  ),
  caption: [Was ein Kern bei kurzen Paketzeiten schafft (Laborbuch, Abschnitt 8).],
) <tab-paketrate>

Was `rtp-play` allein schafft, wenn ein anderes Gerät sendet, ist offen. Dafür fehlt ein Sender mit kurzer Paketzeit; der AVIO sendet mit 1 ms. Für die Pflicht reicht es: AES67 verlangt 1 ms, die kürzeren Zeiten sind nur empfohlen.

Der Sender selbst lief zuerst auch allein nicht mit 125 µs und 8 Kanälen, weil der Sinusgenerator für jedes Sample eine 64-Bit-Division rechnete. Die gibt es auf dem Cortex-A8 nur als Bibliotheksaufruf (Kapitel 7). Solche Kosten fallen bei 1000 Paketen pro Sekunde nicht auf und bei 8000 plötzlich doch.

== Werkzeuge

Gefunden wurden die Fallen mit Messungen in den Programmen und mit `ftrace`. Der Kernel des BBB hat Ereignisse und den Function-Tracer, aber kein `trace-cmd`. Es geht über die Dateien in `/sys/kernel/tracing`:

```
T=/sys/kernel/tracing
echo 4096 > $T/buffer_size_kb                      # Ringpuffer in KiB
echo net:net_dev_queue >> $T/set_event              # Ereignisse wählen
echo sched:sched_switch >> $T/set_event
echo 1 > $T/tracing_on                              # aufzeichnen
cat $T/trace                                        # lesen
echo function > $T/current_tracer                   # oder Funktionen verfolgen:
echo snd_complete_urb:mod:snd_usb_audio > $T/set_ftrace_filter
```

Drei Kniffe haben sich bewährt:

- *Am Fehler anhalten.* `rtp-tx -T 2` schreibt beim ersten Paket, das mehr als 2 ms zu spät beim Treiber ist, eine Zeile nach `trace_marker` und hält die Aufzeichnung an (`tracing_on` = 0). Im Ringpuffer steht dann genau das, was vor dem Fehler geschah. So fand sich die qdisc.
- *Wer läuft in welchem Thread?* Der Function-Tracer mit Filter auf eine einzelne Funktion zeigt, in welchem Thread sie aufgerufen wird. So fand sich, dass `snd_complete_urb` im Interrupt-Thread des USB-Hosts läuft, und über `/proc/interrupts` dann der DMA-Interrupt.
- *Wer rechnet wie lange?* Aus `sched_switch` lässt sich die Rechenzeit pro Prozess und die längste Zeit am Stück ausrechnen. So zeigte sich, dass der Logger etwa 24 ms pro Durchlauf brauchte.

Nicht bewährt haben sich `top` und `/proc/stat`, um die Last eines Programms wie `rtp-tx` zu messen. Der Kernel bucht Rechenzeit per Stichprobe: Bei jedem Takt-Interrupt schreibt er den ganzen Takt dem Prozess gut, der gerade läuft. Ein Programm, das streng periodisch aufwacht, kurz rechnet und wieder schläft, steht im Takt-Interrupt fast nie oder fast immer auf der CPU, je nachdem, wie seine Periode zum Takt liegt. Die Zahlen sind dann zu klein oder zu groß. Verlässlicher ist, was das Programm selbst zählt: ob es seine Termine hält, wie spät es aufwacht, ob es Resyncs braucht.

== Regeln

#block(
  fill: rgb("#ebf4ff"),
  stroke: (left: 3pt + farbe.rtp),
  inset: (x: 10pt, y: 8pt),
  width: 100%,
)[
  + Alles im Zeitpfad bekommt Echtzeitpriorität, in einer festen Rangfolge: was das Gerät füttert, vor dem, was die Daten erzeugt, vor dem, was sie liefert.
  + Wer über den Interrupt-Threads läuft, muss kurz bleiben und darf nie im Kreis laufen.
  + Wer auf Pakete wartet, gehört unter die Interrupt-Threads.
  + Schlafen mit `clock_nanosleep()`, nicht mit `timerfd` oder anderen weichen Timern.
  + Den Zeitpfad nicht mit Prozessen normaler Priorität teilen, auch nicht eine qdisc.
  + Werkzeuge und Logger laufen mit normaler Priorität.
  + Erst messen, dann vermuten: ein Trace bis zum Fehler sagt mehr als jede Überlegung.
]

#fragen(
  [Warum wurde `rtp-tx` ohne Priorität unter RT viel schlechter als ohne RT?],
  [Warum läuft ein `timerfd` unter RT anders ab als `clock_nanosleep()` aus einer Echtzeit-Task?],
  [Warum stehen der USB-Host und sein DMA über `rtp-play`, obwohl `rtp-play` das wichtigste Programm ist?],
  [Warum sitzen `ptp4l` und `phc2sys` unter den Interrupt-Threads?],
  [Wie kann ein Prozess mit FIFO 60 die Wiedergabe stören, obwohl `rtp-play` mit 70 und der USB-Host mit 80 laufen?],
  [Wie hilft `trace_marker` zusammen mit `tracing_on`, einen seltenen Fehler im Trace zu fassen?],
)
