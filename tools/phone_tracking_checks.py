"""Offline Swift host check of SkiSession's real delegate and gates. No iOS SDK or build."""
from pathlib import Path
import subprocess
import tempfile
import sys

root = Path(__file__).resolve().parents[1]
src = root / 'ios/Packages/MosKit/Sources'
fusion = src / 'MosFusion'
app = root / 'ios/Mos/App/SkiSession.swift'
def read(p):
    return p.read_text(encoding='utf-8').replace('import Foundation', '')
def span(s, a, b):
    i = s.index(a)
    return s[i:s.index(b, i)]

baseline = '--before' in sys.argv
session = subprocess.check_output(['git','show','4c26aa3:ios/Mos/App/SkiSession.swift'],cwd=root).decode() if baseline else read(app)
publish = span(session, '    private func publish()', '    // MARK: events')
delay = next(line for line in read(fusion/'SessionEngine.swift').splitlines() if 'static let maxDelay =' in line)
gate = session[session.index('private struct PhoneObservationGate'):]
position = span(session, '    func locationManager(_ manager:', '    private static let locationDenied')
position += span(session, '    private func report(location problem:', '\n}\n\n/// Phone only.')
events = span(session, '            case .turn(let m):', '            case .jump:')
config = read(fusion / 'Config.swift')
location = span(read(fusion / 'Slope.swift'), 'public struct LocationFix', 'public enum Geo')
height = read(fusion / 'HeightSource.swift')
track = span(read(fusion / 'TrackPoint+Known.swift'), 'public func trackHeight', '\n}') + '\n}\n'
fix = read(src / 'MosMapCore/FixGate.swift')
# Exercise the exact delegate synchronously. Mock OS data, dispatch, engine/journal sinks.
# Execute the actual rest-phase feedback and wake gates for a synthetic lift.
# Observe announcement submission only. No AVAudioSession is used on the host.
model = app.with_name("AppModel.swift")
ui = subprocess.check_output(['git','show','4c26aa3:ios/Mos/App/AppModel.swift'],cwd=root).decode() if baseline else read(model)
safety = span(read(src/'MosCoachCore/RideSafety.swift'), '    static func known(_ speed:', '\n}')
wake = span(read(src/'MosCoachCore/Coach29.swift'), '    public static func allowed(speed:Double?,lift:', '\n}')
delivery = r"""
enum RideSafety {
"""+safety+"""
}
enum Wake {
"""+wake+"""
}
struct LiveMoment {var measured,limit:Double}
final class LiftUI {
    enum Mode {case flow,track}
    let recordsWithPhone=true,gpsOK=true,gpsGoodAt=300.0
    var voice:LiftUI {self}
    var assistant:LiftUI {self}
    let listening=false,speaking=false,paused=false,liftOnly=false,muted=false
    let hasPrivateOutput=true, waitsForHeadphones=false, wakeEnabled=true
    var mode=Mode.flow, locationProblem:String?, pendingBrief:String?
    var phoneBrief:(line:String,at:Double)?=("test",295)
    var submitted=0
    func announce(_ line:String,live:LiveMoment) {submitted+=1}
"""+span(ui,'    private func hasFreshPhoneGPS(', '    /// Summary after STOP')+"""
    func feedback(_ l:LiveState) {
        let now=MosClock.now
"""+next(x for x in ui.splitlines() if 'if recordsWithPhone && (paused || l.stale || !hasFreshPhoneGPS(at: now))' in x)+'\n'+span(ui, '        if recordsWithPhone, let brief = phoneBrief', '        if let brief = pendingBrief, mode')+"""
    }
    func wakeEligible(_ l:LiveState)->Bool {
"""+span(ui,'        let eligible = wakeEnabled' if baseline else '        let phoneReady = !recordsWithPhone','        assistant.update(eligible)')+"""
        return eligible
    }
}
"""
harness = r"""
enum MosClock { static var now = 100.0 }
struct Date {
    var value = MosClock.now
    func timeIntervalSince(_ other:Self) -> Double { value-other.value }
    var timeIntervalSinceNow:Double { value-MosClock.now }
}
struct CLLocation {
    var timestamp:Date
    var horizontalAccuracy=5.0, speed=8.0, speedAccuracy=0.25, course=130.0, courseAccuracy=1.0
    var altitude=2200.0, verticalAccuracy=3.0
    var coordinate=(latitude:47.0,longitude:10.0)
}
struct CLError: Error {enum Code { case denied, transient }; var code:Code }
final class CLLocationManager {
    enum Status { case authorizedWhenInUse,authorizedAlways,denied,restricted,notDetermined }
    enum Accuracy { case fullAccuracy,reducedAccuracy }
    var authorizationStatus=Status.authorizedWhenInUse,accuracyAuthorization=Accuracy.fullAccuracy
    func startUpdatingLocation(){}
    func stopUpdatingLocation(){}
}
struct Queue {
    var lag=0.0
    func async(_ f:()->Void) { MosClock.now += lag; f() }
}
enum Phase {case run,lift}
struct LiveState { var state=Phase.run; var t=0.0,stale=false,knownSpeed:Double?=8 }
struct TrackPoint { var t:Double,fix:LocationFix,speed:Double,alt:Double,live:LiveState }
struct TurnMetrics {var end:Double}
struct Row {var point:TrackPoint?,turn:TurnMetrics?,withdrawn:Double?}
class Journal {
    var rows=[Row]()
    func append(_ r:Row) throws {rows.append(r)}
}
enum Event {case turn(TurnMetrics), withdrawn(Double)}
final class Engine {
    struct Health {var skew:Double?}
    var health=Health()
    var usesPhone=true,isPaused=false,live=LiveState(),points=[LocationFix](),lost=0
    func phoneLocationLost(){lost+=1}
    func barometer(altitude:Double,t:Double)->[Event] {[]}
    func location(_ f:LocationFix)->[Event] {points.append(f);return []}
}
struct Coach {
    func turn(_ m:TurnMetrics,t:Double,now:Double,motion:Int?)->Int? {nil}
    func withdraw(from: Double) {}
}
extension LiveState {var motion:Int {0}}
enum Moment {case turn(TurnMetrics)}
final class Adapter {
    let journal=Journal(),coach=Coach()
    var engine:Engine?=Engine(),wantsLocation=true,queue=Queue(),accuracy:Double?,fix:LocationFix?
    var heights=HeightSource(hasBarometer:false,start:99),gate=FixGate(from:99)
    private var phoneGate=PhoneObservationGate(from:99)
    var onGPS:((Bool,Double?)->Void)?,onPhoneTurn:((TurnMetrics,LiveState)->Void)?,onBootTurn:((TurnMetrics)->Void)?
    var onPhoneWithdrawal:((Double)->Void)?,onTurnsWithdrawn:((Double)->Void)?
    var phone=true
    var location=CLLocationManager()
    var capture:Int?=1,locationToken:Int?=1,lastPhoneSource:Date?
    var pending=[()->Void](),delayMain=false
    var onLocationProblem:((String?)->Void)?
    static let locationDenied="denied"
    func checkLocation(){}
    func main(_ f:@escaping (Adapter)->Void){
        if delayMain { pending.append{f(self)} } else {f(self)}
    }
    func drain(){delayMain=false; pending.forEach{$0()};pending=[]}
    var lastLive=0.0, acceptedMotion = -Double.infinity
    var onSkew: ((Double?) -> Void)?,onLive: ((LiveState,TrackPoint?)->Void)?
    func push() { publish() }
    PUBLISH
    func say(_ i:Int,about:Moment){}
    func persist(_ f:(Journal)throws->Void){try! f(journal)}
    func handle(_ events:[Event]) {
        let t=MosClock.now
        for e in events {switch e {
EVENTS
        }}
    }
POSITION
}
"""
checks = r"""
private var q=PhoneObservationGate(from:100)
var n=0
func check(_ value:Bool,_ line:Int = #line) {
    if !value {fatalError("phone tracking host line \(line)")}
    n+=1
}
check(q.motionTime(8.99,uptime:10,now:101)==nil)
check(q.motionTime(9,uptime:10,now:101)==100)
check(q.motionTime(9,uptime:10,now:102)==nil)
check(q.motionTime(10.1,uptime:10,now:103)==nil)
check(q.motionTime(.nan,uptime:10,now:103)==nil)
check(q.motionTime(11,uptime:11,now:103)==103)
check(q.heightTime(9,uptime:10,now:100,processing:100)==nil)
check(q.heightTime(10,uptime:11,now:102,processing:106)==101)
check(q.heightTime(10,uptime:11,now:103,processing:106)==nil)
check(q.heightTime(11,uptime:12,now:103,processing:107.001)==nil)
q.usedGPSHeight(at:107)
check(q.heightTime(12,uptime:15,now:109,processing:109)==nil)
check(q.heightTime(14,uptime:15,now:109,processing:109)==108)
q.locationLost(at:104)
check(q.position(103.9,received:105,processing:105,precise:true,lat:47,lon:10,accuracy:3,speed:5,speedError:1,course:1,courseError:1)==nil)
let a=Adapter(),e=a.engine!
var good=false
var lastSource:Double?
a.onGPS={good=$0;lastSource=$1}
var manager=a.location
func send(_ f:CLLocation) {a.locationManager(manager,didUpdateLocations:[f])}
var f=CLLocation(timestamp:Date())
manager.accuracyAuthorization = .reducedAccuracy
send(f)
check(!good && e.points.isEmpty && a.accuracy==nil)
manager.accuracyAuthorization = .fullAccuracy
manager.authorizationStatus = .denied
send(f)
check(!good && e.points.isEmpty)
manager.authorizationStatus = .authorizedAlways
e.isPaused=true
send(f)
check(e.points.isEmpty && a.journal.rows.isEmpty)
e.isPaused=false
for t in [98.99,100.51,Double.nan] {
    var old=f; old.timestamp.value=t; send(old)
    check(!good && e.points.isEmpty)
}
for x in [Double.nan,-1,50,100] {
    var bad=f; bad.horizontalAccuracy=x;send(bad)
    check(!good && e.points.isEmpty)
}
var invalid=f;invalid.coordinate.latitude = .nan;send(invalid)
invalid=f;invalid.coordinate.longitude=181;send(invalid)
invalid=f;invalid.speed=90;send(invalid)
check(!good && e.points.isEmpty && a.accuracy==nil)
send(f)
check(good && e.points.count==1 && a.journal.rows.count==1 && a.accuracy==5)
send(f)
check(good && e.points.count==1 && lastSource==100)
for x in [Double.nan,-1,2.01] {
    MosClock.now+=1
    var bad=CLLocation(timestamp:Date())
    bad.speedAccuracy=x
    send(bad)
    check(!good && e.points.last?.speed == -1 && a.journal.rows.last?.point?.speed == -1)
}
MosClock.now+=1
f=CLLocation(timestamp:Date(),horizontalAccuracy:20.01)
send(f)
check(!good && e.points.last?.speed == -1)
MosClock.now+=1
f=CLLocation(timestamp:Date(),horizontalAccuracy:20,speedAccuracy:2,course:360)
send(f)
check(good && e.points.last?.course == -1)
let count=e.points.count
MosClock.now+=1
a.queue.lag=3.001
send(CLLocation(timestamp:Date()))
check(!good && e.points.count==count)
a.queue.lag=0
a.wantsLocation=false
send(CLLocation(timestamp:Date()))
check(e.points.count==count)
var events=[String]()
a.onPhoneTurn={m,l in events.append(l.state == .run ? "phone":"bad")}
a.onPhoneWithdrawal={_ in events.append("retract")}
a.onBootTurn={_ in events.append("boot")}
a.onTurnsWithdrawn={_ in events.append("remove")}
let turn=Event.turn(TurnMetrics(end:9))
a.handle([turn,.withdrawn(9)])
e.live.state = .lift
a.handle([turn])
e.usesPhone=false
e.live.state = .run
a.handle([turn,.withdrawn(9)])
check(events==["phone","retract","boot","remove"])
let stop=a.engine!.lost
a.wantsLocation=true
e.usesPhone=true
MosClock.now+=1
send(CLLocation(timestamp:Date()))
check(good && a.fix != nil)
manager.authorizationStatus = .denied
a.locationManagerDidChangeAuthorization(manager)
check(!good && a.fix==nil && e.lost==stop+1)
manager.authorizationStatus = .authorizedAlways
MosClock.now+=1
a.locationManagerDidChangeAuthorization(manager)
send(CLLocation(timestamp:Date(value:MosClock.now-0.1)))
check(!good && a.fix==nil && e.lost==stop+2)
MosClock.now+=1
send(CLLocation(timestamp:Date()))
check(good && a.fix != nil)
a.locationManager(manager,didFailWithError:CLError(code:.transient))
check(!good && a.fix==nil && e.lost==stop+3)
MosClock.now+=1
send(CLLocation(timestamp:Date()))
a.locationManager(manager,didFailWithError:CLError(code:.denied))
check(!good && a.fix==nil && e.lost==stop+4)
MosClock.now+=1
send(CLLocation(timestamp:Date()))
check(good && a.fix != nil)
manager.accuracyAuthorization = .reducedAccuracy
MosClock.now+=1
send(CLLocation(timestamp:Date()))
check(!good && a.fix==nil && e.lost==stop+5)
manager.accuracyAuthorization = .fullAccuracy
send(CLLocation(timestamp:Date(value:MosClock.now-0.1)))
check(!good && a.fix==nil)
MosClock.now+=1
send(CLLocation(timestamp:Date()))
check(good && a.fix != nil)
let prev=e.points.count
let saved=MosClock.now
MosClock.now+=1
a.locationManager(manager,didUpdateLocations:[])
check(good && lastSource==saved)
send(CLLocation(timestamp:Date(value:saved-0.1)))
check(good && lastSource==saved && e.points.count==prev)
send(CLLocation(timestamp:Date(value:saved)))
check(good && lastSource==saved && e.points.count==prev)
let near=CLLocation(timestamp:Date(value:saved+0.2))
var broken=CLLocation(timestamp:Date());broken.horizontalAccuracy=80
a.locationManager(manager,didUpdateLocations:[near,broken])
check(!good && a.fix==nil && e.points.count==prev+1)
MosClock.now+=1
send(CLLocation(timestamp:Date()))
check(good && lastSource==MosClock.now)
let old=manager
manager=CLLocationManager()
a.location=manager
let loss=e.lost
a.locationManager(old,didFailWithError:CLError(code:.transient))
a.locationManagerDidChangeAuthorization(old)
check(good && e.lost==loss)
MosClock.now+=1
a.locationManager(old,didUpdateLocations:[CLLocation(timestamp:Date())])
check(lastSource==MosClock.now-1 && e.points.count==prev+2)
a.delayMain=true
send(CLLocation(timestamp:Date()))
a.locationManager(manager,didFailWithError:CLError(code:.denied))
a.handle([turn])
a.locationToken=2; a.capture=2
a.drain()
check(good && lastSource==MosClock.now-1 && events.count==4)
MosClock.now+=1
a.delayMain=true
send(CLLocation(timestamp:Date()))
MosClock.now+=3.1
a.drain()
check(!good)
send(CLLocation(timestamp:Date()))
check(good && lastSource==MosClock.now)
// Queued motion can be current on the engine queue, stale by delivery.
// A GPS-driven state change can advance live.t without any motion sample.
var safety=0, faults=0
func confirm(_ ok:Bool,_ line:Int = #line){
    safety+=1
    if !ok {print("MISMATCH delivery line",line);faults+=1}
}
for lag in [0.1,0.999,1.0,1.5,5,20] {
    let v=Adapter()
    var delivered:LiveState?
    v.onLive={l,_ in delivered=l}
    v.delayMain=true
    MosClock.now=300
    v.engine!.live.state = .lift
    v.engine!.live.t=300
    v.acceptedMotion=300
    v.push()
    MosClock.now+=lag
    v.drain()
    confirm(delivered?.stale == (lag>=1))
    let screen=LiftUI()
    screen.feedback(delivered!)
    confirm(screen.submitted == (lag<1 ? 1:0))
    confirm(screen.wakeEligible(delivered!) == (lag<1))
    print("Synthetic lift UI lag",lag,"submitted",screen.submitted,"wake",screen.wakeEligible(delivered!))
}
let fresh=Adapter()
var stale:Bool?
fresh.onLive={l,_ in stale=l.stale}
fresh.engine!.live.t=MosClock.now
fresh.push()
confirm(stale==true)
fresh.acceptedMotion=MosClock.now-1.6
MosClock.now+=0.2
fresh.engine!.live.t=MosClock.now
fresh.push()
confirm(stale==true)
fresh.acceptedMotion=MosClock.now+1
MosClock.now+=0.2
fresh.push()
confirm(stale==true)
fresh.acceptedMotion=MosClock.now
fresh.engine!.live.stale=true
MosClock.now+=0.2
fresh.push()
confirm(stale==true)
fresh.engine!.usesPhone=false
fresh.engine!.live.stale=false
MosClock.now+=2
fresh.push()
confirm(stale==false)
fresh.delayMain=true
fresh.engine!.usesPhone=true
MosClock.now+=1
fresh.push()
fresh.locationToken=2;fresh.capture=2
fresh.drain()
confirm(stale==false)
private var restart=BOUNDARY
confirm(restart.motionTime(199.9,uptime:200.1,now:340)==nil)
confirm(restart.heightTime(199.9,uptime:200.1,now:340,processing:340)==nil)
confirm(restart.motionTime(201,uptime:221,now:362)==342)
print("delivery and session safety",safety-faults,"of",safety)
if !baseline {precondition(faults==0)}
print("PASS phone tracking \(n) Swift host checks (synthetic inputs, no device)")
"""
checks=checks.replace('BOUNDARY','PhoneObservationGate(from:330)' if baseline else 'PhoneObservationGate(from:330, uptime:200)')
code = '\n'.join(['let baseline='+str(baseline).lower(),'enum SessionEngine { '+delay+' }',config,location,height,track,fix,gate,harness.replace('PUBLISH',publish).replace('POSITION',position.replace('@MainActor (SkiSession)', '(Adapter)')).replace('EVENTS',events),delivery,checks])
with tempfile.TemporaryDirectory() as tmp:
    swift = Path(tmp)/'main.swift'
    swift.write_bytes(code.encode())
    subprocess.run(['swiftc','-frontend','-parse',str(app)],check=True)
    subprocess.run(['swift','-O','-module-cache-path',tmp,str(swift)],check=True)
