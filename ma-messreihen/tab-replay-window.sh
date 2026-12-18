#!/bin/bash
# usage: [RA=Mpps] [RB=Mpps] [LOG=file] tab-replay-window.sh ["D ..."]   (default "1000000 100000 10000 1000 300")
# Size W of the anti-replay window of the appliance (Section 7.2.2), measured with the sequence file of the ESP end
# (--seq-file, "out SPI NEXT" per outbound SA) and the counts of two runs per probe, with 12 tunnels:
#   A  the ESP end jumps D numbers ahead (NEXT + D) and sends a few packets per SA (k_i, all new, all accepted); the
#      top of the window of SA i is then H_i = NEXT_i + D + k_i - 1;
#   B  the ESP end starts again at the old NEXT_i and sends m_i > D + k_i packets per SA: first the D numbers skipped
#      in A, which the appliance has never seen and accepts only within its window (lag H_i - s < W, RFC 4303 Section
#      3.4.3), i.e. W - k_i of them, then the k_i numbers of A again (replays, dropped), then new numbers above H_i.
# The packets of B that the cleartext end does not receive are therefore L = sum_i (D + k_i - W) + sum_i k_i, so
#   W = D + sum(k)/6 - L/12      (12 SAs; sum(k) = packets the ESP end sent in A)
# valid if every SA has max(k) < W < D + min(k) and m_i > D + k_i (checked from the sequence files). If B loses only
# the replays (L = sum k), W >= D + k (lower bound); if it loses all skipped numbers, W <= k. Probes with several D
# give the same W if the method holds. Fresh SAs first, so that no renewal (ike-up.sh resets the sequence file) falls
# into a probe; decryption is lossless at these rates (6.2.5), so every missing packet is a window decision.
# RA (default 0.0012 Mpps per direction) sets the rate of A and thus k (about 200 per SA); another k must give the same
# W. RB (default 2 Mpps) is the rate of B.
# Log ~/diag/replay-window.log (LOG), one line per probe; at the end the CSV of all probes in the log on stdout.
# Run on coinbase in ~/pos-scripts after testbed-setup.sh setup avax, with the appliance (DUT=1).
# LC_ALL=C: numbers with decimal point in awk
cd "$(dirname "$0")/.."; export LC_ALL=C
DS=${1:-1000000 100000 10000 1000 300}; RA=${RA:-0.0012}; RB=${RB:-2}; LOG=${LOG:-~/diag/replay-window.log}; mkdir -p "$(dirname "$LOG")"
# dut CMD: command on the appliance through the ssh master on coinbase; av CMD: command on avax
dut() { ssh -o ControlPath=$HOME/.ssh/dut.sock root@172.16.128.31 "$@"; }
av() { ssh -o LogLevel=ERROR avax "$@"; }
export DUT=1 IKE=1 KEEPSAS=1 RENEW=4800 SLACK=20000 TUNNELS=12 SIZE=60 TX2=12 RX2=12
# MACs of the two appliance ports as destinations of the two ends; without them (ssh master down) stop
export DSTMAC_1=$(dut ifconfig gln0 | awk '/lladdr/ { print $2 }') DSTMAC_2=$(dut ifconfig gln1 | awk '/lladdr/ { print $2 }')
[ -n "$DSTMAC_1" ] && [ -n "$DSTMAC_2" ] || { echo "no DUT MACs (ssh master ~/.ssh/dut.sock down?)"; exit 1; }
# num TEXT REGEX: first match of a Perl regex in a text; \K starts the part that is printed
num() { echo "$1" | grep -oP "$2" | head -1; }
echo "== $(date +%T) replay window: 12 tunnels, D = $DS, run A $RA Mpps 2 s bursts of 1, run B $RB Mpps" | tee -a "$LOG"
# fresh SAs: without the SA file transceiver.sh negotiates once (RENEW=0 would also reach its own warm-up run and
# make that negotiate again, endlessly)
av "rm -f /root/sas.txt"
bash ma-messreihen/trial-loss-by-rate.sh bidi 12 12 1 5 | tail -1 | sed 's/^/fresh SAs: /' | tee -a "$LOG"
for d in $DS; do
	# A: the sequence file kept as seq.orig, every outbound NEXT moved D ahead; run A for 2 s in bursts of 1
	av "cp /root/seq.txt /root/seq.orig; awk -v d=$d '{ if (\$1 == \"out\") \$3 += d; printf \"%s %s %.0f\n\", \$1, \$2, \$3 }' /root/seq.orig > /root/seq.txt"
	a=$(bash ma-messreihen/trial-loss-by-rate.sh bidi 12 12 $RA 2 "--burst 1" | tail -1)
	# B: the sequence file after A kept as seq.a, every outbound NEXT back to its value in seq.orig; run B long
	# enough for 1.3 x D packets per SA, plus 3 s
	av "cp /root/seq.txt /root/seq.a; awk 'NR == FNR { if (\$1 == \"out\") o[\$2] = \$3; next } { if (\$1 == \"out\") \$3 = o[\$2]; printf \"%s %s %.0f\n\", \$1, \$2, \$3 }' /root/seq.orig /root/seq.a > /root/seq.txt"
	secs=$(awk -v d=$d -v r=$RB 'BEGIN { print int(1.3 * d * 12 / (r * 1e6)) + 3 }')
	b=$(bash ma-messreihen/trial-loss-by-rate.sh bidi 12 12 $RB $secs | tail -1)
	# per SA: k_i = NEXT_A - NEXT - D, m_i = NEXT_B - NEXT; print min k, max k, min (m - D - k)
	chk=$(av "awk -v d=$d 'FILENAME ~ /orig/ && \$1 == \"out\" { n[\$2] = \$3 } FILENAME ~ /seq.a/ && \$1 == \"out\" { k[\$2] = \$3 - n[\$2] - d }
		FILENAME ~ /seq.txt/ && \$1 == \"out\" { m = \$3 - n[\$2]; s = m - d - k[\$2]; if (c++ == 0 || s < ms) ms = s; if (c == 1 || k[\$2] < kn) kn = k[\$2]; if (c == 1 || k[\$2] > kx) kx = k[\$2] }
		END { print kn, kx, ms }' /root/seq.orig /root/seq.a /root/seq.txt")
	# from the trial lines: packets sent in A (sum k), lost at the clear end in A and in B (L)
	ka=$(num "$a" 'sent \K[0-9]+'); la=$(num "$a" 'lost on clear \K[0-9]+'); lb=$(num "$b" 'lost on clear \K[0-9]+')
	# W = D + sum(k)/6 - L/12
	w=$(awk -v d=$d -v k=$ka -v l=$lb 'BEGIN { printf "%.1f", d + k / 6 - l / 12 }')
	echo "D $d: A sent $ka lost $la | B secs $secs lost $lb | k min/max, min(m-D-k) $chk | W $w" | tee -a "$LOG"
	echo "   A: $a" >> "$LOG"; echo "   B: $b" >> "$LOG"
done
# CSV of all probes in the log; bound = exact if B lost more than the replays, otherwise lower
echo "D,ksum,kmin,kmax,lostB,W,bound"
# fields of a "D" line: 2 D, 5 sum(k), 13 lost in B, 18/19 min/max k, NF W
grep "^D " "$LOG" | awk '{ print $2 + 0 "," $5 "," $18 "," $19 "," $13 "," $NF "," ($13 > $5 ? "exact" : "lower") }'
