# Mo’s Ski Coach · M5StickC PLUS2

Aktueller Einstieg für die eigenständige App auf dem Branch codex/ski-coach-atom.

1. Je einen M5StickC PLUS2 (K016-P2) per USB-C-Datenkabel verbinden. Die BIN-Dateien in firmware/out sind vollständige 8-MB-Images ab Adresse 0x0 für genau dieses Board. Links MOS_LEFT.bin und rechts MOS_RIGHT.bin verwenden. Die früheren UF2-Dateien gehören zu einem anderen Gerät. Vollständiges Flashen überschreibt die bisherige Firmware und die Einstellungen auf dem Board.
2. Beim Start die Seitenanzeige am TFT kontrollieren. Für den ersten Passversuch die [CAD-Anleitung](cad/README.md) verwenden.
3. ios/out/Mos.ipa mit Sideloadly selbst signieren. Beide Sensoren unter Ski prüfen, Skischuhe wählen und START drücken. Ruhig stehen, dann im Stand die Seiten in den Einstellungen prüfen. Die Achsenkalibrierung braucht zusätzlich Bewegungsdaten beim Fahren.
4. Free Ski beginnt passiv. Weitere Programme unter Coach. Auswertung, Videostudio, Kurvenmarker und lokale Exporte unter Analyse.

Erster Tag mit den Sensoren: [tools/bench/BENCH.md](tools/bench/BENCH.md)

[Build, Messgrenzen und Feldtest](HANDOVER_TO_CLAUDE.md)

---

## Archiv der früheren Hardware

Die folgenden historischen Bestell-, Lade-, Druck-, Bedien- und Flashanweisungen sind für den PLUS2 ungültig.

Alle Pfade beziehen sich auf den Projektordner `C:\DAS STEAM GAME\mos-ski-coach`.

## 1. Was du bekommst

- **2 Sensoren** (links und rechts), je ein fertiges Bluetooth-Board mit Akku. Du musst nicht löten.
- **2 Gehäuse** zum Drucken lassen. Sie sitzen am 45-mm-Powerstrap des Skischuhs.
- **Eine iPhone-App** mit Live-Anzeige, Karte ohne Netz, Laufanalyse, Crew-Vergleich und Video-Overlay.
- **Einen deutschen Sprach-Coach**, der dir Tipps auf die Kopfhörer gibt.
- **Mo's Ski-Index (MSI)** von 0 bis 160 als Gesamtwert.

Was davon geprüft ist und was nicht, steht in [docs/VERIFICATION.md](docs/VERIFICATION.md).

## 2. Schritt 1 – Teile bestellen

1. Öffne [EINKAUFSLISTE.md](EINKAUFSLISTE.md).
2. Kläre zuerst das Board (Zeile 1). Es war am 19.12.2026 in fast allen Shops ausverkauft. Bestelle den Rest erst, wenn du 2 Boards bekommst.
3. Klicke dann die übrigen Links an. Zusammen kostet alles ca. 175 €.
4. Das Board hat eine **Micro-USB-Buchse**, kein USB-C. Du brauchst ein **Daten**kabel.
5. Kaufe den **Original-Akku von Adafruit**. Bei No-Name-Akkus kann die Polung vertauscht sein, und das zerstört das Board.

## 3. Schritt 2 – Gehäuse drucken lassen

1. **Warte, bis Board und Akku da sind, und miss sie** mit dem Messschieber. Vergleiche mit der Tabelle in [cad/README.md](cad/README.md). Passt etwas nicht, ändere die Zahl in `cad/mos_capsule.scad` und starte `cad/export.ps1` (oder bitte Claude darum).
2. Öffne https://jlc3dp.com/ und lade diese Dateien hoch: `cad/out/bottom.stl`, `cad/out/top.stl`, `cad/out/usb_flap.stl`.
3. Wähle Einheit **mm**, Verfahren **MJF (HP Multi Jet Fusion)**, Material **„PA12-HP Nylon“**, Farbe **Schwarz**.
4. Bestelle **zuerst nur einen Prototypsatz**: 1 × bottom, 1 × top, 1 × usb_flap.
5. Schiebe den Prototyp auf deinen echten 45-mm-Powerstrap und lege Board und Akku lose ein.
6. Passt alles, bestelle den zweiten Satz und eine Ersatzklappe.

## 4. Schritt 3 – Sensoren flashen

1. Schließe das erste Board mit dem Micro-USB-Datenkabel an den PC an.
2. Drücke den Reset-Knopf zweimal schnell hintereinander. Ein Laufwerk `FTHRSNSBOOT` erscheint.
3. Ziehe `firmware/out/MOS_LEFT.uf2` auf das Laufwerk. Es verschwindet danach von selbst.
4. Klebe ein „L“ auf dieses Board.
5. Wiederhole das mit dem zweiten Board und `firmware/out/MOS_RIGHT.uf2`. Klebe ein „R“ auf. **Links und rechts nicht vertauschen.**
6. Die LED blinkt nach dem Start: **1-mal = links, 2-mal = rechts.**
7. Test: Öffne die kostenlose App „nRF Connect“ auf dem iPhone. Der Sensor muss dort mit dem Service `6D6F7300-…` erscheinen.

## 5. Schritt 4 – Zusammenbau

**Teste beide Sensoren vollständig mit der App, bevor du klebst.** Das Gehäuse ist danach nicht mehr zerstörungsfrei zu öffnen, und der Akku lässt sich nicht mehr tauschen.

1. **Schutzlack:** Klebe USB-Buchse, Akkubuchse, Reset-Knopf und das Loch des Drucksensors BMP280 ab. Sprühe das Board dünn ein, an der frischen Luft und ohne Akku. Lass es ganz trocknen.
2. **Dichtung:** Schneide die Silikonschnur auf **36 mm**. Verbinde die Enden mit einem Tropfen Sekundenkleber zu einem Ring und lege ihn in die Nut des USB-Stopfens.
3. **Schaum:** Klebe EPDM-Schaum auf den Boden des Fachs. Für den Schaum sind je Seite 0,5 mm eingeplant, der 1-mm-Schaum wird also auf die Hälfte gedrückt.
4. **Board einlegen:** USB-Buchse zur USB-Öffnung, Bauteile nach vorn.
5. **Polung prüfen:** Rot am Akkustecker muss zum „+“ an der Buchse zeigen. Erst dann einstecken.
6. **Akku auf das Board legen.** Nie knicken, quetschen oder anstechen. Lässt sich der Deckel nicht ohne Druck schließen, höre auf und miss nach.
7. **Deckel kleben:** 2K-Epoxid rundum in die Nut, Deckel aufsetzen, leicht fixieren. Nach Angabe des Herstellers aushärten lassen, **nicht** im Ofen oder auf der Heizung.
8. **Sicherungsschnur** durch die Öse ziehen und am Schuh befestigen. Den Stopfen mit einer zweiten Schnur sichern.
9. **Dichtheit prüfen:** Ein leeres, verklebtes Gehäuse mit Küchenpapier darin kurz unter Wasser halten. Die Wasserdichtheit ist berechnet, aber nicht getestet.
10. Den Powerstrap durch den Kanal auf der Rückseite führen.

## 6. Schritt 5 – App aufs iPhone

Die fertige App liegt in `ios/out/MosSkiCoach-Phone.ipa`. Sie misst mit den Sensoren am Schuh oder nur mit dem iPhone in der Oberschenkeltasche, siehe [docs/PHONE_MODE.md](docs/PHONE_MODE.md). GitHub hat sie in der Cloud gebaut. Das Projekt ist öffentlich: https://github.com/Albertustico/mos-ski-coach

**Neuen Build holen** (nur nach Änderungen am Code):

1. Öffne https://github.com/Albertustico/mos-ski-coach/actions und klicke auf den obersten Lauf „iOS“. Warte, bis er grün ist.
2. Lade unten das Artifact **MosSkiCoach-Phone.ipa** herunter und entpacke die ZIP-Datei. GitHub löscht es nach 14 Tagen.
3. Ist der Lauf rot, sag Claude Bescheid. Steht dort „not acquired by Runner“, hatte GitHub nur keinen freien Mac: „Re-run jobs“ klicken.

**Installieren mit Sideloadly.**

1. Lade Sideloadly von **https://sideloadly.io/**. Achtung: Im ursprünglichen Auftrag stand sideloadly.org. Diese Seite ist **nicht** die offizielle und verweist selbst auf sideloadly.io.
2. Schließe das iPhone per USB an und tippe am iPhone auf „Vertrauen“.
3. Ziehe `MosSkiCoach-Phone.ipa` in Sideloadly, gib deine Apple-ID ein (kostenlos reicht) und klicke auf **Start**. Tipp: Nimm dafür eine zweite Apple-ID, weil du das Passwort einem Fremdprogramm gibst.
4. Am iPhone: **Einstellungen → Allgemein → VPN & Geräteverwaltung → deine Apple-ID → Vertrauen**.
5. Verlangt das iPhone den **Entwicklermodus**: Einstellungen → Datenschutz & Sicherheit → Entwicklermodus einschalten und neu starten.

**Grenzen der kostenlosen Apple-ID:** Die Signatur gilt 7 Tage. Höchstens 3 solche Apps gleichzeitig und 10 App-IDs pro 7 Tage. Vor jeder Skireise frisch signieren oder den Sideloadly-Daemon am PC laufen lassen (Auto-Refresh). Das iPhone muss dafür im selben WLAN oder per USB am PC erreichbar sein. Mit einem frisch signierten Build laufen 7 volle Tage auf dem Berg ohne PC.

## 7. Schritt 6 – Karten laden

1. App öffnen → **You → Einstellungen und Sensoren → „Österreich-Karte laden“** (einmalig im WLAN, die Größe wird angezeigt). Es sind ca. 324 MB.
2. Die **SkiWelt Wilder Kaiser – Brixental** ist schon in der App und sofort ohne Netz nutzbar.
3. Teste vor der Fahrt: Flugmodus an, Bluetooth an. Die Karte muss trotzdem erscheinen.

## 8. Schritt 7 – Erster Skitag (Checkliste)

- [ ] App frisch signiert (höchstens 6 Tage alt), iPhone voll, Sensoren voll.
- [ ] Sensoren im Warmen aufwecken: kurz schütteln. Es gibt keinen Schalter. Nach 2 Minuten ohne Bewegung schlafen sie ein.
- [ ] App öffnen und warten, bis beide verbunden sind. In den Einstellungen „LED blinken“: 1 = links, 2 = rechts.
- [ ] Sensoren am Strap festziehen. Sie dürfen nicht wackeln.
- [ ] AirPods verbinden und Musik starten. Sie wird für Ansagen kurz leiser.
- [ ] Taste **„Ski“** drücken, dann **START**. Beide Tasten sind groß genug für Handschuhe.
- [ ] Standort erlauben, später auch „Immer“, wenn das iPhone in der Tasche steckt.
- [ ] Beim Anstellen am Lift auf flachem Boden kurz **ruhig stehen** (Kalibrierung Teil 1). Die ersten 5–10 Schwünge bestimmen die Längsachse (Teil 2).
- [ ] Verstelle die Ansagen nur im Stehen. Schau beim Fahren nicht aufs Handy.
- [ ] Abends die Sensoren nur bei **über 0 °C** laden, nie draußen im Kalten, und nicht unbeaufsichtigt.

**Nach der Saison:** Voll laden und **etwa alle zwei Wochen nachladen**. Die Sensoren schlafen nur, sie schalten nicht ab. Wie schnell sich der Akku dabei leert, ist noch nicht gemessen.

## 9. Fehlersuche

| Problem | Lösung |
|---|---|
| Sensor nicht gefunden | Sensor schütteln. Bluetooth am iPhone prüfen. nRF Connect schließen, denn ein Sensor spricht nur mit einer App. Akku laden. |
| Board reagiert nach dem Einstecken des Akkus nicht | Akku sofort abziehen und Polung prüfen: Rot an „+“. |
| Laufwerk `FTHRSNSBOOT` erscheint nicht | Anderes Kabel nehmen (viele können nur laden). Reset schneller doppelt drücken. |
| Kalibrierung klappt nicht | Der Sensor sitzt locker: Strap festziehen. Flach und 3 Sekunden ruhig stehen. Einstellungen → „Neu kalibrieren“. |
| Links und rechts vertauscht | Sensoren an den Schuhen tauschen oder neu flashen. |
| Keine Ansagen | Stumm-Taste im Ski-Bildschirm, Lautstärke und AirPods prüfen. Einstellungen → „Stimme testen“. |
| Karte bleibt schwarz | App neu starten. Bleibt es so, sag Claude Bescheid: Im Simulator funktioniert die Karte, am echten iPhone ist sie noch nicht getestet. |
| Sideloadly-Fehler | Apple-ID prüfen. Grenze von 3 Apps beachten und eine alte App löschen. iPhone entsperren und per USB verbinden. |
| App startet nach einer Woche nicht mehr | Signatur abgelaufen: mit Sideloadly neu installieren. Nicht vorher löschen, sonst sind die Läufe weg. |
| CI-Build rot | Logdatei in Claude Code einfügen. Claude behebt es. |

## 10. Was noch nicht geprüft ist (ehrlich)

- **Die iOS-App lief noch auf keinem echten iPhone.** Sie startet im iPhone-Simulator, und die Rechenkerne sind getestet (Windows und macOS).
- **Die Hardware ist nicht getestet:** Die Firmware ist gebaut, lief aber noch auf keinem Board.
- Kälte, Akkulaufzeit, Wasserdichtheit und die Passform des Gehäuses sind nicht getestet.
- Die Werte der Metriken und des MSI sind physikalisch begründete **Startwerte**. Sie müssen im Feld nachjustiert werden (Parameter in `ios/Packages/MosKit/Sources/MosFusion/Config.swift` und `ios/Packages/MosKit/Sources/MosCoachCore/Targets.swift`).
- Die Werte sind Trainingshilfen und keine Sicherheitsangaben.

## 11. Feldtest-Plan

1. **Indoor:** Wackeltisch gegen Wasserwaage, Sollwert Roll ± 2°.
2. **Gefrierschrank −18 °C, 2 h:** Bias-Drift mitloggen. Akku vorher nicht im Kalten laden. Ist die Drift nach Kompensation größer als 1 °/s, ist Phase 2 sinnvoll (eigene Platine mit ICM-42688-P).
3. **Laufzeit:** Voll laden und streamen lassen, bis der Sensor ausgeht. Dann dasselbe im Schlaf.
4. **Piste:** 3 Runs. Die Kalibrierung muss nach weniger als 5 Schwüngen konvergieren.

## 12. Rechtliches (Kurzfassung)

Nur privater Gebrauch, kein Verkauf. Siehe [docs/RECHT_HINWEISE.md](docs/RECHT_HINWEISE.md).

---

**Alles neu bauen und prüfen** (für später):

```powershell
powershell -ExecutionPolicy Bypass -File "C:\DAS STEAM GAME\mos-ski-coach\tools\build_all.ps1" -Parallel
```
