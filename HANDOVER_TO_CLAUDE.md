# Mo’s Ski Coach · Prüfübergabe Mittwoch, 23. Dezember 2026

## Stand der Auslieferung

Branch codex/ski-coach-atom. App 2.8 (10) auf 6bbef25. Firmware für M5StickC PLUS2 und Gehäuse M Λ L Luxury unverändert gegenüber 2.7. Lokal 82 Tests bestanden.

[GitHub Actions 50892537498](https://github.com/Albertustico/mos-ski-coach/actions/runs/50892537498) erfolgreich mit 84 Tests auf macOS. ios/out/Mos.ipa ist das bytegleiche unsignierte Artefakt für com.mos.skicoach, Gerätefamilien 1 und 2. ZIP-Integrität, Version, drei PMTiles-Karten, 425 Sprachtexte und 150 bytegleiche MP3s geprüft. Größe 42.484.331 Bytes. SHA-256 78b76af26da62adf138263a32c203bcd11db171f6c09a3afaf902d953ad1d058.

[Simulatorlauf 50892548435](https://github.com/Albertustico/mos-ski-coach/actions/runs/50892548435) auf iPhone 13 mini mit bestätigter Bewegungsfreigabe. 22 Debug-Startzustände unter ios/build/50892548435/view0.png bis view21.png. Lokaler interaktiver Vergleich mit den älteren Originalbildern unter ios/out/Vergleich-2.8.html. Private Bilddaten sind nicht im Repository.

[Videoabgleich mit Zeitmarken und offenen Punkten](docs/VIDEO_REVIEW.md). Änderungen seit 711b639 in ios/Mos/App/AppModel.swift, den Views ActivityView, SeasonShell, SegmentInspector, SkiPanel, SkiView und SkillLibrary, den MosKit-Dateien MosVoice, FlowCoach, Programs, SeasonSkills und ResourceTests sowie ios/project.yml. Zuerst mit den beiden Sensoren eine Abfahrt mit wechselnden Schwungarten prüfen. Danach Abschnittsauswahl, Audioziele, Liftansagen und das Wiederöffnen der Saisonwerte testen. Die älteren Abschnitte unten beschreiben den bisherigen Stand.

[Simulatorlauf 50848780492](https://github.com/Albertustico/mos-ski-coach/actions/runs/50848780492) auf iPhone 13 mini. MotionTests prüft die Core-Motion-Autorisierung vor der Serie. 22 Debug-Startzustände unter ios/build/50848780492/view0.png bis view21.png, lokale Gegenüberstellung in ios/out/Vergleich.html und Vergleich-1.jpg bis Vergleich-4.jpg. Private Referenzbilder bleiben außerhalb der Versionsverwaltung. Die Aufnahmen prüfen Darstellung und Berechtigungsstatus. Für die Funktionsprüfung reale Sensoren verwenden und die Navigation manuell durchgehen.

## Montage und Abnahme am Mittwoch

1. [Montageblatt](cad/JLC3DP_ORDER_GUIDE.md), [Materialtabelle](cad/MATERIALS.csv), [Vorschau](cad/preview_mal_luxury.png) und cad/MAL_JLC3DP_LUXURY.zip verwenden. Je Schuh fünf gemeinsame Teile plus ein Deckel. Die STL-Namen der älteren Varianten nicht mischen. Die in der letzten Vorgabe ergänzte 316L-Zunge nutzt die 2-mm-Nut für 1,5 mm Stahl und je 0,25 mm Spiel. 1,5 mm Nut ist nur eine Quellvariante für Blech. TPU-Klappe liegt unter JLC3DPs FDM-Mindestgröße, Harzbezeichnung und Finish vor Bestellung bestätigen lassen.
2. Scharnier, Taster und Verschluss am Prototyp prüfen. TPU-Klappe trocken betätigen. EPDM an Taster und Optik ausschneiden. Dichtigkeit ohne Elektronik testen. Den Clip auf 45-mm-Gurt mit einer Markierung unter wiederholter Last prüfen, danach Kälteversuch. Die Referenzbilder liefern keine Originalmaße oder Federkennlinien.
3. Jeweils passendes BIN flashen. BLINK, Synchronisation und Ruhesignale mit und ohne USB kontrollieren. ADC-Spannung, GPIO3 und Ladestrom an Netzteil und Computer über den ganzen Ladezyklus protokollieren. [Schaltplan Seite 6](https://m5stack.oss-cn-shenzhen.aliyuncs.com/resource/docs/static/pdf/static/en/core/M5StickC%20PLUS2.pdf#page=6) zeigt keine GPIO-Verbindung von CHRG oder STDBY. Die Firmware schätzt USB über drei hohe UART-RX-Proben am CH9102F und plausiblen Akkuwert. Bernstein pulsiert, nach 30 aufeinanderfolgenden 100-%-Schätzungen wird der Lichtleiter weißblau. Fehlanzeigen sind möglich. Eine belastbare Ladeende-Meldung erfordert unabhängige Rückmeldung. In verbundener Ruhe blinkt Eisblau alle fünf Sekunden kurz. Bei aktiver Bewegung im Stream bleibt die Anzeige dunkel. Der Schlitz liegt über dem TFT statt der roten G19-LED.
4. App mit beiden Sensoren prüfen. ESP32-Chipwerte separat gegen Referenzfühler an Akku und Luft messen. Der ESP32 kann durch eigene Abwärme deutlich wärmer sein. Temperaturregelung ist ein Versuch und keine Freigabe für −10 °C. Unter 4 °C Chiptemperatur, >25 % Akkuschätzung und 12 Sekunden Stillstand erlauben plausible IMU- und Spannungswerte kurze CPU-Last und schwaches Backlight. Ende bei 7 °C, unzulässigen Bedingungen oder nach 20 Sekunden. Sperrzeit 40 Sekunden. Leistung, BLE-Jitter und Entladung messen. 0,3 W sind nicht nachgewiesen. Im Light-Sleep keine kontinuierliche Temperaturmessung. Das Programm kann den TP4057 nicht abschalten. Nur bei zulässiger Zelltemperatur laden, keine Freigabe anhand des Chipwerts. [Allgemeine Li-Ion-Hinweise](https://eu.industrial.panasonic.com/sites/default/pidseu/files/downloads/files/panasonic_li-ion_handbook.pdf).

## Firmware
Das neue Mahony-Gewicht nutzt unitWeight aus ROUND2_REFERENCE.hpp für Normfehler und Ruck. Die übrige Firmware behält den bisherigen Sensorpfad. Beide BIN-Dateien sind vollständige Flash-Images. Die 17,6 mm breite Scharnierbaugruppe und die M2 × 20 mm für den geänderten Boden am Muster nachmessen. $fn 240, 2,6 mm Ösenwand, 0,4 mm Schattenfuge, 0,35 mm Nockenüberdeckung. Die Tasche nimmt 15 × 15 × 3 mm Stahl mit ca. 5,4 g auf. 15 g passen bei dieser Dichte nicht hinein. Die sieben Netze und die Schwenkpositionen sind digital geprüft. Keine Freigabe für Temperatur, Dichtheit oder Last.
Arduino CLI esp32:esp32:m5stack_stickc_plus2 mit M5GFX, firmware/build.ps1. C++-Tests zu Mahony, Bias, Energiesparlogik, Thermogrenzen, Lichtsteuerung, Vibrationsindex und Paketlayout bestanden. Vollständige Images mit 8.388.608 Bytes ab 0x0, Bootloader und Applikationskennung geprüft. SHA-256 in firmware/out

- MOS_LEFT.bin · 37221d991f8297ce2cf59a70279c8c7458a11868a8f2cf9c20fc0db7219b0e60
- MOS_RIGHT.bin · 8a08ef8d47a25460f6c618754327c442f77b78d02f56fe96ad2b973c98813c58

GPIO4 hält die Versorgung. Die MPU6886 an 0x68 nutzt SDA21/SCL22. 400-Hz-Abfrage der 1-kHz-Quelle. Nach 12 Sekunden niedriger Dynamik 10-Hz-Stream. Nach drei Minuten Stillstand Light-Sleep mit 80-ms-Abfrage, sofern weder USB-Hinweis noch Thermozyklus vorliegen.

## Oberfläche der Version 2.6

Die 22 Referenzbilder dienten als Vorlage. Helle Startoberfläche mit You, Activity, Community und Coach sowie separater Aufnahmetaste. Die tieferen Analyse-, Sensor- und Trainingsansichten behalten die dunkle Glasoptik. Die [Coaching-Beschreibung](https://getcarv.com/coaching) und der [App Store](https://apps.apple.com/us/app/carv-digital-ski-coach/id1238683093) dienen zur Einordnung der Funktionen. Verdeckte Pro-Ansichten und proprietäre Messverfahren sind aus den Bildern nicht rekonstruierbar. Die Funktionen sind lokal implementiert, ohne Carv-Zugang, Abo oder Kontodaten. Die App startet keine Kartendownloads. Die eingebettete SkiWelt und frühere lokale Karten stehen zur Verfügung.

You zeigt das Profil. Mit dem Avatar ein Foto wählen, mit der Wertung die Übersicht öffnen. Activity → View Activity führt zur Analyse, Community zur lokalen Crew und Coach → Open Coach zu den Programmen. In der Karte öffnet die Zeile Activity das Messcockpit. Das Profil enthält Name, Bildauswahl, gespeicherte Skitage, Höhenmeter und die letzten 20 gewerteten Läufe im Diagramm. Die Historie unter Analyse hat keine solche Begrenzung. Crew tauscht Dateien lokal aus. Alte Crew-Dateien verwenden denselben Schlüssel msi für einen früheren Index. Für Vergleiche neu exportieren.

Die dunklen Detailansichten nutzen #06080B als Hintergrund, Weiß und #38BDF8 für Messwerte, 26 pt Radius und 0,5 pt Kontur. Auf dem Gerät mit Dynamic Type, Bewegungsreduktion und Instruments prüfen. 60 FPS und Sideloadly-Installation wurden nicht am Gerät nachgewiesen.

## Neue Funktionen und Abnahme

- Auf den Ski:IQ im Lauf oder auf einen Schwung in Timeline oder Karte tippen. GPS-Positionen werden aus der Spur interpoliert. Ohne passende GPS-Daten die Timeline nutzen. Vier Teilwerte und zwölf Kennzahlen zeigen Primary Focus, persönliche Spaltenbestwerte und die Messwerte der höchsten Gesamtwertung. Die vier Teilwerte stammen aus dem lokalen Modell. Nicht alle zwölf Anzeigewerte sind direkte Eingangsgrößen.
- Outside Ski Pressure Proxy schätzt die Lastverteilung aus Beschleunigung. Turn Shape nutzt die Kantenbewegung. Upper/Lower Body Separation benötigt vor START die Einstellung für das fest am Oberkörper getragene iPhone. Die Drehänderung ist relativ zu den Schuhen. Bei fehlenden Daten keinen Ersatzwert unterstellen. Barometer und Aktivitätserkennung bei Gehen, Lift und Fahrt testen.
- Analyse während der Aufzeichnung öffnet die Telemetrie-Kamera. Hochformatfilm ohne Ton, HUD beim Export eingebrannt. Zugriff auf Kamera und Fotos prüfen, Zeitabgleich mit echtem Material kontrollieren. AirDrop über Dateien oder Fotos öffnen. Die Aufnahmezeit synchronisiert die Spur, der Versatz korrigiert unterschiedliche Geräteuhren. Bei fehlender Zeit den Start manuell prüfen.
- Einstellungen bieten US-englische Systemstimmen für dynamische Zahlen und Text. Sperrbildschirm über Now Playing einschalten. Play/Pause öffnet in Ruhe die Fragefunktion oder übernimmt das angebotene Training, während der Fahrt schaltet es stumm, Weiter setzt einen Zeitmarker, Zurück wechselt den Modus. Medienzuordnung mit AirPods und Spotify testen. Die Anzeige hängt von iOS ab. Kurzbefehle für Start, Score und Flow sowie haptische Rückmeldungen auf unterstützten Geräten testen.
- Die Standard-IPA enthält keine HealthKit-Berechtigung. Für automatischen Export im Verzeichnis ios mit xcodegen generate --spec health.yml ein separates Projekt erzeugen und mit [HealthKit-Berechtigung](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.healthkit) signieren. Dann in Einstellungen freigeben. Workout downhillSkiing pro abgeschlossener Sitzung mit Distanz und Abstieg. Optionale Energie aus 4,3 MET abzüglich 1 MET Ruheumsatz während der Abfahrten nach [Compendium 19150](https://pacompendium.com/winter-activities/). Separaten Build, Erlaubnisentzug und tatsächlichen Health-Eintrag am Gerät prüfen.

Analyse zeigt pro Lauf die maximalen Kantenwinkel und die RMS-Winkeldifferenz je Schwung, sofern mindestens zwei geeignete Messwerte vorliegen. Kleinere RMS-Werte bedeuten ähnlichere Winkel. Die Höhenkurve bleibt zum Spulen bedienbar. Für Mittwoch auf iPhone 13 mini und iPad mit echten Sensoren prüfen, insbesondere Vorzeichen beim Kippen, Akkuwerte, lesbare Zahlen, Wechsel aller sechs Modi und Bildrate mit Instruments. 60 FPS sind ein Ziel, kein Messwert.

Farbcodierte GPS-Spur, 3D-Ansicht und Video-Overlay übernehmen die neue Palette. In Analyse zeigt die Karte für 0, 30, 50 und 70 Grad zunehmende Helligkeit. Im Geschwindigkeitsmodus gilt dieselbe Skala für km/h. Schmale Displays verkleinern die monospazierten Zahlen bei Bedarf. Breite Anzeigen begrenzen die Cockpitspalte auf 760 pt. Referenzwerte werden je Programm getrennt gespeichert. Vorherige Läufe bleiben erhalten, die neue Vergleichsreihe startet je Modus neu.

## Bedienung

- Das Messcockpit zeigt die Messquelle, Aufnahme und Programm. Bei zwei Sticks Skischuhe wählen. Fünf Sekunden ruhig stehen. Zum Test der Zuordnung nach START im Stand unter Einstellungen die Seitenprüfung wählen und ausschließlich links bewegen. Ein deutlich größeres rechtes Gyrosignal sperrt die Wertung bis zur erfolgreichen Wiederholung in dieser Sitzung. BLE-Name und Seitenbyte werden zusätzlich abgeglichen. Der Bewegungstest ist freiwillig. Allein aus symmetrischem Stand ist eine physische Vertauschung nicht ableitbar. Die Achsenkalibrierung benötigt anschließend Fahrt.
- Analyse enthält Verlauf, Karte, Profil, farbige Spur, 3D-Spur, Video und lokale Exporte. Timeline & Export legt Schnitt oder Verbindung zum nächsten Lauf derselben Sitzung als lokale Revision ab. Die Karte und die Dateien verwenden diese Fassung. Der JSON-Block summary enthält die ursprüngliche Gesamtwertung. Schnitte ordnen Kurven über ihren Startzeitpunkt zu. Originale bleiben unverändert. Ohne GPS wird kein GPX erzeugt.
- Im Lauf öffnet „Video mit Kurvenmarkern“ den manuellen Abgleich. Erstes Kurvenbild suchen, Marker darauf setzen, Versatz feinjustieren. Zwei Punkte bilden eine Linie, der dritte einen Winkel am zweiten Punkt. Die Zeichnung ist eine temporäre Ansicht. 0,25× und 0,5× sowie Vergleich mit zweitem Clip sind verfügbar. Die Vision-Winkel hängen von der Perspektive ab. Aufnahmen vor Verlassen des Studios sichern.
- Track bleibt stumm. Chairlift Chats startet mit Lift-Feedback, auf Wunsch kommen Hinweise mit mindestens 90 s Abstand hinzu. Skills Training, Active Coach und Turn Monitor ergänzen die fünf Hauptprogramme. Zusatzprogramme sind separat erreichbar.

### Audio und Dialog

Die acht Blöcke umfassen 545,515 s. tools/slice_voice_blocks.py prüft die Aufnahme-Hashes und sucht um die Wortanker in tools/voice_blocks.json nach Stille. Python, NumPy und FFmpeg werden benötigt. Die 425 Zeilen stammen aus der gelieferten Datei mit „420“ im Namen. Unter ios/Mos/Resources/Voice liegen 150 MP3s und english.json. 275 Texte laufen über en-US. Alle 150 Dateien wurden vollständig dekodiert und auf Dauer und Signal geprüft. Noch offen sind die Hörprobe und die Abstimmung unterschiedlicher Stimmen. Die Originalblöcke bleiben lokal.

LiftReview verknüpft Score und Trend, Stärke, Schwerpunkt mit Messwert und ein Angebot. LiftBuilder verwendet bei passenden Merkmalen den DebriefCueRouter mit sum_025, sum_034, sum_037 oder sum_059. Für Zahlen und sonstige Aussagen dient TTS. OfflineCoach liefert Median und Auswahlregeln. Das Forschungsmodell für langfristige Signifikanz verlangt unabhängig kalibrierte Zielprofile und bleibt ohne diese deaktiviert. Die Vorfahrt ist eine numerische Vergleichsbasis, kein Nachweis einer Ursache.

Die Mikrofontaste oder ein von iOS zugestelltes Medienkommando öffnet in Ruhe maximal sechs Sekunden deutsche On-Device-Erkennung. Deutsches Sprachmodell auf dem Gerät installieren. Fragen nach der letzten Abfahrt, linkem oder rechtem Maximalwinkel, Wertungsrückgang, Training und Sensorwärme prüfen. „Ja“ im Zuhörfenster oder ein Medientipp übernimmt ein Angebot. Kein dauerhaft offenes Mikrofon. Spotify, AirPods-Routing, duckOthers und die drei synthetischen Offline-Loops am Gerät testen.

Das Fahrerprofil skaliert das Active-Coach-Ziel. Die ersten zehn gültigen Schwünge liefern den Median je Säule. Der niedrigste oder der gewählte Wert bestimmt das Ziel, maximal 97. Nach 10, 20 und 30 Treffern in Serie steigt das Ziel einmal pro Stufe um einen Punkt. Ein Fehler löscht die Serie, ein neuer Lauf setzt die Stufen zurück. Die lokale Bestenliste speichert keine fremden Konten. Saisonbeginn ist der 1. Juli, die Clubschwelle 120. Der High-Angle-Test nutzt 45 Grad, Parallelität, Schätzklasse und Kantenbewegung als Rutschindikatoren. Das Symmetrieabzeichen verwendet die Kantenähnlichkeit.

Die Terrainanzeige nutzt FFT, Energie, Nulldurchgänge, Lastschwankungen und Hangneigung. Die Entlastung reduziert bei ausreichender Klassifikationssicherheit das Defizit in Edging und Rotary um bis zu 12 %. Diese Parameter sind heuristisch. Das Ausklammern von Stillstand und Aufprall mit Stillstand ist eine Wertungsregel. Es gibt keinen Notruf. Mit annotierten Abfahrten, Pausen, Sensorabbrüchen und unruhigem Schnee prüfen.

## Eigene Programme

1. Die Kontextreferenz benötigt mindestens zehn bewertbare Kurven, mindestens 95 % gültige Kurven und einen dominierenden Kontext aus Schwungtyp, Oberfläche und Steilheitsklasse. Erste Referenz und vorheriger vergleichbarer Lauf sind lokal versioniert. Die Referenz bleibt beim Folgevergleich erhalten.
2. Monitor nennt eine gewählte Größe. Synchronität kombiniert die RMS-Differenz der Rollwinkel mit der Differenz interpolierter Nulldurchgänge. Fehlende Übergänge bleiben unbekannt. Die Rotation ist mittlere absolute Giergeschwindigkeit der Schuhe. Neue Ansagen ersetzen ältere.
3. Training bietet sechs Übungen mit je 20 direkt auswählbaren Stufen. Javelin Turns prüft die Längsneigung und Railroad Tracks prüft Kantenähnlichkeit und frühes Aufkanten. Die Kriterien für Outside Ski Drill, Carving Leapers, Pivot Slips und Thousand Steps sind Winkelabweichung, Übergangsversatz, parallele Drehbewegung und Rhythmus. 16 von 20 gültigen Treffern erhöhen die Stufe bis 20. Unbekannte Ergebnisse verändern das Fenster nicht. Das bisherige lokale Lernprofil läuft ergänzend.
4. Skiing to the Beat erfasst fünf vollständige Perioden zwischen sechs Wechseln. Alle Perioden müssen innerhalb von 10 % um den Median liegen. AVAudioEngine plant jeweils den nächsten Ton relativ zum letzten Übergang mit geschätzter Ausgabelatenz. Die Abweichung ist 100 × (Median(T/Dauer) − 1). Eine Pause verwirft den Takt. Positive Abweichung entspricht höherer Frequenz. Die tatsächliche Phasenlage mit AirPods am Gerät messen.
5. Challenges startet mit der ersten passenden Carving-Kurve, zählt 3–2–1 und misst 30 Sekunden auf monotoner Uhr. Bestwert ist der Anteil der Perioden innerhalb von 10 % des Medians bei mindestens fünf Kurven. Geschwindigkeit und Kurvenzahl bringen keine Bonuspunkte.
6. Season Restart verwendet eine eigene Referenz ab sechs gültigen Kurven.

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

## Geänderte Dateien seit b581440

Die vollständige Liste einschließlich aller MP3s liefert `git diff --name-only b581440 HEAD`. Die neuen Integrationspunkte sind AppModel, VoiceCommandEngine, MosVoice, IOSDucking, FlowCoach, OfflineCoach, DebriefCueRouter, AdaptiveRhythm, ContextScore, SessionEngine, AISwingClassifier, Programs, AngleCanvas, TelemetryProjection, RiderWall, SeasonShell, SkiView, ActivityView, Instruments, SettingsView und VideoView. Dazu kommen ResourceTests, AIClassifierTests, die Projektversion, der iOS-Workflow, der Audio-Slicer mit beiden Katalogen, mahony.h und ROUND2_REFERENCE.hpp mit beiden Flash-Images sowie die CAD-Quellen, Prüfdaten, Netze, Archive und Renderings.
