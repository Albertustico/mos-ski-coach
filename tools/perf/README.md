# Leistung messen

Misst die Teile von MosKit, die mit langen Aufzeichnungen und vielen Läufen arbeiten, immer mit denselben erfundenen Daten. Gehört nicht zur App.

**Die Zeiten vergleichen zwei Fassungen auf demselben Rechner.** Sie sagen nichts über ein iPhone, über Bildraten oder über den Akku.

```
cd tools/perf
swift run -c release perf                  # alles
swift run -c release perf season map.live  # nur was eines dieser Wörter im Namen hat
```

Jede Zeile: Name, mittlere Zeit, Wiederholungen, Prüfsumme über alle berechneten Werte. **Gleiche Prüfsumme heißt gleiches Ergebnis.** Ändert sie sich ohne Absicht, ist die Beschleunigung falsch.

Zwei Fassungen vergleichen: die ältere in einen eigenen Ordner holen (`git worktree add ../alt 0aa8d76`) und mit eigenem Bauordner messen:

```
ALTO_MOSKIT=../../../alt/ios/Packages/MosKit ALTO_BEFORE=1 swift run -c release --scratch-path /tmp/alto-alt perf
```

`ALTO_BEFORE=1` nur für Fassungen bis `0aa8d76`. Dann läuft in `Screens.swift` und `Journal.swift` der Weg, den die App damals nahm. Für neuere Fassungen weglassen.

`journal.live boots` und `journal.live phone` laufen nur, wenn man sie genau so nennt: zwei Minuten in Echtzeit, wie in der App. Was dabei auf die Platte geht, zählt man von außen, unter Linux mit

```
strace -f -e trace=fdatasync,pwrite64 -o log.txt .build/release/perf "journal.live phone"
```

`long` misst Arbeit über 500 Läufe zu 8 Minuten: Karte aller Spuren, Pistenverlauf, Sicherung, Import und das Lernen des Coachs. Dazu steht unter Linux der höchste Speicherbedarf des Messprogramms samt seiner erfundenen Daten, also nicht der der App.

Unter Linux braucht das Paket eine SQLite-Modulkarte, sonst fehlen die Journal-Messungen ohne Meldung. In Xcode und auf dem Mac ist nichts weiter nötig.
Mit `ALTO_KEEP=Ordner` bleiben die geschriebenen Journale liegen, zum Beispiel für `tools/bench/journal_report.py`.
