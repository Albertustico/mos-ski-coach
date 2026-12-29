"""Swift host. Exercise the real save and rollback method with a failing persistence double."""
from pathlib import Path
import tempfile, subprocess, sys
root=Path(__file__).resolve().parents[1]
src=root/'ios/Packages/MosKit/Sources/MosStore'
models=(src/'Models.swift').read_text(encoding="utf-8")
transfer=(src/'Transfer.swift').read_text(encoding="utf-8")
before='--before' in sys.argv
if before:
    transfer=subprocess.check_output(['git','show','3c4a6e3:'+ (src/'Transfer.swift').relative_to(root).as_posix()],cwd=root).decode()
code="""
public typealias Data=Int
struct Summary {
    var phone:Int?=1
    var turnCount=4,topSpeed=9,distance=40,descent=12
}
struct PhoneRevision {
    var original:Int
    static func read(_ value:Int)->Self? {value==2 ? Self(original:1):nil}
}
enum StoredRun {
    static func summary(_ value:Int)->Summary? {value==0 ? nil:value==1 ? Summary(turnCount:10,topSpeed:31,distance:700,descent:80):Summary()}
    static func mended(track:Int,from:Int)->Int? {nil}
    static func mended(_ here:Int,from:Int)->Int? {nil}
    static func completed(_ here:Int,from:Summary,sameID:Bool)->Int? {here==1 ? 3:nil}
}
struct Mark {let id:Int?=1}
public final class Run {
    var summaryData=1, trackData=80,turnCount=10,topSpeed=31,distance=700,descent=80
    var turns=[1,2],mark=Mark()
    var summary:Summary {StoredRun.summary(summaryData)!}
    var phoneRevision:PhoneRevision? {PhoneRevision.read(summaryData)}
}
struct TransferRun {var summary=2,track=80,turns=[1,2],mark=Mark()}
struct CompletedRuns { static let shared=CompletedRuns();func add(){} }
enum Fault:Error {case full}
final class TestStore {
    var isTemporary=false, full=false
    var context:TestStore {self}
    func save() throws {if full {throw Fault.full}}
    func add(_ a:[Int],to r:Run) {}
"""+models[models.index('    public func revisePhone('):models.index('    /// Closes the session.')]+transfer[transfer.index('    private func complete('):transfer.index('    private func add(_ turns:')]+"""
    func test() {
        let r=Run()
        let added=try! complete(r,from:TransferRun(),{})
        print("Duplicate changed local decision",added,r.summaryData)
        if baseline {return}
        precondition(!added && r.summaryData==1)
        full=true
        precondition(!revisePhone(r,from:1,to:2))
        precondition(r.summaryData==1 && r.distance==700 && r.topSpeed==31 && r.turnCount==10 && r.descent==80)
        full=false
        precondition(revisePhone(r,from:1,to:2))
        precondition(!revisePhone(r,from:1,to:2))
        precondition(r.distance==40 && r.topSpeed==9 && r.turnCount==4 && r.descent==12)
        precondition(!revisePhone(r,from:2,to:0))
        precondition(revisePhone(r,from:2,to:1))
        precondition(r.trackData==80 && r.turns==[1,2] && r.summaryData==1 && r.distance==700)
        isTemporary=true
        precondition(!revisePhone(r,from:1,to:2))
        print("PASS 10 revision transaction checks")
    }
}
TestStore().test()
"""
with tempfile.TemporaryDirectory() as d:
    p=Path(d)/'main.swift'
    p.write_text("let baseline="+str(before).lower()+"\n"+code,encoding="utf-8")
    subprocess.run(['swift','-O','-module-cache-path',d,str(p)],check=True)
