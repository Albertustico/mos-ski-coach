"""Build the optional MapLibre layer after extract_alps.py."""
from pathlib import Path
import json
from shapely.geometry import LineString
from geojson_to_pmtiles import LayerSpec,write_pmtiles
import osmium as o
folder=Path('maps/offline_alps')
data=json.loads((folder/'ski_lines_alps.json').read_text())
ways=json.loads(Path('maps/cache/alps29/ways.json').read_text())
# Join by geometry, skipping lines that have no DEM.
tags={}
for w in o.FileProcessor(str(folder/'alps-latest.osm.pbf'),o.osm.WAY).with_filter(o.filter.KeyFilter('piste:type','aerialway')):
    if len(w.nodes)>1:
        tags[tuple(n.ref for n in w.nodes)]={k:v for k,v in w.tags if k in ('name','piste:name','piste:difficulty','ref','aerialway')}
ids={i for way in tags for i in way}
coords={n.id:(round(n.location.lon,6),round(n.location.lat,6)) for n in o.FileProcessor(str(folder/'alps-latest.osm.pbf'),o.osm.NODE).with_filter(o.filter.IdFilter(list(ids)))}
props={tuple(coords[i] for i in way):p for way,p in tags.items() if all(i in coords for i in way)}
layers=[]
for k,lines in data.items():
    items=[]
    for line in lines:
        xy=tuple(zip(line[::3],line[1::3]))
        p=props.get(xy,{})
        info={'name':p.get('piste:name',p.get('name',''))}
        if k=='runs':info.update(difficulty=p.get('piste:difficulty','unknown'),ref=p.get('ref',''))
        else:info.update(liftType=p.get('aerialway',''))
        items.append((LineString(xy),info))
    layers.append(LayerSpec(k,items,7,14))
write_pmtiles(layers,folder/'ski_alps.pmtiles','© OpenStreetMap contributors ODbL','mos-alps')
