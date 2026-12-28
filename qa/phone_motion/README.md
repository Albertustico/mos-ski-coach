# Telefonmodus · Swift-Hosttest

Im Worktree unter Windows mit Swift 6.4.4 und Python 3.12:

```powershell
python -B qa/phone_motion/run.py --base
python -B qa/phone_motion/run.py
python -B tools/phone_tracking_checks.py
```

Der erste Lauf liest die Versionsstände der Swift-Dateien aus PR42 (`372e0c6`) und zeigt die ursprünglichen Fehler. Der zweite Lauf nutzt den aktuellen Worktree und schlägt bei jeder verletzten Prüfaussage fehl. Keine Paketinstallation, keine App-Kompilierung, keine externen Daten. Es werden ausschließlich synthetische Eingaben verarbeitet.

Das Skript führt die echte SessionEngine einschließlich Filter, LiftDetector, Kartenzuordnung und Zusammenfassung im Swift-Interpreter aus. Es verwendet auch die Trajektorien aus PhoneTests, HeightSourceTests und TimeWindowTests. Die Prüfaussagen gehören zum Hostskript. XCTest selbst läuft hier nicht. Ausgenommen sind TrackCodec, MountRecord und der JSON-Eingang der Karte. Der Test übergibt die Linien direkt. Unter Windows ersetzt er Foundation durch ucrt, UUID durch String und deaktiviert nur für diesen lokalen Interpreterlauf den Stackschutz wegen fehlender JIT-Symbole. Keine geänderten Compileroptionen im Projekt.

## Ergebnisse am 28.12.2026

| Swift-Hostprüfung | PR42 | Phone Edition |
| --- | --- | --- |
| SessionEngine und Trajektorien | 36/52 | 52/52 |
| Zeitfilter, Autorisierungswechsel und Delegate | — | 44/44 |

Die Fahrt mit ausfallender Höhe ab Sekunde 40 endet im Test bei 79,61 s statt 41 s, mit 780 m und 65 Schwüngen statt 370 m und 32 Schwüngen. Beim 20-s-GPS-Ausfall bleiben nach Ende der Frist 0 eingefrorene Punkte und 0 überbrückende Schwünge statt 158 und 6. Nach einem expliziten Signalverlust über zwei Sekunden zählt auch der nächste gültige Punkt keine Distanz über die Unterbrechung.

Bei PR42 gibt es noch keinen Widerrufsaufruf. Für die kurze Ausfallprobe erhält die Engine daher dort nur die zwei Sekunden ohne GPS. Der separate Prüfstand in tools/phone_tracking_checks.py führt die Swift-Delegate-Methoden der neuen Version mit simulierten OS-Daten, synchroner Queue und Test-Datensenken aus. Der vollständige iOS-Lebenszyklus ist eine eigene Abnahme.

## Grenzen

- Der Telefonmodus setzt eine aktuelle GPS-Geschwindigkeit über der bestehenden Abfahrtsschwelle für gezählte Schwünge voraus. Fehlende Geschwindigkeit erzeugt eine Lücke, selbst wenn eine reale Kurve möglich wäre.
- Bei Höhenverlust am Ende bleiben gemessene Strecke und Schwünge erhalten. Der Höhengewinn oder Höhenverlust im unbeobachteten Abschnitt bleibt unbekannt. Die Entscheidung über ein abgetrenntes Liftstück benötigt einen erkannten Lift oder vorausgehenden messbaren Anstieg.
- Eine bereits erkannte Gondel bleibt bei passender Linienlage und Fahrtrichtung ein Lift. Ohne passende Linie oder bei parallel verlaufender Piste bleibt die Zuordnung unsicher.
- Bei einem längeren gemessenen Halt läuft die Aufnahme weiter. Nach dem Wechsel in Pause schließen weitere 30 Sekunden die Fahrt. Bei Geschwindigkeitsausfall nutzt die Logik vorhandene Grenzwerte für stabile Höhe und geringe Bewegung. Keine reale Taschen-, AirPods-, Akku-, Hintergrund- oder Schneeabnahme.
