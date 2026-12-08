from datetime import date
import sqlite3
from pathlib import Path
import pytest
from src.model import age_on, stale_on, parse_date, normalize
from src.pipeline import run

ASOF=date(2024,1,15)
ROOT=Path(__file__).resolve().parents[1]/'data'/'demo'

@pytest.mark.parametrize('flight,expected',[(date(2023,10,17),0),(date(2023,10,16),1),(None,None)])
def test_stale_boundary(flight,expected): assert stale_on(flight,ASOF)==expected

def test_age_before_birthday():
    assert age_on(date(2000,1,16),ASOF)==23
    assert age_on(date(2000,1,15),ASOF)==24
    assert age_on(None,ASOF) is None

@pytest.mark.parametrize('raw,expected',[('6152022',date(2022,6,15)),('1052022',date(2022,1,5)),('12282021',date(2021,12,28))])
def test_us_dates(raw,expected): assert parse_date(raw,'US_COMPACT')==expected

def test_invalid_mandatory():
    _,errors,warnings=normalize({'name':'Jonnathan','member_id':'2','enrollment':'2021-13-13','dob':'########'},'AUS',ASOF,ASOF)
    assert 'enrollment:INVALID_DATE' in errors
    assert 'dob:UNREADABLE_SCREENSHOT_DATE' in warnings

def test_demo_and_replay():
    db=sqlite3.connect(':memory:')
    inputs=[(s,ROOT/f) for s,f in [('AUS','AUS.csv'),('USA','USA.csv'),('IND','IND.csv'),('GLOBAL','global.psv')]]
    for _ in range(2):
        run(db,inputs,[ROOT/'redemption.json'],ASOF,ASOF)
        assert db.execute('SELECT COUNT(*) FROM raw_members').fetchone()==(14,)
        assert db.execute('SELECT COUNT(*) FROM current_members').fetchone()==(12,)
        assert db.execute('SELECT COUNT(*) FROM redemptions').fetchone()==(2,)
        assert db.execute('SELECT COUNT(*) FROM current_members WHERE member_id=\'1\'').fetchone()==(3,)
        assert db.execute('SELECT SUM(r.miles_redeemed) FROM redemptions r JOIN current_members m USING(member_key)').fetchone()==(17000,)

def test_country_migration_and_late_arrival(tmp_path):
    old=tmp_path/'old.psv'; new=tmp_path/'new.psv'
    head='|H|Member_Name|Member_Id|Enrollment_Date|Last_Flight_Date|Tier_Code|Agent_Name|State|Country|DOB|Is_Active\n'
    old.write_text(head+'|D|Synthetic|999|20190101|20231201|GLD|Sam|TN|IND|01011990|A\n')
    new.write_text(head+'|D|Synthetic|999|20190101|20231201|PLT|Sam|CA|USA|01011990|A\n')
    db=sqlite3.connect(':memory:')
    for path,feed in [(old,date(2024,1,12)),(new,date(2024,1,14)),(old,date(2024,1,13))]:
        run(db,[('GLOBAL',path)],[],feed,ASOF)
    assert db.execute('SELECT COUNT(*) FROM table_india').fetchone()==(0,)
    assert db.execute('SELECT member_key,tier FROM table_usa').fetchall()==[('999','PLT')]
    run(db,[('GLOBAL',old)],[],date(2024,1,14),ASOF)
    assert db.execute('SELECT COUNT(*) FROM current_members').fetchone()==(0,)
    assert db.execute("SELECT COUNT(*) FROM quality_issues WHERE issue='member_key:CONFLICTING_LATEST_VERSION'").fetchone()==(2,)

def test_identity_map_merges_sources(tmp_path):
    db=sqlite3.connect(':memory:')
    mapping={('AUS','1'):'known-1',('USA','3'):'known-1'}
    run(db,[('AUS',ROOT/'AUS.csv')],[],date(2024,1,12),ASOF,mapping)
    run(db,[('USA',ROOT/'USA.csv')],[],ASOF,ASOF,mapping)
    assert db.execute("SELECT country FROM current_members WHERE member_key='known-1'").fetchone()==('USA',)
    assert db.execute("SELECT COUNT(*) FROM table_australia WHERE member_key='known-1'").fetchone()==(0,)
