"""Convert delivered files to canonical JSONL for COPY INTO raw Snowflake tables."""
import argparse
from datetime import date, datetime
from pathlib import Path
from .ingestion import canonical, read_members
from .pipeline import read_json, digest, dump


def landing_payload(original, source):
    """Serialize typed Excel dates using the warehouse parser's source format."""
    payload = canonical(original)
    date_format = {'AUS': '%Y-%m-%d', 'IND': '%d/%m/%Y',
                   'USA': '%m%d%Y', 'GLOBAL': '%Y%m%d'}[source]
    for field in ('enrollment', 'flight', 'dob'):
        value = payload[field]
        if isinstance(value, (date, datetime)):
            fmt = '%m%d%Y' if source == 'GLOBAL' and field == 'dob' else date_format
            payload[field] = value.strftime(fmt)
    return payload


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--member',action='append',default=[]); p.add_argument('--redemption',action='append',default=[])
    p.add_argument('--feed-date',required=True,type=date.fromisoformat); p.add_argument('--output',default='output/landing')
    a=p.parse_args(); out=Path(a.output); out.mkdir(parents=True,exist_ok=True)
    with (out/'members.jsonl').open('w',encoding='utf-8') as f:
        for item in a.member:
            source,path=item.split('=',1)
            for num,original in read_members(path):
                payload=landing_payload(original, source)
                f.write(dump(dict(raw_id=digest([source,Path(path).name,num,a.feed_date,original]),source=source,source_file=Path(path).name,row_number=num,feed_date=a.feed_date,payload=payload,original=original))+'\n')
    with (out/'redemptions.jsonl').open('w',encoding='utf-8') as f:
        for path in a.redemption:
            for event in read_json(path): f.write(dump(dict(raw_id=digest(event),payload=event))+'\n')

if __name__=='__main__': main()
