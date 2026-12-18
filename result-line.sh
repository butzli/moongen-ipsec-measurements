# usage: result_line FROM TO RATE SENT RECEIVED   (function; ipsec.sh, cleartext.sh and transceiver.sh source this file)
# Prints the last line of a run, for one direction: rate reached (Mpps), packets sent, received (with ESP: decrypted
# and authenticated) and lost, or "no result" if a value is missing. Not read by any script.
result_line() {
	if [ -z "$4" ] || [ -z "$5" ]; then echo "RESULT $1 -> $2: no result"; return; fi
	local lost=$(($4 - $5))
	echo "RESULT $1 -> $2: $3 Mpps, sent $4, received $5, lost $lost$(awk -v l=$lost -v s=$4 'BEGIN { if (l != 0 && s > 0) printf " (%.3g %%)", 100 * l / s }')"
}
# result_value TEXT REGEX: the number after REGEX (sed, basic) in a text, first match
result_value() { echo "$1" | sed -n "s/.*$2\([0-9.][0-9.]*\).*/\1/p" | head -1; }
