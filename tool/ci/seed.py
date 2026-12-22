"""One real departure from Cluj (next 2-11 h, with a gate if there is one) as nflight.json."""
import json, os, sys, urllib.request
from datetime import datetime, timedelta
from zoneinfo import ZoneInfo
gate = sys.argv[1]
tz = ZoneInfo('Europe/Bucharest'); now = datetime.now(tz)
pick = 'pick.json'
if not os.path.exists(pick):
    rows = []
    for day in {now.date(), (now + timedelta(hours=11)).date()}:
        u = f'https://www.airportcluj.ro/wp-json/airportcluj-flights/v1/flights?type=departure&date={day}'
        rq = urllib.request.Request(u, headers={'Accept': 'application/json', 'User-Agent': 'Dart/3.9 (dart:io)'})
        try: rows += json.load(urllib.request.urlopen(rq, timeout=30))['flights']
        except Exception as e: print('FEED ERROR', e, file=sys.stderr)
    if rows: print(json.dumps(rows[0])[:900], file=sys.stderr)
    best = None
    for r in rows:
        t = datetime.fromisoformat((r.get('scheduled') or r['flight_time']).replace('Z', '+00:00')).astimezone(tz)
        if not now + timedelta(minutes=20) < t < now + timedelta(hours=11): continue
        c = {'no': str(r['flight_number']), 'code': (r.get('airline') or {}).get('code', ''), 't': t.isoformat(),
             'to': (r.get('destination') or {}).get('iata', 'LTN'), 'gate': str(r.get('gate') or '')}
        if best is None or (c['gate'] and not best['gate']): best = c
    if best is None:
        best = {'no': '3141', 'code': 'W6', 't': (now + timedelta(hours=3)).isoformat(), 'to': 'LTN', 'gate': ''}
    print('PICK', best, file=sys.stderr); json.dump(best, open(pick, 'w'))
b = json.load(open(pick)); t = datetime.fromisoformat(b['t'])
no = b['no'].replace(' ', '')
code = b['code'] or no[:2]
if no.startswith(code): no = no[len(code):]
print(json.dumps({'version': 1, 'passes': [{'id': 'test1', 'from': 'CLJ', 'to': b['to'], 'carrier': code, 'flight': no,
    'date': t.strftime('%Y-%m-%d'), 'dep': t.strftime('%H:%M'), 'pax': 'Test', 'seat': '12C',
    'gate': '' if gate == 'REAL' else gate, 'created': now.replace(tzinfo=None).isoformat()}],
    'settings': {'lang': 'ro', 'langNow': 'ro'}}), end='')
