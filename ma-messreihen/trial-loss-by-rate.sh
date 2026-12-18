#!/bin/bash
# usage: [RAW=file] trial-loss-by-rate.sh uni  TXCORES RXCORES "RATES" [SECS] ["GEN-ARGS"] ["SINK-ARGS"]   ipsec-gen on pact -> ipsec-sink on stoi
#        [RAW=file] [SIZE=bytes] trial-loss-by-rate.sh bidi TXCORES RXCORES "RATES" [SECS] ["ARGS"]       transceivers on both ends, RATE per direction
# Loss of the measurement chain by offered rate (Section 7.1.6, operating point of the IPsec transceiver): IPsec, tunnel
# mode, AES-256-GCM, 60-byte cleartext frames (bidi: SIZE, default 60), flow control and transparent huge pages off
# (standard setup), SECS per run (default 60). The run scripts rotate the performance counters of the transmit cores
# at the start (pmu-rotate.sh), as in the thesis. The settings of transceiver.sh (IKE, DUT, CLEARTEXT, ...) apply to
# bidi.
# RATES in Mpps, e.g. "40 60 80". The loss is the number of packets sent minus the number decrypted by the peer, so
# it includes packets dropped in the receive buffer of the NIC, which the DPDK counter imissed does not show.
# Prints one line per rate; RAW=file appends the output of all runs to file.
# The search for the highest rate without loss (Table "tab:loss-by-rate", Figure "fig:loss-steps") calls this script
# once per run (tab-loss-by-rate.sh). Direct comparison of twelve and 15 cores, alternating:
#   for r in 92 94 92 94; do trial-loss-by-rate.sh bidi 12 12 $r; trial-loss-by-rate.sh bidi 15 15 $r; done
# Run on coinbase in ~/pos-scripts after ./setup/testbed-setup.sh setup.
cd ~/pos-scripts
# arguments: T, R = transmit and receive cores, D = seconds, XG, XS = extra arguments (bidi: XG for both ends)
MODE=$1; T=$2; R=$3; RATES=$4; D=${5:-60}; XG=$6; XS=$7
# first_match TEXT REGEX: first match of a Perl regex in a text; \K starts the part that is printed
first_match() { echo "$1" | grep -oP "$2" | head -1; }
# unaccounted LOST QUEUE-FULL NIC-DISCARD PEER-TXPHY OWN-RXPHY: packets lost on a node minus what its own counters
# explain (full receive queue, discard in the receive buffer of the NIC) minus what the link lost (transmitted by the
# peer's port, not received by its own)
unaccounted() { echo $(( $1 - ${2:-0} - ${3:-0} - ($4 - $5) )); }
for r in $RATES; do
	if [ "$MODE" = uni ]; then
		out=$(./ipsec.sh $T $R 60 $D "" "$XS" "-r $r $XG" < /dev/null 2>&1 | sed 's/\x1b\[[0-9;]*m//g')
		[ -n "$RAW" ] && echo "$out" >> $RAW
		sent=$(first_match "$out" 'packets sent: \K[0-9]+')
		ok=$(first_match "$out" 'Total: received [0-9]+, decrypted\+authenticated \K[0-9]+')
		echo "uni $T/$R ${D}s $XG $XS requested $r Mpps: achieved $(first_match "$out" 'packets sent: [0-9]+, rate \K[0-9.]+') Mpps, sent $sent, decrypted $ok, lost $((sent - ok)), rate warnings $(echo "$out" | grep -c 'reached only')"
	else
		# bidi: result line of transceiver.sh (shortened), with the names of its two ends (pact and stoi, esp and clear
		# with DUT=1):
		#   12:00:00 T=12 R=12 req=85 ... | pact sent=... rate=... recv=... ok=... drop=... txphy=... rxphy=... nz=... | stoi sent=...
		all=$(OUT=${RAW:-/dev/null} ./transceiver.sh $T $R $r $D ${SIZE:-60} $XG); line=$(echo "$all" | head -1)
		# with the appliance (DUT=1): its frame counters during the run, from the line "DUT encrypt: ..." of transceiver.sh
		dut=$(echo "$all" | grep -oP 'DUT encrypt: \K.*'); dchg=$(echo "$all" | grep -oP 'DUT changed: \K.*')
		# with LATENCY=1: the latency lines of both ends ("   esp lat: n=... (us)"), joined as "esp n=... | clear n=..."
		lat=$(echo "$all" | grep -oP '^   \S+ lat: .*' | sed 's/^   \(\S*\) lat: /\1 /' | paste -sd'|' | sed 's/|/ | /')
		# e1, e2 = the parts of the two ends in the result line, n1, n2 = their names
		e1=${line#* | }; e1=${e1%% | *}; e2=${line##* | }; n1=${e1%% *}; n2=${e2%% *}
		sent1=$(first_match "$e1" 'sent=\K[0-9]+')
		ok1=$(first_match "$e1" 'ok=\K[0-9]+')
		sent2=$(first_match "$e2" 'sent=\K[0-9]+')
		ok2=$(first_match "$e2" 'ok=\K[0-9]+')
		# lost on end 1 = sent by end 2, not decrypted by end 1, and vice versa
		lost1=$((sent2 - ok1)); lost2=$((sent1 - ok2))
		# loss of each end that its counters and those of the link do not explain
		ua1=$(unaccounted $lost1 "$(first_match "$e1" 'drop=\K[0-9]+')" "$(first_match "$e1" 'rx_prio0_buf_discard=\K[0-9]+')" "$(first_match "$e2" 'txphy=\K[0-9]+')" "$(first_match "$e1" 'rxphy=\K[0-9]+')")
		ua2=$(unaccounted $lost2 "$(first_match "$e2" 'drop=\K[0-9]+')" "$(first_match "$e2" 'rx_prio0_buf_discard=\K[0-9]+')" "$(first_match "$e1" 'txphy=\K[0-9]+')" "$(first_match "$e2" 'rxphy=\K[0-9]+')")
		# with the appliance (ends esp and clear) or the loop (p0 and p1), both ends are ports of one NIC, whose discard
		# counter covers both: the unaccounted loss is then given for both ends together, with the discards counted once
		# (second value 0)
		if [ "$n1" = esp ] || [ "$n1" = p0 ]; then
			d=$(first_match "$e1" 'rx_prio0_buf_discard=\K[0-9]+'); ua1=$((ua1 + ua2 + ${d:-0})); ua2=0
		fi
		echo "bidi $T/$R ${D}s ${SIZE:-60}B $XG requested $r Mpps: achieved $(first_match "$e1" 'rate=\K[0-9.]+') / $(first_match "$e2" 'rate=\K[0-9.]+') Mpps, sent $sent1 / $sent2, lost on $n1 $lost1, lost on $n2 $lost2, rate warnings $(first_match "$e1" 'warn=\K[0-9]+') / $(first_match "$e2" 'warn=\K[0-9]+'), unaccounted $ua1 / $ua2${dut:+, DUT encrypt: $dut}${dchg:+, DUT changed: $dchg}${lat:+, latency: $lat}"
	fi
done
