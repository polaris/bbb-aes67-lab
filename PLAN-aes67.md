# Plan: AES67 auf dem BeagleBone Black

Ziel: ein eigener AES67-Stack in C++. Das Board empfängt einen AES67-Strom vom Dante AVIO, ordnet ihn der PTP-Zeit zu und spielt ihn über einen USB-Audio-Adapter ab. Es sendet selbst einen Strom, den der AVIO annimmt. Der Kern des Stacks ist so geschrieben, dass er später unter Zephyr auf einem STM32 weiterverwendet werden kann.

Der BeagleBone ist dabei die Linux-Referenz. Grundlage sind die Abschnitte 11 bis 15 der Anleitung: PTP läuft, der AVIO ist Grandmaster.

## Spielregeln

- Arbeit auf `master`. Bis zum 31.12.2026 lief sie im Branch `aes67`, der jetzt keine neuen Commits mehr bekommt. Der Stand mit PTP und SWUpdate (Schritte 1 bis 8 aus `PLAN-swupdate.md`) ist darin enthalten.
- Der Code liegt im Verzeichnis `aes67/` dieses Repos. Seit Schritt 7 ist das ein Submodul: Der Stack hat mit seiner Geschichte ein eigenes Repository, `polenta-aes67`.
- Aufbau des Codes:
  - `aes67/core/`: SAP, SDP, RTP, L24, Zeitrechnung. Portables C++17 ohne Header des Betriebssystems, ohne Exceptions, ohne RTTI. Im Paketpfad keine Speicheranforderung. Der Kern bekommt Puffer und Zeitstempel, keine Sockets.
  - `aes67/platform/linux/`: Sockets, Uhren, ALSA. So dünn wie möglich.
  - `aes67/apps/`: ein kleines Programm pro Schritt (`sap-list`, `rtp-rx`, `rtp-tx`).
  - `aes67/tests/`: Tests für den Kern. Sie laufen auf dem PC.
- Gebaut wird mit CMake: nativ auf dem PC für die Tests, mit dem Yocto-SDK für das Board. Ein Rezept in `meta-bbb` kommt erst in Schritt 7.
- Programme während der Entwicklung per `scp` nach `/data` kopieren. Dort überleben sie den Wechsel zwischen A und B. Änderungen am Image kommen per SWUpdate aufs Board.
- Mitschnitte aus Wireshark sind Testdaten. Was in Schritt 1 aufgezeichnet wird, prüft später die eigenen Parser.
- Jeder Schritt beginnt mit **Was**, **Ziel**, **Am Ende** und **Warum an dieser Stelle**, endet mit „Prüfen“ und hat Lernfragen. Wie im SWUpdate-Plan: erst weitergehen, wenn die Prüfung klappt, und die Lernfragen schriftlich in eigenen Worten beantworten.
- Nach jedem Schritt das Ergebnis in `docs/aes67.md` übernehmen (siehe letzter Abschnitt).
- Gelesen wird schrittweise. Jeder Schritt nennt unter „Lesen“ nur, was du dafür brauchst. Die AES67-Norm selbst ist für AES-Mitglieder frei, sonst kostenpflichtig. Als Einstieg reicht der frei verfügbare „AES67 Practical Guide“ von RAVENNA (ALC NetworX). Die RFCs sind frei.

## Schritt 0: Arbeitsumgebung

- **Was:** `ptp4l` und `phc2sys` als Dienste mit Konfigurationsdatei starten. Ein Yocto-SDK bauen und das erste eigene Programm damit für das Board übersetzen.
- **Ziel:** Nach dem Einschalten läuft PTP ohne Handarbeit. Eigener Code kommt in unter einer Minute vom PC aufs Board.
- **Am Ende:** Nach einem Kaltstart ist das Board ohne Login im Zustand `SLAVE`, und `CLOCK_REALTIME` folgt der PTP-Uhr. Ein Programm aus dem SDK läuft auf dem Board, sein Test läuft auf dem PC.
- **Warum an dieser Stelle:** Jeder spätere Schritt braucht beides. Fehler in Toolchain oder PTP sollen nicht mit Fehlern im eigenen Code zusammenfallen.

Lesen:
- `man ptp4l` (Abschnitt zur Konfigurationsdatei) und `man phc2sys` (Optionen `-s`, `-c`, `-w`, `-O`). Die Beispiele in `configs/` im Quellcode von linuxptp, vor allem `default.cfg`.
- `man pmc`: damit fragst du den laufenden `ptp4l` ab.
- Yocto-Dokumentation, „Application Development and the Extensible SDK (eSDK)“: Teil zum Standard-SDK, also bauen, installieren und mit CMake verwenden.

Aufgaben:
1. Was heute auf der Kommandozeile steht (`-s`, `--priority1=255`), in eine Konfigurationsdatei übernehmen. Dazu `time_stamping hardware`. Die Namen der Optionen in `man ptp4l` nachsehen, `slaveOnly` heißt in linuxptp 4 auch `clientOnly`.
2. Das Rezept `linuxptp` aus `meta-oe` bringt nur systemd-Units mit, das Image nutzt sysvinit. In `meta-bbb` Init-Skripte für `ptp4l` und `phc2sys` und die Konfigurationsdatei ins Image bringen. Vorher abwägen: eigenes Rezept oder `linuxptp_%.bbappend`? Als Muster für das Init-Skript eignet sich `auto-update.bb` aus `meta-bbb-swupdate` (`update-rc.d`).
3. `phc2sys -s eth0 -c CLOCK_REALTIME -w` als Dienst. Danach `date` ansehen. Der AVIO meldet die Zeitskala ARB statt PTP (Meldung „foreign master not using PTP timescale“). Notieren, welche Uhrzeit das Board dadurch bekommt.
4. SDK bauen: `bitbake bbb-image -c populate_sdk`. Das Installationsskript aus `tmp/deploy/sdk/` ausführen und `environment-setup-*` laden. Prüfen, dass `cmake` und der Compiler aus dem SDK kommen (`which`).
5. Grundgerüst unter `aes67/` mit CMake anlegen: eine Bibliothek `aes67-core` mit einer ersten Funktion, ein Programm, ein Test. Erst nativ bauen und testen, dann mit dem SDK für das Board. Per `scp` übertragen und starten. Mit `file` vergleichen, was auf beiden Seiten entstanden ist.
6. Optional: `gdbserver` ist über `tools-debug` schon im Image. Einmal vom PC aus auf dem Board debuggen.

Prüfen: Nach einem Kaltstart zeigt `pmc -u -b 0 'GET PORT_DATA_SET'` `portState SLAVE`, ohne dass du etwas startest. Das Programm läuft auf dem Board, der Test auf dem PC ist grün.

Lernfragen:
1. Welche Uhren gibt es auf dem Board (PHC `/dev/ptp0`, `CLOCK_REALTIME`, `CLOCK_TAI`, `CLOCK_MONOTONIC`), und wer stellt welche?
2. Was unterscheidet die Zeitskalen PTP (TAI) und ARB? Was heißt es für `CLOCK_REALTIME`, wenn der Grandmaster ARB meldet?
3. Was steckt im SDK, und warum muss es zum Image passen?

## Schritt 1: Verkehr analysieren

- **Was:** Auf dem AVIO einen AES67-Strom einrichten, den Verkehr per Port Mirroring mitschneiden und in Wireshark auseinandernehmen.
- **Ziel:** Jedes Feld, das der eigene Code später liest oder schreibt, einmal im echten Verkehr gesehen haben.
- **Am Ende:** Kurze Mitschnitte (pcapng) mit PTP, SAP und RTP liegen unter `aes67/tests/data/`. Dazu eine Tabelle der beobachteten Werte: Adressen, Ports, Payload-Typ, Abstand der Pakete, Intervall der Ankündigungen, DSCP.
- **Warum an dieser Stelle:** Erst verstehen, dann programmieren. Die Mitschnitte sind gleichzeitig die Testdaten für Schritt 2 und 3.

Lesen:
- AES67 Practical Guide: Überblick, Synchronisation, Transport, Discovery.
- Audinate-Dokumentation zum AES67-Modus von Dante: welche Ströme Dante sendet und annimmt (Multicast-Adressbereich, Abtastrate, Paketzeit, Kanäle).
- RFC 3550, Abschnitt 5.1 (RTP-Kopf).
- Administrationshandbuch des SG250: „Port and VLAN Mirroring“.

Aufgaben:
1. Im Dante Controller auf dem AVIO einen AES67-Multicast-Strom anlegen. Den Adressbereich aus der AES67-Konfiguration notieren.
2. Port Mirroring am SG250 einrichten: der Port des AVIO als Quelle, der Port des PCs als Ziel. Wireshark am PC starten.
3. PTP ansehen: Announce (`priority1`, `clockClass`, `timeSource`, das Flag für die Zeitskala), Sync und Follow_Up (one-step oder two-step?), Delay_Req und Delay_Resp. Domäne, Intervalle und DSCP notieren.
4. SAP ansehen: Zieladresse und Port, Abstand zwischen zwei Ankündigungen. Das SDP vollständig als Textdatei ablegen, besonders `c=`, `m=`, `a=rtpmap`, `a=ptime`, `a=ts-refclk` und `a=mediaclk`.
5. RTP ansehen: Für den Port „Decode As“ RTP wählen. Payload-Typ, Abstand der Pakete, Größe der Nutzlast und DSCP notieren. Die Zeitstempel zweier aufeinanderfolgender Pakete vergleichen.
6. In Wireshark unter Telephony → RTP die Stream-Analyse ansehen (Jitter, Verluste).
7. Kurze Mitschnitte (je unter 10 s) unter `aes67/tests/data/` ablegen.

Prüfen: Du kannst für ein RTP-Paket aus dem Mitschnitt sagen, wie viele Samples es enthält, wie sie angeordnet sind und welchen Zeitstempel das nächste Paket hat. Das SDP des AVIO liegt als Textdatei vor.

Lernfragen:
1. Wie hängen `a=ptime`, Abtastrate und Samples pro Paket zusammen? Wie groß ist die Nutzlast bei zwei Kanälen L24 und 1 ms?
2. Was sagen `a=ts-refclk` und `a=mediaclk:direct=` aus (RFC 7273)? Woran erkennt ein Empfänger, dass er dieselbe Uhr wie der Sender verwendet?
3. Warum Multicast? Was würde IGMP Snooping im Switch ändern, und warum braucht es dann einen Querier?

## Schritt 2: SAP und SDP

- **Was:** Das erste eigene Programm `sap-list`. Es lauscht auf SAP, zerlegt das SDP und listet die Ströme auf.
- **Ziel:** Ein kleiner, abgeschlossener Einstieg in Kern und Plattformschicht. Der Parser ist reine Textverarbeitung und gut zu testen.
- **Am Ende:** `sap-list` zeigt auf dem Board den Strom des AVIO mit Adresse, Port, Format, Kanälen, `ptime`, Grandmaster und Offset aus `mediaclk`. Wird der Strom gelöscht oder läuft er ab, verschwindet er aus der Liste.
- **Warum an dieser Stelle:** Ohne SDP weiß ein Empfänger nicht, wo und in welchem Format der Strom kommt.

Lesen:
- RFC 2974 (SAP): Paketformat und die Regeln für das Ablaufen von Ankündigungen.
- RFC 8866 (SDP): Abschnitt 5, die einzelnen Felder.
- RFC 7273: Abschnitte zu `ts-refclk` und `mediaclk`.
- RFC 3190: Abschnitt zu L24 (Name im `rtpmap`).

Aufgaben:
1. Kern: SAP-Kopf zerlegen. Dazu gehören Version, Ankündigung oder Löschung, Message ID Hash, Quelladresse und der optionale Payload-Typ `application/sdp`.
2. Kern: SDP in eine Struktur zerlegen. Hier sind `std::string` und Speicheranforderungen erlaubt, das ist nicht der Paketpfad.
3. Tests mit dem SDP aus Schritt 1 und mit fehlerhaften Eingaben: fehlende Felder, unbekannte Attribute, abgeschnittene Pakete.
4. Plattform: UDP-Socket auf Port 9875, der Multicast-Gruppe beitreten (`IP_ADD_MEMBERSHIP`), `SO_REUSEADDR`.
5. Eine Liste der Ströme führen, die Einträge ablaufen lässt, nach den Regeln aus RFC 2974.
6. Im Dante Controller den Strom löschen und neu anlegen und beobachten, was `sap-list` zeigt.

Prüfen: Die Tests auf dem PC sind grün. `sap-list` zeigt den Strom des AVIO auf dem Board spätestens nach einem Ankündigungsintervall.

Lernfragen:
1. Warum gilt eine SAP-Ankündigung nur eine begrenzte Zeit? Woran erkennt ein Empfänger einen geänderten Strom (Message ID Hash, Version in `o=`)?
2. Welche Teile des SDP braucht ein AES67-Empfänger zwingend, welche darf er ignorieren?
3. Warum gehört das Zerlegen in den Kern und das Empfangen in die Plattformschicht?

## Schritt 3: RTP empfangen

- **Was:** Das Programm `rtp-rx`. Es abonniert den Strom aus dem SDP, wandelt L24 um, schreibt eine WAV-Datei und zählt Verluste und Jitter.
- **Ziel:** Audio kommt vollständig im eigenen Programm an, noch ohne Zeitbezug.
- **Am Ende:** Eine WAV-Datei vom Board klingt am PC wie das Signal, das in den AVIO geht. Die Statistik zeigt im normalen Betrieb keine Verluste.
- **Warum an dieser Stelle:** Zeitbezug und Wiedergabe setzen sauber empfangene Pakete voraus.

Lesen:
- RFC 3550: Abschnitt 5.1 (Kopf), Anhang A.1 (Sequenznummern prüfen) und A.8 (Jitter berechnen).
- RFC 3190: Abschnitt 4 (Aufbau von L24).
- Aufbau einer WAV-Datei (RIFF mit den Chunks `fmt ` und `data`).

Aufgaben:
1. Kern: RTP-Kopf ohne Kopie zerlegen, als Sicht auf den Empfangspuffer. Version, Payload-Typ, Sequenznummer, Zeitstempel und SSRC auslesen, CSRC und Erweiterungen überspringen.
2. Kern: L24 (big endian, Kanäle verschachtelt) in `int32_t` wandeln. Tests mit Paketen aus dem Mitschnitt.
3. Kern: Sequenznummern prüfen (Verlust, doppelt, Reihenfolge, Überlauf bei 65535). Jitter nach RFC 3550, Anhang A.8.
4. Plattform: Gruppe und Port aus dem SDP übernehmen (Kern aus Schritt 2). Die Empfangszeit jedes Pakets mit `SO_TIMESTAMPNS` mitnehmen, sie wird in Schritt 4 gebraucht.
5. WAV schreiben: 24 Bit, little endian, die Größen im Kopf am Ende nachtragen. Ziel ist `/tmp` (RAM, etwa 290 kB pro Sekunde bei zwei Kanälen).
6. Vom PC über USB einen Ton in den AVIO spielen, auf dem Board aufnehmen, die Datei zum PC holen und anhören oder in Audacity ansehen.
7. Mit `top` die CPU-Last ansehen. Prüfen, ob Verluste auftreten, während parallel per `scp` Dateien übertragen werden.

Prüfen: Die WAV-Datei klingt richtig und hat die richtige Länge. Über 5 Minuten zeigt die Statistik keine Verluste.

Lernfragen:
1. Die Sequenznummer reicht, um Verluste zu erkennen. Wofür braucht es dann den Zeitstempel?
2. Was misst der Jitter nach RFC 3550? Warum sagt er bei AES67 nur wenig über die Qualität aus?
3. Wo kann ein Paket auf dem Weg ins Programm verloren gehen (Switch, Netzwerkkarte, Socket-Puffer), und woran erkennst du jeweils, wo? Hinweis: `/proc/net/snmp`, `RcvbufErrors`.

## Schritt 4: Zeitbezug

- **Was:** Den RTP-Zeitstempel der PTP-Zeit zuordnen. Messen, wie viel Zeit zwischen dem Zeitpunkt eines Samples und der Ankunft des Pakets am Board vergeht.
- **Ziel:** Den Kern von AES67 verstehen: Alle Geräte leiten den Sample-Takt aus derselben PTP-Zeit ab. Ein RTP-Zeitstempel steht damit für einen absoluten Zeitpunkt.
- **Am Ende:** `rtp-rx` gibt jede Sekunde Minimum, Mittelwert und Maximum des Paketalters aus. Die Werte sind positiv und laufen über 10 Minuten nicht weg.
- **Warum an dieser Stelle:** Ohne diese Zuordnung gibt es kein Senden, das der AVIO annimmt (Schritt 5), und kein Abspielen zum richtigen Zeitpunkt (Schritt 6).

Lesen:
- RFC 7273: Abschnitt zu `mediaclk:direct`.
- AES67 Practical Guide: Media Clock und RTP-Zeitstempel.
- Kernel-Dokumentation `Documentation/driver-api/ptp.rst`. Als Beispiel, wie ein Programm die PHC direkt liest (`clock_gettime` mit einer dynamischen Uhr), `tools/testing/selftests/ptp/testptp.c`.
- Kernel-Dokumentation `Documentation/networking/timestamping.rst`: `SO_TIMESTAMPNS` und `SO_TIMESTAMPING`.

Aufgaben:
1. Kern: Rechnung zwischen PTP-Zeit und RTP-Zeitstempel, in beide Richtungen, mit Überlauf bei 2³². Zeitstempel = (PTP-Zeit in Samples + Offset aus `mediaclk`) mod 2³². Tests mit festen Zahlen.
2. Die PTP-Zeit im Programm auf zwei Wegen lesen und vergleichen: direkt von der PHC über `/dev/ptp0` und über `CLOCK_REALTIME`, die `phc2sys` nachführt. Den Versatz zwischen beiden messen und mit dem vergleichen, was du in Schritt 0 zu ARB notiert hast.
3. `ethtool -T eth0` zeigt, welche Pakete die CPTS mit Hardware-Zeitstempeln versieht. Prüfen, ob RTP dazugehört. Wenn nicht, die Software-Zeitstempel (`SO_TIMESTAMPNS`) gegen `CLOCK_REALTIME` verwenden.
4. Paketalter = Empfangszeit − Zeitpunkt des ersten Samples im Paket. Einmal pro Sekunde ausgeben.
5. Last erzeugen (`scp`, Bauen auf dem Board, `stress`, falls vorhanden) und beobachten, wie sich das Paketalter verändert.

Prüfen: Das Paketalter ist positiv und stabil. Über 10 Minuten läuft es nicht weg. Das ist der Beweis, dass Board und AVIO am selben Takt hängen.

Lernfragen:
1. Sender und Empfänger haben eigene Quarze. Warum driftet das Paketalter trotzdem nicht?
2. Was unterscheidet Software- und Hardware-Zeitstempel, und welche Größenordnung hat der Unterschied hier?
3. Warum ist ein negatives Paketalter ein sicheres Zeichen für einen Fehler in der Rechnung oder bei der Uhr?

## Schritt 5: Senden

- **Was:** Das Programm `rtp-tx`. Es erzeugt einen Sinuston, schickt ihn als AES67-Strom und kündigt ihn per SAP an.
- **Ziel:** Das Board wird zum vollwertigen AES67-Sender, den der AVIO annimmt.
- **Am Ende:** Im Dante Controller erscheint der Strom des Boards und lässt sich auf den AVIO legen. Am PC ist der Ton über USB mehrere Minuten ohne Knacken zu hören.
- **Warum an dieser Stelle:** Senden braucht die Zeitrechnung aus Schritt 4, nur in die andere Richtung. Es braucht keine Audio-Hardware am Board und kommt deshalb vor der Wiedergabe.

Lesen:
- RFC 2974: wie oft angekündigt wird, wie gelöscht wird.
- Audinate-Dokumentation: Anforderungen an AES67-Ströme, die Dante empfängt.
- `man 2 clock_nanosleep` (`TIMER_ABSTIME`).
- AES67 Practical Guide: DSCP-Werte für Medien und PTP (vergleiche die Tabelle zum Switch in Abschnitt 13 der Anleitung).

Aufgaben:
1. Kern: SDP erzeugen, mit denselben Feldern wie beim AVIO. `ts-refclk` enthält die ID des Grandmasters. Dazu das SAP-Paket bauen. Testen, indem du das eigene SDP mit dem Parser aus Schritt 2 liest.
2. Kern: RTP-Paket bauen, L24 aus dem Sinus. Der Zeitstempel kommt aus der PTP-Zeit des ersten Samples.
3. Plattform: im 1-ms-Takt senden, mit `clock_nanosleep(…, TIMER_ABSTIME)` auf `CLOCK_REALTIME`. DSCP über `IP_TOS` setzen, Multicast-TTL setzen.
4. Plattform: die ID des Grandmasters vom laufenden `ptp4l` holen (wie `pmc`, über dessen Unix-Socket) und an den Kern geben.
5. SAP regelmäßig ankündigen, beim Beenden eine Löschung schicken (Signal-Handler).
6. Im Dante Controller den Strom abonnieren und die Latenz-Einstellung des AVIO beachten.
7. Messen, wie genau gesendet wird: Abweichung der tatsächlichen Sendezeit vom Soll mitschreiben, als Histogramm, mit und ohne Last.

Prüfen: Der Ton läuft 10 Minuten ohne Aussetzer. Nach dem Beenden verschwindet der Strom aus dem Dante Controller.

Lernfragen:
1. Wie früh oder spät darf ein Paket beim AVIO ankommen, damit er es noch abspielt? Welche Rolle spielt die eingestellte Latenz?
2. Woher kommt die Streuung der Sendezeit auf dem Board? Der Kernel hat `CONFIG_PREEMPT=y`, aber kein PREEMPT_RT. Wann würde sich ein RT-Kernel lohnen?
3. Warum muss die ID des Grandmasters im SDP stimmen, und was passiert bei einem Wechsel des Grandmasters?

## Schritt 6: Wiedergabe über USB-Audio

- **Was:** Den empfangenen Strom über einen USB-Audio-Adapter zum richtigen PTP-Zeitpunkt abspielen.
- **Ziel:** Ein vollständiger Empfänger. Dabei begegnest du zum ersten Mal zwei Taktdomänen.
- **Am Ende:** Der Ton kommt aus dem Adapter und läuft eine Stunde ohne Aussetzer. Die Verzögerung gegenüber dem Sender ist fest eingestellt.
- **Warum an dieser Stelle:** Zuletzt, weil zusätzliche Hardware, ein Kernel-Treiber und das schwierigste Problem dazukommen: der Takt des Adapters läuft nicht mit PTP.

Lesen:
- ALSA, PCM-Schnittstelle von `alsa-lib`: `snd_pcm_open`, Hardware- und Software-Parameter, Period und Buffer, `snd_pcm_delay`.
- Dokumentation von libsamplerate: Wandlung mit veränderlichem Verhältnis (`src_set_ratio`).

Aufgaben:
1. Der Kernel hat derzeit `# CONFIG_SND_USB_AUDIO is not set`. Ein Fragment wie `cpts.cfg` in `meta-bbb/recipes-kernel/linux/files/` anlegen. `alsa-utils` und `alsa-lib` ins Image aufnehmen. Danach ein neues SDK bauen, damit die ALSA-Header darin sind.
2. Den Adapter prüfen: `aplay -l`, dann die WAV-Datei aus Schritt 3 mit `aplay` abspielen.
3. Kern: Abspielpuffer als Ringpuffer mit fester Größe, ohne Speicheranforderung. Plattform: Ausgabe über ALSA.
4. Startzeitpunkt: Das erste Sample soll zum Zeitpunkt „RTP-Zeit + feste Latenz“ am Ausgang sein. `snd_pcm_delay` einrechnen.
5. Drift beobachten: Den Füllstand des Puffers 30 Minuten lang mitschreiben und das Ergebnis erklären.
6. Drift ausgleichen: Aus dem Füllstand ein Verhältnis regeln und damit die Abtastrate wandeln, mit libsamplerate oder einer eigenen linearen Interpolation im Kern.
7. Optional, wenn ein Oszilloskop oder ein Stereo-Eingang da ist: die Verzögerung zwischen dem Ausgang des AVIO und dem Adapter messen.

Prüfen: Eine Stunde ohne Aussetzer. Der Füllstand bleibt im Sollbereich.

Lernfragen:
1. Der Strom hängt genau am PTP-Takt. Warum läuft der Puffer ohne Ausgleich trotzdem voll oder leer?
2. Welche Lösungen gibt es: Audio-Takt per PLL an PTP koppeln, Abtastrate in Software wandeln, Samples einfügen oder weglassen? Was davon geht mit einem USB-Adapter, was später auf dem STM32 mit eigenem I2S-Takt?
3. Wie viel Verzögerung bringt jede Station auf dem Weg: Netz, eigener Puffer, ALSA, USB?

## Schritt 7: Aufräumen und veröffentlichen

- **Was:** Den Stack in ein eigenes Repository auslagern, als Rezept ins Image bringen, Empfänger und Sender als Dienste starten, Repository und Anleitung vorzeigbar machen.
- **Ziel:** Ein frisch beschriebenes Board empfängt und sendet nach dem Einschalten ohne Handarbeit. Das Ergebnis eignet sich als Portfolio-Stück.
- **Am Ende:** Der Stack hat ein eigenes Repository, das Rezept holt ihn per Git. Die Lücken zu AES67 sind geklärt, die Pflichtteile umgesetzt. Ein Update per SWUpdate bringt den Stack aufs Board. README, Lizenz und Anleitung sind fertig.
- **Warum an dieser Stelle:** Erst wenn klar ist, was der Stack können muss, lohnen sich Rezept, Dienst und Konfiguration.

Lesen:
- Dokumentation von `git filter-repo`: Option `--subdirectory-filter`.
- „AES67 Practical Guide“ von RAVENNA: Kodierung, Paketzeiten, Unicast und SIP. Wenn möglich die Norm AES67 selbst.
- Yocto-Dokumentation, Reference Manual: Klasse `cmake`.
- Yocto-Dokumentation, Development Tasks Manual: „Writing a New Recipe“, Abschnitt zum Holen aus Git.

Aufgaben:
1. Den Stack in ein eigenes Repository auslagern, mit seiner Geschichte (`git filter-repo --subdirectory-filter aes67`). Gründe: Das Rezept holt ihn per Git, und später bindet ihn ein Zephyr-Modul ein, ohne die Yocto-Teile mitzuziehen. In diesem Repository bleiben die Yocto-Layer, die Anleitung und das Laborbuch.
2. Abgleich mit AES67: Anhand des „AES67 Practical Guide“ klären, welche der fehlenden Teile Pflicht und welche optional sind: L16, Unicast mit SIP, Paketzeiten außer 1 ms, Abtastraten außer 48 kHz, RTCP, Erkennung jenseits von SAP. Die Liste mit dem Stand der Prüfung steht in `aes67/docs/aes67-konformitaet.md`, die Kurzfassung im Handbuch, Kapitel 1.
3. Vor dem Umsetzen entscheiden, ob `rtp-play` als Dienst die Statistik nach RFC 3550 (Verlust, Jitter) und den Umgang mit SSRC-Wechseln von `rtp-rx` übernimmt, oder ob `rtp-rx` ein Werkzeug zur Diagnose bleibt. Danach die Pflichtteile umsetzen, vermutlich zuerst L16 und Unicast.
4. Rezept in `meta-bbb` mit `inherit cmake`, Init-Skript und Konfigurationsdatei (welcher Strom, welche Latenz).
5. Image bauen und per SWUpdate einspielen.
6. README, Lizenz, `docs/aes67.md` fertigstellen. Entscheiden, was öffentlich auf GitHub kommt.

Prüfen: Nach einem Kaltstart mit dem neuen Image empfängt und sendet das Board, ohne dass du dich anmeldest.

Lernfragen:
1. Was gehört ins Rezept, was ins Repository des Stacks?
2. Welche Teile des Kerns hängen doch noch an Linux? Das ist die Liste für den Umzug nach Zephyr.

## Ausblick: Zephyr auf dem STM32

Ein eigener Plan, wenn Schritt 7 fertig ist. Der Stack kommt dort als Zephyr-Modul aus seinem eigenen Repository. Vorab zu klären:
- Board: ein STM32 mit Ethernet-MAC und PTP-Zeitstempeln, das Zephyr gut unterstützt.
- PTP: Zephyr bringt gPTP und einen PTP-Stack nach IEEE 1588 mit. Prüfen, ob er das AES67-Profil abdeckt (Domäne, Intervalle, UDP über IPv4).
- Audio: Codec über I2S/SAI. Der Takt dafür kann an PTP gekoppelt werden, anders als beim USB-Adapter.
- Updates: MCUboot statt SWUpdate, mit denselben Ideen (A/B, Rückfall, Signatur).

## Übernahme in die Anleitung

Nach jedem Schritt einen Abschnitt in `docs/aes67.md` ergänzen. Stil wie in `docs/anleitung.md`: kurze Sätze, Befehle in Codeblöcken, gemessene Werte und Stolperstellen festhalten. Was nur dem Lernen dient (Lernfragen, Fehlversuche ohne Erkenntnis), bleibt hier.

| Schritt | Abschnitt in `docs/aes67.md` |
| --- | --- |
| 0 | 1. Arbeitsumgebung |
| 1 | 2. Verkehr analysieren |
| 2 | 3. SAP und SDP |
| 3 | 4. RTP empfangen |
| 4 | 5. Zeitbezug |
| 5 | 6. Senden |
| 6 | 7. Wiedergabe über USB-Audio |
| 7 | 8. Aufräumen und veröffentlichen |
