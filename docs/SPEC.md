# Spezifikation (Kapitel 4 bis 9 des Auftrags)

Unveränderte Kopie als Referenz. Abweichungen stehen in `DESIGN_NOTES.md`.

## 4. PHASE 4 – 3D-CAD (`cad/`)

### 4.1 Koordinaten und Maße
Parametrische Datei **`cad/mos_capsule.scad`** (OpenSCAD). Alle Maße sind Parameter am Dateikopf.

- **Koordinaten:** X = Breite (36), Y = Länge (74, Ursprung in der Mitte), Z = Tiefe (28,0). Z = 0 liegt am Strap (Rückseite), Z = 28 an der Front.
- **Außenmaß:** **74 × 36 × 28,0 mm**.
- **Grundriss:** Konvexe Hülle (`hull`) aus einem Kreis R18 bei (0, −19) und zwei Kreisen R10 bei (±8, +27). Das ergibt unten ein rundes Ende (Y = −37) und oben ein Ende mit 16 mm flachem Steg (Y = +37) für den USB-Zugang. Die Seiten sind gerade bei X = ±18.
- **Kantenradius:** R3 an der Front- und Rückkante. Baue das mit `hull()` über gestapelte, per `offset` verkleinerte Extrusionsschichten, da der Grundriss konvex ist. Kein `minkowski` (zu langsam).
- **Wandstärken:** 2,0 mm Front und Seiten (an den Seiten durch den größeren Innenraum faktisch ≥ 4 mm), 1,5 mm Rückhaut.
- **Zerlegung:**
  - `bottom` = Z 0–20 (Rückschale mit Strap-Kanal, Innenraum und USB-Bohrung)
  - `top` = Z 20–28 (Deckel mit Logo)
  - `usb_flap` = eigener Stopfen
- **Innenraum (Fach):** **56 (Y) × 28 (X) × 16,0 (Z)**, von Z = 10,0 bis 26,0 und Y = −27 bis +29, Innenradien R1. Rechnung: 0,5 Schaum + 7,2 Feather + 7,8 Akku + 0,5 Schaum = 16,0 mm. Das Board liegt mit der Bestückungsseite nach vorn (+Z) und ist 0,5 mm vom Boden abgehoben, der Akku liegt darüber. Board-Position: Y von −22,5 bis +28,5.
- **Strap-Kanal (Loop-Through):** Quader **47,0 (Y) × 6,0 (Z)**, durchgehend in X von Seite zu Seite, zentriert bei Y = 0, Z von 1,5 bis 7,5. Zwischen Kanal und Fach bleibt eine Brücke von 2,5 mm (Z 7,5–10,0). Damit erhält die Rückwand (Brücke + Rückhaut) 10,0 mm Gesamtdicke bis zum Fach. Der Kanal passt für den Strap 45 × 5 mm (je 1 mm Spiel). Eintritts-Fasen 0,8 × 45°. Im Kanal 3 Klemmrippen, je 0,4 mm hoch, quer zur Zugrichtung, gegen Verdrehen.
- **Nut und Feder (Verklebung):** Die Nut (1,5 mm breit × 1,8 mm tief) liegt in der Stirnfläche von `bottom` bei Z = 20, 2,0 mm nach innen versetzt von der Außenkontur, umlaufend. Die Feder (1,2 mm breit × 1,5 mm hoch) sitzt am Rand von `top`. Pro Seite bleiben 0,15 mm Klebespalt für 2K-Epoxid, umlaufend dicht.
- **USB-Zugang (Micro-USB, Kapsel oben):**
  - Bohrung durch das flache Oberende (Y = +29 bis +37) mit **13,0 × 8,0 mm** (X × Z), Eckenradius 2 mm, Mitte bei X = 0, Z = 13,6 (Parameter `usb_z_center`).
  - Senkung für den Flansch: 15,4 × 10,9 mm, 1,6 mm tief.
  - Stopfen `usb_flap`: Körper 12,6 × 7,6 mm (Eckenradius 2), 6,4 mm lang, Flansch 15,0 × 10,5 × 1,6 mm.
  - **O-Ring-Nut** rund um den Körper: 1,8 mm breit × 1,2 mm tief, 3,0 mm unter dem Flansch. Dort liegt die Silikonschnur 1,5 mm.
  - Gib die berechnete Schnurlänge (Nut-Mittellinienumfang + 3 mm Überlappung) in `docs/DESIGN_NOTES.md` und in der README aus.
  - Halteöse: Ø 2,0 mm Loch im Flansch plus Ø 2,0 mm Querbohrung in der Kapselecke, für eine dünne Gummischnur gegen Verlust.
  - **Kein Filmscharnier** (PA12 wird in der Kälte spröde).
- **LED-Fenster:** Bohrung Ø 1,2 mm über der Feather-LED (Parameter `led_xy`, Entscheidung: X = −8, Y = −14, Z-durchgehend durch die Frontwand). Sie wird später mit Epoxid verfüllt und dient als Lichtleiter.
- **Logo:** „Mo's" in Fettschrift (`font="Liberation Sans:style=Bold"`), **eingeprägt −0,6 mm**, Texthöhe 9 mm, auf der Frontfläche (Z = 28), **entlang der Längsachse** (90° gedreht), mittig im oberen Drittel. Zeichen `'` echt als ASCII-Apostroph setzen.
- **Gewichtsschätzung** ca. 28–30 g in `DESIGN_NOTES.md` festhalten.

### 4.2 Export und Prüfung
- **`cad/export.ps1`:** Rendere mit der OpenSCAD-CLI je Teil über `-D 'part="bottom"'` usw. nach `cad/out/bottom.stl`, `top.stl`, `usb_flap.stl`. Das `.scad` hat dazu einen Parameter `part` (`bottom`/`top`/`usb_flap`/`assembly`).
- **`cad/validate_cad.py`** (trimesh):
  - Jeder STL ist `is_watertight` und `is_winding_consistent`.
  - Das Volumen ist positiv und plausibel.
  - Die Bounding-Box von `assembly` ist 36,0 × 74,0 × 28,0 ± 0,05 mm.
  - Parameter-Assertions: Innenraumhöhe ≥ Board 7,2 + Akku 7,8 + 1,0; Kanalspalt ≥ Strap + 1,5 mm; Mindestwand ≥ 1,5 mm; Brücke 2,5 mm.
- Bei einem Fehler korrigiere das `.scad` und rendere neu. Zeige in `DESIGN_NOTES.md` je Teil Maße und Volumen.
- Ergänze `cad/README.md` auf Deutsch mit der Einstellung für JLC3DP: MJF PA12-HP, schwarz, optional Glasperlstrahlen.

---

## 5. PHASE 5 – FIRMWARE (`firmware/`) – Adafruit Feather nRF52840 Sense

> **Historisch.** Dieser Abschnitt gilt für die frühere Hardware (Adafruit Feather, UF2) und nicht für den M5StickC PLUS2. Aktuell: [tools/bench/BENCH.md](../tools/bench/BENCH.md).

### 5.1 Toolchain
```
arduino-cli config init
arduino-cli config add board_manager.additional_urls https://adafruit.github.io/arduino-board-index/package_adafruit_index.json
arduino-cli core update-index
arduino-cli core install adafruit:nrf52
arduino-cli lib install "Adafruit LSM6DS" "Adafruit BusIO" "Adafruit Unified Sensor"
```
FQBN: `adafruit:nrf52:feather52840sense`. Der Bluefruit-Stack ist im Core enthalten.

### 5.2 Dateien
- **`mos_fw.ino`:** Setup, Loop, BLE, Statusmaschine.
- **`mahony.h`:** Reine C++-Mahony-Fusion ohne Arduino-Includes (host-testbar).
- **`gatt.h`:** UUIDs, Paket-Strukturen, Kommando-Codes.
- **`power.h`:** Akku-Messung, Auto-Sleep, Sensorabschaltung.
- **Seite L/R:** Die Seite kommt nicht per Compiler-Flag, sondern aus einer pro Build **generierten** Datei `side_config.h` mit `#define MOS_SIDE 0` (links, Name `MOS_LEFT`) bzw. `1` (rechts, Name `MOS_RIGHT`). `build.ps1` kopiert den Sketch je Seite in ein Build-Verzeichnis und schreibt die Datei dort hinein. So bleibt der Build robust.

### 5.3 IMU und Takt
- **LSM6DS3TR-C** über `Adafruit_LSM6DS3TRC` (Wire, interne Adresse 0x6A bzw. 0x6B probieren).
- Accel ±16 g, Gyro ±2000 dps, ODR **208 Hz** (Fusion), jedes **2. Sample** (104 Hz) wird gestreamt, **4 Samples pro Paket → 26 Pakete/s**.
- Zeitgeber über `micros()`: `next += 4808 µs`. dt wird gemessen und auf 3,0–8,0 ms begrenzt.
- Sensitivität: Accel 0,488 mg/LSB, Gyro 70 mdps/LSB. Die Pakete enthalten **Rohwerte** in diesen Einheiten.
- Temperatur: IMU-Temperatursensor (`temp.temperature`, °C).
- Nicht benötigte Sensoren des Boards (APDS9960, PDM-Mikrofon, SHT, LIS3MDL) werden nie initialisiert. BMP280 optional nicht nutzen. NeoPixel/LED-Standby aus (`digitalWrite(LED_BUILTIN, LOW)`).

### 5.4 Mahony-Filter (exakt)
- **Gyro-Einheit rad/s, Accel m/s².** Referenz: Gravitation in Körperkoordinaten
  `v = ( 2(q1q3 − q0q2), 2(q0q1 + q2q3), q0² − q1² − q2² + q3² )`
  Fehler `e = â × v` mit `â = a/‖a‖`.
- **Adaptive Gains:**
  - `Kp = 1,0` im Normalfall
  - `Kp = 0,05`, wenn `|‖a‖ − 9,81| > 1,47` (= 0,15 g, Beschleunigung im Schwung nicht vertrauenswürdig)
  - `Ki = 0,005`, nur wenn `Kp > 0,5` (ruhige Phase), sonst keine Integration
- Update: `ω_c = ω − b_g(T) + Kp·e + eInt`, `q̇ = ½ q ⊗ (0, ω_c)`, danach Normalisierung.
- **Bias-Modell `b_g(T) = b₀ + k·(T − T₀)` je Achse:**
  - Stillstandsfenster: `‖ω‖ < 3 °/s` **und** `|‖a‖ − 1 g| < 0,03 g` über ≥ 1,5 s → `b_g = Mittel(ω)`, Temperatur T merken.
  - Sammle bis zu 16 Stützstellen (T, b). Mit ≥ 3 Stützstellen über ≥ 10 K Spreizung wird `k` per linearer Regression gefittet, sonst nur `b₀`.
  - Zusätzlich gibt es einen **relaxierten** Modus, aktiv nach Kommando 0x08 (Lift-Modus): Fenster `‖ω‖ < 10 °/s` und `|‖a‖ − 1 g| < 0,10 g` über ≥ 3 s, Gewicht 0,25 (Bias wird nur anteilig nachgeführt). Der Sessellift ist nie ganz ruhig.
  - Persistenz im internen Flash (Adafruit LittleFS, Datei `/mos_bias.bin`), beim Start laden.
- **Host-Test (Pflicht):** `firmware/tests/test_mahony.cpp`, kompiliert mit `g++ -std=c++17`. Der Test prüft: (a) 30° Roll-Neigung konvergiert aus der Identität innerhalb von 3 s auf ±1°; (b) konstante Rotation 1 rad/s um X mit konsistenter Beschleunigung ergibt nach 1 s einen Roll von 57,3° ± 0,5°; (c) die Quaternion bleibt normiert. Führe ihn aus, er muss grün sein.

### 5.5 BLE-GATT (verbindlicher Vertrag mit der iOS-App)
Basis-UUID `6D6F73xx-5A1E-4C0A-9B7E-2F3C4D5E6F70`. Advertising-Name **`MOS_LEFT`** bzw. **`MOS_RIGHT`**, der Service steht im Advertising-Paket, der Name in der Scan-Response. Advertising-Intervall 100 ms beim Pairing, 1 s im Idle. Verbindungsintervall 15–30 ms (`Bluefruit.Periph.setConnInterval(12, 24)`). MTU 247 und Data-Length-Extension per `Bluefruit.configPrphConn(247, BLE_GAP_EVENT_LENGTH_DEFAULT, …)` **vor** `Bluefruit.begin()`. Sendeleistung 0 dBm.

| Element | UUID | Props | Inhalt (Little Endian) |
|---|---|---|---|
| Mo's Motion Service | `6D6F7300-…` | – | Primärservice |
| IMU Stream | `6D6F7301-…` | Notify | **88 Byte:** `u16 seq`, `u32 t_ms`, `u8 flags` (bit0 still, bit1 calib_ok, bit2 freefall), `u8 n=4`, danach 4 × 20 Byte: `i16 q0 q1 q2 q3` (Q14: 16384 = 1,0), `i16 ax ay az` (1 LSB = 0,488 mg), `i16 gx gy gz` (1 LSB = 70 mdps) |
| Control | `6D6F7302-…` | Write | `u8 cmd`: 0x01 Stream Start, 0x02 Stop, 0x03 Zeit-Sync (`u32 phone_ms`, Sensor merkt sich `offset = phone_ms − millis()`), 0x04 Bias-Kalibrierung erzwingen, 0x05 LED-Blink (L/R identifizieren), 0x06 Sleep, 0x08 Lift-Modus (`u8` 0/1), 0x10 ODR setzen (`u8` 52/104/208) |
| Status | `6D6F7303-…` | Read/Notify | **8 Byte:** `u8 side` (0 = L, 1 = R), `u8 fw_major`, `u8 fw_minor`, `i8 temp_C`, `u16 batt_mV`, `u8 state` (0 idle, 1 streaming, 2 bias-cal, 3 sleep), `u8 err` (bit0 IMU-Fehler, bit1 Akku niedrig, bit2 Flash-Fehler) |
| Calibration | `6D6F7304-…` | Read/Write | **40 Byte:** `f32 R_BS[9]` (zeilenweise), `f32 theta0`; persistent im Flash. Die Firmware wendet R_BS nicht an, sie speichert sie nur für die App. |
| Battery | `0x180F`/`0x2A19` | Read/Notify | `u8` % (Kurve aus mV, Tabelle in `power.h`) |
| Device Information | `0x180A` | Read | Hersteller „Mo's", Modell „MSC-1", FW-Revision |

- Timestamps `t_ms` laufen mit Offset aus Kommando 0x03 auf Handyzeit. `seq` zählt je Paket hoch.
- Datenrate: 26 × 88 B ≈ 2,3 kB/s je Sensor.
- Akku-Spannung: `analogReference(AR_INTERNAL_3_0); analogReadResolution(12); mV = raw × 0,73242188 × 2,0` (Teiler 0,5).

### 5.6 Power
- **Auto-Sleep (Entscheidung):** Nach 120 s ohne Bewegung (Stillstandskriterium) geht die Firmware in einen Soft-Sleep: IMU-ODR 12,5 Hz, Stream aus, Advertising 1 s, Aufwachen per Software, wenn die Beschleunigung um mehr als 0,08 g abweicht oder ein Verbindungsaufbau erfolgt. Nutze System-OFF nur, wenn `variant.h` einen IMU-Interrupt-Pin definiert (Suche `LSM`/`INT`). Soft-Sleep ist die Pflichtvariante.
- Beim ersten Einschalten blinkt die LED kurz zur Seitenkennung (L = 1 Blink, R = 2 Blinks).
- Zielverbrauch laut Rechnung ≈ 3–4 mA im Betrieb (ungemessen, in der README als Schätzung kennzeichnen).

### 5.7 Build und UF2
`firmware/build.ps1` baut beide Seiten:

1. je Seite: Sketch kopieren, `side_config.h` schreiben, `arduino-cli compile --fqbn adafruit:nrf52:feather52840sense --output-dir firmware/build/<side> <dir>`.
2. Suche eine `*.uf2` im Output. Fehlt sie, konvertiere die `*.hex` mit
   `python uf2conv.py -c -f 0xADA52840 -o firmware/out/MOS_LEFT.uf2 <hex>`.
   `uf2conv.py` liegt im Core unter `…\Arduino15\packages\adafruit\hardware\nrf52\<ver>\tools\uf2conv\`, sonst lade es von https://raw.githubusercontent.com/microsoft/uf2/master/utils/uf2conv.py.
3. Ergebnis: **`firmware/out/MOS_LEFT.uf2`** und **`firmware/out/MOS_RIGHT.uf2`**. Prüfe: beide existieren, > 50 kB, und das Magic `0x0A324655` steht am Dateianfang.

Flashen später, für die README: Feather per Micro-USB-Datenkabel anschließen, **Reset zweimal schnell drücken**, das Laufwerk `FTHRSNSBOOT` erscheint, `.uf2` darauf ziehen, Board startet neu.

---

## 6. PHASE 6 – GEMEINSAMER MATHEMATIK-VERTRAG (gilt für App, Referenzcode und Tests)

Alle Formeln sind verbindlich. Die App-Logik liegt in reinen Swift-Targets (siehe Phase 7). Zusätzlich implementierst du dieselbe Mathematik in `tools/ref/fusion_ref.py` (NumPy) und prüfst sie mit `tools/ref/test_fusion_ref.py` (pytest, grün ausführen). Die Swift-Tests spiegeln dieselben Zahlen.

### 6.1 Koordinaten
S = Sensorframe, B = Ski-/Schuhframe (x vorwärts, y links, z hoch), W = Welt (z hoch). Die Firmware liefert `q_WS` (Sensor → Welt, Mahony). Die App berechnet `R_BS` (S → B) per Auto-Kalibrierung und damit `R_WB = R_WS · R_BSᵀ`.
- **Roll φ** = `atan2(R_WB[2][1], R_WB[2][2])`. φ > 0 heißt „auf der rechten Kante".
- **Pitch θ** = `−asin(R_WB[2][0])`. θ > 0 heißt Vorlage (Schaft nach vorn). Mit Baseline θ₀ gilt `Δθ = θ − θ₀`.
- **Gier-Rate ψ̇** = z-Komponente der Gyro-Welt-Rate `ω_W = R_WS · ω_S`.
- Gravitationskompensierte Beschleunigung: `a_lin,B = a_B − R_WBᵀ·(0,0,9,81)`.

### 6.2 Auto-Kalibrierung (3 Phasen plus Verfeinerung), je Sensor
1. **Hochachse (Stand):** Stillstandsfenster `‖ω‖ < 3 °/s` und `|‖a‖ − 1 g| < 0,03 g` über ≥ 1,5 s → `ẑ_S = ā/‖ā‖`. Der Gyro-Bias wird gleichzeitig geschätzt (in der Firmware). Die Schaftvorlage geht in R_BS ein, die Stand-Pitch-Baseline θ₀ wird mitgespeichert.
2. **Längsachse (erste Schwünge):** Sammle ≥ 500 Samples (≈ 5 s Fahrt, GPS-Speed > 3 m/s). `ω' = ω − (ω·ẑ)ẑ`, Kovarianz `C = Σ ω'ω'ᵀ`, `x̂` = Eigenvektor des größten Eigenwerts. **Gültig nur, wenn λ₁/λ₂ > 4.**
3. **Vorzeichen (vorwärts/rückwärts):** (a) beim Anfahren (GPS-Speed von < 1 auf > 3 m/s) muss `∫ a·x̂ dt > 0` sein. (b) Robuster: Korreliere die Welt-Gierrate mit der GPS-Kursänderungsrate des iPhones und wähle das Vorzeichen mit Korrelation > 0. Dann gilt `ŷ = ẑ × x̂` und `R_BS = [x̂ ŷ ẑ]ᵀ`.
4. **Verfeinerung:** Exponentielles Mitteln der Achsen mit α = 0,02 je gültigem Schwung. Weicht die Achse um mehr als **10°** ab (Clip verrutscht), starte neu und sage die Warnung an („Sensor verrutscht").
5. **Links/Rechts** kommt aus dem Advertising-Namen, nicht aus den Daten.
6. **Lift-Hilfe:** Im Zustand LIFT sendet die App Kommando 0x08 = 1 an beide Sensoren (relaxierte Bias-Nachführung), nach dem Lift 0x08 = 0.

**Stand der App (24.12.2026), gemessen mit `tools/bench/turns`, nicht auf Schnee mit eigenen Sensoren:**
- Zu 1: Im Stand gelten 8 °/s und 0,1 g. Beine im Skischuh schwanken stärker als 3 °/s, und der Nullpunkt des MPU6886 darf um bis zu 0,1 g falsch sein. Das Fenster muss dafür in sich ruhig sein (Streuung < 0,04 g).
- Zu 2 und 3: Die Längsachse kommt aus der Neigung, nicht aus den Drehraten (`LeanAxis`): Wer nach rechts kurvt, lehnt sich nach rechts. Beugen der Knie und Erschütterung drehen den Schuh so schnell wie der Schwung, darum blieb λ₁/λ₂ auf echten Beinen meist unter 4. Nötig sind 5 s Fahrt, 5 Richtungswechsel und ein Standardfehler unter 5°. Bergauf und auf dem Lift wird nichts gelernt.
- Zu 4: Neue Messungen zählen mit mindestens 20 %. War die Achse aus Schwüngen mit wenig Neigung (Schneepflug) falsch, wird sie ohne neuen Stand ersetzt (`Event.corrected`), die Schwünge davor bleiben ungewertet. Verrutscht ist ein Sensor erst, wenn die Neigung dem nicht widerspricht.
- Zu 6: Die App erlaubt die großzügige Grenze (0x08 = 1) auch im Stand unter 1,5 m/s und vor der ersten Abfahrt, nie während der Fahrt: Ein langer Bogen sähe sonst wie ein Nullpunkt aus. Pakete ohne Flag-Bit 2 (Nullpunkt noch nicht gelernt) werden nicht gewertet.
- Schiefer Sensor: Der Unterschied der Schuhe muss über den ganzen Schwung und beim Durchgang durch die flache Stellung über 8° liegen, mit gleichem Vorzeichen. A-Stellung verschwindet beim Durchgang, der Schneepflug kantet nach innen und selten über 20°.

### 6.3 Schwungsegmentierung
`φ̄ = (φ_L + φ_R)/2`. Ein Schwung endet beim Vorzeichenwechsel von φ̄ mit Hysterese **±5°**. Mindestdauer 0,6 s, Höchstdauer 6 s. Die Schwungrichtung ist `s = sign(φ̄ am Scheitel)`.

**Stand der App:** Höchstdauer 10 s (jeder 15. Schwung der beschrifteten Aufnahmen dauert über 6 s, keiner über 10). Ab 6 s muss die Richtung im Mittel um 10 °/s wechseln, sonst ist es eine Querfahrt. Darunter braucht ein Wechsel mit weniger als 20° mittlerer Kantung mindestens 15° Richtungsänderung: Schlittschuhschritt und schwingende Beine auf dem Lift wechseln die Kante, aber nicht die Richtung. Für die Schuhe gilt die Mindestdauer 0,4 s.

### 6.4 Metriken
- **Hangneigung unter dem Ski (Entscheidung):** Die Falllinie wird durch die nächste Pistenmittellinie aus den Kartendaten genähert. `α = atan(Δh/Δs)` entlang der Piste über ein 100-m-Fenster (Barometer-Höhe gegen Wegstrecke). `ψ` ist der vorzeichenbehaftete Winkel von der Falllinie zum GPS-Kurs (positiv, wenn das Gelände nach rechts abfällt). Querneigung `β = atan(tan α · sin ψ)`. Findet sich keine Pisten-Zuordnung oder ist der GPS-Speed < 2 m/s, gilt β = 0.
  **Seit `best8.7` zählt β nicht mehr zum Kantenwinkel**, sondern nur noch als geschätzte Steilheit für Untergrund und Anzeige: Die Kartenlinie ist nicht die Falllinie unter dem Ski, und der GPS-Kurs kommt rund 1 s zu spät. Höhen gelten nur aus derselben Abfahrt (60 s), nach 3 s ohne GPS ist die Steilheit unbekannt.
- **Kantenwinkel (je Ski):** `EA_i = |φ_i|`, die Neigung des Schuhs gegen die Schwerkraft (bis `best8.6` `|φ_i − β|`). Das ist kein gemessener Winkel zum Schnee.
- **Max Edge Angle je Schwung:** Maximum des Außenski-EA. Der Run-Wert ist der **Median** über alle Schwünge. Außenski bei Rechtskurve (s = +1) ist der linke Ski.
- **Early Edging (0–100):** `t₈₀` = Zeit ab Schwungbeginn bis 80 % des Max-EA, `T` = Schwungdauer.
  `EE = 100 · clamp(1 − (t₈₀/T − 0,15)/0,5, 0, 1)`.
- **Edge Similarity (0–100):** `ES = 100 · (1 − mean_t |EA_L(t) − EA_R(t)| / max(EA_out))`, gemittelt über die Schwungphase 10–90 %.
- **Parallelität (%) (Entscheidung):**
  `P_yaw = 100 · clamp(1 − Σ|ψ̇_L − ψ̇_R| / (Σ (|ψ̇_L|+|ψ̇_R|)/2 + ε), 0, 1)`,
  `P_roll = 100 · clamp(1 − mean|φ_L − φ_R| / max(|φ̄|_max, 15°), 0, 1)`,
  **`P = 0,6·P_yaw + 0,4·P_roll`**.
- **A-Frame:** `EA_out − EA_in > 8°` über ≥ 40 % der Schwungphase **und** `EA_out > 15°`, aber kein Pflugverdacht. **Pflugverdacht** (seit `best8.8`): beide Schuhe stehen in mehr als der Hälfte der Phase 10–90 % auf ihren Innenkanten, mit über 8° Unterschied, und `EA_out < 30°`. Keine Angabe zur Breite. Ansage nur, wenn das in ≥ 3 von 5 Schwüngen auftritt.
- **Aufkantgeschwindigkeit (Roll Rate):** `max |dφ/dt|` im Fenster ±0,3 s um den Kantenwechsel, in °/s (Startziel 120 °/s).
- **G-Kraft:** `g(t) = ‖ā(t)‖/9,81`. Seit `best8.6` ist ā die im Raum gemittelte Beschleunigung nach zwei Tiefpässen von je 3 Hz (`BootSmoother`), ebenso Gierrate und lineare Beschleunigung. Die Winkel werden nicht gefiltert. Je Schwung Peak und Integral.
- **Vor-/Rücklage:** `Δθ = θ − θ₀`. **Rücklage**, wenn `Δθ < −3°` in der Steuerphase (20–80 % des Schwungs).
- **Early Forward Movement:** Fenster 0,1–0,3 s nach dem Kantenwechsel. Ist `∫ a_lin,x dt < −0,05 m/s`, gilt „Forward Move erkannt". Der Anteil erkannter Forward Moves über alle Schwünge heißt `f_FM`.
- **Sprung/Air-Time:** `‖a‖ < 0,3 g` an **beiden** Sensoren für > 150 ms, Landung bei `‖a‖ > 2 g` innerhalb von 300 ms danach. `t_air` ergibt die Höhe `h ≈ g·t²/8`.

### 6.5 Mo's Ski-Index (MSI, 0–160)
Teilscores `sᵢ ∈ [0,100]` (clamp):
- `s_EA = 100·clamp((EA_med − 15°)/(60° − 15°))`
- `s_EE` = Early Edging (Median), `s_ES` = Edge Similarity (Median)
- `s_PAR` = Parallelität (Median)
- `s_BAL = 100 · clamp(1 − R/0,5) · (0,5 + 0,5·f_FM)`, mit `R` = Anteil Schwünge mit Rücklage (Entscheidung: die Dämpfung `0,5 + 0,5·f_FM` verhindert, dass fehlende Forward Moves den Score auf 0 drücken)
- `s_DYN = 100·clamp((g_peak,med − 1,0)/(2,2 − 1,0))`
- `s_RHY = 100·clamp(1 − CV(Schwungdauer)/0,5)`

Gewichte: **EA 0,15 · EE 0,12 · ES 0,10 · PAR 0,18 · BAL 0,20 · DYN 0,15 · RHY 0,10** (Summe 1,0).
`S = Σ wᵢ·sᵢ`, **`MSI = round(160 · (S/100)^0,92)`**.

Pflichtwerte für die Tests: S = 60 → **100**, S = 80 → **130**, S = 95 → **153**, S = 100 → **160**, S = 0 → 0.
Gewertet wird nur ein Segment mit ≥ 8 aufeinanderfolgenden Schwüngen. Das Gelände-Flag „Buckel/Tiefschnee" (hohe g-Varianz, niedrige Geschwindigkeit) nimmt EA und EE aus der Wertung.

### 6.6 Lift-vs.-Abfahrt-Automatik (Zustandsautomat, 1 Hz, Hysterese 10 s)
- **LIFT:** `dh/dt` (CMAltimeter, Tiefpass 10 s) `> +0,5 m/s` über ≥ 30 s **und** niedrige IMU-Schwungaktivität (Varianz von φ < 4°², keine Kantenwechsel). Alternativ: GPS < 30 m von einer Lift-Linie aus den Kartendaten und Kurs ± 25° parallel zur Liftachse.
  Bei Eintritt: Run abschließen, Feedback-Ansage, Lift-Modus (0x08 = 1).
- **ABFAHRT:** `dh/dt < −0,3 m/s` und Speed > 2,5 m/s und ≥ 2 Kantenwechsel in 10 s.
- **PAUSE:** Speed < 1 m/s für > 20 s.
- Statistik: Höchstgeschwindigkeit (GPS, Median über 3 Samples, Plausibilitätsgrenze 150 km/h), Höhenmeter nur aus ABFAHRT-Segmenten.

### 6.7 Pflicht-Testfälle (Python- und Swift-Tests identisch)
Synthetisches Signal: beide Skier `φ(t) = 40°·sin(2π t/2,0 s)`, 104 Hz, 10 Schwünge. Erwartet:
- Schwungzahl 10, Median Max-EA = 40° ± 1°
- Early Edging = **71 ± 1** (`t₈₀ = 0,295 s` bei Schwungdauer 1,0 s)
- Edge Similarity = 100, Parallelität = 100
- Roll Rate = 125,7 °/s ± 2 (`40·2π/2`)
- A-Frame: Außenski 40°, Innenski 25° → Flag gesetzt
- Statisch `‖a‖ = 9,81` → 1,0 g
- Freifall 0,4 s → Höhe 0,196 m ± 0,005
- MSI-Pflichtwerte aus 6.5
- Lift-Automat: simulierter Anstieg +1 m/s über 40 s → Zustand LIFT

---

## 7. PHASE 7 – NATIVE iOS-APP (`ios/`)

### 7.1 Technik
- **Swift-6-Toolchain (Xcode 16), SwiftUI, iOS 17+, SwiftData.** Entscheidung: Das Sprachmodus-Setting ist `SWIFT_VERSION = 5` mit `SWIFT_STRICT_CONCURRENCY = targeted`. Das vermeidet Sendable-Compilerfehler im blinden Cloud-Build. Notiere das in `docs/DESIGN_NOTES.md`.
- **`ios/project.yml` (XcodeGen):** App-Target `Mos` (Bundle-ID `com.mos.skicoach`, Name „Mo's", Deployment Target 17.0, iPhone only), lokales Swift-Package `Packages/MosKit`.
- **Info.plist-Schlüssel:**
  - `UIBackgroundModes = [bluetooth-central, audio, location]`
  - `NSBluetoothAlwaysUsageDescription`, `NSLocationWhenInUseUsageDescription`, `NSLocationAlwaysAndWhenInUseUsageDescription`, `NSMotionUsageDescription`
  - `NSPhotoLibraryUsageDescription`, `NSPhotoLibraryAddUsageDescription`
  - `UIAppFonts` (Outfit), `MosMapDownloadBase` (siehe 8.3), `UILaunchScreen`, `UIUserInterfaceStyle = Dark`
- **Keine Entitlements** außer den Standardwerten (siehe Regel 8).
- **Schrift:** Lade Outfit (OFL) von `https://github.com/google/fonts/raw/main/ofl/outfit/Outfit%5Bwght%5D.ttf` per Skript nach `ios/Mos/Resources/Fonts/`. Gelingt das nicht, nutzt die App `Font.system(design: .default)`. Eine Hilfsfunktion `MosFont` prüft per `UIFont(name:size:)` und fällt zurück.

### 7.2 Paketstruktur `Packages/MosKit` (Targets)
Reine, plattformunabhängige Targets (nur Foundation) für Mathematik und Regeln, damit `swift test` auf macOS (und optional Windows) läuft:
- **`MosFusion`** (rein): Kalibrierung, Schwungsegmentierer, Metriken, MSI, Lift-Automat, Air-Time. Nur Foundation, `simd` über eigene kleine Vektor-/Matrix-Typen (Vec3, Mat3, Quat) ohne Apple-Frameworks.
- **`MosCoachCore`** (rein): Trigger-Matrix, Cooldowns, adaptive Zielwerte.
- **`MosBLE`**, **`MosCoach`** (Audio), **`MosMap`**, **`MosVideo`**, **`MosStore`** (Apple-Frameworks).
- Testtargets `MosFusionTests`, `MosCoachCoreTests` mit den Fällen aus 6.7 und 7.5.
- MapLibre-Abhängigkeit: `.package(url: "https://github.com/maplibre/maplibre-gl-native-distribution", from: "6.10.0")`, Produkt `MapLibre` (`import MapLibre`), nur im Target `MosMap`.

### 7.3 `MosBLE`
- `CBCentralManager` mit State Restoration (`CBCentralManagerOptionRestoreIdentifierKey: "mos.central"`).
- Scan nach Service `6D6F7300-5A1E-4C0A-9B7E-2F3C4D5E6F70`. Verbinde **beide** Sensoren parallel über den Namen `MOS_LEFT` und `MOS_RIGHT`. Speichere die Peripheral-IDs und verbinde beim nächsten Start gezielt wieder. Auto-Reconnect mit Backoff 1/2/5/10 s.
- Dekodiere das 88-Byte-Paket exakt nach 5.5:
  - `q = i16/16384`
  - `acc = i16 · 0,488e-3 · 9,80665` (m/s²)
  - `gyro = i16 · 0,070 · π/180` (rad/s)
- Zeit-Sync: nach dem Verbinden Kommando 0x03 mit der monotonen Handyzeit (ms, `u32`), dann alle 30 s.
- Notify-Abo auf Stream, Status, Battery. Stream starten mit 0x01 beim Start der Session. Kalibrierdaten (R_BS, θ₀) in Characteristic 6D6F7304 schreiben und beim Verbinden lesen.
- Paarung der Samples beider Seiten über den nächsten Zeitstempel (Toleranz 6 ms).
- Dokumentiere in der README: App muss im Vordergrund oder im erlaubten Hintergrundmodus laufen. Die BLE-Hintergrundverbindung hält iOS, solange `bluetooth-central` aktiv ist.

### 7.4 `MosFusion` – Umsetzung
Setze Kapitel 6 vollständig um (alle Formeln, Schwellen, Gewichte unverändert), inklusive: Kalibrier-Zustandsmaschine mit Fortschrittsanzeige („Stehe ruhig … Fahre los … Kalibriert"), Slope-Korrektur mit Fallback β = 0, Schwungsegmentierer, alle Metriken, Run-Aggregation (Medianwerte), MSI-Berechnung, Lift-Automat, Air-Time, Höchstgeschwindigkeit, Höhenmeter.

### 7.5 `MosCoach` (Audio) und `MosCoachCore` (Regeln)

**Audio-Engine (`MosVoice`)** – exakt so:
```swift
let s = AVAudioSession.sharedInstance()
try s.setCategory(.playback, mode: .voicePrompt,
                  options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
try s.setActive(true)
// Clips der Ansage nacheinander abspielen (AVAudioPlayer-Kette, Session bleibt aktiv)
// nach dem letzten Clip: 0,3 s warten, dann
try s.setActive(false, options: .notifyOthersOnDeactivation)   // Musik wird wieder lauter
```
- Bei Aktivierungsfehler (`isBusy`) bis zu 3 Wiederholungen im Abstand von 0,3 s.
- **Keine** Option `.allowBluetooth` (das würde AirPods auf schlechtes HFP umschalten). Ausgabe über A2DP.
- Die Session ist nur während einer Ansage aktiv. Keine Dauer-Stille-Audio.
- Eine Ansage besteht aus Segmenten (Satzteil-Clips und Zahlen-Clips), die lückenlos nacheinander laufen.
- Fallback ohne Clip: `AVSpeechSynthesizer` mit `de-DE`. `usesApplicationAudioSession = true`, danach manuell deaktivieren.
- **AirPods-Tap:** `MPRemoteCommandCenter` (Play/Pause = Coach stumm/an). Best-effort. Dokumentiere in der README, dass das nur funktioniert, solange die App „Now Playing" besitzt. Zusätzlich große Stumm-Taste in der UI.

**Takt:** Während der Fahrt höchstens eine Kurzansage alle **20 s** (≤ 3 s Dauer), nur am Kantenwechsel oder in der Geradeausphase. Lob höchstens 1× pro 30 s. Ausführliche Analyse nur im Lift. Pro Run genau **ein Fokus**. Die Cues folgen dem Fokus, Warnungen (Sensor verrutscht, Akku) gelten immer.

**Trigger-Matrix (Startwerte; Texte wörtlich, `{n}` = Zahlwort-Clip):**

| ID | Bedingung | Zeitpunkt | Ansage |
|---|---|---|---|
| `aframe` | `EA_out − EA_in > 8°` in ≥ 3 von 5 Schwüngen | nächste Geradeausphase | „Innenski flacher als der Außenski – {n} Grad Differenz. Kipp das Innenknie aktiv mit in die Kurve. Beide Ski auf gleiche Kante." |
| `wedge` | Parallelität < 70 % und EA < 20° | Lift | „Du öffnest beim Einleiten noch zum Pflug. Nächster Lauf: Belastungswechsel früher, Ski parallel drehen, nicht ausstemmen." |
| `backseat` | `Δθ < −3°` in > 40 % der Steuerphasen oder kein Forward Move in ≥ 4 von 6 Schwüngen | Kantenwechsel | „Rücklage. Schienbein an die Zunge, Druck auf die Schaufel. Hände nach vorn." |
| `slow_edge` | Roll Rate < 0,6 × Zielwert (Start 120 °/s) | Kantenwechsel | „Zu träges Umkanten. Körperschwerpunkt nach vorn-innen, Hüfte früher über die Ski kippen." |
| `late_edge` | EE < 50 bei EA > 30° | Lift | „Deine Kante kommt erst nach dem Scheitel. Im nächsten Lauf: Kippen bereits in der Einleitung – erst Kante, dann Druck." |
| `asym` | Median-EA links vs. rechts > 6° | Lift | „{side}schwünge {n} Grad flacher als die andere Seite. Fokus nächster Lauf: {side}kurven, Außenski früher belasten." (`{side}` = „Links" oder „Rechts") |
| `good_turn` | EA ≥ Ziel, ES ≥ 85, EE ≥ 70, kein Flag | sofort, max. 1×/30 s | „Sauber. {n} Grad, beide Ski synchron. Genau so weiter." |
| `streak` | ≥ 5 Schwünge in Folge in der Zielzone | sofort | „{n} in Folge in der Zielzone. Halte den Rhythmus." |
| `run_summary` | Wechsel in LIFT | Lift | „Lauf {n}: {n} Schwünge, {n} in der Zielzone, maximaler Kantenwinkel {n} Grad. Index {n}. Fokus {focus}." |
| `shifted` | Achsabweichung > 10° | sofort | „{side} Sensor hat sich verschoben. Strap nachziehen, ich kalibriere neu." |
| `battery` | Akku < 15 % | Lift | „{side} Sensor unter fünfzehn Prozent. Heute Abend laden – nicht in der Kälte." |

Weitere feste Sätze (für `phrases_de.json`):
- „Mo's bereit. Beide Sensoren verbunden."
- „Linker Sensor getrennt." / „Rechter Sensor getrennt."
- „Kalibrierung gestartet. Steh ruhig." / „Kalibrierung abgeschlossen."
- „Fokus: Kanten." / „Fokus: Balance." / „Fokus: Parallelität." / „Fokus: Rhythmus."
- „Sprung. {n} Zehntelsekunden Flugzeit."

**Stimme/Stil:** ruhig, technisch, präzise, leicht streng, aber motivierend, wie ein ÖSV/DSV-Techniktrainer. Verwende die Begriffe Aufkanten, Kantenwechsel, Belastungswechsel, Vorlage, Innenski, Außenski, Hüfte, Körperschwerpunkt.

**Adaptive Zielwerte** (`MosCoachCore`):
- Je Metrik m gibt es einen Zielwert `Z_m` und eine Zielzone (≥ bei Güte-, ≤ bei Fehlermetriken). Trefferquote `h` = Anteil der Schwünge in der Zone.
- `h ≥ 0,70` in **2 aufeinanderfolgenden Runs** → `Z_m ← Z_m + Δ_m` (EA +2°, EE +5, ES +3, Roll Rate +10 °/s, Rücklage-Toleranz −0,5°).
- `h < 0,30` → `Z_m ← Z_m − Δ_m/2` (Frustrationsschutz).
- Fahrerprofil als EWMA (α = 0,2), geführt pro Schwungtyp (kurz < 1,2 s, lang ≥ 1,2 s).
- Fokuswechsel erst, wenn `h ≥ 0,7` über 3 Runs erreicht ist, oder nach 4 Runs ohne Fortschritt (dann die nächstschwächste gewichtete Metrik).
- **Startwerte nach MSI:** MSI < 100 → EA-Ziel 25°; 100–125 → 35°; > 125 → 45°.
- Schreibe Unit-Tests für Auslösung, Cooldowns und Zielwert-Anpassung.

### 7.6 `MosMap`
- MapLibre Native iOS ≥ 6.10 (`import MapLibre`, `MLNMapView` in `UIViewRepresentable`).
- Quellen aus lokalen **PMTiles**. URL-Schema laut MapLibre-Doku: `pmtiles://` + `file://`-URL. **Konsultiere vor dem Schreiben** die Doku https://maplibre.org/maplibre-native/ios/latest/documentation/maplibre-native-for-ios/pmtiles/ (WebFetch) und halte dich an die dort gezeigte API. Der Cloud-Build ist der letzte Schiedsrichter.
- **Stil:** `maps/mos_style.json` ist eine Vorlage mit Tokens `{{BASE_PMTILES}}`, `{{SKI_PMTILES}}`, `{{CONTOURS_PMTILES}}`, `{{GLYPHS}}`. Zur Laufzeit ersetzt `MapStyleLoader` die Tokens durch die echten Dateipfade (Application Support bzw. Bundle), schreibt eine temporäre JSON-Datei und lädt sie als Style-URL. PMTiles-Quellen nehmen **nicht** am Offline-Pack-Caching teil, Dateien müssen vollständig lokal liegen.
- **Layer:**
  - dunkle Basis (Hintergrund #0F141B, Wasser #0A2A3A, Wald #12201A, Straßen #232B36)
  - Höhenlinien: dünn `#2A3646`, jede 100-m-Linie stärker `#3C4B60` mit Höhenbeschriftung
  - Pisten nach `difficulty`: `novice` #6CB4FF, `easy` #2E7DFF, `intermediate` #FF3B30, `advanced`/`expert`/`freeride` #111111 mit **weißem Halo** (zusätzliche breitere weiße Linie darunter)
  - Lifte gestrichelt `#F2F5F7`
  - Ski-Gebiete als Fläche, leicht transparent
- **3D-Anmutung:** Kamera-Pitch 45° umschaltbar (Höhenlinien + Perspektive). Echtes MLNTerrain ist nicht Teil von V1, dokumentiere das in `VERIFICATION.md`.
- **Farbcodierte GPS-Spur:** Pro GPS-Segment ein Feature mit Eigenschaft `ea` (Kantenwinkel), `line-color` per Interpolation: 0° `#3A4A5E` → 30° `#19E3C8` → 50° `#2FFFCF` → 70° `#7B5CFF`. Live aktualisiert, nach dem Lauf als Replay.
- **Karten-Download-Manager:** Gebündelt sind die SkiWelt-Karten (siehe Phase 8). Die große Österreich-Basis (z0–12) lädt die App einmalig per `URLSession` (Background-Download, fortsetzbar) von `MosMapDownloadBase + "at_base.pmtiles"` nach `Application Support/maps/`. Zeige Fortschritt und Größe. Fehlt die Datei, fällt die Karte auf die gebündelte SkiWelt-Basis (Zoom beschränkt) zurück.
- **Attribution** (Karte unten rechts und Info-Seite), wörtlich: „Daten von OpenSkiData / OpenSkiMap.org, © OpenStreetMap-Mitwirkende (ODbL), Skimap.org, Who's On First, © Mapterhorn · Karten © Protomaps".
- Glyphen: `asset://`-Pfade auf gebündelte SDF-PBFs (siehe Phase 8).

### 7.7 `MosVideo`
- Video wählen per `PHPickerViewController` (Videos). Synchronisation über die Aufnahmezeit (`AVAsset.creationDate` bzw. `PHAsset.creationDate`) gegen die Sessionzeit, plus manueller **Offset-Schieber ±5 s**.
- Rendering mit `AVMutableVideoComposition` + `AVVideoCompositionCoreAnimationTool` und einem `CALayer`-HUD, gespeist aus den Sessiondaten (nächster Zeitpunkt, 10 Hz): Sprechblase „ECHTZEIT", Fokus (z. B. „BALANCE"), Fortschrittsring in Mint, Kantenwinkel links/rechts, G-Kraft, km/h, MSI, Turns, Distanz.
- Export H.264/HEVC 1080p über `AVAssetExportSession`, anschließend in die Fotos-Mediathek speichern. Fortschrittsanzeige.
- Das HUD ist eigenes Design (kein Carv-Look).

### 7.8 `MosStore` und UI
- **SwiftData:** `Session`, `Run`, `TurnRecord`, `CoachProfile` (Zielwerte), `DeviceInfo`. Rohdaten als komprimiertes Binary (Anhang je Run) für Replay und Video-HUD.
- **Design:**
  - Hintergrund `#0B0E13`, Karten `#151A22`, Akzent Mint **`#2FFFCF`**, Verlauf Türkis `#19E3C8` → Violett `#7B5CFF` (Coaching-Karte), Warnung `#FF5C7A`, Text `#F2F5F7` / sekundär `#8A94A6`.
  - Zahlen in tabellarischen Ziffern (`.monospacedDigit()`).
  - **Handschuhbedienung:** Touch-Ziele ≥ **64 × 64 pt**, Start/Stop **120 pt**.
- **Tab-Leiste:** You · Activity · Crew · Coach · **Ski** (Mitte, große runde Taste).
- **Screens:**
  - Home: Karte plus MSI-Karte („MSI 137" mit Verlaufsfläche, Untertitel).
  - Live-Ski: dunkel, leuchtende Kurvenspur als SwiftUI-`Canvas` mit Glow, **eigene** stilisierte Silhouette, große Zahlen (Kantenwinkel L/R, Speed, MSI live), Stumm-Taste, Fokus-Kachel („Kurze Schwünge" o. ä.).
  - Statistik-Leiste: Zeit · Turns · Höhenmeter · Distanz.
  - Activity: Runs je Tag, Replay.
  - Crew: lokales Leaderboard (Tabs MSI / KANTEN / BUCKEL), Austausch per AirDrop-JSON-Export/-Import.
  - Coach: regelbasierter Chat mit Run-Daten („Wie war ich heute?"), kein Online-LLM.
  - Einstellungen: Sensor-Verbindung (Akku, Seite, Identifizieren per LED-Blink), Kartendownload, Stimme an/aus, Video-Overlay, Datenexport, Info/Attribution.
- Alle Texte Deutsch.

---

## 8. PHASE 8 – OFFLINE-KARTEN-PIPELINE (`maps/`)

### 8.1 Pipeline (`maps/build_maps.py`, Python-CLI)
Aufruf: `python maps/build_maps.py --profile skiwelt|austria|all [--contours-scope skiwelt|ski-areas]`. Sie lädt, filtert und tiled in Reihenfolge:

1. **OpenSkiData** (Lizenz ODbL, höchstens **1 Download pro Tag**: lege Dateien in `maps/cache/` ab und überspringe den Download, wenn sie jünger als 24 h sind). Lies auf https://openskidata.org/ die aktuellen Download-URLs der GeoJSON-Dateien (`runs`, `lifts`, `ski_areas`). Filtere auf Österreich (Bounding Box `[9.45, 46.35, 17.25, 49.05]` und, wenn vorhanden, `properties.places`/Land AT). Behalte bei `runs` nur `uses` mit `downhill`, bei `lifts` alle Typen.
2. **Basiskarte (Protomaps):** Finde den jüngsten Build unter `https://build.protomaps.com/YYYYMMDD.pmtiles` (HEAD-Requests rückwärts ab heute, bis zu 14 Tage). Lade die `pmtiles`-CLI (Go-Binary) von der GitHub-Releases-Seite `protomaps/go-pmtiles` (Windows-x86_64-ZIP) nach `maps/cache/bin/`. Dann
   - `pmtiles extract <build> maps/out/skiwelt_base.pmtiles --bbox=12.00,47.36,12.42,47.58 --maxzoom=15`
   - `pmtiles extract <build> maps/out/at_base.pmtiles --bbox=9.45,46.35,17.25,49.05 --maxzoom=12`
3. **Höhenlinien (ohne GDAL):** DEM aus Terrarium-Kacheln `https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png` (z13 für die SkiWelt, z12 für Skigebiete in Österreich). Dekodierung: `h = R·256 + G + B/256 − 32768`. Mosaik bauen, leicht glätten (Gauß σ = 1), Isolinien alle **20 m** mit `skimage.measure.find_contours`, Pixel → Lon/Lat, vereinfachen. Attribut `ele` (Meter). Der Scope `skiwelt` erzeugt nur die SkiWelt-Box, `ski-areas` alle Skigebiete aus `ski_areas.geojson` mit 2 km Puffer.
4. **Tiling ohne tippecanoe (Pflicht, plattformunabhängig):** `maps/geojson_to_pmtiles.py` ist ein eigener reiner Python-Tiler: Shapely (`clip_by_rect`, `simplify` je Zoom), `mapbox_vector_tile.encode` (Extent 4096) und der `pmtiles`-Writer. Layer-Namen `runs`, `lifts`, `ski_areas`, `contours`. Zoom 6–14 (`contours` 11–15, bei z < 13 nur Linien mit `ele % 100 == 0`). Falls ein lokales `tippecanoe` gefunden wird, darfst du es optional nutzen. Der Python-Tiler muss ohne laufen.
5. **Glyphen und Sprites:** `maps/fetch_assets.py` lädt aus `protomaps/basemaps-assets` den Fontstack „Noto Sans Regular" (PBF-Bereiche `0-255` und `256-511`) nach `ios/Mos/Resources/Glyphs/Noto Sans Regular/` (auch für `Noto Sans Medium`).
6. **Ergebnis:** `maps/out/skiwelt_base.pmtiles`, `at_base.pmtiles`, `ski_at.pmtiles`, `contours_skiwelt.pmtiles` (lokal), `contours_at.pmtiles` (im CI-Lauf). Kopiere die kleinen Dateien (`skiwelt_base`, `ski_at`, `contours_skiwelt`) nach `ios/Mos/Resources/Maps/` (ins Bundle). Prüfe jede PMTiles-Datei mit dem `pmtiles`-Python-Reader (Header gültig, Zoom-Bereich, Tile-Anzahl > 0) und gib Größen aus. Warne, wenn eine bundlefähige Datei > 90 MB ist (GitHub-Limit 100 MB).

### 8.2 Lokaler Lauf
Führe lokal `--profile skiwelt` aus und protokolliere Größen/Dauer. Für `austria` genügt ein Test der Extraktion mit kleiner Box. Der volle Lauf geschieht im CI (8.3).

### 8.3 CI-Workflow `maps.yml` (ubuntu-latest, manuell auslösbar)
Er führt `python maps/build_maps.py --profile all --contours-scope ski-areas` aus und veröffentlicht `at_base.pmtiles` und `contours_at.pmtiles` per `gh release create/upload maps-v1` als Release-Dateien des Repos. Der iOS-Build trägt die Basis-URL zur Laufzeit selbst ein (Schritt in `ios.yml`): `MosMapDownloadBase = https://github.com/${{ github.repository }}/releases/download/maps-v1/`. Das setzt `PlistBuddy` in die gebaute `Info.plist`. Das Repo bleibt öffentlich (kostenlose macOS-Minuten und Release-Downloads ohne Login).

---

## 9. PHASE 9 – DEUTSCHES AUDIO-PACK (`audio/`)

- **`audio/phrases_de.json`:** Alle Sätze aus 7.5 mit `id`, Segmentliste (Text- und Zahlenplatzhalter `{n}`/`{side}`/`{focus}`) und Kategorie (`run` ≤ 3,5 s oder `lift`).
- **`audio/gen_audio.py`:** Erzeugt mit `edge-tts` (kostenlos, ohne API-Key) und der Stimme **`de-DE-ConradNeural`** (alternativ `--voice de-DE-KillianNeural`). Parameter für den ruhigen, autoritären Ton: `--rate=-4%`, `--pitch=-2Hz`.
  - Satzteile ohne Platzhalter werden als ein Clip erzeugt. Sätze mit Platzhaltern werden in Text-Segmente und Zahlen-Segmente zerlegt.
  - **Zahlwörter 0–160** als eigene Clips `num_000` … `num_160` („null" … „einhundertsechzig"), dazu „Grad", „Prozent" und die Seitenwörter „Links", „Rechts", „Linker", „Rechter".
  - **Nachbearbeitung mit FFmpeg:** 150 ms Stille am Anfang, Normalisierung auf **−16 LUFS** (`loudnorm=I=-16:TP=-1.5:LRA=11`, zweipassig), Kodierung AAC `.m4a` mit 64 kbit/s, mono, 44,1 kHz.
  - Ausgabe nach `ios/Mos/Resources/Voice/` mit dem Manifest `manifest.json` (Phrase-ID → Segment-Clipliste).
- **Prüfungen (Pflicht, ausführen):**
  - Jeder `run`-Satz ≤ 3,5 s (`ffprobe`).
  - Gemessene Lautheit je Clip −16 ± 1,5 LUFS (`ffmpeg … ebur128`).
  - Alle Zahlen 0–160 vorhanden.
  - Gesamtgröße < 15 MB.
- Gelingt die Edge-TTS-Netzverbindung nicht, notiere das in `VERIFICATION.md` und setze den Fallback `AVSpeechSynthesizer` in der App (Manifest leer).

---

