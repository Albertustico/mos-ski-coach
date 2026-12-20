# ATOM Matrix v1.1 + TailBat T001

Ein Satz pro Schuh. Für MJF PA12 jeweils bottom.stl, top.stl und usb_flap.stl einzeln in Millimetern importieren. out/assembly.stl dient der Ansicht. export.ps1 rendert mit OpenSCAD und prüft mit Python und trimesh. part = 0, 1, 2 oder 3 wählt Boden, Deckel, Stopfen oder Baugruppe.

## Vor der Bestellung

- Die [T001-Zeichnung](https://m5stack-doc.oss-cn-shenzhen.aliyuncs.com/911/T001-tail-bat.pdf) zeigt 48 × 24 × 13,8 mm Körper und 54,15 mm einschließlich Stecker. Das [Datenblatt](https://docs.m5stack.com/en/atom/tailbat) nennt 55 × 22 × 14 mm. Das Modell nimmt 48 × 24 × 14 mm und einen vollständig versenkten Stecker an. Die Matrix liegt am negativen Y-Ende, der TailBat am positiven. Gesamtmaß der Hardware am Original prüfen. Zwischen den Anschlägen liegen 72,6 × 24,6 mm. Zwischen den Auflagen bleiben 14,35 mm Höhe.
- Hülle 38 × 90 × 29 mm, Durchzug 47 × 6 mm mit 0,4 mm Rippen für einen 45 × 5 mm Gurt. Gurt von der Seite einfädeln. Luftspalt 1,5 mm an den freien Flächen, unterbrochen durch Stützpunkte und Öffnungen. Temperaturwirkung unbekannt.
- USB-Achse bei X = 0, Z = 19,5 am positiven Y-Ende und Tasteröffnung bei X = 0, Y = -3 sind Annahmen. Kabelreichweite durch die 7,5 mm Stirnwand, Steckerorientierung, Tasterhub und Sitz mit einem Probedruck prüfen. Ein zusätzlicher USB-Staubstopfen darf den Gehäusestopfen nicht behindern.
- Vor dem Verkleben beide Geräte einzeln flashen und prüfen. UHU Max Repair Extreme für Nut und Feder und Tesa 4600 über der Tasteröffnung und Fuge sind als Montagekonzept vorgesehen. Den Stopfen separat sichern. Dichtheit und Haftung vor Einbau der Elektronik an einem leeren Muster testen. Geschlossene STL-Netze belegen keine Wasserdichtheit. Die Geometrie wurde nicht von JLC3DP freigegeben.
