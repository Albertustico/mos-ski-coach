# ALTO-Gravur · Entwurf für die Frontplatten

Nicht zur Bestellung freigegeben. Bis dahin gilt weiter der Satz in [../README.md](../README.md).

![Vorschau links und rechts](preview_alto.png)

Ersetzt nur die beiden Frontplatten. Die anderen fünf Teile, Stückzahlen, Werkstoffe und Finish bleiben wie im [Montageblatt](../JLC3DP_ORDER_GUIDE.md).

|Neu|Ersetzt|Stück|
|---|---|---:|
|front_plate_left_alto.stl|front_plate_left.stl|1|
|front_plate_right_alto.stl|front_plate_right.stl|1|

## Gravur

|Maß|Entwurf|Grenze|
|---|---:|---|
|Zeichen|15,0 × 13,9 mm, Mitte bei X 0, Y 6|ebenes Feld 29,7 mm breit|
|Tiefe|0,8 mm (M A L hatte 0,55)|mindestens 0,8|
|Strichbreite|mindestens 0,8 mm, nur spitze Ecken laufen schmaler aus|mindestens 0,8|
|Steg zwischen den beiden Formen|1,01 mm|mindestens 0,8|
|Wand unter der Gravur|1,6 mm (unter M A L 1,85)|1,5 bei 50 × 50 mm, 2,0 bei 100 × 100 mm|

Grenzen aus der [JLC3DP Design Guideline](https://jlc3dp.com/help/article/3D-Printing-Design-Guideline) für MJF-Nylon, abgerufen im Dezember 2026. Die Platte misst 37,5 × 71,5 mm und liegt zwischen den beiden Wandstärkestufen. Der Anbieter soll die 1,6 mm unter der Gravur vor der Fertigung bestätigen. Außerhalb der Gravur bleibt die Platte 2,4 mm dick.

Die Wortmarke ALTO passt nicht. Auf 29,7 mm Breite wäre der Querstrich im A 0,77 mm und der Steg im Zeichen 0,34 mm breit. Deshalb steht hier nur das Zeichen, unverändert aus ALTO_ENGRAVING_BLACK.svg.

## Prüfung

    python build_alto.py

Das Skript füllt M A L in den vorhandenen Drucknetzen und schneidet das Zeichen ein. Danach prüft es die geschriebenen Dateien, Ergebnis in [report.json](report.json):

- je ein geschlossener Körper mit unveränderten Außenmaßen
- außerhalb der alten und neuen Gravurfläche 0,000000 mm³ Unterschied zu den bisherigen Platten
- alle Änderungen zwischen Z 29,2 und Z 30,0, also nur von der Außenfläche her
- validate_cad.py mit dem ganzen Satz: 71 Prüfungen bestanden. Die zwei Fehlschläge sind die Prüfungen auf die alte M-A-L-Tiefe von 0,55 mm.

mos_capsule.scad und export.ps1 erzeugen weiterhin die M-A-L-Platten. Bei Änderungen an der Platte zuerst dort exportieren, dann build_alto.py ausführen.

Das ist eine rechnerische Prüfung. Druckbild, Maßhaltigkeit, Dichtheit und Halt am Schuh sind nicht geprüft.
