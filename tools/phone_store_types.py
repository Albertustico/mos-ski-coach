"""Only for Windows -typecheck. No real data, SwiftData runtime or Apple framework."""
def fixture(src):
    import re
    def load(name): return (src/(name+'.swift')).read_text(encoding="utf-8")
    def span(s,a,b):
        i=s.index(a)
        return s[i:s.index(b,i)]
    data=load("MosCoachCore/DataTransfer")
    transfer=load("MosStore/Transfer")
    models=load("MosStore/Models")
    journal=load("MosCoachCore/RunJournal")
    result="""import Foundation
#if !canImport(SQLite3)
""" + span(data,'public struct TransferRun:', '/// Runs of a transfer') + span(data,'extension StoredRun {','/// Everything that can be taken') + """
let SQLITE_DONE:Int32 = 101
typealias sqlite3_destructor_type = @convention(c) (UnsafeMutableRawPointer?) -> Void
func sqlite3_column_text(_ s:OpaquePointer,_ i:Int32)->UnsafePointer<UInt8>?{nil}
func sqlite3_column_blob(_ s:OpaquePointer,_ i:Int32)->UnsafeRawPointer?{nil}
func sqlite3_column_bytes(_ s:OpaquePointer,_ i:Int32)->Int32{0}
func sqlite3_finalize(_ s:OpaquePointer?){}
func sqlite3_prepare_v2(_ d:OpaquePointer?,_ sql:String,_ n:Int32,_ s:inout OpaquePointer?,_ tail:UnsafeRawPointer?)->Int32{0}
func sqlite3_bind_blob(_ s:OpaquePointer?,_ i:Int32,_ p:UnsafeRawPointer?,_ n:Int32,_ f:sqlite3_destructor_type)->Int32{0}
func sqlite3_step(_ s:OpaquePointer?)->Int32{0}
extension RunJournal {
    var db:OpaquePointer? {nil}
    var isCopy:Bool {false}
    var encoder:PropertyListEncoder {PropertyListEncoder()}
    func deletedRuns() throws ->[RunMark]{[]}
    func check(_ code:Int32,_ expected:Int32=0)throws{}
    func query(_ q:String,_ row:(OpaquePointer)throws->Void)throws{}
    func sql(_ q:String)throws{}
""" + span(journal, '    public func timelineIDs()', '    // MARK: writing')+"""
}
#endif
struct FetchDescriptor<T>{}
final class TestContext {
    let hasChanges=false
    func save()throws{}
    func rollback(){}
    func insert<T>(_ a:T){}
    func delete<T>(_ a:T){}
    func fetch<T>(_ f:FetchDescriptor<T>)throws->[T]{[]}
}
"""
    result+=re.sub(r'@(?:Model|Relationship\(.*?\)|Attribute\(.*?\)) *','',span(models,'public final class Session {','    public var shownStart:'))
    result+='public var mark: RunMark {RunMark(summaryData,start:start,end:end)}\n}\n'
    result+=span(models,'public final class TurnRecord {','extension Run {')
    result+="""
@MainActor public final class MosStore {
    let context=TestContext()
    var isTemporary=false, isRebuilt=false,timelineNeedsRecovery=false
    func sessions()throws->[Session]{[]}
"""
    result+=span(models,'    @discardableResult public func setConfirmed(', '    /// Closes the session.')
    result+=span(transfer,'    nonisolated private static func transferred(', '    public func missing(')
    result+=transfer[transfer.index("    private func add(_ turns:"):transfer.rindex('#endif')]
    return result
