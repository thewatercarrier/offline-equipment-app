#!/usr/bin/env python3
"""Generates the test scenarios; the expected results are computed with the
reference implementation.

Usage: python3 tools/generate_scenarios.py [target_folder]
"""
import json, os, sys, copy
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from reference import run, check_digits

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TARGET = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, 'tests')

# Base setup shared by every scenario.
B = {
    'settings': {'battery_threshold': 20, 'mobile_batch': 2, 'initial_backoff_s': 5, 'max_backoff_s': 40},
    'roles': {'STUDENT': {'max_equipment': 2}, 'RESEARCHER': {'max_equipment': 4}},
    'users': [{'id': 'u1', 'name': 'Alice Carter', 'role': 'STUDENT'},
              {'id': 'u2', 'name': 'Ben Turner', 'role': 'STUDENT'},
              {'id': 'u3', 'name': 'Clara Hughes', 'role': 'RESEARCHER'}],
    'equipment': [{'id': 'E1', 'name': 'STM32 development board'},
                  {'id': 'E2', 'name': 'VR headset'},
                  {'id': 'E3', 'name': 'Raspberry Pi 5'}],
    'supplies': [{'id': 'M1', 'name': 'PLA filament spool', 'stock': 2},
                 {'id': 'M2', 'name': 'microSD card', 'stock': 10}],
    'devices': [{'id': 'T1', 'number': 1, 'name': 'Embedded systems lab tablet'},
                {'id': 'T2', 'number': 2, 'name': '3D printer room tablet'},
                {'id': 'T3', 'number': 3, 'name': 'Basement lab tablet'}],
}


def qr(e, broken=False):
    digits = check_digits(e)
    if broken:
        digits = '%02d' % ((int(digits) + 1) % 100)
    return 'EQP-%s-%s' % (e, digits)


def OP(d, t, **kw):
    c = {'command': 'operation', 'device': d, 'type': t}
    c.update(kw)
    return c


SYNC = lambda d, **kw: dict({'command': 'sync', 'device': d}, **kw)
TIME = lambda s: {'command': 'time', 'seconds': s}
STATE = lambda d, **kw: dict({'command': 'device_state', 'device': d}, **kw)
Q = lambda target: {'command': 'query', 'target': target}
CLOSE = lambda d: {'command': 'close', 'device': d}
OPEN = lambda d: {'command': 'open', 'device': d}

scenarios = {}

# 1) Basic checks and validation order
scenarios['01_basic_checks'] = (B, [
    OP('T9', 'CHECKOUT', qr=qr('E1'), user='u1'),            # NOT_FOUND (device)
    OP('T1', 'CONSUME', supply='M1', quantity=0),            # INVALID_VALUE
    OP('T1', 'CONSUME', supply='M1', quantity=-2),           # INVALID_VALUE
    OP('T1', 'RESTOCK', supply='M1', quantity=1.5),          # INVALID_VALUE
    OP('T1', 'RESTOCK', supply='M1', quantity='3'),          # INVALID_VALUE
    OP('T1', 'RESTOCK', supply='M9', quantity=0),            # INVALID_VALUE, checked before the supply
    OP('T1', 'CONSUME', supply='M9', quantity=1),            # NOT_FOUND (supply)
    OP('T1', 'CHECKOUT', qr='EQP-E1-1', user='u1'),          # QR format
    OP('T1', 'CHECKOUT', qr='eqp-E1-18', user='u1'),         # QR format (lower case)
    OP('T1', 'CHECKOUT', qr='EQP-E-1-18', user='u1'),        # QR format (extra dash)
    OP('T1', 'CHECKOUT', qr=qr('E1', True), user='u1'),      # check digits
    OP('T1', 'CHECKOUT', qr=qr('E9'), user='u1'),            # NOT_FOUND (equipment)
    OP('T1', 'CHECKOUT', qr=qr('E1'), user='u9'),            # NOT_FOUND (user)
    OP('T1', 'RETURN', qr=qr('E1')),                         # NOT_ON_LOAN
    OP('T1', 'CHECKOUT', qr=qr('E1'), user='u1'),            # T1-1 clock 1
    TIME(5), TIME(5), TIME(4),                               # OK, OK, TIME_BACKWARDS
    SYNC('T9'), Q('T9'), CLOSE('T9'), STATE('T9', network='NONE'),  # all NOT_FOUND
    Q('T1'), Q('SERVER'),
])

# 2) Checkout limit and returns
scenarios['02_limit_and_return'] = (B, [
    OP('T1', 'CHECKOUT', qr=qr('E1'), user='u1'),
    OP('T1', 'CHECKOUT', qr=qr('E2'), user='u1'),
    OP('T1', 'CHECKOUT', qr=qr('E3'), user='u1'),            # LIMIT_EXCEEDED (STUDENT: 2)
    OP('T1', 'CHECKOUT', qr=qr('E1'), user='u2'),            # ALREADY_ON_LOAN
    OP('T1', 'CHECKOUT', qr=qr('E1'), user='u1'),            # ALREADY_ON_LOAN (same person)
    OP('T1', 'RETURN', qr=qr('E2')),
    OP('T1', 'CHECKOUT', qr=qr('E3'), user='u1'),            # now under the limit
    OP('T1', 'RETURN', qr=qr('E2')),                         # NOT_ON_LOAN
    OP('T1', 'CHECKOUT', qr=qr('E2'), user='u3'),            # RESEARCHER
    SYNC('T1'),
    Q('T1'), Q('SERVER'),
])

# 3) A chain of rollbacks, and REJECTED -> ACCEPTED changes
scenarios['03_rollback_chain'] = (B, [
    STATE('T3', network='NONE'),
    OP('T3', 'CHECKOUT', qr=qr('E1'), user='u3'),            # T3-1 clock 1 (offline)
    OP('T3', 'RETURN', qr=qr('E1')),                         # T3-2 clock 2
    OP('T1', 'CHECKOUT', qr=qr('E1'), user='u1'),            # T1-1 clock 1
    OP('T1', 'CHECKOUT', qr=qr('E2'), user='u1'),            # T1-2 clock 2
    SYNC('T1'),                                              # both ACCEPTED
    OP('T2', 'CHECKOUT', qr=qr('E3'), user='u1'),            # T2-1 clock 1 (T2 does not yet know u1 has 2 items)
    SYNC('T2'),                                              # T2-1 REJECTED LIMIT_EXCEEDED
    OP('T1', 'RETURN', qr=qr('E1')),                         # T1-3 clock 3
    SYNC('T1'),                                              # T1-3 ACCEPTED
    STATE('T3', network='WIFI'),
    TIME(10),
    SYNC('T3'),                                              # T3-1 goes first: T1-1 REJECTED, ...
    Q('SERVER'),
    Q('T1'), Q('T2'),
    SYNC('T1'), SYNC('T2'), Q('T1'),
])

# 4) Stock race (two offline devices consume the same stock)
scenarios['04_stock_race'] = (B, [
    STATE('T1', network='NONE'), STATE('T2', network='NONE'),
    OP('T1', 'CONSUME', supply='M1', quantity=2),
    OP('T2', 'CONSUME', supply='M1', quantity=1),
    OP('T2', 'CONSUME', supply='M1', quantity=2),            # INSUFFICIENT_STOCK (1 left locally)
    OP('T2', 'RESTOCK', supply='M1', quantity=5),
    OP('T1', 'CONSUME', supply='M1', quantity=1),            # INSUFFICIENT_STOCK (0 left locally)
    STATE('T1', network='WIFI'), STATE('T2', network='WIFI'),
    SYNC('T2'),
    SYNC('T1'),                                              # T1-1 and T2-1 both clock 1: device 1 goes first
    Q('SERVER'), Q('T2'),
    SYNC('T2'), Q('T2'),
])

# 5) Network, battery and exponential backoff, including the cap
scenarios['05_backoff'] = (B, [
    OP('T2', 'CONSUME', supply='M2', quantity=1),
    STATE('T2', network='NONE'),
    SYNC('T2'),                  # error 1 -> 0+5
    Q('T2'),
    TIME(5), SYNC('T2'),         # error 2 -> 5+10=15
    TIME(14), SYNC('T2'),        # RETRY_TOO_EARLY
    TIME(15), SYNC('T2'),        # error 3 -> 15+20=35
    TIME(35), SYNC('T2'),        # error 4 -> 35+40=75
    TIME(75), SYNC('T2'),        # error 5 -> 75+40=115 (cap)
    Q('T2'),
    STATE('T2', network='WIFI', battery=19),
    TIME(115), SYNC('T2'),       # LOW_BATTERY, not counted as an error
    SYNC('T2'),                  # LOW_BATTERY again (not too early)
    STATE('T2', battery=20),
    SYNC('T2'),                  # succeeds (battery equals the threshold)
    Q('T2'),
    STATE('T2', network='NONE', battery=5),
    SYNC('T2'),                  # NO_CONNECTION comes before the battery check; error 1 -> 120
    Q('T2'),
])

# 6) Mobile data batch limit and lost responses
scenarios['06_mobile_and_lost_response'] = (B, [
    STATE('T1', network='MOBILE'),
    OP('T1', 'CONSUME', supply='M2', quantity=1),
    OP('T1', 'CONSUME', supply='M2', quantity=1),
    OP('T1', 'CONSUME', supply='M2', quantity=1),
    OP('T1', 'CONSUME', supply='M2', quantity=1),
    OP('T1', 'CONSUME', supply='M2', quantity=1),
    SYNC('T1', lose_response=True),   # 2 added, error 1 -> 5
    TIME(5),
    SYNC('T1', lose_response=True),   # the same 2 are duplicates, error 2 -> 15
    TIME(15),
    SYNC('T1'),                  # sent 0, duplicates 2, remaining 3
    SYNC('T1'),                  # sent 2, remaining 1
    STATE('T1', network='WIFI'),
    SYNC('T1'),                  # sent 1, remaining 0
    SYNC('T1'),                  # empty sync
    OP('T2', 'RESTOCK', supply='M2', quantity=2),
    SYNC('T2'),                  # received 5
    SYNC('T1'),                  # received 1
    Q('SERVER'),
])

# 7) App lifecycle
scenarios['07_lifecycle'] = (B, [
    OP('T3', 'CHECKOUT', qr=qr('E3'), user='u2'),            # T3-1
    STATE('T3', network='NONE'),
    SYNC('T3'),                                              # error 1 -> 5
    TIME(5), SYNC('T3'),                                     # error 2 -> 15
    TIME(12),
    CLOSE('T3'), CLOSE('T3'),                                # closing twice is also OK
    OP('T3', 'RETURN', qr=qr('E3')),                         # DEVICE_OFF
    OP('T3', 'RETURN', qr='broken'),                         # DEVICE_OFF comes before the QR check
    SYNC('T3'),                                              # DEVICE_OFF
    Q('T3'),                                                 # open false, next retry 0
    OPEN('T3'), OPEN('T3'),
    STATE('T3', network='WIFI'),
    SYNC('T3'),                                              # retries at once: succeeds
    OP('T3', 'RETURN', qr=qr('E3'), crash=True),             # APP_TERMINATED
    Q('T3'),
    OP('T3', 'RETURN', qr=qr('E3')),                         # DEVICE_OFF
    OPEN('T3'),
    OP('T3', 'RETURN', qr=qr('E3'), crash=True),             # crashes again
    OPEN('T3'),
    OP('T3', 'CHECKOUT', qr=qr('E3', True), user='u1', crash=True),  # INVALID_QR (before the crash)
    Q('T3'),                                                 # stays open
    OP('T3', 'RETURN', qr=qr('E3')),                         # T3-2 clock 2
    Q('T3'),
])

# 8) Total order and clock updates
scenarios['08_total_order_clock'] = (B, [
    OP('T2', 'RESTOCK', supply='M1', quantity=1),            # T2-1 clock 1
    OP('T2', 'RESTOCK', supply='M1', quantity=1),            # T2-2 clock 2
    OP('T2', 'RESTOCK', supply='M1', quantity=1),            # T2-3 clock 3
    OP('T2', 'RESTOCK', supply='M1', quantity=1),            # T2-4 clock 4
    OP('T2', 'RESTOCK', supply='M1', quantity=1),            # T2-5 clock 5
    SYNC('T2'),
    OP('T3', 'CONSUME', supply='M1', quantity=3),            # T3 sees stock 2 locally -> INSUFFICIENT_STOCK
    OP('T3', 'CONSUME', supply='M1', quantity=2),            # T3-1 clock 1
    SYNC('T3'),                                              # clock moves up to 5
    OP('T3', 'CONSUME', supply='M1', quantity=1),            # T3-2 clock 6
    OP('T1', 'CONSUME', supply='M1', quantity=2),            # T1-1 clock 1 (stock 2 locally)
    SYNC('T1'),                                              # T1-1 (clock 1, device 1) goes first -> T3-1 REJECTED
    SYNC('T3'),
    Q('SERVER'),
])

# 9) A full day in the lab: everything above, mixed together as it would
#    happen in real use.
scenarios['09_full_day'] = (B, [
    # --- Morning: everything is online
    OP('T1', 'CHECKOUT', qr=qr('E1'), user='u1'),            # Alice takes the STM32 board
    OP('T1', 'CHECKOUT', qr=qr('E2'), user='u2'),            # Ben takes the VR headset
    SYNC('T1'),
    OP('T2', 'CONSUME', supply='M1', quantity=1),            # one PLA spool used in the 3D printer room
    SYNC('T2'),                                              # T2 learns about the two checkouts
    TIME(60),

    # --- Midday: the basement tablet loses its connection
    STATE('T3', network='NONE'),
    OP('T3', 'CHECKOUT', qr=qr('E3'), user='u3'),            # Clara takes the Raspberry Pi (offline, clock 1)
    SYNC('T3'),                                              # NO_CONNECTION, retry in 5s
    TIME(62), SYNC('T3'),                                    # RETRY_TOO_EARLY
    TIME(65), SYNC('T3'),                                    # NO_CONNECTION again, retry in 10s
    OP('T1', 'RETURN', qr=qr('E2')),                         # Ben brings the headset back
    OP('T1', 'CHECKOUT', qr=qr('E3'), user='u1'),            # Alice takes the same Raspberry Pi upstairs
    SYNC('T1'),                                              # accepted for now
    TIME(120),

    # --- Afternoon: the 3D printer room tablet is on mobile data and low on battery
    STATE('T2', network='MOBILE', battery=15),
    OP('T2', 'CONSUME', supply='M2', quantity=2),
    OP('T2', 'RESTOCK', supply='M1', quantity=3),            # a new box of filament arrives
    OP('T2', 'CONSUME', supply='M1', quantity=2),
    SYNC('T2'),                                              # LOW_BATTERY: postponed, not an error
    STATE('T2', battery=60),
    SYNC('T2', lose_response=True),                          # 2 operations reach the server, the answer is lost
    TIME(125),
    SYNC('T2'),                                              # the same 2 come back as duplicates
    SYNC('T2'),                                              # the last one goes out
    OP('T1', 'CONSUME', supply='M2', quantity=1, crash=True),  # the app crashes while saving
    Q('T1'),                                                 # closed, nothing was saved
    OPEN('T1'),
    OP('T1', 'CONSUME', supply='M2', quantity=1),            # saved this time
    SYNC('T1'),
    TIME(300),

    # --- Evening: the basement comes back online and the conflict is resolved
    STATE('T3', network='WIFI'),
    SYNC('T3'),                                              # Clara's checkout (clock 1) comes first:
                                                             # Alice's checkout of the same Pi is rolled back
    SYNC('T1'),                                              # T1 learns about it
    OP('T1', 'CHECKOUT', qr=qr('E3'), user='u1'),            # ALREADY_ON_LOAN: Clara has it
    OP('T3', 'RETURN', qr=qr('E3')),                         # Clara returns the Pi
    SYNC('T3'),
    SYNC('T1'),
    OP('T1', 'CHECKOUT', qr=qr('E3'), user='u1'),            # now Alice can take it
    SYNC('T1'),
    SYNC('T2'), SYNC('T3'),                                  # everyone catches up
    Q('T2'), Q('SERVER'),
])

os.makedirs(TARGET, exist_ok=True)
for name, (setup, commands) in scenarios.items():
    d = os.path.join(TARGET, name)
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, 'setup.json'), 'w', encoding='utf-8') as f:
        json.dump(setup, f, ensure_ascii=False, indent=2)
    with open(os.path.join(d, 'commands.jsonl'), 'w', encoding='utf-8') as f:
        for c in commands:
            f.write(json.dumps(c, ensure_ascii=False, separators=(',', ':')) + '\n')
    with open(os.path.join(d, 'expected.jsonl'), 'w', encoding='utf-8') as f:
        for r in run(copy.deepcopy(setup), commands):
            f.write(json.dumps(r, ensure_ascii=False, separators=(',', ':')) + '\n')
    print(name, len(commands))
