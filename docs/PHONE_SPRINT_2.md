# ALTO Phone Edition · Übergabe für den 08.02.2027

`astra/phone-edition` ab `3c4a6e34fd6411bb20a5be030b217888529dfa2c`. Der lesende Remote-Abgleich ergab weiterhin PR42 `372e0c683ae57ecb3788e20d44e46120ed7e8401`, alto/quality-1226 `727d881`, main `6c0565c`. Vier Code-Commits plus Dokumentation. Keine Änderung an Hardware, ML, Workflows oder Produktionszweigen. Die [bisherige Funktionsmatrix](PHONE_EDITION.md) gilt mit den folgenden Ergänzungen.

## Was zuerst prüfen

- **f9c82f3 · P0 GPS und STOP/START.** Ein doppelter Fix schaltete die Anzeige aus. Ein jüngerer unbrauchbarer Punkt hinter einem guten konnte sie grün lassen. Empfang einer alten Fehlermeldung wurde dem neuen Manager zugerechnet. Jetzt gelten Messzeit, Manageridentität und Aufnahme-ID für Live-Rückrufe. Die Speicherung des letzten Laufs bleibt möglich. Standort-Autopause war bereits ausgeschaltet, Hintergrundmodus location vorhanden.
- **351e974 · P1 GPX.** Beim Verbinden zweier Exporte mit nur einer Sekunde Abstand fehlte die Segmentgrenze. Test vorher 5/6, jetzt 6/6. 20 s Ausfall, unbekannte Position und wiederholte Fixes waren bereits behandelt.
- **f287055 · P0 Aufzeichnung.** 5.400 s synthetischer Stillstand mit 20 Hz Motion und 1 Hz GPS, keine Abfahrt. Der Fallback verlor nach 36.000 Zeilen das Ende. Letzter Fix zuvor bei 4.499 s, jetzt bei 5.399 s mit 36.900 Zeilen. Nach den ersten 36.000 Zeilen bleibt höchstens ein neuer Fix je Sekunde im Überblick. Normale Abfahrtsspuren und Rohjournal unverändert. Im Aufstieg blieben zuvor fünf zurückgenommene Schwünge in der Gesamtauswertung, jetzt null. Der normale Kurztest behält 375 Zeilen in 40 s.
- **0702d69 · P0 Korrektur und Audio.** Vorschau, Undo, Speicherung, getrennte Einstellungen, Schutz gegen verspätete Rückblicke und fehlende private Ausgänge. Der Hosttest der Entscheidungszweige ergab vorher 6/13, jetzt 13/13. Kein Nachweis einer physischen Lautsprecherausgabe. Zeitbasis ist das gemessene Fahrtende, das Zeitfenster reicht bis unter 90 s und gilt auch in der Wiedergabewarteschlange.

## Bedienung und Grenzen

1. iPhone wählen, standardmäßig **Track without audio**. Übungen bewusst aktivieren. Auch bei deaktivierten Live-Tipps kann eine gewählte Übung im Lift sprechen. Beim Quellenwechsel werden Modus und Live-Einstellungen des Schuh-Coachs zurückgeholt. Alle Ausgänge müssen als Kopfhörer oder unterstütztes Bluetooth gemeldet sein. Ein Bluetooth-Porttyp allein beweist keine Kopfhörer. STOP/START und Sperrbildschirm nativ abnehmen.
2. Unter **Tag → Runs** stehen beobachtete Liftzeiten, Anzahl GPS-Fixes und verbundene Distanz vor der nächsten gespeicherten Abfahrt. Synthetischer Sessellift mit 49 Fixes und 48 verbundenen Sekunden. Eine Lückenkontrolle zählt nur 2 s. Das sind Teilbeobachtungen ab Erkennung. Keine geschätzten Stationszeiten. Ein letzter Lift ohne folgende Fahrt hat bei einem Tag mit Abfahrten keinen eigenen Eintrag. Keine eigenständige Liftspur. Alte Aufnahmen ohne Nachweis behalten die Kennzeichnung des Höhenunterschieds. GPS-Ausfall liefert keine zusätzliche Distanz.
3. Eine gemessene Position in der Tageskarte öffnet die Telefonfahrt auch ohne Techniksegment. Unter **Timeline and export** zeigt der Abschnitt zeitgestempelte GPS-Fixes und verbundene Abdeckung. Die Spitzengeschwindigkeit springt zum ersten passenden Fix, wenn Zeit und Genauigkeit vorliegen. Keine Hochrechnung oder Tempowertung.
4. **Correct recording** ordnet die ganze Telefonfahrt als Ski, Lift, Pause oder Autofahrt ein. **End skiing at …** behält den Teil bis zum Cursor. Vorschau zeigt den Beitrag zu den Skisummen. Danach speichern oder abbrechen. **Undo correction** stellt die Originalzusammenfassung wieder her. Pro Fahrt eine Änderung, vor einer weiteren zuerst Undo. Kein freier Schnitt beliebiger Mittelabschnitte oder automatische Umwandlung einer nicht als Lauf gespeicherten Liftfahrt.
5. Die Originalzusammenfassung liegt bytegetreu im Revisionsobjekt mit Lauf- und Änderungs-ID. Spur und Turn-Datensätze bleiben unverändert. Der Schnitt aktualisiert sichtbare Spur, vollständige Schwünge, Rhythmus, aktive Zeit, Geschwindigkeit, Distanz aus verbundenen GPS-Fixes und Netto-Höhenunterschied aus verfügbaren Endpunkten. Keine Aufteilung einer unbekannten Pausendauer. Ungültige Zusammenfassungen, fehlende IDs und ungeeignete Schnittpunkte werden abgewiesen. Die Bestätigung einer unsicheren Aufnahme bleibt eine Nutzerentscheidung. Eine manuelle Kennzeichnung korrigiert nur die Wertung. Der einzelne ausgeschlossene Lauf bleibt als Originalspur exportierbar, GPX trägt keinen Wertungsstatus.
6. Tages-/Saisonwerte, Karten, Health-Kopie und Datenexport verwenden die korrigierten Werte. Die lokale Entscheidung hat bei widersprüchlichem Zweitimport Vorrang. Nur das **vollständige Backup** enthält Original und Revision samt Rohspur. Journal-Rebuild allein kann nachträgliche Änderungen verlieren. In einem Transaktionstest mit Speicherattrappe übernahm die frühere Ergänzungslogik nur die Bestätigung eines bearbeiteten Doppels. Jetzt bleibt die lokale Fassung erhalten. Ein simulierter Schreibfehler stellt die Spalten zurück. SwiftData, voller Flash und echter Prozessabbruch bleiben offen.

## Reproduktion ab Repository-Wurzel

Windows-Host, Swift-Interpreter, Python 3.12. Symbolische Eingaben und echte Quelltextausschnitte. Siehe [Hostgrenzen](../qa/phone_motion/README.md). Jeweils separat ausführen.

|Befehl|Ergebnis|
|---|---|
|`python -B qa/phone_motion/run.py --coach`|52 bisherige Bewegungsprüfungen, 62 Coach-, 17 AppModel- und 19 Timeline-Fälle bestanden. Zusätzliche Langzeit-, Lift- und Widerrufskontrollen bestanden.|
|`python -B tools/phone_tracking_checks.py`|54/54 inkl. Batch, Standortrecht und Aufnahmegrenze|
|`python -B tools/phone_audio_checks.py`|13/13 Entscheidungen und 4/4 Quellenwechsel|
|`python -B tools/phone_revision_checks.py`|10/10 mit simuliertem Speicherfehler, veralteter Vorschau und Zweitimport|
|`python -B tools/phone_restore_checks.py`|Metadaten, beschädigter Eintrag, Löschmarker und lesendes SQLite-Verhalten bestanden|
|`python -B tools/phone_gpx_checks.py`|6/6 Segmenttests, Zeitformatierung im Host ersetzt|
|`python -B tools/phone_map_checks.py`|25 Methoden, 4 Kartentipps, 18 Rollenprüfungen sowie Paket-, GPX- und Lückenkontrollen bestanden|
|`python -B tools/phone_coverage_checks.py`|6/6, u. a. gleich große beschädigte Kopie und fehlende Skiebene trotz passender Headergrenzen|
|`python -B tools/phone_typecheck.py`|147 zusammengeführte Kerndateien. Windows-Warnung zu replaceItemAt. Swift-Syntax von App, Store, MosVoice und neuen XCTest-Quellen separat geprüft.|

Vergleich mit der Basis durch `--before` bei Audio, GPX und Revision sowie `--old-fallback` zusätzlich zu `--coach`. Bei Revision simuliert der Test eine eingehende Änderung im alten Ergänzungspfad. Der Windows-Host ersetzt plattformspezifische Dienste. Weder SwiftUI-Typprüfung noch echtes SwiftData-Backup wurden dadurch ausgeführt.

## Abnahme vor dem Urlaub

- **Vor dem genehmigten Build** Zielgebiet für Tal, Berg und Übergänge prüfen. Beispiel `python -B tools/phone_coverage.py --point 47.46717 12.24012 --both` ergab im SkiWelt-Beispiel 9/9 Kacheltreffer auf z11/12/14. Kontrollpunkt 47.37, 12.01 hatte auf z14 keine Skiebene. Parameter --point und --zoom wiederholbar. Das prüft gebündelte Daten, keine Punktgarantie, dynamischen Downloads oder tatsächliche Darstellung. Die Reiseziele sind unbekannt. Die Hashprüfung ist ein Hostwerkzeug.
- **Mit Freigabe bis 15.01.** Apple-SDK-Typcheck, beide neuen PhoneRevisionTests und bestehende Tests, dann Simulator. Alte Boot-Scores und IDs vergleichen. Abfahrt/Lift/Abfahrt/Auto und talwärts fahrende Gondel korrigieren. Tag, Saison, Karte, Replay, Health und Exporte vor/nach Undo abgleichen. Schnitt im GPS-Loch, kaputte Dateien, volle Testpartition, Abbruch beim Speichern, Neustart und doppelter Restore. Rohdaten vor/nach vergleichen.
- **Bis 27.01. iPhone 16 Pro** 60 Minuten gesperrt mit 20 Minuten Pause. Präzise/reduziert/entzogen, schnelle STOP/START-Folge, verspätete Motion um 0,1/1/5/20 s, Drucksensorverlust, Akkudifferenz und Offline-Karte mit/ohne Paket prüfen. Rohdaten erhalten, keine veralteten Live-Hinweise. AirPods vor Fahrtende und im Lift abziehen, Anruf, Medienreset, Bluetooth-Lautsprecher und erneute Verbindung getrennt prüfen.
- **Bis 07.02.** Installation, Signierung für die Reisedauer, externes Backup und Flugmodus prüfen. Schnee ab Verfügbarkeit mit unabhängigen Zeitmarken für Gehen, Anfängerfahrt, Halt, Gondel, Sessel- und Schlepplift in mehreren Taschenlagen. Erste Referenzfahrt am 08.02. stumm. Keine Aussage über Feldgenauigkeit ohne Referenzdaten.
