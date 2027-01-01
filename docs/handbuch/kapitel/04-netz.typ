#import "../vorlage.typ": *

= Netz und Vorrang <kap-netz>

Audio und Zeit teilen sich das Netz mit allem anderen. Dieses Kapitel zeigt, wie der Switch PTP und RTP bevorzugt, wo das an Grenzen stößt und wie der BBB selbst seine Pakete ordnet. Auf dem Weg vom Board ins Netz steckte ein Fehler, den erst `ftrace` aufgedeckt hat.

== Vorrang im Switch

Der Cisco SG250 ordnet jedes Paket nach seinem DSCP-Wert in eine von acht Queues ein und arbeitet sie in strenger Rangfolge ab (Strict Priority): Solange eine höhere Queue etwas enthält, kommt keine niedrigere dran (@abb-switch). Die Einstellungen stammen aus Abschnitt 13 der Anleitung:

#figure(
  table(
    columns: (auto, 1fr),
    table.header[Einstellung][Wert],
    [QoS-Modus, Vertrauen], [Basic, DSCP: Der Switch glaubt dem DSCP-Wert im Paket.],
    [Scheduling], [Strict Priority für alle 8 Queues.],
    [DSCP 46 (PTPv2) und 56 (PTPv1 von Dante)], [Queue 8, die höchste.],
    [DSCP 34 (RTP)], [Queue 7.],
    [DSCP 0 (alles andere, auch SAP und `scp`)], [Queue 2.],
    [Energy Efficient Ethernet], [Aus. Das Aufwachen eines Ports würde die Laufzeit verändern.],
    [IGMP Snooping], [An. Querier ist der Router.],
  ),
  caption: [Einstellungen des SG250.],
)

#figure(
  diagram(
    spacing: (9mm, 5mm),
    node-stroke: 0.7pt,
    node-inset: 5pt,
    node-corner-radius: 2pt,
    node-shape: rect,
    edge-stroke: 0.9pt,
    label-size: 8pt,
    node((0, 0), [PTP, DSCP 46], name: <i1>, fill: hell(farbe.ptp), width: 25mm),
    node((0, 1), [RTP, DSCP 34], name: <i2>, fill: hell(farbe.rtp), width: 25mm),
    node((0, 2), [Rest, DSCP 0], name: <i3>, fill: hell(farbe.sap), width: 25mm),
    node((1, 1), align(center)[einordnen \ nach DSCP], name: <cls>, width: 22mm),
    node((2, 0), [Queue 8], name: <q8>, fill: hell(farbe.ptp), width: 18mm),
    node((2, 1), [Queue 7], name: <q7>, fill: hell(farbe.rtp), width: 18mm),
    node((2, 2), [Queue 2], name: <q2>, fill: hell(farbe.sap), width: 18mm),
    node((3, 1), align(center)[Strict \ Priority], name: <sch>, width: 18mm),
    node((4, 1), align(center)[Port zum BBB \ #klein[100 Mbit/s]], name: <port>, width: 25mm),
    edge(<i1>, <cls>, "-|>", stroke: 0.9pt + farbe.ptp),
    edge(<i2>, <cls>, "-|>", stroke: 0.9pt + farbe.rtp),
    edge(<i3>, <cls>, "-|>", stroke: 0.9pt + farbe.sap),
    edge(<cls>, <q8>, "-|>", stroke: 0.9pt + farbe.ptp),
    edge(<cls>, <q7>, "-|>", stroke: 0.9pt + farbe.rtp),
    edge(<cls>, <q2>, "-|>", stroke: 0.9pt + farbe.sap),
    edge(<q8>, <sch>, "-|>", [zuerst]),
    edge(<q7>, <sch>, "-|>"),
    edge(<q2>, <sch>, "-|>", [zuletzt], label-side: right),
    edge(<sch>, <port>, "-|>"),
  ),
  caption: [Vorrang im Switch. Strict Priority wählt immer aus der höchsten Queue, die etwas enthält.],
) <abb-switch>

Dass der Vorrang wirkt, zeigt ein Ping vom PC zum Board, während `scp` die Leitung zum Board füllt:

#figure(
  table(
    columns: (1fr, auto, auto),
    table.header[Ping][Mittel][Maximum],
    [EF (`ping -Q 0xb8`), ohne Last], [0,42 ms], [0,59 ms],
    [EF, mit Last], [0,47 ms], [1,01 ms],
    [DSCP 0, mit Last], [0,82 ms], [2,71 ms],
  ),
  caption: [Ping unter Last (Laborbuch, Abschnitt 5). Eine Einschränkung: Der PC sendet aus WSL2 mit NAT; ob Windows das DSCP-Feld unverändert lässt, ist nicht geprüft. Der Unterschied spricht dafür.],
)

== Warum Vorrang nicht alles löst

Strict Priority wählt nur aus, welcher Rahmen als nächster gesendet wird. Einen Rahmen, der schon auf der Leitung ist, unterbricht sie nicht. Bei 100 Mbit/s dauert ein voller Rahmen:

$ (1518 + 8 + 12) "Byte" dot 8 "bit/Byte" / (100 "Mbit/s") approx 123 "µs" $

Dabei sind 8 Byte Präambel und 12 Byte Pause zwischen den Rahmen mitgerechnet. Kommt eine Sync-Nachricht an, während der Switch gerade so einen Rahmen zum BBB schickt, wartet sie bis zu 123 µs (@abb-rahmen).

#figure(
  cetz.canvas(length: 1cm, {
    import cetz.draw: *
    let s = 0.075 // cm per µs
    line((0, 0), (11, 0), stroke: 0.9pt + luma(80), mark: (end: ">"))
    content((11.15, 0), text(size: 8.5pt)[Zeit], anchor: "west")
    rect((0, 0.15), (123 * s, 0.85), fill: hell(farbe.sap), stroke: 0.6pt + farbe.sap)
    content((123 * s / 2, 0.5), text(size: 8.5pt)[Rahmen mit 1518 Byte (`scp`), 123 µs])
    rect((123 * s, 0.15), (132 * s, 0.85), fill: farbe.ptp, stroke: 0.6pt + farbe.ptp)
    content((127.5 * s, 1.15), text(size: 8.5pt, fill: farbe.ptp)[Sync])
    line((30 * s, -0.8), (30 * s, 0.1), stroke: 0.9pt + farbe.ptp, mark: (end: ">"))
    content((30 * s, -1.05), text(size: 8.5pt)[Sync kommt am Switch an])
    line((30 * s, -0.35), (123 * s, -0.35), stroke: 0.7pt, mark: (start: "|", end: "|"))
    content((76 * s, -0.62), text(size: 8.5pt)[Wartezeit Δ])
    for (x, l) in ((0, [0]), (50, [50]), (100, [100]), (123, [123 µs])) {
      line((x * s, -0.08), (x * s, 0.08), stroke: 0.7pt + luma(80))
    }
  }),
  caption: [Ein Sync wartet hinter einem Rahmen, der schon gesendet wird. Die Gegenrichtung (Delay_Req) ist frei. PTP nimmt gleiche Laufzeiten an und hält Δ für einen Versatz der Uhr.],
) <abb-rahmen>

Die Delay_Req in der Gegenrichtung warten nicht, denn vom BBB zum Switch ist die Leitung frei. `ptp4l` rechnet aber mit gleich langen Wegen (Kapitel 2) und hält die Asymmetrie für einen Versatz. Gemessen mit `ptp4l -m --summary_interval=0`:

#figure(
  table(
    columns: (1fr, auto, auto, auto),
    table.header[Phase][Versatz rms][Versatz max][`delay`],
    [ohne Last, 100 s], [38 ns], [113 ns], [7,08–7,12 µs],
    [mit `scp` vom PC zum Board, 98 s], [131 µs], [363 µs], [4,8–130 µs],
    [30 s nach der Last], [22 µs], [150 µs], [7,0–78 µs],
  ),
  caption: [PTP unter Last (Laborbuch, Abschnitt 5).],
)

Wie viel von der Wartezeit Δ im Versatz landet, hängt von der Laufzeit ab, mit der `ptp4l` gerade rechnet. Es misst sie etwa einmal pro Sekunde aus beiden Richtungen und nimmt den Median der letzten 10 Messungen (`delay_filter_length`). Solange noch die Laufzeit ohne Last gilt, erscheint das ganze Δ als Versatz. Wartet jede Sync-Nachricht dauerhaft gleich lange, steigt die gemessene Laufzeit um Δ/2, und die andere Hälfte bleibt als Fehler. Den zieht der Regler aus dem angezeigten Versatz heraus, indem er die PHC um Δ/2 falsch stellt. Ein gleichbleibender Fehler dieser Art ist also unsichtbar. Unter `scp` wartet jede Sync-Nachricht anders lange, deshalb schwankt der Versatz, und die gemessene Laufzeit stieg auf bis zu 130 µs.

Mit Beginn der Last springt der Versatz sofort auf etwa 220 µs. Warum nicht auf die 123 µs aus der Rechnung, ist nicht geklärt. Vermutlich steht im Ausgangsport schon ein zweiter Rahmen bereit. 363 µs sind bei 48 kHz etwa 17 Samples. Der Puffer eines Empfängers muss neben der Laufzeit im Netz also auch diesen Fehler der Uhr abdecken.

Was helfen würde:

- *Gigabit am Empfänger:* Die Wartezeit pro Rahmen sinkt auf etwa 12 µs. Der BBB hat aber nur einen PHY für 100 Mbit/s (LAN8710A).
- *Ein Switch mit Transparent Clock* nach IEEE 1588 misst die Verweilzeit jeder PTP-Nachricht und trägt sie in die Nachricht ein. Der SG250 kann das nicht.
- *Die Leitung zum Empfänger nicht volllaufen lassen.* Im Labor heißt das: kein `scp`, während gemessen wird.

== IGMP im Betrieb <kap-netz-igmp>

Mit IGMP Snooping kommt ein Strom nur an, solange ein Programm auf dem BBB seiner Gruppe beigetreten ist. Ein Strom belegt etwa 2,9 Mbit/s, also weniger als 3 % der Leitung zum BBB. Zwei Eigenheiten des Labors:

- *Leave und Join kurz hintereinander* brachten den Empfang aus dem Tritt. Schloss `rtp-rx` den SAP-Socket und trat sofort der RTP-Gruppe bei, kamen genau 2711 Pakete an (2,7 s), danach keines mehr. Startete `rtp-play` direkt nach `rtp-rx` oder nach einem `restart` des Dienstes, endete der Strom nach 2 bis 4 s. Das geschah nur mit IGMP in Version 3, die Linux von sich aus sendet. Mit `force_igmp_version = 2` lief der Strom in allen Versuchen weiter (Tabelle unten). Ob Kernel oder Switch bei Version 3 falsch liegt, zeigt erst ein Mitschnitt; auf dem Board gibt es kein `tcpdump`. `rtp-rx` hält den SAP-Socket weiter offen, das schadet nicht.
- *Der Kernel sendet ein Leave erst,* wenn der letzte Socket des Rechners die Gruppe verlässt. Ein zweiter Empfänger auf dem Board verhindert das Leave also.

#figure(
  table(
    columns: (auto, 1fr, 1fr, 1fr),
    table.header[IGMP][Lauf 1][Lauf 2][Lauf 3],
    [v3], [3035 / 4253, abgerissen], [3021 / 4560, abgerissen], [--],
    [v2], [3014 / 10 014], [3031 / 9031], [3022 / 10 022],
  ),
  caption: [Neustart von `rtp-play` nach etwa 1 s Pause: Pakete 4 s und 10 s danach. Zwischen 4 und 10 s hätten es 6000 sein müssen; mit v3 kamen nur 1200 bis 1500 an (Laborbuch, Abschnitt 8).],
)

Seit Image 0.4.0 setzt das Rezept `sysctl-conf` die Version beim Booten fest auf 2 (@kap-plattform-sysctl). Mit 0.4.0 spielte `rtp-play` nach jedem `restart` ohne Abriss weiter, beim längsten Lauf 45 s ohne Verlust.

#entscheidung(
  [IGMP fest auf Version 2],
  lage: [Mit IGMPv3, der Voreinstellung von Linux, riss der Strom nach einem schnellen Austritt und Wiedereintritt ab, also bei jedem Neustart des Dienstes.],
  optionen: [Version 3 lassen und Neustarts verzögern; den Switch umstellen; Version 2 im Kernel erzwingen.],
  wahl: [`net.ipv4.conf.all.force_igmp_version = 2` in `/etc/sysctl.conf`, eingelesen vor dem Netzwerk.],
  beleg: [AES67 verlangt IGMPv2, die Einstellung entspricht also der Norm. Mit v2 riss der Strom in keinem Versuch ab. Eine Pause im Dienst hätte nur einen Teil der Fälle abgefangen, und der Switch ist nicht Teil des Systems, das andere nachbauen.],
)

== Senden vom BBB: eigene TX-Queues <kap-netz-queues>

=== Der Fund

`rtp-tx` misst für jedes Paket, wann der Treiber es an die Hardware gibt (Kapitel zum Senden). Unter `scp` kamen einzelne Pakete bis zu 4,5 ms zu spät, obwohl `rtp-tx` pünktlich aufwachte. Ein Trace mit `ftrace` zeigte den Weg eines verspäteten Pakets, gekürzt:

```
rtp-tx-635       6535.401373: net_dev_queue: skbaddr=1209348d len=342
rtp-tx-635       6535.401380: qdisc_enqueue: skbaddr=1209348d
dropbear-630     6535.402100: qdisc_dequeue: skbaddr=1209348d
dropbear-630     6535.402723: net_dev_start_xmit: skbaddr=1209348d
dropbear-630     6535.403629: net_dev_xmit: skbaddr=1209348d len=342 rc=0
```

`rtp-tx` legt das Paket nur in die Warteschlange (qdisc) und schläft wieder. An den Treiber gibt es erst 2,3 ms später `dropbear` weiter, der SSH-Server, über den `scp` läuft.

Der Grund liegt in der qdisc: `eth0` hatte eine einzige TX-Queue mit einer gemeinsamen qdisc. Eine qdisc arbeitet immer nur ein Thread ab. Wer sie nicht bekommt, legt sein Paket hinein und kehrt zurück, der gerade arbeitende Thread schickt es mit. `qdisc_run_begin()` versucht es dabei nur einmal (`include/net/sch_generic.h`), wer zu spät kommt, wartet nicht. Deshalb erbt `dropbear` auch nicht die hohe Priorität von `rtp-tx`. Ohne RT läuft die qdisc mit gesperrten Softirqs und ist nach Mikrosekunden fertig. Unter PREEMPT_RT ist auch dieser Abschnitt unterbrechbar. `dropbear` mit normaler Priorität wird mitten in der qdisc verdrängt, sogar von `sftp-server` mit gleicher Priorität, und das RTP-Paket wartet.

=== Die Lösung

Der Netzwerkteil des AM335x hat acht TX-Kanäle in seinem DMA-Controller (CPDMA), genutzt war einer. Mit `mqprio` bekommt jede Klasse von Paketen eine eigene Queue mit eigener qdisc (@abb-txqueues):

#figure(
  diagram(
    spacing: (8mm, 4.5mm),
    node-stroke: 0.7pt,
    node-inset: 5pt,
    node-corner-radius: 2pt,
    node-shape: rect,
    edge-stroke: 0.9pt,
    label-size: 8pt,
    node((0, 0), text(weight: "bold")[Vorher], stroke: none),
    node((0, 1), [`rtp-tx` #klein[FIFO 60]], name: <a1>, fill: hell(farbe.rtp), width: 26mm),
    node((0, 2), [`dropbear` #klein[normal]], name: <a2>, fill: hell(farbe.sap), width: 26mm),
    node((1, 1.5), align(center)[eine qdisc \ #klein[`pfifo_fast`]], name: <aq>, width: 24mm),
    node((2, 1.5), align(center)[DMA-Kanal 7], name: <ad>, width: 22mm),
    node((3, 1.5), align(center)[Leitung], name: <al>, width: 16mm),
    edge(<a1>, <aq>, "-|>", stroke: 0.9pt + farbe.rtp),
    edge(<a2>, <aq>, "-|>", stroke: 0.9pt + farbe.sap),
    edge(<aq>, <ad>, "-|>", [`dropbear` \ arbeitet ab]),
    edge(<ad>, <al>, "-|>"),
    node((0, 3.4), text(weight: "bold")[Nachher], stroke: none),
    node((0, 4.4), [`ptp4l` #klein[DSCP 46]], name: <b0>, fill: hell(farbe.ptp), width: 26mm),
    node((0, 5.4), [`rtp-tx` #klein[`SO_PRIORITY` 5]], name: <b1>, fill: hell(farbe.rtp), width: 26mm),
    node((0, 6.4), [`dropbear`, Rest], name: <b2>, fill: hell(farbe.sap), width: 26mm),
    node((1, 4.4), [qdisc Klasse 0], name: <bq0>, width: 24mm),
    node((1, 5.4), [qdisc Klasse 1], name: <bq1>, width: 24mm),
    node((1, 6.4), [qdisc Klasse 2], name: <bq2>, width: 24mm),
    node((2, 4.4), [DMA-Kanal 7], name: <bd0>, width: 22mm),
    node((2, 5.4), [DMA-Kanal 6], name: <bd1>, width: 22mm),
    node((2, 6.4), [DMA-Kanal 5], name: <bd2>, width: 22mm),
    node((3, 5.4), align(center)[Leitung \ #klein[feste Rang- \ folge]], name: <bl>, width: 16mm),
    edge(<b0>, <bq0>, "-|>", stroke: 0.9pt + farbe.ptp),
    edge(<b1>, <bq1>, "-|>", stroke: 0.9pt + farbe.rtp),
    edge(<b2>, <bq2>, "-|>", stroke: 0.9pt + farbe.sap),
    edge(<bq0>, <bd0>, "-|>"),
    edge(<bq1>, <bd1>, "-|>"),
    edge(<bq2>, <bd2>, "-|>"),
    edge(<bd0>, <bl>, "-|>"),
    edge(<bd1>, <bl>, "-|>"),
    edge(<bd2>, <bl>, "-|>"),
  ),
  caption: [TX-Weg vorher und nachher. Vorher teilten sich alle Sender eine qdisc, und wer sie gerade abarbeitete, schickte die Pakete der anderen mit. Nachher hat jede Klasse ihre eigene.],
) <abb-txqueues>

Die Klasse eines Pakets folgt aus seiner Priorität im Socket (`skb->priority`). Die setzt `SO_PRIORITY`. Eine Falle: `IP_TOS` überschreibt sie mit `rt_tos2priority()` (`net/ipv4/ip_sockglue.c`), einer Tabelle aus der Zeit der alten TOS-Bits:

#figure(
  table(
    columns: (auto, auto, auto, auto, auto, auto),
    table.header[Sender][DSCP][`IP_TOS`][Priorität][Klasse][DMA-Kanal],
    [`ptp4l`], [46], [0xB8], [4 (aus `IP_TOS`)], [0], [7 (zuerst)],
    [`rtp-tx`], [34], [0x88], [5 (`SO_PRIORITY` nach `IP_TOS`)], [1], [6],
    [alle anderen], [0], [0x00], [0], [2], [5],
  ),
  caption: [Von DSCP zur Queue. `ptp4l` setzt über UDP nur `IP_TOS`; seine Option `socket_priority` gilt nur für den Transport über Layer 2.],
)

Das Init-Skript `/etc/init.d/eth-queues` (Rezept `meta-bbb/recipes-connectivity/eth-queues`, Start S15) richtet das ein:

```
ethtool -L eth0 tx 3
tc qdisc replace dev eth0 root handle 100: mqprio num_tc 3 \
    map 2 2 2 2 0 1 2 2 2 2 2 2 2 2 2 2 queues 1@0 1@1 1@2 hw 1
```

Der Treiber legt TX-Queue _i_ auf DMA-Kanal 7 − _i_ (`cpsw_ethtool.c`), und der CPDMA bedient die Kanäle in fester Rangfolge, Kanal 7 zuerst. Mit `hw 1` lädt der Treiber `mqprio` zusätzlich in den Switch des AM335x (`cpsw_set_mqprio()` in `cpsw_priv.c`), Klasse 0 bekommt dort den höchsten FIFO. Dazu braucht der Kernel `CONFIG_NET_SCH_MQPRIO` (`mqprio.cfg`) und das Image `tc` aus `iproute2-tc`. `tc -s qdisc show dev eth0` zeigte danach, dass es wirkt: Die qdisc der Klasse 1 hatte genau die 60 000 RTP-Pakete eines Laufs verschickt, die der Klasse 0 die 97 PTP-Pakete.

#figure(
  table(
    columns: (auto, auto, auto, auto, auto, auto),
    table.header[Last][TX-Queues][tx mittel / max][tx > 0,5 ms][tx > 1 ms][tx > 2 ms],
    [`scp`], [eine], [0,31 / 4,50 ms], [6 428], [600], [64],
    [`scp`], [drei], [0,25 / 0,62 ms], [29], [0], [0],
    [keine], [drei], [0,16 / 0,29 ms], [0], [0], [0],
    [CPU], [drei], [0,18 / 0,37 ms], [0], [0], [0],
  ),
  caption: [Abstand vom Sollzeitpunkt bis zum Treiber, je 60 s, RT-Kernel, `rtp-tx -r 60` (Laborbuch, Abschnitt 6).],
)

#entscheidung(
  [Eigene TX-Queues für PTP und RTP],
  lage: [Unter `scp` schickte `dropbear` die RTP-Pakete mit, mit normaler Priorität, und wurde dabei verdrängt. Einzelne Pakete kamen bis zu 4,5 ms zu spät beim Treiber an.],
  optionen: [`dropbear` höher priorisieren (hilft nur gegen diesen einen Sender); qdisc `noqueue` (kein Warten, aber Verluste, wenn der Ring des Treibers voll ist); eigene Queues mit `mqprio`; nichts tun (die 5 ms Latenz des AVIO reichen noch).],
  wahl: [Drei Queues mit `mqprio`: PTP, RTP, Rest. Der Treiber und der DMA-Controller unterstützen das, und die Rangfolge gilt dann auch in der Hardware.],
  beleg: [Unter `scp` sinkt die größte Verspätung von 4,5 ms auf 0,62 ms, ohne ein einziges Paket über 1 ms.],
)

== Empfang auf dem BBB

Kommt ein Paket an, löst der Netzwerkteil einen Interrupt aus. Unter PREEMPT_RT läuft die Behandlung als Thread (`irq/32-4a100000.switch` und zwei weitere) mit SCHED_FIFO 50. Dort holt NAPI die Pakete ab und schiebt sie durch den Netzwerkstapel bis in den Socket. Ein Programm bekommt sein Paket also erst, wenn dieser Thread gelaufen ist.

Daraus folgen zwei Regeln für den Prioritätenplan:

- Wer auf Pakete wartet, braucht die Interrupt-Threads. `ptp4l` läuft deshalb mit 40 unter ihnen, nicht über ihnen: Über ihnen würde es nichts schneller bekommen.
- Wer über ihnen läuft, darf nie länger am Stück rechnen. Ein Logger mit SCHED_FIFO 60, der pro Durchlauf etwa 24 ms rechnete, verzögerte die Pakete einmal pro Sekunde um bis zu 40 ms. Dasselbe traf den DMA-Thread des USB-Teils (Kapitel zur Wiedergabe).

`rtp-rx` stellt die Größe des Empfangspuffers mit `SO_RCVBUF` ein und meldet über `SO_RXQ_OVFL`, wie viele Pakete der Kernel verworfen hat, weil der Puffer voll war. Die Zeitstempel beim Empfang (`SO_TIMESTAMPNS`) setzt der Kernel in diesem Weg, nach Interrupt und NAPI. Sie enthalten deshalb die Wartezeit auf den Interrupt-Thread.

#fragen(
  [Warum kann Strict Priority eine PTP-Nachricht nicht davor bewahren, hinter einem großen Paket zu warten?],
  [Wie groß ist der Fehler der Uhr, wenn die Sync-Nachrichten dauerhaft gleich lange warten, und warum nur die Hälfte?],
  [Warum hat `dropbear` die RTP-Pakete von `rtp-tx` verschickt, und warum hat es dabei nicht dessen Priorität geerbt?],
  [Warum reicht `SO_PRIORITY` allein nicht, und in welcher Reihenfolge müssen `IP_TOS` und `SO_PRIORITY` gesetzt werden?],
  [Warum läuft `ptp4l` unter den Interrupt-Threads und nicht über ihnen?],
)
