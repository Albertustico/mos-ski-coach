"""Re-cut the verified eight ElevenLabs recordings. Requires ffmpeg and NumPy."""
import argparse, hashlib, json, re, subprocess
from pathlib import Path
import numpy as np

ROOT = Path(__file__).resolve().parents[1]
def read(name):
    return json.loads((ROOT/'tools'/name).read_text('utf8'))

def boundary(pcm, t):
    # The anchors come from word-level ASR aligned to the 425-line transcript.
    # Snap to the closest sustained low-energy gap, never to an internal comma.
    start=max(0,round(t*100)-55)
    data=pcm[start*240:(start+111)*240]
    rms=np.sqrt(np.mean(data[:len(data)//240*240].reshape(-1,240)**2,axis=1))
    candidates=[]
    for limit in (0.002,0.005,0.01):
        bounds=np.flatnonzero(np.diff(np.r_[False,rms<limit,False])).reshape(-1,2)
        for a,b in bounds:
            if b-a<6: continue
            mid=(a+b)/2+start
            candidates.append((abs(mid-t*100)-min(35,b-a)*0.45,mid/100))
        if candidates: break
    if not candidates: raise ValueError(f"No quiet cut near {t}s")
    return min(candidates)[1]

def main(source,out):
    lines=read('voice_lines.json')
    blocks=read('voice_blocks.json')
    assert len(lines)==425 and all(lines.values())
    out.mkdir(parents=True,exist_ok=True)
    records={}
    for i,block in blocks.items():
        p,=[p for p in source.glob('*.mp3') if re.fullmatch(r'bl(?:oc|co)k[ _-]*'+i,p.stem,re.I)]
        if hashlib.sha256(p.read_bytes()).hexdigest()!=block['sha256']:
            raise ValueError(f"Different recording: {p}. Realign transcript first.")
        pcm=np.frombuffer(subprocess.check_output(['ffmpeg','-v','error','-i',str(p),'-f','f32le','-ac','1','-ar','24000','-']),'<f4')
        marks=list(block['starts'].items())
        cuts=[0]+[round(boundary(pcm,t)*24000) for _,t in marks[1:]]+[len(pcm)]
        for (key,_),a,b in zip(marks,cuts,cuts[1:]):
            assert key not in records and key in lines and b-a>10000 and np.max(np.abs(pcm[a:b]))>0.02,key
            dst=out/(key+'.mp3')
            subprocess.run(['ffmpeg','-v','error','-y','-f','f32le','-ar','24000','-ac','1','-i','-','-codec:a','libmp3lame','-b:a','96k',str(dst)],input=pcm[a:b].tobytes(),check=True)
            records[key]=dict(block=int(i),start=a/24000,end=b/24000)
        print(i,len(marks),flush=True)
    assert len(records)==150
    lines.update(read("voice_matrix.json"))
    for name,value in [('english',lines),('segments',records)]:
        (out/(name+'.json')).write_text(json.dumps(value,indent=2),'utf8')
    print(len(records),'studio clips,',len(lines)-len(records),'synthesized')

if __name__=='__main__':
    args=argparse.ArgumentParser()
    args.add_argument('--source',type=Path,default=ROOT/'audio/carv_voice')
    args.add_argument('--out',type=Path,default=ROOT/'ios/Mos/Resources/Voice')
    main(**vars(args.parse_args()))
