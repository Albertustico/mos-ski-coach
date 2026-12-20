# Mo’s Ski Coach · Prüfübergabe Mittwoch, 23. Dezember 2026

## Stand der Auslieferung

Branch codex/ski-coach-atom, Basis 91500d8. App 2.5 (7), Firmware 2.2 und Gehäuse M Λ L Pro unverändert gegenüber der Basis. Nur das eigenständige iOS-Projekt und diese Dokumentation wurden geändert. [GitHub Actions 50670945530](https://github.com/Albertustico/mos-ski-coach/actions/runs/50670945530) auf bcc3bc3 erfolgreich. 77 Tests der Pakete MosCoachCore und MosFusion ohne Fehler. Der Dokumentationscommit überspringt den Build.

ios/out/Mos.ipa stammt bytegleich aus dem Workflow. Unsigniert für Sideloadly, com.mos.skicoach, Gerätefamilien 1 und 2, 35481494 Bytes. ZIP-Integrität, Version und drei PMTiles-Karten geprüft. SHA-256 4059c8785c3caced347e9f7d0e2ac622283f262be702b1cc41e8672e6488fbe4.

[Simulatorlauf 50671247900](https://github.com/Albertustico/mos-ski-coach/actions/runs/50671247900) erfolgreich. Acht Screenshots lokal unter ios/build/50671247900. Sichtprüfung von Startkarte, iPhone-Demo, leerer Analyse und Coach. Der Bewegungsdialog verdeckt vier weitere Ansichten teilweise. Beim nächsten Test Bewegung erlauben und den Schwunginspektor mit realen Schuhdaten prüfen.

## Montage und Abnahme am Mittwoch

1. [Montageblatt](cad/README.md), [Materialtabelle](cad/MATERIALS.csv), [Vorschau](cad/preview_mal_exploded.png) und cad/MAL_JLC3DP_PRO.zip verwenden. Je Schuh fünf gemeinsame Teile plus ein Deckel. Die STL-Namen der älteren Varianten nicht mischen. Die in der letzten Vorgabe ergänzte 316L-Zunge nutzt die 2-mm-Nut für 1,5 mm Stahl und je 0,25 mm Spiel. 1,5 mm Nut ist nur eine Quellvariante für Blech. TPU-Klappe liegt unter JLC3DPs FDM-Mindestgröße, Harzbezeichnung und Finish vor Bestellung bestätigen lassen.
2. Scharnier, Taster und Verschluss am Prototyp prüfen. TPU-Klappe trocken betätigen. EPDM an Taster und Optik ausschneiden. Dichtigkeit ohne Elektronik testen. Den Clip auf 45-mm-Gurt mit einer Markierung unter wiederholter Last prüfen, danach Kälteversuch. Die Referenzbilder liefern keine Originalmaße oder Federkennlinien.
3. Jeweils passendes BIN flashen. BLINK, Synchronisation und Ruhesignale mit und ohne USB kontrollieren. ADC-Spannung, GPIO3 und Ladestrom an Netzteil und Computer über den ganzen Ladezyklus protokollieren. [Schaltplan Seite 6](https://m5stack.oss-cn-shenzhen.aliyuncs.com/resource/docs/static/pdf/static/en/core/M5StickC%20PLUS2.pdf#page=6) zeigt keine GPIO-Verbindung von CHRG oder STDBY. Die Firmware schätzt USB über drei hohe UART-RX-Proben am CH9102F und plausiblen Akkuwert. Bernstein pulsiert, nach 30 aufeinanderfolgenden 100-%-Schätzungen wird der Lichtleiter weißblau. Fehlanzeigen sind möglich. Eine belastbare Ladeende-Meldung erfordert unabhängige Rückmeldung. In verbundener Ruhe blinkt Eisblau alle fünf Sekunden kurz. Bei aktiver Bewegung im Stream bleibt die Anzeige dunkel. Der Schlitz liegt über dem TFT statt der roten G19-LED.
4. App mit beiden Sensoren prüfen. ESP32-Chipwerte separat gegen Referenzfühler an Akku und Luft messen. Der ESP32 kann durch eigene Abwärme deutlich wärmer sein. Temperaturregelung ist ein Versuch und keine Freigabe für −10 °C. Unter 4 °C Chiptemperatur, >25 % Akkuschätzung und 12 Sekunden Stillstand erlauben plausible IMU- und Spannungswerte kurze CPU-Last und schwaches Backlight. Ende bei 7 °C, unzulässigen Bedingungen oder nach 20 Sekunden. Sperrzeit 40 Sekunden. Leistung, BLE-Jitter und Entladung messen. 0,3 W sind nicht nachgewiesen. Im Light-Sleep keine kontinuierliche Temperaturmessung. Das Programm kann den TP4057 nicht abschalten. Nur bei zulässiger Zelltemperatur laden, keine Freigabe anhand des Chipwerts. [Allgemeine Li-Ion-Hinweise](https://eu.industrial.panasonic.com/sites/default/pidseu/files/downloads/files/panasonic_li-ion_handbook.pdf).

## Firmware

Arduino CLI esp32:esp32:m5stack_stickc_plus2 mit M5GFX, firmware/build.ps1. C++-Tests zu Mahony, Bias, Energiesparlogik, Thermogrenzen, Lichtsteuerung, Vibrationsindex und Paketlayout bestanden. Vollständige Images mit 8.388.608 Bytes ab 0x0, Bootloader und Applikationskennung geprüft. SHA-256 in firmware/out

- MOS_LEFT.bin · 8f587dac2f8f8b13215194147322979539a5433db2b99b9b2be8cbe3dbbb0717
- MOS_RIGHT.bin · c9a1a6c6aa24fd665ed0a31bec223ec4202ff227cc59fa9b7ed91a2fb80aca1a

GPIO4 hält die Versorgung. Die MPU6886 an 0x68 nutzt SDA21/SCL22. 400-Hz-Abfrage der 1-kHz-Quelle. Nach 12 Sekunden niedriger Dynamik 10-Hz-Stream. Nach drei Minuten Stillstand Light-Sleep mit 80-ms-Abfrage, sofern weder USB-Hinweis noch Thermozyklus vorliegen.

## Oberfläche der Version 2.5

Die 22 Referenzbilder dienten als Vorlage. Die drei Tabs Ski, Analyse und Coach und die dunkle Glasoptik weichen von der hellen Referenz ab. Verdeckte Pro-Ansichten und proprietäre Messverfahren sind aus den Bildern nicht rekonstruierbar. Die Funktionen sind lokal implementiert, ohne Carv-Zugang, Abo oder Kontodaten. Die App startet keine Kartendownloads. Die eingebettete SkiWelt und frühere lokale Karten stehen zur Verfügung.

Ski öffnet vor START die Karte mit Profilbild. Das Profil enthält Name, Bildauswahl, gespeicherte Skitage, Höhenmeter und die letzten 20 gewerteten Läufe im Diagramm. Die Historie unter Analyse hat keine solche Begrenzung. Crew tauscht Dateien lokal aus. Alte Crew-Dateien verwenden denselben Schlüssel msi für einen früheren Index. Für Vergleiche neu exportieren.

Die Glasflächen nutzen #06080B als Hintergrund, Weiß und #38BDF8 für Messwerte, 26 pt Radius und 0,5 pt Kontur. Auf dem Gerät mit Dynamic Type, Bewegungsreduktion und Instruments prüfen. 60 FPS und Sideloadly-Installation wurden nicht am Gerät nachgewiesen.

## Neue Funktionen und Abnahme

- Auf den Ski:IQ im Lauf oder auf einen Schwung in Timeline oder Karte tippen. GPS-Positionen werden aus der Spur interpoliert. Ohne passende GPS-Daten die Timeline nutzen. Vier Teilwerte und zwölf Kennzahlen zeigen Primary Focus, persönliche Spaltenbestwerte und die Messwerte der höchsten Gesamtwertung. Die vier Teilwerte stammen aus dem lokalen Modell. Nicht alle zwölf Anzeigewerte sind direkte Eingangsgrößen.
- Outside Ski Pressure Proxy schätzt die Lastverteilung aus Beschleunigung. Turn Shape nutzt die Kantenbewegung. Upper/Lower Body Separation benötigt vor START die Einstellung für das fest am Oberkörper getragene iPhone. Die Drehänderung ist relativ zu den Schuhen. Bei fehlenden Daten keinen Ersatzwert unterstellen. Barometer und Aktivitätserkennung bei Gehen, Lift und Fahrt testen.
- Analyse während der Aufzeichnung öffnet die Telemetrie-Kamera. Hochformatfilm ohne Ton, HUD beim Export eingebrannt. Zugriff auf Kamera und Fotos prüfen, Zeitabgleich mit echtem Material kontrollieren. Für bestehende Videos bleibt der manuelle Abgleich.
- Einstellungen bieten deutsche Systemstimmen und JARVIS. Sperrbildschirm über Now Playing einschalten. Play/Pause steuert die Stimme, Weiter setzt einen Zeitmarker, Zurück wechselt den Modus. Medienzuordnung mit AirPods und Spotify testen. Die Anzeige hängt von iOS ab. Kurzbefehle für Start, Score und Flow sowie haptische Rückmeldungen auf unterstützten Geräten testen.
- Die Standard-IPA enthält keine HealthKit-Berechtigung. Für automatischen Export im Verzeichnis ios mit xcodegen generate --spec health.yml ein separates Projekt erzeugen und mit [HealthKit-Berechtigung](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.healthkit) signieren. Dann in Einstellungen freigeben. Workout downhillSkiing pro abgeschlossener Sitzung mit Distanz und Abstieg. Optionale Energie aus 4,3 MET abzüglich 1 MET Ruheumsatz während der Abfahrten nach [Compendium 19150](https://pacompendium.com/winter-activities/). Separaten Build, Erlaubnisentzug und tatsächlichen Health-Eintrag am Gerät prüfen.

Analyse zeigt pro Lauf die maximalen Kantenwinkel und die RMS-Winkeldifferenz je Schwung, sofern mindestens zwei geeignete Messwerte vorliegen. Kleinere RMS-Werte bedeuten ähnlichere Winkel. Die Höhenkurve bleibt zum Spulen bedienbar. Für Mittwoch auf iPhone 13 mini und iPad mit echten Sensoren prüfen, insbesondere Vorzeichen beim Kippen, Akkuwerte, lesbare Zahlen, Wechsel aller sechs Modi und Bildrate mit Instruments. 60 FPS sind ein Ziel, kein Messwert.

Farbcodierte GPS-Spur, 3D-Ansicht und Video-Overlay übernehmen die neue Palette. In Analyse zeigt die Karte für 0, 30, 50 und 70 Grad zunehmende Helligkeit. Im Geschwindigkeitsmodus gilt dieselbe Skala für km/h. Schmale Displays verkleinern die monospazierten Zahlen bei Bedarf. Breite Anzeigen begrenzen die Cockpitspalte auf 760 pt. Referenzwerte werden je Programm getrennt gespeichert. Vorherige Läufe bleiben erhalten, die neue Vergleichsreihe startet je Modus neu.

## Bedienung

- Ski zeigt die Messquelle, Aufnahme und Programm. Bei zwei Sticks Skischuhe wählen. Fünf Sekunden ruhig stehen. Zum Test der Zuordnung nach START im Stand unter Einstellungen die Seitenprüfung wählen und ausschließlich links bewegen. Ein deutlich größeres rechtes Gyrosignal sperrt die Wertung bis zur erfolgreichen Wiederholung in dieser Sitzung. BLE-Name und Seitenbyte werden zusätzlich abgeglichen. Der Bewegungstest ist freiwillig. Allein aus symmetrischem Stand ist eine physische Vertauschung nicht ableitbar. Die Achsenkalibrierung benötigt anschließend Fahrt.
- Analyse enthält Verlauf, Karte, Profil, farbige Spur, 3D-Spur, Video und lokale Exporte. Timeline & Export legt Schnitt oder Verbindung zum nächsten Lauf derselben Sitzung als lokale Revision ab. Die Karte und die Dateien verwenden diese Fassung. Der JSON-Block summary enthält die ursprüngliche Gesamtwertung. Schnitte ordnen Kurven über ihren Startzeitpunkt zu. Originale bleiben unverändert. Ohne GPS wird kein GPX erzeugt.
- Im Lauf öffnet „Video mit Kurvenmarkern“ den manuellen Abgleich. Erstes Kurvenbild suchen, Marker darauf setzen, Versatz feinjustieren. Zwei Punkte bilden eine Linie, der dritte einen Winkel am zweiten Punkt. Die Zeichnung ist eine temporäre Ansicht. 0,25× und 0,5× sowie Vergleich mit zweitem Clip sind verfügbar. Die Vision-Winkel hängen von der Perspektive ab. Aufnahmen vor Verlassen des Studios sichern.
- Coach enthält die sechs Modi. Free Ski startet ohne Technikansage auf der Piste, Standard „Nur Lift“. Live-Töne und Monitor sind für gezielt gewählte Programme separat abschaltbar. Deutsche Systemstimme, voicePrompt und Ducking. 90 Sekunden Abstand für Briefings und identische Statusmeldungen. Aktive Übungen, manuelle Fragen und unterschiedliche Systemzustände sind davon ausgenommen. Der vorgegebene Abschlusswortlaut nennt „Runs“, erreichbar über Analyse. Offline-Sprachfragen benötigen das installierte deutsche Sprachmodell. Die mitgelieferten Karten decken die bisherige Region ab.

## Eigene Programme

1. Free Ski benötigt mindestens zehn bewertbare Kurven, mindestens 95 % gültige Kurven und einen dominierenden Kontext aus Schwungtyp, Oberfläche und Steilheitsklasse. Erste Referenz und vorheriger vergleichbarer Lauf sind lokal versioniert. Die Referenz bleibt beim Folgevergleich erhalten. Bei unbekanntem Kontext fehlt die Technikempfehlung.
2. Monitor nennt eine gewählte Größe. Synchronität kombiniert die RMS-Differenz der Rollwinkel mit der Differenz interpolierter Nulldurchgänge. Fehlende Übergänge bleiben unbekannt. Die Rotation ist mittlere absolute Giergeschwindigkeit der Schuhe. Neue Ansagen ersetzen ältere.
3. Training bietet sechs Übungen mit je 20 direkt auswählbaren Stufen. Javelin Turns prüft die Längsneigung und Railroad Tracks prüft Kantenähnlichkeit und frühes Aufkanten. Die Kriterien für Outside Ski Drill, Carving Leapers, Pivot Slips und Thousand Steps sind Winkelabweichung, Übergangsversatz, parallele Drehbewegung und Rhythmus. 16 von 20 gültigen Treffern erhöhen die Stufe bis 20. Unbekannte Ergebnisse verändern das Fenster nicht. Das bisherige lokale Lernprofil läuft ergänzend.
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

Jede Dimension hat 0 bis 100 Punkte. Der lokale Ski:IQ reicht von 0 bis 160 und ist die gerundete gewichtete Summe multipliziert mit 1,6. Der Laufwert entsteht aus den mittleren Teilwerten aller bewerteten Schwünge.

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

## 88-Byte-Protokoll, unverändert seit 2.1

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

Byte 0 Seite (0 links, 1 rechts), 1 Major, 2 Minor, 3 Temperatur als Int8, 4–5 Akkuspannung in mV, 6 Betriebszustand, 7 Fehlerbits (IMU, Akku, Flash), 8 Akkuschätzung in Prozent. Version 2.2 sendet wie 2.1 neun Bytes. Byte 3 ist nun der ESP32-Chipwert, −128 steht für nicht verfügbar. Ältere Geräte melden die IMU. Das Cockpit zeigt beide Quellen getrennt je Schuh. Status alle fünf Sekunden. Der Decoder liest auch alte Acht-Byte-Statuspakete ohne Prozentwert.

## Geänderte Dateien seit 91500d8

- HANDOVER_TO_CLAUDE.md
- ios/Health.entitlements
- ios/Mos/App/AppModel.swift
- ios/Mos/App/MosApp.swift
- ios/Mos/App/SkiSession.swift
- ios/Mos/App/Theme.swift
- ios/Mos/Views/ActivityView.swift
- ios/Mos/Views/AnalysisStudio.swift
- ios/Mos/Views/CoachDevice.swift
- ios/Mos/Views/CrewView.swift
- ios/Mos/Views/HealthExport.swift
- ios/Mos/Views/HomeView.swift
- ios/Mos/Views/RiderProfile.swift
- ios/Mos/Views/RootView.swift
- ios/Mos/Views/SettingsView.swift
- ios/Mos/Views/SkiIQ.swift
- ios/Mos/Views/SkiView.swift
- ios/Mos/Views/TelemetryCamera.swift
- ios/Mos/Views/VideoView.swift
- ios/Packages/MosKit/Sources/MosCoach/MosVoice.swift
- ios/Packages/MosKit/Sources/MosCoachCore/AdaptiveCoachAgent.swift
- ios/Packages/MosKit/Sources/MosCoachCore/PhraseBook.swift
- ios/Packages/MosKit/Sources/MosCoachCore/Programs.swift
- ios/Packages/MosKit/Sources/MosFusion/SessionEngine.swift
- ios/Packages/MosKit/Sources/MosFusion/TurnQuality.swift
- ios/Packages/MosKit/Sources/MosFusion/Turns.swift
- ios/Packages/MosKit/Sources/MosMap/MapDownloader.swift
- ios/Packages/MosKit/Sources/MosMap/MosMapView.swift
- ios/Packages/MosKit/Sources/MosVideo/VideoOverlay.swift
- ios/Packages/MosKit/Tests/MosCoachCoreTests/CoachTests.swift
- ios/Packages/MosKit/Tests/MosCoachCoreTests/ProgramTests.swift
- ios/health.yml
- ios/project.yml
