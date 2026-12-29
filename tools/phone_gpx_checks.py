"""GPX host regression, synthetic inputs to actual RunExport.data and TrackReplay (no app build)."""
from pathlib import Path
import subprocess as sp
import tempfile
import sys
import xml.etree.ElementTree as ET

root = Path(__file__).resolve().parents[1]
src = Path("ios/Packages/MosKit/Sources")
before = "--before" in sys.argv

def read(name):
    p = src / (name + ".swift")
    if before:
        return sp.check_output(["git", "show", "3c4a6e3:"+p.as_posix()],cwd=root).decode()
    return (root/p).read_text(encoding="utf-8")

def part(name, start, end):
    s = read(name)
    return s[s.index(start):s.index(end, s.index(start))]

code = """import Foundation
public struct BootPoses: Codable, Equatable, Sendable {}
public struct FusionConfig {
""" + next(l for l in read("MosFusion/Config").splitlines() if "var speedAge =" in l) + "\n}\n"
code += part("MosFusion/SessionEngine", "public struct TrackPoint:", "public struct FinishedRun:")
code += "public extension TrackPoint {\n" + part("MosFusion/TrackPoint+Known", "    func edges(", "public extension TurnMetrics")
code += part("MosFusion/GPSLink", "public enum GPSLink", "    static func metres(_ a: LocationFix") + "}\n"
code += part("MosMapCore/RunViews", "public enum ReplayCursor", "    /// The moment on screen") + "}\n"
code += part("MosFusion/Math", "public func clamp", "public func mean")
code += read("MosMapCore/TrackReplay").replace("import MosFusion","")
export = "MosCoachCore/RunExport"
code += "\nextension TrackPoint {\n" + next(l for l in read(export).splitlines() if "var knownAltitude:" in l) + "\n}\n"
# Unused summary fields, SwiftData and other export formats are outside this fixture.
code += """
struct Summary { var start = 0.0; var status = "counted" }
struct JoinedRun {
    let from:Double, status:String
    init(_ s: Summary) { from=s.start; status=s.status }
}
struct RunExport {
    var start=Date(timeIntervalSince1970:0), summary=Summary()
    var track:[TrackPoint], joinedRuns:[JoinedRun]?
"""
code += part(export, "    public func data(", '        case "csv":')
code += """
        default: fatalError()
        }
    }
}
func p(_ t:Double,_ f:Double, _ missing:Bool=false) -> TrackPoint {
    TrackPoint(t:t, lat:missing ? 0:47 + f/111195, lon:missing ? 0:12, speed:1, alt:0,
               edgeLeft:0, edgeRight:0, g:0, fixTime:f, accuracy:3)
}
func emit(_ rows:[TrackPoint], join:Double?=nil) throws {
    let runs = join.map { [JoinedRun(Summary()),JoinedRun(Summary(start:$0))] }
    let export = RunExport(track:rows,joinedRuns:runs)
    let data = try export.data("gpx")
    precondition(export.track == rows)
    print(data.base64EncodedString())
}
let normal = [p(0.1,0),p(0.2,0),p(1.1,1),p(1.8,1)]
try emit(normal)
try emit(normal+[p(21.3,21),p(22.5,22)])
try emit(normal+[p(1.9,1.9,true),p(2.1,2)])
try emit([p(0,0,true)])
try emit(normal+[p(2.1,2),p(3.1,3)],join:2)
try emit(normal+[p(2.1,2),p(3.1,3)])
"""
# Windows JIT does not expose Foundation. Keep numeric seconds and raw XML there.
if sys.platform=="win32":
    code = code.replace("import Foundation","import ucrt").replace("Date(timeIntervalSince1970:0)","0.0")
    code = code[:code.index("        let dates =")] + '        func date(_ t:Double) -> String { String(start + (t-summary.start)) }\n' + code[code.index("        switch format {"):]
    code = code.replace(" -> Data {"," -> String {").replace("return Data(","return (").replace("</gpx>\".utf8)","</gpx>\")")
    code = code.replace('String(format: "%.9f", v)',"s").replace("data.base64EncodedString()","data")
    code = code.replace('joined(separator:"\\n")','joined(separator:"")')
with tempfile.TemporaryDirectory() as work:
    f=Path(work)/"main.swift"
    f.write_bytes(code.encode())
    output=sp.check_output(["swift","-O","-module-cache-path",work,str(f)])
from base64 import b64decode
from datetime import datetime
def segments(row):
    doc=ET.fromstring(row if sys.platform=='win32' else b64decode(row))
    return [[(float(t.text) if sys.platform=='win32' else datetime.fromisoformat(t.text).timestamp()) for t in s.findall("{*}trkpt/{*}time")]
            for s in doc.findall(".//{*}trkseg")]
actual=list(map(segments,output.splitlines()))
expected=[[[0,1]],[[0,1],[21,22]],[[0,1],[2]],[],[[0,1],[2,3]],[[0,1,2,3]]]
assert len(actual)==len(expected)
for i,(seen,want) in enumerate(zip(actual,expected)):
    print(i+1,seen,"PASS" if seen==want else "FAIL")
if before:
    expected[4]=[[0,1,2,3]]
assert actual==expected
