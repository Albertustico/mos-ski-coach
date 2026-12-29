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
    var original:Int, parentRevision:Int?=nil, revisionID:Int=8
    static func read(_ value:Int)->Self? {value==2 ? Self(original:1):nil}
}
enum StoredRun {
    static func summary(_ value:Int,confirmed:Bool?)->Int? {confirmed == nil ? 1:3}
    static func runID(_ value:Int)->Int? {value==0 ? nil:1}
    static func summary(_ value:Int)->Summary? {value==0 ? nil:value==1 ? Summary(turnCount:10,topSpeed:31,distance:700,descent:80):Summary()}
    static func mended(track:Int,from:Int)->Int? {nil}
    static func mended(_ here:Int,from:Int)->Int? {nil}
    static func completed(_ here:Int,from:Summary,sameID:Bool)->Int? {here==1 || here==2 ? 3:nil}
}
struct Mark {let id:Int?=1}
public final class Run {
    var phoneParent:Int?=nil
    var summaryData=1, trackData=80,turnCount=10,topSpeed=31,distance=700,descent=80
    var turns=[1,2],mark=Mark()
    var summary:Summary {StoredRun.summary(summaryData)!}
    var phoneRevision:PhoneRevision? {PhoneRevision.read(summaryData)}
}
struct TransferRun {var summary=2,track=80,turns=[1,2],mark=Mark()}
struct CompletedRuns { static let shared=CompletedRuns();func add(){} }
enum Fault:Error {case full}
final class TestStore {
    var isTemporary=false, full=false, journalFull=false, journal=1
    func stagePhoneChange(_ r:Run,after:Int)throws->()->Void {
        if journalFull {throw Fault.full}
        let old=journal
        journal=after
        return {self.journal=old}
    }
    var context:TestStore {self}
    func save() throws {if full {throw Fault.full}}
    func add(_ a:[Int],to r:Run) {}
"""+(src/"Transfer.swift").read_text(encoding="utf-8").split("    /// Keep a full source")[0].split("    func validPhoneChange(")[-1].join(["    func validPhoneChange(",""])+models[models.index('    @discardableResult public func setConfirmed('):models.index('    /// Closes the session.')]+transfer[transfer.index('    private func complete('):transfer.index('    private func add(_ turns:')]+"""
    func test() {
        let r=Run()
        let added=try! complete(r,from:TransferRun(),{})
        print("Duplicate changed local decision",added,r.summaryData)
        if baseline {return}
        precondition(!added && r.summaryData==1)
        full=true
        precondition(!revisePhone(r,from:1,to:2))
        precondition(r.summaryData==1 && r.distance==700 && r.topSpeed==31 && r.turnCount==10 && r.descent==80)
        precondition(journal==1)
        full=false
        journalFull=true
        precondition(!revisePhone(r,from:1,to:2) && journal==1 && r.summaryData==1)
        journalFull=false
        r.phoneParent=3
        precondition(!revisePhone(r,from:1,to:2))
        r.phoneParent=nil
        precondition(revisePhone(r,from:1,to:2))
        precondition(!revisePhone(r,from:1,to:2))
        precondition(r.distance==40 && r.topSpeed==9 && r.turnCount==4 && r.descent==12)
        precondition(!revisePhone(r,from:2,to:0))
        precondition(revisePhone(r,from:2,to:1))
        precondition(r.trackData==80 && r.turns==[1,2] && r.summaryData==1 && r.distance==700)
        isTemporary=true
        precondition(!revisePhone(r,from:1,to:2))
        precondition(journal==1)
        isTemporary=false
        precondition(setConfirmed(true,for:r) && r.summaryData==3)
        print("Confirmed after undo",r.summaryData,"journal",journal)
        precondition(journal==3,"stale journal would reset confirmation at recovery")
        full=true
        precondition(!setConfirmed(nil,for:r) && journal==3 && r.summaryData==3)
        full=false
        journalFull=true
        precondition(!setConfirmed(nil,for:r) && journal==3 && r.summaryData==3)
        journalFull=false
        precondition(setConfirmed(nil,for:r) && journal==1 && r.summaryData==1)
        precondition(revisePhone(r,from:1,to:2))
        let changed=try! complete(r,from:TransferRun(summary:1,turns:[4]),{})
        precondition(!changed && r.summaryData==2 && !setConfirmed(true,for:r))
        print("PASS 21 revision transaction checks")
    }
}
TestStore().test()
"""
with tempfile.TemporaryDirectory() as d:
    p=Path(d)/'main.swift'
    p.write_text("let baseline="+str(before).lower()+"\n"+code,encoding="utf-8")
    subprocess.run(['swift','-O','-module-cache-path',d,str(p)],check=True)
