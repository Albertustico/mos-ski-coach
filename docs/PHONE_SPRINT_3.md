# ALTO Phone Edition · Übergabe 3

Basis 4c26aa3c71904a1f90f4980a7157b9167ff15a52, Code a791180, lokaler Zweig astra/phone-edition. Diese Änderungen ersetzen die älteren Angaben zu Einzelschnitten, Liftspeicherung und Wiederherstellung. Kein Push oder Merge, kein App-Build. Schuhsensor-Modus, Firmware, Hardware und Workflows blieben außerhalb des Auftrags. Gemeinsame Speicher- und Ansichtswege brauchen einen Regressionstest mit Schuhsensor-Altdaten.

## Was sich geändert hat

- **P0 · Korrekturen.** MosStore/Transfer und RunJournal schreiben je Quelle eine vollständige Momentaufnahme vor dem Speichern in SwiftData. Die Originalspur und Schwünge bleiben am ersten Abschnitt. Weitere Abschnitte entstehen aus der Aufteilung. Das Backup speichert die Quelle einmal. Beim Wiederaufbau haben gespeicherte Korrekturen Vorrang vor den ursprünglichen Fahrten. Löschvermerke bleiben wirksam. Bei abweichenden importierten Revisionen bleibt die lokale Entscheidung bestehen. Die JSON-Ergebnisliste ersetzt kein vollständiges Backup.
- **P0 · Rückgängig und neue Bestätigung.** Im ersten Entwurf blieb nach dieser Folge der alte Journalstand zurück. Der Swift-Test mit Speicherersatz zeigt jetzt gleichlautende Entscheidungen in beiden Speichern. Bei Schreibfehlern wird zurückgesetzt. Zwischen Journal und SwiftData gibt es keine gemeinsame Transaktion. Nach einem Prozessabbruch kann ein bereits geschriebenes Journal beim Neustart die Änderung abschließen. Jede geänderte Quelle braucht zusätzlichen Speicher für ihre Momentaufnahme.
- **P1 · Timeline.** Unter Activity über Edit timeline einen Abschnitt wählen, Anfang und Ende setzen, teilen, als Abfahrt, Lift, Fahrt oder Pause einstufen oder ausschließen. Vor dem Speichern die Summen prüfen. Rückgängig und Originalwiederherstellung liegen im ersten Abschnitt. Bis zu 128 Abschnitte und 12 vorherige Aufteilungen je Quelle. Ein Schnitt gilt für eine gespeicherte Aktivität. Für mehrere Aktivitäten separat anwenden. Keine Rekonstruktion unaufgezeichneter Zwischenzeiten. Bei nicht zeitlich zuordenbaren Pausen ist nur eine Gesamteinstufung möglich. Ältere Einzelkorrekturen zuerst zurücknehmen.
- **P1 · Strecke.** Der Schnitt bei 20,35 s verlor im Entwicklungsstand eine GPS-Verbindung (300,013 auf 290,013 m im synthetischen Test). Innerhalb einer verbundenen Strecke rastet er am nächsten gemessenen Punkt ein. Jetzt 300,013 m auf beiden Seiten des Vergleichs. Der Grenzpunkt verbindet beide Abschnitte, sein Tempo gehört nur zum Folgeabschnitt. Übergreifende Schwünge zählen in keinem Teil. Lücken bleiben offen. Saisonzeit, Höhen-Cache, Karten, Video, Replay und Export verwenden die bearbeiteten Daten. Die Summe neu berechneter Abschnitte kann von der ursprünglichen gefilterten Zusammenfassung abweichen.
- **P1 · Lifte.** Auf 4c26aa3 lag der letzte Lift im Test nur im manuellen Ersatzdatensatz. Jetzt eigene Einträge bis zum letzten GPS-Fix, auch bei STOP ohne folgende Abfahrt. Separate Liftzeit aus verbundenen Messungen. Keine Gutschrift als Abfahrt und kein Coach-Ereignis für abgeschlossene Abfahrten. Bei einem reinen Lifttag entfällt die bisherige manuelle Gesamtspeicherung aus dem Abschlussbericht.
- **P1 · Live.** Auf 4c26aa3 erreichten verspätete Zustände bei 1 und 1,5 s noch den Feedbackpfad. Die Auslieferung prüft das Alter erneut. Alte Motion- und Höhenzeitstempel vor dem Sitzungsstart scheitern auch bei versetzter Uhr. Die vorhandenen GPS-Sitzungssperren bleiben aktiv. Eine zulässige Archivierung erteilt keine Freigabe für Live-Tipps.

## Hostbefunde und Reproduktion

Windows, Python und Swift-Interpreter. Im Repository-Stamm mit der zum Paket gehörenden Commitfolge ausführen. HOST.log enthält alle zwölf Aufrufe. BEFORE.log enthält die erwarteten Abweichungen der Basis. Die Schalter für die Basis brauchen die Git-Historie.

~~~text
python -B tools/phone_tracking_checks.py --before
python -B qa/phone_motion/run.py --old-lifts
python -B tools/phone_ledger_checks.py --before
python -B qa/phone_motion/run.py --coach
python -B tools/phone_tracking_checks.py
python -B tools/phone_revision_checks.py
python -B tools/phone_ledger_checks.py
python -B tools/phone_typecheck.py
~~~

| Bereich | Ergebnis |
|---|---|
| Swift-Logik mit synthetischen Eingaben | 19 Timeline-, 32 Abschnitts-, 23 Lift- und 62 Coach-Prüfungen bestanden |
| Zustellung und Sitzungswechsel | 12/27 auf Basis, jetzt 27/27 sowie 54/54 Tracking |
| Speicher | 21 Prüfungen am Swift-Code mit Speicherersatz. Aus dem Quelltext entnommenes SQL mit SQLite auf Wiederöffnung, Rollback, Ersetzung, vollen Speicher und Kopie geprüft |
| Audio, Karten und Replay | 13/13 Audio, 4 Quellenwechsel, 18 PMTiles-Rollen, 5 Kartenlücken, 10 Replay-, 5 Projektions- und 5 GrowingTrack-Prüfungen |
| Swift | Frontend-Typprüfung über 148 Dateien inklusive Speicher-Testdatei mit Ersatztypen. SwiftUI und native Tests nur syntaktisch geparst. Windows-Warnungen zu replaceItemAt und dem vereinfachten Journal-Konstruktor |

## Abnahme vor dem 08.02.2027

1. **Apple SDK und SwiftData offen.** Nach Freigabe PhoneRevisionTests und PhoneTests ausführen. Revision speichern, Prozess zwischen beiden Schreibvorgängen beenden, neu öffnen. Datenbank auf einer Kopie aus dem Journal aufbauen. IDs und Originalspur gegen das Backup prüfen. A/B-Revisionskonflikt in beiden Importreihenfolgen, doppelten Import, Löschung und vollen Speicher einschließlich fehlgeschlagener Kompensation testen.
2. **iPhone 16 Pro offen.** Mit gesperrtem Display im Flugmodus aufzeichnen. START, Pause, STOP im Lift und sofortiger Neustart. GPS-Rechte und AirPods wechseln, Anruf und Audio-Reset auslösen. Keine verspätete Ansage. Nur eine letzte Liftkarte. Barometer- und GPS-Ausfall getrennt prüfen.
3. **Bedienung offen.** Mit großer Schrift und VoiceOver in der Tagesansicht einen Mittelteil ausschließen, teilen und zurücknehmen. Tag, Saison, Karte, Replay, GPX, CSV und JSON nach jedem Schritt und Neustart vergleichen. Keine alte Geschwindigkeit, doppelte Strecke oder Verbindung über Ausfälle. Altbestand mit Schuhsensoren gegen unverändertes Backup prüfen.
4. **Schnee offen.** Unabhängig protokollierte Start-, Lift-, Pausen- und Endzeiten mit Hosentasche links/rechts vergleichen. Die Hostdaten sind synthetisch und belegen keine Feldgenauigkeit.
