#!/usr/bin/env python3
# usage (on stoi): udp-count.py [SECONDS] [ike]
# Counts the UDP datagrams arriving on 10.1.0.1:5678 (with "ike": 192.168.16.2:5678, the address plan of
# ike-setup.sh), i.e. the decrypted inner packets of ipsec-gen.lua, per source address and payload length. Stops
# SECONDS (default 60) after the start, 3 s after the last datagram or at SIGTERM, and then prints the counts.
import collections
import signal
import socket
import sys
import time

limit = float(sys.argv[1]) if len(sys.argv) > 1 else 60
# socket with a receive buffer of 64 MiB, forced beyond the system limit (33 = SO_RCVBUFFORCE, which the socket
# module does not define), and a timeout of 0.5 s, so that the loop checks its stop conditions
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.setsockopt(socket.SOL_SOCKET, 33, 64 << 20)
s.bind(("192.168.16.2" if len(sys.argv) > 2 and sys.argv[2] == "ike" else "10.1.0.1", 5678))
s.settimeout(0.5)
# datagrams per (source address, source port, payload length); end time, time of the last datagram, stop flag
seen = collections.Counter()
end, last, stop = time.time() + limit, None, []
# SIGTERM (pkill in kernel-rx.sh) ends the loop, so that the counts are printed at once
signal.signal(signal.SIGTERM, lambda *a: stop.append(1))
while not stop and time.time() < end and (last is None or time.time() - last < 3):
    try:
        data, (src, port) = s.recvfrom(65535)
    except socket.timeout:
        continue
    seen[(src, port, len(data))] += 1
    last = time.time()
for (src, port, size), n in sorted(seen.items()):
    print("from %s:%d, UDP payload %d B: %d datagrams" % (src, port, size, n))
print("UDP datagrams received: %d" % sum(seen.values()))
