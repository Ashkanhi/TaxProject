import json
import re
from pathlib import Path

root = Path(__file__).resolve().parent
live = json.loads((root / 'today-send-policy-live.json').read_text(encoding='utf-8-sig'))
assert live['Passed'] and all(row['Passed'] for row in live['Checks'])
report = json.loads((root / 'live-rima-today-20261230/report.json').read_text(encoding='utf-8-sig'))
assert report['Response']['httpStatus'] == 200 and not report['SendResult']['Success']
assert report['SourceOperationalRowsUnchanged'] and report['AfterList']['CurrentState'] == 3
assert report['FinalSendPanelVisible'] and not report['InquiryPolls']
assert len([x for x in report['Network'] if x['Event'].endswith('.Start')]) == 1
html = (root / 'live-rima-today-20261230/page.html').read_text(encoding='utf-8-sig')
select = html.split('id="cmdStat"', 1)[1].split('</select>', 1)[0]
values = re.findall(r'<option value="([^"]+)"', select)
assert values == ['1', '3', '-1']
dates = json.loads((root / 'live-rima-today-20261230/date-verification.json').read_text(encoding='utf-8-sig'))
assert dates['SourceInvoiceDate'].startswith('2026-12-05')
assert dates['IndependentInvoiceDate'].startswith('2026-12-30')
print('Local live checks:', len(live['Checks']))
print('Rendered independent send filters:', ','.join(values))
print('Real send: one HTTP request; invoice rejected; no inquiry reference invented.')
print('Source date preserved; only prepared TEST date adjusted.')
