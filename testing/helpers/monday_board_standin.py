#!/usr/bin/env python3
"""A local Orders board that remembers, for monday_status.sql's tests (21 Dec 2026).

monday_standin.py answers the sync with two fixed jobs; this one keeps a board a test can change, takes the one write the app
makes (change_simple_column_value) and logs it, in the shapes api.monday.com sends (items() and the mutation read against the
real schema 21 Dec 2026: Item.id, state, board.id, column_values.id/text).

    PORT=8766 setsid python3 monday_board_standin.py &
    GET /put?id=…&name=…            a job on the board (Phase In Production, the four statuses Not ready)
    GET /set?id=…&col=…&val=…       someone changes it by hand
    GET /mode?m=ok|down|401|perm|deaf   down: 500 to all; perm: the write is refused; deaf: says yes, writes nothing
    GET /writes                     every write the app made, one a line: id col label      GET /calls   how many POSTs came
    GET /get?id=…&col=…             what the board says        GET /reset   forget the writes and calls
"""
import json, os, re
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import urlparse, parse_qs

BOARD = '8693042231'
LABELS = {'color_mkwqppkb': ['In Production', '100% Complete', 'Delivery', 'Project Closeout', 'Pre-Production'],
          'color_mkvy4cw1': ['Yes', 'No'],
          'color_mkxk9za2': ['Done', 'Milling', 'Not ready', 'CNC', 'Sanding', 'Finishing'],
          'color_mkvyr1dj': ['Working on it', 'Done', 'Ready to be started', 'Finishing', 'Not ready'],
          'color_mkvyy10r': ['Welding', 'Done', 'No Metal', 'Work Order Received', 'At Powdercoat', 'Not ready', 'At Paint', 'Ready for cut'],
          'color_mkvyd9kh': ['Working on it', 'Done', 'Fixing QC Issues', 'Ready to be started', 'Not ready']}
TITLES = {'color_mkwqppkb': 'Phase', 'color_mkvy4cw1': 'Handed Off', 'color_mkxk9za2': 'Wood Status', 'color_mkvyr1dj': 'Full Custom Status',
          'color_mkvyy10r': 'Metal Status', 'color_mkvyd9kh': 'Assembly/QC Status'}
items, writes, calls, mode = {}, [], [0], ['ok']

def as_item(i, cols):
    it = items[i]
    return {'id': i, 'name': it['name'], 'state': it.get('state', 'active'), 'board': {'id': BOARD}, 'subitems': [],
            'column_values': [{'id': c, 'text': it['v'].get(c)} for c in cols]}

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def _send(self, code, body, ctype='application/json'):
        b = (body if isinstance(body, str) else json.dumps(body)).encode()
        self.send_response(code); self.send_header('Content-Type', ctype); self.send_header('Content-Length', str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self):
        u = urlparse(self.path); q = {k: v[0] for k, v in parse_qs(u.query, keep_blank_values=True).items()}
        if u.path == '/put':
            items[q['id']] = {'name': q['name'], 'v': {'color_mkwqppkb': 'In Production', 'color_mkvy4cw1': 'Yes', 'text_mm0wnntf': q['name'].split(' ')[0], 'date_mkwjd2an': '2027-02-01',
                              'color_mkxk9za2': 'Not ready', 'color_mkvyr1dj': 'Not ready', 'color_mkvyy10r': 'Not ready', 'color_mkvyd9kh': 'Not ready'}}
        elif u.path == '/set':
            if q['col'] == 'state': items[q['id']]['state'] = q['val']
            else: items[q['id']]['v'][q['col']] = q['val'] or None
        elif u.path == '/mode': mode[0] = q['m']
        elif u.path == '/reset': writes.clear(); calls[0] = 0
        elif u.path == '/writes': return self._send(200, '\n'.join(writes), 'text/plain')
        elif u.path == '/calls': return self._send(200, str(calls[0]), 'text/plain')
        elif u.path == '/get': return self._send(200, str(items[q['id']]['v'].get(q['col'])), 'text/plain')
        self._send(200, 'ok', 'text/plain')
    def do_POST(self):
        calls[0] += 1
        n = int(self.headers.get('Content-Length') or 0); body = json.loads(self.rfile.read(n) or b'{}'); q = body.get('query', '')
        if mode[0] == 'down': return self._send(500, 'Internal server error', 'text/plain')
        if mode[0] == '401' or not self.headers.get('Authorization'): return self._send(401, {'errors': ['Not Authenticated']})
        if q.lstrip().startswith('mutation'):
            m = re.search(r'change_simple_column_value\(board_id: (\d+), item_id: (\d+), column_id: ("(?:[^"\\]|\\.)*"), value: ("(?:[^"\\]|\\.)*"), create_labels_if_missing: false\) \{ id column_values\(ids: \[("(?:[^"\\]|\\.)*")\]\) \{ id text \} \}', q)
            if not m: return self._send(200, {'errors': [{'message': 'Parse error: the stand-in only knows the app\'s own write'}]})
            board, i, col, val, back = m.group(1), m.group(2), json.loads(m.group(3)), json.loads(m.group(4)), json.loads(m.group(5))
            if mode[0] == 'perm': return self._send(200, {'errors': [{'message': 'User unauthorized to perform action', 'extensions': {'code': 'UserUnauthorizedException'}}]})
            if board != BOARD or i not in items: return self._send(200, {'errors': [{'message': 'Item not found'}]})
            if val not in LABELS.get(col, []): return self._send(200, {'errors': [{'message': 'This status label doesn\'t exist'}]})
            writes.append(f'{i} {col} {val}')
            if mode[0] != 'deaf': items[i]['v'][col] = val
            return self._send(200, {'data': {'change_simple_column_value': {'id': i, 'column_values': [{'id': back, 'text': items[i]['v'].get(back)}]}}})
        if 'me {' in q: return self._send(200, {'data': {'me': {'id': '1', 'name': 'Stand-in Person'}}})
        if 'columns {' in q:
            return self._send(200, {'data': {'boards': [{'columns': [{'id': c, 'title': TITLES[c], 'type': 'status',
                              'settings_str': json.dumps({'labels': {str(k): l for k, l in enumerate(ls)}})} for c, ls in LABELS.items()]}]}})
        cols = re.search(r'column_values\(ids: \[([^\]]*)\]', q); cols = json.loads('[' + cols.group(1) + ']') if cols else []
        if 'next_items_page' in q: return self._send(200, {'data': {'next_items_page': {'cursor': None, 'items': []}}})
        if 'items_page' in q: return self._send(200, {'data': {'boards': [{'items_page': {'cursor': None, 'items': [as_item(i, cols) for i in items]}}]}})
        m = re.search(r'items\(ids: \[([\d, ]*)\]', q)
        if m: return self._send(200, {'data': {'items': [as_item(i.strip(), cols) for i in m.group(1).split(',') if i.strip() in items]}})
        self._send(200, {'errors': [{'message': 'The stand-in doesn\'t know this query'}]})

if __name__ == '__main__':
    HTTPServer(('127.0.0.1', int(os.environ.get('PORT', '8766'))), H).serve_forever()
