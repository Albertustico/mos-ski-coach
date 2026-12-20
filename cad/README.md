# M5StickC PLUS2 · K016-P2

Pro Schuh je ein bottom.stl, top.stl und usb_flap.stl. Für den Prototyp bei JLC3DP einzeln als MJF PA12 in mm importieren. out/assembly.stl dient der Ansicht. export.ps1 rendert mit OpenSCAD und prüft mit Python und trimesh. part = 0, 1, 2 oder 3 wählt Boden, Deckel, Stopfen oder Baugruppe.

## Maße und Passprobe

- [M5Stack](https://docs.m5stack.com/en/core/StickC-Plus2) nennt 48 × 24 × 13,5 mm. Die Bestellangabe lautet 48 × 25 × 13 mm. Das Modell berücksichtigt 48 × 25 × 13,5 mm mit 51,6 × 28,6 × 17 mm freiem Innenraum vor Auflagern. Zwischen Auflagern verbleiben 48,4 × 25,4 × 14 mm. Je nach realer Breite schmale elastische Distanzstücke an den seitlichen Sitzen einsetzen, damit der Sensor nicht wackelt.
- 38 × 66 × 29 mm außen. Gurt von der Seite durch den 47 × 6 mm großen Kanal mit 0,4 mm Rippen ziehen. Für 45 × 5 mm Gurt ausgelegt. Luftspalt nominal mindestens 1,5 mm an freien Flächen, unterbrochen durch Stützpunkte und Öffnungen. Temperaturwirkung unbekannt.
- USB-C zum positiven Y-Ende, Display nach außen. USB-Achse X = 0, Z = 18,5 mm. Tasterpositionen, freie Steckerreichweite durch die Stirnwand, Displayausschnitt und Sitz am realen Stick vor der Serie prüfen. Keine Elektronik einkleben. Bei zu kurzem Stecker den Stick zum Laden herausnehmen und Gehäuse vorerst reversibel schließen.
- Die Frontöffnung braucht eine transparente flexible Membran, die beiden Seitenöffnungen eine flexible Abdichtung für die Taster. Diese Teile sind separat anzubringen. Ohne diese Abdeckungen ist die Hülle offen. Nut und Feder mit durchgehender Kleberaupe abdichten, z. B. UHU Max Repair Extreme, Naht und Tasterzonen mit Tesa 4600 überdecken. Stopfen mit elastischer 1,5-mm-Dichtschnur versehen, rund 36 mm Zuschnitt inklusive Reserve. Sitz und Haltekraft prüfen.
- Vor der Montage Elektronik separat flashen und testen. Kälte-, Spritzwasser- und Schneetest zuerst an einem leeren Prototyp. Die STL-Prüfung belegt geschlossene Netze. Es liegt keine Dichtheits- oder Fertigerfreigabe vor.
