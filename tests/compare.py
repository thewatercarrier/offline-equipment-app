#!/usr/bin/env python3
"""Runs every scenario under tests/ through the run script and compares the
output with expected.jsonl field by field (extra fields are not errors).

Usage: python3 tests/compare.py [scenario_folder ...]
Each scenario folder holds setup.json, commands.jsonl and expected.jsonl.
"""
import json
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TESTS = os.path.join(ROOT, 'tests')
SCRIPT = [os.path.join(ROOT, 'run.bat')] if os.name == 'nt' else [os.path.join(ROOT, 'run.sh')]


def scenario(folder):
    path = lambda name: os.path.join(folder, name)
    p = subprocess.run(SCRIPT + [path('setup.json'), path('commands.jsonl')],
                       capture_output=True)
    if p.returncode != 0:
        print('  ERROR:', p.stderr.decode('utf-8', 'replace'))
        return 0, 1
    produced = [json.loads(s) for s in p.stdout.decode('utf-8').splitlines() if s.strip()]
    with open(path('expected.jsonl'), encoding='utf-8') as f:
        expected = [json.loads(s) for s in f if s.strip()]
    passed = 0
    for i, e in enumerate(expected):
        got = produced[i] if i < len(produced) else {}
        diff = [k for k in e if got.get(k, object()) != e[k]]
        if diff:
            print('  line %d differs in %s' % (e.get('line', i + 1), diff))
            print('    expected:', json.dumps(e, ensure_ascii=False))
            print('    got:     ', json.dumps(got, ensure_ascii=False))
        else:
            passed += 1
    return passed, len(expected)


def main():
    folders = sys.argv[1:] or sorted(
        os.path.join(TESTS, d) for d in os.listdir(TESTS)
        if os.path.isfile(os.path.join(TESTS, d, 'expected.jsonl')))
    total_passed = total = 0
    for f in folders:
        p, t = scenario(f)
        total_passed += p
        total += t
        print('%-30s %3d / %3d %s' % (os.path.basename(f), p, t, 'OK' if p == t else 'FAIL'))
    print('Total: %d / %d' % (total_passed, total))
    sys.exit(0 if total_passed == total else 1)


if __name__ == '__main__':
    main()
