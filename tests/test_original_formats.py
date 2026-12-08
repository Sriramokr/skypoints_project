from datetime import datetime, date
from src.ingestion import canonical
from src.export_landing import landing_payload
from src.model import normalize


def test_individual_or_corporate_header():
    assert canonical({'Individual or Corporate': 'C'})['individual'] == 'C'


def test_indian_excel_dates_match_warehouse_format():
    row = {'ID': 99, 'Name': 'Synthetic', 'DOB': datetime(1990, 8, 13),
           'EnrollmentDate': datetime(2022, 2, 20), 'Flight Date': datetime(2022, 2, 25),
           'Individual or Corporate': 'I'}
    payload = landing_payload(row, 'IND')
    assert payload['dob'] == '13/08/1990'
    assert payload['enrollment'] == '20/02/2022'
    assert payload['flight'] == '25/02/2022'
    record, errors, warnings = normalize(payload, 'IND', date(2024, 1, 15), date(2024, 1, 15))
    assert not errors and not warnings
    assert record['individual'] == 'I'
    assert record['age'] == 33


def test_australian_excel_dates_and_invalid_strings():
    payload = landing_payload({'Date of Birth': date(1990, 1, 2), 'Date of Enrollment': '2021-13-13'}, 'AUS')
    assert payload['dob'] == '1990-01-02'
    assert payload['enrollment'] == '2021-13-13'
