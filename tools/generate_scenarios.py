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
    'settings': {'battery_threshold': 20, 'mobile_batch': 2, 'initial_backoff_s': 5, 'max_backoff_s': 40,
                 'max_clock_skew_s': 300},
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

H = 3600  # one hour in seconds, for readable times

# 1) Basic checks and their order
scenarios['01_basic_checks'] = (B, [
    OP('T9', 'CHECKOUT', qr=qr('E1'), user='u1'),            # NOT_FOUND (device)
    OP('T1', 'CONSUME', supply='M1', quantity=0),            # INVALID_VALUE
    OP('T1', 'CONSUME', supply='M1', quantity=-2),           # INVALID_VALUE
    OP('T1', 'RESTOCK', supply='M1', quantity=1.5),          # INVALID_VALUE
    OP('T1', 'RESTOCK', supply='M1', quantity='3'),          # INVALID_VALUE
    OP('T1', 'RESTOCK', supply='M9', quantity=0),            # INVALID_VALUE, checked before the supply
    OP('T1', 'CONSUME', supply='M9', quantity=1),            # NOT_FOUND (supply)
    OP('T1', 'RECOUNT', supply='M1', quantity=-1),           # INVALID_VALUE
    OP('T1', 'CHECKOUT', qr='EQP-E1-1', user='u1'),          # QR format
    OP('T1', 'CHECKOUT', qr='eqp-E1-18', user='u1'),         # QR format (lower case)
    OP('T1', 'CHECKOUT', qr='EQP-E-1-18', user='u1'),        # QR format (extra dash)
    OP('T1', 'CHECKOUT', qr=qr('E1', True), user='u1'),      # check digits
    OP('T1', 'CHECKOUT', qr=qr('E9'), user='u1'),            # NOT_FOUND (equipment)
    OP('T1', 'CHECKOUT', qr=qr('E1'), user='u9'),            # NOT_FOUND (user)
    OP('T1', 'RESOLVE', ref='T1-1/DOUBLE_CHECKOUT'),         # NOT_FOUND (no such flag)
    OP('T1', 'RETURN', qr=qr('E1')),                         # WARNING NOT_ON_LOAN, nothing saved
    OP('T1', 'CHECKOUT', qr=qr('E1'), user='u1'),            # T1-1
    OP('T1', 'RECOUNT', supply='M1', quantity=0),            # T1-2: a recount may be zero
    TIME(5), TIME(5), TIME(4),                               # OK, OK, TIME_BACKWARDS
    SYNC('T9'), Q('T9'), CLOSE('T9'), STATE('T9', network='NONE'),  # all NOT_FOUND
    Q('T1'), SYNC('T1'), Q('SERVER'),
])

# 2) Checkout limit, warnings and "Save anyway"
scenarios['02_limit_and_warnings'] = (B, [
    OP('T1', 'CHECKOUT', qr=qr('E1'), user='u1'),
    OP('T1', 'CHECKOUT', qr=qr('E2'), user='u1'),
    OP('T1', 'CHECKOUT', qr=qr('E3'), user='u1'),            # LIMIT_EXCEEDED (STUDENT: 2): blocked
    OP('T1', 'CHECKOUT', qr=qr('E3'), user='u1', force=True),  # still blocked: the limit is a lab rule
    OP('T1', 'CHECKOUT', qr=qr('E1'), user='u2'),            # WARNING ALREADY_ON_LOAN
    OP('T1', 'CHECKOUT', qr=qr('E1'), user='u2', force=True),  # saved: Ben really has it now
    Q('T1'),                                                 # E1 shows Ben, flag T1-3/DOUBLE_CHECKOUT
    OP('T1', 'RETURN', qr=qr('E2')),
    OP('T1', 'RETURN', qr=qr('E2')),                         # WARNING NOT_ON_LOAN
    OP('T1', 'RETURN', qr=qr('E2'), force=True),             # saved, flag RETURN_NOT_ON_LOAN
    OP('T1', 'CHECKOUT', qr=qr('E2'), user='u3'),            # RESEARCHER
    SYNC('T1'),
    Q('T1'), Q('SERVER'),
])

# 3) Conflicting checkouts on two offline tablets: ordered by real time,
#    flagged, then resolved by the lab manager
scenarios['03_conflicts_and_flags'] = (B, [
    STATE('T3', network='NONE'),
    TIME(10 * H),
    OP('T3', 'CHECKOUT', qr=qr('E1'), user='u3'),            # 10:00 Clara takes E1 in the basement
    TIME(14 * H),
    OP('T1', 'CHECKOUT', qr=qr('E1'), user='u1'),            # 14:00 Alice takes E1 upstairs
    SYNC('T1'),                                              # no flag yet: nobody knows about Clara
    STATE('T3', network='WIFI'),
    TIME(17 * H),
    SYNC('T3'),                                              # Clara's checkout goes first (10:00):
                                                             # flag T1-1/DOUBLE_CHECKOUT, E1 shows Alice
    SYNC('T1'),                                              # T1 sees the new flag too
    Q('SERVER'),
    OP('T1', 'RESOLVE', ref='T1-1/DOUBLE_CHECKOUT'),         # manager confirms: Alice has it
    OP('T1', 'RESOLVE', ref='T1-1/DOUBLE_CHECKOUT'),         # NOT_FOUND: already resolved locally
    SYNC('T1'),                                              # flag closed
    SYNC('T3'),                                              # T3 sees it closed
    # A second conflict, fixed instead of confirmed
    STATE('T2', network='NONE'),
    OP('T2', 'CHECKOUT', qr=qr('E2'), user='u2'),            # Ben takes E2 (offline)
    OP('T3', 'CHECKOUT', qr=qr('E2'), user='u3'),            # Clara takes E2 (later)
    SYNC('T3'),
    STATE('T2', network='WIFI'),
    TIME(18 * H),
    SYNC('T2'),                                              # flag T3-2/DOUBLE_CHECKOUT, E2 shows Clara
    OP('T2', 'RESOLVE', ref='T3-2/DOUBLE_CHECKOUT', equipment='E2', user='u2'),  # fix: Ben really has it
    SYNC('T2'),                                              # closed, and no new flag
    SYNC('T3'),
    Q('SERVER'),
])

# 4) Stock race: two offline tablets use the same stock; a recount fixes it
scenarios['04_stock_race'] = (B, [
    STATE('T1', network='NONE'), STATE('T2', network='NONE'),
    TIME(60),
    OP('T1', 'CONSUME', supply='M1', quantity=2),            # T1 thinks 0 are left
    TIME(120),
    OP('T2', 'CONSUME', supply='M1', quantity=1),            # T2 thinks 1 is left
    OP('T2', 'CONSUME', supply='M1', quantity=2),            # WARNING INSUFFICIENT_STOCK
    OP('T2', 'CONSUME', supply='M1', quantity=2, force=True),  # used anyway: T2 locally at -1
    Q('T2'),                                                 # flag T2-2/NEGATIVE_STOCK locally
    STATE('T1', network='WIFI'), STATE('T2', network='WIFI'),
    SYNC('T2'),
    SYNC('T1'),                                              # now -3: flags T2-1 and T2-2 NEGATIVE_STOCK
    Q('SERVER'),
    TIME(180),
    OP('T1', 'RESOLVE', ref='T2-1/NEGATIVE_STOCK', supply='M1', quantity=-1),  # INVALID_VALUE
    OP('T1', 'RESOLVE', ref='T2-1/NEGATIVE_STOCK', supply='M1', quantity=0),   # fix: the shelf is empty
    OP('T1', 'RESOLVE', ref='T2-2/NEGATIVE_STOCK'),          # confirm the other one
    OP('T1', 'RESTOCK', supply='M1', quantity=5),
    SYNC('T1'),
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
    SYNC('T1', lose_response=True),   # 2 recorded, error 1 -> 5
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
    OP('T3', 'RETURN', qr=qr('E3')),                         # T3-2
    Q('T3'),
    SYNC('T3'),
    {'command': 'reset', 'device': 'T3'},                    # the tablet's local data is deleted
    Q('T3'),                                                 # counter and clock back to zero
    SYNC('T3'),                                              # the log brings the counter back to 2
    OP('T3', 'CHECKOUT', qr=qr('E3'), user='u2'),            # T3-3, not T3-1: no id is reused
    SYNC('T3'),                                              # recorded, not a duplicate
])

# 8) Hybrid logical clock: same millisecond, a clock that goes back,
#    and a tablet whose clock is an hour ahead
scenarios['08_hlc_and_clock_skew'] = (B, [
    TIME(100),
    OP('T1', 'RESTOCK', supply='M1', quantity=1),            # (100000, 0)
    OP('T1', 'RESTOCK', supply='M1', quantity=1),            # same ms -> (100000, 1)
    STATE('T1', clock_offset_s=-50),                         # T1's clock jumps back 50 s
    OP('T1', 'RESTOCK', supply='M1', quantity=1),            # still goes up: (100000, 2)
    SYNC('T1'),
    STATE('T2', clock_offset_s=2 * H),                       # T2's clock is 2 hours ahead
    TIME(200),
    OP('T2', 'CONSUME', supply='M1', quantity=1),            # at = 7400000
    OP('T3', 'CONSUME', supply='M1', quantity=1),            # at = 200000
    SYNC('T2'),                                              # received at 200000: CLOCK_AHEAD,
                                                             # ordered at 200000, not 2 h later
                                                             # T2's own clock is pulled back as well
    SYNC('T3'),                                              # T3's clock is not dragged forward
    TIME(201),
    OP('T3', 'CONSUME', supply='M1', quantity=1),            # (201000, 0)
    SYNC('T3'),
    Q('SERVER'),
    TIME(300),
    OP('T2', 'RESTOCK', supply='M1', quantity=1),            # the wall clock is still wrong: flagged again
    STATE('T2', clock_offset_s=0),                           # someone fixes the tablet's clock
    SYNC('T2'),                                              # T2-2/CLOCK_AHEAD; T2's clock pulled back again
    OP('T2', 'RESOLVE', ref='T2-1/CLOCK_AHEAD'),             # at = 300000: no new flag
    OP('T2', 'RESOLVE', ref='T2-2/CLOCK_AHEAD'),
    SYNC('T2'),
    Q('T2'),
])

# 9) A full day in the lab: everything above, mixed together as it would
#    happen in real use.
scenarios['09_full_day'] = (B, [
    # --- Morning: everything is online
    TIME(9 * H),
    OP('T1', 'CHECKOUT', qr=qr('E1'), user='u1'),            # Alice takes the STM32 board
    OP('T1', 'CHECKOUT', qr=qr('E2'), user='u2'),            # Ben takes the VR headset
    SYNC('T1'),
    OP('T2', 'CONSUME', supply='M1', quantity=1),            # one PLA spool used in the 3D printer room
    SYNC('T2'),                                              # T2 learns about the two checkouts

    # --- Late morning: the basement tablet loses its connection
    TIME(10 * H),
    STATE('T3', network='NONE'),
    OP('T3', 'CHECKOUT', qr=qr('E3'), user='u3'),            # 10:00 Clara takes the Raspberry Pi (offline)
    SYNC('T3'),                                              # NO_CONNECTION, retry in 5 s
    TIME(10 * H + 2), SYNC('T3'),                            # RETRY_TOO_EARLY
    TIME(10 * H + 5), SYNC('T3'),                            # NO_CONNECTION again, retry in 10 s
    TIME(14 * H),
    OP('T1', 'RETURN', qr=qr('E2')),                         # Ben brings the headset back
    OP('T1', 'CHECKOUT', qr=qr('E3'), user='u1'),            # 14:00 Alice takes the same Raspberry Pi
    SYNC('T1'),

    # --- Afternoon: the 3D printer room tablet is on mobile data and low on battery
    TIME(15 * H),
    STATE('T2', network='MOBILE', battery=15),
    OP('T2', 'CONSUME', supply='M2', quantity=2),
    OP('T2', 'RESTOCK', supply='M1', quantity=3),            # a new box of filament arrives
    OP('T2', 'CONSUME', supply='M1', quantity=5),            # WARNING: T2 thinks only 4 are left
    OP('T2', 'CONSUME', supply='M1', quantity=4),
    SYNC('T2'),                                              # LOW_BATTERY: postponed, not an error
    STATE('T2', battery=60),
    SYNC('T2', lose_response=True),                          # 2 operations reach the server, the answer is lost
    TIME(15 * H + 5),
    SYNC('T2'),                                              # the same 2 come back as duplicates
    SYNC('T2'),                                              # the last one goes out
    OP('T1', 'CONSUME', supply='M2', quantity=1, crash=True),  # the app crashes while saving
    Q('T1'),                                                 # closed, nothing was saved
    OPEN('T1'),
    OP('T1', 'CONSUME', supply='M2', quantity=1),            # saved this time
    SYNC('T1'),

    # --- Evening: the basement comes back online
    TIME(18 * H),
    STATE('T3', network='WIFI'),
    SYNC('T3'),                                              # Clara's checkout (10:00) goes first: flag
                                                             # T1-4/DOUBLE_CHECKOUT, the Pi shows Alice
    SYNC('T1'),                                              # T1 sees the flag
    OP('T1', 'RESOLVE', ref='T1-4/DOUBLE_CHECKOUT'),         # the manager checks: Clara had handed
                                                             # the Pi to Alice, so it is with Alice
    SYNC('T1'),
    SYNC('T3'), SYNC('T2'),                                  # everyone catches up
    Q('T3'), Q('SERVER'),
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
