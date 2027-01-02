#import "../vorlage.typ": *

= Software-Architektur <kap-architektur>

Der eigene Code liegt im Repository `polenta-aes67`, im Labor als Submodul unter `aes67/`, und umfasst etwa 6600 Zeilen C++17 mit Headern, davon rund 2100 im Kern, 1000 in der Plattformschicht, 1900 in den Programmen und 1600 in den Tests. Dieses Kapitel beschreibt, wie er gegliedert ist und welchen Regeln er folgt. Die Abläufe der Programme beschreibt das nächste Kapitel.

== Drei Schichten

#figure(
  block(width: 100%)[
    #set text(size: 8.5pt)
    #let kasten(body, fill: white, stroke: 0.6pt + luma(120)) = block(width: 100%, height: 100%,
      fill: fill, stroke: stroke, inset: 4pt, radius: 2pt, align(center + horizon, body))
    #grid(
      columns: (1fr,) * 5,
      rows: (5mm, 11mm, 5mm, 12mm, 5mm, 12mm, 5mm, 9mm),
      gutter: 3pt,
      grid.cell(colspan: 5, align(left, text(weight: "bold")[Programme (`apps/`)])),
      kasten(fill: hell(farbe.rtp))[`rtp-rx`], kasten(fill: hell(farbe.rtp))[`rtp-tx`],
      kasten(fill: hell(farbe.rtp))[`rtp-play`], kasten(fill: hell(farbe.rtp))[`sap-list`],
      kasten(fill: hell(farbe.rtp))[`clock-info`],
      grid.cell(colspan: 5, align(left, text(weight: "bold")[Plattform Linux (`platform/linux/`): dünn, nur Betriebssystem])),
      kasten(fill: hell(farbe.sap))[`udp` \ #klein[Multicast, Zeitstempel]],
      kasten(fill: hell(farbe.sap))[`phc`, `clock` \ #klein[Uhren, Steps]],
      kasten(fill: hell(farbe.sap))[`pmc` \ #klein[Abfrage von `ptp4l`]],
      kasten(fill: hell(farbe.sap))[`stream_source` \ #klein[SDP aus SAP oder Datei]],
      kasten(fill: hell(farbe.sap))[`alsa` \ #klein[Ausgabe, eigene Bibliothek]],
      grid.cell(colspan: 5, align(left, text(weight: "bold")[Kern (`core/`): portabel, ohne Betriebssystem])),
      kasten(fill: hell(farbe.usb))[`sdp`, `sap`, \ `sap_directory`],
      kasten(fill: hell(farbe.usb))[`rtp`, `rtp_stats`, \ `ssrc_filter`],
      kasten(fill: hell(farbe.usb))[`rtp_time`, \ `ptp_mgmt`],
      kasten(fill: hell(farbe.usb))[`playout`, \ `resampler`],
      kasten(fill: hell(farbe.usb))[`pcm`, `l24`, \ `sine`, `wav`],
      grid.cell(colspan: 5, align(left, text(weight: "bold")[Betriebssystem und Dienste])),
      grid.cell(colspan: 5, kasten[Linux: Sockets, `/dev/ptp0`, ALSA, Uhren #h(1em)·#h(1em) `ptp4l` über einen Unix-Socket]),
    )
  ],
  kind: image,
  caption: [Die drei Schichten. Programme nutzen Kern und Plattform. Die Plattform kennt den Kern (für Typen wie `PtpTime`), der Kern kennt keine der beiden.],
) <abb-schichten>

- *Kern* (`core/`, CMake-Ziel `aes67-core`): Protokolle, Zeitrechnung, Audio. Er bekommt Bytes und Zeitstempel und liefert Ergebnisse. Er öffnet keinen Socket, liest keine Uhr und gibt nichts aus. Damit soll er unverändert unter Zephyr laufen.
- *Plattform* (`platform/linux/`, Ziele `aes67-linux` und `aes67-alsa`): alles, was Linux braucht, so dünn wie möglich. ALSA steckt in einer eigenen Bibliothek, damit nur Abspieler an `libasound` hängen.
- *Programme* (`apps/`): je ein Programm pro Schritt des Plans. Sie verbinden Kern und Plattform, lesen Optionen und geben Statistik aus.

== Regeln für den Kern

#figure(
  table(
    columns: (1fr, 1.1fr),
    table.header[Regel][Wie sie durchgesetzt wird],
    [C++17, keine Header des Betriebssystems.], [Nur Header der Standardbibliothek. Eine Suche über `core/` findet nichts anderes.],
    [Keine Ausnahmen, kein RTTI.], [`-fno-exceptions -fno-rtti` für `aes67-core` in `core/CMakeLists.txt`. Ein `throw` oder `dynamic_cast` bricht den Build ab.],
    [Keine Speicheranforderung im Paketpfad.], [Die Module des Paketpfads (`rtp`, `rtp_stats`, `ssrc_filter`, `rtp_time`, `pcm`, `l24`, `playout`, `resampler`) nutzen nur feste Puffer. `sine` legt seine Tabelle einmal im Konstruktor an, danach nicht mehr. SDP, SAP und `ptp_mgmt` nutzen `std::string` und `std::vector` beim Parsen, das läuft selten und nicht pro Paket.],
    [Puffer und Zeitstempel hinein, Ergebnisse heraus.], [Schnittstellen nehmen `const uint8_t*` und Länge oder fertige Zeiten. Die Plattform liefert beides.],
    [Warnungen ernst nehmen.], [`-Wall -Wextra -Wpedantic` für alles. In der CI bricht jede Warnung den Build ab, mit GCC, Clang und dem Cross-Compiler für ARM.],
  ),
  caption: [Regeln für den Kern (`PLAN-aes67.md`, Spielregeln).],
)

== Die Module

#figure(
  table(
    columns: (auto, 1fr, auto),
    table.header[Modul][Aufgabe][Zeilen],
    table.cell(colspan: 3, text(weight: "bold")[Kern]),
    [`sdp`], [SDP lesen (`parse_sdp()` in eine Struktur `Sdp`) und schreiben (`format_sdp()`).], [520],
    [`sap`], [SAP-Pakete lesen und bauen, Hash der Nachricht.], [170],
    [`sap_directory`], [Verzeichnis der angekündigten Ströme: neu, geändert, aufgefrischt, gelöscht, abgelaufen.], [185],
    [`rtp`], [RTP-Kopf lesen (`parse_rtp()`) und schreiben (`write_rtp_header()`).], [125],
    [`rtp_stats`], [Statistik nach RFC 3550, Anhang A.1 und A.8: Verluste, Vertauschungen, Duplikate, Jitter.], [215],
    [`ssrc_filter`], [Bei einer Quelle (SSRC) bleiben, eine andere erst nach 500 ms Stille annehmen.], [85],
    [`rtp_time`], [PTP-Zeit, Samples und RTP-Zeitstempel ineinander umrechnen, Paketalter.], [110],
    [`ptp_mgmt`], [Management-Nachricht von PTP bauen und die Antwort `PARENT_DATA_SET` lesen.], [180],
    [`playout`], [Abspielpuffer: Samples nach Zeitstempel ablegen, fortlaufend lesen.], [205],
    [`resampler`], [Kubischer Resampler und PI-Regler für die Drift.], [175],
    [`pcm`], [Formate L16 und L24: Namen lesen, Samples auf eine gemeinsame 24-Bit-Skala bringen und zurück, auf 16 Bit kürzen mit TPDF-Dither (`Dither16`).], [145],
    [`l24`, `sine`, `wav`], [L24 in Bytes und zurück (von `pcm` genutzt); Sinus aus einer Tabelle für den Sender; Kopf einer WAV-Datei.], [215],
    table.cell(colspan: 3, text(weight: "bold")[Plattform]),
    [`udp`], [Multicast empfangen (mit Zeitstempel und Verlustzähler) und senden (mit DSCP, Priorität, Sendezeitstempel).], [340],
    [`phc`, `clock`], [PHC öffnen, lesen, Versatz zur Systemuhr messen; Uhren lesen.], [190],
    [`pmc`], [Abfrage von `ptp4l` über dessen Unix-Socket.], [135],
    [`stream_source`], [SDP aus einer Datei oder aus SAP holen.], [105],
    [`alsa`], [Ausgabe über ALSA: öffnen, schreiben, Verzögerung, Wiederherstellung.], [240],
  ),
  caption: [Die Module mit Header und Quelltext, Zeilen gerundet.],
)

Welches Programm welche Module nutzt:

#figure(
  table(
    columns: (auto,) + (1fr,) * 5,
    align: (left, center, center, center, center, center),
    table.header[Modul][`rtp-rx`][`rtp-tx`][`rtp-play`][`sap-list`][`clock-info`],
    [`sdp`], [✓], [✓], [✓], [], [],
    [`sap`, `sap_directory`], [über `stream_source`], [`sap`], [über `stream_source`], [✓], [],
    [`rtp`], [✓], [✓], [✓], [], [],
    [`rtp_stats`, `ssrc_filter`], [✓], [], [✓], [], [],
    [`rtp_time`], [✓], [✓], [✓], [], [✓],
    [`ptp_mgmt`], [], [✓], [], [], [],
    [`playout`, `resampler`], [], [], [✓], [], [],
    [`pcm`], [✓], [✓], [✓], [], [],
    [`l24`], [✓], [über `pcm`], [über `pcm`], [], [],
    [`sine`], [], [✓], [], [], [],
    [`wav`], [✓], [], [], [], [],
    [`udp`], [✓], [✓], [✓], [✓], [],
    [`phc`, `clock`], [✓], [✓], [✓], [`clock`], [✓],
    [`pmc`], [], [✓], [], [], [],
    [`stream_source`], [✓], [], [✓], [], [],
    [`alsa`], [], [], [✓], [], [],
  ),
  caption: [Welches Programm welche Module nutzt.],
)

== Wiederkehrende Muster

=== Puffer hinein, Ergebnis heraus

Der Kern nimmt Bytes und gibt eine Struktur zurück. Beim RTP-Kopf sieht das so aus:

```cpp
// core/include/aes67/rtp.hpp
struct RtpPacket {
    uint8_t version = 0;
    bool marker = false;
    uint8_t payload_type = 0;
    uint16_t sequence = 0;
    uint32_t timestamp = 0;
    uint32_t ssrc = 0;
    const uint8_t* payload = nullptr;  // zeigt in den Puffer des Aufrufers
    std::size_t payload_size = 0;
};
RtpError parse_rtp(const uint8_t* data, std::size_t len, RtpPacket& out);
```

`payload` zeigt in den Puffer, den das Programm vom Socket bekommen hat. Nichts wird kopiert. SAP macht es genauso mit `std::string_view`. Das Ergebnis gilt deshalb nur, solange der Puffer lebt.

=== Fehler als Wert

Es gibt keine Ausnahmen. Der Kern gibt eine `enum class` zurück (`RtpError`, `SapError`, `SdpError`, `MgmtError`), dazu je ein `to_string()` für die Ausgabe. Die Plattform gibt `bool` zurück und schreibt den Grund in einen `std::string& error`, meist mit `strerror()` oder `snd_strerror()`. Die Programme entscheiden, ob sie abbrechen, zählen oder weitermachen.

=== Zeit als `PtpTime`

Zeitpunkte stehen in `PtpTime`: Sekunden und Nanosekunden, wie in einem PTP-Zeitstempel. `to_ns()` und `from_ns()` rechnen in Nanosekunden seit der Epoche um, das reicht bis ins Jahr 2554. Abstände sind `int64_t` in Nanosekunden. Die Umrechnungen in Samples runden fest: `samples_since_epoch()` ab, `sample_time()` auf, sodass beide zueinander passen. Die Tests prüfen das an festen Zahlen, zwischen zwei Samples und am Überlauf bei 2#super[32].

=== Fester Speicher

Wo es auf Zeit ankommt, ist der Speicher fest. `PlayoutBuffer` bekommt seinen Speicher vom Aufrufer, `PlayoutStorage<8192, 2>` legt ihn statisch an. Der Resampler hat ein festes Feld für vier Frames zu acht Kanälen, `RtpStats` merkt sich die letzten 64 Pakete in einem Bitfeld. Auf dem Mikrocontroller wird das zur Pflicht: Dort soll der Speicherbedarf schon beim Übersetzen feststehen.

=== Zustand in Klassen, Rechnung in Funktionen

Was einen Zustand hat, ist eine Klasse: `RtpStats`, `SsrcFilter`, `SapDirectory`, `PlayoutBuffer`, `Resampler`, `DriftController`. Reine Umrechnungen sind freie Funktionen: `rtp_timestamp()`, `decode_samples()`, `parse_sdp()`. Eine Ausnahme mit gutem Grund ist `Dither16`: Der Zufallsgenerator hat einen Zustand, deshalb ist er eine kleine Klasse, die der Aufrufer besitzt. Das hält die Klassen klein und die Funktionen leicht testbar.

== Tests

Die Tests laufen nur auf dem PC (`ctest --preset native`), neun Programme mit zusammen 73 Testfunktionen. Es gibt kein Framework: `tests/check.hpp` bringt `CHECK`, `CHECK_EQ` und `CHECK_STR`, jedes Testprogramm gibt am Ende zurück, ob etwas fehlschlug.

#figure(
  table(
    columns: (auto, 1fr),
    table.header[Programm][Was es prüft],
    [`test-sdp`], [Das SDP des AVIO, Pflichtfelder, Brüche bei `ptime`, Vorrang der Medienebene, fehlerhafte und abgeschnittene Texte; `format_sdp()` erzeugt das SDP des AVIO bis auf `keywds` und übersteht einen Rundlauf.],
    [`test-sap`], [Pakete aus dem Mitschnitt, Fehler im Kopf, Lebenslauf eines Eintrags im Verzeichnis bis zur Frist, Bauen und wieder Lesen, Hash.],
    [`test-rtp`], [Pakete aus dem Mitschnitt, Varianten des Kopfs, L24, WAV-Kopf, Statistik bei Verlust, Überlauf, Sprung im Zeitstempel und Jitter, Sinus: Tabelle und `fill()` liefern dieselben Werte wie `at()` und weichen um höchstens 1 von der Formel ab, bei 48 und 96 kHz.],
    [`test-pcm`], [Namen der Formate, L16 auf die 24-Bit-Skala, Dither: höchstens 1 LSB Fehler, im Mittel ohne Versatz, ändert nur einen Teil der Samples; Begrenzung an den Rändern; L24 bleibt unverändert.],
    [`test-ssrc_filter`], [Erste Quelle, zweite Quelle wird abgewiesen, solange die erste sendet, Wechsel genau nach der Frist, abgewiesene Pakete verlängern die Frist nicht, Uhr läuft rückwärts.],
    [`test-rtp_time`], [Epoche, 1 ms = 48 Samples, Rundung, Überlauf bei 2#super[32], Versatz, Paketalter, Rückrechnung.],
    [`test-ptp_mgmt`], [Anfrage an `ptp4l` und Antwort `PARENT_DATA_SET`, auch fehlerhafte.],
    [`test-playout`], [Reihenfolge, Lücke als Stille, verspätete und zu frühe Pakete, Überlauf, Springen der Leseposition, Kapazität.],
    [`test-resampler`], [Verhältnis 1 als reine Verzögerung, Zahl der Eingangsframes, Fehler bei 1 bis 15 kHz, Einschwingen des Reglers.],
  ),
  caption: [Die Testprogramme in `aes67/tests/`.],
)

*Mitschnitte als Testdaten.* Was Wireshark in Schritt 1 aufgezeichnet hat, prüft die Parser: `ptp-sap.pcapng` (PTP und SAP, 72 s), `rtp-flow2-2s.pcapng` (2000 RTP-Pakete des AVIO) und `avio-flow2.sdp`. Ein kleiner Leser für das Format pcapng (`tests/pcapng.hpp`) holt die UDP-Nutzlasten heraus. So prüfen die Tests den Code gegen echten Verkehr, nicht nur gegen selbst ausgedachte Bytes.

*Fehler durch Tests gefunden.* Zwei Beispiele: Der Abspielpuffer verlor beim Überlauf des Zeitstempels den Anschluss, solange seine Kapazität keine Zweierpotenz war. Und der Test des Resamplers zeigte, dass er bei 10 kHz weit ungenauer ist als erwartet; das ist eine Grenze des Verfahrens, kein Fehler im Code. Beide Male war der Test zuerst da.

*Speicherfehler.* Alle neun Testprogramme laufen bei jedem Push auch mit AddressSanitizer und UndefinedBehaviorSanitizer, bisher ohne Befund (@kap-architektur-ci).

Was die Tests nicht abdecken: die Plattformschicht und die Programme. Die prüfen die Läufe auf dem Board, mit dem AVIO als Gegenstelle.

== CI und Releases <kap-architektur-ci>

Seit dem eigenen Repository baut GitHub Actions den Stack bei jedem Push auf `master` und bei jedem Pull Request (`.github/workflows/ci.yml`):

#figure(
  table(
    columns: (auto, 1fr),
    table.header[Job][Was er prüft],
    [`gcc`], [Preset `native` aus der README, Build und Tests, Warnungen als Fehler (`CMAKE_COMPILE_WARNING_AS_ERROR`).],
    [`clang`], [Dasselbe mit Clang. Zwei Compiler finden mehr als einer.],
    [`gcc-sanitizers`], [Tests mit ASan und UBSan. Die Tests treiben den Kern mit aufgezeichnetem Verkehr, dabei fallen Speicherfehler und undefiniertes Verhalten auf.],
    [`armhf (QEMU)`], [Cross-Build für 32-Bit-ARM in einem Container mit Debian trixie, die Tests laufen unter `qemu-arm` (`CMAKE_CROSSCOMPILING_EMULATOR`). Der BBB ist 32-Bit; Fehler mit 32 Bit breitem `long` oder `size_t` zeigen sich so vor dem Yocto-Build.],
  ),
  caption: [Die Jobs der CI. Ein Lauf dauert unter einer Minute.],
)

Ein Release entsteht aus einem Tag `vX.Y.Z` (`.github/workflows/release.yml`). Der Workflow lässt zuerst die CI laufen, prüft, dass der Tag zur Version in `project()` passt, und veröffentlicht den Abschnitt für diese Version aus `CHANGELOG.md` als Release-Notizen. Die Quell-Archive hängt GitHub selbst an. Das erste Release ist Polenta 0.1.0 vom 01.01.2027, das zweite 0.1.1 vom 02.01.2027 mit der Korrektur der Verluste beim Start.

Zwei Stolpersteine beim Einrichten: Der Token von `gh` braucht das Recht `workflow`, sonst lehnt GitHub jeden Push ab, der eine Datei unter `.github/workflows/` ändert. Und `actions/checkout@v4` lief noch auf Node.js 20, das GitHub abkündigt. Seit Polenta 0.1.1 nutzen die Workflows `@v7` auf Node.js 24; die Änderungen von v5 bis v7 betreffen nur `pull_request_target` und `workflow_run`, die hier nicht vorkommen.

#entscheidung(
  [CI mit vier Jobs, Releases aus Tags, nur Quellen],
  lage: [Der Stack ist öffentlich. Andere sollen sehen, dass er baut, und einen Stand nennen können.],
  optionen: [Keine CI, nur die Tests von Hand; CI nur für den PC; zusätzlich ARM. Releases mit Binärdateien oder nur mit Quellen.],
  wahl: [GCC, Clang, Sanitizer und armhf unter QEMU. Releases aus Tags mit Notizen aus dem Changelog, ohne Binärdateien.],
  beleg: [Die Jobs kosten zusammen unter einer Minute und decken ab, was von Hand am leichtesten untergeht: den zweiten Compiler, die Sanitizer, die 32-Bit-Plattform. Binärdateien aus Debian passen nicht sicher zur glibc im Yocto-Image, und das Rezept baut ohnehin aus den Quellen.],
)

#fragen(
  [Warum öffnet der Kern keine Sockets und liest keine Uhren?],
  [Woran scheitert der Build, wenn jemand im Kern eine Ausnahme wirft?],
  [Was bedeutet es, dass `RtpPacket::payload` in den Puffer des Aufrufers zeigt, und was muss man dabei beachten?],
  [Welche Module fordern Speicher an, und warum ist das bei ihnen vertretbar?],
  [Warum taugen Mitschnitte aus Wireshark als Testdaten besser als selbst gebaute Pakete?],
  [Welche Fehler findet der Job für armhf, die ein Build auf dem PC übersieht?],
)
