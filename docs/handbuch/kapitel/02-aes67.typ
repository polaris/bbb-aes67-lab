#import "../vorlage.typ": *

= AES67 in Kürze <kap-aes67>

AES67 ist eine Norm der Audio Engineering Society, zuerst 2013 erschienen. Sie erfindet keine neuen Protokolle. Sie legt fest, wie vorhandene Standards zu verwenden sind, damit Geräte verschiedener Systeme Audio austauschen können: Dante, RAVENNA, Livewire und andere. Ein Dante-Gerät im AES67-Modus und ein eigener Empfänger auf dem BBB verstehen sich, weil beide dieselben Regeln einhalten. Auch SMPTE ST 2110-30 für Audio im Rundfunk baut auf AES67 auf.

Dieses Kapitel erklärt die Bausteine so weit, wie man sie für das System braucht, jeweils mit den Werten aus dem Labor. Die Norm selbst ist für Mitglieder der AES frei, sonst kostenpflichtig. Einen guten Einstieg bietet der frei erhältliche „AES67 Practical Guide“ von ALC NetworX (RAVENNA). Die RFCs sind frei.

== Die Protokolle im Stapel

#figure(
  block(width: 100%)[
    #set text(size: 9pt)
    #let schicht(body, fill: white, stroke: 0.6pt + luma(120)) = block(
      width: 100%, height: 100%, fill: fill, stroke: stroke, inset: 4pt, radius: 2pt,
      align(center + horizon, body))
    #grid(
      columns: (1fr, 1fr, 1fr),
      rows: (12mm, 9mm, 9mm, 9mm),
      gutter: 3pt,
      schicht(fill: hell(farbe.ptp))[*PTP* \ #klein[Zeit, Ports 319 und 320]],
      schicht(fill: hell(farbe.rtp))[*RTP* \ #klein[Audio, Port 5004]],
      schicht(fill: hell(farbe.sap))[*SAP* mit *SDP* \ #klein[Ankündigung, Port 9875]],
      grid.cell(colspan: 3, schicht[*UDP*]),
      grid.cell(colspan: 3, schicht[*IPv4* #klein[mit DSCP für den Vorrang, Multicast, IGMP]]),
      grid.cell(colspan: 3, schicht[*Ethernet* #klein[(am BBB 100 Mbit/s)]]),
    )
  ],
  caption: [Protokollstapel von AES67 im Labor. Alles läuft über UDP und IPv4.],
) <abb-stapel>

Alles läuft über UDP und IPv4 (@abb-stapel). Dante nutzt daneben eigene Protokolle, für AES67 spielen sie keine Rolle. Die folgenden Abschnitte gehen den Stapel von der Zeit über das Audio bis zur Ankündigung durch.

== PTP: eine gemeinsame Uhr <kap-aes67-ptp>

Ohne gemeinsame Uhr wüsste ein Empfänger nicht, wann er ein Sample ausgeben soll. Er könnte nur „so schnell wie es kommt“ abspielen, und jeder Empfänger hätte eine andere Verzögerung. Mit PTP (Precision Time Protocol, IEEE 1588-2008, auch PTPv2) haben alle Geräte dieselbe Zeit, auf weniger als eine Mikrosekunde genau. Dann reicht eine Regel: Sample _t_ wird zur Zeit _t_ + Latenz ausgegeben. Zwei Empfänger mit gleicher Latenz spielen so samplegenau gleichzeitig.

=== Wer die Zeit vorgibt

Ein Gerät ist der *Grandmaster*, die anderen folgen ihm. Wer Grandmaster wird, entscheidet der Best Master Clock Algorithm (BMCA) anhand der Announce-Nachrichten. Verglichen wird der Reihe nach: `priority1`, `clockClass`, `clockAccuracy`, Varianz, `priority2`, zuletzt die Kennung der Uhr. Kleinere Werte gewinnen.

Der AVIO sendet `priority1` 249 und `clockClass` 248 (Standard ohne externe Referenz) und ist der einzige Kandidat. `ptp4l` auf dem BBB läuft mit `clientOnly 1` und `priority1 255`. Er wird also nie Grandmaster, auch wenn der AVIO ausfällt.

=== Zeitstempel und Rechnung

#figure(
  cetz.canvas(length: 1cm, {
    import cetz.draw: *
    let m = 0
    let s = 8
    let pfeil(a, b, name, winkel, gestrichelt: false) = {
      line(a, b, mark: (end: ">", fill: farbe.ptp), stroke: (paint: farbe.ptp, thickness: 1pt,
        dash: if gestrichelt { "dashed" } else { none }))
      let mitte = ((a.at(0) + b.at(0)) / 2, (a.at(1) + b.at(1)) / 2 + 0.25)
      content(mitte, text(size: 8.5pt, name), angle: winkel)
    }
    line((m, 0), (m, -6.4), stroke: 1pt + luma(90), mark: (end: ">"))
    line((s, 0), (s, -6.4), stroke: 1pt + luma(90), mark: (end: ">"))
    content((m, 0.45), text(size: 9pt)[*Grandmaster* (AVIO)])
    content((s, 0.45), text(size: 9pt)[*Client* (BBB)])
    content((m - 0.25, -6.3), text(size: 8pt)[Zeit], anchor: "east")
    pfeil((m, -0.6), (s, -1.5), [Sync (Ereignis)], -6.4deg)
    pfeil((m, -1.3), (s, -2.2), [Follow_Up: enthält _t_#sub[1]], -6.4deg, gestrichelt: true)
    pfeil((s, -3.0), (m, -3.9), [Delay_Req (Ereignis)], 6.4deg)
    pfeil((m, -4.5), (s, -5.4), [Delay_Resp: enthält _t_#sub[4]], -6.4deg, gestrichelt: true)
    content((m - 0.2, -0.6), text(size: 9pt)[_t_#sub[1]], anchor: "east")
    content((s + 0.2, -1.5), text(size: 9pt)[_t_#sub[2]], anchor: "west")
    content((s + 0.2, -3.0), text(size: 9pt)[_t_#sub[3]], anchor: "west")
    content((m - 0.2, -3.9), text(size: 9pt)[_t_#sub[4]], anchor: "east")
  }),
  caption: [Austausch der Zeitstempel. Bei two-step schickt der Grandmaster den genauen Sendezeitpunkt _t_#sub[1] im Follow_Up nach.],
) <abb-ptp>

Vier Zeitstempel bestimmen Laufzeit und Versatz (@abb-ptp). _t_#sub[1] und _t_#sub[4] misst die Uhr des Grandmasters, _t_#sub[2] und _t_#sub[3] die des Clients:

$ d = ((t_2 - t_1) + (t_4 - t_3)) / 2 #h(3em) o = (t_2 - t_1) - d $

Dabei ist _d_ die mittlere Laufzeit und _o_ der Versatz der Client-Uhr. Die Rechnung setzt voraus, dass der Hin- und der Rückweg gleich lang dauern. Dauert nur der Weg der Sync-Nachricht um Δ länger, etwa weil sie im Switch hinter einem großen Paket wartet, hält PTP das für einen Versatz der Uhr. Bleibt Δ gleich, geht die Hälfte in die gemessene Laufzeit, und die Uhr geht dauerhaft um Δ/2 falsch, ohne dass PTP es merkt. Schwankt Δ, schwankt der angezeigte Versatz mit. Unter Last zeigte sich das deutlich: Bei 100 Mbit/s dauert ein Rahmen von 1518 Byte etwa 123 µs, und der Versatz sprang auf etwa 220 µs (Kapitel zum Netz).

Sync und Delay_Req sind *Ereignisnachrichten* (Port 319). Nur bei ihnen zählt der genaue Zeitpunkt. Follow_Up, Delay_Resp und Announce sind *allgemeine Nachrichten* (Port 320), sie tragen nur Daten. Alle gehen als Multicast an `224.0.1.129`.

=== Hardware-Zeitstempel

Wie genau PTP ist, hängt davon ab, wo die Zeitstempel entstehen. Stempelt erst die Software, liegt dazwischen der ganze Weg durch Treiber und Kernel mit Schwankungen von Mikrosekunden. Der Netzwerkteil des AM335x hat dafür eine eigene Uhr, die CPTS. Sie stempelt PTP-Rahmen direkt an der Schnittstelle. Linux stellt sie als PTP Hardware Clock (PHC) `/dev/ptp0` bereit. `ptp4l` liest die Zeitstempel über `SO_TIMESTAMPING` und stellt die PHC nach. Ohne Last liegt der Versatz bei 38 ns (rms).

=== Zeitskala

PTP kennt zwei Zeitskalen. Bei der Zeitskala *PTP* zählt die Uhr in TAI ab dem 1. Januar 1970. Bei *ARB* (arbitrary) ist der Nullpunkt beliebig. Der AVIO meldet ARB (`ptpTimescale` 0): Seine Uhr beginnt beim Einschalten bei null. Im Labor funktioniert das, weil alle Geräte dieselbe Zeit haben und es nicht auf das Datum ankommt. Ob AES67 ARB ausdrücklich zulässt, ist nicht geprüft: Laut Wikipedia bezieht AES67 den Medientakt auf die Epoche von IEEE 1588 (1. Januar 1970, TAI). ARB hat außerdem Folgen: Startet der AVIO neu, springt die Zeit zurück. Wie das System damit umgeht, beschreibt das Kapitel zur Zeit.

=== Das Profil

PTP lässt viele Einstellungen offen. AES67 legt dafür ein eigenes Profil fest (Media Profile), mit kürzeren Intervallen als das Standardprofil. Im Labor gilt, gemessen am AVIO: Domäne 0, Sync und Follow_Up alle 250 ms, Announce jede Sekunde, two-step, UDP über IPv4, Delay_Req als Multicast. Daneben sendet der AVIO Dantes alte Uhr nach PTPv1, die `ptp4l` nicht beachtet.

== RTP: das Audio <kap-aes67-rtp>

=== Der Kopf

#figure(
  block(width: 100%)[
    #set text(size: 8pt)
    #grid(
      columns: (2fr, 1fr, 1fr, 4fr, 1fr, 7fr, 16fr),
      rows: 8mm,
      stroke: 0.6pt + luma(100),
      inset: 3pt,
      align: center + horizon,
      fill: (x, y) => if y < 3 { hell(farbe.rtp) } else { white },
      [V=2], [P], [X], [CC], [M], [PT = 97], [Sequenznummer (16)],
      grid.cell(colspan: 7)[Zeitstempel (32): Nummer des ersten Samples],
      grid.cell(colspan: 7)[SSRC (32): Kennung der Quelle, zufällig],
      grid.cell(colspan: 7)[Nutzlast: 48 Frames × 2 Kanäle × 3 Byte = 288 Byte],
    )
    #v(4pt)
    #grid(
      columns: (1fr,) * 9,
      rows: 7mm,
      stroke: 0.6pt + luma(100),
      inset: 2pt,
      align: center + horizon,
      fill: (x, y) => if calc.rem(x, 2) == 0 { hell(farbe.rtp) } else { white },
      [L#sub[0]], [R#sub[0]], [L#sub[1]], [R#sub[1]], [L#sub[2]], [R#sub[2]], [...], [L#sub[47]], [R#sub[47]],
    )
  ],
  caption: [Oben der RTP-Kopf in Zeilen zu 32 Bit, darunter die L24-Nutzlast: je Sample 3 Byte, big endian, die Kanäle abwechselnd.],
) <abb-rtp>

Der Kopf ist 12 Byte lang (@abb-rtp):

- *V* ist die Version, immer 2. *P* (Padding), *X* (Erweiterung) und *CC* (Anzahl beitragender Quellen) sind bei AES67 null.
- *M* (Marker) markiert nach RFC 3551 den ersten Rahmen nach einer Sprechpause. Bei durchgehendem Audio wird es nicht gebraucht.
- *PT* (Payload-Typ) 97 ist ein dynamischer Typ (96 bis 127). Was er bedeutet, sagt erst das SDP: `a=rtpmap:97 L24/48000/2`.
- Die *Sequenznummer* steigt mit jedem Paket um eins. Daran erkennt der Empfänger Verluste und Vertauschungen.
- Der *Zeitstempel* zählt Samples. Er steigt pro Paket um 48. Was er absolut bedeutet, regelt der Medientakt (@kap-aes67-medientakt).
- Die *SSRC* kennzeichnet die Quelle. Startet ein Sender neu, wählt er eine neue SSRC.

=== Nutzlast und Paketgröße

L24 (RFC 3190) heißt: 24 Bit pro Sample, Zweierkomplement, das höchstwertige Byte zuerst, die Kanäle abwechselnd. Ein Frame enthält ein Sample jedes Kanals. Jedes AES67-Gerät muss 48 kHz und eine Paketzeit von 1 ms beherrschen, also 48 Frames pro Paket. Bei zwei Kanälen sind das 288 Byte Nutzlast.

L16 (RFC 3551) ist dasselbe mit 16 Bit pro Sample. Ein Empfänger muss L16 und L24 annehmen, ein Sender muss nur eines davon senden. Im SDP steht der Name des Formats in `a=rtpmap`, groß oder klein geschrieben (RFC 4855 lässt beides zu). Der Kern bringt beide Formate auf dieselbe 24-Bit-Skala (@kap-architektur).

Empfohlen, aber nicht Pflicht, sind weitere Paketzeiten und Abtastraten: 125 µs, 250 µs, 333 µs und 4 ms, dazu 44,1 und 96 kHz. 333 µs steht für 16 Samples bei 48 kHz; `rtp-tx` schreibt dafür `a=ptime:0.333` ins SDP. Je kürzer die Paketzeit, desto kleiner die Latenz und desto mehr Pakete pro Sekunde: Bei 125 µs sind es 8000, jedes mit nur 6 Frames. Die vollständige Liste von Pflicht und Empfehlung, mit Quellen und dem Stand des Stacks, steht in `aes67/docs/aes67-konformitaet.md`.

Ein Rahmen auf der Leitung hat damit 342 Byte: 14 Byte Ethernet, 20 Byte IP, 8 Byte UDP, 12 Byte RTP, 288 Byte Audio. Diese Länge `len=342` erkennt man im Trace wieder. Bei 1000 Paketen pro Sekunde belegt ein Strom etwa 2,7 Mbit/s, mit Präambel, Prüfsumme und Pausen zwischen den Rahmen etwa 2,9 Mbit/s. Bis zu 8 Kanäle bei 1 ms passen in einen Ethernet-Rahmen. Allgemein begrenzt der Rahmen die Nutzlast auf etwa 1440 Byte: 4 ms mit 8 Kanälen in L24 wären 4608 Byte und gehen nicht, 4 ms mit 2 Kanälen in L16 (768 Byte) gehen.

== Der Medientakt: Zeitstempel und PTP-Zeit <kap-aes67-medientakt>

Das SDP verbindet die RTP-Zeitstempel mit der PTP-Uhr (RFC 7273):

- `a=ts-refclk:ptp=IEEE1588-2008:00-1D-C1-FF-FE-50-27-85:0` nennt die Bezugsuhr: PTPv2, die Kennung des Grandmasters, Domäne 0.
- `a=mediaclk:direct=0` sagt: Der Zeitstempel ist die Zahl der Samples seit dem Nullpunkt der PTP-Zeit, plus Versatz 0, modulo 2#super[32].

#figure(
  cetz.canvas(length: 1cm, {
    import cetz.draw: *
    let breite = 4.2
    line((0, 0), (3 * breite + 0.6, 0), stroke: 1pt + luma(80), mark: (end: ">"))
    content((3 * breite + 0.75, 0), text(size: 8.5pt)[PTP-Zeit], anchor: "west")
    for i in range(4) {
      line((i * breite, -0.12), (i * breite, 0.12), stroke: 1pt + luma(80))
      let label = if i == 0 { [_t_] } else { [_t_ + #i ms] }
      content((i * breite, 0.42), text(size: 8.5pt, label))
    }
    for i in range(3) {
      rect((i * breite + 0.06, -0.35), ((i + 1) * breite - 0.06, -1.25), fill: hell(farbe.rtp),
        stroke: 0.6pt + farbe.rtp, radius: 0.08)
      let von = if i == 0 { [_N_] } else { [_N_ + #(i * 48)] }
      let bis = [_N_ + #(i * 48 + 47)]
      content((i * breite + breite / 2, -0.62), text(size: 8.5pt)[Paket #(i + 1)])
      content((i * breite + breite / 2, -1.0), text(size: 8pt)[Samples #von bis #bis])
      content((i * breite + breite / 2, -1.6), text(size: 8pt, fill: farbe.rtp)[Zeitstempel #von])
    }
  }),
  caption: [Zeitstempel und PTP-Zeit bei `mediaclk:direct=0`. _N_ = ⌊_t_ · 48 000⌋ ist die Nummer des Samples zur Zeit _t_; im Paket steht _N_ modulo 2#super[32].],
) <abb-medientakt>

Damit hat jedes Sample eine absolute Zeit (@abb-medientakt). Ein Empfänger kann aus dem Zeitstempel ausrechnen, wann das Sample entstanden ist, wie alt ein Paket bei der Ankunft ist und wann er es ausgeben muss. Der Kern rechnet das in `rtp_time.hpp`: `rtp_timestamp()` von der Zeit zum Zeitstempel, `rtp_to_ptp()` zurück, `rtp_age_ns()` für das Alter.

Der Versatz in `a=mediaclk:direct=` muss nicht 0 sein. Ein Sender darf einen beliebigen Wert wählen, etwa damit die Zeitstempel nicht vorhersagbar mit kleinen Zahlen beginnen. Ein Empfänger muss ihn vom Zeitstempel abziehen, bevor er die PTP-Zeit ausrechnet. `rtp-tx` kann ihn mit `-o` setzen, `rtp-rx` und `rtp-play` lesen ihn aus dem SDP.

Der Zeitstempel läuft nach 2#super[32] Samples über, bei 48 kHz nach 24 h 51 min. Die Funktionen wählen deshalb unter allen Zeiten mit demselben Zeitstempel die, die der aktuellen Zeit am nächsten liegt. Das ist eindeutig, solange das Paket weniger als etwa 12 h von der aktuellen Zeit entfernt ist.

#merke[Bei ARB zählen die Samples ab dem Einschalten des AVIO. Startet er neu, beginnen auch die Zeitstempel wieder bei kleinen Werten.]

== SDP: die Beschreibung

So sieht das SDP des AVIO aus, Zeile für Zeile erklärt:

#figure(
  table(
    columns: (auto, 1fr),
    table.header[Zeile][Bedeutung],
    [`v=0`], [Version von SDP.],
    [`o=- 20983802 20983820 IN IP4 192.168.178.111`], [Ursprung: Benutzername (`-`), Kennung der Sitzung, Version der Sitzung, Adresse des Senders. Die Version steigt mit jeder Änderung.],
    [`s=AVIOUSB-502785Test : 2`], [Name der Sitzung. Dante setzt Gerätename und Nummer des Flusses ein.],
    [`i=2 channels: Left, Right`], [Freie Beschreibung, Dante nennt die Kanäle.],
    [`c=IN IP4 239.69.166.161/32`], [Zieladresse. Die `/32` ist die TTL, keine Netzmaske.],
    [`t=0 0`], [Gültig ohne zeitliche Grenze.],
    [`a=keywds:Dante`], [Schlüsselwörter.],
    [`a=recvonly`], [Der Gegenüber soll nur empfangen.],
    [`m=audio 5004 RTP/AVP 97`], [Ein Audiostrom an Port 5004, RTP mit dem Profil AVP (RFC 3551), Payload-Typ 97.],
    [`a=rtpmap:97 L24/48000/2`], [Typ 97 ist L24 mit 48 kHz und 2 Kanälen.],
    [`a=ptime:1`], [Paketzeit 1 ms.],
    [`a=ts-refclk:ptp=...:0`], [Bezugsuhr: PTPv2, Grandmaster, Domäne 0.],
    [`a=mediaclk:direct=0`], [Zeitstempel = Samples seit dem Nullpunkt der Bezugsuhr, Versatz 0.],
  ),
  caption: [Das SDP des AVIO (RFC 4566, inzwischen RFC 8866). Die Zeilen enden mit CRLF.],
)

Der Parser im Kern (`parse_sdp()` in `sdp.hpp`) liest genau diese Felder in eine Struktur `Sdp`. `format_sdp()` schreibt ein SDP für `rtp-tx`. Ein Test prüft, dass es bis auf `keywds` dem des AVIO gleicht.

== SAP: die Ankündigung

SAP (RFC 2974) verteilt SDPs als Multicast an `239.255.255.255:9875`. Dante kündigt alle 30 s an. Ein Empfänger, der neu dazukommt, kennt die Ströme also spätestens nach 30 s.

#figure(
  block(width: 100%)[
    #set text(size: 8pt)
    #grid(
      columns: (3fr, 1fr, 1fr, 1fr, 1fr, 1fr, 8fr, 16fr),
      rows: 7.5mm,
      stroke: 0.6pt + luma(100),
      inset: 3pt,
      align: center + horizon,
      fill: (x, y) => if y < 2 { hell(farbe.sap) } else { white },
      [V=1], [A], [R], [T], [E], [C], [Länge Auth.], [Hash der Nachricht (16)],
      grid.cell(colspan: 8)[Ursprungsadresse (IPv4, 32)],
      grid.cell(colspan: 8)[Authentisierung (optional, hier keine)],
      grid.cell(colspan: 8)[Payload-Typ: `application/sdp` mit abschließendem Nullbyte],
      grid.cell(colspan: 8)[SDP-Text],
    )
  ],
  kind: image,
  caption: [Aufbau eines SAP-Pakets. T = 0 ist eine Ankündigung, T = 1 eine Löschung. E (verschlüsselt) und C (komprimiert) sind null.],
) <abb-sap>

- Der *Hash* kennzeichnet zusammen mit der Ursprungsadresse eine Ankündigung. Ändert sich das SDP, ändert sich der Hash.
- Eine *Löschung* (T = 1) meldet, dass ein Strom endet. `rtp-tx` schickt sie beim Beenden, dann verschwindet der Strom im Dante Controller sofort.
- Bleiben Ankündigungen aus, verwirft ein Empfänger den Eintrag nach einer Frist. RFC 2974 nennt das Zehnfache des Abstands, mindestens eine Stunde. So hält es `SapDirectory` im Kern.

== Multicast und IGMP

Multicast-Adressen liegen zwischen `224.0.0.0` und `239.255.255.255`. AES67-Ströme nutzen den Bereich `239.0.0.0/8` für lokale Netze. Ein Empfänger meldet mit IGMP, dass er eine Gruppe hören will (Membership Report). Ein Switch mit *IGMP Snooping* liest diese Meldungen mit und schickt die Gruppe nur an Ports, hinter denen jemand zuhört. Ohne Snooping flutet er Multicast an alle Ports.

Ein *Querier* fragt regelmäßig nach, welche Gruppen noch gebraucht werden. Im Labor ist das der Router (`.1`). Verlässt ein Empfänger eine Gruppe (Leave), fragt der Querier gezielt nach, ob noch jemand zuhört, und der Switch hört sonst auf weiterzuleiten. Am SG250 zeigte sich dabei ein Stolperstein: Folgen ein Leave und ein neuer Join sehr schnell aufeinander, leitet er die Gruppe nach einigen Sekunden nicht mehr weiter. Das geschieht nur mit IGMP in Version 3, die Linux von sich aus nimmt. AES67 verlangt Version 2, und seit Image 0.4.0 stellt der BBB sie fest ein (@kap-netz-igmp).

Unter Linux tritt ein Socket mit `IP_ADD_MEMBERSHIP` einer Gruppe bei. Der Kernel sendet den Report. Das Leave geht erst hinaus, wenn der letzte Socket des Rechners die Gruppe verlässt.

== Vorrang im Netz

Jedes IP-Paket trägt im Feld DSCP (6 Bit, RFC 2474) eine Klasse. AES67 empfiehlt für PTP die Klasse EF (46, Expedited Forwarding, RFC 3246) und für RTP AF41 (34, Assured Forwarding, RFC 2597). Der SG250 ordnet danach in Queues ein und arbeitet sie in strenger Rangfolge ab: Liegt etwas in einer höheren Queue, geht es zuerst. Einen Rahmen, der schon gesendet wird, unterbricht er aber nicht. Daher kommt der Fehler von PTP unter Last (@kap-aes67-ptp).

Ein Programm setzt die Klasse über die Socket-Option `IP_TOS` (DSCP mal 4). `ptp4l` macht das mit `dscp_event 46` und `dscp_general 46`, `rtp-tx` mit 34.

== Dante und AES67

Dante arbeitet von sich aus anders: mit der alten PTP-Version 1, eigener Erkennung der Geräte und eigenem Transport. Im AES67-Modus sendet ein Dante-Gerät zusätzlich nach AES67:

- Es nimmt an PTPv2 teil, hier als Grandmaster.
- Es sendet RTP mit L24 und kündigt die Ströme per SAP an, mit Adressen aus einem einstellbaren Präfix (hier `239.69.x.x`).
- Es zeigt Ströme anderer Geräte im Dante Controller an, wenn sie per SAP angekündigt sind. So erscheint der Strom von `rtp-tx`.
- Die Empfangslatenz stellt man im Dante Controller ein, hier 5 ms. Sie entspricht der Latenz von `rtp-play`: Ausgabe zur PTP-Zeit des Samples plus Latenz.

#quelle[IEEE 1588-2008; AES67; RFC 3550 (RTP), RFC 3551 (Profil AVP), RFC 3190 (L24), RFC 7273 (Bezugsuhr und Medientakt), RFC 4566 und 8866 (SDP), RFC 2974 (SAP), RFC 2236 und 3376 (IGMP), RFC 2474, 2597, 3246 (DSCP); Werte aus dem Labor: `docs/aes67.md`, Abschnitte 2, 3 und 5.]

#fragen(
  [Warum spielen zwei Empfänger samplegenau gleichzeitig, wenn beide dieselbe Latenz einstellen?],
  [Welche vier Zeitstempel braucht PTP, und welche Annahme steckt in der Rechnung? Was passiert, wenn sie nicht stimmt?],
  [Warum sind Hardware-Zeitstempel so viel genauer als Software-Zeitstempel?],
  [Was bedeutet `a=mediaclk:direct=0`, und was folgt daraus für einen Neustart des AVIO?],
  [Woran erkennt ein Empfänger einen Paketverlust, woran einen Neustart des Senders?],
  [Warum hört ein Switch mit IGMP Snooping auf, eine Gruppe weiterzuleiten, und wie hängt das mit dem Stolperstein beim SG250 zusammen?],
)
