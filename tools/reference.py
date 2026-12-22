"""Independent reference implementation (Python).

This is a TEST TOOL only: it is used to compare the Dart engine's output on
random scenarios (differential testing) and to compute the expected results
of the test scenarios. The real engine is written in Dart (core/).
It is written separately from the Dart code, from the rules in SPEC.md.
"""
import json, re, sys

QR_RE = re.compile(r'^EQP-([A-Za-z0-9]+)-(\d{2})$')
WARNINGS = ('ALREADY_ON_LOAN', 'NOT_ON_LOAN', 'INSUFFICIENT_STOCK')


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


def order_time(o):
    r = o.get('received_at')
    return o['at'] if r is None or o['at'] <= r else r


def flag_id(f):
    return '%s/%s' % (f['op_id'], f['kind'])


class Model:
    def __init__(self, s):
        self.settings = s['settings']
        self.skew_ms = round(self.settings.get('max_clock_skew_s', 300) * 1000)
        self.roles = s['roles']
        self.users = {u['id']: u for u in s['users']}
        self.equipment = [e['id'] for e in s['equipment']]
        self.supplies = [(x['id'], x['stock']) for x in s['supplies']]
        self.devices = {d['id']: d for d in s['devices']}

    def sort(self, ops):
        return sorted(ops, key=lambda o: (order_time(o), o['at'], o['seq'],
                                          self.devices[o['device']]['number']))

    def replay(self, ops):
        eq = {e: None for e in self.equipment}
        st = dict(self.supplies)
        ordered = self.sort(ops)
        flags = []
        resolved = {o['ref'] for o in ordered if o['type'] == 'RESOLVE' and o.get('ref') is not None}
        for o in ordered:
            if o.get('received_at') is not None and o['at'] - o['received_at'] > self.skew_ms:
                flags.append({'kind': 'CLOCK_AHEAD', 'op_id': o['op_id'], 'device': o['device']})
            t = o['type']
            if t == 'CHECKOUT':
                e, u = o.get('equipment'), o.get('user')
                if e not in eq or u not in self.users:
                    continue
                prev = eq[e]
                if prev is not None and prev != u:
                    flags.append({'kind': 'DOUBLE_CHECKOUT', 'op_id': o['op_id'], 'equipment': e,
                                  'user': u, 'previous_user': prev})
                eq[e] = u
                held = sum(1 for v in eq.values() if v == u)
                if held > self.roles[self.users[u]['role']]['max_equipment']:
                    flags.append({'kind': 'OVER_LIMIT', 'op_id': o['op_id'], 'user': u, 'value': held})
            elif t == 'RETURN':
                e = o.get('equipment')
                if e not in eq:
                    continue
                if eq[e] is None:
                    flags.append({'kind': 'RETURN_NOT_ON_LOAN', 'op_id': o['op_id'], 'equipment': e})
                eq[e] = None
            elif t == 'CONSUME':
                x = o.get('supply')
                if x not in st:
                    continue
                st[x] -= o['quantity']
                if st[x] < 0:
                    flags.append({'kind': 'NEGATIVE_STOCK', 'op_id': o['op_id'], 'supply': x, 'value': st[x]})
            elif t == 'RESTOCK':
                x = o.get('supply')
                if x in st:
                    st[x] += o['quantity']
            elif t == 'RECOUNT':
                x = o.get('supply')
                if x in st:
                    st[x] = o['quantity']
            elif t == 'RESOLVE':
                # a correction carried by the resolution; raises no flags
                e = o.get('equipment')
                if e is not None and e in eq:
                    u = o.get('user')
                    eq[e] = u if u in self.users else None
                x = o.get('supply')
                if x is not None and x in st:
                    st[x] = o['quantity']
        for f in flags:
            if flag_id(f) in resolved:
                f['resolved'] = True
        return {'eq': eq, 'st': st}, ordered, flags

    def check(self, inv, flags, o):
        t = o['type']
        eq, st = inv['eq'], inv['st']
        if t == 'CHECKOUT':
            e, u = o.get('equipment'), o.get('user')
            if e not in eq or u not in self.users:
                return 'NOT_FOUND'
            holder = eq[e]
            held = sum(1 for v in eq.values() if v == u) - (1 if holder == u else 0)
            if held >= self.roles[self.users[u]['role']]['max_equipment']:
                return 'LIMIT_EXCEEDED'
            if holder is not None:
                return 'ALREADY_ON_LOAN'
        elif t == 'RETURN':
            e = o.get('equipment')
            if e not in eq:
                return 'NOT_FOUND'
            if eq[e] is None:
                return 'NOT_ON_LOAN'
        elif t == 'CONSUME':
            x = o.get('supply')
            if x not in st:
                return 'NOT_FOUND'
            if st[x] < o['quantity']:
                return 'INSUFFICIENT_STOCK'
        elif t in ('RESTOCK', 'RECOUNT'):
            if o.get('supply') not in st:
                return 'NOT_FOUND'
        elif t == 'RESOLVE':
            ids = {flag_id(f) for f in flags if not f.get('resolved')}
            if o.get('ref') not in ids:
                return 'NOT_FOUND'
            if o.get('equipment') is not None and o['equipment'] not in eq:
                return 'NOT_FOUND'
            if o.get('user') is not None and o['user'] not in self.users:
                return 'NOT_FOUND'
            if o.get('supply') is not None and o['supply'] not in st:
                return 'NOT_FOUND'
        return None


def flag_json(f):
    out = {'id': flag_id(f), 'kind': f['kind'], 'op_id': f['op_id']}
    for k in ('equipment', 'supply', 'user', 'previous_user', 'value', 'device'):
        if k in f:
            out[k] = f[k]
    if f.get('resolved'):
        out['resolved'] = True
    return out


def run(setup, commands):
    M = Model(setup)
    S = M.settings
    time = 0
    offset = {}
    dev = {}
    for did in M.devices:
        dev[did] = dict(open=True, network='WIFI', battery=100, clock=(0, -1), counter=0,
                        pending=[], known=[], errors=0, next=0)
    server = []
    out = []

    def now_ms():
        return round(time * 1000)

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
            inv, ordered, flags = M.replay(server)
            r.update(status='OK', equipment=inv['eq'], stock=inv['st'],
                     operations=[{'op_id': o['op_id'], 'at': o['at'], 'seq': o['seq'],
                                  'received_at': o.get('received_at')} for o in ordered],
                     flags=[flag_json(f) for f in flags])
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
                if 'clock_offset_s' in c: offset[did] = c['clock_offset_s']
                r['status'] = 'OK'
            elif cmd == 'close':
                d['open'] = False; d['errors'] = 0; d['next'] = 0
                r['status'] = 'OK'
            elif cmd == 'open':
                d['open'] = True
                r['status'] = 'OK'
            elif cmd == 'reset':
                d.update(clock=(0, -1), counter=0, pending=[], known=[], errors=0, next=0)
                r['status'] = 'OK'
            elif cmd == 'query':
                inv, _, flags = M.replay(d['known'] + d['pending'])
                r.update(status='OK', open=d['open'], clock={'at': d['clock'][0], 'seq': d['clock'][1]},
                         equipment=inv['eq'], stock=inv['st'],
                         pending=[o['op_id'] for o in d['pending']], next_retry=d['next'],
                         open_flags=[flag_id(f) for f in flags if not f.get('resolved')])
            elif cmd == 'operation':
                t = c['type']
                if not d['open']:
                    reject('DEVICE_OFF'); out.append(r); continue
                o = {'op_id': '%s-%d' % (did, d['counter'] + 1), 'device': did}
                if t in ('CONSUME', 'RESTOCK', 'RECOUNT'):
                    q = c.get('quantity')
                    low = 0 if t == 'RECOUNT' else 1
                    if not (isinstance(q, int) and not isinstance(q, bool) and q >= low):
                        reject('INVALID_VALUE'); out.append(r); continue
                elif t in ('CHECKOUT', 'RETURN'):
                    e = parse_qr(c.get('qr'))
                    if e is None:
                        reject('INVALID_QR'); out.append(r); continue
                elif t == 'RESOLVE' and c.get('supply') is not None:
                    q = c.get('quantity')
                    if not (isinstance(q, int) and not isinstance(q, bool) and q >= 0):
                        reject('INVALID_VALUE'); out.append(r); continue
                now = round(time * 1000) + round(offset.get(did, 0) * 1000)
                L = d['clock']
                at, seq = (now, 0) if now > L[0] else (L[0], L[1] + 1)
                o['at'] = at; o['seq'] = seq; o['type'] = t
                if t in ('CHECKOUT', 'RETURN'):
                    o['equipment'] = e
                if t == 'CHECKOUT':
                    o['user'] = c.get('user')
                if t in ('CONSUME', 'RESTOCK', 'RECOUNT'):
                    o['supply'] = c.get('supply'); o['quantity'] = q
                if t == 'RESOLVE':
                    if c.get('equipment') is not None:
                        o['equipment'] = c['equipment']
                        if c.get('user') is not None:
                            o['user'] = c['user']
                    if c.get('supply') is not None:
                        o['supply'] = c['supply']; o['quantity'] = q
                    o['ref'] = c.get('ref')
                inv, _, flags = M.replay(d['known'] + d['pending'])
                code = M.check(inv, flags, o)
                if code is not None:
                    if code in WARNINGS:
                        if c.get('force') is not True:
                            r.update(status='WARNING', code=code); out.append(r); continue
                    else:
                        reject(code); out.append(r); continue
                if c.get('crash') is True:
                    d['open'] = False; d['errors'] = 0; d['next'] = 0
                    reject('APP_TERMINATED'); out.append(r); continue
                d['counter'] += 1
                d['clock'] = max(d['clock'], (at, seq))
                d['pending'].append(o)
                r.update(status='OK', op_id=o['op_id'], at=at, seq=seq)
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
                    present = {o['op_id'] for o in server}
                    sent = dups = 0
                    results = []
                    for o in outgoing:
                        if o['op_id'] in present:
                            dups += 1
                            results.append({'op_id': o['op_id'], 'status': 'DUPLICATE'})
                        else:
                            x = dict(o); x['received_at'] = now_ms()
                            server.append(x); present.add(o['op_id']); sent += 1
                            results.append({'op_id': o['op_id'], 'status': 'RECORDED'})
                    if c.get('lose_response') is True:
                        network_error(d); reject('RESPONSE_LOST')
                    else:
                        _, before_ordered, before_flags = M.replay(d['known'])
                        before = [flag_id(f) for f in before_flags if not f.get('resolved')]
                        known_ids = {o['op_id'] for o in d['known']}
                        received = sum(1 for o in server if o['device'] != did and o['op_id'] not in known_ids)
                        out_ids = {o['op_id'] for o in outgoing}
                        d['pending'] = [o for o in d['pending'] if o['op_id'] not in out_ids]
                        d['known'] = [dict(o) for o in server]
                        for o in server:
                            if o['device'] == did:
                                d['counter'] = max(d['counter'], int(o['op_id'].rsplit('-', 1)[1]))
                        _, _, after_flags = M.replay(d['known'])
                        open_now = [flag_id(f) for f in after_flags if not f.get('resolved')]
                        opened = [i for i in open_now if i not in before]
                        closed = [i for i in before if i not in open_now]
                        if d['clock'][0] - now_ms() > M.skew_ms:
                            d['clock'] = (0, -1)
                        for o in server:
                            d['clock'] = max(d['clock'], (order_time(o), o['seq']))
                        d['errors'] = 0; d['next'] = 0
                        r.update(status='OK', sent=sent, duplicates=dups, received=received,
                                 clock={'at': d['clock'][0], 'seq': d['clock'][1]},
                                 remaining=len(d['pending']), results=results,
                                 flags_opened=opened, flags_closed=closed)
        out.append(r)
    return out


if __name__ == '__main__':
    s = json.load(open(sys.argv[1], encoding='utf-8'))
    cs = [json.loads(l) for l in open(sys.argv[2], encoding='utf-8') if l.strip()]
    for r in run(s, cs):
        print(json.dumps(r, ensure_ascii=False, separators=(',', ':')))
