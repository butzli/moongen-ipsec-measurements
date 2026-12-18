#!/bin/bash
# usage: [RAW=file] tab-cleartext-send-rate.sh ["SIZE:CORES ..."]   default "64:1,2,4,8,12,15,16,24,30 1500:1,2,4,8"
#        tab-cleartext-send-rate.sh imix:1,2,4,8,12,15,16,24,30     the IMIX figures in the text after the table
# Reproduces Table "tab:cleartext-send-rate" (Section 7.1.4): send rate of the cleartext generator by number of cores:
# plain-gen on pact without a rate limit -> plain-sink on stoi with as many flows and receive queues as transmit
# cores, 8 s per run, flow control and transparent huge pages off (standard setup).
# Frame sizes include the CRC; the data rate is that on the link (frame + 20 bytes preamble and inter-frame gap).
# SIZE imix = the packet size mix of ipsec.IMIX (MoonGen lua/ipsec-sw.lua), for which the data rate uses the mean
# frame (349.33 bytes with CRC); with it, the link is full from four cores on.
# "Received" is the share of the packets sent that the receiver counted in sequence.
# Prints one CSV line per run in the format of data/tab-cleartext-send-rate.csv; RAW=file appends the output of
# all runs to file.
# Run on coinbase in ~/pos-scripts after ./setup/testbed-setup.sh setup.
cd ~/pos-scripts
out=$(mktemp)
echo "framesize,cores,mpps,gbit,received"
for v in ${1:-64:1,2,4,8,12,15,16,24,30 1500:1,2,4,8}; do
	f=${v%%:*}
	for c in $(echo ${v#*:} | tr , " "); do
		[ $f = imix ] && size=imix mean=349.33 || size=$((f - 4)) mean=$f
		# sed removes the colour codes (ANSI escape sequences) from the MoonGen output
		./cleartext.sh $c $c $size 8 < /dev/null 2>&1 | sed 's/\x1b\[[0-9;]*m//g' > $out
		[ -n "$RAW" ] && cat $out >> "$RAW"
		sent=$(grep -o "Total: sent [0-9]*" $out | grep -o "[0-9]*$")
		rate=$(grep -o "Total: sent [0-9]*, rate [0-9.]*" $out | grep -o "[0-9.]*$")
		ok=$(grep -o "Total: flows [0-9]*, received [0-9]*" $out | grep -o "[0-9]*$")
		# received as in the thesis: 100, two decimals above 99.9, otherwise one. The generator sums the rates of its
		# cores, each measured over its own send time; as the cores do not start and stop at exactly the same instant,
		# the sum can exceed the line rate of the 200 Gbit/s link by up to about 0.1 % when it is full: capped there.
		awk -v f=$f -v m=$mean -v c=$c -v r=$rate -v d=$ok -v n=$sent 'BEGIN{p = 100 * d / n
			v = (d == n) ? "100" : sprintf((p > 99.9) ? "%.2f" : "%.1f", p)
			l = 200000 / ((m + 20) * 8); if (r > l) r = l
			printf "%s,%d,%.2f,%.1f,%s\n", f, c, r, r * (m + 20) * 8 / 1000, v}'
	done
done
rm -f $out
