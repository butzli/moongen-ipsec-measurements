#!/bin/bash
# usage: [RAW=file] tab-pacing-group.sh [RATE] [SECS] [ROUNDS] ["GROUPS"]    default 95 60 3 "1 2 4"
# Effect of --pacing-group (only every g-th packet carries a send time): ESP and cleartext, 15/15 cores, bidirectional,
# 60-byte cleartext frames, RATE Mpps per direction, SECS per trial. Rounds are interleaved, so that a drift over time
# does not fall on one value of g. Prints the result line of each trial (trial-loss-by-rate.sh); RAW=file appends the
# output of all trials to file.
# Run on coinbase in ~/pos-scripts after ./setup/testbed-setup.sh setup.
cd ~/pos-scripts
RATE=${1:-95}; D=${2:-60}; N=${3:-3}; G=${4:-1 2 4}
for round in $(seq $N); do
	for g in $G; do
		echo "esp g=$g round $round: $(bash ma-messreihen/trial-loss-by-rate.sh bidi 15 15 $RATE $D "--pacing-group $g")"
		echo "cleartext g=$g round $round: $(CLEARTEXT=both bash ma-messreihen/trial-loss-by-rate.sh bidi 15 15 $RATE $D "--pacing-group $g")"
	done
done
