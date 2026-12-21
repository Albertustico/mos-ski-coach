"""STL acceptance tests for the Pro kit. Requires trimesh, numpy, manifold3d."""
from pathlib import Path
import sys, json, itertools
import numpy as np
root=Path(__file__).resolve().parent
sys.path.insert(0,str(root.parent/"ios/build/solid"))
import trimesh as tm

out=root/"out/pro"
parts="body_shell front_plate_left front_plate_right hinged_clip usb_flap light_pipe metal_latch".split()
source=out if (out/"body_shell.stl").exists() else root
out.mkdir(exist_ok=True,parents=True)
meshes=[tm.load_mesh(source/(name+".stl")) for name in parts]
shell,left,right,clip,flap,pipe,latch=meshes
errors=[]
report={}
def check(ok,label):
    if not ok: errors.append(label)
    print("OK" if ok else "FAIL",label)
for name,m in zip(parts,meshes):
    check(m.is_volume and m.body_count==1 and m.is_winding_consistent,name+" single closed solid")
    report[name]={"size_mm":m.extents.round(3).tolist(),"volume_mm3":round(m.volume,3)}
def box(size,pos):
    return tm.creation.box(size).apply_translation(pos)
def intersection(a,b):
    if np.any(a.bounds[1]<=b.bounds[0]) or np.any(a.bounds[0]>=b.bounds[1]): return 0.
    return abs(tm.boolean.intersection([a,b],engine="manifold",check_volume=False).volume)
def free(a,b,name,limit=0.001):
    v=intersection(a,b)
    check(v<limit,f"{name} overlap {v:.5f} mm3")
for i,j in itertools.combinations(range(7),2):
    if (i,j)==(1,2): continue
    if (i,j)==(0,4):
        v=intersection(shell,flap)
        check(1<v<10,f"TPU bead compression {v:.3f} mm3")
    else: free(meshes[i],meshes[j],parts[i]+" / "+parts[j])
board=box([25,48,13.5],[0,0,18.75])
for i,m in enumerate(meshes): free(m,board,"PLUS2 / "+parts[i])
plate=box([15,15,3],[0,0,8.4])
for i,m in enumerate(meshes): free(m,plate,"ballast / "+parts[i])
strap=box([45,45,5],[0,0,1.75])
free(shell,strap,"strap / shell")
free(latch,strap,"strap / latch")
check(abs(pipe.bounds[1,2]-30)<0.001,"flush optic")
pin=tm.creation.cylinder(radius=1,height=20,sections=96)
pin.apply_transform(tm.transformations.rotation_matrix(np.pi/2,[0,1,0]))
pin.apply_translation([0,28,0])
free(shell,pin,"pin / ears")
free(clip,pin,"pin / eye")
for lid in [left,right]:
    floor=lid.triangles_center
    floor=floor[(abs(floor[:,0])<4.2)&(floor[:,1]>-10)&(floor[:,1]<20)&(floor[:,2]>29)]
    check(abs(30-floor[:,2].min()-0.55)<0.001,"0.55 mm MAL")
for x,y in itertools.product([-10.4,10.4],[-29,29]):
    # M2 clearance through the rear, with front boss tapped after printing.
    screw=tm.creation.cylinder(radius=1,height=16,sections=60)
    free(shell,screw.apply_translation([x,y,14]),"M2 shaft")
    pilot=tm.creation.cylinder(radius=.8,height=6,sections=60)
    free(left,pilot.apply_translation([x,y,25]),"M2 pilot")
for x in [-3.5,3.5]:
    bolt=tm.creation.cylinder(radius=1,height=9,sections=60).apply_translation([x,-29,-3.25])
    free(clip,bolt,"latch M2 clearance")
    free(latch,bolt,"metal M2 clearance")
# A rigid, locked hook must NOT pass freely through the keeper.
T=tm.transformations.rotation_matrix(np.radians(1),[1,0,0],[0,28,0])
check(intersection(shell,latch.copy().apply_transform(T))>0.1,"cam captured before release")
for deg in [5,15,30,45,60,90]:
    T=tm.transformations.rotation_matrix(np.radians(deg),[1,0,0],[0,28,0])
    free(shell,clip.copy().apply_transform(T),f"open clip {deg}")
    free(shell,latch.copy().apply_transform(T),f"released latch {deg}")
report["errors"]=errors
(out/"report.json").write_text(json.dumps(report,indent=2))
sys.exit(bool(errors))
