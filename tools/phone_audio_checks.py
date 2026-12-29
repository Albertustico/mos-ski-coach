"""Execute AppModel and MosVoice decision lines. Stubs model route kinds, never AVAudioSession."""
from pathlib import Path
import tempfile, subprocess, sys
root=Path(__file__).resolve().parents[1]
def read(path):
    if '--before' in sys.argv:
        return subprocess.check_output(['git','show','3c4a6e3:'+path],cwd=root).decode()
    return (root/path).read_text(encoding="utf-8")
app=read('ios/Mos/App/AppModel.swift')
voice=read('ios/Packages/MosKit/Sources/MosCoach/MosVoice.swift')
gate=app[app.index('        if recordsWithPhone, let brief = phoneBrief'):app.index('        if let brief = pendingBrief, mode != .track')]
route=next(x for x in voice.splitlines() if 'if phoneSession &&' in x and 'rest = []' in x)
assignment=next(x.strip() for x in app.splitlines() if 'phoneBrief = (text,' in x)
private=voice[voice.index('    nonisolated private static func isPrivate'):voice.index('    /// Nothing is repeated after a call')].replace('AVAudioSessionRouteDescription','Route')
switch = ""
if '--before' not in sys.argv:
    switch=app[app.index("    private var parkedBootAudio:"):app.index("    private var settings: CoachSettings")]
    switch="""
enum SkiMode {case track,flow,challenge}
final class SourceHost {
    var voice:SourceHost {self}
    func stop(){}
    var restoring=false,mode=SkiMode.challenge,liveAudio=true,liveChoice=[SkiMode.challenge:true]
"""+switch+"""
    func test() {
        switchPhoneAudio(true)
        precondition(mode == .track && !liveAudio)
        mode = .flow
        liveAudio=true
        liveChoice[.flow]=true
        switchPhoneAudio(true)
        precondition(mode == .flow && liveAudio)
        switchPhoneAudio(false)
        precondition(mode == .challenge && liveAudio && liveChoice == [.challenge:true])
        switchPhoneAudio(true)
        precondition(mode == .track && !liveAudio && !restoring)
        print("PASS 4 source switch checks")
    }
}
SourceHost().test()
"""
code="""
enum Phase {case ride,lift,stopped,uncertain,track,flow}
struct LiveMoment {let measured,limit:Double}
struct Route {
    enum Port {case headphones,bluetoothA2DP,bluetoothHFP,bluetoothLE,builtInSpeaker}
    struct Output {var portType:Port}
    var outputs:[Output]
}
struct MosClock {static let now=100.0}
struct Summary {var end=100.0}
struct Run {var summary=Summary()}
final class Host {
    let recordsWithPhone=true, phoneSession=true
    var voice:Host {self}
    var gate:Host {self}
    var assistant:Host {self}
    var l:Host {self}
    var t=100.0
    var state=Phase.lift,phase=Phase.lift,mode=Phase.flow
    var hasPrivateOutput=true, muted=false,paused=false,liftOnly=false,stale=false,listening=false,speaking=false
    var phoneBrief:(line:String,at:Double)?
    var rest=[1],heard=0
    func hasFreshPhoneGPS(at:Double)->Bool {true}
    func announce(_ line:String,live:LiveMoment?=nil){heard+=1}
    func send(_ end:Double){
        let now=100.0,text="timing",run=Run(summary:Summary(end:end))
        """+assignment+"\n"+gate+"""
    }
    func play() {
"""+route+"\n    }\n"+private+"""
    static func test() {
        var fails=0,total=0
        func check(_ ok:Bool){total+=1; if !ok {fails+=1;print("FAIL",total)}}
        for phase in [Phase.lift,.stopped,.ride,.uncertain] {
            let v=Host(); v.phase=phase; v.hasPrivateOutput=false; v.play()
            check(v.rest.isEmpty)
        }
        let good=Host(); good.send(99);check(good.heard==1)
        let late=Host(); late.send(5);check(late.heard==0)
        let future=Host();future.send(101);check(future.heard==0)
        let route=Host(); route.hasPrivateOutput=false;route.send(99);check(route.heard==0)
        let track=Host();track.mode = .track;track.send(99);check(track.heard==0)
        let muted=Host();muted.muted=true;muted.send(99);check(muted.heard==0)
        check(!isPrivate(Route(outputs:[])))
        check(isPrivate(Route(outputs:[.init(portType:.headphones)])))
        check(!isPrivate(Route(outputs:[.init(portType:.bluetoothHFP),.init(portType:.builtInSpeaker)])))
        print("Audio passed",total-fails,"of",total)
        if !baseline {precondition(fails==0)}
    }
}
Host.test()
"""
with tempfile.TemporaryDirectory() as d:
    p=Path(d)/'main.swift'
    p.write_text("let baseline="+str('--before' in sys.argv).lower()+"\n"+code+switch,encoding="utf-8")
    subprocess.run(['swift','-O','-module-cache-path',d,str(p)],check=True)
