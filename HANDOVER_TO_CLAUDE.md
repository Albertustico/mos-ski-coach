# Mo’s Ski Coach · Übergabe für Mittwoch, 23. Dezember 2026

## Stand und Umfang

Eigenständige App auf `codex/ski-coach-atom`, Basis `origin/claude/ski-phone` bei `aa7eaca`. Der Ausgangsordner stand auf `claude/mos-suite` bei `7f1f21b`. Dieser Branch und main blieben unverändert. `backup_pre_98.zip` sichert den lokalen Zustand vor dem Branchwechsel inklusive Git und lokaler Ausgaben. CRC-Test bestanden. Das Archiv bleibt lokal. Vorhandenes `dist/` gehört zum früheren Arbeitsstand und ist keine Quelle für diese IPA.

Die neue Hardware ersetzt den nRF52-Aufbau. Frühere UF2-Dateien und ältere Einkaufs- und Flash-Anleitungen gelten nicht für den ATOM. Offlinekarten und vorhandene Sprachaufnahmen blieben unverändert. Der Handy-Modus bleibt verfügbar.

## GitHub Actions und Mos.ipa

[macOS-Lauf 50607546131](https://github.com/Albertustico/mos-ski-coach/actions/runs/50607546131) für `a9e42c0` am 20.12.2026 erfolgreich. 37 Swift-Tests ohne Fehler. Xcode-Archiv, Offline-Ressourcenprüfung und IPA-Upload erfolgreich. Artefakt Mos.ipa mit 14 Tagen Aufbewahrung. Der anschließende Übergabe-Commit ändert nur diese Datei und überspringt CI.

Lokale Kopie `ios/out/Mos.ipa`, unsigniert. ZIP-Integrität, Bundle-ID com.mos.skicoach, Gerätefamilien 1 und 2 und Abwesenheit von .appex geprüft. Keine Entitlements-Datei im Projekt. Sideloadly-Installation und Geräteverhalten noch offen.

SHA-256 `4d96d57b89db4dccb30a19ef2518593628c35d8886261c8ed202d8076cb28bcf`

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

## Messwerte und Coaching

- Beide kalibrierten Schuhe liefern den mittleren Rollwinkel abzüglich Querneigung. Wechselzeit von der letzten Messung auf einer Seite bei mindestens 10° bis zur ersten bei mindestens 10° gegenüber. Wechsel über 1,5 s werden verworfen. Symmetrie ist 100 × kleinerer / größerer Mittelwert der Außenkanten-Maxima je Kurvenrichtung in den letzten acht Schwüngen. Erst nach beiden Richtungen sichtbar.
- Die Schneeheuristik nutzt beide Sensoren und verlangt 0,5 s stabilen Befund. Hart ab 120 mg und 110 Nulldurchgängen/s, weich unter 60 mg und 75/s, unter 8 mg unbekannt, sonst griffig. Diese Startwerte brauchen Referenzfahrten. Sie sind keine verlässliche Eiswarnung.
- Hart hat Vorrang. Lob bei mindestens 85 % Kantenähnlichkeit, höchstens 6° zusätzlichem Winkelweg und ohne A-Frame oder Rücklage. Wechselhinweis ab mehr als 350 ms, weich über 550 ms. 20 s Abstand für reguläres Coaching während der Fahrt. Gerätewarnungen, Kalibrierung und Zusammenfassungen sind separat. Bestehende Audioausgabe in MosVoice.swift mit playback, voicePrompt und duckOthers. Neue Sätze laufen über deutsche Systemstimme.
- Die neuen Livewerte werden nicht als eigene Zeitreihe im Replay gespeichert. Eine prozentuale Gleichwertigkeit mit Carv 2 wurde nicht gemessen.

## Firmware und Energie

`firmware/build.ps1` verwendet g++, Arduino CLI, esp32:esp32 3.2.1, Board m5stack_atom, SparkFun BMI270 Arduino Library 1.0.3 und Adafruit NeoPixel 1.16.0. Hosttests für Mahony, Ruhezeiten, RMS/ZCR und Bitbelegung sowie beide Kompilierungen bestanden. Die zusammengeführten 4-MiB-Images in firmware/out enthalten jeweils nur den passenden Gerätenamen. Flashen eines vollständigen Images ab 0x0 ersetzt auch lokale Flashdaten. Es wurde kein Gerät beschrieben.

BMI270 an SDA 25, SCL 21, Adresse 0x68. Mahony bei nominell 400 Hz. Nach mehr als 12 s unter 0,15 g Abweichung von 1 g sinkt die Ausgaberate auf 10 Hz. LEDs sind schwarz, die Stromversorgung bleibt aktiv. Nach mehr als 180 s unter 0,03 g und 3°/s wird BLE beendet. Der [Schaltplan](https://m5stack-doc.oss-cn-shenzhen.aliyuncs.com/1228/SCH_ATOM_KEYPAD_V1.2_20251211_2025_12_13_11_18_14.pdf) zeigt offene INT1/INT2. Deshalb Light Sleep mit 40-ms-Timer, Abfrage von Any-Motion und Beschleunigungsänderung, dann Neustart und BLE-Neuverbindung. Kein GPIO-Wakeup unter 5 ms. Der [TailBat](https://docs.m5stack.com/en/atom/tailbat) hat laut Hersteller 190 mAh. Keine gemessene Laufzeit, keine Batterieprozentangabe, Statusspannung 0 bedeutet unbekannt. Die Ausgaberate wird automatisch gesteuert, der frühere manuelle ODR-Befehl wird nicht ausgewertet.

## Prüfplan ab Mittwoch

1. Reale Stecklänge, Breite, Taster und Ladebuchse mit [CAD-Annahmen](cad/README.md) vergleichen. Alle drei STL-Netze sind geschlossen, einteilig und konsistent orientiert. Baugruppe 38 × 90 × 29 mm mit drei Körpern. Erst Probedruck, Gurt und Kabel testen. Montage und Dichtheit am leeren Gehäuse prüfen.
2. Links und rechts einzeln identifizieren, Firmware installieren und mit beiden Geräten die Nutzdatenlänge, Zeitabweichung, Sequenzlücken und tatsächliche 400/104/10-Hz-Raten messen. Stillstand, Aufwachen, TailBat-Abschaltung und Wiederverbindung testen. Energieverbrauch und Temperatur bis −10 °C unter kontrollierten Bedingungen protokollieren. Der 1,5-mm-Luftspalt garantiert keinen Schutz vor Spannungseinbruch.
3. IPA über Sideloadly signieren. Auf iPhone und iPad Start, Kalibrierung, Offlinekarte und Wiedergabe prüfen. Spotify mit AirPods bei gesperrtem Display testen, einschließlich Lautstärkerückkehr und Unterbrechungen.
4. Über mehrere Geschwindigkeiten und Schneearten synchronisierte Sensor- und Videoreferenzen sammeln. Wechselzeiten, Symmetrie und Fehlklassifikationen getrennt auswerten. Vor einer Prozentangabe Vergleichsmetrik und unabhängige Testfahrten definieren.

## Geänderte Dateien gegenüber aa7eaca

- `.gitattributes`
- `.github/workflows/ios.yml`
- `README_START_HIER.md`
- `cad/README.md`
- `cad/bottom.stl`
- `cad/export.ps1`
- `cad/mos_capsule.scad`
- `cad/out/assembly.stl`
- `cad/out/bottom.stl`
- `cad/out/report.json`
- `cad/out/top.stl`
- `cad/out/usb_flap.stl`
- `cad/top.stl`
- `cad/usb_flap.stl`
- `cad/validate_cad.py`
- `firmware/build.ps1`
- `firmware/mos_fw/gatt.h`
- `firmware/mos_fw/mos_fw.ino`
- `firmware/mos_fw/power.h`
- `firmware/mos_fw/side_config.h`
- `firmware/out/MOS_LEFT.bin`
- `firmware/out/MOS_RIGHT.bin`
- `firmware/tests/test_atom.cpp`
- `ios/Mos/App/SkiSession.swift`
- `ios/Mos/Views/SkiView.swift`
- `ios/Packages/MosKit/Sources/MosBLE/Protocol.swift`
- `ios/Packages/MosKit/Sources/MosCoach/MosVoice.swift`
- `ios/Packages/MosKit/Sources/MosCoachCore/Coach.swift`
- `ios/Packages/MosKit/Sources/MosCoachCore/PhraseBook.swift`
- `ios/Packages/MosKit/Sources/MosFusion/Calibration.swift`
- `ios/Packages/MosKit/Sources/MosFusion/Detectors.swift`
- `ios/Packages/MosKit/Sources/MosFusion/MotionAnalyzer.swift`
- `ios/Packages/MosKit/Sources/MosFusion/SessionEngine.swift`
- `ios/Packages/MosKit/Sources/MosFusion/Turns.swift`
- `ios/Packages/MosKit/Tests/MosCoachCoreTests/CoachTests.swift`
- `ios/Packages/MosKit/Tests/MosFusionTests/AtomTests.swift`
- `ios/project.yml`
- `HANDOVER_TO_CLAUDE.md`
