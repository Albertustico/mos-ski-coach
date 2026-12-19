# Testbericht

Nur Tests, die wirklich gelaufen sind. Ein Test im Simulator ist kein Gerätetest.

## Bestanden
| Art | Anzahl | Wo |
|---|---|---|
| Rechenkern (MosCore, MosFusion, MosCoachCore) | 121 | GitHub Actions, macOS |
| App-Tests: Katalog, Symbole, Kontrast, Speicherung, Backup, Bridge-Schlüssel, Browser-Regeln, Texterkennung mit gedruckter Schrift, PDF, fehlendes Internet | 16 | iPhone-Simulator |
| Bedienungstests: Bereiche, alle Sub-Apps, alle Ansichten einmal öffnen, Aufgabe anlegen, Ausgabe über JARVIS buchen, Design wechseln, Übung starten, STOP-Knopf erreichbar | 9 | iPhone-Simulator |
| Claude Bridge | 8 | Windows, Node |
| Prüfung der fertigen IPA | 17 Punkte | GitHub Actions und Windows |

Dazu Bilder von iPhone und iPad aus vier Simulator-Läufen. Angesehen wurden alle Sub-Apps, ausgewählte Funktionen und alle sechs Designs, nicht jede einzelne Ansicht.

## Auffällig
Auf dem iPad-Simulator blieb der Bildschirm bei einzelnen Starts lange leer. In einer eigenen Messung ([Lauf 50552903746](https://github.com/Albertustico/mos-ski-coach/actions/runs/50552903746)) brauchten die ersten zwei Starts nach dem Hochfahren des Simulators 34 und 59 Sekunden, die folgenden 13 nur 1 bis 5 Sekunden. Im leeren Moment wartete die App und rechnete nicht. Das spricht für den kalten Simulator als Ursache, bewiesen ist es nicht. Die Startzeit auf einem echten iPad steht deshalb auf der Geräteliste.

## Nicht ausgeführt
- Alles aus [DEVICE_TEST_CHECKLIST.md](DEVICE_TEST_CHECKLIST.md): Installation, AirPods, echtes GPS, Kamera, Face ID, Akku, Wärme, Bluetooth-Sensoren.
- Handschrift, echte Sportvideos, echte Verträge, echte Bling-CSV-Dateien.
- Bedienungstests auf dem iPad. Dort gibt es nur Bilder.
- Verbindung zwischen einem echten iPhone und der Claude Bridge. Geprüft sind beide Seiten getrennt und derselbe Schlüssel auf beiden Seiten.

## Im Test gefundene und behobene Fehler
- JARVIS-Knopf verdeckte „Control“.
- Wechselkurse trugen ein Eurozeichen.
- Ski zeigte ohne Sensoren 0° Kantenwinkel.
- Die untere Leiste verdeckte den STOP-Knopf und das Ende langer Ansichten.
- JARVIS-Knopf fehlte auf dem iPad.
