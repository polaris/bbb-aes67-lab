#import "../vorlage.typ": *

= Überblick <kap-ueberblick>

Dieses Handbuch beschreibt das System als Ganzes: welche Teile es gibt, wie sie zusammenspielen und warum sie so gebaut sind. Es ist nach Themen gegliedert. Das Laborbuch `docs/aes67.md` folgt dagegen den Schritten des Plans und enthält alle Messungen in der Reihenfolge, in der sie entstanden sind. Wo das Handbuch Zahlen nennt, fasst es zusammen und verweist für Einzelheiten auf das Laborbuch. Die Grundlage aus Yocto, PTP und SWUpdate beschreibt `docs/anleitung.md`.

== Ziel und Stand

Ziel ist ein eigener AES67-Stack in C++. Er läuft zuerst unter Linux auf einem BeagleBone Black (BBB) und soll später unter Zephyr auf einem STM32 laufen. Daraus folgt die wichtigste Regel für den Code: Alles, was nicht vom Betriebssystem abhängt, steht in einem portablen Kern ohne Betriebssystem-Header, ohne Ausnahmen und ohne Speicheranforderung im Paketpfad. Linux-spezifisches liegt in einer dünnen Plattformschicht darüber (@kap-ueberblick-repo).

Heute kann das System:

- *Empfangen:* `rtp-rx` findet einen Strom über SAP, empfängt ihn, zählt Verluste und misst das Alter jedes Pakets gegen die PTP-Zeit.
- *Senden:* `rtp-tx` sendet einen eigenen AES67-Strom mit Sinustönen, kündigt ihn per SAP an und wird vom Dante Controller als Sender erkannt.
- *Abspielen:* `rtp-play` gibt einen Strom über einen USB-Audio-Adapter aus, mit fester Verzögerung zur PTP-Zeit. Ein Lauf über fast 12 Stunden hatte keine Aussetzer.
- *Zeit:* Der BBB folgt dem PTP-Grandmaster mit Hardware-Zeitstempeln. Der Versatz liegt ohne Last bei etwa 40 ns (rms).

=== Umfang: welcher Teil von AES67 <kap-ueberblick-umfang>

Der Stack deckt den Teil von AES67 ab, den Dante im AES67-Modus braucht, in beide Richtungen, dazu die Formate, die AES67 von Empfängern verlangt oder empfiehlt. Er setzt nicht die ganze Norm um. Umgesetzt sind:

- Medientakt nach RFC 7273: `ts-refclk` mit PTP, `mediaclk:direct` mit Versatz.
- RTP über UDP und IPv4 als Multicast, L16 und L24, bis zu 8 Kanäle. Pflicht sind 48 kHz und 1 ms; der Sender kann außerdem 96 kHz und Paketzeiten von 125 µs bis 4 ms.
- SDP lesen und schreiben, SAP empfangen, ankündigen und löschen.
- DSCP 34 für RTP und 46 für PTP (`ptp4l`).
- Empfang mit fester Latenz zur PTP-Zeit, mit Ausgleich der Drift.
- Der Dante Controller erkennt den eigenen Sender und spielt ihn ab.

#figure(
  table(
    columns: (auto, 1fr, 1.3fr),
    table.header[Punkt][Stand im Stack][Was AES67 verlangt, Stand der Prüfung],
    [L16 und L24], [Empfänger nehmen beides an, der Sender kann beides (`-e`). Ausgabe auf 16 Bit mit TPDF-Dither.], [Pflicht: Empfänger müssen L16 und L24 können, Sender eines davon. Erfüllt.],
    [Unicast], [Der Empfänger tritt immer einer Multicast-Gruppe bei. SIP fehlt.], [Pflicht: Unicast und Multicast, für Unicast SIP, auch ohne Server. Offen.],
    [Paketzeit], [Sender: 125 µs bis 4 ms (`-t`). `rtp-play` sauber bei 1 und 4 ms, bei 250 und 333 µs nicht, solange der Sender auf demselben Board läuft.], [1 ms ist Pflicht und erfüllt. 125 µs, 250 µs, 333 µs und 4 ms sind empfohlen.],
    [Abtastrate], [48 kHz; der Sender auch 96 kHz (`-R`).], [48 kHz ist Pflicht, 44,1 und 96 kHz sind empfohlen.],
    [RTCP], [Fehlt; eintreffendes RTCP stört nicht.], [Empfohlen, nicht Pflicht. Tolerieren ist Pflicht und erfüllt.],
    [Erkennung], [Nur SAP, kein mDNS/DNS-SD.], [AES67 nennt mehrere Verfahren, schreibt aber keines vor.],
    [PTP], [Den Client stellt `ptp4l`, nicht der Stack.], [Pflicht: Default Profile nach IEEE 1588-2008, nur Slave ist erlaubt. Unter Zephyr eine offene Frage (Fahrplan).],
    [`rtp-play`], [Ein Strom zur Zeit, Ausgabe mit 2 Kanälen und 16 Bit wegen des Adapters. Jitter und Paketalter zeigt nur `rtp-rx`.], [Entschieden: `rtp-rx` bleibt das Diagnosewerkzeug. `rtp-play` hält sich an eine Quelle (SSRC) und zählt Verluste.],
    [Interoperabilität], [Nur mit Dante (AVIO) und dem eigenen Sender getestet.], [--],
  ),
  caption: [Was fehlt oder ungeprüft ist, Stand 31.12.2026. Die vollständige Liste mit Pflicht und Empfehlung, Quellen und Testergebnissen steht in `aes67/docs/aes67-konformitaet.md`; sie wird nach jeder Änderung am Stack nachgezogen.],
) <tab-umfang>

Zwei weitere Pflichten erfüllt der Stack ebenfalls: Ein Empfänger muss mindestens das Dreifache der Paketzeit puffern, `rtp-play` puffert 10 ms bei 1 ms Paketzeit. Ein Sender muss mit weniger Schwankung als 17 Paketzeiten senden, bei `rtp-tx` kommt kein Paket mehr als 0,62 ms nach dem Soll beim Treiber an.

=== Fahrplan

Der Weg hat zwei Phasen (@abb-fahrplan). Der BBB ist die Linux-Referenz: Dort entsteht und reift der Stack, mit allen Werkzeugen, die Linux zum Messen und Verfolgen bietet. Das eigentliche Ziel ist ein Mikrocontroller, ein STM32 mit Ethernet und PTP-Zeitstempeln unter Zephyr.

#figure(
  diagram(
    spacing: (7mm, 6mm),
    node-stroke: 0.7pt,
    node-inset: 7pt,
    node-corner-radius: 3pt,
    node-shape: rect,
    edge-stroke: 1pt,
    node((0, 0), align(center)[*Phase 1* \ Linux-Referenz auf dem BBB \ #klein[Schritte 0 bis 6: Empfangen, \ Senden, Abspielen]],
      name: <f1>, width: 46mm, fill: rgb("#e6f4ea")),
    node((1, 0), align(center)[*Schritt 7* \ Aufräumen \ #klein[Rezept und Dienste im Image, \ Stack in eigenes Repository]],
      name: <f2>, width: 46mm, fill: rgb("#fff8e1")),
    node((2, 0), align(center)[*Phase 2* \ Zephyr auf dem STM32 \ #klein[eigener Plan: Board, PTP, \ Audio über I2S/SAI, MCUboot]],
      name: <f3>, width: 46mm, stroke: (paint: luma(110), dash: "dashed")),
    node((0, 0.85), klein[fertig], stroke: none),
    node((1, 0.85), klein[offen], stroke: none),
    node((2, 0.85), klein[noch nicht geplant], stroke: none),
    edge(<f1>, <f2>, "-|>"),
    edge(<f2>, <f3>, "-|>"),
  ),
  caption: [Fahrplan. Phase 2 bekommt einen eigenen Plan, wenn Schritt 7 fertig ist.],
) <abb-fahrplan>

#figure(
  table(
    columns: (auto, 1fr, auto),
    table.header[Schritt][Inhalt][Stand],
    [0], [Arbeitsumgebung: PTP-Dienste, SDK, CMake, Debuggen], [fertig],
    [1], [Verkehr des AVIO mitschneiden und verstehen], [fertig],
    [2], [SAP und SDP lesen, `sap-list`], [fertig],
    [3], [RTP empfangen, `rtp-rx`], [fertig],
    [4], [Zeitbezug: Paketalter, PHC direkt lesen, Neustart des AVIO], [fertig],
    [5], [Senden, `rtp-tx`; dazu PREEMPT_RT und eigene TX-Queues], [fertig],
    [6], [Wiedergabe über USB-Audio, `rtp-play`], [fertig],
    [7], [Aufräumen und veröffentlichen: Rezept, Dienste, eigenes Repository für den Stack], [begonnen],
  ),
  caption: [Schritte der Phase 1 (`PLAN-aes67.md`).],
)

*Eigenes Repository.* Zu Beginn von Schritt 7 zieht der Stack mit seiner Geschichte in ein eigenes Repository um. Dafür sprechen zwei Gründe: Das Yocto-Rezept kann den Stack dann per Git holen, statt dass Programme von Hand nach `/data` kopiert werden. Und unter Zephyr kann ihn ein Modul einbinden, ohne die Yocto-Teile mitzuziehen. In diesem Repository blieben die Yocto-Layer und die Anleitung.

*Phase 2.* Für Zephyr klärt der Plan vorab: welches Board, ob der PTP-Stack von Zephyr das AES67-Profil abdeckt (Domäne, Intervalle, UDP über IPv4), Audio über I2S oder SAI mit einem Codec, und MCUboot statt SWUpdate mit denselben Ideen (A/B, Rückfall, Signatur). Was vom heutigen Code mitgeht, zeigt die Tabelle:

#figure(
  table(
    columns: (auto, 1fr),
    table.header[Teil][Unter Zephyr],
    [Kern: RTP, Statistik, Zeitrechnung, L24, Puffer, Resampler, Regler], [geht unverändert mit: keine Header des Betriebssystems, keine Speicheranforderung],
    [Kern: SDP, SAP, PTP-Management], [geht mit, nutzt aber `std::string` und `std::vector`, fordert also beim Parsen Speicher an (nicht im Paketpfad)],
    [Plattform: Sockets (`udp`)], [neu, auf Basis der Sockets von Zephyr],
    [Plattform: PHC und Uhren], [neu: die PTP-Uhr des Ethernet-Treibers direkt, ohne den Umweg über die Systemuhr],
    [Plattform: Abfrage von `ptp4l`], [entfällt, Zephyr bringt einen eigenen PTP-Stack mit],
    [Plattform: ALSA], [neu: I2S oder SAI. Koppelt eine PLL den Audiotakt an PTP, braucht es keinen Resampler],
    [Programme], [neu als Zephyr-Anwendung],
  ),
  caption: [Was vom Code nach Zephyr mitgeht.],
)

== Der Aufbau im Labor <kap-ueberblick-aufbau>

@abb-aufbau zeigt die Geräte. Alle hängen an einem Switch im selben Netz `192.168.178.0/24`.

#figure(
  diagram(
    spacing: (13mm, 8mm),
    node-stroke: 0.7pt,
    node-inset: 6pt,
    node-corner-radius: 3pt,
    node-shape: rect,
    edge-stroke: 0.8pt,
    node((0, 0), align(center)[*PC* (Windows) \ #klein[Dante Controller, Wireshark, \ WSL2 mit Yocto und SDK]],
      name: <pc>, width: 40mm),
    node((0, 2), align(center)[*AVIO USB* \ #klein[Dante-Adapter, .111 \ PTP-Grandmaster, Sender]],
      name: <avio>, width: 40mm, fill: hell(farbe.ptp)),
    node((1, 1), align(center)[*Switch SG250* \ #klein[.110, Vorrang nach DSCP, \ IGMP Snooping]],
      name: <sw>, width: 34mm),
    node((1, 2.5), align(center)[*Router* \ #klein[.1, IGMP-Querier]], name: <router>, width: 28mm),
    node((2, 1), align(center)[*BeagleBone Black* \ #klein[.115, AM335x, 1 GHz, PREEMPT_RT \ 5-V-Netzteil an der Hohlbuchse]],
      name: <bbb>, width: 44mm, fill: hell(farbe.rtp)),
    node((2, 2.6), align(center)[*UCA202* \ #klein[USB-Audio, 16 Bit]], name: <uca>, width: 28mm,
      fill: hell(farbe.usb)),
    node((2, 3.7), align(center)[*Kopfhörer* \ #klein[DT 770 PRO, 250 Ω]], name: <hp>, width: 28mm),
    edge(<pc>, <sw>, "-", klein[Ethernet]),
    edge(<avio>, <sw>, "-", klein[Ethernet], label-side: right),
    edge(<router>, <sw>, "-"),
    edge(<sw>, <bbb>, "-", klein[Ethernet]),
    edge(<pc>, <avio>, "-", stroke: 0.8pt + farbe.usb, klein[USB: Audio \ vom PC]),
    edge(<bbb>, <uca>, "-", stroke: 0.8pt + farbe.usb, klein[USB]),
    edge(<uca>, <hp>, "-", klein[analog]),
    edge(<pc>, <bbb>, "--", bend: 25deg, stroke: 0.6pt + luma(120), klein[serielle Konsole]),
  ),
  caption: [Aufbau im Labor. Adressen im Netz `192.168.178.0/24`, abgekürzt mit der letzten Stelle.],
) <abb-aufbau>

#figure(
  table(
    columns: (auto, 1fr),
    table.header[Gerät][Rolle],
    [AVIO USB], [Dante-Adapter von Audinate, Firmware 4.2.4.1, im Modus AES67. Für Windows ist er eine USB-Soundkarte: Was der PC abspielt, sendet der AVIO als RTP-Strom ins Netz. Er ist der PTP-Grandmaster. Seine Uhr zählt ab dem Einschalten (Zeitskala ARB), nicht ab 1970. Strom bekommt er über USB vom PC.],
    [Switch SG250], [Leitet PTP vor RTP vor allem anderen weiter (Vorrang nach DSCP, Strict Priority). IGMP Snooping schickt Multicast nur an Ports, deren Geräte die Gruppe abonniert haben.],
    [BeagleBone Black], [Das Zielsystem: TI AM335x (ARM Cortex-A8, 1 GHz), 512 MB RAM, eMMC, Ethernet mit 100 Mbit/s. Der Netzwerkteil (CPSW) hat eine Uhr mit Hardware-Zeitstempeln (CPTS) für PTP. Das Image baut Yocto 6.0, der Kernel ist Linux 6.18 mit PREEMPT_RT. Updates kommen per SWUpdate auf eine von zwei Systempartitionen (A/B).],
    [UCA202], [USB-Audio-Adapter von Behringer, nur 16 Bit. Sein DAC folgt dem USB-Rahmentakt des BBB (@kap-ueberblick-sample).],
    [PC], [Windows mit Dante Controller und Wireshark. Unter WSL2 laufen der Yocto-Build, das SDK und VS Code. Über einen USB-Seriell-Wandler hängt die Konsole des BBB am PC.],
    [Netzteil], [Versorgt den BBB über die Hohlbuchse. Vorher hing er am Mini-USB eines Hub-Ports. Unter Last brach dann die 5-V-Spannung am USB-Port ein, und der UCA202 fiel ab (@kap-ueberblick-stand).],
  ),
  caption: [Die Geräte und ihre Rollen.],
)

== Was über das Netz läuft <kap-ueberblick-netz>

AES67 setzt auf drei Protokolle, jedes mit einer eigenen Aufgabe:

- *PTP* (IEEE 1588-2008) verteilt die Zeit. Alle Geräte stellen ihre Uhr auf die des Grandmasters, auf weniger als eine Mikrosekunde genau. Darauf beruht alles andere.
- *SAP* (RFC 2974) kündigt Ströme an. Jede Ankündigung trägt ein *SDP* (RFC 4566), das einen Strom beschreibt: Adresse, Format, Bezugsuhr.
- *RTP* (RFC 3550) trägt das Audio. Bei AES67 ist ein Paket üblicherweise 1 ms lang: 48 Samples pro Kanal bei 48 kHz, 24 Bit (L24) oder 16 Bit (L16).

Alles läuft als Multicast. Ein Sender schickt jedes Paket einmal, der Switch verteilt es an alle, die die Gruppe abonniert haben.

#figure(
  diagram(
    spacing: (15mm, 6.5mm),
    edge-stroke: 1pt,
    label-size: 8pt,
    node(enclose: ((0, 0), (0, 6)), align(center + horizon)[*AVIO*], name: <a>, width: 16mm,
      stroke: 0.7pt, fill: hell(farbe.ptp), corner-radius: 3pt),
    node(enclose: ((6, 0), (6, 6)), align(center + horizon)[*BBB*], name: <b>, width: 16mm,
      stroke: 0.7pt, fill: hell(farbe.rtp), corner-radius: 3pt),
    edge((0, 0), (6, 0), "-|>", stroke: 1pt + farbe.ptp, snap-to: (<a>, <b>), label-side: center, label-fill: white,
      klein[PTP: Sync, Follow_Up (4/s), Announce (1/s)]),
    edge((6, 1), (0, 1), "-|>", stroke: 1pt + farbe.ptp, snap-to: (<b>, <a>), label-side: center, label-fill: white,
      klein[PTP: Delay_Req (etwa 1/s)]),
    edge((0, 2), (6, 2), "-|>", stroke: 1pt + farbe.ptp, snap-to: (<a>, <b>), label-side: center, label-fill: white,
      klein[PTP: Delay_Resp]),
    edge((0, 3), (6, 3), "-|>", stroke: 1pt + farbe.sap, snap-to: (<a>, <b>), label-side: center, label-fill: white,
      klein[SAP mit SDP, alle 30 s]),
    edge((0, 4), (6, 4), "-|>", stroke: 2pt + farbe.rtp, snap-to: (<a>, <b>), label-side: center, label-fill: white,
      klein[RTP: 1000 Pakete/s, je 48 Samples × 2 Kanäle]),
    edge((6, 5), (0, 5), "-|>", stroke: 1pt + farbe.rtp, snap-to: (<b>, <a>), label-side: center, label-fill: white,
      klein[RTP von `rtp-tx` (Test)]),
    edge((6, 6), (0, 6), "-|>", stroke: 1pt + farbe.sap, snap-to: (<b>, <a>), label-side: center, label-fill: white,
      klein[SAP von `rtp-tx`]),
  ),
  caption: [Datenflüsse zwischen AVIO und BBB. Farben: PTP orange, RTP blau, SAP grau.],
) <abb-fluesse>

#figure(
  table(
    columns: (auto, auto, auto, auto, 1fr),
    table.header[Fluss][Ziel][DSCP][Queue im Switch][Bemerkung],
    [PTP (v2)], [`224.0.1.129`, Port 319/320], [46], [8 (höchste)], [Ereignisse an 319, übrige Nachrichten an 320. Domäne 0, two-step.],
    [PTP (v1)], [`224.0.1.129`], [56 / 46], [8], [Dantes alte Uhr. `ptp4l` beachtet sie nicht.],
    [RTP vom AVIO], [`239.69.166.161:5004`], [34], [7], [L24, 48 kHz, 2 Kanäle, 1 ms. Dante vergibt die Adresse im Präfix `239.69.x.x`, nach einem Neustart des AVIO kann sie wechseln.],
    [RTP von `rtp-tx`], [`239.69.100.1:5004`], [34], [7], [Eigener Teststrom, 440 und 880 Hz.],
    [SAP], [`239.255.255.255:9875`], [0], [2], [Ankündigung alle 30 s, Löschung beim Beenden.],
  ),
  caption: [Flüsse mit Adressen und Vorrang. DSCP steht im IP-Kopf, der Switch ordnet danach in Queues ein.],
)

#merke[Der Vorrang folgt der Wichtigkeit: Ohne PTP gibt es keine gemeinsame Zeit, ohne RTP kein Audio, SAP darf warten. AES67 empfiehlt DSCP 46 (EF) für PTP und 34 (AF41) für RTP.]

== Der Weg eines Samples <kap-ueberblick-sample>

@abb-sample verfolgt ein Sample vom PC bis zum Kopfhörer.

#figure(
  diagram(
    spacing: (5.5mm, 9mm),
    node-stroke: 0.7pt,
    node-inset: 5pt,
    node-corner-radius: 2pt,
    node-shape: rect,
    edge-stroke: 0.9pt,
    node(enclose: ((1, 0), (3, 0)), fill: hell(farbe.ptp), stroke: (paint: farbe.ptp, dash: "dashed"),
      inset: 7pt, layer: -1, name: <d-ptp>),
    node(enclose: ((5, 0), (6, 0)), fill: hell(farbe.quarz), stroke: (paint: farbe.quarz, dash: "dashed"),
      inset: 7pt, layer: -1, name: <d-quarz>),
    node((2, -0.95), text(size: 8.5pt, fill: farbe.ptp)[PTP-Takt (Grandmaster)], stroke: none),
    node((5.5, -0.95), text(size: 8.5pt, fill: farbe.quarz)[Takt des BBB-Quarzes], stroke: none),
    node((0, 0), align(center)[*PC* \ #klein[Audio]], name: <p0>, fill: white),
    node((1, 0), align(center)[*AVIO* \ #klein[tastet ab]], name: <p1>, fill: white),
    node((2, 0), align(center)[*Netz* \ #klein[RTP]], name: <p2>, fill: white),
    node((3, 0), align(center)[*Puffer* \ #klein[nach \ Zeitstempel]], name: <p3>, fill: white),
    node((4, 0), align(center)[*Resampler* \ #klein[Regler]], name: <p4>, fill: white),
    node((5, 0), align(center)[*ALSA* \ #klein[USB]], name: <p5>, fill: white),
    node((6, 0), align(center)[*UCA202* \ #klein[DAC]], name: <p6>, fill: white),
    node((7, 0), align(center)[*Ohr*], name: <p7>, fill: white),
    edge(<p0>, <p1>, "-|>", stroke: 0.9pt + farbe.usb),
    edge(<p1>, <p2>, "-|>", stroke: 0.9pt + farbe.rtp),
    edge(<p2>, <p3>, "-|>", stroke: 0.9pt + farbe.rtp),
    edge(<p3>, <p4>, "-|>"),
    edge(<p4>, <p5>, "-|>"),
    edge(<p5>, <p6>, "-|>", stroke: 0.9pt + farbe.usb),
    edge(<p6>, <p7>, "-|>"),
  ),
  caption: [Weg eines Samples. Der Resampler verbindet die beiden Taktbereiche.],
) <abb-sample>

+ Der AVIO tastet das Audio vom PC im Takt der PTP-Uhr ab. Je 48 Samples pro Kanal kommen in ein RTP-Paket.
+ Jedes Paket trägt einen RTP-Zeitstempel. Bei AES67 mit `a=mediaclk:direct=0` ist er die Nummer des ersten Samples, gezählt ab dem Nullpunkt der PTP-Zeit (modulo 2#super[32]). Damit hat jedes Sample eine absolute Zeit.
+ `rtp-play` legt die Samples in einen Puffer, an die Stelle ihres Zeitstempels. Ein verlorenes Paket hinterlässt dort eine Lücke, die als Stille herauskommt.
+ Das Sample mit der PTP-Zeit _t_ soll zur Zeit _t_ + 10 ms am Ausgang sein. Das ist die eingestellte Latenz.
+ Der DAC des UCA202 läuft nicht im PTP-Takt. Er folgt dem USB-Rahmentakt, den der BBB aus seinem Quarz erzeugt, und der läuft 43 ppm zu schnell. Ohne Ausgleich liefe der Puffer in gut einer halben Minute leer. Ein Resampler gleicht das aus, ein Regler stellt sein Verhältnis ein (Kapitel zur Wiedergabe).

Die 10 ms verteilen sich so:

#figure(
  block(width: 100%)[
    #set text(size: 8.5pt)
    #grid(
      columns: (1.2fr, 1.8fr, 3fr, 4fr),
      rows: 9mm,
      gutter: 0pt,
      block(fill: hell(farbe.rtp), stroke: 0.5pt + farbe.rtp, width: 100%, height: 100%, inset: 3pt)[
        #align(center + horizon)[Netz \ ≈ 1,2]],
      block(fill: hell(farbe.ptp), stroke: 0.5pt + farbe.ptp, width: 100%, height: 100%, inset: 3pt)[
        #align(center + horizon)[Reserve im Puffer \ 1,5–2,7]],
      block(fill: hell(farbe.quarz), stroke: 0.5pt + farbe.quarz, width: 100%, height: 100%, inset: 3pt)[
        #align(center + horizon)[ALSA-Puffer \ 3]],
      block(fill: hell(farbe.usb), stroke: 0.5pt + farbe.usb, width: 100%, height: 100%, inset: 3pt)[
        #align(center + horizon)[USB unterwegs \ 4]],
    )
    #v(2pt)
    #grid(columns: (1fr, 1fr), align(left)[0 ms: PTP-Zeit des Samples], align(right)[10 ms: Ausgang des Treibers])
  ],
  caption: [Verzögerungsbudget bei 10 ms Latenz, in ms. Das „Netz“ ist das Alter des ersten Samples eines Pakets bei der Ankunft. FIFO und Filter im Adapter kommen hinzu, sie sind nicht gemessen.],
) <abb-budget>

== Die Programme auf dem BBB

#figure(
  table(
    columns: (auto, 1fr, auto, auto),
    table.header[Programm][Aufgabe][Priorität][Start],
    [`ptp4l`], [PTP-Client. Stellt die Hardware-Uhr (PHC) des Netzwerkteils auf den Grandmaster.], [FIFO 40], [Dienst S20],
    [`phc2sys`], [Stellt die Systemuhr nach der PHC, mit festem Versatz von 10#super[9] s.], [FIFO 40], [Dienst S30],
    [`eth-queues`], [Richtet drei TX-Queues ein: PTP, RTP, Rest (`mqprio`).], [--], [einmalig S15],
    [`irq-prio`], [Setzt die Interrupt-Threads von USB und USB-DMA auf FIFO 80.], [--], [einmalig S16],
    [`rtp-rx`], [Empfängt einen Strom, Statistik, WAV-Datei.], [normal], [von Hand],
    [`rtp-tx`], [Sendet einen Teststrom und kündigt ihn an.], [FIFO 60], [von Hand],
    [`rtp-play`], [Spielt einen Strom über ALSA ab.], [FIFO 70], [Dienst S40],
    [`sap-list`], [Zeigt die SAP-Ankündigungen im Netz.], [normal], [von Hand],
    [`clock-info`], [Vergleicht Systemuhr, TAI und PHC.], [normal], [von Hand],
    [`swupdate`], [Nimmt Updates über HTTP an (Port 8080).], [normal], [Dienst S70],
  ),
  caption: [Programme auf dem BBB. „FIFO n“ ist die Echtzeitpriorität SCHED_FIFO; die Interrupt-Threads des Kernels laufen mit 50.],
)

Die eigenen Programme kommen seit Version 0.2.0 des Images aus dem Paket `polenta-aes67` und liegen unter `/usr/bin`. Während der Entwicklung liegen neuere Stände zusätzlich unter `/data` auf der eMMC, die ein Update überlebt; sie werden mit vollem Pfad gestartet. Die Dienste startet `sysvinit` über die Skripte in `/etc/init.d`.

== Wo was liegt <kap-ueberblick-repo>

#block(breakable: false)[
```
bbb-aes67-lab/                      Git-Repository, Zweig master
├── PLAN-aes67.md                   der Plan mit Schritten und Lernfragen
├── conf/local.inc                  eigene Yocto-Einstellungen (z. B. RT-Kernel)
├── meta-bbb/                       eigener Yocto-Layer
│   ├── recipes-kernel/linux/       Kernel: RT, CPTS, mqprio, USB-Audio
│   ├── recipes-connectivity/       linuxptp (Dienste), eth-queues, sysctl-conf
│   ├── recipes-core/               Image bbb-image, irq-prio
│   └── recipes-multimedia/         polenta-aes67, polenta-services
├── meta-bbb-swupdate/              Layer für SWUpdate und das A/B-Update
├── aes67/                          Submodul polenta-aes67: der Stack (CMake)
│   ├── core/                       portabler Kern: Protokolle, Zeit, Puffer
│   ├── platform/linux/             Sockets, PHC, ptp4l-Abfrage, ALSA
│   ├── apps/                       rtp-rx, rtp-tx, rtp-play, sap-list, clock-info
│   ├── tests/                      Tests des Kerns, laufen auf dem PC
│   ├── docs/                       Konformitätsliste
│   └── .github/workflows/          CI und Releases
└── docs/
    ├── anleitung.md                Grundlage: Yocto, PTP, SWUpdate
    ├── aes67.md                    Laborbuch zu AES67 mit allen Messungen
    └── handbuch/                   dieses Handbuch
```
]

Der Stack liegt seit Schritt 7 in einem eigenen Repository, `polenta-aes67` auf GitHub. Das Labor bindet es als Git-Submodul unter `aes67/` ein; geklont wird deshalb mit `git clone --recurse-submodules`. Das Rezept `meta-bbb/recipes-multimedia/polenta-aes67` holt den Stack von dort ins Image, seit Image 0.5.0 das Release 0.1.1. Außerhalb des Repositorys liegen der Yocto-Build unter `~/bitbake-builds/poky-wrynose` und das SDK unter `~/sdk/bbb-6.0.4`. Auf dem Board liegen die Konfiguration von PTP unter `/etc/linuxptp/ptp4l.conf` und die eigenen Programme unter `/data`.

== Wichtige Funde auf einen Blick <kap-ueberblick-stand>

Die folgenden Kapitel erklären jeden Punkt. Hier die Übersicht, weil sie das Verständnis des Ganzen prägen:

- *Die Zeitskala des AVIO beginnt beim Einschalten* (ARB). Startet er neu, springt die PTP-Zeit zurück. `phc2sys` stellt die Systemuhr deshalb mit einem Versatz von 10#super[9] s, sonst müsste sie hinter `CLOCK_MONOTONIC` zurück, und das lehnt der Kernel ab.
- *Unter PREEMPT_RT sind Interrupts Threads mit Priorität.* Wer sie verdrängt, verzögert Netz und USB. Daraus entstand ein Prioritätenplan für alle Beteiligten.
- *Senden braucht eine eigene TX-Queue.* Sonst schickt ein anderer Prozess (hier der SSH-Server) die RTP-Pakete mit, mit seiner niedrigen Priorität. Gefunden mit `ftrace`.
- *Zwei Taktbereiche:* Der Strom hängt an PTP, der DAC am Quarz des BBB (43 ppm Unterschied). Resampler und Regler verbinden beide.
- *Strom ist auch ein Thema:* Über Mini-USB versorgt, brach unter Last die Spannung am USB-Port ein, und der Adapter fiel ab. Mit Netzteil an der Hohlbuchse ist das behoben.

#fragen(
  [Warum braucht ein AES67-Empfänger PTP, obwohl die Pakete auch ohne gemeinsame Uhr ankommen?],
  [Welche drei Protokolle laufen über das Netz, und wofür ist jedes da?],
  [Was genau bedeutet „Latenz 10 ms“ bei `rtp-play`, und welche Stationen teilen sich diese Zeit?],
  [In welchem Takt läuft der DAC des UCA202, und warum ist das ein Problem?],
  [Warum ist der Code in einen Kern und eine Plattformschicht getrennt?],
)
