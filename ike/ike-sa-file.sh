#!/bin/bash
# usage (on the node): ROLE=peers|gateway ike-sa-file.sh
# Prints the SAs negotiated by strongSwan (ike-setup.sh) as SA file for ipsec-gen.lua, ipsec-sink.lua and
# ipsec-transceiver.lua (--sa-file): direction (out = sent by this node), SPI, key + salt, outer source, outer
# destination, inner source, inner destination, "esn" if negotiated; sorted by direction and by the address of the
# peer on the peers side. The inner address follows from the outer one by the address plan of ike-setup.sh:
# 10.0.X.Y (peer) -> 192.168.X.Y, 10.0.16.1 (stoi or the appliance) -> 192.168.16.2.
# one line per SA from the states of the kernel, then sorted: out before in, then by outer source and destination
ip xfrm state | awk -v role=$ROLE '
	function inner(a,  o) { if (a == "10.0.16.1") return "192.168.16.2"; split(a, o, "."); return "192.168." o[3] "." o[4] }
	/^src/ { src = $2; dst = $4; esn = "" }
	/flag.* esn/ { esn = "esn" }
	# by the first word, not as a substring: an SPI such as 0xc6caeadb contains "aead"
	$1 == "proto" && $2 == "esp" { spi = $4 }
	# key line: one SA line; out = sent by this node, i.e. source 10.0.16.1 on the gateway side, any other on the peers side
	$1 == "aead" { print ((src == "10.0.16.1") == (role == "gateway") ? "out" : "in"), spi, $3, src, dst, inner(src), inner(dst), esn }
' | sort -k1,1r -k4,4V -k5,5V
