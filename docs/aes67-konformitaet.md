# AES67: Anforderungen und Stand des Stacks

Was AES67 von Sendern und Empfängern verlangt und was der Stack davon kann. Diese Datei wird nach jeder Änderung am Stack nachgezogen.

Stand: 31.12.2026

Zeichen: ✅ erfüllt und getestet, ⚠️ im Code vorhanden, aber nicht oder nur teilweise getestet, ❌ fehlt.

## Quellen

Die Norm selbst (AES67-2018, inzwischen AES67-2023) ist kostenpflichtig und lag nicht vor. Die Anforderungen stammen aus Quellen, die sie wörtlich zitieren oder nahe an ihr bleiben:

- [NAB] Andreas Hildebrand, „AES67 – The Audio-over-IP Interoperability Standard“, NAB 2014, zur Fassung AES67-2013: <https://ravenna-network.com/wp-content/uploads/2020/02/AES67_Presentation_NAB_2014_-_Session_Paper_-_Hildebrand.pdf>
- [AIMS] AIMS, „AES67 / SMPTE ST 2110 Commonalities and Constraints“, April 2019, zitiert AES67 wörtlich: <https://aimsalliance.org/wp-content/uploads/2019/04/AES67-SMPTE-ST-2110-Commonalities-and-Constraints-Updated-April-2019.pdf>
- [RPG] RAVENNA, „AES67 Practical Guide“: <https://ravenna-network.com/wp-content/uploads/2020/02/AES67-Practical-Guide-1.pdf>
- [2110] SMPTE ST 2110-30:2017, verweist für die Audioteile auf AES67: <https://pub.smpte.org/doc/st2110-30/20170918-pub/st2110-30-2017.pdf>
- [W] Wikipedia, Artikel „AES67“, nur wo nichts Besseres zu finden war.

Wörtlich geprüft sind die Aussagen zu L16/L24, 48 kHz, Puffer, IGMPv2, DiffServ, RTCP, Unicast und SIP sowie zum PTP Default Profile. Die übrigen Stellen stützen sich auf die Zusammenfassung einer Recherche und sind entsprechend markiert.

## Pflicht

| Anforderung | Sender | Empfänger | Stand | Beleg |
| --- | --- | --- | --- | --- |
| Abtastrate 48 kHz | muss | muss | ✅ | [NAB], [2110] 6.1 |
| Kodierung bei 48 kHz | L16 oder L24 | L16 **und** L24 | ✅ Sender L16 und L24 (`-e`), Empfänger beide | [NAB]: „receivers must support both L16 and L24“ |
| 1 bis 8 Kanäle pro Strom | mindestens ein Strom mit bis zu 8 | 1 bis 8 annehmen | ✅ 8 Kanäle mit `rtp-rx` und `rtp-play -c` getestet | [NAB] |
| Paketzeit 1 ms | muss | muss | ✅ | [NAB], [W] |
| Nutzlast höchstens 1440 Byte, keine Fragmentierung | muss | – | ✅ `rtp-tx` lehnt größere Pakete ab | [NAB], [AIMS] (1460 bei [W]) |
| Empfangspuffer mindestens 3 Paketzeiten | – | muss | ✅ `rtp-play` puffert die eingestellte Latenz, Standard 10 ms | [NAB] |
| Sendejitter unter 17 Paketzeiten | muss | – | ✅ 0,1 bis 0,6 ms beim Treiber | nur [W] |
| Beliebiger Offset in `a=mediaclk:direct` | darf wählen | muss jeden annehmen | ✅ Offsets 0x12345678, 0x87654321, 4000000000 getestet | [AIMS], [NAB] |
| RTP/AVP über UDP über IPv4 | muss | muss | ✅ | [NAB] |
| IGMPv2 | muss | muss | ✅ über den Kernel | [NAB]: „all devices must support IGMPv2“ |
| DiffServ | muss | muss | ✅ RTP mit DSCP 34, PTP mit 46 | [NAB]: „devices shall implement the DiffServ method“ |
| PTP nach IEEE 1588-2008, Default Profile; Betrieb nur als Slave erlaubt | muss | muss | ✅ über `ptp4l` | [NAB], [AIMS] |
| SDP (RFC 4566) mit `rtpmap`, `ptime`, `ts-refclk`, `mediaclk` | muss | muss | ✅ | [NAB]; Stufe der einzelnen Attribute ungeprüft |
| Multicast **und** Unicast | muss | muss | ❌ nur Multicast | [AIMS]: „require support of unicast and multicast streaming“, [RPG] |
| SIP für Unicast, auch ohne Server | muss | muss | ❌ | [NAB]: „required to support server-less operation“, [AIMS] |
| RTCP tolerieren | muss | muss | ✅ RTCP auf Port+1 stört nicht, der Stack öffnet ihn nicht | [AIMS] |

## Empfohlen

| Empfehlung | Stand | Beleg |
| --- | --- | --- |
| Paketzeiten 125 µs, 250 µs, 333 µs, 4 ms | ⚠️ Sender alle (`-t`). Empfang mit `rtp-rx` bis 250 µs getestet; `rtp-play` sauber bei 1 ms und 4 ms, bei 250 und 333 µs nicht (siehe Grenzen) | [NAB], [W] |
| `a=maxptime`, wenn mehrere Paketzeiten möglich sind | ❌ | [NAB] |
| 44,1 kHz (dann L16 Pflicht) | ❌ | [NAB] |
| 96 kHz (dann L24 Pflicht) | ⚠️ Sender (`-R 96000`) und `rtp-rx` getestet; `rtp-play` nicht, der UCA202 kann nur bis 48 kHz | [NAB] |
| RTCP senden (Berichte nach RFC 3550, Abschnitt 6) | ❌ | [AIMS]: „Both senders and receivers should transmit RTCP“; [NAB]: „recommended, but not required“ |
| AES67 Media Profile für PTP (Annex A) | Sache von `ptp4l` und dem Grandmaster | [NAB], [AIMS] |
| DSCP-Werte EF 46 für PTP, AF41 34 für RTP | ✅ | [NAB], [RPG] |
| Empfangspuffer mindestens 20 Paketzeiten oder 20 ms | ✅ über `-l` einstellbar | [NAB] |
| Keine Verbindung zu Sendern aus einer anderen PTP-Domäne | ❌ nicht geprüft | [AIMS] |

## Nicht verlangt

- Erkennung von Strömen: AES67 nennt SAP, mDNS und andere nur informativ. Der Stack nutzt SAP. [NAB], [RPG]
- Redundanz. [AIMS]
- IPv6. [NAB]

## Prüfungen

31.12.2026, `rtp-tx` und Empfänger auf demselben BBB über Multicast-Loopback (`rtp-tx -L`), Sender mit FIFO 60, `rtp-rx` mit FIFO 55, `rtp-play` mit FIFO 70.

`rtp-rx`, je 5 s:

| Strom | Pakete | Verloren | Alter der Pakete (Mittel) |
| --- | --- | --- | --- |
| L16, 2 Kanäle, 1 ms | 5000 | 0 | 1,07 ms |
| L24, 8 Kanäle, 1 ms | 5001 | 0 | 1,09 ms |
| L16, 8 Kanäle, 1 ms | 5000 | 0 | 1,10 ms |
| L24, Offset 0x12345678 | 5002 | 0 | 1,06 ms |
| L16, Offset 4000000000 | 5002 | 0 | 1,07 ms |
| L24, 2 Kanäle, 250 µs | 20 008 | 0 | 0,31 ms |
| L16, 2 Kanäle, 333 µs | 15 003 | 0 | 0,39 ms |
| L24, 2 Kanäle, 4 ms | 1250 | 0 | 4,08 ms |
| L24, 4 Kanäle, 96 kHz, 1 ms | 5001 | 0 | 1,09 ms |
| L24, 8 Kanäle, 125 µs | Sender fällt zurück (siehe Grenzen) | | |

`rtp-play`, je 20 bis 30 s:

| Strom | Latenz | Ergebnis |
| --- | --- | --- |
| L16, 2 Kanäle, 1 ms | 10 ms | 0 verspätet, 0 Stille, 0 Underruns |
| L24, 8 Kanäle, 1 ms, Kanäle 7/8 (`-c 6`) | 10 ms | 0 verspätet, 0 Stille, 0 Underruns |
| L16, 8 Kanäle, 1 ms, Offset 0x87654321, Kanäle 4/5 | 10 ms | 0 verspätet, 0 Stille, 0 Underruns |
| L16, 2 Kanäle, 4 ms | 20 ms | 0 verspätet, 0 Stille |
| L16, 2 Kanäle, 4 ms | 12 ms | 1486 von 5003 Paketen teilweise verspätet |
| L24, 2 Kanäle, 333 µs | 10 ms | 264 verspätet, 9 Resyncs |
| L24, 2 oder 8 Kanäle, 250 µs | 10 ms | Underruns und Stille |

Wechsel der Quelle (RFC 3550, 8.2; keine Anforderung von AES67, aber nötig für einen Dienst), `rtp-play` mit 10 ms Latenz und `rtp-rx` parallel, je 30 s. Ein zweiter Sender B sendet 6 s lang auf dieselbe Adresse, danach startet Sender A neu und bekommt eine neue SSRC:

| Fall | `rtp-play` | `rtp-rx` |
| --- | --- | --- |
| Neustart von A, ohne B | Wechsel nach 1062 ms Stille, 0 verspätet, 0 Underruns, kein Resync | Wechsel nach 1058 ms, 0 verloren |
| B gleichzeitig mit A, nur `rtp-play` | alle 5999 Pakete von B abgewiesen, 19 Pakete teilweise verspätet | – |
| B gleichzeitig mit A, beide Empfänger | B abgewiesen; 1152 verspätet, 2 Underruns | B abgewiesen; 8202 Pakete im Socket verworfen |

Die Störungen mit B kommen von der Last: Zwei Sender und zwei Empfänger teilen sich einen Kern. Im Betrieb ist ein zweiter Sender ein anderes Gerät.

## Grenzen auf dem BBB

- **Latenz und Paketzeit.** Ein Paket ist bei der Ankunft schon so alt wie seine Paketzeit, dazu kommen 7 ms im ALSA- und USB-Puffer des UCA202. Die Latenz von `rtp-play` muss deshalb größer sein als Paketzeit + 7 ms, mit etwas Reserve. Bei 4 ms reichen 12 ms nicht, 20 ms schon.
- **Paketrate.** Allein schafft `rtp-tx` 8000 Pakete pro Sekunde (125 µs, 8 Kanäle, auch bei 96 kHz). Laufen Sender und Empfänger auf demselben Kern, reicht die CPU bei `rtp-rx` bis 4000 Pakete pro Sekunde (250 µs), bei `rtp-play` nur bei 1 ms sauber. Wie viel `rtp-play` allein schafft, ist offen: Dafür fehlt ein fremder Sender mit kurzer Paketzeit.
- **Sinusgenerator.** Bis zum 31.12.2026 rechnete `SineSource` für jedes Sample eine 64-Bit-Modulo-Operation (auf dem Cortex-A8 ein Bibliotheksaufruf) und `sin()` in double. Bei 125 µs mit 8 Kanälen reichte die Zeit dafür nicht. Jetzt liegen die Werte in einer Tabelle (rate/ggT(rate, f) Einträge, 600 bei 440 Hz), und `fill()` rechnet die Modulo-Operation einmal pro Paket.

## Offen und ungeprüft

- Die Parameter des Media Profile (Domäne, Intervalle) widersprechen sich in den Quellen. Prüfen gegen Annex A, falls die Norm einmal vorliegt.
- Was AES67-2023 gegenüber 2018 ändert. Gefunden wurde nur, dass es vor allem Klarstellungen und ein neues PICS-Formular sind.
- Welche Paketzeiten der AVIO im AES67-Modus anbietet und ob er Unicast kann.
- Konformität erklärt man mit dem PICS-Formular aus AES67, Annex G. Ausgefüllt ist es noch nicht.

## Pflege

Nach jeder Änderung am Stack, die eine Zeile betrifft: Stand und Datum oben ändern, Testergebnisse unter „Prüfungen“ ergänzen. Die Tabelle im Handbuch (Kapitel 1, „Was fehlt oder ungeprüft ist“) verweist hierher und gibt nur eine Kurzfassung.
