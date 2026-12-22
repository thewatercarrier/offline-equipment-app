"""Independent reference implementation (Python).

This is a TEST TOOL only: it is used to compare the Dart engine's output on
random scenarios (differential testing) and to compute the expected results
of the test scenarios. The real engine is written in Dart (core/).
"""
import json, re, sys

QR_RE = re.compile(r'^EQP-([A-Za-z0-9]+)-(\d{2})$')


def check_digits(eid):
    return '%02d' % (sum(ord(c) for c in eid) % 100)


def parse_qr(qr):
    if not isinstance(qr, str):
        return None
    m = QR_RE.match(qr)
    if not m:
        return None
    eid, digits = m.group(1), m.group(2)
    if check_digits(eid) != digits:
        return None
    return eid


class Model:
    def __init__(self, s):
        self.settings = s['settings']
        self.roles = s['roles']
        self.users = {u['id']: u for u in s['users']}
        self.equipment = [e['id'] for e in s['equipment']]
        self.supplies = [(x['id'], x['stock']) for x in s['supplies']]
        self.devices = {d['id']: d for d in s['devices']}

    def initial(self):
        return {'eq': {e: None for e in self.equipment}, 'st': dict(self.supplies)}

    def sort(self, ops):
        return sorted(ops, key=lambda o: (o['clock'], self.devices[o['device']]['number']))

    def apply(self, inv, o):
        t = o['type']
        if t == 'CHECKOUT':
            e, u = o.get('equipment'), o.get('user')
            if e not in inv['eq'] or u not in self.users:
                return 'NOT_FOUND'
            if inv['eq'][e] is not None:
                return 'ALREADY_ON_LOAN'
            role = self.users[u]['role']
            limit = self.roles[role]['max_equipment']
            if sum(1 for v in inv['eq'].values() if v == u) >= limit:
                return 'LIMIT_EXCEEDED'
            inv['eq'][e] = u
        elif t == 'RETURN':
            e = o.get('equipment')
            if e not in inv['eq']:
                return 'NOT_FOUND'
            if inv['eq'][e] is None:
                return 'NOT_ON_LOAN'
            inv['eq'][e] = None
        elif t == 'CONSUME':
            x = o.get('supply')
            if x not in inv['st']:
                return 'NOT_FOUND'
            if inv['st'][x] < o['quantity']:
                return 'INSUFFICIENT_STOCK'
            inv['st'][x] -= o['quantity']
        elif t == 'RESTOCK':
            x = o.get('supply')
            if x not in inv['st']:
                return 'NOT_FOUND'
            inv['st'][x] += o['quantity']
        return None

    def replay(self, ops):
        inv = self.initial()
        codes = {}
        ordered = self.sort(ops)
        for o in ordered:
            codes[o['op_id']] = self.apply(inv, o)
        return inv, codes, ordered


def status_obj(op_id, code):
    r = {'op_id': op_id, 'status': 'ACCEPTED' if code is None else 'REJECTED'}
    if code is not None:
        r['code'] = code
    return r


def run(setup, commands):
    M = Model(setup)
    S = M.settings
    time = 0
    dev = {}
    for did in M.devices:
        dev[did] = dict(open=True, network='WIFI', battery=100, clock=0, counter=0,
                        pending=[], known=[], errors=0, next=0)
    server = []
    server_codes = {}
    out = []
    for line, c in enumerate(commands, 1):
        cmd = c['command']
        r = {'line': line, 'command': cmd}

        def reject(code):
            r['status'] = 'REJECTED'
            r['code'] = code

        def network_error(d):
            d['errors'] += 1
            wait = min(S['initial_backoff_s'] * 2 ** (d['errors'] - 1), S['max_backoff_s'])
            d['next'] = time + wait

        if cmd == 'time':
            if c['seconds'] < time:
                reject('TIME_BACKWARDS')
            else:
                time = c['seconds']
                r['status'] = 'OK'
        elif cmd == 'query' and c.get('target') == 'SERVER':
            inv, codes, ordered = M.replay(server)
            r['status'] = 'OK'
            r['equipment'] = inv['eq']
            r['stock'] = inv['st']
            r['operations'] = []
            for o in ordered:
                x = {'op_id': o['op_id'], 'clock': o['clock'],
                     'status': 'ACCEPTED' if codes[o['op_id']] is None else 'REJECTED'}
                if codes[o['op_id']] is not None:
                    x['code'] = codes[o['op_id']]
                r['operations'].append(x)
        else:
            did = c.get('device') if cmd != 'query' else c.get('target')
            if did not in dev:
                reject('NOT_FOUND')
                out.append(r)
                continue
            d = dev[did]
            if cmd == 'device_state':
                if 'network' in c: d['network'] = c['network']
                if 'battery' in c: d['battery'] = c['battery']
                r['status'] = 'OK'
            elif cmd == 'close':
                d['open'] = False; d['errors'] = 0; d['next'] = 0
                r['status'] = 'OK'
            elif cmd == 'open':
                d['open'] = True
                r['status'] = 'OK'
            elif cmd == 'query':
                inv, _, _ = M.replay(d['known'] + d['pending'])
                r.update(status='OK', open=d['open'], clock=d['clock'], equipment=inv['eq'],
                         stock=inv['st'], pending=[o['op_id'] for o in d['pending']],
                         next_retry=d['next'])
            elif cmd == 'operation':
                t = c['type']
                if not d['open']:
                    reject('DEVICE_OFF'); out.append(r); continue
                o = {'device': did, 'type': t}
                if t in ('CONSUME', 'RESTOCK'):
                    q = c.get('quantity')
                    if not (isinstance(q, int) and not isinstance(q, bool) and q >= 1):
                        reject('INVALID_VALUE'); out.append(r); continue
                    o['supply'] = c.get('supply'); o['quantity'] = q
                else:
                    e = parse_qr(c.get('qr'))
                    if e is None:
                        reject('INVALID_QR'); out.append(r); continue
                    o['equipment'] = e
                    if t == 'CHECKOUT':
                        o['user'] = c.get('user')
                o['clock'] = d['clock'] + 1
                o['op_id'] = '%s-%d' % (did, d['counter'] + 1)
                inv, _, _ = M.replay(d['known'] + d['pending'])
                code = M.apply(inv, o)
                if code:
                    reject(code); out.append(r); continue
                if c.get('crash') is True:
                    d['open'] = False; d['errors'] = 0; d['next'] = 0
                    reject('APP_TERMINATED'); out.append(r); continue
                d['clock'] += 1; d['counter'] += 1
                d['pending'].append(o)
                r.update(status='OK', op_id=o['op_id'], clock=o['clock'])
            elif cmd == 'sync':
                if not d['open']:
                    reject('DEVICE_OFF')
                elif time < d['next']:
                    reject('RETRY_TOO_EARLY')
                elif d['network'] == 'NONE':
                    network_error(d); reject('NO_CONNECTION')
                elif d['battery'] < S['battery_threshold']:
                    reject('LOW_BATTERY')
                else:
                    outgoing = list(d['pending']) if d['network'] == 'WIFI' else d['pending'][:S['mobile_batch']]
                    before_ids = [o['op_id'] for o in server]
                    before_codes = dict(server_codes)
                    present = set(before_ids)
                    sent = dups = 0
                    for o in outgoing:
                        if o['op_id'] in present:
                            dups += 1
                        else:
                            server.append(dict(o)); present.add(o['op_id']); sent += 1
                    _, server_codes, ordered = M.replay(server)
                    if c.get('lose_response') is True:
                        network_error(d); reject('RESPONSE_LOST')
                    else:
                        known_ids = set(o['op_id'] for o in d['known'])
                        received = sum(1 for o in server if o['device'] != did and o['op_id'] not in known_ids)
                        out_ids = set(o['op_id'] for o in outgoing)
                        d['pending'] = [o for o in d['pending'] if o['op_id'] not in out_ids]
                        d['known'] = [dict(o) for o in server]
                        d['clock'] = max([d['clock']] + [o['clock'] for o in server])
                        d['errors'] = 0; d['next'] = 0
                        old = set(before_ids)
                        changed = [status_obj(o['op_id'], server_codes[o['op_id']]) for o in ordered
                                   if o['op_id'] in old and before_codes.get(o['op_id'], 'X') != server_codes[o['op_id']]]
                        r.update(status='OK', sent=sent, duplicates=dups, received=received, clock=d['clock'],
                                 remaining=len(d['pending']),
                                 results=[status_obj(o['op_id'], server_codes[o['op_id']]) for o in outgoing],
                                 changed=changed)
        out.append(r)
    return out


if __name__ == '__main__':
    s = json.load(open(sys.argv[1], encoding='utf-8'))
    cs = [json.loads(l) for l in open(sys.argv[2], encoding='utf-8') if l.strip()]
    for r in run(s, cs):
        print(json.dumps(r, ensure_ascii=False, separators=(',', ':')))
