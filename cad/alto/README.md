# ALTO-Sensorpaar · Entwurf 3

Nicht zur Bestellung freigegeben. Bis dahin gilt weiter der Satz in [../README.md](../README.md).

![Sensorpaar](ansichten/paar.png)

Alle Ansichten in einer Datei: [ALTO_Sensoren_Entwurf.pdf](ansichten/ALTO_Sensoren_Entwurf.pdf) · [Maßzeichnung](ansichten/masszeichnung.png) · [Wandstärken](ansichten/wandstaerken.png)

## Was sich ändert

|Neu|Ersetzt|Stück|
|---|---|---:|
|body_shell_alto.stl|body_shell.stl|2|
|front_plate_left_alto.stl|front_plate_left.stl|1|
|front_plate_right_alto.stl|front_plate_right.stl|1|

Clip, USB-Klappe, Lichtleiter und Haken sind die vorhandenen Dateien. Werkstoffe und Kaufteile bleiben wie im [Montageblatt](../JLC3DP_ORDER_GUIDE.md).

- Die Front ist gewölbt und läuft ohne Absatz in die Seiten. Die Mitte liegt 0,6 mm höher als bisher, mit Clip ist der Sensor 38,1 statt 37,5 mm dick.
- Die hintere Kante ist weicher gerundet, 3,6 mm nach innen und 5,75 mm hoch. Sie endet am Boden der Kammer, die Seitenwände daneben bleiben 4,5 mm dick.
- Die Fuge zwischen Schale und Platte bleibt bei 0,4 mm wie im Montageblatt. Beide Teile liegen nur auf der inneren Fläche auf. JLC3DP nennt für zusammengesetzte MJF-Teile [0,2 bis 0,4 mm Abstand bei ±0,3 mm Toleranz](https://jlc3dp.com/capabilities/3d-printing-service/multi-jet-fusion). Bei 0,2 mm könnten sich die sichtbaren Kanten zuerst berühren und die Dichtung nicht mehr richtig gepresst werden. In Schwarz wirkt der Spalt als schmale Schattenfuge.
- ALTO-Zeichen 12,5 mm breit, 0,8 mm tief. Darunter bleiben 2,2 mm Wand (M A L: 1,85).
- L oder R, 4,5 mm hoch, unter dem Lichtfenster. M A L, die feine Rille und die von der Fuge angeschnittene Seitenkennzeichnung sind gefüllt.
- Der Lichtleiter liegt 0,6 mm unter der neuen Fläche, das Fenster öffnet sich nach außen.

Beide Sensoren nutzen dasselbe Gehäuse, weil die Taste des M5StickC PLUS2 nur auf einer Seite sitzt. Nichts ist gespiegelt, auch kein Zeichen.

## Clip

PA12-Clip an einem 2-mm-Stift, dazu ein verschraubter Haken aus 316L. Geschlossen greift der Haken 0,35 mm hinter eine Kante am Gehäuse. Zum Öffnen muss er um dieses Maß federn, danach dreht der Clip frei. Gerechnet ist die Drehung bei 5, 15, 30, 45, 60 und 90° ohne Berührung mit dem Gehäuse. Die Bilder zeigen 45°. Federkraft, Verrastung und Haltbarkeit sind nie an einem echten Teil geprüft worden.

## Vertieft oder erhaben

|Art|Wand|Dicke mit Clip|Einschätzung|
|---|---:|---:|---|
|Vertieft 0,8 mm (gewählt)|2,2 mm|38,1 mm|nichts steht vor, erfüllt das Mindestmaß|
|Erhaben 0,8 mm|3,0 mm|38,9 mm|druckbar, steht aber vor und kann anstoßen und abreiben|

Mindestmaß 0,8 mm Breite und Tiefe laut [JLC3DP für MJF](https://jlc3dp.com/3d-printing/multi-jet-fusion/), abgerufen im Dezember 2026. Der schmalste Steg im Zeichen misst 0,84 mm. Laser oder Bedrucken sind nicht geprüft.

## Grenzen der Form

- Flacher oder schmaler geht es mit den vorhandenen Teilen nicht: 13,5 mm PLUS2, je 2 mm Schaum, Dichtnut, vier Schraubdome und Scharnier geben Umriss und Tiefe vor.
- Der Eckenradius in der Ansicht von vorn bleibt 12 mm. Die Dichtnut liegt nur 1,65 mm innerhalb der Kante, rundere Ecken würden sie anschneiden.
- Die Lasche der USB-Klappe steht oben 1,4 mm vor. Bündig ginge nur mit einer geänderten Klappe.
- Am Fanghaken und an den Scharnieraugen bleibt die alte Kante stehen, damit beide ihren vollen Fuß behalten.
- Bei ±0,3 mm Fertigungstoleranz kann an der Fuge ein kleiner Versatz fühlbar sein. Ganz unsichtbar wird sie nur durch Nacharbeit.

## Prüfung

    python build_alto.py

baut die drei Teile aus den vorhandenen Drucknetzen und prüft die geschriebenen Dateien, Ergebnis in [report.json](report.json):

- je ein geschlossener Körper
- Gehäuse: Kammer, Dichtnut, Schrauben, Scharnier, Fangkante, USB und Taste unverändert, zwischen Kammer und runder Kante mindestens 4,5 mm
- Platten: Unterseite, Dome und Gewinde unverändert, außerhalb der Gravur nirgends dünner als vorher
- validate_cad.py mit dem ganzen Satz: 71 Prüfungen bestanden. Die zwei Fehlschläge sind die Prüfungen auf die alte M-A-L-Tiefe von 0,55 mm.

Ansichten neu erzeugen: `python build_alto.py --raised VERGLEICH`, `python render.py RENDER --raised VERGLEICH`, `python sheets.py RENDER ansichten`. mos_capsule.scad und export.ps1 erzeugen weiterhin die alten Teile.

Das ist eine rechnerische Prüfung. Druckbild, Maßhaltigkeit, Dichtheit, Halt am Schuh und die Helligkeit durch das tiefer liegende Lichtfenster sind nicht geprüft. Die Außenmaße des PLUS2 stammen vom Hersteller. Die Lage seiner Tasten und Anschlüsse ist aus dem bisherigen Modell übernommen und muss am Gerät nachgemessen werden. Der Skischuh in den Bildern ist frei modelliert.
