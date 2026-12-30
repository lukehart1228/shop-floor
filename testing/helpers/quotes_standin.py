#!/usr/bin/env python3
"""A local Quotes board for pipeline.sql's tests (29 Dec 2026): 250 made-up quotes over three pages, in the shape api.monday.com
sent the real query on 29 Dec (boards > items_page > items, each with column_values {id, text}; a blank cell is ""; 500 at a time is
refused, as Monday refused it that day).

    PORT=8767 python3 quotes_standin.py &
    GET /mode?m=ok|empty|hidden|error|down|401|stops|nocol|nolog|logstops   stops: the second page fails; nocol: Probability is on no quote
    GET /set?id=…&col=…&val=…  ·  /drop?id=…  ·  /back?id=…  ·  /asked   every column id any query named, once each, and writes seen
"""
import json, os, re
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import urlparse, parse_qs
PROJ, PHASE, DEAL, PROB, NEED, HRS = 'text_mkvk7n4s', 'color_mkwp4yzk', 'color_mkvmm895', 'color_mm1tjjjh', 'date_mm1td5yq', 'numeric_mm1t3jk'
def quote(i, pid, name, **v): return {'id': str(i), 'name': name, 'v': {PROJ: pid, PHASE: '', DEAL: 'In process', PROB: '', NEED: '', HRS: '', **v}}
items = [quote(7001, 'PROJ-08001', 'Sold table', **{PHASE: 'Approvals', DEAL: 'Won', HRS: '1,202.5'}),
         quote(7002, '', 'PROJ-08002 - Number in its name', **{PHASE: 'Approvals'}), quote(7003, 'proj-08003 ', 'Lower case', **{PHASE: 'Approvals'}),
         quote(7004, '', 'No number yet', **{PHASE: 'Approvals'}), quote(7005, 'PROJ-00418', 'Already on Orders', **{PHASE: 'Approvals'})]
items += [quote(7100 + i, f'PROJ-{8100 + i:05d}', f'Old quote {i}', **{PHASE: "Approved; See 'Orders'", DEAL: 'Won'}) for i in range(245)]
for x in items:
    if x['id'] == '7104': x['v'][PHASE], x['v'][DEAL] = 'Closed; Lost', 'Lost / Closed'
# the log of changes, newest first, 500 at most a page (as Monday sent it on 29 Dec): 600 changes of no interest, then what matters
def change(i, label, day): return {'event': 'update_column_value', 'created_at': str(int((1775000000 + day * 86400) * 1e7)), 'data': json.dumps({'pulse_id': i, 'pulse_name': 'Made up', 'previous_value': None, 'value': {'label': {'text': label}} if label else None})}
setup = {'event': 'change_column_settings', 'created_at': '17750000000000000', 'data': json.dumps({'value': {'labels': ['1__High']}})}
log = {PROB: [change(7200, 'n/a', 90) for _ in range(600)] + [change(7100, 'High', 1), change(7101, 'High', 9), change(7102, 'High', 5), change(7102, 'Mid', 1), change(7103, 'High', 9), change(7104, 'Mid', 2), change(7104, None, 3), change(7999, 'High', 1), setup],
       PHASE: [change(7100, 'Approvals', 4), change(7101, 'Approvals', 4), change(7102, 'Approvals', 8), change(7104, 'Closed; Lost', 6)], DEAL: [change(7103, 'Lost / Closed', 2), change(7104, 'Lost / Closed', 6)]}
gone, asked, mode, writes = set(), set(), ['ok'], [0]
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def _send(self, code, body):
        b = (body if isinstance(body, str) else json.dumps(body)).encode(); self.send_response(code); self.send_header('Content-Length', str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self):
        u = urlparse(self.path); q = {k: v[0] for k, v in parse_qs(u.query, keep_blank_values=True).items()}
        if u.path == '/mode': mode[0] = q['m']
        elif u.path == '/set': next(x for x in items if x['id'] == q['id'])['v'][q['col']] = q['val']
        elif u.path == '/drop': gone.add(q['id'])
        elif u.path == '/back': gone.discard(q['id'])
        elif u.path == '/asked': return self._send(200, ' '.join(sorted(asked)) + f' writes:{writes[0]}')
        self._send(200, 'ok')
    def do_POST(self):
        q = json.loads(self.rfile.read(int(self.headers.get('Content-Length') or 0)) or b'{}').get('query', ''); m = mode[0]
        if not q.lstrip().startswith('query'): writes[0] += 1; return self._send(200, {'errors': ['read only']})
        if m == 'down': return self._send(500, 'Internal server error')
        if m == '401' or not self.headers.get('Authorization'): return self._send(401, {'errors': ['Not Authenticated']})
        if m == 'error': return self._send(200, {'errors': [{'message': 'Column not found'}]})
        if m == 'hidden': return self._send(200, {'data': {'boards': []}})
        if 'activity_logs' in q:
            if m == 'nolog': return self._send(200, {'data': {'boards': [{'activity_logs': None}]}})
            col, lim, page = re.search(r'column_ids: \["(\w+)"\]', q).group(1), int(re.search(r'limit: (\d+)', q).group(1)), int(re.search(r'page: (\d+)', q).group(1))
            asked.add(col); return self._send(500, 'Internal server error') if m == 'logstops' and page > 1 else self._send(200, {'data': {'boards': [{'activity_logs': log[col][(page - 1) * lim:page * lim]}]}})
        cols = re.findall(r'"([a-z]+_[a-z0-9]+)"', re.search(r'column_values\(ids: \[(.*?)\]\)', q).group(1)); asked.update(cols)
        lim = int(re.search(r'limit: (\d+)', q).group(1)); cur = re.search(r'cursor: "(\d+)"', q); at = int(cur.group(1)) if cur else 0
        if lim > 200: return self._send(500, 'Internal server error')
        if m == 'stops' and at: return self._send(500, 'Internal server error')
        if not cur and '9819879260' not in q: return self._send(200, {'data': {'boards': []}})
        left = [] if m == 'empty' else [x for x in items if x['id'] not in gone]; page = left[at:at + lim]
        out = {'cursor': str(at + lim) if at + lim < len(left) else None,
               'items': [{'id': x['id'], 'name': x['name'], 'column_values': [{'id': c, 'text': x['v'].get(c, '')} for c in cols if not (m == 'nocol' and c == PROB)]} for x in page]}
        self._send(200, {'data': {'next_items_page': out} if cur else {'boards': [{'items_page': out}]}})
if __name__ == '__main__': HTTPServer(('127.0.0.1', int(os.environ.get('PORT', '8767'))), H).serve_forever()
