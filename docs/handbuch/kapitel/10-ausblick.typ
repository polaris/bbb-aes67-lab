#import "../vorlage.typ": *

// The list of open points is longer than a page.
#show figure.where(kind: table): set block(breakable: true)

= Ausblick <kap-ausblick>

Phase 1 ist bis auf Schritt 7 fertig: Der BBB empfängt, sendet und spielt ab, und die meisten Stolpersteine sind verstanden. Schritt 7 hat begonnen: Der Abgleich mit AES67 ist gemacht, L16 und der Sender mit Optionen sind fertig, `rtp-play` und `rtp-tx` laufen als Dienste, der Stack hat ein eigenes Repository mit CI und Releases, und ein Rezept bringt ihn ins Image. Dieses Kapitel sammelt, was offen ist, und schaut auf die beiden nächsten Etappen: Schritt 7 und Zephyr auf dem STM32.

== Offene Punkte

#figure(
  table(
    columns: (1fr, 1.1fr, auto),
    table.header[Punkt][Was zu tun ist][Kap.],
    table.cell(colspan: 3, text(weight: "bold")[In Schritt 7]),
    [Unicast mit SIP], [Pflicht laut AES67, auch ohne SIP-Server. Großer Brocken, und es fehlt ein Gegenüber zum Testen. Zurückgestellt (`aes67/docs/aes67-konformitaet.md`).], [1],
    [PICS ausfüllen], [Konformität erklärt man mit dem Formular aus AES67, Annex G. Dafür müsste die Norm vorliegen.], [1],
    [Zeitskala ARB], [Prüfen, ob AES67 sie zulässt.], [2],
    [Anmelden ohne Passwort], [Vor einer Veröffentlichung abschalten.], [5],
    table.cell(colspan: 3, text(weight: "bold")[Später, nach Bedarf]),
    [Messung am Ausgang], [Verzögerung zwischen Ausgang des AVIO und des Adapters mit einem Oszilloskop messen (Aufgabe 7 von Schritt 6).], [7],
    [Latenz senken], [Kleinerer ALSA-Puffer, weniger Reserve; nicht ausprobiert.], [1, 7],
    [Startwert des Reglers], [Die Frequenzkorrektur der Systemuhr (`adjtimex`) als Startwert des Integrals nehmen; das würde das Einschwingen verkürzen. Nur bei Adaptern am Quarz des BBB sinnvoll.], [7],
    [Besserer Resampler], [Polyphasen-FIR mit gefenstertem Sinc gegen die Dämpfung über 10 kHz.], [7],
    [Kurze Paketzeiten mit `rtp-play`], [Mit einem fremden Sender prüfen, ob `rtp-play` allein 125 bis 333 µs schafft.], [8],
    [SDP-Änderungen folgen], [`rtp-rx` und `rtp-play` sollen einer neuen Adresse aus SAP folgen.], [7],
    table.cell(colspan: 3, text(weight: "bold")[Beobachten]),
    [PTP unter Last], [Warum Sprünge bei 220 µs statt 123 µs?], [4],
    [PTP mit abonniertem Strom], [Kommen die Abweichungen wirklich vom Warten am Ausgang des Switches? Mitschnitt per Port-Spiegelung oder Vergleich mit einem Empfänger am Gigabit-Port.], [3],
    [PHY fehlt nach dem Einschalten], [Beim nächsten Auftreten in U-Boot `mdio list` ansehen (Laborbuch, Abschnitt 1).], [5],
  ),
  caption: [Offene Punkte, nach Zeitpunkt geordnet.],
) <tab-offen>

== Schritt 7: aufräumen und veröffentlichen

Schritt 7 macht aus dem Labor ein vorzeigbares System. Am Ende soll ein frisch beschriebenes Board nach dem Einschalten empfangen und senden, ohne dass sich jemand anmeldet. Die Aufgaben laut Plan:

+ Den Stack mit seiner Geschichte in ein eigenes Repository auslagern. Erledigt: `polenta-aes67` auf GitHub. `git filter-repo` hat nur den Ordner `aes67/` und die Konformitätsliste behalten, mit den 16 Commits, die sie ändern; der Ordner wurde zur neuen Wurzel. Im Labor steht an seiner Stelle ein Submodul am selben Pfad.
+ Abgleich mit AES67: Was fehlt, ist es Pflicht oder optional? Erledigt, das Ergebnis steht in `aes67/docs/aes67-konformitaet.md`. L16 ist umgesetzt, Unicast mit SIP zurückgestellt.
+ Entscheiden, was `rtp-play` als Dienst von `rtp-rx` übernimmt. Erledigt: den SSRC-Filter und die Zählung der Verluste, beide als Module im Kern; `rtp-rx` bleibt Diagnosewerkzeug.
+ Ein Rezept in `meta-bbb` mit `inherit cmake`, Init-Skript und Konfigurationsdatei (welcher Strom, welche Latenz). Erledigt: Das Rezept bringt den Stack ins Image (@kap-plattform-rezept), ein zweites startet `rtp-play` als Dienst mit Einstellungen in `/etc/default/rtp-play` und `/data/rtp-play.conf` (@kap-plattform-dienst). Seit Image 0.5.0 gibt es auch einen Dienst für `rtp-tx`, abgeschaltet als Voreinstellung; beide nutzen ein gemeinsames Skript.
+ Image bauen und per SWUpdate einspielen. Erledigt mit 0.2.0 bis 0.4.0. Der Kaltstart mit 0.3.0 spielte ohne Anmeldung, zeigte aber den Step der Systemuhr (@kap-programme-play-zeit); 0.4.0 behebt ihn. Der Kaltstart mit 0.4.0 spielte ohne Resync; der Step fiel dabei vor den Beginn der Wiedergabe, der Fall während der Wiedergabe ist mit `date -s` nachgestellt.
+ README, Lizenz und Anleitung fertigstellen; entscheiden, was öffentlich auf GitHub kommt. Für den Stack erledigt: README, MIT-Lizenz, Changelog, CI und die Releases 0.1.0 und 0.1.1 (@kap-architektur-ci). Für das Labor: README mit einem kurzen Weg vom Klon zum Image; offen bleibt die Anmeldung ohne Passwort.

#figure(
  diagram(
    spacing: (12mm, 10mm),
    node-stroke: 0.7pt,
    node-inset: 6pt,
    node-corner-radius: 3pt,
    node-shape: rect,
    edge-stroke: 0.9pt,
    label-size: 8pt,
    node((1, 0), align(center)[*polenta-aes67* \ #klein[`core/`, `apps/`, `tests/`, `platform/linux/` \ später `platform/zephyr/`, `apps/zephyr/`, `west.yml`]], name: <stack>, width: 62mm, fill: hell(farbe.usb)),
    node((0, 1.3), align(center)[*Labor BBB* \ #klein[dieses Repository \ `meta-bbb`, `meta-bbb-swupdate`, \ Anleitung, Laborbuch]], name: <lab>, width: 52mm, fill: hell(farbe.rtp)),
    node((2, 1.3), align(center)[*Zephyr-Workspace* \ #klein[Zephyr und Module, \ angelegt mit `west init -m`]], name: <zephyr>, width: 44mm, stroke: (paint: luma(110), dash: "dashed")),
    edge(<lab>, <stack>, "-|>", [Submodul, Rezept \ holt per Git], label-side: left),
    edge(<stack>, <zephyr>, "-|>", [`west.yml` holt \ Zephyr], label-side: left),
  ),
  caption: [Repositories nach Schritt 7. Der Stack steht für sich, das Labor nutzt ihn. Die Anwendung für Zephyr liegt im Stack selbst (`apps/zephyr/`), sein `west.yml` holt Zephyr in einen Workspace. Ein eigenes Repository lohnt sich erst für eigene Hardware.],
) <abb-repos>

== Zephyr auf dem STM32

Das eigentliche Ziel ist ein Mikrocontroller: ein STM32 mit Ethernet und PTP-Zeitstempeln unter Zephyr. Der BBB hat gezeigt, wie der Stack funktionieren muss; dort soll er mit eigener Hardware und ohne Linux laufen. Die Schichten bleiben gleich, nur die Plattform wechselt (@abb-zephyr).

#figure(
  block(width: 100%)[
    #set text(size: 8.5pt)
    #let kasten(body, fill: white, stroke: 0.6pt + luma(120)) = block(width: 100%, height: 100%,
      fill: fill, stroke: stroke, inset: 4pt, radius: 2pt, align(center + horizon, body))
    #grid(
      columns: (1fr, 1fr),
      rows: (10mm, 12mm, 10mm, 10mm),
      gutter: 3pt,
      kasten(fill: hell(farbe.rtp))[Programme für Linux \ #klein[`rtp-rx`, `rtp-tx`, `rtp-play`]],
      kasten(fill: hell(farbe.rtp), stroke: (paint: luma(110), dash: "dashed"))[Zephyr-Anwendung \ #klein[Empfänger und Sender in einem]],
      kasten(fill: hell(farbe.sap))[Plattform Linux \ #klein[Sockets, PHC, `ptp4l`, ALSA]],
      kasten(fill: hell(farbe.sap), stroke: (paint: luma(110), dash: "dashed"))[Plattform Zephyr \ #klein[Sockets, PTP-Uhr des Treibers, PTP-Stack, I2S/SAI]],
      grid.cell(colspan: 2, kasten(fill: hell(farbe.usb))[*Kern, unverändert*: SDP, SAP, RTP, L16/L24 mit Dither, Statistik, Zeit, Puffer, Resampler, Regler]),
      kasten[Linux mit PREEMPT_RT auf dem AM335x],
      kasten(stroke: (paint: luma(110), dash: "dashed"))[Zephyr auf dem STM32],
    )
  ],
  kind: image,
  caption: [Derselbe Kern auf zwei Plattformen. Gestrichelt, was es noch nicht gibt.],
) <abb-zephyr>

Was die Plattform unter Zephyr leisten muss:

#figure(
  table(
    columns: (auto, 1fr, 1fr),
    table.header[Aufgabe][unter Linux][unter Zephyr, zu prüfen],
    [Netz], [Sockets mit Multicast, Zeitstempeln beim Empfang und Senden, DSCP, `SO_PRIORITY`.], [Zephyr bietet BSD-Sockets. Welche Optionen für Zeitstempel und Vorrang es gibt, ist zu prüfen.],
    [PTP-Client], [`ptp4l` als eigener Prozess, Abfrage über einen Unix-Socket.], [Zephyr bringt gPTP und einen PTP-Stack nach IEEE 1588-2019 mit: Ordinary Clock, UDP über IPv4, nur Hardware-Zeitstempel, kein Unicast. Passt er zum Profil von AES67 (Domäne, Intervalle)?],
    [Uhr], [PHC lesen, Versatz zur Systemuhr messen.], [Die PTP-Uhr des Ethernet-Treibers direkt lesen, ohne Systemuhr dazwischen.],
    [Audio], [ALSA, USB-Adapter am Quarz des BBB.], [I2S oder SAI mit einem Codec. Den Audiotakt erzeugt eine PLL des STM32.],
    [Echtzeit], [PREEMPT_RT, Prioritätenplan, Interrupt-Threads.], [Ein RTOS mit festen Prioritäten. Die Regeln aus Kapitel 8 gelten sinngemäß weiter: erst das Gerät, dann die Daten, dann das Netz.],
    [Updates], [SWUpdate mit A/B und Rückfall.], [MCUboot mit denselben Ideen: zwei Abbilder, Rückfall, Signatur.],
  ),
  caption: [Was die Plattform unter Zephyr leisten muss (Fragen aus `PLAN-aes67.md`, Ausblick).],
)

#quelle[Zephyr-Dokumentation, „Precision Time Protocol (PTP)“: `doc/services/connectivity/networking/api/ptp.rst` im Zephyr-Repository (Stand Dezember 2026).]

*Der Regler stellt dann den Takt.* Auf dem BBB folgt der Adapter dem Quarz, der Regler kann nur die Abtastrate in Software wandeln. Auf dem STM32 erzeugt eine PLL den Audiotakt. Lässt sie sich fein genug verstellen, kann derselbe Regler statt des Resamplers die PLL stellen: Sein Ausgang _u_ in ppm wird zur Korrektur der PLL. Dann laufen DAC und PTP im selben Takt, und es braucht keinen Resampler. Ob die PLL des gewählten Boards das hergibt, gehört zu den Fragen vor dem Plan für Zephyr.

*Speicher im Kern.* SDP, SAP und das PTP-Management nutzen `std::string` und `std::vector`. Unter Zephyr braucht das die volle C++-Bibliothek und einen Heap. Alternativ ließen sich diese Teile auf feste Puffer umstellen. Das zu entscheiden gehört an den Anfang der Arbeit mit Zephyr.

*Welches Board?* Die Prüfung im Quellcode von Zephyr (02.01.2027) ergab: PTP-Zeitstempel gibt es für die Reihen F7, H5, H7, H7RS und N6, programmierbare Pulse nur beim H5, den festen PPS auch beim H7. Das PTP-Beispiel ist vor allem auf dem NUCLEO-H563ZI getestet, für dasselbe Board gibt es ein Beispiel für SAI mit PLL3, deren Bruchteil-Teiler sich zum Nachstellen des Audiotakts eignet. Der PTP-Stack ist als experimentell markiert; die Schwelle für Steps, die ARB verlangt, gibt es erst nach dem Release 4.5.1. Die Wahl fiel auf das vorhandene NUCLEO-H753ZI (Cortex-M7, 480 MHz): PTP-Zeitstempel, PPS auf einem Pin, SAI und eine PLL3 mit Bruchteil-Teiler. Für Audio dient ein Pmod I2S2 mit DAC CS4344 und ADC CS5343, deren Takte vom STM32 kommen. Das NUCLEO-H563ZI wäre die Alternative gewesen, es ist das Hauptboard der PTP-Tests von Zephyr. Den Plan enthält `PLAN-zephyr.md`, den Stand der Umsetzung @kap-zephyr.

== Was der BBB bleibt

Der BBB hört nach Phase 1 nicht auf. Er bleibt die Referenz unter Linux: Dort lässt sich mit `ftrace`, Wireshark und den eigenen Werkzeugen messen, was auf dem Mikrocontroller schwer zu sehen ist. Und er wird Gegenstelle. Ein STM32, der einen Strom an den BBB sendet oder von ihm empfängt, zeigt sofort, ob beide dieselbe Sprache sprechen. Neben dem AVIO gibt es dann einen zweiten Prüfstein, allerdings keinen unabhängigen: Beide Seiten nutzen denselben Kern. Ein Denkfehler im Kern fällt nur gegen ein fremdes Gerät wie den AVIO auf.

#fragen(
  [Welche offenen Punkte gehören in Schritt 7, und warum gerade dorthin?],
  [Warum zieht der Stack in ein eigenes Repository, bevor das Rezept für das Image entsteht?],
  [Welche Teile ändern sich beim Wechsel zu Zephyr, welche nicht?],
  [Warum könnte der Regler unter Zephyr eine PLL stellen statt eines Resamplers, und was setzt das voraus?],
  [Wozu bleibt der BBB nützlich, wenn der Stack auf dem STM32 läuft?],
)
