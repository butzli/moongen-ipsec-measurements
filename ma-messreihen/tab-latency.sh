#!/bin/bash
# usage: [LOOP=1 [CLEARTEXT=both]] [TRIALS=3] [SECS=60] [LOADS="1 10 50 90 99"] [DIR=~/diag/dut-latency] tab-latency.sh [ROW...]
# Section 7.2.4, Figure 15: latency of both directions through the appliance (with LOOP=1 the values in the text without it) at several loads, both ends with --latency
# (transceiver.sh LATENCY=1; both instances on avax share the TSC). Per row (frame size and tunnels) the loads LOADS
# in percent of the ESP-side line rate and the PDR (1e-6) of the row from data/tab-dut-goals.csv, i.e. the latency at
# the throughput as in RFC 2544, Section 26.2. The highest load is 99 %, not 100 %: at the line rate itself the
# transmit queues of the sending port fill up, and the latency then measures them rather than the chain. TRIALS rounds of SECS s per load; each round runs all loads of the row
# in ascending order, so that a drift over the series spreads over all of them. Rows: t12-60 t12-imix t12-1460
# t2048-60 t2048-imix t2048-1460 (default all, 12 tunnels first so that the 2048 tunnels are negotiated once); one run
# takes about 2 min (SECS + the start-up delay of 15 s on both sides), all rows with the defaults about 3.5 h.
# The esp end receives what the appliance encrypted (direction "encrypt"), the clear end what it decrypted
# ("decrypt"). Latency = from the time at which the NIC sends a packet (NIC pacing) to the receive call of the other
# instance, i.e. both NIC ports, both links and the appliance (MoonGen lua/ipsec-sw.lua).
# Logs in ~/diag/dut-latency/: NAME.log (one line of trial-loss-by-rate.sh per run), NAME-raw.log (output of
# transceiver.sh), latency.csv (one line per run and direction: size,tunnels,load,rate,trial,dir,sent,lost, then the
# values of the LAT line in microseconds; load = percent of the line rate or "pdr").
# Run on coinbase in ~/pos-scripts after testbed-setup.sh setup avax, sub-NUMA clustering off (Appendix A.3.3) and
# the ssh master ~/.ssh/dut.sock to the appliance open.
# LOOP=1: the same series without the appliance, the two ports of avax connected by a cable (transceiver.sh LOOP=1):
# the latency of the tester itself at the same rates, both ends ESP with the fixed test SAs (TUNNELS per direction) or
# with CLEARTEXT=both both cleartext; "encrypt" is then what p0 received (sent by p1 as by the clear end), "decrypt"
# what p1 received (sent by p0 as by the esp end). Logs NAME as loop-NAME or loopclear-NAME, CSV latency-loop.csv or
# latency-loopclear.csv; no ssh master needed.
# LC_ALL=C: awk prints 2.5 instead of 2,5 in a German locale
cd "$(dirname "$0")/.."; dir=${DIR:-~/diag/dut-latency}; mkdir -p $dir; export LC_ALL=C
TRIALS=${TRIALS:-3}; SECS=${SECS:-60}; LOADS=${LOADS:-"1 10 50 90 99"}
# all runs as the other series with the appliance (tab-dut-goal-1e-3.sh): 12/12 cores per end, pacing group of the
# clear end by rate, plus the latency in both ends; with the appliance SAs by IKE kept across the runs
export TX2=12 RX2=12 PG2="1:74 2:80 4" LATENCY=1
if [ -n "$LOOP" ]; then
	E1=p0; E2=p1; pre=loop${CLEARTEXT:+clear}-; export LOOP CLEARTEXT
else
	E1=esp; E2=clear; pre=; export DUT=1 IKE=1 KEEPSAS=1 RENEW=4800
	# MACs of the two appliance ports as destinations of the two ends; without them (ssh master down) stop
	dut() { ssh -o ControlPath=$HOME/.ssh/dut.sock root@172.16.128.31 "$@"; }
	export DSTMAC_1=$(dut ifconfig gln0 | awk '/lladdr/ { print $2 }') DSTMAC_2=$(dut ifconfig gln1 | awk '/lladdr/ { print $2 }')
	[ -n "$DSTMAC_1" ] && [ -n "$DSTMAC_2" ] || { echo "no DUT MACs (ssh master ~/.ssh/dut.sock down?)"; exit 1; }
fi
csv=$dir/latency${pre:+-${pre%-}}.csv
[ -s $csv ] || echo "size,tunnels,load,rate,trial,dir,sent,lost,n,min,p1,p50,p90,p99,p999,max,mean,ipdv,untimed,neg" > $csv
# value LINE KEY: the number after "KEY=" in LINE
value() { echo "$1" | grep -oP "(^| )$2=\K[0-9.]+" | head -1; }
# csv_line SIZE TUNNELS LOAD RATE TRIAL DIR SENT LOST LAT: one line of latency.csv from the LAT values of one end
csv_line() {
	local l=$9 k out="$1,$2,$3,$4,$5,$6,$7,$8"
	for k in n min p1 p50 p90 p99 p999 max mean ipdv untimed neg; do out="$out,$(value "$l" $k)"; done
	echo "$out" >> $csv
}
# run NAME SIZE TUNNELS LOAD RATE TRIAL: one run of trial-loss-by-rate.sh, its line into NAME.log and per direction
# one line into the CSV; a run without the latency of both ends is repeated, at most 3 runs
run() {
	local line sent esp clear k; export SIZE=$2 TUNNELS=$3
	for k in 1 2 3; do
		line=$(RAW=$dir/$pre$1-raw.log bash ma-messreihen/trial-loss-by-rate.sh bidi 12 12 $5 $SECS)
		echo "$(date +%T) load $4 trial $6: $line" >> $dir/$pre$1.log
		# the latency of both ends from the line ("latency: esp n=... (us) | clear n=... (us)"); only if both are there:
		# with 2048 tunnels a trial sometimes has no result of the clear end (Section 7.2), then neither direction counts
		esp=$(echo "$line" | grep -oP "latency: $E1 \Kn=.*?\(us\)"); clear=$(echo "$line" | grep -oP "\| $E2 \Kn=.*?\(us\)")
		[ -n "$esp" ] && [ -n "$clear" ] && break
	done
	[ -n "$esp" ] && [ -n "$clear" ] || return
	# sent by the clear end and lost on the esp end = encrypt direction, and the other way round = decrypt direction
	sent=$(echo "$line" | grep -oP 'sent \K[0-9]+ / [0-9]+')
	csv_line $2 $3 $4 $5 $6 encrypt ${sent#* / } $(echo "$line" | grep -oP "lost on $E1 \K-?[0-9]+") "$esp"
	csv_line $2 $3 $4 $5 $6 decrypt ${sent%% / *} $(echo "$line" | grep -oP "lost on $E2 \K-?[0-9]+") "$clear"
}
# rows "NAME SIZE TUNNELS KIND" (KIND = first column of tab-dut-goals.csv); further arguments = names of the rows
only=" $* "
for row in "t12-60 60 12 60" "t12-imix imix 12 imix" "t12-1460 1460 12 1460" \
	"t2048-60 60 2048 60" "t2048-imix imix 2048 imix" "t2048-1460 1460 2048 1460"; do
	set -- $row; [ "$only" = "  " ] || [[ "$only" == *" $1 "* ]] || continue
	read pdr line < <(awk -F, -v k=$4 -v t=$3 '$1 == k && $3 == t { print $6, $8 }' data/tab-dut-goals.csv)
	# per round: the loads in ascending order, the PDR at its place among them; the runs without stdin, which the
	# while loop reads (ssh would take it)
	loads=$(for p in $LOADS; do awk -v l=$line -v p=$p 'BEGIN { printf "%s %.6g\n", p, l * p / 100 }'; done; echo "pdr $pdr")
	for t in $(seq $TRIALS); do
		echo "$loads" | sort -g -k2 | while read load rate; do run $1 $2 $3 $load $rate $t < /dev/null; done
	done
done
