# Feature-Matrix

84 Funktionen in 12 Sub-Apps. Erzeugt von `tools/feature_matrix.py` aus dem Katalog der App.

Der Umsetzungsstatus ist überall IMPLEMENTED, sofern hier nichts anderes steht. BUILD_VERIFIED und AUTOMATED_TEST_VERIFIED gelten für den Stand in [BUILD_STATUS.md](BUILD_STATUS.md).
Keine Funktion ist DEVICE_VERIFIED: Auf einem echten Gerät wurde noch nichts getestet.
Signaturabhängigkeit: Alle Funktionen laufen ohne besondere Berechtigung. Nur beim Tresor hängt der Schlüssel an der Signatur.

## Alpine

Code: `ios/Mos/Modules/` Alpine.swift, Views/

| ID | Funktion | Beschreibung | Nutzt | Umsetzung | Teststatus | Offline | Hardware | Signatur | Grenzen | Nächster Schritt |
|---|---|---|---|---|---|---|---|---|---|---|
| ski | Ski live | Aufzeichnung mit oder ohne Sensoren | MosBLE, MosFusion, CoreLocation | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | iPhone in der Oberschenkeltasche, für Kantenwinkel zwei Sensoren | keine | Ohne Schuhsensoren nur Schwünge, Rhythmus und geschätzte Schräglage, keine Kantenwinkel | Feldtest auf Schnee, Hardware bauen |
| skiday | Skitag | Karte, Index und Fokus | MosMap, MosCoachCore | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | Sensoren für den MSI | keine | MSI erst mit Sensordaten | Auf dem iPhone prüfen |
| skihistory | Abfahrten | Alle Läufe, Replay und Video | SwiftData, MosVideo | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | nein | keine | Läufe im Handy-Modus ohne Kantenwinkel und MSI | Auf dem iPhone prüfen |
| skicompare | Vergleich | Zwei eigene Abfahrten nebeneinander | MosCore Tracks | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | Sensoren für Technikwerte | keine | Vergleich nur mit eigenen Abfahrten | Auf dem iPhone prüfen |
| skicoach | Coach | Fragen zu deinem Skitag | MosCoachCore | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | Sensoren | keine | Feste Regeln, kein Sprachmodell | Feldtest mit Referenzvideo |
| skicrew | Crew | Werte mit Freunden teilen | Bluetooth, Datei | IMPLEMENTED | BUILD_VERIFIED, DEVICE_TEST_REQUIRED | ja | zweites iPhone | keine | Kein Server, Austausch nur von Hand | Auf dem iPhone prüfen |
| skisetup | Sensoren und Ansagen | Bluetooth, Kalibrierung, Briefings | MosBLE | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | Sensoren | keine | Kalibrierung nur simuliert geprüft | Mit echten Sensoren prüfen |

## Athlete

Code: `ios/Mos/Modules/` Athlete.swift, VideoLab.swift

| ID | Funktion | Beschreibung | Nutzt | Umsetzung | Teststatus | Offline | Hardware | Signatur | Grenzen | Nächster Schritt |
|---|---|---|---|---|---|---|---|---|---|---|
| run | Ghost Runner | Laufen gegen Pace oder früheren Lauf | CoreLocation, AudioHub, MosCore Tracks | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | GPS | keine | GPS ist im Wald und zwischen Häusern ungenau | Lauf aufzeichnen |
| runplan | Laufplan | Flexible Trainingswoche | MosCore Body | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | nein | keine | Plan ist ein Vorschlag, keine Betreuung | Auf dem iPhone prüfen |
| strength | Krafttraining | Sätze, Gewichte, Rekorde | SwiftData | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |
| reps | Pushscroll | Wiederholungen zählen, Zeitguthaben | Vision, Kamera | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | Kamera | keine | Freiwilliges Zeitguthaben, sperrt keine Apps | 20 Liegestütze nachzählen |
| pose | Bewegungskamera | Skelett und Gelenkwinkel live | Vision, Kamera | IMPLEMENTED | BUILD_VERIFIED, DEVICE_TEST_REQUIRED | ja | Kamera | keine | Winkel nur in der Bildebene | Auf dem iPhone prüfen |
| jump | Video-Analyse | Sprung, Volleyball, Vergleich | AVFoundation, Vision | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | Kamera mit 120 oder 240 Bildern | keine | Sprunghöhe aus der Flugzeit, Fehler einige Zentimeter | Mit Maßband vergleichen |
| sportarchive | Sportarchiv | Wochen, Monate, Rekorde | SwiftData, Charts | IMPLEMENTED | BUILD_VERIFIED, DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |

## Audio

Code: `ios/Mos/Modules/` AudioLab.swift, Voice.swift

| ID | Funktion | Beschreibung | Nutzt | Umsetzung | Teststatus | Offline | Hardware | Signatur | Grenzen | Nächster Schritt |
|---|---|---|---|---|---|---|---|---|---|---|
| lab | Audio-Labor | Spektrum, Pegel, Spektrogramm | AVAudioEngine, Accelerate | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | Mikrofon | keine | Pegel in dBFS, kein geeichter Schallpegel | Auf dem iPhone prüfen |
| monitor | Hörmonitor | Mikrofon auf Kopfhörer | AVAudioEngine | IMPLEMENTED | BUILD_VERIFIED, DEVICE_TEST_REQUIRED | ja | Kabelkopfhörer empfohlen | keine | Bluetooth verzögert, kein Hörgerät | Verzögerung messen |
| studio | Stimmenstudio | Eigene Stimme verändern | AVAudioEngine | IMPLEMENTED | BUILD_VERIFIED, DEVICE_TEST_REQUIRED | ja | Mikrofon | keine | Nur eigene Stimme | Auf dem iPhone prüfen |
| memos | Sprachmemos | Aufnehmen, Text, Marken | AVAudioRecorder, Speech | IMPLEMENTED | BUILD_VERIFIED, DEVICE_TEST_REQUIRED | Aufnahme ja, Text je nach Gerät | Mikrofon | keine | Spracherkennung kann über Apple laufen, die App zeigt es an | Auf dem iPhone prüfen |
| translate | Übersetzung | Zweisprachiges Gespräch | Translation (iOS 18), Speech | IMPLEMENTED | BUILD_VERIFIED, DEVICE_TEST_REQUIRED | nach Sprachdownload | Mikrofon | keine | Auf iOS 17 nur eigene Sätze ohne Übersetzer | Auf dem iPhone prüfen |
| music | Musiktraining | Metronom, Stimmgerät, Loop | AVAudioEngine | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | Mikrofon für das Stimmgerät | keine | keine bekannt | Auf dem iPhone prüfen |

## Academy

Code: `ios/Mos/Modules/` Academy.swift, Documents.swift

| ID | Funktion | Beschreibung | Nutzt | Umsetzung | Teststatus | Offline | Hardware | Signatur | Grenzen | Nächster Schritt |
|---|---|---|---|---|---|---|---|---|---|---|
| homework | Hausaufgaben | Heft fotografieren, Aufgaben erkennen | Vision, EventKit, HomeworkParser | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | Kamera | keine | Handschrift wird oft falsch gelesen, jeder Eintrag ist vorher änderbar | Echtes Heft fotografieren |
| timetable | Stundenplan | Mit A- und B-Wochen | SwiftData | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |
| exams | Prüfungen | Termine und Vorbereitung | SwiftData, Mitteilungen | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (App-Test für Speicherung oder Kern), DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |
| grades | Noten | Mit eigener Gewichtung | MosCore School | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | nein | keine | Gewichtung von Hand | Auf dem iPhone prüfen |
| reader | Vorleser | PDF, Text und Foto anhören | AVSpeechSynthesizer, PDFKit | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | nein | keine | Stimme hängt von den geladenen iOS-Stimmen ab | Im Hintergrund und mit AirPods prüfen |
| documents | Dokumente | Scannen, ordnen, durchsuchen | VisionKit, Vision, PDFKit | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (App-Test für Speicherung oder Kern), DEVICE_TEST_REQUIRED | ja | Kamera | keine | keine bekannt | Auf dem iPhone prüfen |
| pdf | PDF-Werkstatt | Seiten ordnen, drehen, markieren | PDFKit | IMPLEMENTED | BUILD_VERIFIED, DEVICE_TEST_REQUIRED | ja | nein | keine | Geschützte PDFs lassen sich nicht ändern | Auf dem iPhone prüfen |
| cards | Vokabeln und Karten | Wiederholung nach Plan | MosCore School | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |
| rhetoric | Rhetorik-Coach | Tempo, Pausen, Füllwörter | Speech, MosCore | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | je nach Gerät | Mikrofon | keine | Füllwörter nur, soweit die Erkennung sie schreibt | Auf dem iPhone prüfen |
| notes | Lernnotizen | Nach Fach geordnet | SwiftData | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (App-Test für Speicherung oder Kern), DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |

## Finance

Code: `ios/Mos/Modules/` Finance.swift

| ID | Funktion | Beschreibung | Nutzt | Umsetzung | Teststatus | Offline | Hardware | Signatur | Grenzen | Nächster Schritt |
|---|---|---|---|---|---|---|---|---|---|---|
| bookings | Buchungen | Ausgaben und Einnahmen | MosCore Finance | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | nein | keine | Keine Verbindung zu Bling oder einer Bank | Auf dem iPhone prüfen |
| import | CSV-Import | Kontoauszug mit Vorschau | MosCore Finance | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | nein | keine | CSV-Spalten werden vorgeschlagen und bestätigt | Echten Export testen |
| report | Übersicht | Monat, Jahr, Budget, Vermögen | Charts | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |
| goals | Sparziele | Fortschritt und Wochenbetrag | MosCore Finance | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |
| accounts | Kontostände | Von Hand gepflegt | SwiftData | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (App-Test für Speicherung oder Kern), DEVICE_TEST_REQUIRED | ja | nein | keine | Von Hand gepflegt | Auf dem iPhone prüfen |
| recurring | Wiederkehrend | Abos und feste Buchungen | MosCore Finance | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |
| markets | Märkte | Krypto, Währungen, eigene Kurse | CoinGecko, Frankfurter | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | letzter Stand | nein | keine | Aktien nur per Hand oder CSV, kein kostenloser Dienst ohne Schlüssel. Kursalarm nur bei geöffneter App | Abfragegrenzen beobachten |
| paper | Lernportfolio | Mit Spielgeld üben | MosCore Finance | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja, mit altem Kurs | nein | keine | Nur Spielgeld | Auf dem iPhone prüfen |
| deals | Deal-Radar | Wünsche, Preise, Wartefrist | SwiftData | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | nein | keine | Preise werden von Hand eingetragen | Auf dem iPhone prüfen |

## Explore

Code: `ios/Mos/Modules/` Explore.swift, Sensors.swift

| ID | Funktion | Beschreibung | Nutzt | Umsetzung | Teststatus | Offline | Hardware | Signatur | Grenzen | Nächster Schritt |
|---|---|---|---|---|---|---|---|---|---|---|
| transit | Haltestellen-Wecker | Alarm etwa 300 m vorher | CoreLocation, MapKit, AudioHub | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja, Suche online | GPS | keine | 300 Meter sind ein Zielwert. GPS kann ausfallen, Wecker nicht als einzige Sicherung nutzen | Echte Busfahrt |
| maps | Offline-Karte | Orte, Tracks und Kartenpakete | MapLibre, PMTiles, MapKit | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | SkiWelt ja, Weltkarte nein | GPS | keine | Österreich-Paket nach dem Laden noch nicht auf einem Gerät geprüft | Paket laden und offline öffnen |
| compass | Navigation | Kompass, Ziel und Rückweg | CoreLocation | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | Magnetometer | keine | Magnete in Hüllen stören | Auf dem iPhone prüfen |
| flights | Flugzeugradar | Öffentliche Flugdaten | OpenSky Network | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | nein | nein | keine | 400 Abfragen am Tag, nicht jedes Flugzeug sendet | Auf dem iPhone prüfen |
| hud | Speed-HUD | Tempo, G-Kraft, Strecke | CoreLocation, CoreMotion | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | GPS | keine | Nicht beim Steuern eines Fahrzeugs | Auf dem iPhone prüfen |
| sensors | Sensorlabor | Alle Bewegungssensoren live | CoreMotion | IMPLEMENTED | BUILD_VERIFIED, DEVICE_TEST_REQUIRED | ja | Bewegungssensoren | keine | Im Simulator keine Werte | Auf dem iPhone prüfen |
| vision | Bildlabor | Aufhellung, Kontur, Verfolgung | CoreImage, Vision | IMPLEMENTED | BUILD_VERIFIED, DEVICE_TEST_REQUIRED | ja | Kamera | keine | Kein Wärmebild | Auf dem iPhone prüfen |
| measure | AR-Messen | Strecken grob abschätzen | ARKit | IMPLEMENTED | BUILD_VERIFIED, DEVICE_TEST_REQUIRED | ja | Kamera | keine | Ohne LiDAR nur Schätzung | Mit Maßband vergleichen |

## Life

Code: `ios/Mos/Modules/` Life.swift

| ID | Funktion | Beschreibung | Nutzt | Umsetzung | Teststatus | Offline | Hardware | Signatur | Grenzen | Nächster Schritt |
|---|---|---|---|---|---|---|---|---|---|---|
| planner | Tagesplaner | Aufgaben in freie Zeit legen | MosCore Planner, EventKit | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |
| tasks | Aufgaben | Mit Priorität und Erinnerung | SwiftData, Mitteilungen | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (App-Test für Speicherung oder Kern), DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |
| routines | Routinen | Checklisten ohne Druck | SwiftData, Mitteilungen | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (App-Test für Speicherung oder Kern), DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |
| products | Produktscanner | Barcode, Zutaten, Allergene | VisionKit, Open Food Facts | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | gespeicherte Produkte | Kamera | keine | Angaben von Freiwilligen, bei Allergien zählt die Packung | Auf dem iPhone prüfen |
| meals | Mahlzeiten | Ideen und eigene Rezepte | SwiftData | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (App-Test für Speicherung oder Kern), DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |
| wardrobe | Garderobe | Kleidung mit Foto | SwiftData | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (App-Test für Speicherung oder Kern), DEVICE_TEST_REQUIRED | ja | Kamera | keine | keine bekannt | Auf dem iPhone prüfen |
| outfits | Outfits | Kombinieren und planen | SwiftData | IMPLEMENTED | BUILD_VERIFIED, DEVICE_TEST_REQUIRED | ja | nein | keine | Vorschläge nach festen Regeln | Auf dem iPhone prüfen |
| care | Pflege | Haut- und Haarroutine | SwiftData | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (App-Test für Speicherung oder Kern), DEVICE_TEST_REQUIRED | ja | nein | keine | Keine medizinische Beratung | Auf dem iPhone prüfen |
| posture | Haltung und Pausen | Kurzer Check, sanfte Übungen | Vision, Mitteilungen | IMPLEMENTED | BUILD_VERIFIED, DEVICE_TEST_REQUIRED | ja | Frontkamera | keine | Grober Hinweis, keine Diagnose | Auf dem iPhone prüfen |
| balance | Balance | Wochenziele und Rückblick | SwiftData | IMPLEMENTED | BUILD_VERIFIED, DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |

## Shield

Code: `ios/Mos/Modules/` Browser.swift, Vault.swift, Shield.swift

| ID | Funktion | Beschreibung | Nutzt | Umsetzung | Teststatus | Offline | Hardware | Signatur | Grenzen | Nächster Schritt |
|---|---|---|---|---|---|---|---|---|---|---|
| browser | Browser | Blockiert Werbung, liest AGB | WebKit, FilterList | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (App-Test für Speicherung oder Kern), DEVICE_TEST_REQUIRED | nein | nein | keine | Blocker wirkt nur hier, YouTube-Werbung nicht sicher | Auf echten Seiten prüfen |
| vault | Tresor | Verschlüsselt, mit Face ID | CryptoKit, Keychain | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (App-Test für Speicherung oder Kern), DEVICE_TEST_REQUIRED | ja | Face ID | Keychain | Schlüssel kann nach Wechsel der Signatur verloren gehen, deshalb Backup | Face ID und neue Signatur prüfen |
| alarm | Bewegungsalarm | Meldet, wenn das iPhone bewegt wird | CoreMotion, AudioHub | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | Bewegungssensoren | keine | Nur mit geöffneter App | Fehlalarme zählen |
| privacy | Datenschutz | Berechtigungen, Quellen, Löschen | iOS-Status | IMPLEMENTED | BUILD_VERIFIED, DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |
| backup | Backup | Verschlüsselt sichern und laden | CryptoKit, PBKDF2 | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (App-Test für Speicherung oder Kern), DEVICE_TEST_REQUIRED | ja | nein | keine | Ohne Passwort nicht lesbar | Nach neuer Signatur laden |
| contacts | Notfallkontakte | Schnell anrufen | tel, sms | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (App-Test für Speicherung oder Kern), DEVICE_TEST_REQUIRED | ja | iPhone zum Telefonieren | keine | Ruft nie von selbst an | Auf dem iPhone prüfen |

## Cognitive

Code: `ios/Mos/Modules/` Cognitive.swift

| ID | Funktion | Beschreibung | Nutzt | Umsetzung | Teststatus | Offline | Hardware | Signatur | Grenzen | Nächster Schritt |
|---|---|---|---|---|---|---|---|---|---|---|
| reaction | Reaktion | Sehen, Hören, Wählen | CACurrentMediaTime | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | nein | keine | Verzögerung von Display und Ton ist enthalten | Auf dem iPhone prüfen |
| aim | Touch-Aim | Ziele treffen, auch bewegte | SwiftUI | IMPLEMENTED | BUILD_VERIFIED, DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |
| memory | Gedächtnis | Zahlen, Muster, Wortpaare | MosCore Cognitive | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |
| attention | Aufmerksamkeit | Symbolsuche und Regelwechsel | MosCore Cognitive | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |
| periphery | Peripherie | Reize am Rand erkennen | SwiftUI | IMPLEMENTED | BUILD_VERIFIED, DEVICE_TEST_REQUIRED | ja | nein | keine | Kein medizinischer Sehtest | Auf dem iPhone prüfen |
| math | Kopfrechnen | Passt sich dir an | MosCore Cognitive | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |
| rhythm | Koordination | Rhythmus mit beiden Händen | AudioHub | IMPLEMENTED | BUILD_VERIFIED, DEVICE_TEST_REQUIRED | ja | nein | keine | Bluetooth verzögert den Ton | Auf dem iPhone prüfen |
| reading | Sprachtraining | Lesetempo und Textverständnis | SwiftData | IMPLEMENTED | BUILD_VERIFIED, DEVICE_TEST_REQUIRED | ja | nein | keine | Drei Texte und 20 Wörter | Weitere Texte ergänzen |
| shorttraining | Kurztraining | Drei Minuten gemischt, Verlauf | Charts | IMPLEMENTED | BUILD_VERIFIED, DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |

## Legal

Code: `ios/Mos/Modules/` Legal.swift

| ID | Funktion | Beschreibung | Nutzt | Umsetzung | Teststatus | Offline | Hardware | Signatur | Grenzen | Nächster Schritt |
|---|---|---|---|---|---|---|---|---|---|---|
| terms | Vertrag prüfen | Klauseln mit Originaltext | MosCore Legal, Vision, PDFKit | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja, Adressen online | Kamera | keine | Feste Regeln, keine Rechtsberatung, liest keine fremden Apps | Echte Verträge prüfen |
| deadlines | Fristen | Kündigung, Garantie, Zahlung | Mitteilungen | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | nein | keine | Fristen gelten erst nach Bestätigung | Auf dem iPhone prüfen |
| duties | Verpflichtungen | Was ein Vertrag verlangt | SwiftData | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (App-Test für Speicherung oder Kern), DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |
| questions | Offene Fragen | Für Eltern oder Beratung | SwiftData | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (App-Test für Speicherung oder Kern), DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |
| talks | Gespräch vorbereiten | Ziele, Einwände, Argumente | SwiftData | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (App-Test für Speicherung oder Kern), DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |
| knowledge | Rechtswissen | Glossar und eigene Quellen | SwiftData | IMPLEMENTED | BUILD_VERIFIED, DEVICE_TEST_REQUIRED | ja | nein | keine | Vereinfachte Orientierung | Glossar jährlich prüfen |

## Operations

Code: `ios/Mos/Modules/` Operations.swift

| ID | Funktion | Beschreibung | Nutzt | Umsetzung | Teststatus | Offline | Hardware | Signatur | Grenzen | Nächster Schritt |
|---|---|---|---|---|---|---|---|---|---|---|
| ideas | Ideen | Einsprechen und einem Projekt zuordnen | Speech, OrderQueue | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | Mikrofon | keine | keine bekannt | Auf dem iPhone prüfen |
| projects | Projekte | Nur echte Rückmeldungen | BridgeClient | IMPLEMENTED | BUILD_VERIFIED, DEVICE_TEST_REQUIRED | letzter Stand | PC | keine | Nur, was der PC meldet | Mit laufender Bridge prüfen |
| bridge | Claude Bridge | Verbindung zum PC im Heimnetz | Network, CryptoKit, Node | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (App-Test für Speicherung oder Kern), DEVICE_TEST_REQUIRED | Warteschlange | PC im Heimnetz | keine | Kein Abgleich im Hintergrund garantiert | Mit iPhone und PC koppeln |

## Home

Code: `ios/Mos/Modules/` Home.swift, Jarvis.swift

| ID | Funktion | Beschreibung | Nutzt | Umsetzung | Teststatus | Offline | Hardware | Signatur | Grenzen | Nächster Schritt |
|---|---|---|---|---|---|---|---|---|---|---|
| settings | Einstellungen | Design, Stimme, Speicher | SwiftUI | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (App-Test für Speicherung oder Kern), DEVICE_TEST_REQUIRED | ja | nein | keine | keine bekannt | Auf dem iPhone prüfen |
| jarvis | JARVIS | Befehle, Stimme, Verlauf | MosCore Intents, Speech | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | Befehle ja, Sprache je nach Gerät | Mikrofon | keine | Feste Befehle, kein freies Sprachmodell | Mit AirPods prüfen |
| automation | Autopilot | Regeln und Protokoll | MosCore Automation | IMPLEMENTED | AUTOMATED_TEST_VERIFIED (Rechenkern), Oberfläche DEVICE_TEST_REQUIRED | ja | nein | keine | Läuft nur bei geöffneter App oder aktiver Aufzeichnung | Auf dem iPhone prüfen |

## UNSUPPORTED_BY_PLATFORM oder bewusst nicht gebaut

| Wunsch | Grund und Ersatz |
|---|---|
| Homescreen-Widgets | bräuchten eine App-Extension, gegen die Ein-Target-Regel |
| Systemweite App-Sperren | FamilyControls ist mit kostenloser Apple-ID nicht erlaubt. Ersatz: freiwilliges Zeitguthaben |
| Systemweiter Werbeblocker | NetworkExtension ist ausgeschlossen. Ersatz: eigener Browser |
| Push-Nachrichten | nicht mit kostenloser Apple-ID. Ersatz: lokale Mitteilungen |
| Teilen-Menü anderer Apps | bräuchte eine Share-Extension. Ersatz: Import, Einfügen, Screenshot |
| Aktienkurse live | kein geprüfter kostenloser Dienst ohne Schlüssel. Ersatz: Eingabe und CSV |
