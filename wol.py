#!/usr/bin/env python3
import socket
import sys
import struct

def wake_on_lan(mac_address, broadcast="255.255.255.255", port=9):
    mac_clean = mac_address.replace(':', '').replace('-', '')
    mac_bytes = bytes.fromhex(mac_clean)
    packet = b'\xff' * 6 + mac_bytes * 16
    
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    sock.sendto(packet, (broadcast, port))
    sock.close()
    print(f"Magic packet sent to {mac_address} at {broadcast}:{port}")

if __name__ == "__main__":
    if len(sys.argv) < 2:
        print("Usage: wol.py <MAC_ADDRESS> [BROADCAST_IP] [PORT]")
        sys.exit(1)
    
    mac = sys.argv[1]
    broadcast = sys.argv[2] if len(sys.argv) > 2 else "255.255.255.255"
    port = int(sys.argv[3]) if len(sys.argv) > 3 else 9
    
    wake_on_lan(mac, broadcast, port)
