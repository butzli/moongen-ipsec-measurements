#!/bin/bash
# usage: [IKE=1|DUT=1|LOOP=1 [TUNNELS=n] [LATENCY=1]] [PMU_ROTATE=0] transceiver.sh TXCORES RXCORES RATE-MPPS [SECS] [SIZE] [EXTRA-ARGS-BOTH]
# One bidirectional run of two transceivers, one per end, RATE-MPPS per direction for SECS seconds (default 10),
# cleartext frames of SIZE bytes without CRC, or imix (default 60). Prints the result line first (read by
# trial-loss-by-rate.sh) and appends it to OUT (default ~/diag/fcoff.csv), then the DIAG lines of both ends and, with
# DUT=1, the frame counters of the appliance (with LATENCY=1 the latency lines of both ends before them), and at the end
# one RESULT line per direction (result-line.sh).
# Ends: back to back, pact port 1 <-> stoi port 1 (ens4f1np1, 200G), named pact and stoi in the result line.
# DUT=1: the appliance between the two ports of the ConnectX-7 of avax: end "esp" on ens4f0np0, the ESP side (IKE
# between it and the appliance, address plan in ike/ike-setup.sh), end "clear" on ens4f1np1, the cleartext side with
# one flow per tunnel to the inner address of its peer. Both run on avax as separate DPDK processes, each with its own
# config (dpdk-conf-esp.lua, dpdk-conf-clear.lua from setup/node-setup-cx7.sh) and its port as DPDK port 0.
# LOOP=1: the same two ports of avax connected by a cable, without the appliance: ends p0 (ens4f0np0) and p1
# (ens4f1np1), both ESP with the fixed test SAs (TUNNELS=n per direction), or both cleartext with CLEARTEXT=both
# (TUNNELS=n flows); as with DUT=1 started by ssh, and the pacing groups of the senders as there: PG1 (default 4) for
# p0 (the esp end), PG2 for p1 (the clear end). For the latency of the tester itself (LATENCY=1).
# IKE=1: SAs negotiated by strongSwan (ike/ike-up.sh) instead of the fixed test SAs; TUNNELS=n of them (default: one
# per transmit core of end 1), dealt out to the transmit cores in turn.
# TX2=, RX2=: transmit and receive cores of the clear end (default TXCORES, RXCORES); X2=: extra arguments for it alone
# PG2="G:MAX … G" (DUT=1, LOOP=1): pacing group of the clear end by rate, the first G whose MAX is at least the rate, else the
# last G (default 4). One send time per packet (1) is the smoothest load; the shared NIC reaches only lower rates with it.
# KEEPSAS=1 (DUT=1): the SAs stay up across runs, new ones only after RENEW s (default 4800), see below.
# DELAY= (DUT=1, LOOP=1): seconds the senders wait before sending and the receivers keep running after them (default 15).
# CLEARTEXT=pact|stoi|both (back to back): that end runs plain-transceiver (cleartext UDP) instead; both = a cleartext
# run between the nodes, one end = the cleartext side of a device in between (--sa-file stays on the ESP side)
# DSTMAC_1=, DSTMAC_2=: destination MAC of the frames end 1 (pact, esp) and end 2 (stoi, clear) send (needed with the
# appliance; default broadcast)
# FIRST=2 (back to back): end 2 is started before end 1 (default: end 1 first).
# LATENCY=1 (DUT=1, LOOP=1): both ends write send times into the payload and measure the latency of what they receive
# (--latency, MoonGen lua/ipsec-sw.lua); printed as one LAT line per end below the DIAG lines, the esp end with the
# encrypt direction of the appliance, the clear end with the decrypt direction. Only with both ends on avax, where they
# share the TSC; back to back the two nodes do not.
# Run on coinbase in ~/pos-scripts after ./setup/testbed-setup.sh setup (setup avax for DUT=1 and LOOP=1).
cd ~/pos-scripts
# arguments: T, R = transmit and receive cores, RATE = Mpps per direction, D = seconds, S = frame size, X = extra
# arguments of both ends
T=$1; R=$2; RATE=$3; D=${4:-10}; S=${5:-60}; X="${*:6}"
OUT=${OUT:-~/diag/fcoff.csv}; mkdir -p "$(dirname "$OUT")"
# per end: name in the result line, node, interface, DPDK port, DPDK config, transmit and receive cores
if [ -n "$DUT" ]; then
	IKE=1; CLEARTEXT=clear
	N1=esp; H1=avax; IF1=ens4f0np0; P1=0; C1=--dpdk-config=dpdk-conf-esp.lua; T1=$T; R1=$R
	N2=clear; H2=avax; IF2=ens4f1np1; P2=0; C2=--dpdk-config=dpdk-conf-clear.lua; T2=${TX2:-$T}; R2=${RX2:-$R}
elif [ -n "$LOOP" ]; then
	N1=p0; H1=avax; IF1=ens4f0np0; P1=0; C1=--dpdk-config=dpdk-conf-esp.lua; T1=$T; R1=$R
	N2=p1; H2=avax; IF2=ens4f1np1; P2=0; C2=--dpdk-config=dpdk-conf-clear.lua; T2=${TX2:-$T}; R2=${RX2:-$R}
else
	N1=pact; H1=pact; IF1=ens4f1np1; P1=1; C1=; T1=$T; R1=$R
	N2=stoi; H2=stoi; IF2=ens4f1np1; P2=1; C2=; T2=$T; R2=$R
fi
N=${TUNNELS:-$T1}
# ONE: both ends on avax (DUT=1 or LOOP=1)
ONE=$DUT$LOOP
# LOOP=1: N SAs (or flows) per direction, the peer's number the same
[ -z "$LOOP" ] || { [ "$CLEARTEXT" = both ] && X="$X --tx-flows $N -n $N" || X="$X --tx-sas $N -n $N"; }
# KEEPSAS=1 (with DUT=1): the SAs of the last ike/ike-up.sh stay up across runs; the ESP end continues their sequence
# numbers (--seq-file, reset by ike-up.sh), which the appliance would otherwise drop as replays, so that one
# negotiation of up to 2048 tunnels (minutes) serves a whole series. New SAs are negotiated only if the SA file is
# missing, holds another number of tunnels or is older than RENEW s (default 4800). The appliance rekeys its child SAs
# itself (CREATE_CHILD_SA, answered by the IKE daemon on avax) well before their lifetime of 7200 s: from about 6100 s
# after the start of a negotiation of 2048 tunnels, which itself takes 7-8 minutes (system log of the appliance). The
# ESP end would then go on sending on the old SAs, and the appliance drops these packets.
if [ -n "$IKE" ]; then
	renew=1
	# KEEPSAS=1: number of outbound SAs in the SA file of end 1 and its age in s; the SAs are kept if both fit
	if [ -n "$KEEPSAS" ]; then
		have=$(ssh $H1 'echo $(grep -c ^out /root/sas.txt 2>/dev/null || echo 0) $(( $(date +%s) - $(stat -c %Y /root/sas.txt 2>/dev/null || echo 0) ))')
		[ "${have% *}" = "$N" ] && [ "${have#* }" -lt "${RENEW:-4800}" ] && renew=
	fi
	if [ -n "$renew" ]; then
		# output to stderr, as the first line on stdout is the result line
		DUT=$DUT bash ike/ike-up.sh $N >&2
		# the appliance sends the first ESP packet of every new SA with sequence number 0, which a receiver
		# following RFC 4303 (Section 3.3.3: the first packet has number 1) drops; a short warm-up run on the new SAs
		# takes these packets, so that the trials of a series show the steady state
		# only with all tunnels up: otherwise the warm-up run itself would negotiate again, endlessly (likewise
		# without its own RENEW if that is 0)
		if [ -n "$KEEPSAS" ]; then
			have=$(ssh -n $H1 'grep -c ^out /root/sas.txt')
			[ "$have" = "$N" ] || { echo "only ${have:-0} of $N tunnels established" >&2; exit 1; }
			RENEW=86400 bash transceiver.sh $T $R 1 1 $S "${*:6}" >&2
		fi
	fi
	X="$X --sa-file /root/sas.txt"
fi
# DUT=1, LOOP=1: both ends on avax. Started through pos, the second command would wait in the command queue of the node and
# start seconds after the first, so that each end would receive only part of what the other sent. They are therefore
# started at the same time by ssh, and the senders wait DELAY s (default 15) before sending and the receivers keep
# running DELAY s after their own senders have stopped, which covers the different start-up times of the two DPDK
# processes (15 s cover them, 5 s do not).
[ -z "$ONE" ] || X="$X --tx-delay ${DELAY:-15} --rx-linger ${DELAY:-15}"
# LATENCY=1: send times and latency in both ends, only with both ends on one node (see above)
if [ -n "$LATENCY" ]; then
	[ -n "$ONE" ] || { echo "LATENCY=1 needs DUT=1 or LOOP=1 (both ends on one node)" >&2; exit 1; }
	X="$X --latency"
fi
# end_script END NAME IF PORT CONF TX RX LOCAL-IP REMOTE-IP [EXTRA-ARGS]: writes the run script of one end,
# transceiver-END.sh: the settings of this run in front of pmu-rotate.sh and transceiver-node.sh
end_script() {
	local clear=0; [ "$CLEARTEXT" = both -o "$CLEARTEXT" = $2 ] && clear=1
	{ echo '#!/bin/bash'; echo "NAME=$2; IF=$3; PORT=$4; CONF='$5'; T=$6; R=$7; RATE=$RATE; D=$D; S=$S; LOCAL=$8; REMOTE=$9; X='$X ${10}'; CLEAR=$clear; PMU_ROTATE=${PMU_ROTATE:-1}"; cat pmu-rotate.sh transceiver-node.sh; } > transceiver-$1.sh
}
end_script 1 $N1 $IF1 $P1 "$C1" $T1 $R1 192.168.0.1 192.168.1.1 "${DSTMAC_1:+--dst-mac $DSTMAC_1} ${DUT:+--seq-file /root/seq.txt} ${LOOP:+--pacing-group ${PG1:-4}}"
# the clear end (p1 with LOOP=1) with the pacing group from PG2: on avax both ends send through one NIC, and one send
# time per packet leaves both of them short of the rate above a limit (Section 7.2.1)
[ -z "$ONE" ] || G2=$(echo ${PG2:-4} | awk -v r=$RATE '{ for (i=1;i<=NF;i++) { split($i,p,":"); if (p[2]=="" || r+0 <= p[2]+0) { print p[1]; exit } } }')
if [ -n "$DUT" ]; then
	end_script 2 $N2 $IF2 $P2 "$C2" $T2 $R2 192.168.16.2 192.168.0.1 "--tx-flows $N --vary dst -n $N ${DSTMAC_2:+--dst-mac $DSTMAC_2} --pacing-group $G2 $X2"
elif [ -n "$LOOP" ]; then
	end_script 2 $N2 $IF2 $P2 "$C2" $T2 $R2 192.168.1.1 192.168.0.1 "--pacing-group $G2 $X2"
else
	end_script 2 $N2 $IF2 $P2 "$C2" $T2 $R2 192.168.1.1 192.168.0.1 "${DSTMAC_2:+--dst-mac $DSTMAC_2}"
fi
# end_result RUN: RES and DIAG lines of a pos command run, polled every 2 s until its TRX-DONE, at most
# 180 s longer than the run
end_result() {
	for i in $(seq $((90 + D / 2))); do out=$(pos commands show $1 2>&1); echo "$out" | grep -q TRX-DONE && break; sleep 2; done
	echo "$out" | grep -E '^(RES|DIAG)'
}
# dut_counters (DUT=1): all frame counters of the appliance's FPGA (glninfo -c all, 64 bit as _LOW and _HIGH, hex),
# one line "NAME VALUE" each; after the run, every counter that changed is printed with its change ("DUT changed:
# ..."), and the six that give the path of the packets also as "DUT encrypt: clear in (port B received), ESP out (port
# A sent), diverted (to the host instead of the FPGA) | decrypt: ESP in (port A received), clear out (port B sent),
# shredded (dropped instead of decrypted)"; IKE, DPD and ARP frames are in the port counters too
dut_counters() {
	local k v; declare -A lo hi
	while IFS=: read -r k v; do
		case $k in MM_*_LOW) lo[${k%_LOW}]=$v ;; MM_*_HIGH) hi[${k%_HIGH}]=$v ;; esac
	done < <(${DUTSSH:-ssh -o ControlPath=$HOME/.ssh/dut.sock root@172.16.128.31} "glninfo -c all" < /dev/null | tr -d ' ')
	for k in "${!lo[@]}"; do echo "${k#MM_} $(( ${hi[$k]:-0} * 4294967296 + ${lo[$k]} ))"; done | sort
}
if [ -n "$ONE" ]; then
	# DUT=1, LOOP=1: (DUT=1: counters of the appliance before) both ends at the same time by ssh (see above), each
	# output in a temporary file, then their RES, DIAG and LAT lines (DUT=1: and the counters after)
	[ -z "$DUT" ] || { c0=$(mktemp); dut_counters > $c0; }
	o1=$(mktemp); o2=$(mktemp)
	ssh root@$H1 bash -s < transceiver-1.sh > $o1 2>&1 & ssh root@$H2 bash -s < transceiver-2.sh > $o2 2>&1 & wait
	out1=$(grep -E '^(RES|DIAG|LAT)' $o1); out2=$(grep -E '^(RES|DIAG|LAT)' $o2); rm -f $o1 $o2
	if [ -n "$DUT" ]; then
		c1=$(mktemp); dut_counters > $c1
		# change of every counter (NAME CHANGE), and d NAME: the change of one by name
		dchg=$(join $c0 $c1 | awk '{ print $1, $3 - $2 }'); rm -f $c0 $c1
		d() { echo "$dchg" | awk -v k=$1 '$1 == k { print $2 }'; }
	fi
elif [ "$FIRST" = 2 ]; then
	run2=$(pos commands launch $H2 --non-blocking --infile transceiver-2.sh | tail -1)
	run1=$(pos commands launch $H1 --non-blocking --infile transceiver-1.sh | tail -1)
else
	run1=$(pos commands launch $H1 --non-blocking --infile transceiver-1.sh | tail -1)
	run2=$(pos commands launch $H2 --non-blocking --infile transceiver-2.sh | tail -1)
fi
[ -n "$ONE" ] || { out1=$(end_result $run1); out2=$(end_result $run2); }
# result line: the settings of the run, then the RES values of end 1 and of end 2
res1=$(echo "$out1" | grep '^RES' | head -1); res2=$(echo "$out2" | grep '^RES' | head -1)
echo "$(date +%T) T=$T R=$R ${ONE:+T2=$T2 R2=$R2 g2=$G2 }req=$RATE secs=$D size=$S $X ${CLEARTEXT:+cleartext=$CLEARTEXT }first=${FIRST:-1} | $N1 ${res1#RES } | $N2 ${res2#RES }" | tee -a $OUT
echo "$out1" | grep '^DIAG' | sed "s/^DIAG/   $N1/"
echo "$out2" | grep '^DIAG' | sed "s/^DIAG/   $N2/"
echo "$out1" | grep '^LAT' | sed "s/^LAT/   $N1 lat:/"
echo "$out2" | grep '^LAT' | sed "s/^LAT/   $N2 lat:/"
if [ -n "$DUT" ]; then
	echo "   DUT encrypt: clear in $(d INF_ETH_B_RX_STAT_FRAME_GOOD_ETHERNET), ESP out $(d INF_ETH_A_TX_STAT_FRAME_GOOD_ETHERNET), diverted $(d APP_ENC_DIVERT_DIVERTED_COUNT) | decrypt: ESP in $(d INF_ETH_A_RX_STAT_FRAME_GOOD_ETHERNET), clear out $(d INF_ETH_B_TX_STAT_FRAME_GOOD_ETHERNET), shredded $(d APP_DEC_SHREDDER_CNT_ACTION_DROP)"
	echo "   DUT changed: $(echo "$dchg" | awk '$2 != 0 { printf "%s%s=%s", s, $1, $2; s = "," }')"
fi
. ./result-line.sh
result_line $N1 $N2 "$(result_value "$res1" ' rate=')" "$(result_value "$res1" ' sent=')" "$(result_value "$res2" ' ok=')"
result_line $N2 $N1 "$(result_value "$res2" ' rate=')" "$(result_value "$res2" ' sent=')" "$(result_value "$res1" ' ok=')"
# with the appliance, strongSwan stays on the ESP end during the run (stopping it deletes the SAs at the appliance);
# it is stopped after the run unless KEEPSAS=1
[ -z "$DUT" ] || [ -n "$KEEPSAS" ] || DUT=$DUT bash ike/ike-down.sh > /dev/null
