#!/usr/bin/env python3
# usage: python3 -I eval-dut-goals.py [--csv]   in the directory that holds the logs (day-2026-11-19/, ...)
# Classifies the searches with the appliance (Section 7.2) by goal, with all logs of a row combined (combine of
# tab-loss-by-rate.sh has no DUT mode): RFC2544, NDR and PDR as in Table "tab:search-goals" plus the 10^-3 goal of
# tab-dut-goal-1e-3.sh. The logs are those of tab-loss-by-rate.sh table-dut and tab-dut-goal-1e-3.sh, kept in
# rohdaten/day-2026-11-19 and day-2026-11-21 of the thesis.
# Trials that count:
#   - only trials whose pacing group matches PG2="1:74 2:80 4" (the night run t12-60 used g=4: only rates > 80 count)
#   - trials without a result of the cleartext end (lost on clear = all packets, loss ratio 1, only with 2048 tunnels)
#     are invalid and left out
#   - trials whose port counters disagree with the loss by more than 20000 frames (unaccounted) are invalid and left
#     out: only the three trials at 5.75 Mpps in dut-pdr-gaps/t2048-1460.log, during which the appliance renewed its
#     SAs (Section 7.2.1); the multiples of 2036 IKE frames with 12 tunnels stay below this tolerance
#   - loss ratio per trial = max(lost on esp, lost on clear) / (rate * 60 s)
# Prints one line per row; with --csv those lines go to stderr and the CSV of Table "tab:appliance-goals"
# (data/tab-dut-goals.csv) to stdout: the highest rate per goal (lower bound) and the ESP-side line rate, in Mpps
# per direction.
import re, sys, collections

# log directories: the searches (D), the 10^-3 goal (G), the PDR at the rates the searches left open (P)
D = 'day-2026-11-19/dut-table3/'; G = 'day-2026-11-19/dut-g3/'; P = 'day-2026-11-19/dut-pdr-gaps/'
# 10^-3 goal in steps of 0.1 % of the line rate (tab-dut-goal-1e-3.sh fine/top)
F = 'day-2026-11-21/dut-1e3-fine/'
# the logs of each row of the table: frame size and number of tunnels
rows = {'60B 12': [D + f for f in ['t12-ndr-coarse.log', 't12-ndr-fine.log', 't12-ndr-coarse2.log', 't12-ndr-fine2.log',
                                    't12-pdr.log', 't12-rfc.log']] + ['night-2026-11-18/dut-table2/t12-60.log', G + 't12-60.log'] + [F + 't12-60-fine.log'],
        '60B 2048': [D + 't2048-ndr.log', D + 't2048-pdr.log', G + 't2048-60.log'] + [F + 't2048-60-fine.log'],
        'IMIX 12': [D + 't12-imix.log', G + 't12-imix.log'] + [F + 't12-imix-fine.log'],
        'IMIX 2048': [D + 't2048-imix.log', G + 't2048-imix.log', P + 't2048-imix.log'] + [F + 't2048-imix-fine.log'],
        '1460 12': [D + 't12-1460.log', D + 't12-1460-ndr.log', D + 't12-1460-pdr.log', G + 't12-1460.log'] + [F + 't12-1460-fine.log'],
        '1460 2048': [D + 't2048-1460.log', D + 't2048-1460b.log', D + 't2048-1460c.log', G + 't2048-1460.log',
                      P + 't2048-1460.log', P + 't2048-1460-575b.log'] + [F + 't2048-1460-fine.log']}
# ESP-side line rate in Mpps (Section 7.2.3): 100 Gbit/s / (ESP frame + 24 bytes CRC, preamble, gap) with ESP frames of
# 114 bytes (60 B), 400 bytes on average (IMIX: 7 x 114, 4 x 622, 1 x 1514) and 1514 bytes (1460 B); exact, so that the
# 10^-3 goal at the line rate itself is 100 % in Figure fig:appliance-goals (the table rounds to two decimals)
line = {'60B': 1e5 / (8 * 138), 'IMIX': 1e5 / (8 * 424), '1460': 1e5 / (8 * 1538)}
# goals: name, loss ratio, exceed ratio, minimum number of trials (duration sum / 60 s)
goals = [('RFC2544', 0, 0, 1), ('NDR', 0, 0.5, 2), ('PDR', 1e-6, 0.2, 10), ('1e-3', 1e-3, 0.2, 10)]
csv = ['kind,kindname,tunnels,rfc,ndr,pdr,goal,linerate']
label = {'60B': '60 bytes', 'IMIX': '{\\acrshort{imix}}', '1460': '1460 bytes'}
# pacing group of the clear end at rate r with PG2="1:74 2:80 4"
g_for = lambda r: 1 if r <= 74 else 2 if r <= 80 else 4
# cls X LR EX MT: classification of a rate with the loss ratios X of its trials for a goal (RFC 9971): L = lower bound
# (even the missing trials up to MT counted as high loss stay within the exceed ratio), U = upper bound (the high-loss
# trials alone exceed it), ? = undecided
def cls(x, lr, ex, mt):
    n = len(x); h = sum(1 for v in x if v > lr); miss = max(0, mt - n); N = max(mt, n)
    return 'L' if h + miss <= ex * N else 'U' if h > ex * N else '?'
# per row: the loss ratios of the valid trials per rate, then the result per goal
for name, files in rows.items():
    per = collections.defaultdict(list); inval = collections.Counter()
    for f in files:
        night = 'dut-table2' in f
        for l in open(f):
            m = re.search(r' ([\d.]+) Mpps trial \d+: .*?lost on esp (\d+), lost on clear (\d+), loss ratio ([\d.e+-]+)', l)
            if not m: continue
            r = float(m[1]); le, lc = int(m[2]), int(m[3])
            if night and g_for(r) != 4: continue
            if lc > 1e6 and le < 1e6 and float(m[4]) >= 0.99: inval[r] += 1; continue
            u = re.search(r'unaccounted (-?\d+) / (-?\d+)', l)
            if u and max(abs(int(u[1])), abs(int(u[2]))) > 20000: inval[r] += 1; continue
            per[r].append(max(le, lc) / (r * 1e6 * 60))
    out = []; res_all = []
    # per goal: the smallest upper bound, the largest lower bound below it (the result) and the undecided rates between
    for g, lr, ex, mt in goals:
        c = {r: cls(per[r], lr, ex, mt) for r in per}
        ups = [r for r in c if c[r] == 'U']; mu = min(ups) if ups else None
        lows = [r for r in c if c[r] == 'L' and (mu is None or r < mu)]; res = max(lows) if lows else None
        opn = sorted(r for r in c if c[r] == '?' and res is not None and r > res and (mu is None or r < mu))
        out.append(f"{g} {res} (ub {mu})" + (f" open {opn}" if opn else "")); res_all.append(f"{res:g}")
    print(f"{name:10s} invalid {dict(inval) or '-'} | " + " | ".join(out), file=sys.stderr if '--csv' in sys.argv else sys.stdout)
    size, tun = name.split(); csv.append(','.join([size.replace('B', '').lower(), label.pop(size, ''), tun] + res_all + [f"{line[size]:g}"]))
if '--csv' in sys.argv: print('\n'.join(csv))
