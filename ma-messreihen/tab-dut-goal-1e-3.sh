#!/bin/bash
# usage: tab-dut-goal-1e-3.sh goal   rows just below the line rate, one step down while a rate fails (12 tunnels first)
#        tab-dut-goal-1e-3.sh up     further rates above the first ones (1460 B 8.0, IMIX with 2048 tunnels 28, then 28.5
#                                    if 28 holds, else 27.5); the 2048-tunnel rates first to keep their SAs
#        tab-dut-goal-1e-3.sh pdr    PDR at the rates the searches left open with 2048 tunnels (1460 B 5.75 then 5.25,
#                                    IMIX 19 then 17), the upper one first, down only while it fails
#        tab-dut-goal-1e-3.sh fine [ROW...]   10^-3 goal per row in steps of 0.1 % of the ESP-side line rate up to
#                                    99.9 %, downwards from just below the lowest rate known to fail until a rate holds
#                                    (the limit lies close below the line rate, and a failing rate is decided after 3
#                                    trials, a holding one only after 8); trial by trial, a rate holds after 8 valid
#                                    trials at most 1e-3 and fails after 3 above (logs NAME-fine.log)
#        tab-dut-goal-1e-3.sh top ROW...      the rows that hold at 99.9 %: the line rate itself, then 99.95 %
# Section 7.2 with the appliance: the loss-tolerant 10^-3 goal (loss ratio 1e-3, exceed ratio 0.2, duration sum 600 s,
# i.e. 99.9 % forwarded as stated by genua) and the PDR (1e-6) at single rates, with 10 VALID trials of 60 s per rate:
# with 2048 tunnels, a trial sometimes has no result of the cleartext end (loss ratio 1); such trials are not counted
# and run again. A rate meets a goal if at most 2 of its 10 trials are above the goal's loss ratio. The search
# results of the other goals come from tab-loss-by-rate.sh (table-dut and the logs combined by eval-dut-goals.py).
# While a row of "goal" runs, vmstat records the host CPU load of the appliance every second (idle reference of 60 s
# first, interrupt counters per device before and after).
# The results of goal, up and pdr in the thesis come from three scripts with the same steps (dut-g3.sh, dut-g3-up.sh,
# dut-pdr-gaps.sh, logs in rohdaten/day-2026-11-19); they did not stop the vmstat recording of a row (kill hit the
# subshell, not ssh), which exec does here.
# Logs in ~/diag/dut-goal-1e-3/ (per row: NAME.log, NAME-raw.log with the RES lines incl. plate, NAME-vmstat.log).
# Run on coinbase in ~/pos-scripts after testbed-setup.sh setup avax, sub-NUMA clustering off (Appendix A.3.3) and
# the ssh master ~/.ssh/dut.sock to the appliance open.
# LC_ALL=C: awk reads 2.13e-05 as 2 in a German locale
cd "$(dirname "$0")/.."; dir=~/diag/dut-goal-1e-3; mkdir -p $dir; export LC_ALL=C
# dut CMD: command on the appliance through the ssh master on coinbase
dut() { ssh -o ControlPath=$HOME/.ssh/dut.sock root@172.16.128.31 "$@"; }
# all trials: with the appliance, SAs by IKE kept across the trials, 12/12 cores per end, pacing group of the clear
# end by rate as in the thesis
# SLACK 20000: with 12 tunnels the appliance sends IKE_SA_INIT requests to the 2036 configured peers without a tunnel
# in batches of 2036 frames, up to 8 of them per trial (6.2.1); RENEW 4800: see transceiver.sh
export SLACK=20000 DUT=1 IKE=1 KEEPSAS=1 RENEW=4800 TX2=12 RX2=12 PG2="1:74 2:80 4"
# MACs of the two appliance ports as destinations of the two ends; without them (ssh master down) stop
export DSTMAC_1=$(dut ifconfig gln0 | awk '/lladdr/ { print $2 }') DSTMAC_2=$(dut ifconfig gln1 | awk '/lladdr/ { print $2 }')
[ -n "$DSTMAC_1" ] && [ -n "$DSTMAC_2" ] || { echo "no DUT MACs (ssh master ~/.ssh/dut.sock down?)"; exit 1; }
# loop run on the appliance: one vmstat line per second with the time
vmloop='while :; do echo "$(date +%T) $(vmstat -c 2 -w 1 | tail -1)"; done'
# count LOG RATE LOSS: "VALID HIGH" of the trials at RATE in LOG, high = loss ratio above LOSS
count() { awk -v r="$2" -v g="$3" '$2 == r && $3 == "Mpps" && $4 == "trial" && /loss ratio/ { match($0, /loss ratio [^,]+/)
	lr = substr($0, RSTART + 11, RLENGTH - 11) + 0; if (lr < 0.99) { v++; if (lr > g) h++ } } END { print v + 0, h + 0 }' $1; }
# rate NAME SIZE TUNNELS RATE LOSS: 10 valid trials (fewer if 3 are high already); prints the number of high ones
rate() {
	local log=$dir/$1.log v h runs=0; export SIZE=$2 TUNNELS=$3; touch $log
	read v h < <(count $log $4 $5)
	# the trials still missing in one call of tab-loss-by-rate.sh, again for the invalid ones, at most 4 calls
	while [ $v -lt 10 ] && [ $h -lt 3 ] && [ $runs -lt 4 ]; do
		echo "== $1: TUNNELS=$TUNNELS SIZE=$SIZE PG2=\"$PG2\" SLACK=$SLACK, $((10 - v)) trials at $4 Mpps, loss ratio $5" >> $log
		TRIALS=$((10 - v)) RAW=$dir/$1-raw.log LOG=$log bash ma-messreihen/tab-loss-by-rate.sh 12 12 $4 >&2
		read v h < <(count $log $4 $5); runs=$((runs + 1))
	done
	echo "== $1 at $4 Mpps: $v valid trials, $h above $5" >> $log; echo $h
}
# down NAME SIZE TUNNELS LOSS RATE...: the rates in turn until one meets the goal
down() { local n=$1 s=$2 t=$3 g=$4 r; shift 4; for r; do [ $(rate $n $s $t $r $g) -ge 3 ] || break; done; }
case $1 in
goal)
	# idle reference of the appliance, then per row "NAME SIZE TUNNELS RATE...": interrupt counters before, vmstat in
	# the background, the rates downwards, vmstat stopped, interrupt counters after
	timeout 60 ssh -o ControlPath=$HOME/.ssh/dut.sock root@172.16.128.31 "$vmloop" > $dir/vmstat-idle.log
	for row in "t12-60 60 12 90 89 88 87" "t12-imix imix 12 29 27 25" "t12-1460 1460 12 7.75 7.25 6.75" \
		"t2048-60 60 2048 90 89 88 87" "t2048-imix imix 2048 29 27 25" "t2048-1460 1460 2048 7.75 7.25 6.75"; do
		set -- $row
		dut vmstat -i > $dir/$1-intr-before.log
		( exec ssh -o ControlPath=$HOME/.ssh/dut.sock root@172.16.128.31 "$vmloop" ) > $dir/$1-vmstat.log & vm=$!
		down $1 $2 $3 1e-3 ${*:4}
		kill $vm; dut vmstat -i > $dir/$1-intr-after.log
	done ;;
up)
	rate t2048-1460 1460 2048 8 1e-3 > /dev/null
	if [ $(rate t2048-imix imix 2048 28 1e-3) -lt 3 ]; then rate t2048-imix imix 2048 28.5 1e-3; else rate t2048-imix imix 2048 27.5 1e-3; fi > /dev/null
	rate t12-1460 1460 12 8 1e-3 > /dev/null ;;
pdr)
	down pdr-t2048-1460 1460 2048 1e-6 5.75 5.25
	down pdr-t2048-imix imix 2048 1e-6 19 17 ;;
fine|top)
	# line BYTES: line rate in Mpps of frames that take BYTES on 100 Gbit/s (ESP frame + CRC + preamble + IFG): 60 B ->
	# 114 + 24 bytes, 1460 B -> 1514 + 24, IMIX (7 : 4 : 1 of 60, 566, 1460 B) -> 7 x 114, 4 x 622, 1 x 1514 = 400
	# bytes on average + 24
	line() { awk -v b=$1 'BEGIN { printf "%.6f", 1e5 / (8 * b) }'; }
	# tally LOG RATE: "LOW HIGH INVALID" of the trials at RATE; invalid as in eval-dut-goals.py: no result of the
	# cleartext end (loss ratio 1), NO RESULT or |unaccounted| above 20000
	tally() { awk -v r="$2" '$2 == r && $3 == "Mpps" && $4 == "trial" { if (!/loss ratio/) { i++; next } match($0, /loss ratio [^,]+/)
		lr = substr($0, RSTART + 11, RLENGTH - 11) + 0; match($0, /unaccounted -?[0-9]+/)
		u = substr($0, RSTART + 12, RLENGTH - 12) + 0; if (u < 0) u = -u
		if (lr >= 0.99 || u > 20000) i++; else if (lr > 1e-3) h++; else l++ } END { print l + 0, h + 0, i + 0 }' $1; }
	# probe NAME PERMILLE: trials at PERMILLE of the line rate until it holds (8 low) or fails (3 high); prints
	# hold, fail or open (6 invalid trials)
	probe() {
		local log=$dir/$1-fine.log r l h i; r=$(awk -v l=$line -v p=$2 'BEGIN { printf "%.6g", l * p / 1000 }'); touch $log
		read l h i < <(tally $log $r)
		echo "== $1: TUNNELS=$TUNNELS SIZE=$SIZE PG2=\"$PG2\" SLACK=$SLACK, $2 permille of $line Mpps = $r Mpps" >> $log
		while [ $l -lt 8 ] && [ $h -lt 3 ] && [ $i -lt 6 ]; do
			TRIALS=1 RAW=$dir/$1-fine-raw.log LOG=$log bash ma-messreihen/tab-loss-by-rate.sh 12 12 $r >&2
			read l h i < <(tally $log $r)
		done
		local v=open; [ $l -ge 8 ] && v=hold; [ $h -ge 3 ] && v=fail
		echo "== $1 at $r Mpps ($2 permille): $l low, $h above 1e-3, $i invalid: $v" >> $log; echo $v
	}
	# rows "NAME SIZE TUNNELS BYTES LO HI" (permille; LO holds, HI fails, 1000 = line rate), 12 tunnels first so that the
	# 2048 tunnels are negotiated once; LO = highest rate held so far (10 valid trials, at most 2 above), HI = lowest
	# rate failed so far (IMIX with 2048 tunnels: 29 Mpps = 98.4 %; 1460 B with 12 tunnels: 99.9 %); further
	# arguments = names of the rows to run, e.g. "fine t2048-imix"; "top ROW..." probes above 99.9 % for rows that
	# hold there: the line rate itself first (decided quickly if it fails), then 99.95 %
	mode=$1; shift; only=" $* "
	for row in "t12-60 60 12 138 993 1000" "t12-imix imix 12 424 983 1000" "t12-1460 1460 12 1538 984 999" \
		"t2048-60 60 2048 138 993 1000" "t2048-imix imix 2048 424 966 984" "t2048-1460 1460 2048 1538 984 1000"; do
		set -- $row; [ "$only" = "  " ] || [[ "$only" == *" $1 "* ]] || continue
		export SIZE=$2 TUNNELS=$3; line=$(line $4); lo=$5 hi=$6
		# top: the line rate, then 99.95 %, until one holds
		if [ $mode = top ]; then
			for p in 1000 999.5; do [ $(probe $1 $p) = hold ] && break; done
			continue
		fi
		# fine: from just below HI downwards in steps of one permille until a rate holds; an open rate stops the row
		while [ $((hi - lo)) -gt 1 ]; do
			p=$((hi - 1))
			case $(probe $1 $p) in hold) lo=$p ;; fail) hi=$p ;; *) echo "== $1: $p permille open, row stopped" >> $dir/$1-fine.log; break ;; esac
		done
		echo "== RESULT $1: 10^-3 goal holds at $lo permille, fails at $hi permille of $line Mpps" >> $dir/$1-fine.log
	done ;;
*)
	# no or unknown mode: print the header up to the first line of code
	sed -n '/^[^#]/q; 2,$p' $0; exit 1 ;;
esac
