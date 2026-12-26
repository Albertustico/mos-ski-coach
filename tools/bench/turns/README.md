# Prüfstand für Kalibrierung und Schwungerkennung

Spielt Fahrten durch die ganze Empfangsseite der App, vom Bluetooth-Paket bis zum gewerteten Lauf, und vergleicht das Ergebnis mit den bekannten Schwüngen. Gedacht zum Vergleich zweier Fassungen des Codes auf denselben Eingaben. Es ist kein Test auf Schnee und kein iOS-Test.

## Eingaben
Echte und simulierte Fahrten bleiben getrennt. Beide laufen durch die unveränderten Header der Firmware (`fuse.cpp`), samt Lernen des Nullpunkts, 4 Werten je Paket und 2 bis 32 ms Funklaufzeit.

| Satz | Quelle | Lizenz | enthält |
|---|---|---|---|
| phone | github.com/skiuseranonymous/skiturndetection @4907976e | keine | 105 Abfahrten, ein Handy an einer Wade, 10 Hz, jeder Schwung mit Anfang, Ende und Richtung |
| boots | zenodo.org/records/17186128, A. Prochazka | CC BY 4.0 | ein Sensor an jedem Bein, 100 Hz, GPS, 146 Schwünge vom Video |
| ski | kaggle.com/datasets/leopoldbeuken/distributed-imu-sensors-on-an-alpine-ski, Version 2 | Apache 2.0 | zehn Sensoren auf einem Ski, 711 Hz, ohne Schwungangaben |
| simuliert | `simulate.py` | eigene | Stile, Schneepflug, A-Stellung, Gehen, Schlittschuhschritt, Lifte, Funkfehler, eingefrorener und verrutschter Sensor |

**Aufnahmen und daraus erzeugte Dateien gehören nicht in dieses Repository.** Der Satz "phone" hat keine Lizenz: nur zum Prüfen, nie weitergeben. Was ergänzt werden musste (etwa GPS oder das zweite Bein), steht in jeder erzeugten Label-Datei unter `assumed`.

## Benutzen
```
python3 simulate.py <ordner>                       # --smooth: dieselben Fahrten ohne Erschütterung
python3 faults.py <ordner> [--seed N]              # Störungen und seltene Fahrweisen, siehe unten
python3 convert_real.py phone|boots|ski <quelle> <ordner>
cd ios/Packages/MosKit
ALTO_BENCH=<ordner> ALTO_BENCH_OUT=<ergebnis> swift test -c release -Xswiftc -enable-testing --filter TurnBenchTests
python3 score.py <ordner> <ergebnis> [<ergebnis einer anderen Fassung>]
```
- `ALTO_BENCH_MOUNT=1` gibt die Lage der Sensoren vor. So lässt sich die Schwungerkennung getrennt von der Kalibrierung beurteilen.
- `ALTO_BENCH_GENEROUS=1` nimmt die Pakete, bei denen die App den Sensoren im Stand die großzügige Grenze erlaubt hat (Kommando 0x08).
- `ALTO_BENCH_PISTE=1` gibt der App eine Karte mit der Falllinie der simulierten Fahrten. Seit `best8.7` darf sich dadurch kein Winkel und kein Score ändern.
- `--holdout` (bei boots `score.py --held-back`) gibt die zurückgehaltenen Fahrten: andere Tage, andere Zufallszahlen, steilerer Hang. Sie sind nur für die letzte Prüfung einer fertigen Änderung da. Wer nach dem Ansehen weiter ändert, braucht neue.

## Störungen und Fehlklassifikationen
`faults.py` erzeugt 59 Fälle zu je drei Fahrten: Datenverlust auf einer oder beiden Seiten (einzeln, kurz, in Blöcken), Neustart, aufgestauter Funk, fehlendes GPS, wandernder Nullpunkt, gestörte oder schiefe Kalibrierung, verrutschte Sensoren, weitere Fahrweisen und Bewegungen, die keine Schwünge sind. Danach:
```
python3 faults.py --compare <ordner> <ergebnis> [<ergebnis einer anderen Fassung>]
```
Ein verlorener Schwung ist kein Fehler, ein gewerteter falscher schon. Darum zählt hier, was von den gewerteten Schwüngen abweicht: `edge` gegen den bekannten Winkel (5, 50, 95 %), `iq to twin` gegen dieselbe Fahrt ohne Störung, `rated extra` gewertet, wo niemand geschwungen hat, `scores` je Lauf (`g`: unvollständig, -1: kein Score). Die Störungen sind ausgedacht. Wie oft sie vorkommen und wie stark sie sind, zeigt nur echte Hardware. Die Erlaubnis zum Lernen des Nullpunkts folgt in den Fahrten einer angenommenen Regel der App, es ist kein geschlossener Kreis.

## Mit einem Film prüfen
Für den ersten echten Test auf Schnee (`NATIVE_ABNAHME.md` 5.6). Eine zweite Person filmt vom sicheren Rand, ausgewertet wird später zu Hause. **Film, Export und Marken gehören nicht in dieses Repository.**

1. Zeitpunkt für beide Uhren: während der Aufnahme im Lauf einmal sicher anhalten und einen Schuh deutlich kippen, sichtbar im Film. Im JSON-Export steht der Schuhwinkel zehnmal je Sekunde in `track`. Die App-Sekunde ist dort `t` minus `summary.start`.
2. Marken aus dem Film schreiben, **bevor** jemand die Schwünge der App ansieht: `film_s,side` mit der Sekunde, in der die Ski zwischen zwei Schwüngen flach stehen, und der Richtung des Schwungs, der dort beginnt (`L` oder `R`). Was der Film nicht zeigt, bekommt `?` und wird nicht geraten.
3. Toleranz vorher festlegen, passend zur Genauigkeit der Marken, und danach nicht mehr ändern.

```
python3 film_check.py lauf.json marken.csv --film 12.4 --app 3.1 --tolerance 0.3
```
Das Programm ordnet jeder Marke höchstens einen Schwung derselben Seite zu und zeigt Treffer, verpasste und falsche Schwünge, falsche Seiten und den Zeitversatz. Es verschiebt die Uhren nie, damit das Ergebnis besser wird. Schneepflug, gerutschte und geschnittene Schwünge in getrennten Läufen prüfen, denn sie sind verschieden schwer zu erkennen. Ein Lauf eines Fahrers ist keine Genauigkeitsangabe für die App.

## Lesen
`found`: in derselben Richtung und mindestens zur Hälfte überdeckt. `rated`: gefunden und von der App als verlässlich gewertet. `dbl`: ein zweiter Schwung in einem schon gefundenen. `wrong`: ein Schwung, der zu keinem bekannten passt. `extra`: ein Schwung, wo niemand geschwungen hat. `right`: Anteil der Schwünge der App, die es wirklich gab. Die Anzahl allein beweist nichts, weil sich ein verpasster und ein erfundener Schwung aufheben. `late`: Sekunden zwischen dem Ende des Schwungs und dem Zeitpunkt, an dem die App ihn kennt (Median/90 %). `doubt`: Sekunden mit "ein Sensor sitzt schief". `runs`: Läufe mit Score. Mehr gewertete Schwünge zählen nur als Fortschritt, wenn `found` nicht sinkt und `extra` nicht steigt.

Ein Schwung reicht hier und in der App von Kantenwechsel zu Kantenwechsel des Schuhs (Durchgang durch die flache Stellung). Er ist kein Bogen mit gemessenem Radius: Die Namen kurz, mittel und lang beschreiben Dauer und Fahrweise. Fremde Aufnahmen mit anderem Bezugspunkt (Wade, Ski, Körperschwerpunkt) legen den Wechsel anders fest, ihre Zeiten sind darum nur ungefähr vergleichbar.

## Measured radio delays

`simulate.py` lets every packet arrive evenly 2 to 32 ms after its last reading. `radio_trace.py` plays the same rides with the delays of a public
recording of two sensors and an iPhone instead (see the head of the file; the recording stays outside the repository). There about one packet in
five needs more than 30 ms and the slowest 306 ms. Compare the folders `even` and `measured` with `score.py`. Seeds 61001 to 61018 are looked at.
