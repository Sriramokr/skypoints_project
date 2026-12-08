"""Source normalization and pure, deterministic business rules."""
from datetime import date, datetime
import re

COUNTRIES = {'AU':'AUS','AUS':'AUS','AUSTRALIA':'AUS','USA':'USA','US':'USA',
             'IND':'IND','IN':'IND','INDIA':'IND','PHIL':'PHL','PHL':'PHL','CAN':'CAN','CA':'CAN'}
TABLES = {'AUS':'table_australia','USA':'table_usa','IND':'table_india',
          'PHL':'table_philippines','CAN':'table_canada'}


def clean(value):
    if value is None: return None
    s = str(value).strip()
    return None if not s or s.upper() in {'NULL','NONE','N/A'} else s


def parse_date(value, fmt):
    """Explicit source-specific date formats; never guess hidden cells."""
    if isinstance(value, datetime): return value.date()
    if isinstance(value, date): return value
    s = clean(value)
    if s is None: return None
    if set(s) == {'#'}: raise ValueError('UNREADABLE_SCREENSHOT_DATE')
    if fmt == 'US_COMPACT':
        if not re.fullmatch(r'\d{7,8}', s): raise ValueError('INVALID_DATE')
        # Fixed two-digit day and four-digit year, month may lack leading zero.
        s, fmt = s.zfill(8), '%m%d%Y'
    try: return datetime.strptime(s, fmt).date()
    except ValueError as exc: raise ValueError('INVALID_DATE') from exc


def age_on(dob, as_of):
    if dob is None: return None
    return as_of.year-dob.year-((as_of.month,as_of.day)<(dob.month,dob.day))


def stale_on(flight, as_of):
    return None if flight is None else int((as_of-flight).days > 90)


def normalize(raw, source, feed_date, as_of, identity_map=None):
    """Return normalized record plus structured errors/warnings. Invalid mandatory fields reject."""
    errors, warnings = [], []
    def report(field, code, fatal=False):
        (errors if fatal else warnings).append(f'{field}:{code}')
    def d(field, fmt, mandatory=False):
        try: value = parse_date(raw.get(field), fmt)
        except ValueError as exc:
            report(field, str(exc), mandatory); return None
        if value is None and mandatory: report(field,'MISSING',True)
        if value and value > as_of:
            report(field,'FUTURE_DATE',mandatory); return None
        return value
    member_id, name = clean(raw.get('member_id')), clean(raw.get('name'))
    for field, value, limit in [('member_id',member_id,18),('name',name,255)]:
        if not value: report(field,'MISSING',True)
        elif len(value)>limit: report(field,'TOO_LONG',True)
    country_raw = clean(raw.get('country')) or (source if source != 'GLOBAL' else None)
    country = COUNTRIES.get((country_raw or '').upper())
    if not country: report('country','UNSUPPORTED_OR_MISSING',True)
    fmt = {'AUS':'%Y-%m-%d','USA':'US_COMPACT','IND':'%d/%m/%Y','GLOBAL':'%Y%m%d'}[source]
    enrollment = d('enrollment',fmt,True)
    flight = d('flight',fmt)
    dob = d('dob','%m%d%Y' if source=='GLOBAL' else fmt)
    if dob and enrollment and dob>enrollment: report('dob','AFTER_ENROLLMENT'); dob=None
    if flight and enrollment and flight<enrollment: report('flight','BEFORE_ENROLLMENT'); flight=None
    tier, flag = clean(raw.get('tier')), clean(raw.get('active'))
    if tier and tier not in {'PLT','GLD','SLV'}: report('tier','UNKNOWN_CODE')
    if flag and flag not in {'A','I'}: report('active','UNKNOWN_CODE'); flag=None
    fields = {k:clean(raw.get(k)) for k in ('agent','state','postcode','individual')}
    for k,limit in [('agent',255),('state',5),('postcode',5)]:
        if fields[k] and len(fields[k])>limit: report(k,'TOO_LONG'); fields[k]=None
    if fields['postcode'] and not fields['postcode'].isdigit(): report('postcode','NON_NUMERIC')
    key = (identity_map or {}).get((source,member_id), member_id if source=='GLOBAL' else f'{source}:{member_id}')
    record = dict(member_key=key, member_id=member_id, name=name, country=country,
                  enrollment=enrollment, flight=flight, dob=dob, tier=tier, active=flag,
                  **fields, feed_date=feed_date, age=age_on(dob,as_of), stale_member=stale_on(flight,as_of))
    return record, errors, warnings
