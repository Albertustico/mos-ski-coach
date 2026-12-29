"""Host-only type check of the pure Swift sources in one throwaway module.
No SwiftPM build or downloads. Apple-only #if branches remain native checks."""
import subprocess, tempfile
from pathlib import Path
src = Path(__file__).resolve().parents[1] / 'ios/Packages/MosKit/Sources'
with tempfile.TemporaryDirectory() as d:
    files = []
    for module in ('MosFusion','MosMapCore','MosCoachCore'):
        for original in sorted((src/module).glob('*.swift')):
            f = Path(d)/original.name
            assert not f.exists(), f
            body = original.read_text(encoding="utf-8")
            if original.name=='RunJournal.swift':
                # Windows Swift has no Apple SQLite module. Use the real Row declaration for RawPack.
                decl = body[body.index('public final class RunJournal'):body.index('    public struct Entry:')]
                body += '\n#if !canImport(SQLite3)\nimport Foundation\n' + decl + '\n}\n#endif\n'
            for dep in ('MosFusion','MosMapCore'):
                body = body.replace('import '+dep+'\n','')
            f.write_bytes(body.encode())
            files.append(str(f))
    from phone_store_types import fixture
    f=Path(d)/'StorageFixture.swift'
    f.write_bytes(fixture(src).encode())
    files.append(str(f))
    job = subprocess.run(['swiftc','-typecheck','-whole-module-optimization','-swift-version','5','-module-cache-path',d,*files])
    if job.returncode: raise SystemExit(job.returncode)
    print(f'PASS Swift frontend typecheck ({len(files)} files including storage fixture)')
