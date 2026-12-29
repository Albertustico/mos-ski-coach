"""Offline Swift interpreter. No app build. Use --base to reproduce PR42 observations."""
from pathlib import Path
import subprocess as sp
import tempfile
import sys

here = Path(__file__).resolve().parent
repo = here.parents[1]
src = repo / 'ios/Packages/MosKit/Sources/MosFusion'
base = '--base' in sys.argv
def read(p):
    if base:
        return sp.check_output(['git', 'show', '372e0c6:'+p.relative_to(repo).as_posix()],cwd=repo).decode()
    return p.read_text(encoding='utf-8')

if '--old-lifts' in sys.argv and ('--old-fallback' in sys.argv or '--coach' in sys.argv or base):
    raise SystemExit('Run --old-lifts separately to reproduce 4c26aa3.')
pieces=['public typealias UUID = String'] if sys.platform=='win32' else []
for p in sorted(src.glob('*.swift')):
    if p.stem in ('TrackCodec','MountRecord'):
        continue  # no file, backup or calibration persistence in this test
    text=read(p)
    if '--old-lifts' in sys.argv and p.name in ('SessionEngine.swift','PhoneMotion.swift'):
        text=sp.check_output(['git','show','4c26aa3:'+p.relative_to(repo).as_posix()],cwd=repo).decode()
    if '--old-fallback' in sys.argv and p.name=='SessionEngine.swift':
        text=sp.check_output(['git','show','3c4a6e3:'+p.relative_to(repo).as_posix()],cwd=repo).decode()
    if p.name=='Slope.swift':
        # The Windows interpreter cannot link Foundation JSON decoding.
        # Supply arrays directly; keep the actual map index and matching code.
        text=text[:text.index('    public init(json: Data)')]+'    init(file f: File) {\n'+text[text.index('        runs = f.runs.compactMap'):]
    if sys.platform=='win32':
        text=text.replace('import Foundation','import ucrt')
    pieces.append(text)
pieces.append('let baseline = '+str(base).lower())
# Reuse two existing deterministic trajectories, not their XCTest runner.
tests=repo/'ios/Packages/MosKit/Tests'
phone=read(tests/'MosCoachCoreTests/PhoneTests.swift')
height=read(tests/'MosFusionTests/HeightSourceTests.swift')
pieces.append('struct Existing {\n'+phone[phone.index('    private struct Phase'):phone.index('    func testDayInAnyPocketPosition')])
pieces.append(height[height.index('    private func day(silent:'):height.index('    func testABarometerThatFailsDuringTheDay')])
window=read(tests/'MosFusionTests/TimeWindowTests.swift')
pieces.append(window[window.index('    private func phone(_ hole:'):window.index('    func testAPhoneTurnDoesNotReachAcrossAHole')])
pieces.append((here/'existing.swift.txt').read_text(encoding='utf-8'))
checks=(here/'checks.swift.txt').read_text(encoding='utf-8')
if not base and 'public func phoneLocationLost()' in read(src/'SessionEngine.swift'):
    checks=checks.replace('// GREYOUT','loss.e.phoneLocationLost()')
pieces.append(checks)
if '--old-lifts' in sys.argv:
    pieces.append(read(here/'lift_before.swift.txt'))
elif '--lifts' in sys.argv and '--coach' not in sys.argv:
    pieces.append('func liftCheck()'+read(here/'fallback.swift.txt').split('func liftCheck()')[1])
if '--coach' in sys.argv:
    if base: raise SystemExit('Coach is new in the Phone Edition')
    for name in ('RideSafety','LiveMoment','PhonePractice'):
        swift=read(src.parent/'MosCoachCore'/(name+'.swift')).replace('import MosFusion','')
        if name=='RideSafety': swift=swift.split('/// What one live state')[0]
        pieces.append(swift)
    pieces.append(read(here/'coach.swift.txt'))
    cursor = read(src.parent/'MosMapCore/RunViews.swift')
    pieces.append(cursor[cursor.index('public enum ReplayCursor'):cursor.index('    /// The moment on screen')]+'}')
    replay = read(src.parent/'MosMapCore/TrackReplay.swift')
    revision = read(src.parent/'MosCoachCore/PhoneRevision.swift').split('public struct PhoneRevision:')[0]
    for part in (replay, revision):
        pieces.append(part.replace('import Foundation','').replace('import MosFusion','').replace('import MosMapCore',''))
    pieces.append(read(here/'timeline.swift.txt'))
    pieces.append('let oldFallback = '+str('--old-fallback' in sys.argv).lower())
    fallback = read(here/'fallback.swift.txt')
    pieces.append(fallback.split('func liftCheck()')[0] if '--old-fallback' in sys.argv else fallback)
    app = read(repo/'ios/Mos/App/AppModel.swift')
    method = app[app.index('    private func phoneTurn('):app.index('    /// Summary after STOP')]
    pieces.append(read(here/'route.swift.txt').replace('// APP_METHOD', method.replace('MosClock.now','self.now')))
with tempfile.TemporaryDirectory() as d:
    script=Path(d)/'main.swift'
    script.write_bytes('\n'.join(pieces).encode())
    # Only for the local synthetic fixture. Windows JIT does not expose
    # __security_cookie. No project settings, external inputs or app builds.
    extra=['-Xfrontend','-disable-stack-protector'] if sys.platform=='win32' else []
    run=sp.run(['swift','-O',*extra,'-module-cache-path',d,str(script)],stderr=sp.PIPE)
    if run.returncode:
        print('Swift status',run.returncode)
        print(run.stderr.decode(errors='replace')[:1900],file=sys.stderr)
        raise SystemExit(1)
