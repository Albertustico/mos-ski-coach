# Trainingstabelle aus dem Rohdaten-Journal

`journal_table.py` macht aus einem exportierten Journal der App (`alto-journal-….sqlite`) je Aufnahme eine Tabelle mit den Werten beider Schuhe auf einer Uhr, dazu Marken aus einem Film. Es ist die Grundlage für ein später trainiertes Bewegungsmodell. Trainiert wird hier noch nichts, und die App benutzt nichts davon.

**Journale, Filme, Marken und erzeugte Tabellen gehören nicht in dieses Repository.** Das Journal enthält Orte. In die Tabelle kommen keine.

```
python3 journal_table.py alto-journal-….sqlite <ordner> --rider A
python3 journal_table.py alto-journal-….sqlite <ordner> --rider A --recording 3 --marks marken.csv --film 12.4 --app 5031.2 --until 71
python3 -m unittest test_journal_table
```
Braucht `numpy`. Erst ohne Marken umwandeln und die Nummer der Aufnahme nachsehen, dann mit Marken in einen neuen Ordner.

- `marken.csv`: `film_s,side`, die Sekunde im Film, in der die Ski zwischen zwei Schwüngen flach stehen, und was dort beginnt: `L`, `R`, `-` (kein Schwung) oder `?` (im Film nicht zu sehen). Marken schreiben, **bevor** jemand die Schwünge der App ansieht.
- `--film`/`--app`: derselbe Augenblick auf beiden Uhren, etwa ein deutliches Kippen des Schuhs im Stand. `--app` ist die Zeit in der Spalte `t`, nicht die Zeit seit Beginn des Laufs wie bei `film_check.py`.
- `--until`: Sekunde im Film, in der der letzte markierte Abschnitt endet.

## Tabelle
| Feld | Inhalt |
|---|---|
| `t` | Sekunden auf der Uhr der App, 104 Schritte je Sekunde |
| `x` | je Schuh (links, rechts): Lage `w x y z`, Beschleunigung in m/s², Drehrate in rad/s, in den Achsen des Sensors. NaN, wo nichts ankam |
| `good` | je Schuh: angekommen, Nullpunkt gelernt, hohe Rate, kein Wert am Anschlag |
| `usable` | in der letzten Sekunde waren mindestens 90 % auf beiden Seiten `good`. Schaut nur zurück, wie die App |
| `y` | 0 kein Schwung, 1 links, 2 rechts, -1 unbekannt. Unbekannt ist nie „kein Schwung“ |

`manifest.json` nennt Prüfsumme des Journals, Fahrer, Tag, Sensoren, verlorene Pakete und Werte am Anschlag. Verglichen und geteilt wird nur nach ganzen Tagen und Fahrern, nie nach einzelnen Schwüngen oder Fenstern.

## Grenzen
- Geprüft mit nachgebauten Journalen und mit Paketen der simulierten Firmware A1. Ein Journal vom iPhone mit echten Sensoren lag noch nicht vor.
- Die Lage des Sensors am Schuh steht nicht im Journal. Übernimmt die App beim Start eine gespeicherte, lässt sie sich aus dieser Aufnahme allein nicht sicher nachrechnen.
- Nur der erste Wert je Paket hat eine gemessene Zeit, auf 1 ms. Die drei folgenden sind im Takt weitergezählt.
- Die Uhr des Sensors liegt unter den schnellsten Paketen jeder Minute. Die kürzeste Funklaufzeit bleibt als Versatz stehen.
- Ein Wert am Anschlag zwischen zwei gesendeten Werten ist nicht zu sehen.
