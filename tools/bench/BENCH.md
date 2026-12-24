# Erster Tag mit den beiden M5StickC PLUS2

Stand 24.12.2026, Firmware 2.2, App `alto/integration`. Nur innen, 0 bis 40 °C (Herstellerangabe). Hier wurde noch nichts mit echter Hardware ausgeführt. Keine Kälte-, Nässe-, Sturz- oder Tiefentladeversuche, kein Laden ohne Aufsicht. Bei Wärme, Geruch oder Schwellung sofort aufhören.

**Nicht verwenden:** alles zu Adafruit Feather, nRF52840, Micro-USB, `FTHRSNSBOOT` und `.uf2`. Das gehört zur früheren Hardware, auch `firmware/out/*.uf2`, `docs/SPEC.md` Abschnitt 5, `docs/VERIFICATION.md` und `EINKAUFSLISTE.md`.

Ergebnisse eintragen: `BENCH_EVIDENCE_TEMPLATE.json` und `BATTERY_LOG_TEMPLATE.csv` kopieren und **außerhalb des Repos** ausfüllen (das Repo ist öffentlich). Prüfen mit `py validate_evidence.py meine_datei.json`. Das Programm prüft nur, ob alles eingetragen ist, nicht ob es stimmt.

## Was man vorher wissen muss

- **Der Sensor schläft nach 180 s ohne Bewegung ein und trennt Bluetooth, auch während einer Aufnahme.** Bei Bewegung startet er neu. Für jede längere Messung beide Sensoren mindestens alle 2 Minuten kurz bewegen. Ein Sensor, der still auf dem Tisch liegt, misst keine Akkulaufzeit.
- Nach 12 s Ruhe sendet er langsam (10 statt 104 Werte je Sekunde). Dann gibt es keine Bewertung, das ist richtig so.
- Prozent ist aus der Spannung geschätzt (3300 mV = 0, 4200 mV = 100). Gemessen sind nur mV.
- Nach mehr als 10 s Ausfall oder Pause zählt die Kalibrierung erst wieder, wenn der Schuh rund 2 s still und fast gerade steht (höchstens 8 Grad Abweichung).
- Das iPhone merkt sich, welcher Sensor links und welcher rechts ist. Deshalb die Seiten beim Aufspielen nicht verwechseln.

## Dateien für den PLUS2

Vollständige 8-MB-Abbilder ab Adresse 0x0, gebaut am 21.12.2026 aus Firmware 2.2. Links und rechts unterscheiden sich. Vor dem Aufspielen vergleichen (`certutil -hashfile MOS_LEFT.bin SHA256`):

| Datei | SHA256 |
|---|---|
| `firmware/out/MOS_LEFT.bin` | `37221d991f8297ce2cf59a70279c8c7458a11868a8f2cf9c20fc0db7219b0e60` |
| `firmware/out/MOS_RIGHT.bin` | `8a08ef8d47a25460f6c618754327c442f77b78d02f56fe96ad2b973c98813c58` |

Stimmt ein Wert nicht oder ist das Board kein StickC PLUS2: nicht aufspielen.

## Ablauf

| Nr. | Schritt | Bestanden | Abbruch |
|---|---|---|---|
| A01 | Auspacken | Zweimal PLUS2, unbeschädigt, mit L und R markiert | falsches Modell, Schaden |
| A02 | Beide einzeln per USB-C laden und starten | Beide starten normal, Raumtemperatur notiert | startet unzuverlässig, wird heiß |
| A03 | Passende `.bin` je Board aufspielen | SHA256 stimmt, Seite notiert | `.uf2`, Seite unklar |
| A04 | App öffnen, Flugmodus an, Bluetooth an | Zwei Sensoren, Seiten richtig, Akku je Seite, kein Sensorfehler | gleiche Seite doppelt, Sensorfehler |
| A05 | Settings, „Check sides: move the left boot": erst links bewegen, dann wiederholen und nur rechts bewegen | Links: bestätigt. Rechts: vertauscht oder unklar, nie „bestätigt" | falsche Bestätigung |
| A06 | Beide ruhig und flach, dann jeden langsam kippen | Nur die bewegte Seite reagiert, die Richtung stimmt | springende Werte, falsche Seite |
| A07 | Kurze Aufnahme: 10 Minuten bewegen, dazwischen 1 Minute Ruhe. Danach Journal prüfen, siehe unten | Bericht ohne unbekannte oder defekte Einträge, beide Seiten vorhanden | eine Seite fehlt |
| A08 | In der Aufnahme eine Seite ausschalten, 20 s warten, wieder einschalten. Je Seite dreimal | Werte werden „--", richtige Seite kommt zurück, danach „Stand still on level ground …" | alter Wert bleibt stehen, falsche Seite |
| A09 | iPhone sperren, 5 Minuten weiter aufnehmen, dabei bewegen. Auch stumm und ohne GPS | Aufnahme läuft durch, stumm bleibt stumm, kein Alto:IQ vom Tisch | Absturz, Ton trotz stumm |
| A10 | Erst mit gedrucktem Prototyp: trocken anpassen, je Schuhpaar | Clip schließt, kein Druck auf Akku oder Board, USB und Tasten frei | Spalt, Verformung |
| A11 | Akku: beide voll, ohne Kabel, in einer Aufnahme, alle 2 Minuten bewegt (zum Beispiel am Körper getragen). Stündlich Prozent und mV | Dauer bis 20 % je Seite notiert, freiwillig beendet | Wärme, Schaden |
| A12 | Bogen abschließen | Alles eingetragen, Fehler stehen als FAIL darin | |

Akkuziel sind 6 bis 8 Stunden mit 20 % Reserve. Das ist ein Ziel und keine Zusage, und die schwächere Seite zählt. Bei 200 mAh wären dafür im Mittel höchstens rund 20 mA erlaubt (8 h). Nur Zeiten nennen, die wirklich gemessen wurden. Raumtemperatur sagt nichts über Kälte.

Alles bestanden heißt nur: funktioniert innen mit genau diesem Stand. Es ist keine Freigabe für die Piste.

## Journal prüfen (A07)

1. Aufnahme mit STOP beenden. Settings, „Create offline copy", dann „Export journal". Die Datei heißt `alto-journal-….sqlite`.
2. Datei privat auf den PC legen. Sie enthält Standorte und auch gelöschte Läufe, also nirgends hochladen.
3. `py journal_report.py "C:\Pfad\alto-journal-….sqlite"` zeigt nur Zählwerte, keine Orte und keine Uhrzeiten. Die Datei wird nicht verändert.

Lesehilfe: `unknown_record_kind`, `unreadable_records` und `invalid_packet` sollen 0 sein. Bei schneller Übertragung liegen Pakete rund 38 ms auseinander, bei langsamer rund 400 ms.

Was der Bericht **nicht** sagt: wie viel Funk verloren ging und wie genau beide Uhren zusammenpassen. Das Journal enthält nur angenommene Pakete, keine Statusmeldungen und keine Verbindungswechsel. `forward_gap_candidates` sind Stellen zum Nachsehen, keine Verlustrate.

Geprüft: 21 Tests des Berichts, dazu ein Journal, das der echte `RunJournal`-Code unter Linux geschrieben hat. Ein Export vom iPhone lag noch nicht vor.
