import re, os, json
from datetime import datetime as D

def t(s):
    return D.strptime(s, '%Y-%m-%dT%H:%M:%SZ')

runs = {l.split('\t')[0]: l.rstrip('\n').split('\t') for l in open('runs.tsv')}
rows = []
# The worker count each leg runs with, from compose-integration-matrix.nupp: its
# `jobs`, where 0 is one per core (4 on both runners) and gates run one.
WORKERS = {}
for title, n in [('native gates', 1), ('native core', 2), ('worker channels', 1), ('shared', 4), ('shared cases', 1),
                 ('isolated', 2), ('bundle cases', 2), ('shell', 4), ('shell cases', 1)]:
    WORKERS[('Linux arm64', title)] = n
for title, n in [('shell', 2), ('shell cases', 1), ('native gates', 1), ('native preflight', 2), ('runner', 2),
                 ('worker channels', 1), ('shared', 4), ('shared cases', 1), ('isolated', 4), ('bundle cases', 2)]:
    WORKERS[('Windows x64', title)] = n
for rid in ['48590140216', '48559911149']:
    r = runs[rid]
    pr = re.search(r'pr-(\d+)', r[2]).group(1)
    for l in open(f'jobs/{rid}.json'):
        f = l.rstrip('\n').split('\t')
        if f[1] != 'success' or not re.match(r'^(Linux arm64|Windows x64|macOS arm64) / ', f[0]):
            continue
        log = open(f'logs/{f[6]}.log', errors='replace').read()
        timings = re.findall(r'Timing: ([\d.]+)s wall, ([\d.]+)s of suite work', log)
        workers = re.findall(r'(\d+) (?:Nupp worker shards|\w+ process workers|core processes)', log)
        workers += re.findall(r'across (\d+) (?:process workers|core processes)', log)
        lows = [int(x) for x in re.findall(r'available \(lowest (\d+)\)', log)]
        totals = re.findall(r'memory \d+ of (\d+) MB', log)
        swaps = [int(x) for x in re.findall(r'swap (\d+) of \d+ MB used', log)]
        tests = re.findall(r'(\d+) tests, (\d+) passed', log)
        hits = len(re.findall(r'Cache restored from key', log))
        missed = sorted({re.sub(r'-v\d+$', '', k.split('-Linux')[0].split('-Windows')[0].split('-macOS')[0]) for k in re.findall(r'Cache not found for input keys: (\S+)', log)})
        misses = ','.join(missed) or 'none'
        timing_hist = 'restored' if re.search(r'suite-history|timing history restored|Cache restored from key: nupp-suite-timings', log) else 'none'
        dur = (t(f[4]) - t(f[3])).total_seconds() / 60
        rows.append({
            'run': rid, 'pr': pr, 'leg': f[0], 'job': f[6],
            'minutes': round(dur, 1),
            'workers': WORKERS[(f[0].split(' / ')[0], re.sub(r' \d+/\d+$', '', f[0].split(' / ')[1]))],
            'suite_wall_s': round(sum(float(a) for a, _ in timings), 1),
            'suite_work_s': round(sum(float(b) for _, b in timings), 1),
            'tests': sum(int(a) for a, _ in tests),
            'lowest_free_mb': min(lows) if lows else '',
            'memory_mb': totals[0] if totals else '',
            'peak_swap_mb': max(swaps) if swaps else '',
            'caches_hit': hits, 'caches_missed': misses,
        })
cols = list(rows[0].keys())
with open('out/receipts.tsv', 'w') as fh:
    fh.write('\t'.join(cols) + '\n')
    for r in rows:
        fh.write('\t'.join(str(r[c]) for c in cols) + '\n')
print(len(rows))
import collections
plat = collections.defaultdict(list)
for r in rows:
    plat[r['leg'].split(' / ')[0]].append(r)
for p, rs in plat.items():
    lows = [r['lowest_free_mb'] for r in rs if r['lowest_free_mb'] != '']
    print(p, len(rs), 'min lowest', min(lows) if lows else None, 'max swap', max([r['peak_swap_mb'] for r in rs if r['peak_swap_mb'] != ''], default=None),
          'misses', collections.Counter(r['caches_missed'] for r in rs), 'workers', collections.Counter(r['workers'] for r in rs))
for r in sorted(rows, key=lambda r: r['lowest_free_mb'] if r['lowest_free_mb'] != '' else 1e9)[:5]:
    print(r)
