"""Transactional local reference implementation. Run with python -m src.pipeline."""
import argparse
import csv
from datetime import date
import hashlib
import json
from pathlib import Path
import sqlite3
from .ingestion import read_members, canonical
from .model import TABLES, normalize, parse_date, age_on, stale_on

COLS = ('member_key','member_id','name','country','enrollment','flight','dob','tier','active',
        'agent','state','postcode','individual','feed_date','age','stale_member')
PROFILE_DDL = '''member_key TEXT PRIMARY KEY, member_id TEXT NOT NULL, name TEXT NOT NULL,
country TEXT NOT NULL, enrollment TEXT NOT NULL, flight TEXT, dob TEXT, tier TEXT, active TEXT,
agent TEXT, state TEXT, postcode TEXT, individual TEXT, feed_date TEXT NOT NULL, age INTEGER,
stale_member INTEGER'''


def dump(x): return json.dumps(x,default=str,sort_keys=True,ensure_ascii=False)


def digest(x): return hashlib.sha256(dump(x).encode()).hexdigest()


def initialize(db):
    db.executescript('''CREATE TABLE IF NOT EXISTS raw_members (
      raw_id TEXT PRIMARY KEY, source TEXT, source_file TEXT, row_number INTEGER, feed_date TEXT, payload TEXT);
    CREATE TABLE IF NOT EXISTS staging_members (
      raw_id TEXT PRIMARY KEY, member_key TEXT, feed_date TEXT, payload TEXT, fingerprint TEXT, age INTEGER, stale_member INTEGER);
    CREATE TABLE IF NOT EXISTS quality_issues (
      raw_id TEXT, severity TEXT, issue TEXT, PRIMARY KEY(raw_id,severity,issue));
    CREATE TABLE IF NOT EXISTS raw_redemptions (raw_id TEXT PRIMARY KEY,payload TEXT);
    CREATE TABLE IF NOT EXISTS redemptions (member_key TEXT,txn_id TEXT,txn_date TEXT,partner TEXT,
      miles_redeemed INTEGER,status TEXT,feed_date TEXT,PRIMARY KEY(member_key,txn_id));
    CREATE TABLE IF NOT EXISTS redemption_versions (raw_id TEXT,member_key TEXT,txn_id TEXT,
      feed_date TEXT,payload TEXT,PRIMARY KEY(raw_id,member_key,txn_id));''')
    for table in ('current_members',*TABLES.values()):
        db.execute(f'CREATE TABLE IF NOT EXISTS {table} ({PROFILE_DDL})')


def issue(db, rid, severity, code):
    db.execute('INSERT OR IGNORE INTO quality_issues VALUES (?,?,?)',(rid,severity,code))


def ingest_members(db, path, source, feed_date, as_of, identity_map):
    for num, original in read_members(path):
        rid=digest([source,Path(path).name,num,feed_date,original])
        db.execute('INSERT OR IGNORE INTO raw_members VALUES (?,?,?,?,?,?)',
                   (rid,source,Path(path).name,num,str(feed_date),dump(original)))
        if '_malformed' in original or None in original:
            issue(db,rid,'ERROR','row:MALFORMED'); continue
        record, errors, warnings=normalize(canonical(original),source,feed_date,as_of,identity_map)
        for severity, codes in [('ERROR',errors),('WARNING',warnings)]:
            for code in codes: issue(db,rid,severity,code)
        if errors: continue
        stable={k:v for k,v in record.items() if k not in ('age','stale_member')}
        db.execute('INSERT OR IGNORE INTO staging_members VALUES (?,?,?,?,?,?,?)',
                   (rid,record['member_key'],str(feed_date),dump(stable),digest(stable),record['age'],record['stale_member']))


def refresh_members(db, as_of):
    # Reference implementation recomputes winners; production uses affected keys only.
    winners=db.execute('''SELECT s.member_key,s.feed_date,MIN(s.payload),COUNT(DISTINCT s.fingerprint)
      FROM staging_members s JOIN (SELECT member_key,MAX(feed_date) AS latest FROM staging_members
      GROUP BY member_key) m ON s.member_key=m.member_key AND s.feed_date=m.latest
      GROUP BY s.member_key,s.feed_date''').fetchall()
    for key,feed,payload,count in winners:
        if count>1:
            for (rid,) in db.execute('SELECT raw_id FROM staging_members WHERE member_key=? AND feed_date=?',(key,feed)):
                issue(db,rid,'ERROR','member_key:CONFLICTING_LATEST_VERSION')
            # Withhold ambiguous latest identity rather than silently misroute.
            for table in ('current_members',*TABLES.values()):
                db.execute(f'DELETE FROM {table} WHERE member_key=?',(key,))
            continue
        rec=json.loads(payload)
        rec['age']=age_on(date.fromisoformat(rec['dob']) if rec['dob'] else None,as_of)
        rec['stale_member']=stale_on(date.fromisoformat(rec['flight']) if rec['flight'] else None,as_of)
        for table in ('current_members',*TABLES.values()):
            db.execute(f'DELETE FROM {table} WHERE member_key=?',(key,))
        for table in ('current_members',TABLES[rec['country']]):
            db.execute(f'INSERT INTO {table} ({",".join(COLS)}) VALUES ({",".join("?" for _ in COLS)})',
                       tuple(rec[c] for c in COLS))


def read_json(path):
    with open(path,encoding='utf-8') as f:
        if Path(path).suffix.lower()=='.jsonl':
            for line in f:
                if line.strip(): yield json.loads(line)
        else:
            data=json.load(f)
            yield from data if isinstance(data,list) else [data]


def ingest_redemptions(db,path,as_of):
    for event in read_json(path):
        rid=digest(event)
        db.execute('INSERT OR IGNORE INTO raw_redemptions VALUES (?,?)',(rid,dump(event)))
        try:
            key=str(event['member_id']).strip(); feed=parse_date(event['feed_date'],'%Y%m%d')
            txns=event['redemptions']
            if not key or event['member_id'] is None or feed is None or feed>as_of or not isinstance(txns,list): raise ValueError()
        except (KeyError,ValueError,TypeError):
            issue(db,rid,'ERROR','redemption:INVALID_ENVELOPE'); continue
        for tx in txns:
            try:
                txn=tx['txn_id']; txn_date=parse_date(tx['txn_date'],'%Y%m%d'); miles=tx['miles_redeemed']
                partner=tx['partner']; status=tx['status']
                if not isinstance(txn,str) or not txn.strip() or not isinstance(partner,str) or not partner.strip(): raise ValueError()
                if txn_date is None or txn_date>feed or type(miles)!=int or miles<0 or status not in {'COMPLETED','PENDING','CANCELLED','FAILED'}: raise ValueError()
            except (KeyError,ValueError,TypeError):
                issue(db,rid,'ERROR','redemption:INVALID_TRANSACTION'); continue
            version=dict(member_key=key,txn_id=txn,txn_date=str(txn_date),partner=partner,miles_redeemed=miles,status=status,feed_date=str(feed))
            db.execute('INSERT OR IGNORE INTO redemption_versions VALUES (?,?,?,?,?)',
                       (digest([rid,version]),key,txn,str(feed),dump(version)))


def refresh_redemptions(db):
    db.execute('DELETE FROM redemptions')
    rows=db.execute('''SELECT r.member_key,r.txn_id,r.feed_date,MIN(r.payload),COUNT(DISTINCT r.payload)
      FROM redemption_versions r JOIN (SELECT member_key,txn_id,MAX(feed_date) latest FROM redemption_versions
      GROUP BY member_key,txn_id) m ON r.member_key=m.member_key AND r.txn_id=m.txn_id AND r.feed_date=m.latest
      GROUP BY r.member_key,r.txn_id,r.feed_date''')
    for key,txn,feed,payload,count in rows:
        if count>1:
            issue(db,digest([key,txn,feed]),'ERROR','redemption:CONFLICTING_LATEST_VERSION'); continue
        r=json.loads(payload)
        db.execute('INSERT INTO redemptions VALUES (?,?,?,?,?,?,?)',tuple(r[k] for k in ('member_key','txn_id','txn_date','partner','miles_redeemed','status','feed_date')))
    # Missing member profiles do not discard otherwise valid transactions.
    db.execute("DELETE FROM quality_issues WHERE issue='redemption:UNMATCHED_MEMBER'")
    for key,txn in db.execute('SELECT r.member_key,r.txn_id FROM redemptions r LEFT JOIN current_members m ON r.member_key=m.member_key WHERE m.member_key IS NULL'):
        issue(db,digest([key,txn]),'WARNING','redemption:UNMATCHED_MEMBER')


def run(db, inputs, json_paths, feed_date, as_of, identity_map=None):
    if feed_date>as_of: raise ValueError('feed date cannot be after as-of date')
    initialize(db)
    with db:
        for source,path in inputs: ingest_members(db,path,source,feed_date,as_of,identity_map or {})
        for path in json_paths: ingest_redemptions(db,path,as_of)
        refresh_members(db,as_of); refresh_redemptions(db)
        # Conservation and exclusive routing checks; rollback on failure.
        union=' UNION ALL '.join(f'SELECT member_key,country FROM {t}' for t in TABLES.values())
        assert db.execute(f'SELECT COUNT(*) FROM ({union})').fetchone()[0]==db.execute('SELECT COUNT(*) FROM current_members').fetchone()[0]
        assert not db.execute(f'SELECT member_key FROM ({union}) GROUP BY member_key HAVING COUNT(*)<>1').fetchall()
        for country,table in TABLES.items():
            assert not db.execute(f'SELECT member_key FROM {table} WHERE country<>?',(country,)).fetchall()


def export(db, folder):
    folder=Path(folder); folder.mkdir(parents=True,exist_ok=True)
    for table in ('raw_members','staging_members','current_members',*TABLES.values(),'redemptions','quality_issues'):
        cursor=db.execute(f'SELECT * FROM {table} ORDER BY 1')
        with (folder/f'{table}.csv').open('w',newline='',encoding='utf-8') as f:
            writer=csv.writer(f); writer.writerow([c[0] for c in cursor.description]); writer.writerows(cursor)
    return {t:db.execute(f'SELECT COUNT(*) FROM {t}').fetchone()[0] for t in ('raw_members','staging_members','current_members',*TABLES.values(),'redemptions','quality_issues')}


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--demo',action='store_true'); parser.add_argument('--member',action='append',default=[],help='SOURCE=path; repeat for each file')
    parser.add_argument('--redemption',action='append',default=[]); parser.add_argument('--feed-date',type=date.fromisoformat)
    parser.add_argument('--as-of',type=date.fromisoformat); parser.add_argument('--db',default='output/skypoints.sqlite')
    parser.add_argument('--output',default='output'); parser.add_argument('--identity-map',help='CSV with source,member_id,member_key')
    args=parser.parse_args(); root=Path(__file__).resolve().parents[1]/'data'/'demo'
    inputs=[tuple(x.split('=',1)) for x in args.member]; red=args.redemption
    if args.demo:
        inputs += [(s,root/f) for s,f in [('AUS','AUS.csv'),('USA','USA.csv'),('IND','IND.csv'),('GLOBAL','global.psv')]]
        red=red+[root/'redemption.json']
    feed=args.feed_date or (date(2024,1,15) if args.demo else None)
    if not feed: parser.error('--feed-date is required for non-demo runs')
    as_of=args.as_of or (date(2024,1,15) if args.demo else date.today())
    mapping={}
    if args.identity_map:
        with open(args.identity_map,encoding='utf-8-sig',newline='') as f:
            for r in csv.DictReader(f): mapping[(r['source'],r['member_id'])]=r['member_key']
    Path(args.db).parent.mkdir(parents=True,exist_ok=True)
    with sqlite3.connect(args.db) as db:
        run(db,inputs,red,feed,as_of,mapping); print(json.dumps(export(db,args.output),indent=2))


if __name__=='__main__': main()
