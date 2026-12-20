# Mo’s Ski Coach · Übergabe für Mittwoch, 23. Dezember 2026

## Aktueller Stand · Ski-IQ und Sensorkalibrierung

Ausgangspunkt ist `6b96721`. Dieses Upgrade betrifft die eigenständige iOS-App und ihre Tests. ATOM Matrix v1.1, TailBat, Firmware 2.0, CAD, Karten und Sprachdateien bleiben unverändert. „99 %“ ist ein Vergleichsziel. Es gibt keine unabhängige Vergleichsmessung mit Carv.

### Bedienung

- In Einstellungen unter **Skischuh-Sensoren** Fokus, Carve-Ping, Eis-Empfindlichkeit (60–140 %) und Kanten-Offset (−4 bis +4°) wählen. Der Offset korrigiert den vorzeichenbehafteten Rollwinkel beider Schuhe. Änderungen wirken in der aktiven Sensorsitzung und werden lokal gesichert.
- Auf dem Ski-Bildschirm öffnet die Fokusfläche im Sensormodus das Menü für Auto-Fokus, Kantenwinkel, Parallelität, Kantenwechsel oder Rhythmus und den optionalen Ping. Bei hartem Schnee hat ruhige Kantenführung Vorrang. Der Handy-Modus bleibt beim Rhythmus.
- Live erscheint der Ski-IQ des letzten gültigen Schwungs. In Activity zeigt der Laufbericht die vier Dimensionen und darunter die aufklappbaren Einzelwerte. Der bisherige MSI bleibt als eigener Wert bestehen. Alte Aufzeichnungen ohne Qualitätsdaten bleiben lesbar.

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

## Gerätetest für Mittwoch

1. Im Sensormodus die Montage bei 0° und ±3° gegen eine externe Referenz prüfen. Messungen mit kaltem und warmem Schuh wiederholen und ungewollte Nullpunktverschiebung am Hang beobachten.
2. Fokus, Regler und Ping während einer Aufzeichnung wechseln und anschließend die gespeicherten Werte nach Neustart kontrollieren. Auf den Zeitversatz zwischen Scheitelpunkt, Ton und AirPods-Ausgabe achten.
3. Pro Abfahrt genau eine kurze Liftbilanz prüfen. Die Zielzeit liegt bei etwa zehn Sekunden. Bei langsamen oder unruhigen Liften die Erkennungszeit protokollieren.
4. Eine Sensoraufnahme mit künstlich entfernten Einzelpaketen erneut auswerten. IQ, Winkelspitzen und Wechselzeiten mit der vollständigen Referenz vergleichen.

## Projektbasis

Eigenständige App auf `codex/ski-coach-atom`, Basis `origin/claude/ski-phone` bei `aa7eaca`. Der Ausgangsordner stand auf `claude/mos-suite` bei `7f1f21b`. Dieser Branch und main blieben unverändert. `backup_pre_98.zip` sichert den lokalen Zustand vor dem Branchwechsel inklusive Git und lokaler Ausgaben. CRC-Test bestanden. Das Archiv bleibt lokal. Vorhandenes `dist/` gehört zum früheren Arbeitsstand und ist keine Quelle für diese IPA.

Die neue Hardware ersetzt den nRF52-Aufbau. Frühere UF2-Dateien und ältere Einkaufs- und Flash-Anleitungen gelten nicht für den ATOM. Offlinekarten und vorhandene Sprachaufnahmen blieben unverändert. Der Handy-Modus bleibt verfügbar.

## GitHub Actions und Mos.ipa

[macOS-Lauf 50610918656](https://github.com/Albertustico/mos-ski-coach/actions/runs/50610918656) für `c032581` am 20.12.2026 erfolgreich. 49 Swift-Tests ohne Fehler auf macOS und lokal unter Windows (26 Fusion/BLE, 23 Coaching/Ressourcen). Xcode-Archiv, Offline-Ressourcenprüfung und IPA-Upload erfolgreich. Artefakt Mos.ipa mit 14 Tagen Aufbewahrung. Der anschließende Übergabe-Commit ändert nur diese Datei und überspringt CI.

Lokale Kopie `ios/out/Mos.ipa`, unsigniert. ZIP-Integrität, Bundle-ID com.mos.skicoach, Gerätefamilien 1 und 2 und Abwesenheit von .appex geprüft. Keine Entitlements-Datei im Projekt. Sideloadly-Installation und Geräteverhalten noch offen.

SHA-256 `3b5287c187fd4ea8e6cc0c85fe7f436cec2aa24033768174e91bad3668590e0e`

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

## Messwerte und Coaching

- Beide kalibrierten Schuhe liefern den mittleren Rollwinkel abzüglich Querneigung. Wechselzeit von der letzten Messung auf einer Seite bei mindestens 10° bis zur ersten bei mindestens 10° gegenüber. Wechsel über 1,5 s werden verworfen. Symmetrie ist 100 × kleinerer / größerer Mittelwert der Außenkanten-Maxima je Kurvenrichtung in den letzten acht Schwüngen. Erst nach beiden Richtungen sichtbar.
- Die Schneeheuristik nutzt beide Sensoren und verlangt 0,5 s stabilen Befund. Ausgangswerte vor Normalisierung und manueller Einstellung für hart ab 120 mg und 110 Nulldurchgängen/s, weich unter 60 mg und 75/s, unter 8 mg unbekannt, sonst griffig. Diese Startwerte brauchen Referenzfahrten. Sie sind keine verlässliche Eiswarnung.
- Hart hat Vorrang. Lob bei mindestens 85 % Kantenähnlichkeit, höchstens 6° zusätzlichem Winkelweg und ohne A-Frame oder Rücklage. Wechselhinweis ab mehr als 350 ms, weich über 550 ms. 20 s Abstand für reguläres Coaching während der Fahrt. Gerätewarnungen, Kalibrierung und Zusammenfassungen sind separat. Bestehende Audioausgabe in MosVoice.swift mit playback, voicePrompt und duckOthers. Neue Sätze laufen über deutsche Systemstimme.
- Die neuen Livewerte werden nicht als eigene Zeitreihe im Replay gespeichert. Eine prozentuale Gleichwertigkeit mit Carv 2 wurde nicht gemessen.

## Firmware und Energie

`firmware/build.ps1` verwendet g++, Arduino CLI, esp32:esp32 3.2.1, Board m5stack_atom, SparkFun BMI270 Arduino Library 1.0.3 und Adafruit NeoPixel 1.16.0. Hosttests für Mahony, Ruhezeiten, RMS/ZCR und Bitbelegung sowie beide Kompilierungen bestanden. Die zusammengeführten 4-MiB-Images in firmware/out enthalten jeweils nur den passenden Gerätenamen. Flashen eines vollständigen Images ab 0x0 ersetzt auch lokale Flashdaten. Es wurde kein Gerät beschrieben.

BMI270 an SDA 25, SCL 21, Adresse 0x68. Mahony bei nominell 400 Hz. Nach mehr als 12 s unter 0,15 g Abweichung von 1 g sinkt die Ausgaberate auf 10 Hz. LEDs sind schwarz, die Stromversorgung bleibt aktiv. Nach mehr als 180 s unter 0,03 g und 3°/s wird BLE beendet. Der [Schaltplan](https://m5stack-doc.oss-cn-shenzhen.aliyuncs.com/1228/SCH_ATOM_KEYPAD_V1.2_20251211_2025_12_13_11_18_14.pdf) zeigt offene INT1/INT2. Deshalb Light Sleep mit 40-ms-Timer, Abfrage von Any-Motion und Beschleunigungsänderung, dann Neustart und BLE-Neuverbindung. Kein GPIO-Wakeup unter 5 ms. Der [TailBat](https://docs.m5stack.com/en/atom/tailbat) hat laut Hersteller 190 mAh. Keine gemessene Laufzeit, keine Batterieprozentangabe, Statusspannung 0 bedeutet unbekannt. Die Ausgaberate wird automatisch gesteuert, der frühere manuelle ODR-Befehl wird nicht ausgewertet.

## Prüfplan ab Mittwoch

1. Reale Stecklänge, Breite, Taster und Ladebuchse mit [CAD-Annahmen](cad/README.md) vergleichen. Alle drei STL-Netze sind geschlossen, einteilig und konsistent orientiert. Baugruppe 38 × 90 × 29 mm mit drei Körpern. Erst Probedruck, Gurt und Kabel testen. Montage und Dichtheit am leeren Gehäuse prüfen.
2. Links und rechts einzeln identifizieren, Firmware installieren und mit beiden Geräten die Nutzdatenlänge, Zeitabweichung, Sequenzlücken und tatsächliche 400/104/10-Hz-Raten messen. Stillstand, Aufwachen, TailBat-Abschaltung und Wiederverbindung testen. Energieverbrauch und Temperatur bis −10 °C unter kontrollierten Bedingungen protokollieren. Der 1,5-mm-Luftspalt garantiert keinen Schutz vor Spannungseinbruch.
3. IPA über Sideloadly signieren. Auf iPhone und iPad Start, Kalibrierung, Offlinekarte und Wiedergabe prüfen. Spotify mit AirPods bei gesperrtem Display testen, einschließlich Lautstärkerückkehr und Unterbrechungen.
4. Mit definierter Halterung 0°, ±3° und größere Schrägstellungen bei Raumtemperatur und Kälte durchlaufen. Ruhige Schrägfahrten gegen unbeabsichtigtes Nachnullen prüfen. Einzelne BLE-Pakete im aufgezeichneten Strom entfernen und Übergänge mit und ohne Rekonstruktion vergleichen.
5. Fokuswechsel und Regler während einer Testaufzeichnung und nach Neustart verifizieren. Ping bei sauberem und gedriftetem Schwung, stummem Coach und paralleler Spotify-Wiedergabe prüfen. Sprachdauer und einmalige Liftbilanz bei unterbrochenem und durchgehendem Anstieg messen.
6. Über mehrere Geschwindigkeiten und Schneearten synchronisierte Sensor- und Videoreferenzen sammeln. Wechselzeiten, Symmetrie und Fehlklassifikationen getrennt auswerten. Vor einer Prozentangabe Vergleichsmetrik und unabhängige Testfahrten definieren.

## Änderungen seit 6b96721

- `ios/Mos/App/AppModel.swift`
- `ios/Mos/App/SkiSession.swift`
- `ios/Mos/Views/ActivityView.swift`
- `ios/Mos/Views/SettingsView.swift`
- `ios/Mos/Views/SkiView.swift`
- `ios/Packages/MosKit/Sources/MosBLE/Protocol.swift`
- `ios/Packages/MosKit/Sources/MosBLE/SensorManager.swift`
- `ios/Packages/MosKit/Sources/MosCoach/MosVoice.swift`
- `ios/Packages/MosKit/Sources/MosCoachCore/Coach.swift`
- `ios/Packages/MosKit/Sources/MosCoachCore/PhraseBook.swift`
- `ios/Packages/MosKit/Sources/MosFusion/Calibration.swift`
- `ios/Packages/MosKit/Sources/MosFusion/Detectors.swift`
- `ios/Packages/MosKit/Sources/MosFusion/MotionAnalyzer.swift`
- `ios/Packages/MosKit/Sources/MosFusion/Score.swift`
- `ios/Packages/MosKit/Sources/MosFusion/SessionEngine.swift`
- `ios/Packages/MosKit/Sources/MosFusion/TurnQuality.swift`
- `ios/Packages/MosKit/Sources/MosFusion/Turns.swift`
- `ios/Packages/MosKit/Tests/MosCoachCoreTests/CoachTests.swift`
- `ios/Packages/MosKit/Tests/MosFusionTests/QualityTests.swift`
- `HANDOVER_TO_CLAUDE.md`
