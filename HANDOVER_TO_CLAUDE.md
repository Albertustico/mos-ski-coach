# Mo’s Ski Coach · Übergabe für Mittwoch, 23. Dezember 2026

## Stufe 2 · Offline-Coach und drei Tabs

Dieser Stand basiert auf `429b261` im Branch `codex/ski-coach-atom`. Die App nutzt die unveränderten ATOM-Matrix-v1.1-Sensoren, TailBat, Firmware 2.0 und das bisherige 88-Byte-Protokoll. Die Suite und main wurden nicht bearbeitet. Die neue IPA liegt unter `ios/out/Mos.ipa`. Die ältere Datei in `dist/` gehört zu einem anderen Arbeitsstand.

### Verifizierter Build

- Software-Commit `afb59aa` auf `codex/ski-coach-atom`, Version 2.0, Build 2, Bundle-ID `com.mos.skicoach`, Gerätefamilien 1 und 2.
- [GitHub Actions für iOS](https://github.com/Albertustico/mos-ski-coach/actions/runs/50613678976) erfolgreich. 57 Tests bestanden, davon lokal 30 Fusion/BLE und 27 Coaching/Ressourcen. Die portable Spektrumsreferenz läuft auf Windows, Accelerate auf macOS und iOS. Die Tests verwenden synthetische Signale.
- [iPhone-Simulator](https://github.com/Albertustico/mos-ski-coach/actions/runs/50613678502) erfolgreich. Screenshots unter `ios/build/sim50613678502/`. Sichtprüfung von Start, simuliertem Handy-Lauf, Runliste, Kartendarstellung und Analyse-Einstieg. Kein Hardware- oder Videovergleichstest.
- Lokal geprüfte unsignierte IPA für Sideloadly, 35.220.296 Bytes. SHA-256 `112008adbc3a723b969045529fb21d3aea0c011353a57a46ec44b75302ac7b9e`. ZIP-Integrität, Kartendateien, Mikrofon-, Sprach-, Kamera- und Fototexte sowie die Symbole für FFT, Vision und Offline-Spracherkennung geprüft. Keine App-Erweiterungen oder Entitlements-Dateien. Der folgende reine Dokumentationscommit überspringt CI.

### Bedienung

1. **Piste** bietet feste Tasten für Mikrofon und START/STOP. Über die Coach-Karte öffnet sich die Modus- und Fokusauswahl. Das Karten- und Zahnradsymbol führen zur Live-Karte bzw. zu Einstellungen und Sensoren. Bei der ersten Nutzung mit Schuhsensoren die Quelle „Skischuhe“ wählen und beide Verbindungen prüfen. Der Handy-Modus kann weder echte Kanten noch Ski-IQ messen.
2. **Runs** zeigt persönliche Bestwerte, je Abfahrt Höhenmeter, Geschwindigkeit, Ski-IQ und bei ausreichend Strecke das mittlere Gefälle entlang der Fahrt. Das ist arctan(Höhenverlust / horizontale Strecke), keine Messung der maximalen Hangsteilheit. Im Lauf zwischen Karte und drehbarer 3D-Spur wechseln. Die 3D-Spur projiziert GPS-Koordinaten und gemessene Höhe, ohne ein Gelände zu erfinden. Höhenprofil oder Schieberegler zum Spulen verwenden. Kante und Tempo färben die Linie, beim Handy nur Tempo. Das Ende der Sensorabfahrt wird bei bestätigtem Lift auf den letzten Tiefpunkt plus eine Sekunde gekürzt.
3. **Analyse** importiert lokale Videos oder öffnet die Kamera. Vision erkennt pro Bild die Person mit höchster Erkennungskonfidenz. Für zuverlässige Linien muss der ganze Körper sichtbar sein. Angezeigt werden zweidimensionaler Hüftknick, Schulterwinkel zur Horizontalen und Differenz der Unterschenkelachsen. Bei fehlenden Gelenken blendet die App die Linien aus. 0,25×, 0,5× und 1× sind wählbar. Im Doppelbild kann Clip B um bis zu fünf Sekunden versetzt werden. Der gemeinsame Abspielbereich hängt von den Clip-Längen ab. Aufnahmen vor dem Verlassen über „Video sichern oder teilen“ sichern. Das Vision-Overlay ist eine Live-Vorschau. Der bisherige HUD-Export ist separat unter Runs verfügbar.

### Was tatsächlich lernt

- **Schwung und Schnee** · In `AISwingClassifier.swift` berechnet Accelerate/vDSP eine 256-Punkte-FFT über maximal 256 seitliche Beschleunigungswerte bei nominell 104 Hz. Bei kürzeren Fenstern wird mit Nullen aufgefüllt. Der Anteil ab ca. 15 Hz ergänzt Schwungdauer, Tempo, Winkel, Quer-Ruck und Parallelität. Der ESP32 liefert für 400 Hz die aggregierten RMS- und Nulldurchgangswerte. Ein 400-Hz-Rohsignal steht am Telefon nicht zur Verfügung.
- Vier Klassen je Modell. Die Startzentren sind technische Annahmen. Sichere Zuordnungen ab 70 % verschieben das zugehörige Zentrum in der aktuellen Sitzung um vier Prozent der Differenz, begrenzt auf ±0,45 pro Merkmal gegenüber dem Ausgangswert. Die Prozentanzeigen sind distanzbasierte Modellwerte. Ohne ausreichende Vibration entfällt die Schneeprognose. Es gibt keine Validierung gegen gelabelte Pistenmessungen.
- **RiderProfile** · Der Agent lernt je Drill aus Erfolgen und Fehlern mit einem Beta-Bernoulli-Modell. Getrennte Statistiken berücksichtigen die geschätzte Hangneigung ab 18° und die lokale Uhrzeit ab 13 Uhr. So beeinflussen z. B. wiederholte Rücklage am Nachmittag oder Asymmetrien auf steileren Abschnitten die nächste Übung. Die Uhrzeit ist ein Kontextmerkmal, kein Nachweis von Ermüdung.
- Das eigene Profil liegt als binäre Property List in UserDefaults unter `mos.rider.binary.v1`, ohne JSON oder SwiftData. Die vorhandene Laufhistorie bleibt in SwiftData. Beim ersten Start können bereits bewertete Sensorschwünge das Profil initialisieren. Speichern nach Laufabschluss, getrenntes Zurücksetzen unter Einstellungen. Löschen eines einzelnen Runs entfernt keine bereits gelernten Summen.
- **AI-Pro-Coach** wählt anhand der erwarteten Fehlerrate einen Drill. Manuelle Fokuswahl hat Vorrang. Der erste Schwung liefert Kontext, anschließend zählen acht auswertbare Versuche. Ziel sind sechs Treffer. **EDGIN-Challenge** verlangt sieben von acht sauberen parallelen Schwüngen mit mindestens 85 % Kantenähnlichkeit ohne erkannten Drift. **Flow** unterdrückt reguläres Coaching und Ping. Ski-IQ-Rekorde, starke Rücklage, Kalibrierung, Gerätewarnungen und selbst angefragte Antworten bleiben möglich.

### Sprache und Offline-Grenzen

Mikrofon antippen, z. B. „Wie war mein letzter Run?“, „Fokus auf Symmetrie“, „Fokus auf Rhythmus“, „Fokus auf Kantenwinkel“ oder „Flow-Modus“ sagen. Die Erkennung endet nach einer Sprechpause, erneutem Antippen oder Timeout. Die Befehle werden lokal zugeordnet. Die Antwort entsteht aus Messwerten, Fokus und Teilwerten. Kein offener LLM-Dialog. Bei fehlendem deutschem Offline-Sprachmodell gibt es keinen Server-Fallback. Modus, Fokus und letzte Fahrt sind auch per Taste zugänglich.

Die Funktionen benötigen keinen App-Server, Cloud-Schlüssel oder neue Entitlements. Im Flugmodus lokal verfügbare Videos verwenden. Der vorhandene optionale Download der erweiterten Österreich-Grundkarte erfordert WLAN. Die eingebetteten SkiWelt-Karten, Trainer, Auswertung und Vision funktionieren mit lokalen Daten.

### Gerätetests am Mittwoch

- In Flugmodus auf iPhone und iPad mit vorhandenem und fehlendem de-DE-Sprachmodell testen. Mikrofonrechte verweigern und erneut erteilen. AirPods mit Spotify, Sprachende, Unterbrechungen und Wechsel zurück zum Coach prüfen.
- Zwei Sensorläufe mit manuellem Fokus und zwei mit Auto-Fokus aufzeichnen. Zähler, Drill-Ende, Profilpersistenz nach Neustart, Flow-Stille und Challenge überprüfen. Liftanfang mit GPS und Barometer gegen die letzte Abfahrt abgleichen.
- Mit unabhängig markierten Fahrten pro Schwungtyp und Schneeart Verwechslungsmatrizen und Konfidenzkalibrierung bestimmen. Erst danach Genauigkeitswerte angeben. Ohne Referenzdaten sind weder 99 % noch „150 %“ ein Messwert.
- Hoch- und Querformat, zwei unterschiedlich lange Videos, fehlende Gelenke, Kamerarechte, langsame Wiedergabe und Clip-Versatz prüfen. Vision läuft asynchron und kann auf langsameren Geräten zeitweise keine Linien liefern.

## Weiterhin gültige Sensordetails

### Bewertungsmodell

Jede Dimension hat 0 bis 100 Punkte. Der lokale Ski-IQ reicht von 0 bis 160 und ist die gerundete gewichtete Summe multipliziert mit 1,6. Der Laufwert entsteht aus den mittleren Teilwerten aller bewerteten Schwünge.

| Dimension | Gewicht | Messung und Grenzen |
|---|---:|---|
| Balance | 30 % | Pitch und gravitationsbereinigte Längsbeschleunigung im Fenster ±10 % der Schwungdauer um das Außenkantenmaximum. Die letzten 20 % prüfen Rücklage und Pitch-Abfall. |
| Edging | 30 % | Außenkantenwinkel, Zeit bis 80 %, Progression, zusätzlicher Winkelweg und Lastaufbau aus g. Geschätzter Kantengriff ab 55 % des Maximums, mindestens 10° und 1,08 g. Negative Zeit liegt vor der geschätzten Falllinie. Querneigungswechsel, ersatzweise halber integrierter Gierweg oder zeitliche Mitte, dienen als Referenz. |
| Rotary | 25 % | Kantenähnlichkeit, Roll- und Gierunterschied, integrierte relative Gierbewegung und geglätteter Quer-Ruck. A-Frame, möglicher Pflug und Drift sind Indizien. |
| Rhythm | 15 % | 60 % Dauer relativ zum Median der bis zu fünf vorherigen Schwünge, 40 % Kantenwechselzeit. Bei nur einem Messwert zählt dieser voll. Ohne beide Werte startet die Dimension neutral bei 50. |

Es gibt keine Drucksensoren oder direkte Messung des Schräglaufwinkels. Ein konstanter Pflug ohne relative Gierbewegung kann unerkannt bleiben. Der Zeitbezug der Falllinie hängt von GPS, Pistenmodell und Barometer ab.

### Kalibrierung und Schnee

Nach der Erstkalibrierung prüft die App getrennt pro Schuh ruhige Fenster über 2 s. Die Grenze 0,04 g wird als Standardabweichung des Beschleunigungsvektors interpretiert. Zusätzlich begrenzen Gyro- und Schwerewerte die Nachführung. Das EMA übernimmt 20 % des neuen Bias und bei nahezu aufrechter Haltung 20 % der Rollkorrektur. Die orthonormale Einbaumatrix bleibt auf 4° Rollkorrektur gegenüber der Ausgangsachse begrenzt. Die Nachführung läuft im Arbeitsspeicher. Bei größerer Verschiebung neu kalibrieren. Die synthetische Prüfung mit ±3° Versatz erreicht die Toleranz von ±0,5° nach 30 s. Das ist keine Aussage zur Genauigkeit bei −10 °C oder im Gelände.

Das rollierende Fenster speichert höchstens einen Energieeintrag pro 250 ms für 300 s je Abfahrt. Ab 40 gültigen Fenstern skalieren das 20. und 80. Perzentil der RMS-Energie die Startwerte. Begrenzung auf Faktor 0,65 bis 1,45 und Rückkehr zum Ausgangswert bei geringer Streuung. Die Eis-Empfindlichkeit multipliziert den normalisierten RMS vor der Hartschnee-Entscheidung.

### Audio und Lift

Der Ping ist ab Werk aus. Er benötigt mindestens 25° mittlere Aufkantung, 80 ms stabile Führung unter Last und einen ersten Winkelrückgang von mindestens 0,35°. Die Bestätigung erfolgt kurz nach dem gemessenen Maximum. Der 90-ms-Ton wird lokal mit 520 bis 1070 Hz erzeugt und mit mixWithOthers wiedergegeben. Sprache und Stummschaltung haben Vorrang.

Nach einer Sensorabfahrt verlangt der Lift-Detektor mehr als 15 s zusammenhängenden Anstieg über 0,5 und unter 8 m/s mit geringer Rollvarianz und ohne Kantenwechsel im Auswertefenster. Ein Zustandswechsel schließt den Lauf einmal ab. Der Kurztext nennt Ski-IQ, besten Außenski und Winkel sowie einen Schwerpunkt. Die tatsächliche Länge hängt von der deutschen Systemstimme ab. Die bisherige Zusammenfassung bleibt für manuelles Stoppen verfügbar.

## 88-Byte-Protokoll 2.0

Service `6D6F7300-5A1E-4C0A-9B7E-2F3C4D5E6F70`, IMU-Characteristic mit erstem Block `6D6F7301`. Little Endian. Benötigte ATT-MTU mindestens 91. Vier Werte pro Paket, nominal 26 Notifications/s bei 104 Samples/s und 2,5 Notifications/s bei 10 Samples/s. Die vier aktiven Samples werden per Phasenakkumulator aus 400 Hz gewählt. iOS rekonstruiert die Zeitabstände mit der Sollrate.

| Offset | Format | Inhalt |
|---|---|---|
| 0–1 | UInt16 | Paketnummer mit Überlauf |
| 2–5 | UInt32 | Millisekunden des ersten Samples, nach 0x03 in App-Zeit |
| 6 | UInt8 | Bit 0 Ruhe, 1 Bias bekannt, 2 Freifall, 3 Lift, 7 Vibrationsfeld vorhanden |
| 7 | UInt8 | Anzahl 4 |
| 8, 28, 48, 68 | je 20 Byte | Jeweils 4 × Int16 Quaternion wxyz Q14, 3 × Int16 Beschleunigung xyz mit 0,488 mg/LSB, 3 × Int16 Gyro xyz mit 70 mdps/LSB |

Alle 88 Bytes waren belegt. Bei gesetztem Bit 7 steckt Bit j des Index für j = 0…15 im niederwertigsten Bit von Byte `8 + 20 * floor(j/4) + 2 * (j mod 4)`. Pro Quaternion-Komponente beträgt die Änderung höchstens 1/16384. Ohne Kennung wird kein Schnee geschätzt. Niedriges Byte RMS in 4 mg, hohes Byte Nulldurchgänge/s, beide saturiert auf 255. Fenster von 100 Messungen, Hochpass über Betrag der Beschleunigung, Totzone ±8 mg. Das letzte abgeschlossene Fenster gilt für das ganze Paket.

### Paketverlust auf iOS

Die Sequenznummer wird pro Verbindung einschließlich UInt16-Überlauf ausgewertet. Für genau ein fehlendes Paket bei aktiven Sensoren muss die Zeit zwischen dem letzten und nächsten Sample 5/104 s ±9 ms betragen. Dann interpoliert die App vier Samples linear und normalisiert die Quaternion nach Vorzeichenabgleich. Rekonstruktionen bleiben von Kalibrierung, Schneelernen und Ping ausgenommen. Duplikate und verspätete Pakete werden verworfen. Bei Neustart des Streams oder Verbindungsverlust wird die Historie gelöscht. Keine Interpolation bei Ratenwechsel, Lift oder größeren Lücken. Ein Sensorschwung mit einer Lücke über 75 ms wird aus der Wertung genommen. Das ist Sequenzkompensation ohne zusätzliche CRC. Verlorene Spitzen sind nicht exakt wiederherstellbar.

## Firmware und Energie

`firmware/build.ps1` verwendet g++, Arduino CLI, esp32:esp32 3.2.1, Board m5stack_atom, SparkFun BMI270 Arduino Library 1.0.3 und Adafruit NeoPixel 1.16.0. Hosttests für Mahony, Ruhezeiten, RMS/ZCR und Bitbelegung sowie beide Kompilierungen bestanden. Die zusammengeführten 4-MiB-Images in firmware/out enthalten jeweils nur den passenden Gerätenamen. Flashen eines vollständigen Images ab 0x0 ersetzt auch lokale Flashdaten. Es wurde kein Gerät beschrieben.

BMI270 an SDA 25, SCL 21, Adresse 0x68. Mahony bei nominell 400 Hz. Nach mehr als 12 s unter 0,15 g Abweichung von 1 g sinkt die Ausgaberate auf 10 Hz. LEDs sind schwarz, die Stromversorgung bleibt aktiv. Nach mehr als 180 s unter 0,03 g und 3°/s wird BLE beendet. Der [Schaltplan](https://m5stack-doc.oss-cn-shenzhen.aliyuncs.com/1228/SCH_ATOM_KEYPAD_V1.2_20251211_2025_12_13_11_18_14.pdf) zeigt offene INT1/INT2. Deshalb Light Sleep mit 40-ms-Timer, Abfrage von Any-Motion und Beschleunigungsänderung, dann Neustart und BLE-Neuverbindung. Kein GPIO-Wakeup unter 5 ms. Der [TailBat](https://docs.m5stack.com/en/atom/tailbat) hat laut Hersteller 190 mAh. Keine gemessene Laufzeit, keine Batterieprozentangabe, Statusspannung 0 bedeutet unbekannt. Die Ausgaberate wird automatisch gesteuert, der frühere manuelle ODR-Befehl wird nicht ausgewertet.

## Änderungen seit 429b261

- `.github/workflows/simulator.yml`
- `ios/Mos/App/AppModel.swift`
- `ios/Mos/App/SkiSession.swift`
- `ios/Mos/App/VoiceCommandEngine.swift`
- `ios/Mos/Views/ActivityView.swift`
- `ios/Mos/Views/AnalysisStudio.swift`
- `ios/Mos/Views/RootView.swift`
- `ios/Mos/Views/SettingsView.swift`
- `ios/Mos/Views/SkiView.swift`
- `ios/Mos/Views/TrackRelief.swift`
- `ios/Packages/MosKit/Sources/MosCoachCore/AdaptiveCoachAgent.swift`
- `ios/Packages/MosKit/Sources/MosCoachCore/Coach.swift`
- `ios/Packages/MosKit/Sources/MosCoachCore/PhraseBook.swift`
- `ios/Packages/MosKit/Sources/MosFusion/AISwingClassifier.swift`
- `ios/Packages/MosKit/Sources/MosFusion/MotionAnalyzer.swift`
- `ios/Packages/MosKit/Sources/MosFusion/SessionEngine.swift`
- `ios/Packages/MosKit/Sources/MosFusion/Turns.swift`
- `ios/Packages/MosKit/Tests/MosCoachCoreTests/AdaptiveTests.swift`
- `ios/Packages/MosKit/Tests/MosFusionTests/AIClassifierTests.swift`
- `ios/project.yml`
- `HANDOVER_TO_CLAUDE.md`
