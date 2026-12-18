#!/bin/bash
# usage: tab-loss-by-rate.sh TXCORES RXCORES START [ARGS]   one search from START Mpps down (TRIALS=N: N trials at START)
#        tab-loss-by-rate.sh combine LOG [LOG...]           several searches of one configuration combined
#        tab-loss-by-rate.sh table                          the whole table of Section 7.1.6 in its order
#        tab-loss-by-rate.sh table-dut                      the searches of Section 7.2 with the appliance
#        tab-loss-by-rate.sh recheck                        the rows of the table whose limit the senders set, rates checked
# Operating point of the measurement chain in both directions (Table "tab:loss-by-rate", Figure "fig:loss-steps"),
# searched by load classification after MLRsearch (RFC 9971) with three search goals on the same trials of SECS
# seconds (SECS=, default 60, the Goal Final Trial Duration of all goals):
#   goal     loss ratio  duration sum  exceed ratio
#   RFC2544  0           60 s          0     example goal 1 of RFC 9971, Appendix C.1 (RFC 2544 compliant)
#   NDR      0           120 s         0.5   example goal 2 of RFC 9971, Appendix C.1 (ETSI TST009)
#   PDR      1e-6        600 s         0.2   operating point: at most 20 % of at least ten trials above 1e-6
# Transceivers on both nodes, TXCORES / RXCORES per node, RATE per direction. A trial meets a goal (low loss) if the
# senders reach the requested rate without a warning and their reached rate (printed with two decimals) is at least
# 99.9 % of it (the warning marks only shortfalls above 1 %), the packets lost are accounted for by the counters of
# the receiving node or the link (unaccounted at most 1 % of the loss plus one packet: the counters are read a moment
# apart), and the loss ratio of the worse direction is at most the goal's loss ratio. Trials are repeated at a rate
# until every goal still open is classified there (RFC 9971, Appendix A, all trials full-length): Lower Bound or
# Upper Bound. Starting at START Mpps, the rate goes down by STEP (default 1) until each goal has a Lower Bound. The
# trials that other goals still need at lower rates count for a finished goal too: if they make such a rate an Upper
# Bound, the goal is open again, so that its result is the Relevant Lower Bound, the largest Lower Bound below the
# smallest Upper Bound (RFC 9971, 4.8), which is the Relevant Upper Bound. Each call is one search and does not use
# the trials of other calls; where a search started too low or several searches overlap, the thesis combines their
# trials per rate (Section 7.1.6, operating point) and classifies them the same way.
# One line per trial and the result, both also appended to LOG (default ~/diag/steps-TXCORES.log);
# RAW=file appends the output of all trials to file. ARGS go to the transceivers of both nodes.
#   tab-loss-by-rate.sh 12 12 92;  CLEARTEXT=both tab-loss-by-rate.sh 12 12 96;  tab-loss-by-rate.sh 15 15 100 --tx-sas 2048
# SAs negotiated by IKE (transceiver.sh, address plan in ike/ike-setup.sh), new SAs for every trial, e.g. 1024 tunnels:
#   IKE=1 TUNNELS=1024 tab-loss-by-rate.sh 15 15 102
# With the appliance between the two ends on avax (transceiver.sh, DUT=1), TXCORES / RXCORES are those of the ESP end:
#   DUT=1 TX2=9 RX2=9 tab-loss-by-rate.sh 15 15 95
# SIZE=imix (or bytes) sets the cleartext frame (trial-loss-by-rate.sh). TRIALS=N runs exactly N trials at START
# instead of a search and reports per goal how many were low loss, e.g. ten further trials at the operating point:
#   TRIALS=10 IKE=1 tab-loss-by-rate.sh 15 15 95
# GOALS="2" (indices into RFC2544 NDR PDR) searches only these goals, e.g. the PDR above a search that started too low.
# combine: the trials of several searches of the same configuration summed per rate and classified as above (only the
# trial lines of the LOG files are read); CSV=file in front of combine also appends one line "cores,rate,lr" per
# trial to file (Figure "fig:loss-steps", data/fig-loss-steps.csv; lr = loss ratio of the worse direction).
# table: the whole table in its order, each row a search from its start rate down (logs in ~/diag/table10/): smoke
# test with 2048 tunnels by IKE first; cleartext 9/9 from 84, 12/12 from 98, 15/15 from 108 Mpps; ESP by IKE with one
# tunnel per core 10/10 from 82, 12/12 from 94, 15/15 from 108; 15/15 with 64, 256, 1024 and 2048 tunnels from 106
# each (2048 tunnels = 2048 SAs per direction, the limit measured at the appliance). Then, not rows of the table but
# sentences of Section 7.1.6: ten trials with the derived SAs of the other measurements of Section 7.1 at the RFC 2544
# result of ESP by IKE with 15 tunnels (operating point), and the IMIX at line rate (ESP by IKE 58 Mpps, cleartext
# 67 Mpps, ten trials each). About 1 h per search, 10 to 12 h in total.
# Run on coinbase in ~/pos-scripts after ./setup/testbed-setup.sh setup (setup avax for DUT=1).
cd ~/pos-scripts
# the search goals with their Goal Loss Ratio, Goal Duration Sum and Goal Exceed Ratio (RFC 9971)
NAME=(RFC2544 NDR PDR); GLR=(0 0 1e-6); GDS=(60 120 600); GER=(0 0.5 0.2)
# classify LOW HIGH GDS GER: RFC 9971, Appendix A, with full-length trials only: LOW and HIGH = seconds of low- and
# high-loss trials at one rate; prints lower (Lower Bound), upper (Upper Bound) or undecided (more trials needed)
classify() {
	awk -v lo=$1 -v hi=$2 -v gds=$3 -v ger=$4 'BEGIN {
		whole = lo + hi; if (whole < gds) whole = gds; q = whole * ger
		pess = (whole - lo <= q); opt = (hi <= q)
		print ((pess && opt) ? "lower" : (!pess && !opt) ? "upper" : "undecided") }'
}
if [ "$1" = table ]; then
	# table: the whole table of Section 7.1.6 (see above)
	dir=~/diag/table10; me=ma-messreihen/tab-loss-by-rate.sh; mkdir -p $dir
	IKE=1 TUNNELS=2048 bash ma-messreihen/trial-loss-by-rate.sh bidi 15 15 20 10 | tail -1 | tee $dir/smoke.log
	grep -qP 'sent [0-9]+ / [0-9]+' $dir/smoke.log || { echo "smoke test with 2048 tunnels failed"; exit 1; }
	# rows "KIND CORES START [TUNNELS]" in the order of the table, one search each
	for row in "clear 9 84" "clear 12 98" "clear 15 108" "ike 10 82" "ike 12 94" "ike 15 108" \
		"ike 15 106 64" "ike 15 106 256" "ike 15 106 1024" "ike 15 106 2048"; do
		set -- $row
		if [ $1 = clear ]; then CLEARTEXT=both LOG=$dir/clear-$2.log bash $me $2 $2 $3
		else IKE=1 TUNNELS=${4:-$2} LOG=$dir/ike-$2-${4:-$2}.log bash $me $2 $2 $3; fi
	done
	# operating point = the RFC 2544 result of ESP by IKE with 15 tunnels; ten trials there with the derived SAs, then
	# the IMIX at line rate with ESP by IKE and in cleartext
	op=$(grep -oP 'RESULT .*RFC2544 \K[0-9]+' $dir/ike-15-15.log | tail -1)
	[ -n "$op" ] || { echo "no RFC 2544 result for ESP by IKE with 15 tunnels"; exit 1; }
	TRIALS=10 LOG=$dir/op-derived.log bash $me 15 15 $op
	SIZE=imix TRIALS=10 IKE=1 LOG=$dir/imix-ike.log bash $me 15 15 58
	SIZE=imix TRIALS=10 CLEARTEXT=both LOG=$dir/imix-clear.log bash $me 15 15 67
	exit 0
fi
if [ "$1" = table-dut ]; then
	# table-dut: Section 7.2 with the appliance (logs in ~/diag/dut-table/): ESP end and clear end 12/12 cores each (the
	# 48 cores of the second socket of avax, setup/node-setup-cx7.sh), SAs by IKE kept across the trials of a search
	# (KEEPSAS, sequence numbers continued, new SAs per search or after RENEW s); smoke test with 2048 tunnels first;
	# 12 tunnels (one per transmit core) and 2048 tunnels (the limit of the appliance) with 60 B from 91 Mpps (line
	# rate of the 114-byte ESP frames on 100 Gbit/s about 90.6); then both with the IMIX from 29.5 Mpps in steps of
	# 0.5 (ESP frames of 404 bytes on average with the CRC, line rate about 29.5)
	dir=~/diag/dut-table; me=ma-messreihen/tab-loss-by-rate.sh; mkdir -p $dir
	# dut CMD: command on the appliance through the ssh master on coinbase
	dut() { ssh -o ControlPath=$HOME/.ssh/dut.sock root@172.16.128.31 "$@"; }
	export DUT=1 IKE=1 KEEPSAS=1 TX2=12 RX2=12
	# MACs of the two appliance ports as destinations of the two ends
	export DSTMAC_1=$(dut ifconfig gln0 | awk '/lladdr/ { print $2 }') DSTMAC_2=$(dut ifconfig gln1 | awk '/lladdr/ { print $2 }')
	TUNNELS=2048 bash ma-messreihen/trial-loss-by-rate.sh bidi 12 12 2 10 | tail -1 | tee $dir/smoke.log
	grep -qP 'lost on esp 0, lost on clear 0' $dir/smoke.log || { echo "smoke test with 2048 tunnels failed"; exit 1; }
	for t in 12 2048; do
		ssh avax "rm -f /root/sas.txt"
		TUNNELS=$t LOG=$dir/t$t-60.log bash $me 12 12 91
	done
	for t in 12 2048; do
		ssh avax "rm -f /root/sas.txt"
		TUNNELS=$t SIZE=imix STEP=0.5 LOG=$dir/t$t-imix.log bash $me 12 12 29.5
	done
	exit 0
fi
if [ "$1" = recheck ]; then
	# recheck: the rows of the table whose limit the senders set, with the reached rates checked (logs in
	# ~/diag/recheck/); the searches in ~/diag/table10/ counted a trial without a rate warning as reached, and the
	# warning marks only shortfalls above 1 %, i.e. about one step of the search. Cleartext with 9, 12 and 15 cores,
	# each from 1 Mpps above the highest upper bound of its row in the table (78, 93, 104), then ten trials of ESP by
	# IKE with 15 tunnels at 108 Mpps, the highest rate of the searches with ESP, for the reached rates there (Section
	# 6.1: the senders met the requested rate with ESP). About 3 h.
	dir=~/diag/recheck; me=ma-messreihen/tab-loss-by-rate.sh; mkdir -p $dir
	for row in "9 79" "12 94" "15 105"; do
		set -- $row
		CLEARTEXT=both RAW=$dir/clear-$1-raw.log LOG=$dir/clear-$1.log bash $me $1 $1 $2
	done
	TRIALS=10 IKE=1 TUNNELS=15 RAW=$dir/ike-15-108-raw.log LOG=$dir/ike-15-108.log bash $me 15 15 108
	exit 0
fi
if [ "$1" = combine ]; then
	shift
	# CSV=file: one line "cores,rate,lr" per trial, the cores from the header line of each search
	if [ -n "$CSV" ]; then
		[ -s "$CSV" ] || echo "cores,rate,lr" > "$CSV"
		awk '/^== / { for (i = 1; i < NF; i++) if ($i == "bidi") { split($(i + 1), c, "/"); t = c[1] } }
			/ Mpps trial [0-9]+: / { match($0, /loss ratio [^,]+/); print t "," $2 "," substr($0, RSTART + 11, RLENGTH - 11) }' "$@" >> "$CSV"
	fi
	# per rate (ascending): seconds of low- and high-loss trials of each goal, "RATE LOW0 HIGH0 LOW1 HIGH1 LOW2 HIGH2";
	# the trial duration from the header line of each search ("trials of 60 s")
	sums=$(awk '/^== .*trials of [0-9]+ s/ { match($0, /trials of [0-9]+ s/); d = substr($0, RSTART + 10, RLENGTH - 12) }
		/ Mpps trial [0-9]+: .*(low|high)$/ { r = $2; rates[r]; n = 0
			for (i = 1; i <= NF; i++) if ($i ~ /^(low|high),?$/) { v = $i; sub(",", "", v); s[r, n++, v] += d } }
		END { for (r in rates) print r, s[r,0,"low"]+0, s[r,0,"high"]+0, s[r,1,"low"]+0, s[r,1,"high"]+0, s[r,2,"low"]+0, s[r,2,"high"]+0 }' "$@" | sort -n)
	echo "== combined: $*"
	result=
	# per goal (PDR, NDR, RFC2544): its class at every rate and its result
	for g in 2 1 0; do
		# per rate the class of goal g; the Relevant Upper Bound is the smallest Upper Bound, the Relevant Lower Bound
		# the largest Lower Bound below it (RFC 9971, 4.8)
		up=; lo=; line=
		while read r l0 h0 l1 h1 l2 h2; do
			s=($l0 $h0 $l1 $h1 $l2 $h2); l=${s[$((2 * g))]}; h=${s[$((2 * g + 1))]}
			c=$(classify $l $h ${GDS[$g]} ${GER[$g]})
			line="$line $r:$c"
			[ $c = upper ] && [ -z "$up" ] && up=$r
		done <<< "$sums"
		while read r l0 h0 l1 h1 l2 h2; do
			s=($l0 $h0 $l1 $h1 $l2 $h2)
			[ -n "$up" ] && awk -v r=$r -v u=$up 'BEGIN { exit !(r >= u) }' && break
			[ $(classify ${s[$((2 * g))]} ${s[$((2 * g + 1))]} ${GDS[$g]} ${GER[$g]}) = lower ] && lo=$r
		done <<< "$sums"
		echo "${NAME[$g]} per rate:$line"
		result="$result${result:+, }${NAME[$g]} ${lo:-none} Mpps (upper bound ${up:-not measured})"
	done
	echo "== RESULT combined: $result"
	exit 0
fi
# one search: T, R = transmit and receive cores, rate = start rate, STEP, D = seconds per trial, X = ARGS, LOG
T=$1; R=$2; rate=$3; STEP=${STEP:-1}; D=${SECS:-60}; X="${*:4}"; LOG=${LOG:-~/diag/steps-$T.log}; mkdir -p "$(dirname "$LOG")"
log() { echo "$*" | tee -a $LOG; }
# within UNACCOUNTED LOST: the counters account for the loss of one direction, up to 1 % of the loss plus one packet,
# plus SLACK packets: with the appliance (DUT=1, default 5000), the port counters also count the IKE, DPD and ARP
# frames between avax and the appliance (a few hundred per trial with 2048 tunnels), and the unaccounted loss is that
# of both ends together (trial-loss-by-rate.sh)
SLACK=${SLACK:-${DUT:+5000}}
within() { awk -v u=$1 -v lost=$2 -v s=${SLACK:-0} 'BEGIN { if (u < 0) u = -u; exit !(u <= 1 + 0.01 * lost + s) }'; }
# reached ACHIEVED: a sender reached at least 99.9 % of the rate (ACHIEVED has two decimals, hence + 0.005)
reached() { awk -v a=$1 -v r=$rate 'BEGIN { exit !(a + 0.005 >= 0.999 * r) }'; }
goals=; for g in 0 1 2; do goals="$goals, ${NAME[$g]} (loss ratio ${GLR[$g]}, duration sum ${GDS[$g]} s, exceed ratio ${GER[$g]})"; done
log "== $(date +%T) bidi $T/$R ${CLEARTEXT:+cleartext=$CLEARTEXT }${IKE:+IKE=1 ${TUNNELS:+TUNNELS=$TUNNELS }}${DUT:+DUT=1 }${SIZE:+SIZE=$SIZE }$X $([ -n "$TRIALS" ] && echo "$TRIALS trials at" || echo from) $rate Mpps, trials of $D s$goals"
# result per goal: "-" = not searched, empty = still open, a rate = its Lower Bound (Mpps); upper per goal = the rate
# of its last Upper Bound; GOALS (see above) selects the goals searched
result=(- - -); upper=("" "" ""); for g in ${GOALS:-0 1 2}; do result[$g]=; done
# open: true while a searched goal has no result
open() { [ -z "${result[0]}" ] || [ -z "${result[1]}" ] || [ -z "${result[2]}" ]; }
# per rate, downwards while a goal is open; rates and STEP may have decimals (e.g. STEP=0.5 for the IMIX, where
# 1 Mpps is 3.4 % of the line rate)
while awk -v r=$rate 'BEGIN { exit !(r > 0) }' && open; do
	# per goal at this rate: seconds of low- and high-loss trials and the class ("done" = goal not open)
	low=(0 0 0); high=(0 0 0); class=(done done done); trial=0
	while :; do
		if [ -n "$TRIALS" ]; then
			[ $trial -lt $TRIALS ] || break
		else
			# the class of every open goal from the trials so far; stop when none is undecided
			undecided=0
			for g in 0 1 2; do
				[ -z "${result[$g]}" ] && class[$g]=$(classify ${low[$g]} ${high[$g]} ${GDS[$g]} ${GER[$g]})
				[ "${class[$g]}" = undecided ] && undecided=1
			done
			[ $undecided = 1 ] || break
		fi
		trial=$((trial + 1))
		# output line of trial-loss-by-rate.sh, e.g.
		#   bidi 12/12 60s 60B  requested 85 Mpps: achieved 85.00 / 85.00 Mpps, sent 5100000000 / 5100000000,
		#   lost on pact 0, lost on stoi 3, rate warnings 0 / 0, unaccounted 0 / 0     (DUT=1: lost on esp ..., lost on clear ...)
		out=$(bash ma-messreihen/trial-loss-by-rate.sh bidi $T $R $rate $D "$X" | tail -1)
		lost1=$(echo "$out" | grep -oP 'lost on \S+ \K-?[0-9]+' | sed -n 1p)
		lost2=$(echo "$out" | grep -oP 'lost on \S+ \K-?[0-9]+' | sed -n 2p)
		n1=$(echo "$out" | grep -oP "lost on \K\S+" | sed -n 1p); n2=$(echo "$out" | grep -oP "lost on \K\S+" | sed -n 2p)
		sent1=$(echo "$out" | grep -oP 'sent \K[0-9]+')
		sent2=$(echo "$out" | grep -oP 'sent [0-9]+ / \K[0-9]+')
		warnings=$(echo "$out" | grep -oP 'rate warnings \K[0-9]+ / [0-9]+')
		achieved=$(echo "$out" | grep -oP 'achieved \K[0-9.]+ / [0-9.]+')
		unaccounted=$(echo "$out" | grep -oP 'unaccounted \K-?[0-9]+ / -?[0-9]+')
		if [ -z "$lost1" ] || [ -z "$lost2" ] || [ -z "$sent1" ] || [ -z "$sent2" ] || [ -z "$unaccounted" ] || [ -z "$achieved" ]; then
			log "$(date +%T) $rate Mpps trial $trial: NO RESULT, stopping: $out"; exit 1
		fi
		# loss ratio of the worse direction: lost on end 1 was sent by end 2 and vice versa
		loss_ratio=$(awk -v lost1=$lost1 -v lost2=$lost2 -v sent1=$sent1 -v sent2=$sent2 \
			'BEGIN { a = lost1 / sent2; b = lost2 / sent1; printf "%.3g", (a > b ? a : b) }')
		# valid: both senders reached the rate and the counters account for the loss in both directions (DUT=1: one
		# unaccounted value for both ends together)
		valid=0
		if [ -n "$DUT" ]; then
			within ${unaccounted% / *} $((lost1 + lost2)) && [ "$warnings" = "0 / 0" ] && valid=1
		else
			within ${unaccounted% / *} $lost1 && within ${unaccounted#* / } $lost2 && [ "$warnings" = "0 / 0" ] && valid=1
		fi
		reached ${achieved% / *} && reached ${achieved#* / } || valid=0
		# per goal: low loss if the trial is valid and its loss ratio at most the goal's; the trial time counts as low
		# or high
		verdicts=
		for g in 0 1 2; do
			if [ $valid = 1 ] && awk -v lr=$loss_ratio -v gl=${GLR[$g]} 'BEGIN { exit !(lr <= gl) }'; then
				verdict=low; low[$g]=$((low[$g] + D))
			else
				verdict=high; high[$g]=$((high[$g] + D))
			fi
			verdicts="$verdicts, ${NAME[$g]} $verdict"
		done
		log "$(date +%T) $rate Mpps trial $trial: lost on $n1 $lost1, lost on $n2 $lost2, loss ratio $loss_ratio, rate warnings $warnings, achieved $achieved Mpps, unaccounted $unaccounted$verdicts$(echo "$out" | grep -oP ', DUT encrypt: .*')"
	done
	if [ -n "$TRIALS" ]; then
		log "== $(date +%T) RESULT bidi $T/$R at $rate Mpps: low loss in $((low[2] / D)) of $TRIALS trials for PDR, $((low[1] / D)) for NDR, $((low[0] / D)) for RFC2544"
		exit 0
	fi
	# an open goal has its class at this rate now: a Lower Bound is its result, an Upper Bound is noted and the search
	# goes on; a finished goal is open again if the trials at this rate make it an Upper Bound
	for g in 0 1 2; do
		[ "${result[$g]}" = - ] && continue
		if [ -n "${result[$g]}" ]; then
			[ "$(classify ${low[$g]} ${high[$g]} ${GDS[$g]} ${GER[$g]})" = upper ] || continue
			result[$g]=; class[$g]=upper
		fi
		log "$(date +%T) $rate Mpps: ${NAME[$g]} ${class[$g]} bound (${low[$g]} s low loss, ${high[$g]} s high loss)"
		[ "${class[$g]}" = lower ] && result[$g]=$rate || upper[$g]=$rate
	done
	rate=$(awk -v r=$rate -v s=$STEP 'BEGIN { printf "%g", r - s }')
done
for g in 0 1 2; do [ "${result[$g]}" = - ] && result[$g]="not searched"; done
log "== $(date +%T) RESULT bidi $T/$R: PDR ${result[2]:-none} Mpps (upper bound ${upper[2]:-not measured}), NDR ${result[1]:-none} Mpps (upper bound ${upper[1]:-not measured}), RFC2544 ${result[0]:-none} Mpps (upper bound ${upper[0]:-not measured})"
