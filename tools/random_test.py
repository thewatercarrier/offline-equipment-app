#!/usr/bin/env python3
"""Differential test: generates random command files, runs both the Dart
engine (through the run script) and the independent Python reference, and
compares them line by line.

Usage: python3 tools/random_test.py [runs] [seed]
"""
import json, os, random, subprocess, sys, tempfile, copy
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from reference import run, check_digits

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCRIPT = os.path.join(ROOT, 'run.bat' if os.name == 'nt' else 'run.sh')


def make_setup(r):
    return {
        'settings': {'battery_threshold': r.choice([10, 20, 50]), 'mobile_batch': r.choice([1, 2, 3]),
                     'initial_backoff_s': r.choice([1, 3, 5]), 'max_backoff_s': r.choice([8, 20, 40]),
                     'max_clock_skew_s': r.choice([5, 60, 300])},
        'roles': {'STUDENT': {'max_equipment': r.choice([1, 2])},
                  'RESEARCHER': {'max_equipment': r.choice([2, 3])}},
        'users': [{'id': 'u1', 'name': 'Alice', 'role': 'STUDENT'},
                  {'id': 'u2', 'name': 'Ben', 'role': 'STUDENT'},
                  {'id': 'u3', 'name': 'Clara', 'role': 'RESEARCHER'}],
        'equipment': [{'id': e, 'name': e} for e in ['E1', 'E2', 'E3', 'RPI5', 'vr7']],
        'supplies': [{'id': 'M1', 'name': 'PLA', 'stock': r.randint(0, 4)},
                     {'id': 'M2', 'name': 'SD', 'stock': r.randint(0, 10)}],
        # device numbers differ from id order (to exercise the total order)
        'devices': [{'id': 'T1', 'number': 3, 'name': 'a'}, {'id': 'T2', 'number': 1, 'name': 'b'},
                    {'id': 'T3', 'number': 2, 'name': 'c'}],
    }


def make_command(r, time):
    d = r.choice(['T1', 'T2', 'T3', 'T3', 'T9'] if r.random() < 0.05 else ['T1', 'T2', 'T3'])
    x = r.random()
    if x < 0.45:
        t = r.choice(['CHECKOUT', 'CHECKOUT', 'RETURN', 'RETURN', 'CONSUME', 'RESTOCK', 'RECOUNT', 'RESOLVE', 'RESOLVE'])
        c = {'command': 'operation', 'device': d, 'type': t}
        if t in ('CHECKOUT', 'RETURN'):
            e = r.choice(['E1', 'E2', 'E3', 'RPI5', 'vr7', 'E9'])
            q = 'EQP-%s-%s' % (e, check_digits(e))
            if r.random() < 0.07:
                q = r.choice(['EQP-%s-%02d' % (e, (int(check_digits(e)) + 3) % 100), 'EQP-E1', 'XYZ', 'EQP--18'])
            c['qr'] = q
            if t == 'CHECKOUT':
                c['user'] = r.choice(['u1', 'u2', 'u3', 'u3', 'u9'] if r.random() < 0.1 else ['u1', 'u2', 'u3'])
        elif t == 'RESOLVE':
            # Aim at flags that are likely to exist, so resolving is exercised.
            c['ref'] = '%s-%d/%s' % (r.choice(['T1', 'T2', 'T3']), r.randint(1, 3),
                                     r.choice(['RETURN_NOT_ON_LOAN', 'RETURN_NOT_ON_LOAN', 'DOUBLE_CHECKOUT',
                                               'NEGATIVE_STOCK', 'CLOCK_AHEAD', 'OVER_LIMIT']))
            k = r.random()
            if k < 0.25:    # correction: who really has an item (or nobody)
                c['equipment'] = r.choice(['E1', 'E2', 'E3', 'RPI5', 'vr7', 'E9'])
                if r.random() < 0.7:
                    c['user'] = r.choice(['u1', 'u2', 'u3', 'u9'])
            elif k < 0.45:  # correction: counted stock
                c['supply'] = r.choice(['M1', 'M2', 'M3'])
                c['quantity'] = r.choice([0, 1, 3, -1, 2.5])
        else:
            c['supply'] = r.choice(['M1', 'M2', 'M1', 'M3'])
            c['quantity'] = r.choice([1, 1, 2, 3, 0, -1, 1.5]) if r.random() < 0.15 else r.choice([1, 1, 2, 3])
        if r.random() < 0.5:
            c['force'] = True
        if r.random() < 0.06:
            c['crash'] = True
        return c, time
    if x < 0.68:
        c = {'command': 'sync', 'device': d}
        if r.random() < 0.12:
            c['lose_response'] = True
        return c, time
    if x < 0.80:
        c = {'command': 'device_state', 'device': d}
        if r.random() < 0.8:
            c['network'] = r.choice(['WIFI', 'MOBILE', 'NONE'])
        if r.random() < 0.4:
            c['battery'] = r.choice([5, 15, 20, 30, 50, 100])
        if r.random() < 0.15:
            c['clock_offset_s'] = r.choice([0, 0, -30, 10, 120, 3600])
        return c, time
    if x < 0.90:
        new = time + r.choice([0, 1, 2, 5, 10, 30]) if r.random() > 0.05 else time - 1
        return {'command': 'time', 'seconds': new}, max(time, new)
    if x < 0.95:
        return {'command': r.choice(['close', 'open', 'open', 'reset']), 'device': d}, time
    return {'command': 'query', 'target': r.choice(['SERVER', d])}, time


def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 200
    seed = int(sys.argv[2]) if len(sys.argv) > 2 else 1
    failed = 0
    with tempfile.TemporaryDirectory() as tmp:
        for i in range(n):
            r = random.Random(seed * 100000 + i)
            setup = make_setup(r)
            cs, t = [], 0
            for _ in range(r.randint(20, 120)):
                c, t = make_command(r, t)
                cs.append(c)
            cs.append({'command': 'query', 'target': 'SERVER'})
            sp, cp = os.path.join(tmp, 's.json'), os.path.join(tmp, 'c.jsonl')
            json.dump(setup, open(sp, 'w', encoding='utf-8'), ensure_ascii=False)
            with open(cp, 'w', encoding='utf-8') as f:
                for c in cs:
                    f.write(json.dumps(c, ensure_ascii=False) + '\n')
            p = subprocess.run([SCRIPT, sp, cp], capture_output=True)
            dart = [json.loads(s) for s in p.stdout.decode('utf-8').splitlines() if s.strip()]
            ref = run(copy.deepcopy(setup), cs)
            if dart != ref:
                failed += 1
                for j, (a, e) in enumerate(zip(dart, ref)):
                    if a != e:
                        print('Run %d, line %d\n  command  : %s\n  dart     : %s\n  reference: %s'
                              % (i, j + 1, json.dumps(cs[j]), json.dumps(a), json.dumps(e)))
                        break
                else:
                    print('Run %d: line counts differ (%d / %d)' % (i, len(dart), len(ref)), p.stderr.decode()[:500])
                if failed >= 5:
                    break
    print('%d of %d runs differed' % (failed, i + 1))
    sys.exit(1 if failed else 0)


if __name__ == '__main__':
    main()
