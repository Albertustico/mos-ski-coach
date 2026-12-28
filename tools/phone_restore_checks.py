"""Reproduce the 372e0c6 restore failures, then test the working-tree fixes.
Host checks run real source slices. iOS storage and SwiftData tests remain separate.
"""
from pathlib import Path
import subprocess as sp
import tempfile
import sqlite3
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
BASE = '372e0c683ae57ecb3788e20d44e46120ed7e8401'
CORE = Path('ios/Packages/MosKit/Sources/MosCoachCore')
def source(name, fixed):
    path = CORE / (name+'.swift')
    if fixed:
        return (ROOT/path).read_text(encoding='utf-8')
    return sp.check_output(['git', 'show', BASE+':'+path.as_posix()],cwd=ROOT).decode().replace('\r\n','\n')
def cut(s,a,b):
    i=s.index(a)
    return s[i:s.index(b,i)]
def probe(fixed):
    store=source('StoredRun',fixed)
    j=source('RunJournal',fixed)
    t=source('DataTransfer',fixed)
    jv=source('JSONValue',fixed)
    lookup=cut(t,'            var first = true, header = false','        } else {\n            unreadable')
    assert 'return a.made > b.made' in t and 'for url in Self.sorted(urls)' in t
    # Sorting and binary decoders are platform tasks. Inject sorted records just before dispatch.
    s='let fixed='+str(fixed).lower()+'\n'+r"""
typealias Data = Int
enum Kind { case settings,coach,notes,header,end,run,photo,track }
enum BackupFile {
    enum Problem:Error {case damaged,newerVersion}
    static func read(_ items:[(Kind,Int)],_ visit:(Kind,Int)throws->Void)throws {
        for (k,v) in items {try visit(k,v)}
    }
}
enum SettingsTransfer { static func read(_ x:Int)->Int? { x>0 ? x:nil } }
struct Header {static let current=1; var version:Int}
struct TransferRun {}
struct PropertyListDecoder {
    func decode(_ t:Header.Type,from x:Int)throws->Header {Header(version:x)}
    func decode(_ t:TransferRun.Type,from x:Int)throws->TransferRun {TransferRun()}
    func decode(_ t:Entry.Type,from x:Data)throws->Entry {
        if x<0 {throw BackupFile.Problem.damaged}
        return Entry(id:x)
    }
}
struct Transfer {
    var settings:Int?,coach:Int?,notes:Int?,photos=0,tracks=0
    func add(_ r:TransferRun){}
    mutating func look(_ url:[(Kind,Int)])throws {
"""+lookup+r"""
    }
}
var transfer=Transfer()
try transfer.look([(.header,1),(.settings,3),(.settings,4),(.coach,5)])
try transfer.look([(.header,1),(.settings,1),(.coach,2),(.notes,6)])
precondition(transfer.notes==6 && transfer.settings==(fixed ? 4:1) && transfer.coach==(fixed ? 5:2))
print("backup metadata", transfer.settings!,transfer.coach!,transfer.notes!)
do {try transfer.look([(.header,1),(.settings,-1)]);fatalError()} catch {}
"""
    # JSONValue maps invalid floats to null before StoredRun's own repair function.
    s+=cut(jv,'public enum JSONValue:', '    private static let marks').replace('Codable, ','')
    s+=cut(jv,'    public subscript(key:', '    subscript(outer:')+'}\n'
    s+='enum StoredRun {\n'+cut(store,'    private static func repaired','    /// TrackCodec')
    s+=r"""
    static func test() {
        let bad = JSONValue.object(["phone":.object(["rhythm":.null,"manual":.bool(true),"leftSeconds":.double(1.7)])])
        let blank = JSONValue.object([:])
"""
    s+=r"""
        let result = repaired(bad,blank)
        print("phone marker survives invalid optional",result?["phone"] != nil)
        precondition((result?["phone"] != nil)==fixed)
        if fixed {
            precondition(result?["phone"]?["manual"] == .bool(true))
            precondition(result?["phone"]?["leftSeconds"] == .double(1.7))
            precondition(result?["phone"]?["rhythm"] == nil)
            precondition(repaired(.object(["phone":.null]),blank)?["phone"] == nil)
            precondition(repaired(.object([:]),blank)?["phone"] == nil)
        }
    }
}
StoredRun.test()
typealias RunMark = Int
struct Entry {
    var id:Int
    func isAmong(_ deleted:[RunMark])->Bool {deleted.contains(id)}
}
class Journal {
    func payload(_ record:Int64) throws -> Data {Int(record)}
"""
    if fixed:
        s+=cut(j,'    public func rebuilding(','    /// nil if the record is damaged')
        s+=r"""
}
let h=Journal()
let removed=try h.rebuilding(1,excluding:[1])
let kept=try h.rebuilding(2,excluding:[1])
precondition(removed==nil && kept?.id==2)
do { _=try h.rebuilding(-1,excluding:[]); fatalError() } catch {}
print("strict journal retained 2, skipped deleted 1, rejected unreadable")
"""
    else:
        s+=cut(j,'    public func finishedRun(_ record:', '        var gone = [Int64]()').replace('func read<T: Decodable>(_ type: T.Type, _ id: Int64) throws -> T?', 'func read(_ type: Entry.Type, _ id: Int64) throws -> Entry?').replace('catch let e as SQLError where e.isDamage','catch')
        s+='        return e\n    }\n}\nlet missing=try Journal().finishedRun(-1)\nprecondition(missing==nil)\nprint("damaged journal record silently nil")\n'
    with tempfile.TemporaryDirectory() as d:
        path=Path(d)/'main.swift'
        path.write_bytes(s.encode())
        sp.run(['swift','-O','-module-cache-path',d,str(path)],check=True)
        if fixed:
            sql=re.findall(r'query\("(SELECT id,kind FROM log WHERE kind IN .*?)"',j)[0]
            history=re.findall(r'query\("(SELECT 1 FROM log WHERE kind IN .*?)"',j)[0]
            assert 'SQLITE_OPEN_READWRITE, nil' in j
            db=Path(d)/'empty.sqlite'
            try: sqlite3.connect(db.as_uri()+'?mode=ro',uri=True)
            except sqlite3.OperationalError: pass
            else: raise AssertionError('missing journal created')
            with sqlite3.connect(db) as con:
                con.execute('CREATE TABLE log(id INTEGER PRIMARY KEY,kind TEXT,payload BLOB)')
                assert not list(con.execute(history))
                con.executemany('INSERT INTO log(kind) VALUES(?)',[(k,) for k in ('phone','raw','data','run','gone','boots','run','end')])
                assert list(con.execute(history))==[(1,)]
                assert list(con.execute(sql))==[(1,'phone'),(4,'run'),(6,'boots'),(7,'run')]
            con.close()
            print('PASS SQLite read-only missing file + journal enumeration SQL')
if __name__=='__main__':
    if not __debug__: raise SystemExit('assertions required')
    if '--baseline' in sys.argv: probe(False)
    else: probe(True)
