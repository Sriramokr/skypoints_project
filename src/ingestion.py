"""Readers for the three source schemas and H/D pipe-delimited flat files."""
import csv
from pathlib import Path
import re

ALIASES = {
 'member_id':['uniqueid','id','memberid','memid'], 'name':['membername','name'],
 'tier':['tiertype','tiercode','tier'], 'dob':['dateofbirth','dob'],
 'enrollment':['dateofenrollment','enrollmentdate','enrollment','enrolldate','enrolldt'],
 'flight':['dateofflight','flightdate','lastflightdate','flightdt'],
 'individual':['individual','individualorcorporate'], 'country':['country','county'], 'agent':['agentname'],
 'state':['state'], 'postcode':['postcode'], 'active':['isactive','activemember','flag']}


def canonical(row):
    headers = {re.sub(r'[^a-z0-9]','',str(k).lower()):v for k,v in row.items() if k is not None}
    return {key:next((headers[a] for a in names if a in headers),None) for key,names in ALIASES.items()}


def read_members(path):
    path=Path(path)
    if path.suffix.lower()=='.xlsx':
        from openpyxl import load_workbook
        wb=load_workbook(path,read_only=True,data_only=True)
        try:
            rows=wb.active.values; header=next(rows)
            for i,row in enumerate(rows,2):
                if any(v is not None for v in row): yield i,dict(zip(header,row))
        finally: wb.close()
    elif path.suffix.lower()=='.psv':
        with path.open(encoding='utf-8-sig') as f:
            header=None
            for i,line in enumerate(f,1):
                parts=line.strip('\r\n').lstrip('|').split('|'); kind,*values=parts
                if kind=='H': header=values
                elif kind=='D' and header and len(values)==len(header): yield i,dict(zip(header,values))
                else: yield i,{'_malformed':line.rstrip('\n')}
    else:
        with path.open(encoding='utf-8-sig',newline='') as f:
            for i,row in enumerate(csv.DictReader(f),2): yield i,row
