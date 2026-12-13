"""Run with python3 native/test_r41.py. SQL contract only, no iOS runtime."""
from pathlib import Path
import sqlite3
import tempfile
import re

src = (Path(__file__).parent / 'MemoryWalk/LocationRecorder.swift').read_text()
schema = re.search(r'let bootstrap = "(.*)"', src)[1]
upgrade, invalid = [src.split('let '+key+' = """')[1].split('"""')[0] for key in ('upgrade','invalidMarkers')]
insert = re.search(r'"(INSERT INTO photo_markers[^"]+)"',src)[1]

def migrate(db, fail=False):
    if db.execute('pragma user_version').fetchone()[0] == 1:
        return
    db.execute('BEGIN IMMEDIATE')
    try:
        for part in upgrade.split(';'):
            if part.strip():
                db.execute(part)
        assert db.execute(invalid).fetchone() == (0,)
        if fail:
            raise RuntimeError('injected')
        db.execute('COMMIT')
    except Exception:
        db.execute('ROLLBACK')
        raise

with tempfile.TemporaryDirectory() as d:
    db = sqlite3.connect(d+'/test.db', isolation_level=None)
    db.executescript('PRAGMA journal_mode=WAL;'+schema)
    db.executescript("""
    INSERT INTO trips VALUES ('a',1,NULL),('b',0,1);
    INSERT INTO fixes VALUES ('a',2,25,121,5,0),('a',29,25,121,4,1);
    INSERT INTO photo_markers VALUES ('1','a','pin:1',2,25,121,'manual'),
      ('2','a','pin:2',2,25,121,'manual_pin'),('3','b','image',1,NULL,NULL,'unknown');
    """)
    backup = d+'/old.db'
    db.execute('VACUUM INTO ?', (backup,))
    db.execute('ATTACH DATABASE ? AS prior',(backup,))
    try:
        migrate(db, True)
    except RuntimeError:
        pass
    assert db.execute('pragma main.user_version').fetchone()==(0,)
    assert len(db.execute('pragma main.table_info(photo_markers)').fetchall())==7
    migrate(db)
    for table in ('trips','fixes','photo_markers'):
        cols = ','.join(row[1] for row in db.execute(f'pragma prior.table_info({table})'))
        a,b = [f'SELECT {cols} FROM {name}.{table}' for name in ('main','prior')]
        assert db.execute(a).fetchall()==db.execute(b).fetchall()
        assert db.execute(f'SELECT EXISTS({a} EXCEPT {b})').fetchone()==(0,)
    assert db.execute('select kind from photo_markers order by id').fetchall()==[('PIN',),('PIN',),('PHOTO',)]
    db.execute('DETACH DATABASE prior')
    for k,key in [('VIDEO','clip'),('PIN','pin:4'),('PHOTO','pic')]:
        db.execute(insert,(key,'a',key,2,25,121,'manual',k,'a'))
    migrate(db)
    assert db.execute('select count(*) from photo_markers').fetchone()==(6,)
    for sql in ["insert into trips values ('c',3,NULL)", "update photo_markers set kind='BAD'", "update photo_markers set asset='pic' where asset='clip'"]:
        try:
            db.execute(sql)
        except sqlite3.IntegrityError:
            continue
        raise AssertionError(sql)
    db.close()
    db = sqlite3.connect(':memory:', isolation_level=None)
    db.executescript(schema)
    migrate(db)
    assert db.execute('pragma user_version').fetchone()==(1,)
    print('PASS SQLite fresh, rollback, backup, row equality, types, reopen guard, constraints')
