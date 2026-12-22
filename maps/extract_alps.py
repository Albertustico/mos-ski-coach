"""Python 3 + osmium, requests, Pillow. Run from repo root. No network unless --fetch."""
import sys,json,math,gzip,array,functools,concurrent.futures as cf
from pathlib import Path
import osmium as o
from PIL import Image
root=Path('maps')
src=root/'offline_alps/alps-latest.osm.pbf'
cache=root/'cache/alps29'
cache.mkdir(parents=True,exist_ok=True)
if not (cache/'ways.json').exists():
    ways=[]
    for w in o.FileProcessor(str(src),o.osm.WAY).with_filter(o.filter.KeyFilter('piste:type','aerialway')):
        lift=w.tags.get('aerialway') in ('chair_lift','gondola','drag_lift','t-bar','platter','cable_car','mixed_lift','magic_carpet')
        if not lift and 'downhill' not in w.tags.get('piste:type','').split(';'):continue
        if w.tags.get('area')=='yes' or len(w.nodes)<2:continue
        ways.append([lift,[n.ref for n in w.nodes]])
    ids={i for _,way in ways for i in way}
    nodes={n.id:(round(n.location.lon,6),round(n.location.lat,6)) for n in o.FileProcessor(str(src),o.osm.NODE).with_filter(o.filter.IdFilter(list(ids)))}
    result=[[lift,[nodes[i] for i in way]] for lift,way in ways if all(i in nodes for i in way)]
    assert result
    (cache/'ways.json').write_text(json.dumps(result))
ways=json.loads((cache/'ways.json').read_text())
print(len(ways),'ways',flush=True)
def xy(lon,lat,z):
    return ((lon+180)/360*2**z,(1-math.asinh(math.tan(math.radians(lat)))/math.pi)/2*2**z)
def tile(x,y,z):
    return root/f'cache/dem/{z}/{int(x)}_{int(y)}.png'
def fetch(key):
    x,y=key
    p=tile(x,y,11)
    if p.exists():return
    import requests
    try:
        r=requests.get(f'https://s3.amazonaws.com/elevation-tiles-prod/terrarium/11/{x}/{y}.png',timeout=25)
        r.raise_for_status()
        import io
        Image.open(io.BytesIO(r.content)).verify()
        p.parent.mkdir(parents=True,exist_ok=True)
        p.write_bytes(r.content)
    except Exception as e: print(key,str(e)[:70])
keys={tuple(map(int,xy(*p,11))) for _,line in ways for p in line}
if '--fetch' in sys.argv:
    with cf.ThreadPoolExecutor(5) as pool:list(pool.map(fetch,sorted(keys)))
@functools.lru_cache(40)
def image(p):return Image.open(p).convert('RGB')
@functools.lru_cache(4)
def hgt(name):
    p=root/'elevation_dem'/name
    if not p.exists() or p.open('rb').read(2)!=b'\x1f\x8b':return None
    with gzip.open(p) as f:d=f.read(3601**2*2+1)
    if len(d) not in (1201**2*2,3601**2*2):return None
    a=array.array('h',d)
    if sys.byteorder=='little':a.byteswap()
    return a
def elevation(lon,lat):
    a=hgt(f'N{int(lat):02}E{int(lon):03}.hgt.gz')
    if a:
        n=math.isqrt(len(a))
        v=a[round((1-lat%1)*(n-1))*n+round(lon%1*(n-1))]
        if v!=-32768:return v
    for z in [13,11]:
        x,y=xy(lon,lat,z)
        p=tile(x,y,z)
        if p.exists():
            r,g,b=image(p).getpixel((int(x%1*256),int(y%1*256)))
            return round(r*256+g+b/256-32768,1)
out={'runs':[],'lifts':[]}
for lift,line in ways:
    flat=[]
    for x,y in line:
        v=elevation(x,y)
        if v is None:break
        flat.extend([x,y,v])
    else:out['lifts' if lift else 'runs'].append(flat)
print({k:len(v) for k,v in out.items()},len(keys),'DEM tiles')
if out['runs']:
    (root/'offline_alps/ski_lines_alps.json').write_text(json.dumps(out,separators=(',',':')))
