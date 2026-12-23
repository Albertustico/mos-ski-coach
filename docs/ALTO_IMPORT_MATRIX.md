# ALTO Importmatrix

Stand: 2026-12-23, Basis `codex/ski-coach-atom` auf 32784a2. Paket P00.

Die Matrix ordnet jede gelieferte Datei und jede Forschungsrunde einem Zweck und einem Arbeitspaket zu. Die Pakete stehen in der Aufgabenwarteschlange des Projekts (P10 Sensorik, P20 Coach und Audio, P30 Oberfläche, P40 Karten, Replay und Video, P50 Speicherung, P60 QA, P70 Branding und Build).

**Bedeutung der Status**

| Status | Bedeutung |
|---|---|
| genutzt | Gültige Quelle für das genannte Paket. Das heißt nicht, dass der Inhalt schon in der App steckt. |
| ersetzt | Eine spätere Runde oder Entscheidung geht vor. Nur noch als Nachweis lesen. |
| teilersetzt | Einzelne Teile sind überholt, der Rest gilt. |
| widersprüchlich | Es gibt eine offene oder hier entschiedene Unstimmigkeit, siehe unten. |
| fehlend | Wird erwähnt, liegt aber nicht vor. |
| Duplikat | Inhaltsgleich mit einer anderen Lieferung. |

**Vorrang:** Auftrag von Moritz vom 2026-12-23, dann `ALTO_FINAL_PROJECT_DECISION.md`, dann der tatsächliche Repo-Stand, dann `SUPERSESSION.md` aus R81–R125 (R120 bevorzugt, Ausnahmen dort), dann ältere Runden.

## 1. Gelieferte Dateien

„Index“ heißt: Die SHA-256 stimmt mit `MASTER_INDEX_R0_R125.json` überein. Alle ZIPs wurden vollständig per CRC geprüft, ohne Fehler.

| Datei | Zweck | Paket | Prüfsumme | Status |
|---|---|---|---|---|
| ALTO_FINAL_PROJECT_DECISION.md | Verbindlicher Name, Icon, Grenzen für Gehäuse | P70, alle | kein Vergleichswert | genutzt |
| ALTO_FINAL_BRAND.zip | Schwarzes Zeichen auf Weiß als PNG und SVG, Wortmarke, Gravur | P30, P70 | kein Vergleichswert | genutzt |
| MASTER_INDEX_R0_R125.json | Prüfsummen von 12 Altarchiven und 44 Runden | P00 | – | genutzt |
| MOS_R81_R125_COMPLETE_MASTER.zip | Runden 81–125, Ersetzungsregeln, R120 | alle | stimmt mit der beiliegenden .sha256 überein | genutzt |
| MOS_R80_COMPLETE_MASTER_PART_01_OF_02.zip | Runden 51–80 ohne R53 | P10–P50 | Index | teilersetzt |
| MOS_R80_COMPLETE_MASTER_PART_02_OF_02.zip | Runde 53 | P10 | Index | genutzt |
| MOS_R50_COMPLETE_MASTER_PART_01_OF_03.zip | Runden 20–25, EngineKit, Integrationsvertrag | P10 | Index | teilersetzt |
| MOS_R50_COMPLETE_MASTER_PART_02_OF_03.zip | Runden 26–49 | P10–P50 | Index | teilersetzt |
| MOS_R50_COMPLETE_MASTER_PART_03_OF_03.zip | Astra-Nachtrag | P00, P20, P30 | Index | genutzt |
| MOS_CLAUDE_COMPLETE_MASTER_PART_01_OF_03.zip | R0–R18: große Dateien, Atlas, Karten | P30, P40 | Index | genutzt |
| MOS_CLAUDE_COMPLETE_MASTER_PART_02_OF_03.zip | R0–R18: Referenzbilder, DEM-Proben | P30, P40 | Index | genutzt |
| MOS_CLAUDE_COMPLETE_MASTER_PART_03_OF_03.zip | R0–R18: Forschung, Sprachmatrix, Tests | P10–P40 | Index | genutzt |
| MOS_AUDIO_P0_100_CLIPS.zip | 100 Sprachclips mit Manifest | P20 | Index | genutzt |
| MOS_AUDIO_P1_200_CLIPS.zip | 200 Sprachclips mit Manifest | P20 | Index | genutzt |
| MOS_AUDIO_P2_300_CLIPS.zip | 300 Sprachclips mit Manifest | P20 | Index | genutzt |
| MOS_AUDIO_SFX_120_EFFECTS.zip | 120 Soundeffekte mit Manifest | P20 | Index | genutzt |
| MAL_ARC_R126_DATA_LAB_AND_BRAND.zip | 500.000 synthetische Läufe, Register realer Datensätze, altes Branding | P10, P60 | kein Vergleichswert | teilersetzt (Branding) |

Nur auf dem PC gefunden, nicht Teil des Master-Index:

| Datei | Zweck | Paket | Status |
|---|---|---|---|
| MOS_R15_4_ANNOTATED_BOARDS.zip | Annotierte Referenztafeln | P30 | Duplikat, bytegleich in R50 Teil 3 |
| MOS_SKI_COACH_GESAMTPAKET.zip | Runden 1–6 und ältere Repo-Dokumente | P00 | Duplikat, bytegleich in R50 Teil 3 |
| MOS_AUDIO_COMPLETE_MP3.zip | Unzerschnittene Quellen der P2-Sprachblöcke und SFX | P20 | ersetzt, alle 120 SFX bytegleich im SFX-Paket |
| MOS_AUDIO_EXPORT_PACKAGE.zip | Produktionsprotokoll und Downloadliste | P20 | ersetzt durch die Clip-Manifeste. Skripte nicht ausführen |
| MOS_PREMIUM_SOUND_EFFECT_PROMPTS.zip | Prompts für Soundeffekte | P20 | ersetzt, es werden keine neuen Klänge erzeugt |

## 2. Audio, tatsächlich geprüft

- 600 von 600 Sprachclips und 120 von 120 Effekten stimmen mit der SHA-256 im jeweiligen Manifest überein. Alle 600 IDs sind eindeutig.
- Keine der 600 IDs und keiner der 600 Texte kommt in `ios/Mos/Resources/Voice/english.json` vor. Der Import ergänzt also die 971 Texte und 150 Aufnahmen im Repo und ersetzt nichts.
- 11 Clips tragen im Manifest eine Markierung zum Anhören (P0 3, P1 1, P2 7). Bis zur Hörprobe nicht automatisch abspielen.
- 5 Effekte erreichen laut Manifest mindestens 0 dBFS. Vor der Wiedergabe den Pegel absenken, die Dateien selbst unverändert lassen.
- `ios.yml` prüft fest auf 150 Clips und 971 Texte. Wenn P20 die neuen Clips einbindet, muss P00 diese Prüfung im selben Zug anpassen.

## 3. Runden 0–18 (MOS_CLAUDE_COMPLETE_MASTER)

| Ordner | Inhalt | Paket | Status |
|---|---|---|---|
| 01_RESEARCH | Spezifikationen R1–R15 | P10, P20, P30 | teilersetzt durch R20–R120 |
| 02_VOICE_MATRIX | 4.000 Textvorschläge, Composer R10 | P20 | genutzt als Textquelle, keine neuen Aufnahmen |
| 03_SWIFT_MODULES | FreeSpeechComposer_Pro, ProCarvingPhysics | P10, P20 | teilersetzt durch R78 und R120 |
| 04_FIRMWARE | FirmwareKalmanPro.hpp | keins | nicht verwendet, Firmware ist eingefroren |
| 05_DATA | Lernpfad mit 20 Stufen, Quellwerte R13 | P20 | genutzt |
| 06_TESTS | Logs und Fixtures R1–R18 | P10, P60 | genutzt als Nachweis |
| 07 und 08_AUDIO_PRODUCTION | Produktionslisten R8 und R9 | P20 | ersetzt durch R11 und die Clip-Manifeste |
| 09_AUDIO_PRODUCTION_R11 | Produktionsliste der gelieferten Blöcke | P20 | genutzt. P3_OPTIONAL nicht importieren |
| 10_SOUND_DESIGN_R12 | Regeln für Effekte | P20 | genutzt |
| 11_OFFLINE_INTELLIGENCE_R14 | Offline-Coaching | P20 | teilersetzt durch R61–R69, R112 |
| 12 bis 18, R15 bis R15.6 | Visuelle Referenz, Frame-Atlas, Übergänge | P30 | genutzt, maßgeblich für das Layout |
| 19_R16_PREMIUM_OFFLINE | Offline-Funktionen | P40 | genutzt |
| 20_R16_1_PREMIUM_PARITY | Karten, DEM, Skigebiete | P40 | teilersetzt durch R94, R116, R118 |
| 21_R17_INTEGRATED_VALIDATION | Prüfung des BLE-Formats | P10 | genutzt |
| 22_R18_CLAUDE_HANDOVER | Ältere Aufgabenliste | P00 | ersetzt durch R122–R125 |

R19 ist keine eigene Forschungsrunde. Der Master-Report ordnet ihr nur die vier Audioarchive zu.

## 4. Runden 20–49

| Runde | Thema | Paket | Status |
|---|---|---|---|
| R20 | Architekturabgleich | P00 | ersetzt durch R78 und R120 |
| R21–R23 | Orientierung, Neigungsfilter, Bias und Drift | P10 | genutzt |
| R24 | Zeitbasis beider Schuhe | P10 | ersetzt durch R105 |
| R25 | Paarbildung bei Paketverlust | P10 | genutzt |
| R26 | Schwungereignisse | P10 | ersetzt durch R108 |
| R27, R28 | Merkmalsgrenzen, Replay des Datenwegs | P10 | genutzt |
| R29–R31 | Verlauf, Lernen, Feedbackfrequenz | P20 | teilersetzt durch R61–R67 und R112 |
| R32–R34 | Audiokatalog, Ereignisse, Coach | P20 | teilersetzt durch R98, R111, R112 |
| R35 | Alpine-Design | P30 | ersetzt durch R36, R99, R113 |
| R36–R38 | Diagramme, Schwungdetail, Orientierung | P30 | teilersetzt durch R89, R113, R114 |
| R39–R42 | Karten, Routen, Ghost, Video | P40 | teilersetzt durch R94, R109, R115, R116, R118 |
| R43 | Lebenszyklus der privaten Wiedergabe | P20 | ersetzt durch R111 |
| R44 | Optionale Apple-Watch-Anbindung | keins | zurückgestellt, kein Paket zugeteilt |
| R45 | Zusammenfassung nach der Sitzung | P20 | genutzt |
| R46 | Performance | P50 | teilersetzt durch R76 |
| R47, R48 | Speicherung, Wiederherstellung | P50 | R48 ersetzt durch R117, R47 genutzt |
| R49 | Aufgabenliste und reine Tests | P60 | Liste ersetzt durch R124, Tests genutzt |

## 5. Runden 51–80

| Runde | Thema | Paket | Status |
|---|---|---|---|
| R51 | Bestandsprüfung | P00 | ersetzt durch R81 |
| R52, R53 | Digitaler Zwilling des BLE-Formats, Physiksimulation | P10 | genutzt |
| R54–R57 | Fusionsvergleich, Übergangsmodell, Montagekalibrierung, Signalqualität | P10 | R55 teilersetzt durch R108, sonst genutzt |
| R58 | Koppelnavigation aus Schuh-IMUs | P10 | genutzt als Ausschluss: nicht einbauen |
| R59, R60 | Bestimmbarkeit der Metriken, Prüfprotokoll | P10, P60 | genutzt |
| R61–R65 | Persönlicher Stand, Muster, Fortschritt, Vergleichbarkeit, Auffälligkeiten | P20 | genutzt |
| R66–R69 | Trainingsregeln, Fokus, Audioprüfung, Offline-Dialog | P20 | R67 ersetzt durch R112, sonst genutzt |
| R70 | Virtueller Skitag | P60 | genutzt |
| R71, R72 | 3D-Schuhbild, Replay in Ebenen | P40 | teilersetzt durch R95, R115 |
| R73, R75 | Analyseansicht, reaktive Oberfläche | P30 | teilersetzt durch R113, R114 |
| R74 | Offline-Gelände | P40 | teilersetzt durch R116, R118 |
| R76 | Audiokatalog-Performance | P50 | genutzt |
| R77 | Fehlerinjektion | P10, P60 | genutzt |
| R78 | Swift-Integrationspaket | P10–P50 | ersetzt durch R120 bei R105, R108, R111, R112, R117 |
| R79 | Aufgabenliste | P00 | ersetzt durch R121–R125 |

## 6. Runden 81–126

| Runde | Thema | Paket | Status |
|---|---|---|---|
| R81 | Kanonische Bestandsprüfung | P00 | genutzt |
| R82 | 61 Funktionsverträge | P30, P60 | genutzt |
| R83 | 37 Metrikdefinitionen | P10, P30 | teilersetzt durch R103 |
| R84 | Navigation | P30 | teilersetzt durch R113 |
| R85 | Onboarding | P30 | ersetzt durch R107 |
| R86 | Sitzungsablauf | P30 | ersetzt durch R110 |
| R87 | Übersicht | P30 | teilersetzt durch R103, R106 |
| R88, R89 | Schwungdetail, Diagrammgesten | P30 | teilersetzt durch R113, R114 |
| R90–R92 | Metriken, Verlauf und Ghost, Trainingsziele | P30, P20 | teilersetzt durch R109 |
| R93 | Übungsmodi | P20 | teilersetzt durch R110 |
| R94 | Offline-Karte mit echtem Gelände | P40 | teilersetzt durch R116, R118 |
| R95, R96 | Schuh-Replay, Videotelemetrie | P40 | ersetzt durch R115 (Inspektor, Video, Adapter-API) |
| R97 | Einstellungen und Export | P30, P50 | Exportfreigabe ersetzt durch R119 |
| R98 | Zuordnung aller 720 Audiodateien | P20 | Registry genutzt, Ticketregel ersetzt durch R112 |
| R99 | Helles Designsystem | P30 | genutzt, wo R15 nichts vorgibt |
| R100 | Vertikaler Schnitt | P60 | Startskript ersetzt durch R102 |
| R101 | Sperrliste für Freigaben | P60 | genutzt |
| R102 | Cache-Wrapper für Tests | P60 | genutzt |
| R103 | Fehlerbehebung Schema, Null, Überlauf | P30, P10 | genutzt |
| R104 | BLE-Reihenfolge bei Neuverbindung | P10 | ersetzt durch R107 (kumulativ) |
| R105 | Zeitbasis | P10 | genutzt |
| R106 | Enthaltung je Zweig | P10, P30 | genutzt, setzt auf R103 auf |
| R107 | Onboarding und Umgebungswerte | P10, P30 | genutzt |
| R108 | Schwungerkennung, Dauergrenzen | P10 | genutzt |
| R109 | Herkunft und Vergleiche | P30 | genutzt |
| R110 | Sitzungs- und Übungsschutz | P30, P20 | genutzt |
| R111 | Audio-Lebenszyklus | P20 | genutzt |
| R112 | Planer und Fokuswahl | P20 | genutzt |
| R113, R114 | Navigation, Diagramme, Inspektor | P30 | genutzt, R120 führt beide zusammen |
| R115 | Replay, 3D, Video | P40 | genutzt |
| R116 | Karte und Gelände | P40 | `offline.py` ersetzt durch R118, Gelände genutzt |
| R117 | Wiederherstellung des Journals | P50 | genutzt |
| R118 | Schnellere Höhenabfrage | P40 | genutzt |
| R119 | Exportfreigabe mit Quellstempel | P50, P30 | genutzt |
| R120 | Zusammengeführte Korrekturen | P10–P50 | genutzt, bevorzugter Kandidat |
| R121–R123 | Index, Rollen, Startprompts | P00 | genutzt |
| R124 | Aufgabenliste Q00–Q09 | P00 | in die aktuelle Warteschlange überführt |
| R125 | Master-Übergabe | P00 | genutzt |
| R126 Simulation | 500.000 synthetische Läufe | P10, P60 | genutzt nur für Robustheit, nie als Feldmessung |
| R126 Realdaten | Register mit 20 Quellen, keine Rohdaten enthalten | P60 | genutzt als Verzeichnis. Lizenzen meist ungeklärt |
| R126 Branding | MAL ARC | keins | ersetzt durch ALTO |

## 7. Widersprüche

| Thema | Widerspruch | Regel |
|---|---|---|
| Marke | Ältere Dateien nennen Mo's Ski Coach, MAL ARC und weitere Namen | ALTO-Entscheidung gilt. Bundle-ID `com.mos.skicoach` und interne Namen bleiben |
| Farbwelt | `HANDOVER_TO_CLAUDE.md` beschreibt dunkle Detailansichten, der Auftrag verlangt ein helles Interface | Auftrag gilt, Umsetzung in P30 |
| Bildreferenz | `HANDOVER_OPUS_5_6.md` lässt nur Videos als Soll zu, der Auftrag nennt R15 mit Screenshots und Transkripten | Auftrag gilt |
| Name der Wertung | Eine frühere Vorgabe verlangte „Mo's Ski-Index“, die App zeigte „Ski:IQ“ | „Alto Index“, festgelegt an einer Stelle in `ScoreName.swift`. Vorläufige Wahl der Koordination, Moritz kann sie ändern. Schlüssel wie `msi` bleiben |
| Gravur | R126 verlangt, die Gravur M A L zu behalten, die ALTO-Entscheidung erlaubt ALTO | ALTO-Entscheidung gilt, nur kosmetisch, Freigabe vor Bestellung |
| Abtastrate | Unterlagen nennen 400 Hz. R126 und der Master-Report belegen das nicht als reale Rohdatenrate | Rate aus den Paketen messen, nicht annehmen |
| Push | R122 untersagt Pushes ohne neue Freigabe | Die Projektanweisung erlaubt Pushes auf den Entwicklungsbranch |
| Dateizahl | Der Auftrag spricht von 26 Dateien, der Index nennt 13 ZIPs | Abschnitt 1 führt alle gefundenen Dateien auf |

## 8. Fehlend oder leer

- `Start Prompt für Claude opus 5.6.txt` im Astra-Nachtrag hat 0 Bytes.
- Kein Nachweis für Schneetests, echte Skischuh-Sensoren, AirPods-Wiedergabe oder Laufzeiten auf dem iPhone. Alle Runden weisen das selbst so aus.
- Menschliche Hörprobe der 600 Clips.
- Der Apple-Watch-Teil (R44) hat noch kein Paket.

## 9. Nicht ins öffentliche Repo

Referenzbilder und Frame-Atlas aus R15, alle Dateien mit `PRIVATE` im Namen, die annotierten Tafeln, Videobilder, persönliche Daten sowie Rohdaten fremder Datensätze. Die sechs lokalen, nicht versionierten Ordner (`Opus Handover/`, `audio/carv_voice/`, `dist/`, `maps/elevation_dem/`, `maps/offline_alps/`, `tools/piper/`) bleiben unverändert und unversioniert.
