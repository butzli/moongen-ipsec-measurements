#!/bin/bash
# usage: prun.sh NODE SCRIPTFILE [SECS]
# Runs SCRIPTFILE on NODE through pos and prints its output, waiting at most SECS s for it (default 300). The output
# is fetched with "pos commands show", as "pos commands await" is flaky.
# Run on coinbase in ~/pos-scripts.
# copy of the script with the marker line PRUN-DONE at the end, readable for pos
t=$(mktemp ~/pos-scripts/.prun.XXXXXX); { cat "$2"; echo; echo "echo PRUN-DONE"; } > "$t"; chmod 644 "$t"
id=$(pos commands launch "$1" --non-blocking --infile "$t" | tail -1)
# poll its output every 2 s, at most SECS s, until the marker appears
for i in $(seq $((${3:-300} / 2))); do
	o=$(pos commands show "$id" 2>&1)
	echo "$o" | grep -q "^PRUN-DONE" && break
	sleep 2
done
rm -f "$t"
echo "$o" | grep -v "^PRUN-DONE"
