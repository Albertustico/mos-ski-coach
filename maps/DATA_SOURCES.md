# Herkunft der Karten- und Höhendaten

Stand: 2026-12-23. Prüfsummen und Kopfdaten sind aus den Dateien im Repo gelesen.

| Datei (`ios/Mos/Resources/Maps/`) | Inhalt | Zoom, Gebiet | Quelle und Stand | Lizenz |
|---|---|---|---|---|
| `skiwelt_base.pmtiles` | Grundkarte | 0–15, SkiWelt 12,00–12,42° O, 47,36–47,58° N | Protomaps-Tagesbuild, Bauzeit laut Datei 2026-03-28 | ODbL, © OpenStreetMap |
| `ski_at.pmtiles` | Pisten, Lifte, Skigebiete | 6–14, Österreich | OpenSkiData / OpenSkiMap, im Repo seit 2026-12-19 | ODbL |
| `ski_lines_at.json` | Mittellinien von Pisten und Liften mit Höhe | Österreich | wie `ski_at.pmtiles` | ODbL |
| `ski_index_at.json` | Namen, Nummern, Schwierigkeit, Lifttyp und Gebiet der Pisten und Lifte | Österreich | mit `piste_index.py` aus `ski_at.pmtiles` erzeugt (OpenSkiData / OpenStreetMap) | ODbL, abgeleitete Datei unter gleicher Lizenz |
| `contours_skiwelt.pmtiles` | Höhenlinien, 20 m | 11–15, SkiWelt | AWS Terrain Tiles (Terrarium), mit `build_maps.py` berechnet | Quellenangabe, siehe unten |

SHA-256:

```
4cd6505098797c110a8e5ff9b4493a9ae1858a78db806d179ebbf97937614f6b  skiwelt_base.pmtiles
050871d0fb1e572810875c89096859d682b8f723b664a9d590e0e5b566511297  ski_at.pmtiles
786d14497babf10be3429e0a110194109d38a756c1e245f00c2d3c68de7d5e06  contours_skiwelt.pmtiles
e77f7509c90b47d6c701ec90d52388f3960458f72708cd83b406f5830b0d0b83  ski_lines_at.json
5258a59a27c5c3bda07e3ce0b9769a74cd883726eca82d347cb0378c8c3e087d  ski_index_at.json
```

Die Zuordnung zu einem Gebiet folgt dem Umriss des Gebiets. Hat ein Gebiet nur einen Punkt (auch die SkiWelt), zählt das zusammenhängende Netz aus Pisten und Liften um diesen Punkt. Was so nicht eindeutig ist, bleibt ohne Gebiet.

## Bedingungen

- **OpenSkiData** (<https://openskidata.org/#license>): ODbL. Geänderte Fassungen nur unter gleicher Lizenz weitergeben. Automatischer Download höchstens einmal am Tag. Die Vektorkacheln auf tiles.openskimap.org dürfen nicht direkt benutzt werden, die App tut das nicht.
- **AWS Terrain Tiles** (<https://github.com/tilezen/joerd/blob/master/docs/attribution.md>): Der Wortlaut für Österreich, EU-DEM und USGS steht in `MosMapView.fullAttribution` und gehört auf die Infoseite.
- Die kurze Quellenzeile `MosMapView.attribution` bleibt auf jeder Karte sichtbar.

## Nicht enthalten

- **Mapterhorn-Kacheln** aus R16.1, R74 und R94: Für einzelne Pixel ist die Quelle nicht belegt, und die Runden behaupten keine Freigabe zur Verbreitung. Dieses Repo ist öffentlich, deshalb liegen sie nicht hier. Die Karte zeigt Höhenlinien statt einer Schummerung.
- **Echtes 3D-Gelände:** R16.1 fand die Unterstützung in MapLibre Native nicht belegt. „3D track“ zeigt die eigene Spur mit gemessener Höhe, kein Gelände.
- **Pistenstatus, Schnee, Lawinenlage:** Die Daten sagen dazu nichts.

## Offline

`StyleBuilder` lehnt jeden Kartenstil ab, der eine Serveradresse enthält. Fehlt eine Kartendatei oder ist sie abgeschnitten, fallen nur ihre Ebenen weg. Außerhalb der SkiWelt gibt es ohne zusätzliche Karte nur Pisten und Lifte in Österreich, keine Straßen, Orte oder Höhenlinien.
