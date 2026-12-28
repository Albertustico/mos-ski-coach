# ALTO Phone Edition · Übergabe bis 08.02.2027

Lokaler Zweig `astra/phone-edition`, eigener Worktree `C:/DAS STEAM GAME/alto-phone`. Direkt auf [PR42](https://github.com/Albertustico/mos-ski-coach/pull/42) bei `372e0c683ae57ecb3788e20d44e46120ed7e8401`. Remote erneut abgefragt, Basis alto/quality-1226 bei 727d881, main bei 6c0565c. Lokaler Ausgangscommit durch backup/pre-phone-c542131 referenziert. Unversionierte Originaldateien bleiben im ursprünglichen Worktree. Kein Push, Merge, App-Build oder Eingriff in Hardware, ML und Workflows.

## Integrationsfolge und Risiken

1. **P0 · 493a975** Journalfehler bleiben sichtbar. Unlesbare Historie darf keine leere Ersatzhistorie werden. Neueste Sicherungsmetadaten und Telefonherkunft bei Reparatur erhalten. Auf Gerät mit Kopien prüfen, ob Abbruch und voller Speicher Sicherungen intakt lassen.
2. **P1 · f956f54** Keine künstlichen Verbindungen über GPS-Lücken in Tageskarte und Replay. Paketbestand, PMTiles-Rollen und GPX prüfen. Mehrere lose Karten einzeln oder als Paket mit Manifest laden. Dateitausch und tatsächliche Offline-Darstellung nativ prüfen.
3. **P1 · 206af3f** Zeitfenster, GPS-Verlust und Wiederaufnahme, Höhenquellen, längere Stopps und Liftzuordnung. Fehlende Höhe beendet eine sonst belegte Fahrt nicht vorzeitig. Bei GPS-Verlust bleiben Ausfälle sichtbar. Test mit 20 s Ausfall ergab nach der Frist 0 eingefrorene Punkte und 0 überbrückende Schwünge gegenüber 158 und 6 auf PR42. Das ist ein synthetischer Verlauf.
4. **P1 · a08071e** Telefonmodus im bestehenden ALTO-Layout. Vor START iPhone wählen, Übung auswählen und Live-Audio bei Bedarf aktivieren. Gleichmäßige Dauer oder vier Paare in acht aufeinanderfolgenden, wechselnden Schwüngen. 45 s Mindestabstand der Übungshinweise. Letzter vollständiger Block und bester Rhythmusabschnitt können verschieden sein. Kein Telefon-IQ, keine Skikanten-, Druck- oder Balancebewertung. Neigung ist eine Schätzung. Deutsche Sprachtexte ergänzt, Oberfläche wie bisher überwiegend Englisch.
5. **P1 · 93f9d59 · GPS-Zeitprüfung** AppModel.phoneTurn ließ bei künstlicher Empfangszeit 10 s in der Zukunft einen Hinweis zu. Gemeinsame Prüfung verlangt jetzt auch nichtnegatives Alter. Der manipulierte Zustand beweist keinen realen Uhrenfehler. Private Ausgabe, Sprachaufnahme, Stummschaltung, Pause, Lift und Ausfälle im Host mit Attrappen geprüft.

Frühere Astra-Deltas bei b7e939e separat gesichtet. drill rückwärts anwendbar, zu beat, challenge, unknown, focus/coach und epoch/wrap existiert verwandte PR42-Logik. Keine Gleichwertigkeit unterstellt. coverage und R308 bleiben trotz sauberer Anwendbarkeit für Schuhsensoren bzw. Klassifikator zurückgestellt. Aus c67ff07/a8cbbb3 nur telefonrelevante Schutzmaßnahmen berücksichtigt. Firmware, Profile, packetTag und Schuhtraining separat belassen. Keine pauschale Patchübernahme.

## Funktionsmatrix

|Öffentlich dokumentierte Referenz|ALTO im Zweig|Grenze oder Abnahme|
|---|---|---|
|[Start](https://slopes.helpscoutdocs.com/article/20-getting-started) und [Timeline-Korrektur](https://slopes.helpscoutdocs.com/article/33-inaccuratestatsormissingdata)|START/STOP manuell, automatische Fahrten, Lift, Pausen und Tagesgruppierung. Entscheidung über unsichere Aufnahme.|Kein automatischer Tagesstart im Hintergrund, kein freier Schnitt aller Abschnittsgrenzen.|
|[Pistenkarten und Offline-Nutzung](https://blog.getslopes.com/20-tips-tricks-to-make-the-most-out-of-slopes/)|Regionale Kartenpakete, Spuren, Geschwindigkeitsfarbe im Telefonmodus, Lücken sichtbar.|Abdeckung vor Reise prüfen. Kein neuer Live-Pistenstatus.|
|[Statistik und Vergleich](https://getslopes.com/plan)|Strecke, Höhenmeter, Zeit, Tempo, Tages- und Saisonansicht, letzte zwei Telefonfahrten nach Rhythmus und Strecke.|Kein automatischer Vergleich identischer Pisten. Werte nur bei passender Datenbasis vergleichen.|
|[Replay](https://slopes.helpscoutdocs.com/article/386-replay-view-recording) und [iOS-Verlauf](https://getslopes.com/whatsnew_ios)|2D/3D-Spuren und Replay überspringen fehlende Positionen.|Keine synchronisierte Vergleichsfahrt. Autofahrt nach vergessenem STOP als Negativtest offen.|
|[Nutzerberichte](https://apps.apple.com/us/app/slopes-ski-snowboard/id643351983?see-all=reviews)|Kartenübersicht sowie Berichte über langsame Anfänger und kurze Lifte motivieren Grenztests.|Einzelberichte liefern keine Fehlerraten.|
|ALTO-eigener Offline-Coach|Rhythmus, Dauer, Paare, Fortschritt, Lift-Rückblick und Sprachhinweise.|Keine Bewertung der Skitechnik aus der Hosentasche. Offline-Spracherkennung und tatsächliche Audioausgabe separat prüfen.|

## Reproduktion im Worktree

Windows, Python 3.12 und Swift 6.4.4. Jede Zeile einzeln ausführen.

```powershell
python -B tools/phone_restore_checks.py
python -B tools/phone_map_checks.py
python -B tools/phone_tracking_checks.py
python -B qa/phone_motion/run.py --coach
python -B tools/phone_typecheck.py
git diff --check 372e0c6 HEAD
```

|Hostprüfung|Ergebnis|
|---|---|
|Journal und Backup|Metadaten 4/5/6, Telefonmerkmal erhalten, 2 behalten, 1 gelöscht übersprungen, unlesbaren Eintrag abgewiesen. SQL für fehlende Datei und Aufzählung bestanden. Drei Ausgangsfehler mit `--baseline`.|
|Karte|25 Swift-Testmethoden, 18 Rollenprüfungen, GPX und 6 Paketvarianten bestanden. Tages-/Replay-/Schrittsegmente, erfundene Position, veraltete Auswahl mit `--before` 3/3/3/1/1, jetzt 2/2/2/0/0.|
|Bewegung|52/52 gegenüber 36/52 mit `--base` anstelle von `--coach`. Dazu 44/44 Zeit- und Delegateprüfungen. [Details](../qa/phone_motion/README.md).|
|Coaching|62 Prüfungen, sieben Blöcke im synthetischen Engine-Lauf. Zusätzlich 17 AppModel-Fälle einschließlich positiver Kontrolle.|
|Swift|146 Kerndateien im zusammengeführten Host-Typcheck. App-Quellen und betroffene Karten-/Sprachdateien syntaktisch geparst. Windows warnt vor nicht implementiertem replaceItemAt. Kein Apple-SDK-Typcheck.|

Echte Swift-Quelltexte mit synthetischen Eingaben, extrahierten Methoden und Ersatztypen für Plattformdienste. Nur im lokalen Windows-JIT der Bewegungsprobe ist der Stackschutz wegen fehlender Symbole deaktiviert. Keine Aussage zu echter Messgenauigkeit, Hintergrundlaufzeit oder Akkulaufzeit.

## Freigabeplan · alle folgenden Prüfungen offen

- **Bis 10.01.2027** Nach Build-Go Apple-SDK-Typcheck und Simulator. Telefon/Schuhmodus wechseln, alte Läufe, Trophäen, Scores und Backups vergleichen. Historie vor und nach Doppelimport, beschädigtem Journal, vollem Datenträger, Abbruch beim Speichern und Neustart anhand IDs, Anzahl und Herkunft abgleichen. Nur Testkopien verwenden.
- **Bis 20.01. · iPhone 16 Pro** 30 und 60 Minuten gesperrt mit vorab geladenem Gebiet. GPS präzise → reduziert → entzogen → zurück, Barometerverlust, Flugmodus, Pause und Neustart. Keine Brücken, falschen Nullwerte oder alten Ansagen. Hintergrundzeiten, Lücken, Dateischutz, Akkudifferenz pro Stunde bei gleicher Strecke mit und ohne Audio protokollieren. Nach STOP muss die Ortung enden.
- **Bis 27.01. · Audio** AirPods abziehen, wechseln, Anruf, Medienreset, Mikrofon und Sperrbildschirm während Block 8. Kein Lautsprecherwechsel für private Hinweise, kein Nachholen alter Hinweise. Offline-Übung mit deaktiviertem Netz wiederholen.
- **Bis 04.02. · Feldtest, Schnee sobald verfügbar** Linke/rechte Tasche aufrecht und kopfüber. Gehen, Warten, flache Anfängerfahrt, kurzer Schlepplift, Sessel, Gondel bergauf und bergab, langer Halt und Heimfahrt. Unabhängig markierte Übergänge und gezählte Schwünge gegen Export prüfen. Fehler je Abschnitt, verpasste und zusätzliche Schwünge, Datenlücken und falsche Ansagen getrennt ausweisen. Ohne Schnee bleibt die Freigabe der Messgüte offen.
- **05.–07.02.** Backup extern verifizieren, signierte Installation und Offline-Karte vor Reise prüfen. [Sideloadly FAQ](https://sideloadly.io/faq) nennt sieben Tage für kostenlose Signierung. Gleiche Apple-ID und Bundle-ID beibehalten, bestehende App nicht löschen. Vor Ablauf im Urlaub erneuern. **08.02.** Erste kurze Referenzfahrt vor Live-Coaching.

[Live Activity und Dynamic Island](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities) benötigen eine WidgetKit-Erweiterung mit ActivityKit. Acht Stunden Aktivitätsdauer begrenzen die Anzeige unabhängig von der Aufnahme. Separates Widget mit gemeinsamem Speicher erfordert passende [App Groups](https://developer.apple.com/documentation/BundleResources/Entitlements/com.apple.security.application-groups). Provisionierung der privaten Installation offen. Kein zusätzlicher Target- oder Signaturbedarf für den jetzigen Stand eingeplant.
