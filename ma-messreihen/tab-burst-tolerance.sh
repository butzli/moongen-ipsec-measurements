#!/bin/bash
# usage: tab-burst-tolerance.sh bursts [TRIALS] [SECS] ["N ..."]   (default 2 20 "128 256 512 1024 2048 4096 6000")
#        tab-burst-tolerance.sh groups [TRIALS] [SECS] ["G ..."]   (default 3 20 "1 2 4 8")
# Burst tolerance of the appliance (Section 7.2.5): how many frames its ESP-side transmit buffer takes before it drops
# (INF_ETH_A_TX_STAT_FRAME_DROP_FULL), and what the grouping of the cleartext packets costs in normal operation.
# bursts: the cleartext end sends with ONE transmit core, without NIC pacing, in bursts of N frames of 1460 bytes
# (BSIZE) back to back at a low mean rate (RATE, default 1 Mpps per direction), so that the buffer drains completely
# between two bursts and no other core's packets interleave. One core queues 1460-byte frames faster than the link
# sends them, so a burst leaves at the cleartext line rate (8.42 Mpps); the appliance can send the larger ESP frames
# only at 8.13 Mpps, so its buffer grows by N * (1 - 8.13/8.42), about 3.5 % of N, per burst. The largest N without
# loss thus gives the buffer depth B = 0.035 * N in frames (times 1514 bytes per ESP frame). Small frames do not work
# this way: one core queues them more slowly than the ESP port sends them. N is limited to about 6000 by the mempool
# of 8191 buffers per transmit core (plain-gen.lua). The ESP end sends at the same mean rate in groups of 4 as usual
# (no loss there).
# As the rate of a burst on the link is not measured directly, the loss per burst at large N gives it: it grows as
# f * N - B, with f = 1 - (ESP line rate) / (burst rate) and B the buffer depth; a straight line through the large N
# yields f and B, also for sizes where one core falls short of the cleartext line rate (BSIZE 1024, 512). B in frames
# equal across sizes means a buffer limited in frames, B times the ESP frame size equal means one limited in bytes.
# groups: normal operation as in the searches (12 transmit cores per end, NIC pacing), 60-byte frames at RATE
# (default 70 Mpps per direction, where g = 1 still holds the rate), the cleartext end with the pacing group G for
# all rates.
# Log ~/diag/burst-tolerance.log (LOG); at the end the CSV of all trials of the mode in the log on stdout: per burst
# size or group the trials, how many lost nothing on the ESP side, and the mean and largest number of frames dropped
# in the transmit buffer of the appliance (DROP_FULL) per trial.
# Run on coinbase in ~/pos-scripts after testbed-setup.sh setup avax, with the appliance (DUT=1, as in 6.2), 12
# tunnels.
# LC_ALL=C: numbers with decimal point in awk
cd "$(dirname "$0")/.."; export LC_ALL=C
MODE=$1; LOG=${LOG:-~/diag/burst-tolerance.log}; mkdir -p "$(dirname "$LOG")"
# dut CMD: command on the appliance through the ssh master on coinbase
dut() { ssh -o ControlPath=$HOME/.ssh/dut.sock root@172.16.128.31 "$@"; }
# all trials: with the appliance, SAs by IKE kept across the trials (see transceiver.sh), 12 receive cores at the
# clear end
export DUT=1 IKE=1 KEEPSAS=1 RENEW=4800 SLACK=20000 TUNNELS=${TUNNELS:-12} RX2=12
# per mode: trials, seconds, values, rate, frame size and transmit cores of the clear end; no or unknown mode: print
# the header up to the first line of code
case $MODE in
bursts) TRIALS=${2:-2}; D=${3:-20}; VALUES=${4:-128 256 512 1024 2048 4096 6000}; RATE=${RATE:-1}; export SIZE=${BSIZE:-1460} TX2=1 ;;
groups) TRIALS=${2:-3}; D=${3:-20}; VALUES=${4:-1 2 4 8}; RATE=${RATE:-70}; export SIZE=60 TX2=12 ;;
*) sed -n '/^[^#]/q; 2,$p' $0; exit 1 ;;
esac
# MACs of the two appliance ports as destinations of the two ends; without them (ssh master down) stop
export DSTMAC_1=$(dut ifconfig gln0 | awk '/lladdr/ { print $2 }') DSTMAC_2=$(dut ifconfig gln1 | awk '/lladdr/ { print $2 }')
[ -n "$DSTMAC_1" ] && [ -n "$DSTMAC_2" ] || { echo "no DUT MACs (ssh master ~/.ssh/dut.sock down?)"; exit 1; }
echo "== $(date +%T) $MODE: TUNNELS=$TUNNELS SIZE=$SIZE, clear end $TX2 TX cores, $RATE Mpps per direction, $TRIALS trials of $D s each" >> "$LOG"
for v in $VALUES; do
	for t in $(seq $TRIALS); do
		if [ $MODE = bursts ]; then line=$(X2="--nic-pacing 0 --burst $v" bash ma-messreihen/trial-loss-by-rate.sh bidi 12 12 $RATE $D | tail -1)
		else line=$(PG2=$v bash ma-messreihen/trial-loss-by-rate.sh bidi 12 12 $RATE $D | tail -1); fi
		echo "${MODE%s} $SIZE $v trial $t: $line" | tee -a "$LOG"
	done
done
# CSV of all trials of this mode in the log: from each trial line the value, size and requested rate as key, the
# packets sent by the clear end and the DROP_FULL change of the appliance (0 if absent); per key the trials, the
# lossless ones, mean and largest DROP_FULL and mean packets sent, sorted by size, rate and value
echo "${MODE%s},size,rate,trials,lossless,meandrop,maxdrop,meansent"
grep "^${MODE%s} " "$LOG" | awk '{ match($0, /requested [0-9.]+ Mpps/); r = substr($0, RSTART + 10, RLENGTH - 15); n = $3 "," $2 "," r; match($0, /sent [0-9]+ \/ [0-9]+/); split(substr($0, RSTART + 5, RLENGTH - 5), x, " / "); se[n] += x[2]; match($0, /INF_ETH_A_TX_STAT_FRAME_DROP_FULL=[0-9]+/); d = RSTART ? substr($0, RSTART + 34, RLENGTH - 34) + 0 : 0
	if (!(n in tr)) o[++k] = n; tr[n]++; sum[n] += d; if (d == 0) ok[n]++; if (d > mx[n]) mx[n] = d }
	END { for (i = 1; i <= k; i++) { n = o[i]; printf "%s,%d,%d,%.0f,%d,%.0f\n", n, tr[n], ok[n] + 0, sum[n] / tr[n], mx[n] + 0, se[n] / tr[n] } }' | sort -t, -k2,2n -k3,3n -k1,1n
