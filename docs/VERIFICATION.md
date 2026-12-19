# Verifikation

Stand: 19.12.2026, geprüft auf diesem Windows-PC.

- ✅ gebaut und lokal getestet
- 🟡 gebaut, aber lokal nicht testbar
- ❌ nicht erledigt, mit Grund

## Abnahmekriterien

| Nr. | Anforderung | Status | Was wirklich geprüft wurde |
|---|---|---|---|
| 1 | Werkzeuge installiert, `check_env.ps1` grün | ✅ | Lauf: „UMGEBUNG OK“, alle Pflichtwerkzeuge gefunden |
| 2 | `EINKAUFSLISTE.md`, geprüfte Links, 28,0 mm, Micro-USB, unter 249 € | ✅ | Alle 7 Produktlinks HTTP 200. Suchlinks nicht prüfbar (Amazon weist die Abfrage ab). Summe 174,60 €. **Board in 4 von 5 Shops ausverkauft.** |
| 3 | STL-Dateien wasserdicht (geschlossenes Netz), 36 × 74 × 28,0 mm | ✅ | `validate_cad.py`: „CAD OK“. Kein Druck, keine Passprobe, keine Prüfung gegen echtes Wasser |
| 4 | `MOS_LEFT.uf2` und `MOS_RIGHT.uf2`, UF2-Magic | ✅ | Je 287.232 Bytes, Magic 0x0A324655, Familie 0xADA52840. **Auf keinem Board ausgeführt** |
| 5 | Host-Test der Mahony-Fusion | ✅ | Grün (29,96° statt 30° nach 3 s) |
| 6 | Python-Referenztests | ✅ | 12 von 12 grün |
| 7 | iOS-Code vollständig, `ios.yml` vorhanden, Swift-Tests | 🟡 | 25 von 25 Swift-Tests der Rechenkerne unter Windows grün. Alle 32 Swift-Dateien syntaktisch fehlerfrei. **Die App wurde nie kompiliert** |
| 8 | SkiWelt-Karten im Bundle, Quellenzeile im Code | ✅ | Karten erzeugt, Stil geprüft und im Browser mit MapLibre GL JS angesehen. In MapLibre für iOS nicht geprüft |
| 9 | Audio-Pack vollständig, Lautheit und Dauer | ✅ | `gen_audio.py`: „AUDIO OK“. Niemand hat es auf dem iPhone gehört |
| 10 | `README_START_HIER.md` vollständig, Pfade stimmen | ✅ | Alle genannten Pfade per Skript geprüft |
| 11 | Git-Repo, sauber committed, nichts über 100 MB | ✅ | Größte Datei 18,8 MB |
| 12 | Kein „Ski:IQ“, keine Carv-Elemente | ✅ | `Select-String` über Code und Dokumente: Treffer nur in `RECHT_HINWEISE.md`, `SPEC.md` und dieser Datei, als Hinweis |
| 13 | Keine bezahlten Apple-Entitlements | ✅ | Keine Entitlements-Datei, keine der gesperrten Funktionen im Code |

## Nicht erledigt

| Punkt | Status | Grund |
|---|---|---|
| Push zu GitHub, Cloud-Build, `ios/out/Mos.ipa` | ❌ | `gh auth status`: auf diesem PC ist niemand bei GitHub angemeldet. Anleitung in der README, Schritt 5 |
| Karten für ganz Österreich | ❌ | Laufen erst in der Cloud (`maps.yml`). Lokal nur mit einem kleinen Testausschnitt geprüft |
| Beide GitHub-Workflows | 🟡 | Geschrieben, aber nie ausgeführt |
| Bluetooth, Sensorwerte, Kalibrierung am Schuh | 🟡 | Keine Hardware vorhanden. Geprüft nur mit simulierten Daten (53 Schwünge, Montageachsen auf 3° und 1° genau) |
| Kälte, Akkulaufzeit, Ruhestrom, Dichtheit | 🟡 | Keine Hardware vorhanden |
| Video-Overlay, Musik leiser stellen, Aufzeichnung im Hintergrund | 🟡 | Nur auf dem iPhone testbar |
| Richtigkeit der Coaching-Schwellen und des MSI | 🟡 | Startwerte, brauchen den Feldtest |

## Gesamtlauf `tools/build_all.ps1 -Parallel`

| Schritt | Ergebnis | Sekunden |
|---|---|---|
| Werkzeuge | OK | 3 |
| Python-Tests | OK | 2 |
| Firmware (Host-Test und beide UF2) | OK | 37 |
| Gehäuse (Export und Prüfung) | OK | 66 |
| Karten SkiWelt | OK | 113 |
| Audio | OK | 59 |
| Swift-Tests | OK | 30 |
| Einkaufsliste | OK | 1 |

Die Reihenfolge ohne `-Parallel` wurde nicht eigens getestet.

## Auf diesem PC verändert

- Installiert: OpenSCAD, Arduino CLI, GitHub CLI, WinLibs GCC, Swift, dazu Python-Pakete, der Arduino-Core `adafruit:nrf52` und Arduino-Bibliotheken in `Documents\Arduino\libraries`.
- Die Konfiguration der Arduino CLI wurde neu angelegt (`config init --overwrite`). Ob es vorher schon eine gab, wurde nicht geprüft. Eine ältere eigene Konfiguration wäre überschrieben.

## Fehler, die beim Testen gefunden und behoben wurden

- Längsachse um 180° verdreht, weil der GPS-Kurs zu spät kommt. Das Vorzeichen kommt jetzt aus der Drehrate.
- Ansage „Index null“ bei kurzen Läufen. Dafür gibt es jetzt eine eigene Ansage ohne Index.
- Schriftadresse der Karte auf `file://` umgestellt, weil `asset://` für iOS nicht belegt war. Am iPhone noch offen.
