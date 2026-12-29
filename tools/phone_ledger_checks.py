"""Execute the shipping SQL against temporary SQLite copies. No SwiftData/Apple SDK."""
import re
from pathlib import Path
import tempfile, sqlite3, uuid, subprocess, sys
root=Path(__file__).resolve().parents[1]
src=Path("ios/Packages/MosKit/Sources/MosCoachCore/RunJournal.swift")
text=(root/src).read_text(encoding="utf8")
if '--before' in sys.argv:
    old=subprocess.check_output(['git','show','4c26aa3:'+src.as_posix()],cwd=root).decode()
    print('Baseline has timeline storage:', 'phoneTimeline' in old)
    assert 'phoneTimeline' not in old
    sys.exit()
def statement(begin):
    return next(s for s in re.findall(r'"([^"\n]+)"',text) if s.startswith(begin))
create=statement('CREATE TABLE IF NOT EXISTS phoneTimeline')
save=statement('INSERT OR REPLACE INTO phoneTimeline')
keys=statement('SELECT source FROM phoneTimeline')
fetch=statement('SELECT payload FROM phoneTimeline')
uid=str(uuid.uuid4()).upper()
def sql(q): return q.replace(r'\(id.uuidString)',uid)
with tempfile.TemporaryDirectory() as d:
    p=Path(d)/'journal.sqlite'
    c=sqlite3.connect(p)
    c.execute('PRAGMA journal_mode=WAL')
    c.execute("CREATE TABLE log(id INTEGER PRIMARY KEY,kind TEXT,payload BLOB)")
    c.execute("INSERT INTO log VALUES(1,'run',?)",(b'raw-source',))
    c.execute(create)
    c.execute(sql(save),(b'edit-a',))
    c.commit()
    c.execute(sql(save),(b'uncommitted',))
    c.close()
    c=sqlite3.connect(p)
    def read(conn): return conn.execute(sql(fetch)).fetchone()[0]
    assert read(c)==b'edit-a'
    c.execute(sql(save),(b'edit-b',))
    c.commit()
    assert c.execute(keys).fetchall()==[(uid,)]
    assert read(c)==b'edit-b'
    c.execute("PRAGMA max_page_count="+str(c.execute("PRAGMA page_count").fetchone()[0]))
    try:
        c.execute(sql(save),(bytes(524288),))
        raise AssertionError('disk-full fault missing')
    except sqlite3.OperationalError as ex:
        assert ex.sqlite_errorcode==sqlite3.SQLITE_FULL
        c.rollback()
    assert read(c)==b'edit-b'
    export=Path(d)/'copy.sqlite'
    c.execute('VACUUM INTO ?', (str(export),))
    with sqlite3.connect(export) as other:
        assert read(other)==b'edit-b'
        assert other.execute('SELECT payload FROM log').fetchone()[0]==b'raw-source'
    other.close()
    c.close()
    print("PASS SQLite reopen, rollback, unique replacement, SQLITE_FULL, VACUUM INTO, raw intact")
