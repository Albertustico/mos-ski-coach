# Mo’s Ski Coach · Prüfübergabe Mittwoch, 23. Dezember 2026

## Stand der Auslieferung

Eigenständiges Projekt Albertustico/mos-ski-coach auf codex/ski-coach-atom. Basis 53b0d60. Software c17178a, Version 2.2, Build 4. Keine Änderungen an der Suite oder an dist/. Die alten UF2-Dateien und die historische Einkaufsliste gelten für andere Hardware.

[GitHub Actions 50661410837](https://github.com/Albertustico/mos-ski-coach/actions/runs/50661410837) erfolgreich. 74 Swift-Tests auf macOS ohne Fehler einschließlich WAL-Lesetest über 20 Wiederöffnungen und 20 synthetische Paketdecoder-Neustarts. 72 lokale Windows-Tests ohne Fehler. Windows überspringt SQLite3. Kein erneuter Simulatorlauf für diese Version. Der folgende CAD- und Dokumentationscommit überspringt CI.

Lokale unsignierte IPA für Sideloadly unter ios/out/Mos.ipa, 35.326.799 Bytes, com.mos.skicoach, Gerätefamilien 1 und 2. Lokales Archiv und Download sind bytegleich. ZIP-Integrität, Datenschutztexte, drei PMTiles-Dateien und Einbindung von SQLite, AVAudioEngine, Vision und FFT geprüft. SHA-256 877c5ef8e2e6c7260fdf80f66ed2b1c7f1940d86c84a59776d306603a4faabdd.

## Hardware und CAD

Zwei K016-P2 mit integriertem Akku. [Herstellerangaben](https://docs.m5stack.com/en/core/StickC-Plus2) und Annahmen zu den abweichenden Bestellmaßen stehen in [cad/README.md](cad/README.md). MORITZ links/rechts mit 0,6 mm Gravurtiefe, 38,75 × 75,5 × 30 mm einschließlich Lasche und Taster. In cad/MORITZ_JLC3DP.zip liegen vier geprüfte Teile. Zweimal bottom und usb_flap und je einmal top_left und top_right drucken. Die alte top.stl ist unmarkiert. Beide Frontschlitze brauchen transparente Einsätze. Die seitliche LED muss optisch angekoppelt werden. Das TFT ist bei montiertem Deckel verdeckt. Die 0,8-mm-Membran über Taste C hat einen integrierten Druckstift. Position anhand der Herstelleransichten geschätzt. Druckweg und Betätigungskraft am Original auch bei Kälte messen. Freigabe für die Serie erst nach Passprobe, USB-Reichweite, Bewegung der Tasten und Dichtheitsversuch am leeren Gehäuse.

Arduino CLI mit esp32:esp32:m5stack_stickc_plus2 und M5GFX, Build über firmware/build.ps1. C++-Tests für Mahony, Bias, Energiesparstufen, Schwingungsindex und Paketlayout bestanden. Vollständige Images mit 8.388.608 Bytes ab 0x0, Bootloader und Applikation geprüft. SHA-256 der BIN-Dateien in firmware/out:

- MOS_LEFT.bin · 1c1ab455cd04aa7579f6f1d4733a4400a7d689b4e3dc4bb887e787c3e84dcc4e
- MOS_RIGHT.bin · 47eee728255f85c8352bccbfe150f46073c57a4ea405cd36844883eb7bb2b69a

GPIO4 hält die Versorgung. Die MPU6886 an 0x68 nutzt SDA21/SCL22, ±16 g und ±2000 °/s. Der Sensor läuft mit 1 kHz Quellrate. Der ESP32 liest ihn planmäßig alle 2.500 µs aus. Keine native 400-Hz-Registereinstellung. Effektive Rate und Jitter unter BLE-Last messen. Das TFT zeigt Seite, Verbindung und Akku fünf Sekunden. Danach gehen Hintergrundbeleuchtung und Display aus. Nach 12 s unter 0,15 g Dynamik sinkt die Übertragung auf 10 Hz. Nach 180 s ohne Bewegung folgen BLE-Abmeldung und Light-Sleep mit 80-ms-Timer zur Beschleunigungsabfrage, dann Neustart bei Bewegung oder Taste. Die tatsächliche Laufzeit und Wiederverbindungszeit sind offen.

## Änderungen in Version 2.2

Die App verwendet #090B0E, #FFFFFF und #38BDF8 mit #0EA5E9. Farbcodierte GPS-Spur, 3D-Ansicht und Video-Overlay übernehmen die neue Palette. In Analyse zeigt die Karte für 0, 30, 50 und 70 Grad zunehmende Helligkeit. Im Geschwindigkeitsmodus gilt dieselbe Skala für km/h. Schmale Displays verkleinern die monospazierten Zahlen bei Bedarf. Breite Anzeigen begrenzen die Cockpitspalte auf 760 pt. Referenzwerte werden je Programm getrennt gespeichert. Vorherige Läufe bleiben erhalten, die neue Vergleichsreihe startet je Modus neu.

## Bedienung

- Ski zeigt die Messquelle, Aufnahme und Programm. Bei zwei Sticks Skischuhe wählen. Fünf Sekunden ruhig stehen. Zum Test der Zuordnung nach START im Stand unter Einstellungen die Seitenprüfung wählen und ausschließlich links bewegen. Ein deutlich größeres rechtes Gyrosignal sperrt die Wertung bis zur erfolgreichen Wiederholung in dieser Sitzung. BLE-Name und Seitenbyte werden zusätzlich abgeglichen. Der Bewegungstest ist freiwillig. Allein aus symmetrischem Stand ist eine physische Vertauschung nicht ableitbar. Die Achsenkalibrierung benötigt anschließend Fahrt.
- Analyse enthält Verlauf, Karte, Profil, farbige Spur, 3D-Spur, Video und lokale Exporte. Timeline & Export legt Schnitt oder Verbindung zum nächsten Lauf derselben Sitzung als lokale Revision ab. Die Karte und die Dateien verwenden diese Fassung. Der JSON-Block summary enthält die ursprüngliche Gesamtwertung. Schnitte ordnen Kurven über ihren Startzeitpunkt zu. Originale bleiben unverändert. Ohne GPS wird kein GPX erzeugt.
- Im Lauf öffnet „Video mit Kurvenmarkern“ den manuellen Abgleich. Erstes Kurvenbild suchen, Marker darauf setzen, Versatz feinjustieren. Zwei Punkte bilden eine Linie, der dritte einen Winkel am zweiten Punkt. Die Zeichnung ist eine temporäre Ansicht. 0,25× und 0,5× sowie Vergleich mit zweitem Clip sind verfügbar. Die Vision-Winkel hängen von der Perspektive ab. Aufnahmen vor Verlassen des Studios sichern.
- Coach enthält die sechs Modi. Free Ski startet ohne Technikansage auf der Piste, Standard „Nur Lift“. Live-Töne und Monitor sind für gezielt gewählte Programme separat abschaltbar. Deutsche Systemstimme, voicePrompt und Ducking. 90 Sekunden Abstand für Briefings und identische Statusmeldungen. Aktive Übungen, manuelle Fragen und unterschiedliche Systemzustände sind davon ausgenommen. Der vorgegebene Abschlusswortlaut nennt „Runs“, erreichbar über Analyse. Offline-Sprachfragen benötigen das installierte deutsche Sprachmodell. Die mitgelieferten Karten decken die bisherige Region ab.

## Eigene Programme

1. Free Ski benötigt mindestens zehn bewertbare Kurven, mindestens 95 % gültige Kurven und einen dominierenden Kontext aus Schwungtyp, Oberfläche und Steilheitsklasse. Erste Referenz und vorheriger vergleichbarer Lauf sind lokal versioniert. Die Referenz bleibt beim Folgevergleich erhalten. Bei unbekanntem Kontext fehlt die Technikempfehlung.
2. Monitor nennt eine gewählte Größe. Synchronität kombiniert die RMS-Differenz der Rollwinkel mit der Differenz interpolierter Nulldurchgänge. Fehlende Übergänge bleiben unbekannt. Die Rotation ist mittlere absolute Giergeschwindigkeit der Schuhe. Neue Ansagen ersetzen ältere.
3. Training hat vier getrennte persistente Levelstände. Die Kriterien für Outside Ski Drill, Carving Leapers, Pivot Slips und Thousand Steps sind Winkelabweichung, Übergangsversatz, parallele Drehbewegung und Rhythmus. 16 von 20 gültigen Treffern erhöhen die Stufe bis 20. Unbekannte Ergebnisse verändern das Fenster nicht. Das bisherige lokale Lernprofil läuft ergänzend.
4. Rhythm Coach erfasst fünf vollständige Perioden zwischen sechs Wechseln. Alle Perioden müssen innerhalb von 10 % um den Median liegen. AVAudioEngine plant jeweils den nächsten Ton relativ zum letzten Übergang mit geschätzter Ausgabelatenz. Die Abweichung ist 100 × (Median(T/Dauer) − 1). Eine Pause verwirft den Takt. Positive Abweichung entspricht höherer Frequenz. Die tatsächliche Phasenlage mit AirPods am Gerät messen.
5. Challenges startet mit der ersten gültigen Kurve, zählt 3–2–1 und misst 30 Sekunden auf monotoner Uhr. Bestwert ist der Anteil der Perioden innerhalb von 10 % des Medians bei mindestens fünf Kurven. Geschwindigkeit und Kurvenzahl bringen keine Bonuspunkte.
6. Season Restart verwendet eine eigene Referenz ab sechs gültigen Kurven und gibt einen ruhigen Hinweis zu Mitte oder Parallelität.

## Persistenz, Datenschutz und Feldabnahme

Das lokale Piste-v1.sqlite im Application-Support-Ordner verwendet WAL und synchronous FULL. Es enthält angenommene originale 88-Byte-Pakete, Telefonbewegung, GPS-Punkte im Lauf und Kurven. Puffer werden ab 0,75 s oder 128 Zeilen geleert, ein Timer sichert zusätzlich sekündlich. Die letzten Zeilen und der fertige Lauf werden in einer Transaktion gespeichert. SwiftData dient als separater Verlaufsindex. Beim Neustart liest die App den offenen Journalabschnitt, vermeidet doppelte Startzeiten und markiert unvollständige Läufe ohne Wertung. Ohne GPS-Punkt oder erkannte Kurve bleiben Rohdaten im Journal. Entfernen eines Laufs aus der Historie löscht die Journalhistorie nicht. Der manuelle SQLite-Export unter Einstellungen enthält sensible Roh- und Standortdaten. Speicherverbrauch über mehrere Tage prüfen.

Die Qualitätssperre verwendet ein rollierendes Fenster bis 10 s mit mindestens 95 % verwertbaren Samples, eine Differenz der minimalen Transportlatenzen bis 30 ms und aktive Paarung mit 6 ms Toleranz. Transportlatenz und Clock-Drift sind nicht vollständig trennbar. Der Periodenabgleich alle 30 s und die Paarung belegen keine absolute Synchronität unter 10 ms. Lange Funklücken sperren die Laufwertung. Nach 30 s bestätigter Pause oder erkanntem Lift wird ein Sensorlauf abgeschlossen.

### Prüfplan am Mittwoch

- Beide Geräte einzeln flashen und TFT, ADC an GPIO38, Spannung gegen Referenz, Ruhe-Warnung bei 20 und 10 % sowie Wiederanlauf prüfen. Die Prozentanzeige ist eine lineare Näherung zwischen 3,3 und 4,2 V mit 2:1-Teiler. Kein Coulomb-Zähler.
- iPhone 13 mini und iPad mit gesperrtem Bildschirm, Flugmodus plus aktiviertem Bluetooth, Karten, AirPods, Musik, Mikrofonnutzung, manueller Synchronisation und Videorechten prüfen. 20 echte BLE-Abbrüche, 20 Prozessabbrüche mit Referenzzeit und maximal zwei Sekunden angestrebtem Verlust bereits empfangener Daten testen. Keine Daten während einer erzwungenen Prozessbeendigung erwartet.
- 12 h Standby und 8 h Kältebetrieb messen. Kein belegter Ganztagsbetrieb. Abfahrtsgrenzen gegen 30 annotierte Fahrten und Kurven gegen 200 videomarkierte Beispiele mehrerer Fahrer prüfen. F1-Ziel 0,90 und Verständlichkeit mit zehn Personen überprüfen. Bisher sind dies Prüfziele.
- Die beiden gelieferten Analysen sind Entwurfsquellen. Die Playlist-Auswertung umfasst fünf Videos und sieben Transkripte. Es liegt keine empirische Gleichwertigkeit mit Carv vor.

### Bewertungsmodell

Jede Dimension hat 0 bis 100 Punkte. Der lokale Mo:IQ reicht von 0 bis 160 und ist die gerundete gewichtete Summe multipliziert mit 1,6. Der Laufwert entsteht aus den mittleren Teilwerten aller bewerteten Schwünge.

| Dimension | Gewicht | Messung und Grenzen |
|---|---:|---|
| Balance | 30 % | Pitch und gravitationsbereinigte Längsbeschleunigung im Fenster ±10 % der Schwungdauer um das Außenkantenmaximum. Die letzten 20 % prüfen rückwärtige Schuhneigung und Pitch-Abfall. |
| Edging | 30 % | Außenkantenwinkel, Zeit bis 80 %, Progression, zusätzlicher Winkelweg und Lastaufbau aus g. Geschätzter Kantengriff ab 55 % des Maximums, mindestens 10° und 1,08 g. Negative Zeit liegt vor der geschätzten Falllinie. Querneigungswechsel, ersatzweise halber integrierter Gierweg oder zeitliche Mitte, dienen als Referenz. |
| Rotary | 25 % | Kantenähnlichkeit, Roll- und Gierunterschied, integrierte relative Gierbewegung und geglätteter Quer-Ruck. A-Frame, möglicher Pflug und Drift sind Indizien. |
| Rhythm | 15 % | 60 % Dauer relativ zum Median der bis zu fünf vorherigen Schwünge, 40 % Kantenwechselzeit. Bei nur einem Messwert zählt dieser voll. Ohne beide Werte startet die Dimension neutral bei 50. |

Es gibt keine Drucksensoren oder direkte Messung des Schräglaufwinkels. Ein konstanter Pflug ohne relative Gierbewegung kann unerkannt bleiben. Der Zeitbezug der Falllinie hängt von GPS, Pistenmodell und Barometer ab.

### Kalibrierung und Schnee

Nach der Erstkalibrierung prüft die App getrennt pro Schuh ruhige Fenster über 2 s. Die Grenze 0,04 g wird als Standardabweichung des Beschleunigungsvektors interpretiert. Zusätzlich begrenzen Gyro- und Schwerewerte die Nachführung. Das EMA übernimmt 20 % des neuen Bias und bei nahezu aufrechter Haltung 20 % der Rollkorrektur. Die orthonormale Einbaumatrix bleibt auf 4° Rollkorrektur gegenüber der Ausgangsachse begrenzt. Die Nachführung läuft im Arbeitsspeicher. Bei größerer Verschiebung neu kalibrieren. Die synthetische Prüfung mit ±3° Versatz erreicht die Toleranz von ±0,5° nach 30 s. Das ist keine Aussage zur Genauigkeit bei −10 °C oder im Gelände.

Das rollierende Fenster speichert höchstens einen Energieeintrag pro 250 ms für 300 s je Abfahrt. Ab 40 gültigen Fenstern skalieren das 20. und 80. Perzentil der RMS-Energie die Startwerte. Begrenzung auf Faktor 0,65 bis 1,45 und Rückkehr zum Ausgangswert bei geringer Streuung. Die Eis-Empfindlichkeit multipliziert den normalisierten RMS vor der Hartschnee-Entscheidung.

## 88-Byte-Protokoll 2.1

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

### Separate Status-Characteristic 6D6F7303

Byte 0 Seite (0 links, 1 rechts), 1 Major, 2 Minor, 3 Temperatur als Int8, 4–5 Akkuspannung in mV, 6 Betriebszustand, 7 Fehlerbits (IMU, Akku, Flash), 8 Akkuschätzung in Prozent. Version 2.1 sendet neun Bytes. Der Decoder liest auch alte Acht-Byte-Statuspakete ohne Prozentwert.

## Geänderte Dateien seit 53b0d60

- `HANDOVER_TO_CLAUDE.md`
- `README_START_HIER.md`
- `cad/MORITZ_JLC3DP.zip`
- `cad/README.md`
- `cad/bottom.stl`
- `cad/export.ps1`
- `cad/mos_capsule.scad`
- `cad/out/assembly.stl`
- `cad/out/bottom.stl`
- `cad/out/report.json`
- `cad/out/top.stl`
- `cad/out/top_left.stl`
- `cad/out/top_right.stl`
- `cad/out/usb_flap.stl`
- `cad/preview.cpp`
- `cad/preview.ps1`
- `cad/preview_moritz.png`
- `cad/top.stl`
- `cad/top_left.stl`
- `cad/top_right.stl`
- `cad/usb_flap.stl`
- `cad/validate_cad.py`
- `firmware/build.ps1`
- `firmware/mos_fw/gatt.h`
- `firmware/mos_fw/mos_fw.ino`
- `firmware/out/MOS_LEFT.bin`
- `firmware/out/MOS_RIGHT.bin`
- `ios/Mos/App/AppModel.swift`
- `ios/Mos/App/MosApp.swift`
- `ios/Mos/App/SkiSession.swift`
- `ios/Mos/App/Theme.swift`
- `ios/Mos/Views/ActivityView.swift`
- `ios/Mos/Views/AnalysisStudio.swift`
- `ios/Mos/Views/CoachView.swift`
- `ios/Mos/Views/CrewView.swift`
- `ios/Mos/Views/HomeView.swift`
- `ios/Mos/Views/ReportView.swift`
- `ios/Mos/Views/RevisionView.swift`
- `ios/Mos/Views/RootView.swift`
- `ios/Mos/Views/SettingsView.swift`
- `ios/Mos/Views/SkiView.swift`
- `ios/Mos/Views/TrackRelief.swift`
- `ios/Packages/MosKit/Sources/MosBLE/Protocol.swift`
- `ios/Packages/MosKit/Sources/MosBLE/SensorManager.swift`
- `ios/Packages/MosKit/Sources/MosCoach/MosVoice.swift`
- `ios/Packages/MosKit/Sources/MosCoachCore/AdaptiveCoachAgent.swift`
- `ios/Packages/MosKit/Sources/MosCoachCore/PhraseBook.swift`
- `ios/Packages/MosKit/Sources/MosCoachCore/Programs.swift`
- `ios/Packages/MosKit/Sources/MosCoachCore/RunExport.swift`
- `ios/Packages/MosKit/Sources/MosCoachCore/RunJournal.swift`
- `ios/Packages/MosKit/Sources/MosFusion/AISwingClassifier.swift`
- `ios/Packages/MosKit/Sources/MosFusion/LinkHealth.swift`
- `ios/Packages/MosKit/Sources/MosFusion/Score.swift`
- `ios/Packages/MosKit/Sources/MosFusion/SessionEngine.swift`
- `ios/Packages/MosKit/Sources/MosFusion/Turns.swift`
- `ios/Packages/MosKit/Sources/MosMap/MosMapView.swift`
- `ios/Packages/MosKit/Sources/MosStore/Models.swift`
- `ios/Packages/MosKit/Sources/MosVideo/VideoOverlay.swift`
- `ios/Packages/MosKit/Tests/MosCoachCoreTests/CoachTests.swift`
- `ios/Packages/MosKit/Tests/MosCoachCoreTests/ProgramTests.swift`
- `ios/Packages/MosKit/Tests/MosCoachCoreTests/ResourceTests.swift`
- `ios/Packages/MosKit/Tests/MosFusionTests/AIClassifierTests.swift`
- `ios/Packages/MosKit/Tests/MosFusionTests/StickTests.swift`
- `ios/project.yml`
- `maps/mos_style.json`
