# Anforderungen

Verdichtete Fassung des Auftrags vom 19.12.2026. Die Nummern entsprechen den Kapiteln. Der Stand jeder einzelnen Funktion steht in [FEATURE_MATRIX.md](FEATURE_MATRIX.md), Offenes in [REMAINING_WORK.md](REMAINING_WORK.md).

Status: **umgesetzt** heißt Code vorhanden und angeschlossen. Gerätetests fehlen überall.

## Grundregeln
| Nr. | Anforderung | Status |
|---|---|---|
| 1 | Bestehendes Projekt weiterführen, nichts zerstören | umgesetzt, Sicherung als Git-Tag und Bundle |
| 2 | Ski-System mit cad, firmware, maps, audio erhalten | umgesetzt, Ordner unverändert |
| 4 | Keine Attrappen, keine erfundenen Werte, ehrliche Fehlermeldungen | umgesetzt |
| 5 | Kostenlose Apple-ID, ein Target, keine Extension, keine Entitlements | umgesetzt, Installation offen |
| 6 | Swift, SwiftUI, SwiftData, ab iOS 17, iPhone und iPad | umgesetzt |
| 22, 23 | Lokale Daten, offline zuerst | umgesetzt, zusammengefasste Modelle siehe ARCHITECTURE.md |
| 24 | Berechtigungen erst bei Nutzung, Datenschutzübersicht | umgesetzt |
| 25, 26 | XcodeGen, GitHub Actions, unsignierte IPA, Prüfungen | umgesetzt |
| 35 | Ausschlüsse (siehe unten) | eingehalten |

## Oberfläche und Assistent
| Nr. | Anforderung | Status |
|---|---|---|
| 7 | Zwölf Sub-Apps mit Übersicht, Schnellaktionen, Zahlen, Leer- und Fehlerzuständen, fünf Bereiche | umgesetzt |
| 8 | Sechs Designmodi, dynamische Schrift, Haptik, weniger Bewegung, iPad | umgesetzt, Kontrast automatisch geprüft |
| 9.1, 9.2 | Deutsche Stimme, ein Ton-Verwalter, Musik absenken | umgesetzt |
| 9.3, 9.4 | Sprachbefehle und Antworten aus eigenen Daten | umgesetzt mit festen Regeln, kein Sprachmodell |
| 9.5, 9.6 | Autopilot mit Protokoll, Kontextprofile | umgesetzt, läuft nur bei geöffneter App oder aktiver Aufzeichnung |
| 10 | Home mit Tagesüberblick, anpassbaren Karten und Suche | umgesetzt |

## Sub-Apps
| Nr. | Anforderung | Status |
|---|---|---|
| 11 | Alpine: GPS, Bewegung, Sensoren, Technik, MSI, Ansagen, Abfahrten, Ghost, Karten | umgesetzt, Technikwerte brauchen die Hardware |
| 12 | Athlete: Kamera, Sprung, Volleyball, Ghost Runner, Plan, Kraft, Pushscroll, Archiv | umgesetzt |
| 13 | Audio: Messlabor, Hörmonitor, Stimme, Übersetzung, Warteschlange, Musik, Archiv | umgesetzt, Übersetzung ab iOS 18 |
| 14 | Academy: Hausaufgaben, Vorleser, Scanner, PDF, Rhetorik, Karten, Stundenplan, Noten | umgesetzt |
| 15 | Finance: Buchungen, CSV, Vermögen, Ziele, Märkte, Lernportfolio, Deals | umgesetzt, Aktien ohne Live-Kurse |
| 16 | Explore: Wecker 300 m, Offline-Karte, 3D, Kompass, Radar, HUD, Sensoren, AR | umgesetzt |
| 17 | Life: Produkte, Mahlzeiten, Garderobe, Pflege, Haltung, Planer, Routinen, Balance | umgesetzt |
| 18 | Shield: Browser, Tresor, Bewegungsalarm, Datenschutz, Backup, Kontakte | umgesetzt |
| 19 | Cognitive: acht Übungen und Kurztraining | umgesetzt |
| 20 | Legal: Vertragsscan, Terms Guard, Fristen, Pflichten, Gespräche, Glossar | umgesetzt |
| 21 | Operations: Ideen, Claude Bridge, Projekte, Ansagen | umgesetzt |

## Prüfung und Lieferung
| Nr. | Anforderung | Status |
|---|---|---|
| 27 | Arbeitsbranch, sinnvolle Commits, Prüfung auf private Daten | umgesetzt |
| 28, 29 | Fehler im Build beheben, IPA mit Prüfsumme in `dist/` | siehe BUILD_STATUS.md |
| 30 | Unit-, Integrations- und Bedienungstests | siehe TEST_REPORT.md |
| 31 | Gerätetests | **offen**, DEVICE_TEST_CHECKLIST.md |

## Ausschlüsse
Nicht gebaut und nicht zu bauen: Survival-Funktionen, Schlaftracker, Kinokamera, Stream Deck, PC-Fernsteuerung und Remote-Shell, heimliche Aufnahmen, systemweiter VPN-Blocker, fremde App-Sperren, automatische Zahlungen oder Vertragsannahme, kostenpflichtige Dienste, Extensions, erfundenes LiDAR, Wärmebild oder Coaching, riskante Geschwindigkeitswettbewerbe, medizinische Diagnosen, Versprechen zu Gesundheit oder Intelligenz.

Die im Auftrag genannte Ersparnis von 5.310 € ist eine ungeprüfte Schätzung und steht deshalb nicht in der App.
