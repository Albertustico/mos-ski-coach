"""Host-only replay checks on the actual Swift sources. No project build."""
from pathlib import Path
import subprocess as sp
import tempfile
import sys
import re
import gzip, json, struct

root = Path(__file__).resolve().parents[1]
src = Path("ios/Packages/MosKit/Sources")
baseline = "--before" in sys.argv

def read(path):
    if baseline:
        return sp.check_output(["git", "show", "372e0c6:" + path.as_posix()],cwd=root).decode()
    return (root/path).read_text(encoding="utf-8")

def swift(folder, name):
    return read(src/folder/(name+".swift")).replace("import Foundation","").replace("import MosFusion","")

def block(text,start,end):
    return text[text.index(start):text.index(end,text.index(start))]

def fusion(name):
    return swift("MosFusion",name)

# Windows swift -O JIT: math from ucrt. Type shims for fields not accessed here.
code = """
#if os(Windows)
import ucrt
#else
import Foundation
#endif
public struct BootPoses: Codable, Equatable, Sendable {}
public struct FusionConfig {
""" + next(line for line in fusion("Config").splitlines() if "var speedAge =" in line) + """
}
"""
code += block(fusion("SessionEngine"), "public struct TrackPoint:", "public struct FinishedRun:")
code += "public extension TrackPoint {\n" + block(fusion("TrackPoint+Known"), "    func edges(", "public extension TurnMetrics")
code += block(fusion("GPSLink"), "public enum GPSLink", "    static func metres(_ a: LocationFix") + "}\n"
code += block(fusion("Math"), "public struct Vec3:", "/// Row-major")
code += block(fusion("Math"), "public func clamp", "public func mean")
code += block(swift("MosMapCore","RunViews"),"public enum ReplayCursor","    /// The moment on screen") + "}\n"
for name in ["TrackReplay","GrowingTrack","DayTrack","TrackProjection"]:
    code += swift("MosMapCore",name) + "\n"
code += r"""
func sample(_ t: Double, _ at: Double? = nil, unknown: Bool = false) -> TrackPoint {
    TrackPoint(t:t, lat:unknown ? 0 : 47 + t/111195, lon:unknown ? 0 : 12, speed:1, alt:900,
               edgeLeft:0, edgeRight:0, g:0, fixTime:at ?? t, accuracy:3)
}
let day = DayTrack.join([.init(start:100, points:[sample(0),sample(1)]),
                         .init(start:102, points:[sample(0,-2),sample(1)])])
let rows = [sample(0),sample(1),sample(2,unknown:true),sample(3),sample(4)]
let replay = TrackReplay(rows)
var line = GrowingTrack()
_ = line.update(Array(rows.prefix(3)))
_ = line.update(rows)
let stale = TrackProjection([sample(0),sample(6,0)])
let actual = [TrackReplay(day).steps().count, replay.steps().count, line.open.count,
              replay.position(at:2)==nil ? 0:1, stale.nearest(x:0,y:0,azimuth:0,elevation:0,within:20,current:1) ?? -1]
print("day, replay, incremental steps, fake position, stale tap row",actual)
"""
if baseline:
    code += "precondition(actual == [3,3,3,1,1])\n"
else:
    code += "precondition(actual == [2,2,2,0,0])\n"

if not baseline:
    code += r"""
let phoneTap = TrackReplay([sample(0),sample(0.5,0),sample(20)])
precondition(phoneTap.phoneTapDistance(lat:47,lon:12,within:1)==0)
precondition(phoneTap.phoneTapDistance(lat:47+10/111195,lon:12,within:3)==nil)
var coarse = sample(0); coarse.accuracy=31
precondition(TrackReplay([coarse]).phoneTapDistance(lat:47,lon:12,within:1)==nil)
coarse.accuracy=4; coarse.fixTime=nil
precondition(TrackReplay([coarse]).phoneTapDistance(lat:47,lon:12,within:1)==nil)
print("PASS phone taps 4")
"""
gpx = swift("MosMapCore","GPXImport")
code += "public struct ImportedTrack {\n"+block(gpx,"    public struct Point:", "    public var id:")
if baseline:
    code += "}\n"
else:
    code += "let name:String, segments:[[Point]]\n"+block(gpx,"    public var validForImport:","public enum GPXImport")
    code += "enum GPXImport {\n"+next(line for line in gpx.splitlines() if "static let mostPoints =" in line)+"\n}\n"
    code += """
let good = ImportedTrack.Point(lat:47,lon:12)
precondition(ImportedTrack(name:"day",segments:[[good,good]]).validForImport)
for point in [ImportedTrack.Point(lat:91,lon:1), .init(lat:0,lon:0), .init(lat:1,lon:.nan), .init(lat:1,lon:181)] {
    precondition(!ImportedTrack(name:"day",segments:[[point,good]]).validForImport)
}
precondition(!ImportedTrack(name:"day",segments:[[good]]).validForImport)
precondition(!ImportedTrack(name:"day",segments:[]).validForImport)
print("GPX validation PASS")
"""
    code += "enum Role {\n"+block(swift("MosMapCore","PMTilesFile"),"    static func fits(","    public init(contentsOf url:")+"}\n"
    roles = {"ski_at.pmtiles":"ski_alps.pmtiles","contours_skiwelt.pmtiles":"contours_at.pmtiles","skiwelt_base.pmtiles":"at_base.pmtiles"}
    for path, alias in roles.items():
        with (root/"ios/Mos/Resources/Maps"/path).open("rb") as f:
            header = f.read(127)
            start, size = struct.unpack_from("<QQ",header,24)
            f.seek(start)
            raw = f.read(size)
        meta = json.loads(gzip.decompress(raw) if header[97]==2 else raw)
        layers = json.dumps([layer["id"] for layer in meta["vector_layers"]])
        for role in [*roles,*roles.values()]:
            comparison = "true" if role in (path,alias) else "false"
            code += f'precondition(Role.fits("{role}", Set({layers})) == {comparison})\n'
    code += 'print("PASS PMTiles 18 role checks on bundled metadata")\n'

code += swift("MosMapCore","SkiedLines")
# Foundation is unavailable to this host JIT. Exercise the exact pack lookup
# with a directory shim, not physical file IO. Native XCTest covers real files.
pack = swift("MosMapCore","MapPack")
code += """
public struct URL {
    enum Key {case isRegularFileKey,fileSizeKey}
    let files:[String:Int]
    var lastPathComponent:String {files["legacy"] != nil ? "old-ABC" : "v1_current-ABC"}
    var path=""
    func appendingPathComponent(_ key:String)->Self {Self(files:files,path:key)}
    func resourceValues(forKeys: [Key]) throws -> (isRegularFile:Bool?,fileSize:Int?) {(files[path] != nil, files[path])}
}
struct FileManager {
    static let `default`=FileManager()
    func fileExists(atPath:String)->Bool {atPath=="ski_index_at.json"}
}
enum Pack {
    static func activeFolder(_ maps:URL)->URL? {maps}
""" + next(line for line in pack.splitlines() if "static let names:" in line)+"\n"
if not baseline:
    # Feed the exact size-selection policy decoded test manifests.
    code += """
    struct Data {
        var url:URL
        init(contentsOf url:URL) throws {self.url=url}
    }
    struct File {let name:String, size:Int}
    struct Manifest {let files:[File]}
    enum Failure:Error {case missing}
    static let manifest = "alto_pack.json"
    static func read(_ data:Data)throws->Manifest {
        guard data.url.files["missingManifest"]==nil else {throw Failure.missing}
        return Manifest(files:full.map{File(name:$0.key,size:$0.value)})
    }
""" + block(pack,"    private static let installedPrefix", "    /// A file of the active pack")
code += block(pack,"    public static func file(","    /// Back to the maps") + "}\n"
code += """
let full = ["ski_lines_at.json":10, "ski_at.pmtiles":42,"ski_index_at.json":4]
var gone = full, empty = full, short = full, lost = full, legacy = full
gone["ski_at.pmtiles"]=nil
empty["ski_at.pmtiles"]=0
short["ski_at.pmtiles"]=1
lost["missingManifest"]=1
legacy["legacy"]=1
legacy["missingManifest"]=1
let visible = [full,gone,empty,short,lost,legacy].map { Pack.file("ski_index_at.json",in:URL(files:$0)) != nil }
print("offline index shown with full, missing, empty, shortened, lost manifest, legacy",visible)
"""
code += "precondition(visible == [true,true,true,true,true,true])\n" if baseline else "precondition(visible == [true,false,false,false,false,true])\n"
download = swift("MosMap", "MapDownloader")
code += """
final class Downloader {
    enum State:Equatable {case idle,done,loading}
    static var missing = ["at_base.pmtiles"]
    var version=0
    var state=State.idle
""" + block(download,"    public func refreshImported()","    @ObservationIgnored private let baseURL") + """
}
let map = Downloader()
map.refreshImported()
precondition(map.state == .idle)
Downloader.missing = []
map.refreshImported()
print("local map pair visible immediately",map.state == .done)
""" + ("precondition(map.state == .idle)\n" if baseline else "precondition(map.state == .done)\n")
code += """
map.state = .loading
map.refreshImported()
precondition(map.state == .loading && map.version==3)
"""

# Execute XCTest method bodies via preconditions on the host. The iOS test target
# keeps the native assertions. Any new unsupported XCTest assertion fails compilation.
if not baseline:
    tests = src.parent/"Tests"/"MosCoachCoreTests"
    code += """
class XCTestCase {}
func XCTFail(_ message:String) { fatalError(message) }
func XCTAssertEqual<T:Equatable>(_ a:T,_ b:T,_ m:String="") {precondition(a==b,m)}
func XCTAssertEqual(_ a:Double,_ b:Double,accuracy:Double,_ m:String="") {precondition(abs(a-b)<=accuracy,m)}
func XCTAssertTrue(_ a:Bool,_ m:String=""){ precondition(a,m) }
func XCTAssertFalse(_ a:Bool,_ m:String=""){ precondition(!a,m) }
func XCTAssertNil<T>(_ a:T?,_ m:String=""){ precondition(a==nil,m) }
func XCTAssertNotNil<T>(_ a:T?,_ m:String=""){ precondition(a != nil,m) }
func XCTUnwrap<T>(_ a:T?) throws ->T { a! }
"""
    for name,op in [("LessThan","<"),("LessThanOrEqual","<="),("GreaterThan",">"),("GreaterThanOrEqual",">=")]:
        code += 'func XCTAssert'+name+'<T:Comparable>(_ a:T,_ b:T,_ m:String=""){precondition(a'+op+'b,m)}\n'
    code += block(read(tests/"RunDigestTests.swift"),"struct SplitMix:", "\n}")+"\n}\n"
    for name in ["PhoneMapGapTests","TrackReplayTests","TrackProjectionTests","GrowingTrackTests"]:
        body = read(tests/(name+".swift"))
        code += body[body.index("final class "):]+"\n"
        methods = re.findall(r"func (test\w+)\(\)( throws)?",body)
        for method, throwing in methods:
            code += ("try " if throwing else "") + name+"()."+method+"()\n"
        code += 'print("PASS '+name+' '+str(len(methods))+'")\n'

with tempfile.TemporaryDirectory() as work:
    f = Path(work)/"main.swift"
    f.write_bytes(code.encode())
    sp.run(["swift","-O","-module-cache-path",work,str(f)],check=True)
