#!/usr/bin/env python3
# usage: python3 -I eval-latency.py [LATENCY.CSV]   (default day-2026-11-24/dut-latency/latency.csv)
# Condenses the latency series with the appliance (Section 7.2, tab-latency.sh) into the CSV of Figure
# "fig:appliance-latency" (data/fig-dut-latency.csv, on stdout). The input is latency.csv of tab-latency.sh, kept in
# rohdaten/day-2026-11-24/dut-latency of the thesis: one line per run and direction with the values of the LAT line.
# Per row (frame size, tunnels), load and direction the median of the trials (3 per load) of each percentile, so
# that a single run with a spike does not move the curve. Columns:
#   size     frame size as a number for pgfplots: 60, 424 (IMIX, the mean ESP-side frame + 24 bytes) or 1460
#   tunnels  12 or 2048
#   dir      0 = encrypt (cleartext end -> ESP end), 1 = decrypt (ESP end -> cleartext end)
#   load     offered rate in percent of the ESP-side line rate; the PDR rows at their own place
#   pdr      1 for the run at the PDR of the row (data/tab-dut-goals.csv), 0 for the loads of LOADS
#   trials   number of trials in the median
#   p1 ... max  median of the trials, microseconds
import csv, statistics, sys

src = sys.argv[1] if len(sys.argv) > 1 else 'day-2026-11-24/dut-latency/latency.csv'
# ESP-side line rate in Mpps as in eval-dut-goals.py: 100 Gbit/s / (ESP frame + 24 bytes CRC, preamble, gap), exact,
# so that the PDR lands at its true place among the loads in percent
line = {'60': 1e5 / (8 * 138), 'imix': 1e5 / (8 * 424), '1460': 1e5 / (8 * 1538)}
size = {'60': 60, 'imix': 424, '1460': 1460}
cols = ['p1', 'p50', 'p99', 'p999', 'max']
runs = {}
for r in csv.DictReader(open(src)):
    runs.setdefault((r['size'], r['tunnels'], r['load'], r['dir']), []).append(r)
out = []
for (s, t, l, d), rs in runs.items():
    load = round(float(rs[0]['rate']) / line[s] * 100, 3)
    out.append([size[s], int(t), 0 if d == 'encrypt' else 1, load, 1 if l == 'pdr' else 0, len(rs)]
               + [round(statistics.median(float(r[c]) for r in rs), 3) for c in cols])
out.sort(key=lambda r: r[:4])
w = csv.writer(sys.stdout, lineterminator='\n')
w.writerow(['size', 'tunnels', 'dir', 'load', 'pdr', 'trials'] + cols)
w.writerows(out)
