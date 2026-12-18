#!/bin/bash
# usage: [DUT=1] ike-down.sh
# Stops strongSwan on pact and stoi (DUT=1: on avax). This deletes the tunnels and their SAs in the kernels and, with
# the appliance, there.
# Run on coinbase.
NODES="pact stoi"; [ -n "$DUT" ] && NODES=avax
for node in $NODES; do
	ssh $node "systemctl stop strongswan"
done
