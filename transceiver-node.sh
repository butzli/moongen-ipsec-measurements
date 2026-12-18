# usage: part of the run script that transceiver.sh builds for each end, after pmu-rotate.sh and these variables:
#   NAME = name of the end, IF = its interface, PORT = its DPDK port, CONF = --dpdk-config=FILE or empty,
#   T, R = TX and RX cores, RATE = Mpps per direction, D = seconds at the full rate, S = cleartext frame size,
#   LOCAL, REMOTE = own and peer's outer IP, X = extra arguments, CLEAR=1: cleartext run (plain-transceiver.lua),
#   PMU_ROTATE=0: without pmurotate
# Runs the transceiver of one end and prints one line "RES key=value ...", three lines "DIAG ...", with --latency in X
# one line "LAT key=value ... (us)" and TRX-DONE. The files carry the name of the end, as both ends may run on one node.
LOG=/root/trx-$NAME.log; S0=/root/$NAME.s0; S1=/root/$NAME.s1
# nic_counters FILE: NIC counters (ethtool -S) as "name value" lines, before ($S0) and after ($S1) the run
nic_counters() { ethtool -S $IF | sed 's/^ *//; s/: / /' > $1; }
# counter_diff NAME: change of one NIC counter during the run
counter_diff() { awk -v k=$1 'NR==FNR{if($1==k)a=$2;next} $1==k{b=$2} END{printf "%d", b-a}' $S0 $S1; }
# log_value REGEX: first match of a Perl regex in the log; \K starts the part that is printed
log_value() { grep -oP "$1" $LOG | head -1; }
# total_value WORDS: number after WORDS in the line "Total: received ..." of ipsec-sink.lua (rxSummary)
total_value() { grep 'Total: received' $LOG | sed -n "s/.*$1 \([0-9]*\).*/\1/p" | head -1; }
# NIC counters before the run; the rotation of the performance counters in the background unless PMU_ROTATE=0
nic_counters $S0
rm -f $LOG; [ "$PMU_ROTATE" = 0 ] || pmurotate $LOG &
# the transceiver: plain-transceiver (CLEAR=1, without the --sa-file of the ESP side) or ipsec-transceiver; CONF after
# the script arguments, where libmoon looks for --dpdk-config
if [ "$CLEAR" = 1 ]; then
	cd /root/MoonGen && ./build/MoonGen examples/ipsec/plain-transceiver.lua $PORT --tx-cores $T --rx-cores $R -s $S -t $D -r $RATE --src $LOCAL --dst $REMOTE --rx-src $REMOTE $(echo "$X" | sed 's/--sa-file [^ ]*//') $CONF > $LOG 2>&1
else
	cd /root/MoonGen && ./build/MoonGen examples/ipsec/ipsec-transceiver.lua $PORT --tx-cores $T --rx-cores $R -s $S -t $D -r $RATE --tunnel-local $LOCAL --tunnel-remote $REMOTE $X $CONF > $LOG 2>&1
fi
nic_counters $S1
# NIC counters of discards, drops, errors, missing buffers and pause frames that changed: name=change,name=change,...
nz=$(awk 'NR==FNR{a[$1]=$2;next} ($2-a[$1])!=0 && $1 ~ /discard|drop|err|out_of|buf|pause/ {printf "%s=%d,", $1, $2-a[$1]}' $S0 $S1)
if [ "$CLEAR" = 1 ]; then
	# log lines of plain-transceiver.lua, e.g.
	#   [INFO]  Total: sent 1020000000, rate 85.00 Mpps
	#   [INFO]  Total: flows 12, received 1019999990, missing 10, late/duplicate 0, flows on more than one queue 0, other packets 0
	# ok = received with the payload of plain-gen, recv also those without it (e.g. decrypted traffic of ipsec-gen);
	# no authentication in cleartext, and the missing sequence numbers are those of the payload
	FLOWS='Total: flows \d+, received '
	sent=$(log_value 'Total: sent \K[0-9]+')
	rate=$(log_value 'Total: sent [0-9]+, rate \K[0-9.]+')
	ok=$(log_value "$FLOWS\K[0-9]+")
	other=$(log_value 'more than one queue \d+, other packets \K[0-9]+')
	recv=$((ok + other))
	auth=0
	miss=$(log_value "$FLOWS[0-9]+, missing \K[0-9]+")
	pmiss=$miss
	plate=$(log_value "$FLOWS[0-9]+, missing [0-9]+, late/duplicate \K[0-9]+")
else
	# log lines of ipsec-transceiver.lua, e.g.
	#   [INFO]  Encryption failures: 0, packets sent: 1020000000, rate 85.00 Mpps
	#   [INFO]  Total: received 1019999990, decrypted+authenticated 1019999990, auth/ICV failures 0, replay/malformed drops 0, unknown SPI 0, non-ESP 0, missing in between 10
	#   [INFO]  Payload: Total: flows 12, received 1019999990, missing 10, late/duplicate 0, flows on more than one queue 0, other packets 0
	# "packets sent:" with a colon is only in the total line, the lines per core say "packets sent" without one;
	# miss = ESP sequence numbers missing, pmiss and plate from the payload line
	sent=$(log_value 'packets sent: \K[0-9]+')
	rate=$(log_value 'packets sent: [0-9]+, rate \K[0-9.]+')
	recv=$(total_value 'Total: received')
	ok=$(total_value 'authenticated')
	auth=$(total_value 'ICV failures')
	miss=$(total_value 'missing in between')
	pmiss=$(log_value 'Payload: Total: flows \d+, received \d+, missing \K[0-9]+')
	plate=$(log_value 'Payload: Total: flows \d+, received \d+, missing \d+, late/duplicate \K[0-9]+')
fi
# pmiss: sequence numbers of the generator payload missing end to end (with ESP also what a device in between lost
# before encrypting, which its ESP sequence numbers do not show)
# plate: payload sequence numbers from the past, i.e. reordered or duplicated packets; a reordered packet is also in
# pmiss, a duplicate is not, and in "sent - ok" a duplicate would hide a lost packet (possible with a device in between
# on the cleartext side; with ESP, the replay check drops duplicates before they count as ok)
# drop: from "[INFO]  NIC: delivered to the queues ..., dropped because a queue was full 0, ..."
drop=$(log_value 'queue was full \K[0-9]+')
warn=$(grep -c 'reached only' $LOG)
err=$(grep -c -E 'FATAL|ERROR' $LOG)
# flow control of the port: RX and TX pause frames, e.g. "offoff"
fc=$(ethtool -a $IF | awk '/^RX:|^TX:/{printf "%s", $2}')
echo "RES sent=$sent rate=$rate recv=$recv ok=$ok auth=$auth miss=$miss drop=$drop warn=$warn err=$err txphy=$(counter_diff tx_packets_phy) rxphy=$(counter_diff rx_packets_phy) fc=$fc nz=$nz pmiss=$pmiss plate=$plate"
# per TX core, from "Core 3: SPI 1003, packets sent 85000000, largest backlog 0.412 ms at 12.34 s, catch-up phases 2";
# with several SAs per core or in cleartext, the part before "largest backlog" differs, so the awk fields count from the
# end ($NF phases, $(NF-4) when, $(NF-7) backlog); lists the cores with a backlog above 0.3 ms, n/a = no such line
tx=$(grep -oE 'Core [0-9]+: [^[]*largest backlog [0-9.]+ ms at [0-9.]+ s, catch-up phases [0-9]+' $LOG | awk '{
	core = $2; sub(":", "", core); backlog = $(NF-7) + 0
	if (backlog > 0.3) printf "c%s:%sms@%ss/%sph ", core, $(NF-7), $(NF-4), $NF
	phases += $NF; if (backlog > maxlag) maxlag = backlog
} END { if (NR) printf "| maxlag=%.3fms phases=%d", maxlag, phases; else printf "| n/a" }')
echo "DIAG tx: $tx"
# per RX queue, from "Queue 2: longest pause between two receive calls 0.351 ms at 7.89 s"
# (awk fields: $2 queue, $9 pause, $12 when); lists the queues with a pause above 0.3 ms
rx=$(grep -oP 'Queue \d+: longest pause between two receive calls [0-9.]+ ms at [0-9.]+ s' $LOG | awk '{
	queue = $2; sub(":", "", queue); pause = $9 + 0
	if (pause > 0.3) printf "q%s:%sms@%ss ", queue, $9, $12
	if (pause > maxpause) maxpause = pause
} END { if (NR) printf "| maxpause=%.3fms", maxpause; else printf "| n/a" }')
echo "DIAG rx: $rx"
# per SA, from "SPI 1003: ESP sequence numbers 1..85000000, received 84999998, missing in between 2"
# (awk fields: $2 SPI, $12 missing); lists the SAs with missing packets
miss_sa=$(grep -oP 'SPI \d+: ESP sequence numbers \d+\.\.\d+, received \d+, missing in between \d+' $LOG | awk '{
	spi = $2; sub(":", "", spi)
	if ($12 + 0 > 0) printf "spi%s:%s ", spi, $12
}')
echo "DIAG miss: $miss_sa"
# --latency: the latency of the packets this end received, from the line of ipsec-sw.lua (latencySummary), e.g.
#   [INFO]  Latency: n=1079400000 min=1.234 p1=1.300 p50=1.500 p90=1.800 p99=2.100 p999=3.400 max=25.000 mean=1.550 ipdv=0.120 untimed=600000 neg=0 (us)
# up to "(us)" only: at the exit of the process DPDK may write to stderr into the same line of the log
lat=$(log_value 'Latency: \Kn=.*?\(us\)')
[ -z "$lat" ] || echo "LAT $lat"
echo TRX-DONE
