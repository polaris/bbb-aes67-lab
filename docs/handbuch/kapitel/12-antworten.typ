#import "../vorlage.typ": *

// One section per chapter; they stay out of the table of contents.
#show heading.where(level: 2): set heading(outlined: false)

// A question in bold, kept on the page together with the start of its answer.
#let fa(nr, frage, antwort) = {
  block(above: 1.3em, below: 0.55em, sticky: true,
    text(weight: "bold")[#numbering("1.", nr) #frage])
  antwort
}

= Antworten auf die Verständnisfragen <kap-antworten>

Dieses Kapitel beantwortet die Fragen am Ende der Kapitel 1 bis 10. Die Antworten sind knapp und verweisen auf die Stellen, die mehr erklären. Wer mit den Fragen lernen will, versucht es am besten zuerst selbst.

== Zu Kapitel 1: Überblick <antworten-1>

#fa(1)[Warum braucht ein AES67-Empfänger PTP, obwohl die Pakete auch ohne gemeinsame Uhr ankommen?][
Ankommen ist nicht das Problem, sondern der richtige Zeitpunkt der Ausgabe. Ohne gemeinsame Uhr kann ein Empfänger nur abspielen, wie die Pakete kommen. Seine Verzögerung hängt dann von Netz, Puffer und Treiber ab, und jeder Empfänger hat eine andere. Mit PTP haben Sender und Empfänger dieselbe Zeit, und über den RTP-Zeitstempel hat jedes Sample eine absolute Zeit (`mediaclk:direct`). Dann genügt eine Regel: Das Sample der PTP-Zeit _t_ geht zur Zeit _t_ + Latenz hinaus. Die Verzögerung ist damit eine bekannte Zahl, und mehrere Empfänger spielen gleichzeitig (@kap-ueberblick-sample).
]

#fa(2)[Welche drei Protokolle laufen über das Netz, und wofür ist jedes da?][
- *PTP* verteilt die Zeit. Alle Geräte stellen ihre Uhr auf die des Grandmasters, hier des AVIO.
- *SAP* kündigt Ströme an. Jede Ankündigung trägt ein SDP mit Adresse, Format und Bezugsuhr des Stroms. Der AVIO wiederholt sie alle 30 s.
- *RTP* trägt das Audio, bei AES67 ein Paket pro Millisekunde mit 48 Samples je Kanal zu 24 Bit (L24).

Alle drei laufen als Multicast über UDP und IPv4. Im Switch hat PTP Vorrang vor RTP und RTP vor SAP (@kap-ueberblick-netz).
]

#fa(3)[Was genau bedeutet „Latenz 10 ms“ bei `rtp-play`, und welche Stationen teilen sich diese Zeit?][
Das Sample mit der PTP-Zeit _t_ soll zur Zeit _t_ + 10 ms den Treiber verlassen. _t_ ist der Zeitpunkt, zu dem der AVIO das Sample abgetastet hat; er folgt aus dem RTP-Zeitstempel. Die 10 ms teilen sich so auf (@abb-budget):

- etwa 1,2 ms bis zur Ankunft: 1 ms, bis das Paket voll ist, dazu Netz und Kernel;
- 1,5 bis 2,7 ms Reserve im Abspielpuffer;
- etwa 3 ms im ALSA-Puffer;
- etwa 4 ms in der USB-Warteschlange des Treibers.

ALSA-Puffer und USB zusammen misst `snd_pcm_delay`, im Betrieb etwa 7 ms. FIFO und Filter im Adapter kommen noch dazu, sie sind nicht gemessen. Am Kopfhörer kommt das Sample also etwas später als 10 ms nach _t_ an.
]

#fa(4)[In welchem Takt läuft der DAC des UCA202, und warum ist das ein Problem?][
Der UCA202 ist ein `ADAPTIVE`-Gerät: Sein DAC folgt dem USB-Rahmentakt, und den erzeugt der BBB aus seinem eigenen Quarz. Der Strom läuft dagegen im PTP-Takt des AVIO. Der Quarz des BBB geht etwa 43 ppm vor, je nach Temperatur 39 bis 47 ppm. Der DAC verbraucht also pro Sekunde etwa 2 Samples mehr, als ankommen. Ohne Ausgleich wäre der Vorrat von wenigen Millisekunden in gut einer halben Minute aufgebraucht. Deshalb wandelt ein Resampler die Abtastrate, und ein Regler stellt sein Verhältnis auf etwa −43 ppm ein (@kap-ueberblick-sample, @kap-programme).
]

#fa(5)[Warum ist der Code in einen Kern und eine Plattformschicht getrennt?][
Der Stack soll später unter Zephyr auf einem STM32 laufen. Alles, was nicht vom Betriebssystem abhängt, steht deshalb im Kern: Protokolle, Zeitrechnung, Puffer, Resampler und Regler. Er kommt ohne Header des Betriebssystems, ohne Ausnahmen und ohne Speicheranforderung im Paketpfad aus. Was nur Linux braucht, also Sockets, PHC, die Abfrage von `ptp4l` und ALSA, steht in der dünnen Plattformschicht. Beim Wechsel zu Zephyr wird nur sie neu geschrieben. Dazu kommt ein zweiter Vorteil: Der Kern lässt sich auf dem PC testen, mit Mitschnitten statt mit Hardware (@kap-architektur).
]

== Zu Kapitel 2: AES67 in Kürze <antworten-2>

#fa(1)[Warum spielen zwei Empfänger samplegenau gleichzeitig, wenn beide dieselbe Latenz einstellen?][
Beide haben über PTP dieselbe Zeit, auf weniger als eine Mikrosekunde genau. Beide rechnen aus dem RTP-Zeitstempel dieselbe PTP-Zeit _t_ für jedes Sample aus, denn der Medientakt legt sie fest. Und beide geben das Sample zur Zeit _t_ + Latenz aus. Wie lange ein Paket zu jedem von ihnen unterwegs war und wie voll ihre Puffer sind, spielt keine Rolle, solange es vor seinem Termin ankommt. Dazu muss jeder Empfänger die Verzögerung seines eigenen Ausgangs kennen; `rtp-play` misst sie mit `snd_pcm_delay`. Was danach im Gerät noch dazukommt, etwa die Filter des DAC, muss bei beiden gleich sein.
]

#fa(2)[Welche vier Zeitstempel braucht PTP, und welche Annahme steckt in der Rechnung? Was passiert, wenn sie nicht stimmt?][
_t_#sub[1]: Der Grandmaster sendet die Sync-Nachricht. _t_#sub[2]: Der Client empfängt sie. _t_#sub[3]: Der Client sendet Delay_Req. _t_#sub[4]: Der Grandmaster empfängt sie. _t_#sub[1] und _t_#sub[4] misst die Uhr des Grandmasters, _t_#sub[2] und _t_#sub[3] die des Clients. Daraus folgen die mittlere Laufzeit und der Versatz (@abb-ptp).

Die Rechnung nimmt an, dass Hin- und Rückweg gleich lang dauern. Stimmt das nicht, kann PTP den Unterschied nicht von einem Versatz der Uhr trennen. Bleibt der Unterschied gleich, geht die Uhr dauerhaft um die Hälfte davon falsch, und PTP merkt es nicht. Schwankt er, schwankt der angezeigte Versatz mit. Unter Netzlast wartete die Sync-Nachricht im Switch hinter großen Rahmen, und der Versatz stieg auf bis zu 363 µs (@kap-netz).
]

#fa(3)[Warum sind Hardware-Zeitstempel so viel genauer als Software-Zeitstempel?][
Ein Hardware-Zeitstempel entsteht an der Schnittstelle, in dem Moment, in dem der Rahmen sie passiert. Beim BBB macht das die CPTS im Netzwerkteil. Ein Software-Zeitstempel entsteht erst im Kernel. Dazwischen liegen Interrupt, Treiber und Netzwerkstapel, und deren Dauer schwankt um Mikrosekunden, je nach Last und anderen Interrupts. Diese Schwankung steckt dann in jedem Zeitstempel und damit im Versatz. Mit der CPTS liegt der Versatz ohne Last bei 38 ns (rms). Sie stempelt allerdings nur Ereignisnachrichten von PTPv2, RTP bekommt nur Software-Zeitstempel (@kap-zeit).
]

#fa(4)[Was bedeutet `a=mediaclk:direct=0`, und was folgt daraus für einen Neustart des AVIO?][
Der RTP-Zeitstempel ist die Zahl der Samples seit dem Nullpunkt der PTP-Zeit, plus Versatz 0, modulo 2#super[32]. Damit hat jedes Sample eine absolute PTP-Zeit (@abb-medientakt). Der AVIO nutzt die Zeitskala ARB, sein Nullpunkt ist das Einschalten. Startet er neu, beginnen PTP-Zeit und Zeitstempel wieder bei kleinen Werten, und der Strom kommt mit neuer SSRC. Auf dem BBB stellt `ptp4l` die PHC dann per Step um, und die Programme springen hinterher (@kap-zeit).
]

#fa(5)[Woran erkennt ein Empfänger einen Paketverlust, woran einen Neustart des Senders?][
Einen Verlust erkennt er an der Sequenznummer. Sie steigt mit jedem Paket um eins, eine Lücke heißt, dass Pakete fehlen. Der Zeitstempel springt dann um mehr als 48. Einen Neustart erkennt er an der SSRC: Ein Sender wählt nach dem Start eine neue, und die Sequenznummer beginnt bei einem neuen Wert. Beim AVIO springt zusätzlich die PTP-Zeit. `rtp-rx` wechselt auf die neue SSRC, wenn die alte 500 ms lang still war, und beginnt seine Statistik neu (@kap-programme).
]

#fa(6)[Warum hört ein Switch mit IGMP Snooping auf, eine Gruppe weiterzuleiten, und wie hängt das mit dem Stolperstein beim SG250 zusammen?][
Ein Switch mit IGMP Snooping schickt eine Gruppe nur an Ports, hinter denen jemand zuhört. Er hört auf, wenn sich dort niemand mehr meldet. Nach einem Leave fragt der Querier gezielt nach, ob noch jemand die Gruppe hören will; bleibt die Antwort aus, nimmt der Switch den Port aus der Gruppe. Ebenso, wenn auf die regelmäßigen Anfragen des Queriers niemand mehr antwortet.

Der SG250 hörte aber auch auf, obwohl gerade ein Empfänger beigetreten war. Das geschah, wenn ein Leave und ein Join innerhalb einer Millisekunde kamen: `rtp-rx` verließ die SAP-Gruppe und trat sofort der RTP-Gruppe bei. Der Strom kam dann 2,7 s lang und blieb danach aus. Das geschah nur mit IGMP in Version 3, die Linux von sich aus nimmt; mit Version 2 lief der Strom in jedem Versuch weiter. Ob der Kernel oder der Switch bei Version 3 falsch liegt, ist ohne Mitschnitt nicht belegt. Seit Image 0.4.0 stellt der BBB Version 2 fest ein, wie AES67 es verlangt (@kap-netz-igmp).
]

== Zu Kapitel 3: Zeit auf dem BBB <antworten-3>

#fa(1)[Welche Uhren gibt es auf dem BBB, und wer stellt welche?][
- Die *PHC* `/dev/ptp0` in der CPTS läuft auf der Zeit des Grandmasters. `ptp4l` stellt sie, meist über die Frequenz, bei großem Versatz per Step.
- Die *Systemuhr* `CLOCK_REALTIME` ist PHC plus 10#super[9] s. `phc2sys` stellt sie nach der PHC.
- `CLOCK_MONOTONIC` zählt ab dem Start des BBB. Der Kernel gibt ihr dieselbe Frequenzkorrektur wie der Systemuhr, aber sie springt nie.
- `CLOCK_TAI` ist hier gleich der Systemuhr, weil der Grandmaster bei ARB keinen TAI-Versatz meldet.
- Die *RTC* des AM335x hat keine Batterie. Sie wird beim Herunterfahren gestellt und beginnt nach einer Stromunterbrechung bei 2000-01-01.

Die Kette lautet also: AVIO, PHC (`ptp4l`), Systemuhr (`phc2sys`), Programme (@abb-uhrenkette).
]

#fa(2)[Warum steht das Datum auf 2001, und was wäre ohne den Versatz von 10#super[9] s beim Neustart des AVIO passiert?][
Die PTP-Zeit des AVIO zählt ab seinem Einschalten, also nahe der Epoche 1970. `phc2sys -O 1000000000` stellt die Systemuhr auf PHC plus 10#super[9] s, und 10#super[9] s nach dem 1. Januar 1970 ist der 9. September 2001. Dazu kommt die Laufzeit des AVIO.

Ohne den Versatz wäre die Systemuhr gleich der PHC. Startet der AVIO neu, während der BBB schon länger läuft, müsste `phc2sys` die Systemuhr unter `CLOCK_MONOTONIC` zurückstellen. Das lehnt der Kernel ab. `phc2sys` meldete `failed to step clock: Invalid argument` und versuchte es alle 2 s neu, die Systemuhr blieb auf der alten Zeit. Mit dem Versatz liegt die Systemuhr immer weit über `CLOCK_MONOTONIC`, und der Step zurück ist erlaubt.
]

#fa(3)[Was bedeutet `freq +42745` in einer Zeile von `ptp4l`, und warum ist das Vorzeichen tückisch?][
Es ist die Ausgabe des Reglers von `ptp4l` in ppb, also die Korrektur der Frequenz der PHC. linuxptp wendet sie mit umgekehrtem Vorzeichen an (`clockadj_set_freq(c->clkid, -adj)` in `clock.c`). +42 745 ppb heißt deshalb: Die PHC wird um 42,7 ppm gebremst, weil der Quarz des BBB gegenüber dem AVIO so viel zu schnell läuft. Wer das Plus als „schneller stellen“ liest, schließt auf die falsche Richtung der Drift. Der Regler von `rtp-play` kam unabhängig davon auf −43 ppm, das passt zu einem zu schnellen Quarz.
]

#fa(4)[Warum lesen die Programme nicht einfach die PHC, wenn sie die PTP-Zeit brauchen?][
Weil es teuer wäre und nichts gewinnt. Jedes Lesen der PHC ist ein Systemaufruf mit Zugriff auf die Hardware und dauert unter RT etwa 20 µs. `rtp-play` braucht die PTP-Zeit aber in jeder Periode, 1000-mal pro Sekunde. Die Systemuhr zu lesen kostet dagegen fast nichts, und die Zeitstempel der Sockets liefert der Kernel ohnehin gegen die Systemuhr. Also lesen die Programme die Systemuhr und messen den Versatz zur PHC einmal pro Sekunde selbst. Das stimmt auch dann, wenn `phc2sys` nach einem Step noch nicht nachgezogen hat (@kap-zeit-programme).
]

#fa(5)[Wovon hängt ab, wie genau das Sandwich-Verfahren ist?][
Von der Länge des Fensters zwischen den beiden Lesungen der Systemuhr und davon, wo darin die PHC gelesen wird. Das Verfahren nimmt an, dass es genau in der Mitte geschieht. Liegt der Zugriff woanders, irrt der Versatz um bis zu das halbe Fenster (@abb-sandwich). Je weniger im Fenster passiert, desto besser. Mit `ioctl(PTP_SYS_OFFSET_EXTENDED)` liest der Treiber die Systemuhr direkt vor und nach dem Zugriff auf die Hardware: ohne RT 0,58 µs, gegenüber 7,3 µs mit dreimal `clock_gettime()`. Unter RT ist das Fenster 20 µs lang, entsprechend streut der Versatz zwischen −16 und +12 µs (@tab-phc-lesen). Mehrere Messungen helfen: `Phc::offset_by_ioctl()` macht fünf und nimmt die mit dem kürzesten Fenster.
]

#fa(6)[Was passiert in den ersten 30 s nach einem Neustart des AVIO, und warum zeigt `rtp-rx` dabei ein Paketalter von über zwei Stunden?][
Der AVIO verstummt und sendet nach 24 s wieder, mit neuer SSRC. `rtp-rx` wechselt nach 500 ms Stille der alten SSRC auf die neue. Die neuen Pakete tragen schon Zeitstempel der neuen Zeitskala, die nahe null beginnt. Die PHC des BBB steht aber noch auf der alten Zeit, denn `ptp4l` ist noch nicht wieder synchron. Das Alter ist Empfangszeit minus PTP-Zeit des Samples, also ungefähr die alte Laufzeit des AVIO: 7691 s, gut zwei Stunden. Gerechnet ist das richtig, nur die Uhr des BBB ist noch nicht umgestellt.

Nach etwa 29 s stellt `ptp4l` die PHC per Step um, und das Alter fällt auf 1,1 ms. Kurz danach zieht `phc2sys` die Systemuhr nach. In dieser einen Sekunde stimmt der Versatz der Programme nicht, weil sie ihn nur einmal pro Sekunde messen.
]

== Zu Kapitel 4: Netz und Vorrang <antworten-4>

#fa(1)[Warum kann Strict Priority eine PTP-Nachricht nicht davor bewahren, hinter einem großen Paket zu warten?][
Strict Priority entscheidet nur, welcher Rahmen als nächster auf die Leitung geht. Einen Rahmen, der schon gesendet wird, unterbricht der Switch nicht. Ein voller Rahmen mit 1518 Byte belegt die Leitung bei 100 Mbit/s mit Präambel und Pause etwa 123 µs. Kommt eine Sync-Nachricht in dieser Zeit an, wartet sie, bis er fertig ist, auch in der höchsten Queue (@abb-rahmen). Helfen würden Gigabit am Empfänger oder ein Switch mit Transparent Clock; beides fehlt im Labor.
]

#fa(2)[Wie groß ist der Fehler der Uhr, wenn die Sync-Nachrichten dauerhaft gleich lange warten, und warum nur die Hälfte?][
Wartet jede Sync-Nachricht um Δ, geht die Uhr um Δ/2 falsch. PTP mittelt die Laufzeit über beide Richtungen:

$ d = ((t_2 - t_1) + (t_4 - t_3)) / 2 $

Die Wartezeit steckt nur in _t_#sub[2] − _t_#sub[1], also wächst _d_ um Δ/2. Der Versatz _o_ = (_t_#sub[2] − _t_#sub[1]) − _d_ enthält Δ ganz, abzüglich dieser Δ/2. Die andere Hälfte steckt in der gemessenen Laufzeit. Der Regler von `ptp4l` zieht den angezeigten Versatz auf null und stellt die Uhr dabei um Δ/2 falsch. Im angezeigten Versatz sieht man davon nichts mehr.

Unter `scp` wartet jede Sync-Nachricht anders lange, und `ptp4l` passt seine Laufzeit nur langsam an: Es misst sie etwa einmal pro Sekunde und nimmt den Median der letzten 10 Messungen. Solange noch die Laufzeit ohne Last gilt, erscheint die ganze Wartezeit als Versatz. Das passt zum Sprung auf etwa 220 µs gleich zu Beginn der Last. Später stieg die gemessene Laufzeit auf bis zu 130 µs; darin steckt die Hälfte der Wartezeit. Warum der Sprung größer ist als ein Rahmen von 123 µs, ist offen (@kap-netz).
]

#fa(3)[Warum hat `dropbear` die RTP-Pakete von `rtp-tx` verschickt, und warum hat es dabei nicht dessen Priorität geerbt?][
`eth0` hatte nur eine TX-Queue mit einer gemeinsamen qdisc, und eine qdisc arbeitet immer nur ein Thread ab. `dropbear` schickte gerade die Daten von `scp` und hielt die qdisc. `rtp-tx` legte sein Paket deshalb nur hinein und kehrte zurück, `dropbear` schickte es später mit. Die Priorität erbt unter RT nur, wer eine Sperre hält, an der ein höher priorisierter Thread wartet. Hier wartete niemand: `qdisc_run_begin()` versucht es nur einmal, und wer zu spät kommt, gibt auf, statt sich anzustellen. Weil der Abschnitt in der qdisc unter PREEMPT_RT unterbrechbar ist, wurde `dropbear` mit normaler Priorität mittendrin verdrängt, und das RTP-Paket wartete bis zu 4,5 ms (@kap-netz-queues).
]

#fa(4)[Warum reicht `SO_PRIORITY` allein nicht, und in welcher Reihenfolge müssen `IP_TOS` und `SO_PRIORITY` gesetzt werden?][
Die TX-Queue eines Pakets folgt aus seiner Priorität im Socket, und die setzt `SO_PRIORITY`. Setzt man danach `IP_TOS` für den DSCP-Wert, überschreibt der Kernel die Priorität mit einem Wert aus einer alten Tabelle (`rt_tos2priority()` in `net/ipv4/ip_sockglue.c`). Für DSCP 34 ergibt sie nicht 5, sondern 2, und das Paket landet wieder in der Klasse aller anderen. Deshalb zuerst `IP_TOS`, dann `SO_PRIORITY`. `ptp4l` setzt über UDP nur `IP_TOS`; für DSCP 46 liefert die Tabelle zufällig die 4, und die führt in Klasse 0 (@kap-netz-queues).
]

#fa(5)[Warum läuft `ptp4l` unter den Interrupt-Threads und nicht über ihnen?][
`ptp4l` wartet auf Pakete, und die liefern die Interrupt-Threads: Sie holen die Rahmen vom Netzwerkteil und schieben sie bis in den Socket. Über ihnen bekäme `ptp4l` nichts schneller, es könnte sie nur bei der Arbeit behindern. Die Genauigkeit leidet unter der Wartezeit nicht, denn die Zeitstempel macht die CPTS in der Hardware, nicht `ptp4l`. Über den normalen Prozessen steht es trotzdem, damit Last auf dem Board seinen Regler nicht aufhält (@kap-echtzeit).
]

== Zu Kapitel 5: Plattform <antworten-5>

#fa(1)[Warum kommt der eigene Code heute über `scp` aufs Board und nicht über das Image?][
Weil er sich oft ändert. Ein neues Image zu bauen dauert Minuten, und das Update startet das Board neu, auf der anderen Seite A oder B. Mit dem SDK übersetzen, nach `/data` kopieren und starten dauert dagegen Sekunden. `/data` überlebt jedes Update, die Programme bleiben also auch nach einem Seitenwechsel da. Seit Schritt 7 bringt zusätzlich ein Rezept einen festen Stand ins Image, nach `/usr/bin` (@kap-plattform-rezept). Der Weg über `/data` bleibt für alles, was noch ausprobiert wird (@abb-wege).
]

#fa(2)[Was steht in `conf/local.inc`, und warum dort und nicht in `local.conf`?][
Die eigenen Einstellungen des Builds: 8 parallele Aufgaben für bitbake und make, der SSH-Server Dropbear und die Debug-Werkzeuge für `bbb-image` und der RT-Kernel (`PREFERRED_PROVIDER_virtual/kernel = "linux-yocto-rt"`). `local.conf` liegt im Build-Verzeichnis unter `~/bitbake-builds/poky-wrynose`, außerhalb des Repositorys, und `bitbake-setup` legt es an. `conf/local.inc` liegt im Repository und steht unter Versionskontrolle, `local.conf` bindet es nur ein. So ist jede Einstellung nachvollziehbar, und ein neu angelegter Build bekommt dieselben Werte. Maschine und Distribution kommen seit Yocto 6.0 als Fragmente dazu.
]

#fa(3)[Was passiert, wenn ein Update auf B nicht bis zum Login kommt? Welche Variablen ändern sich?][
SWUpdate schreibt B und setzt `rootpart = 3` und `ustate = 1`. Bei jedem Start zählt `boot.scr` dann `ab_count` hoch, weil `ustate = 1` ist. Bleibt B hängen, setzt der Watchdog das Board nach 60 s zurück; nach einer Panic startet es nach 5 s neu. `update-confirm` kommt nie zum Zug und bestätigt nichts. Nach mehr als drei Versuchen schaltet `boot.scr` zurück auf A: `rootpart = 2`, `ustate = 3` als Zeichen des gescheiterten Updates, `ab_count = 0`. Lässt sich von B nicht einmal der Kernel laden, versucht `boot.scr` sofort die andere Seite (@abb-boot).
]

#fa(4)[Warum musste das USB-Audio-Modul ausdrücklich ins Image?][
Der Treiber `snd-usb-audio` ist als Modul gebaut (`CONFIG_SND_USB_AUDIO=m` in `usb-audio.cfg`). Die Maschine empfiehlt zwar das Paket `kernel-modules`, das alle Module installiert. Diese Empfehlung wirkt aber nur über `packagegroup-base`, und die gehört nicht zu `core-image-minimal`, auf dem `bbb-image` aufbaut. Ohne Eintrag kam also kein einziges Modul ins Image. Deshalb steht `kernel-module-snd-usb-audio` ausdrücklich in der Liste.
]

#fa(5)[Warum ändert sich nach jedem Update der SSH-Schlüssel des Boards?][
Dropbear erzeugt seinen Schlüssel beim ersten Start und legt ihn im Root-Dateisystem ab. Jede Seite A und B hat ihr eigenes Root-Dateisystem, und ein Update schreibt die andere Seite frisch. Nach dem Neustart erzeugt Dropbear dort einen neuen Schlüssel, und `ssh` meldet einen geänderten Host. Beim Entwickeln hilft eine eigene `known_hosts`-Datei, aus der der alte Eintrag nach dem Seitenwechsel gelöscht wird. Dauerhaft ließe sich das mit einem Schlüssel lösen, der das Update überlebt, etwa unter `/data`; das ist nicht umgesetzt.
]

#fa(6)[Wann braucht es ein neues SDK?][
Wenn sich ändert, wogegen der eigene Code gebaut wird. Das SDK enthält ein Abbild des Boards mit den Bibliotheken und Headern aller Pakete im Image. Kommt ein Paket mit einer Bibliothek dazu, die der Code nutzt, fehlt sie im alten SDK. So war es mit `alsa-lib` für `rtp-play`. Dasselbe gilt, wenn Compiler oder Bibliotheken des Images eine neue Version bekommen, etwa nach einem Update von Yocto; dann passt das alte SDK nicht mehr zum Board. Gebaut wird es mit `bitbake bbb-image -c populate_sdk`.
]

#fa(7)[Warum baut das Rezept einen festen Commit und nicht immer den neuesten?][
Damit ein Image nachvollziehbar bleibt. Mit `SRCREV = "${AUTOREV}"` fragt bitbake bei jedem Parsen GitHub nach dem neuesten Commit und baut still einen anderen Stand, sobald jemand pusht. Zwei Builds desselben Labors könnten dann verschiedene Programme enthalten, und ein Fehler auf dem Board ließe sich keinem Stand zuordnen. Mit festem `SRCREV` ist ein neuer Stand des Stacks eine sichtbare Änderung im Labor, zusammen mit dem Submodul `aes67/`. Die Version im Paket zeigt ihn an: seit Image 0.4.0 `0.1.0`, der Commit des gleichnamigen Releases, vorher `0.1.0+git0+c67b8ba7c0` (@kap-plattform-rezept).
]

#fa(8)[Warum liegen die Einstellungen von `rtp-play` in zwei Dateien?][
Weil ein Update das Root-Dateisystem ersetzt. Was jemand in `/etc/default/rtp-play` ändert, ist nach dem nächsten Update weg, denn SWUpdate schreibt die andere Seite frisch. `/data` überlebt jedes Update. Die Voreinstellungen stehen deshalb im Image und kommen mit jedem Update mit, auch neue Variablen. Eigene Werte stehen in `/data/rtp-play.conf`, das danach gelesen wird und nur die Werte enthält, die abweichen. So geht weder eine eigene Einstellung verloren, noch fehlt eine neue Voreinstellung (@kap-plattform-dienst).
]

== Zu Kapitel 6: Software-Architektur <antworten-6>

#fa(1)[Warum öffnet der Kern keine Sockets und liest keine Uhren?][
Weil beides vom Betriebssystem abhängt. Unter Zephyr heißen Sockets, Uhren und Audio anders und verhalten sich anders. Der Kern bekommt deshalb Bytes und Zeitstempel und liefert Ergebnisse; woher sie stammen, entscheidet die Plattform. Das macht ihn portabel und gut testbar: Auf dem PC füttern ihn die Tests mit Paketen aus Mitschnitten und festen Zeiten, ganz ohne Netz und ohne Board, und jeder Lauf liefert dasselbe Ergebnis (@abb-schichten).
]

#fa(2)[Woran scheitert der Build, wenn jemand im Kern eine Ausnahme wirft?][
`aes67-core` wird mit `-fno-exceptions -fno-rtti` übersetzt (`core/CMakeLists.txt`). Dann lehnt der Compiler `throw`, `try` und `catch` ab, und der Build bricht mit einem Fehler ab. Ebenso bei `dynamic_cast` und `typeid`. Das schützt aber nur vor eigenen Ausnahmen. Wirft die Standardbibliothek selbst, etwa `std::bad_alloc`, wenn ein `std::string` keinen Speicher bekommt, fängt das niemand, und das Programm endet mit `std::terminate()`.
]

#fa(3)[Was bedeutet es, dass `RtpPacket::payload` in den Puffer des Aufrufers zeigt, und was muss man dabei beachten?][
`parse_rtp()` kopiert die Nutzlast nicht. `payload` zeigt in den Puffer, den das Programm vom Socket bekommen hat, `payload_size` sagt, wie lang sie ist. Das spart Kopie und Speicher. Dafür gilt das Ergebnis nur, solange der Puffer lebt und unverändert bleibt. Wer ein `RtpPacket` aufhebt und den Puffer mit dem nächsten Paket überschreibt, liest falsche Daten. Was länger gebraucht wird, muss man kopieren; das tut der Abspielpuffer, wenn er die Samples an ihren Platz schreibt. Für SAP gilt dasselbe mit `std::string_view`.
]

#fa(4)[Welche Module fordern Speicher an, und warum ist das bei ihnen vertretbar?][
SDP, SAP mit dem Verzeichnis der Ströme und `ptp_mgmt`. Sie nutzen `std::string` und `std::vector` beim Parsen und Bauen. Vertretbar ist das, weil sie selten laufen: ein SDP beim Start, eine Ankündigung alle 30 s, eine Abfrage von `ptp4l` alle 30 s. Keines liegt im Paketpfad, der 1000-mal pro Sekunde läuft. Dort, in `rtp`, `rtp_stats`, `rtp_time`, `pcm`, `l24`, `playout` und `resampler`, ist der Speicher fest. Unter Zephyr bräuchten die drei einen Heap und die volle C++-Bibliothek; ob sie auf feste Puffer umgestellt werden, ist dort zu entscheiden (@kap-ausblick).
]

#fa(5)[Warum taugen Mitschnitte aus Wireshark als Testdaten besser als selbst gebaute Pakete?][
Selbst gebaute Pakete prüfen nur das eigene Verständnis der Norm. Hat man etwas falsch verstanden, sind Code und Test auf dieselbe Weise falsch, und der Test besteht trotzdem. Ein Mitschnitt zeigt, was ein echtes Gerät tatsächlich sendet, auch Einzelheiten, an die niemand denkt: die Felder, die Dante ins SDP schreibt, Zeilenenden mit CRLF, den Payload-Typ von SAP mit abschließendem Nullbyte, PTPv1 neben PTPv2. Dazu laufen die Tests mit Mitschnitten auf dem PC, ohne Board und immer mit denselben Daten.
]

#fa(6)[Welche Fehler findet der Job für armhf, die ein Build auf dem PC übersieht?][
Fehler, die an der Plattform hängen. Auf dem PC sind `long` und `size_t` 64 Bit breit, auf dem BBB 32 Bit. Eine Rechnung mit Nanosekunden in `long` läuft auf dem PC, auf dem BBB nach gut 2 s über. Ein `char` ohne Vorzeichenangabe ist auf x86 vorzeichenbehaftet, auf ARM nicht; ein Vergleich mit einem Byte über 127 geht dann anders aus. Dazu warnt der Cross-Compiler bei anderen Stellen, etwa bei Vergleichen zwischen `size_t` und `uint64_t`. Der Job baut mit Warnungen als Fehler und führt die Tests unter QEMU aus, so fällt beides auf, bevor Yocto baut (@kap-architektur-ci). Was er nicht findet: Fehler im Zeitverhalten. QEMU läuft viel schneller oder langsamer als der Cortex-A8, ohne RT und ohne Netz.
]

== Zu Kapitel 7: Senden, Empfangen, Wiedergabe <antworten-7>

#fa(1)[Warum sendet `rtp-tx` ein Paket erst, wenn die PTP-Zeit das Sample nach seinem letzten erreicht hat?][
So verhält es sich wie ein Gerät, das Audio aufnimmt. Ein solches Gerät kann ein Paket erst schicken, wenn alle 48 Samples aufgenommen sind, also wenn die Zeit von Sample _n_ + 48 erreicht ist. Dann ist das Paketalter beim Empfänger dasselbe wie bei echten Geräten: etwa 1,2 ms, beim AVIO 1,1 bis 1,25 ms (@abb-tx-zeit). Ein Empfänger, der mit `rtp-tx` getestet wird, rechnet so auch mit echten Geräten richtig. Würde `rtp-tx` früher senden, kämen seine Pakete früher an als bei jedem echten Gerät, und ein zu knapper Puffer fiele beim Testen nicht auf.
]

#fa(2)[Wozu braucht `rtp-tx` neben `clock_nanosleep` noch einen `timerfd`?][
Um Steps der Systemuhr zu bemerken. `rtp-tx` schläft mit `clock_nanosleep()` auf `CLOCK_MONOTONIC`, und diese Uhr springt nie, auch dann nicht, wenn `phc2sys` die Systemuhr per Step umstellt. Ein `timerfd` auf der Systemuhr mit `TFD_TIMER_CANCEL_ON_SET`, ein Jahr in die Zukunft gestellt, läuft nie ab. Er bricht aber bei jedem Step ab, und das sieht `rtp-tx` nach dem Aufwachen. Dann misst es den Versatz neu und beginnt am nächsten Paketrand neu, wenn sich die PTP-Zeit um mehr als 100 ms geändert hat. Zum Schlafen dient der `timerfd` nicht mehr, weil er unter RT ein weicher Timer ist (@antworten-8, Frage 2).
]

#fa(3)[Woran erkennt `rtp-rx` einen Paketverlust, und warum schreibt es dann Stille in die WAV-Datei?][
An der Sequenznummer. `RtpStats` folgt dem Algorithmus aus RFC 3550, Anhang A.1, und gibt jedem Paket einen Status: in Folge, nach einer Lücke, verspätet, doppelt oder ungültig. Ein Sprung von bis zu 3000 Paketen nach vorn zählt als Verlust. Für die fehlenden Pakete schreibt `rtp-rx` Stille, damit die Datei ihre Länge behält: Jedes spätere Sample steht dann an der Stelle, die seiner Zeit entspricht, und die Datei ist so lang, wie der Strom lief. Ein Verlust bleibt als kurze Lücke hörbar, statt alles danach zu verschieben. Verspätete Pakete verwirft `rtp-rx`, ihr Platz ist schon geschrieben.
]

#fa(4)[Warum kommt im Abspielpuffer ein verlorenes Paket als Stille heraus, ohne dass jemand Stille einfügt?][
Der Abspielpuffer ist ein Ring, in dem jedes Paket an der Stelle seines Zeitstempels landet, modulo 8192. Was gelesen wird, wird danach geleert. Bleibt ein Paket aus, schreibt niemand an seine Stelle. Kommt die Leseposition dort an, findet sie die Nullen vom letzten Leeren, und das ist Stille (@abb-puffer). Ein Feld mit Flags merkt sich zusätzlich, welche Frames Daten haben; daraus zählt `rtp-play` die stillen Frames.
]

#fa(5)[Warum wächst `snd_pcm_delay` in den ersten Perioden, und was hätte das ohne Anlaufphase zur Folge?][
`snd-usb-audio` füllt nach dem Start erst seine USB-Warteschlange. In etwa sechs Perioden wächst die Verzögerung dabei von 2 bis 3 ms auf 7 ms und bleibt dann dort. Die erste Fassung setzte die Leseposition gleich zu Beginn, mit einer Verzögerung von 3 ms, und lag damit um bis zu 4 ms falsch. Je nach Lauf gab es danach verspätete Pakete oder Stille am Anfang, einmal 19 ms. Die Anlaufphase gibt deshalb zunächst Stille aus und setzt die Leseposition in jeder Periode neu aufs Ziel. Umgeschaltet wird erst, wenn die Verzögerung 8 Perioden lang nicht mehr gewachsen ist und die nächste Periode vollständig im Puffer liegt (@abb-zustaende).
]

#fa(6)[Welche Größe regelt der Regler, welche stellt er, und was ist die Störung?][
- *Regelgröße* ist `err`, die Leseposition minus Ziel als Mittel je Sekunde. Sie sagt, wie weit die Ausgabe von der eingestellten Latenz abweicht. Der Sollwert ist null.
- *Stellgröße* ist _u_, die Korrektur des Resamplers: Er rückt pro Ausgangsframe um 1 + _u_ Eingangsframes vor.
- *Störung* ist der Taktunterschied zwischen Adapter und PTP, etwa 43 ppm, mit der Temperatur zwischen 39 und 47 ppm.

Der I-Anteil lernt diesen Unterschied, der P-Anteil zieht `err` auf null (@abb-regler). Dazu kommt Messrauschen: `snd-usb-audio` gibt die Verzögerung nur in ganzen USB-Rahmen von 1 ms an. Deshalb regelt der Regler auf das Mittel je Sekunde, nicht auf den Einzelwert.
]

== Zu Kapitel 8: Echtzeit unter Linux <antworten-8>

#fa(1)[Warum wurde `rtp-tx` ohne Priorität unter RT viel schlechter als ohne RT?][
Unter RT läuft die Netzverarbeitung in Interrupt-Threads mit SCHED_FIFO 50. Die verdrängen jeden Prozess mit normaler Priorität, solange sie Arbeit haben. Unter `scp` haben sie viel Arbeit, und `rtp-tx` kam bis zu 90 ms zu spät. Ohne RT laufen Softirqs nur begrenzt direkt nach dem Interrupt. Wird es mehr, übernimmt `ksoftirqd`; der läuft mit normaler Priorität und teilt sich die CPU fair mit `rtp-tx`. Das ergab höchstens 15 ms. RT ordnet alles nach Priorität, deshalb braucht dort alles im Zeitpfad eine Echtzeitpriorität (@tab-rt).
]

#fa(2)[Warum läuft ein `timerfd` unter RT anders ab als `clock_nanosleep()` aus einer Echtzeit-Task?][
Unter PREEMPT_RT laufen hochauflösende Timer nicht mehr im Interrupt ab, sondern im Thread `ktimers/0` mit SCHED_FIFO 1, sofern sie nicht als „hard“ markiert sind. Der Timer eines `timerfd` ist so ein weicher Timer. Er weckt `rtp-tx` erst, wenn `ktimers/0` drankommt, und der steht hinter allen Interrupt-Threads und jeder Echtzeit-Task. Unter Last waren das bis zu 2,2 ms Verspätung. Schläft dagegen eine Echtzeit-Task mit `clock_nanosleep()`, markiert der Kernel ihren Timer automatisch als hart (`kernel/time/hrtimer.c`). Er läuft im Interrupt ab und weckt die Task direkt, unter `scp` höchstens 0,24 ms zu spät.
]

#fa(3)[Warum stehen der USB-Host und sein DMA über `rtp-play`, obwohl `rtp-play` das wichtigste Programm ist?][
Weil `rtp-play` von ihnen abhängt. Ihre Threads müssen in jedem 1-ms-Rahmen die nächsten USB-Pakete nachlegen. Verpassen sie einen Rahmen, bekommt der Adapter weniger Samples, als er braucht, und die Ausgabe stockt; zuerst sah das aus wie eine Drift von 1000 ppm. Ihre Arbeit ist kurz und kommt einmal pro Millisekunde, sie nimmt `rtp-play` kaum Zeit weg. `rtp-play` dagegen hat einen Puffer von mehreren Perioden und verträgt es, kurz zu warten. Die Rangfolge richtet sich deshalb nicht nach Wichtigkeit, sondern nach Abhängigkeit und Frist: Was das Gerät füttert, kommt zuerst (@abb-prio).
]

#fa(4)[Warum sitzen `ptp4l` und `phc2sys` unter den Interrupt-Threads?][
`ptp4l` wartet auf Pakete, die erst die Interrupt-Threads zustellen. Über ihnen bekäme es nichts schneller, es würde sie nur bei der Zustellung behindern. Die Genauigkeit hängt nicht davon ab, wann `ptp4l` läuft, denn die Zeitstempel macht die Hardware. `phc2sys` läuft einmal pro Sekunde kurz. Wie genau es misst, bestimmt das Fenster der Messung im Treiber, nicht der Zeitpunkt, zu dem es drankommt. Über den normalen Prozessen stehen beide trotzdem, damit Last auf dem Board sie nicht aufhält.
]

#fa(5)[Wie kann ein Prozess mit FIFO 60 die Wiedergabe stören, obwohl `rtp-play` mit 70 und der USB-Host mit 80 laufen?][
Über die Threads, von denen die Wiedergabe abhängt und die unter 60 laufen. Der Logger mit FIFO 60 rechnete pro Durchlauf etwa 24 ms, am Stück bis 7,2 ms. In dieser Zeit liefen weder der DMA-Thread des USB-Teils, der damals noch auf 50 stand, noch die Interrupt-Threads des Netzes. Ohne DMA stockte die USB-Ausgabe jede Sekunde, und `rtp-play` brauchte einen Resync. Als der DMA auf 80 stand, kamen einmal pro Sekunde etwa 55 Pakete zu spät, weil der Netzempfang wartete. Die Priorität von `rtp-play` nützt nichts, wenn es auf Arbeit wartet, die unter dem Störer liegt. Abhilfe: DMA auf 80 und der Logger mit normaler Priorität.
]

#fa(6)[Wie hilft `trace_marker` zusammen mit `tracing_on`, einen seltenen Fehler im Trace zu fassen?][
`ftrace` schreibt fortlaufend in einen Ringpuffer und überschreibt dabei das Älteste. Ein seltener Fehler wäre nach Minuten längst überschrieben. Deshalb prüft das Programm selbst, ob der Fehler eingetreten ist: `rtp-tx -T 2` merkt, wenn ein Paket mehr als 2 ms zu spät beim Treiber ist. Dann schreibt es eine Zeile nach `trace_marker`, die den Moment im Trace markiert, und eine 0 nach `tracing_on`, die die Aufzeichnung anhält. Im Ringpuffer steht danach genau, was vor dem Fehler geschah. So fand sich, dass `dropbear` die RTP-Pakete verschickte (@kap-netz-queues).
]

== Zu Kapitel 9: Funde und Entscheidungen <antworten-9>

#fa(1)[Welche drei Entscheidungen hängen direkt daran, dass der AVIO die Zeitskala ARB nutzt?][
- *E5, Step-Schwelle 10 ms:* Bei ARB springt die PTP-Zeit bei jedem Neustart des AVIO um seine ganze bisherige Laufzeit. Allein über die Frequenz bräuchte die PHC dafür über ein Jahr.
- *E6, Systemuhr mit Versatz 10#super[9] s:* Bei ARB beginnt die Zeit nahe null. Ohne Versatz müsste die Systemuhr nach einem Neustart unter `CLOCK_MONOTONIC`, und das lehnt der Kernel ab.
- *E7, PTP-Zeit als Systemuhr minus gemessenem Versatz:* Um die Steps herum zieht `phc2sys` erst später nach. Wer den Versatz selbst misst, hat schon vorher die richtige Zeit.

Hätte der Grandmaster die Zeitskala PTP mit einer echten Zeitquelle, käme er nach einem Neustart mit derselben Zeit zurück. E5 und E6 wären dann überflüssig, und E7 verlöre seinen wichtigsten Grund.
]

#fa(2)[Welche Funde hat erst `ftrace` möglich gemacht?][
- *Die gemeinsame qdisc:* Ereignisse von Netz und Scheduler, angehalten am ersten verspäteten Paket, zeigten, dass `dropbear` die RTP-Pakete von `rtp-tx` an den Treiber gab (@kap-netz-queues).
- *Der Rechenbedarf des Loggers:* Aus `sched_switch` ergab sich, dass er pro Durchlauf etwa 24 ms rechnete, am Stück bis 7,2 ms. Erst das erklärte, warum er mit FIFO 60 USB-DMA und Netz blockierte.
- *Der Weg der USB-Daten:* Der Function-Tracer zeigte, dass `snd_complete_urb` im Interrupt-Thread des USB-Hosts läuft, einmal pro Millisekunde. Den DMA-Interrupt fand danach `/proc/interrupts`.

Andere Funde kamen ohne `ftrace` aus. Dass ein `timerfd` in `ktimers/0` abläuft, zeigten Messungen und der Quelltext des Kernels. Dass der USB-Host zu niedrig stand, zeigte der Vergleich mit `aplay`, das mit demselben Adapter genau lief.
]

#fa(3)[Welche gelösten Funde wären ohne PREEMPT_RT gar nicht aufgetreten?][
Alle, bei denen Arbeit des Kernels unter RT als Thread mit Priorität läuft und verdrängt werden kann:

- die gemeinsame qdisc, in der `dropbear` verdrängt wurde: Ohne RT ist dieser Abschnitt nach Mikrosekunden fertig;
- der `timerfd` in `ktimers/0` mit FIFO 1: Ohne RT laufen Timer im Interrupt ab;
- `rtp-tx` ohne Priorität 90 ms zu spät: Ohne RT läuft die Netzverarbeitung nicht als Thread mit FIFO 50;
- die Interrupt-Threads von USB-Host und USB-DMA hinter `rtp-play`: Ohne RT läuft ein Interrupt sofort, vor jedem Prozess;
- der Logger mit FIFO 60, der USB-DMA und Netz blockierte, aus demselben Grund.

Auf das Konto von RT geht auch, dass `linux-yocto-rt` den BeagleBone erst freigeschaltet bekommen musste. Nicht dazu gehört die Schleife, die den Watchdog auslöste: SCHED_FIFO gibt es auch ohne RT, und `watchdogd` läuft auch dort mit FIFO 50. Dass `IP_TOS` die Priorität überschreibt, gilt ebenfalls immer. Es fiel nur auf, weil die eigenen TX-Queues eine Folge von RT waren.
]

== Zu Kapitel 10: Ausblick <antworten-10>

#fa(1)[Welche offenen Punkte gehören in Schritt 7, und warum gerade dorthin?][
Vier Punkte (@tab-offen): Unicast mit SIP als letzte Pflichtlücke, das PICS-Formular, die Frage, ob AES67 die Zeitskala ARB zulässt, und die Anmeldung ohne Passwort. Erledigt sind der Abgleich mit AES67, die Dienste für `rtp-play` und `rtp-tx`, die neue Version von `actions/checkout`, die Warnung bei zu kleiner Latenz und die Sanitizer für alle Tests, die jetzt in der CI laufen. Alle, offen oder erledigt, hängen daran, dass Schritt 7 aus dem Labor ein System macht, das andere sehen und nutzen:

- Wer einen AES67-Stack veröffentlicht, muss sagen können, was fehlt, und die Pflichtteile haben.
- Ein Dienst läuft ohne Aufsicht. Er muss einen Kaltstart und einen Neustart des Senders allein überstehen, melden, was geschieht, und vor einer Einstellung warnen, die nicht funktionieren kann. Dasselbe gilt für den Sender.
- Ein Gerät, an dem sich jeder ohne Passwort als root anmelden kann, gehört nicht ins Netz.
- Code, den andere lesen und nutzen, sollte auch unter den Sanitizern sauber sein, und eine CI sollte das bei jedem Push zeigen, ohne Warnungen.

Die Punkte unter „Später“ verbessern Latenz oder Klang, aber das System funktioniert auch ohne sie.
]

#fa(2)[Warum zieht der Stack in ein eigenes Repository, bevor das Rezept für das Image entsteht?][
Weil das Rezept den Stack per Git holen soll, mit einem festen Commit. Gäbe es das Rezept zuerst, müsste es auf Dateien im Labor-Repository zeigen und nach dem Umzug umgeschrieben werden. In dieser Reihenfolge entsteht es einmal, gleich für den endgültigen Ort. Mit `git filter-repo` zieht die Geschichte des Stacks mit um. Und später kann eine Zephyr-Anwendung denselben Stack als Modul einbinden, ohne die Yocto-Layer mitzuziehen (@abb-repos).
]

#fa(3)[Welche Teile ändern sich beim Wechsel zu Zephyr, welche nicht?][
Gleich bleibt der Kern: SDP, SAP, RTP, Statistik, Zeitrechnung, Puffer, Resampler und Regler. Nur SDP, SAP und das PTP-Management brauchen dort einen Heap oder eine Umstellung auf feste Puffer. Neu geschrieben wird die Plattform: Sockets von Zephyr, die PTP-Uhr des Ethernet-Treibers statt PHC und Systemuhr, der PTP-Stack von Zephyr statt `ptp4l` und I2S oder SAI statt ALSA. Neu sind auch die Anwendung, die Sender und Empfänger vereint, die festen Prioritäten des RTOS statt PREEMPT_RT und Updates mit MCUboot statt SWUpdate (@abb-zephyr).
]

#fa(4)[Warum könnte der Regler unter Zephyr eine PLL stellen statt eines Resamplers, und was setzt das voraus?][
Auf dem BBB folgt der DAC dem Quarz des BBB, sein Takt lässt sich nicht stellen. Dem Regler bleibt nur, die Abtastrate in Software zu wandeln. Auf dem STM32 erzeugt eine PLL den Audiotakt für I2S oder SAI. Lässt sie sich verstellen, kann der Regler mit seinem Ausgang _u_ die PLL stellen statt des Resamplers. Dann läuft der DAC im PTP-Takt, und der Resampler mit seiner Dämpfung hoher Frequenzen fällt weg. Voraussetzung ist, dass sich die PLL im laufenden Betrieb fein genug und ohne Sprünge im Takt verstellen lässt und dass der Codec seinen Takt vom STM32 bekommt. Ob das gewählte Board das kann, ist vor dem Plan für Zephyr zu prüfen.
]

#fa(5)[Wozu bleibt der BBB nützlich, wenn der Stack auf dem STM32 läuft?][
Als Referenz unter Linux: Mit `ftrace`, Wireshark und den eigenen Werkzeugen lässt sich dort messen, was auf dem Mikrocontroller schwer zu sehen ist. Und als Gegenstelle: Ein STM32, der einen Strom an den BBB sendet oder von ihm empfängt, zeigt sofort, ob Plattform und Zeitverhalten stimmen. Unabhängig ist diese Probe allerdings nicht, denn beide nutzen denselben Kern. Einen Denkfehler im Kern findet nur ein fremdes Gerät wie der AVIO.
]

== Zu Kapitel 11: Plattform Zephyr <antworten-11>

#fa(1)[Was entspricht beim Nucleo dem Image des BBB, und warum gibt es kein Gegenstück zu den Programmen unter `/usr/bin`?][
Die Anwendung: ein einziges Abbild aus Zephyr, Netzwerkstack, Kern und eigener Verdrahtung, das auf das Board geflasht wird. Auf dem BBB trennt Linux das System von den Programmen. Der Kernel lädt ein Programm aus dem Dateisystem, gibt ihm einen eigenen Speicherbereich und startet es als Prozess; `rtp-play` lässt sich ersetzen, ohne das Image anzufassen. Zephyr hat keine Prozesse und kein Dateisystem, aus dem Programme geladen werden. Alles, was laufen soll, wird beim Bauen dazugebunden und läuft als Thread im selben Adressraum. Was unter Linux ein eigenes Programm war, wird deshalb ein Befehl in der Shell derselben Anwendung (@kap-zephyr).
]

#fa(2)[Wozu dient die Allowlist im Manifest, und was geschähe ohne sie?][
`import` übernimmt das Manifest von Zephyr mit seinen 82 Modulen: HALs aller Hersteller, Bibliotheken, MCUboot. Die Allowlist lässt nur die drei durch, die der Build für den STM32H7 braucht. Ohne sie holte `west update` alle 82, viele GB an Quellen, die nie gebaut werden, und jedes Update dauerte entsprechend länger. Sie macht außerdem sichtbar, wovon die Anwendung abhängt: Kommt ein Modul dazu, etwa MCUboot in Schritt 8, ist das eine bewusste Zeile im Manifest (@kap-zephyr-west).
]

#fa(3)[Wohin gehört die Belegung der Pins des Pmod, wohin die Größe des Heaps, und warum?][
Die Pins gehören in den Devicetree, als Overlay der Anwendung für das Board (`apps/zephyr/boards/nucleo_h753zi.overlay`). Sie beschreiben Hardware: welcher Pin LRCK führt, hängt davon ab, wie das Pmod verdrahtet ist, nicht davon, was die Software tut. Auf einem anderen Board wären es andere Pins bei gleicher Software. Die Größe des Heaps gehört in Kconfig (`prj.conf`, `CONFIG_HEAP_MEM_POOL_SIZE`). Sie ist eine Eigenschaft der Software: wie viel Speicher SDP und SAP brauchen, gilt auf jedem Board (@kap-zephyr-app).
]
