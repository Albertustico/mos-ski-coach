# Leerer Probedruck: Dichtpfade und Prüfliste

Stand 25.12.2026, Entwurf 3 aus [PR 8](https://github.com/Albertustico/mos-ski-coach/pull/8). Am CAD wurde nichts geändert. **Keine Bestellung freigegeben.** IP67 ist ein Ziel. Nichts hier ist ein Nachweis der Dichtheit.

## Ergebnis

So wie gezeichnet wird das Gehäuse voraussichtlich nicht dicht, und die Taste lässt sich kaum drücken. Die Punkte 1, 2 und 3 der Tabelle sollten vor einem Probedruck geändert werden. Sonst prüft der Druck Fehler, die schon bekannt sind.

Die Fuge ist entschieden: 0,4 mm bleibt, 0,2 mm ist verworfen. Sie ist nur der sichtbare Spalt außen. Gedichtet wird innen an der Nut.

## Was kritisch ist

|Nr.|Stelle|Befund im CAD|Vorschlag, nicht umgesetzt|
|---:|---|---|---|
|1|**Vier Schraubkanäle**|Sie laufen von der Rückseite in Taschen, die innerhalb der Dichtschnur liegen. Wasser am Schraubenkopf umgeht die Dichtung. Zur Kammer stehen dort nur 0,25 mm Wand, JLC3DP verlangt mindestens 1 mm.|O-Ring unter jeden Schraubenkopf, z. B. 2 × 0,8 mm, Kopfsitz dafür rund 0,6 mm tiefer|
|2|**Taste**|Die Membran aus PA12 ist zu steif: rund 410 N je mm Weg, bei 0,7 mm Dicke noch 180 N. Mit 20 N Fingerdruck bewegt sie sich 0,05 mm. Bis zur Seite des PLUS2 sind es 0,35 bis 0,85 mm. Wie weit dessen Taste vorsteht, ist noch nicht gemessen. Der PLUS2 startet laut Hersteller über diese Taste (C, 2 s halten).|Einsatz aus TPU oder Silikon statt der PA12-Membran. Der Rand des Einsatzes wird dann ein eigener Dichtpfad.|
|3|**USB-Klappe**|Die zwei Ablaufkanäle münden bei Y 32,3 bis 34,1 in den Schacht. Die äußere Dichtlippe sitzt bei Y 32,5 bis 33,1, also mitten auf der Mündung, und wird umgangen. Es dichtet nur die innere Lippe. Ihr Übermaß von 0,125 mm je Seite ist kleiner als die Toleranz.|Kanäle erst ab dem Absatz bei Y 34,7 beginnen lassen. So beschreibt es auch der Kommentar im Quelltext.|
|4|**Dichtnut, Mitte der langen Seiten**|Die Platte ist nur an den Ecken verschraubt, 58 mm auseinander. Die Schnur drückt sie in der Mitte um 0,07 bis 0,13 mm hoch. Von 0,2 mm Pressung bleiben dort 0,07 bis 0,13 mm. Bei 20 kPa Überdruck innen, etwa 1900 Höhenmeter ohne Druckausgleich, bleibt fast nichts.|Weiche Schnur mit 40 bis 50 Shore A, dazu eine Druckausgleichsmembran|
|5|**Schraubdome**|0,25 mm Luft bis zum Taschenboden, Toleranz bis ±0,6 mm. Setzen die Dome zuerst auf, schließt die Platte nicht.|Taschen 0,35 mm tiefer. Der Gewindeeingriff bleibt gleich.|
|6|**Lichtleiter**|Dichtet nur über Kleber auf einem 1,2 bis 1,4 mm breiten Rand. Außendruck drückt ihn nach innen.|Kleber erst am Muster prüfen, bei Ablösung Rand verbreitern|

Weniger kritisch: Die Haltebohrung der USB-Klappe endet blind, dahinter stehen 4,7 mm Wand. Scharnier und Fangkante liegen außerhalb der Kammer. MJF-PA12 hielt in einer [Studie](https://pmc.ncbi.nlm.nih.gov/articles/PMC6120015) ab 0,7 mm Wand bis 4 bar dicht. Das gilt für deren Druckparameter, nicht automatisch für JLC3DP. Einfärben, Kälte und Stöße sind damit nicht abgedeckt.

## Maßketten

Druckteile nach JLC3DP: [MJF, FDM und SLM ±0,3 mm, SLA ±0,2 mm](https://jlc3dp.com/help/article/3d-printing-design-guideline). Für Schnur ±0,1 mm und Schaum ±0,2 mm angenommen. „Üblich“ ist die quadratische Summe. Kleine Details können genauer ausfallen, das zeigt erst die Messung.

|Kette|Soll|Üblich|Schlimmster Fall|Folge außerhalb|
|---|---:|---:|---:|---|
|Pressung der Schnur|0,20|−0,12 bis 0,52|−0,20 bis 0,60|undicht oder Platte schließt nicht|
|Dom bis Taschenboden|0,25|−0,17 bis 0,67|−0,35 bis 0,85|unter 0: Fuge bleibt offen|
|USB-Lippe, Übermaß je Seite|0,125|−0,09 bis 0,34|−0,17 bis 0,42|unter 0: Spalt|
|Lichtleiter im Fenster, Luft je Seite|0,25|0,07 bis 0,43|0,00 bis 0,50|klemmt|
|Lichtleiter bis PLUS2, Luft|0,25|−0,16 bis 0,66|−0,45 bis 0,95|unter 0: drückt aufs Display|
|PLUS2 und Schaum in der Tiefe, Luft|0,10|−0,31 bis 0,51|−0,60 bis 0,80|über 0: Sensor wackelt, Messung leidet|
|Haken hinter der Kante|0,35|−0,17 bis 0,87|−0,55 bis 1,25|unter 0: Clip rastet nicht|

Zwei Hinweise dazu:

- **Schnur nach der gemessenen Nut wählen**, 1,15 mm Breite vorausgesetzt: Nut 0,6 tief → Ø 0,8; 0,7 → Ø 0,9; 0,8 → Ø 1,0; 0,9 → Ø 1,1. Das ergibt 18 bis 25 % Pressung.
- **Schaum:** 2 × 2 mm füllen die Kammer nur gerade aus. Für einen festen Sitz fehlt Vorspannung. Mit den echten Maßen neu festlegen.

## Prüfliste

Nur leeres, stromloses Gehäuse. Kein PLUS2, kein Akku, auch nicht zur Probe. Für die Passform einen Klotz von 48 × 24 × 13,5 mm verwenden. Reihenfolge einhalten, bei „nein“ anhalten und Ursache notieren.

Für ein Muster reicht ein Satz: Gehäuse, eine Frontplatte, USB-Klappe, Lichtleiter, Clip und Haken.

### A. Messen, trocken

|Nr.|Prüfen|Bestanden, wenn|Messwert|ja/nein|
|---:|---|---|---|---|
|A1|Druckdateien und Material notieren|Prüfsummen wie in [report.json](report.json), Material wie bestellt|||
|A2|Dichtnut an 8 Stellen, auch in der Mitte der langen Seiten|Tiefe 0,7 bis 0,9 mm, Breite 1,05 bis 1,25 mm, ringsum ohne Lücke|||
|A3|Dome der Platte und Taschen im Gehäuse|Tasche mindestens 0,1 mm tiefer, als der Dom lang ist|||
|A4|Dünne Wand zwischen Schraubtasche und Kammer (0,25 mm)|vorhanden und ohne Loch, sonst notieren|||
|A5|Platte auf ebene Fläche legen|Spalt höchstens 0,1 mm|||
|A6|USB-Schacht und Klappe|Schacht 13,0 × 7,6 mm, Lippe je Seite 0,05 bis 0,25 mm größer|||
|A7|Lichtleiter ins Fenster stecken|geht ohne Kraft, Flansch liegt ringsum auf|||
|A8|M2-Schraube im nachgearbeiteten Dom|greift mindestens 4 mm, dreht nicht durch|||

### B. Zusammenbauen, trocken

|Nr.|Prüfen|Bestanden, wenn|Messwert|ja/nein|
|---:|---|---|---|---|
|B1|Ohne Schnur verschrauben|Platte liegt auf, Fuge ringsum 0,3 bis 0,5 mm|||
|B2|Mit Schnur verschrauben, Fuge an Ecken und Mitte messen|Mitte höchstens 0,1 mm weiter als die Ecken|||
|B3|Abdruck der Schnur, z. B. mit Kreide|Linie ohne Unterbrechung|||
|B4|Klotz mit Schaum einlegen und schütteln|nichts klappert, Platte schließt, Lichtleiter berührt den Klotz nicht|||
|B5|Taste mit dem Finger drücken, Weg am Stift innen messen|Weg reicht bis zur Gerätetaste, federt zurück, kein Riss|||
|B6|Clip 50-mal öffnen und schließen|rastet jedes Mal, Stift bleibt fest, kein Riss|||
|B7|Clip am 45-mm-Band des eigenen Skischuhs, von Hand ziehen und drehen|verrutscht nicht, Band unbeschädigt|||

### C. Wasser, von leicht nach schwer

Innen trockenes Papier mit wasserlöslichem Filzstift markieren und einlegen: je eins an den vier Schrauben, am USB-Schacht, an der Taste, am Lichtleiter und in der Mitte beider langen Seiten. So zeigt sich der undichte Pfad. Vor jedem Schritt trocknen und neue Papiere einlegen.

|Nr.|Prüfen|Bestanden, wenn|Welcher Pfad|ja/nein|
|---:|---|---|---|---|
|C1|Blasentest: Gehäuse bei rund 10 °C schließen, dann ganz in 40 °C warmes Wasser legen, 2 min. Die Luft innen dehnt sich um etwa 10 kPa aus.|keine Blasenkette|||
|C2|10 min mit der Brause von allen Seiten|alle Papiere trocken|||
|C3|30 min in 10 cm Tiefe|alle Papiere trocken|||
|C4|30 min in 1 m Tiefe|alle Papiere trocken|||
|C5|USB-Klappe 50-mal öffnen, dann C2 und C3 wiederholen|alle Papiere trocken|||

C4 bildet nur die Tauchbedingung der zweiten IP67-Ziffer nach. Eine IP-Angabe braucht ein Prüflabor, auch für Staub.

### D. Kälte und Stoß, weiter leer

|Nr.|Prüfen|Bestanden, wenn|Welcher Pfad|ja/nein|
|---:|---|---|---|---|
|D1|Über Nacht im Gefrierfach bei −18 °C, dann Clip und Klappe je 10-mal bewegen|nichts reißt oder klemmt|||
|D2|Danach nassen Schnee oder Eis in Fuge, Clip und USB-Absatz, wieder einfrieren|Clip und Klappe lassen sich öffnen|||
|D3|Fünfmal zwischen −18 °C und Raumtemperatur wechseln, Schrauben nicht nachziehen|C3 weiter bestanden|||
|D4|Fünfmal aus 1 m auf Holz fallen lassen|kein Riss, C3 weiter bestanden|||
|D5|24 h geschlossen liegen lassen, dann öffnen|innen kein Kondenswasser|||

### Abschluss

- Alles bestanden heißt: Dieses eine Muster war dicht. Ein zweites Gehäuse muss C2 bis C4 selbst bestehen.
- Elektronik kommt erst hinein, wenn das Gehäuse innen ganz trocken ist und die vier Maße der echten PLUS2 passen.
- Der PLUS2 ist laut [Datenblatt](https://media.distrelec.com/Web/Downloads/_t/ds/K016-P2_eng_tds.pdf) nur für 0 bis 40 °C angegeben. Ein dichtes Gehäuse ändert daran nichts. Skibetrieb bei Frost bleibt damit nicht freigegeben.

## Wie gerechnet wurde

`python check_seal.py` misst die Druckdateien und rechnet die Maßketten, die Biegung der Platte und die Steifigkeit der Taste nach. Annahmen: PA12 mit 1800 MPa laut [JLC3DP](https://jlc3dp.com/help/article/pa12-hp-nylon), Schnur 40 bis 70 Shore A mit 1,5 bis 5,5 MPa, Dome ideal fest eingespannt. Kriechen und Feuchte machen die Platte weicher. Die echte Biegung kann deshalb größer sein. Die Werte zeigen, wo das Risiko liegt, nicht die genaue Größe.
