# Design-Notizen: Entscheidungen und Abweichungen

> **Historisch.** Was hier zu Feather, UF2 und nRF52840 steht, gilt nicht für den M5StickC PLUS2. Aktuell: [tools/bench/BENCH.md](../tools/bench/BENCH.md).

Die Vorgabe ist `docs/SPEC.md`. Hier steht, wo davon abgewichen wurde und warum.

## Gehäuse

- **Länge der Dichtschnur: 36 mm** (33,2 mm Umfang + 3 mm, berechnet in `cad/out/report.json`).
- Die unteren Ecken des Fachs haben Radius 6 statt 1 mm. Mit 1 mm würde das Fach in die Klebenut durchbrechen.
- Das Loch für die Sicherungsschnur in der USB-Klappe ist ein 4 mm tiefes Sackloch. Ein Durchgang hätte die Dichtungsnut geschnitten.
- Die Schnurbohrung der Kapsel läuft schräg bei Z = 5 mm.
- Die Wand unter dem vertieften Logo ist 1,4 mm dick.
- Der Strap hat im Kanal insgesamt 1 mm Spiel.
- Ein Satz wiegt gedruckt ca. 34 g (aus dem Volumen berechnet, Dichte 1,01 g/cm³). Das ist mehr als in der Schätzung der Spezifikation.
- Offen: Die Lage des LED-Fensters ist nicht am echten Board geprüft. Der Akku liegt über den Bauteilen des Boards, also vor dem Druck messen.

## Firmware

- Der Mahony-Filter startet 1,5 s lang mit Kp 5 und geht dann auf Kp 1 zurück. So stimmt die Lage nach dem Einschalten schneller.
- Solange kein Bias bekannt ist, wird der erste Ruhewert direkt übernommen.
- Der Bias wird höchstens alle 5 Minuten in den Flash geschrieben (Lebensdauer des Speichers).
- `t_ms` im Datenpaket ist die Zeit des ersten Messwerts.
- **Schlaf:** Für den Bewegungssensor wird kein Interrupt-Pin genutzt. Darum schläft der Chip nur leicht und prüft die Bewegung selbst. Der Ruhestrom ist nicht gemessen.

## Messwerte

- **Vorzeichen der Längsachse:** Es kommt aus der Drehrate um die Senkrechte und nicht aus dem GPS-Kurs (Spezifikation 6.2, Schritt 3b). Der GPS-Kurs kommt etwa 1 s zu spät und nur einmal pro Sekunde. Bei kurzen Schwüngen zeigte er im Test genau das falsche Vorzeichen, die Achse war um 180° gedreht.
- **Nicken:** Verglichen wird mit dem Stand auf flachem Boden, wie vorgegeben. Im Hang neigt sich der ganze Ski nach vorn. Das kann Rücklage verdecken. Der Schalter `compensatePitchForSlope` zieht die Hangneigung ab und ist ausgeschaltet. Im Feld vergleichen.
- Zusätzliche Schwellen: raues Gelände ab 0,45 g Streuung bei unter 6 m/s, höchstens 3 s Lücke zwischen gewerteten Schwüngen, höchstens 40 m Abstand zur Piste.
- Eine gespeicherte Montagekalibrierung gilt nur 3 Stunden, weil der Sensor am Strap verrutscht.
- Die z-Achse wird nach der Kalibrierung nicht nachgeführt.

## App

- Alle Rechnungen laufen auf einer Warteschlange (`mos.engine`), die Oberfläche auf dem Hauptthread.
- Reine Rechenteile liegen in eigenen Paketen ohne Apple-Bibliotheken (`MosFusion`, `MosCoachCore`, `MosMapCore` und die Protokolldatei von `MosBLE`). So laufen ihre Tests auch unter Windows.
- Läufe mit weniger als 8 Schwüngen am Stück bekommen keinen MSI. Dafür gibt es die zusätzliche Ansage `run_summary_short`.
- Lange Sätze spricht der Coach nur im Lift, beim Fahren kurze Auszüge.
- Zahlen über 160 spricht die eingebaute iOS-Stimme.
- Der Coach-Chat arbeitet mit festen Regeln und ohne Sprachmodell. Er braucht kein Netz.
- Fehlt im Video die Aufnahmezeit, beginnt das Overlay am Anfang des Laufs. Der Regler verschiebt es um ± 5 s.

## Karten

- Ist die Österreich-Karte geladen, zeichnet die App jede Grundebene zweimal: grob für Österreich, darüber die genaue SkiWelt.
- Es sind mehr Schriftbereiche dabei als vorgegeben. Fehlt ein Bereich, verschwinden ganze Beschriftungen.
- Schriften und Karten werden über `file://`-Adressen geladen. Downloads liegen in `Library/MosMaps`, damit der Pfad keine Leerzeichen hat.
- Echtes 3D-Gelände fehlt in Version 1. Die Taste „3D“ neigt die Karte.
- Die Österreich-Karte lädt nur im WLAN.

## Einkauf

- Die Summe rechnet mit dem Board-Preis von OpenELAB, weil der Feather Sense bei den drei vorgegebenen Shops ausverkauft war.
- Die README nennt `sideloadly.io` statt `sideloadly.org`. Letztere ist nicht die offizielle Seite.
