#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
VMSERVER-NAS NAS Multi-Protocol Network Discovery Daemon
Announces VMSERVER-NAS NAS to Windows Explorer, Smart TVs, VLC, Kodi, and Mobile File Managers via:
1. mDNS / Bonjour (UDP 5353): _smb._tcp, _webdav._tcp, _http._tcp on VMSERVER-NAS-NAS.local
2. SSDP / UPnP (UDP 1900): MediaServer & Basic Device discovery for Smart TVs & VLC
3. WSD / WS-Discovery (UDP 3702): Windows 10/11 Network Neighborhood Discovery
"""

import os
import sys
import time
import socket
import struct
import threading
import uuid

SERVER_NAME = "VMSERVER-NAS-NAS"
SMB_PORT = 4445
WEBDAV_PORT = 8085
UUID_STR = "2a48b36d-3e7c-40ea-96cc-c8c13dfadb4c"

def get_local_ip():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(('8.8.8.8', 80))
        return s.getsockname()[0]
    except Exception:
        return '127.0.0.1'
    finally:
        s.close()

# --------------------------------------------------------------------------
# 1. SSDP / UPnP Responder (UDP 1900)
# --------------------------------------------------------------------------
def run_ssdp_server(local_ip):
    SSDP_ADDR = "239.255.255.250"
    SSDP_PORT = 1900

    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        sock.bind(('', SSDP_PORT))
        mreq = struct.pack("4sl", socket.inet_aton(SSDP_ADDR), socket.INADDR_ANY)
        sock.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP, mreq)
        sock.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_LOOP, 0)
        sock.settimeout(2.0)
    except Exception as e:
        print(f"[SSDP] Bind failed: {e}", file=sys.stderr)
        return

    print(f"[SSDP] Listening on {SSDP_ADDR}:{SSDP_PORT}", flush=True)

    while True:
        try:
            data, addr = sock.recvfrom(2048)
            if not data or addr[0] == local_ip:
                continue
            msg = data.decode('utf-8', errors='ignore')
            if "M-SEARCH" in msg:
                response = (
                    f"HTTP/1.1 200 OK\r\n"
                    f"CACHE-CONTROL: max-age=1800\r\n"
                    f"DATE: {time.strftime('%a, %d %b %Y %H:%M:%S GMT', time.gmtime())}\r\n"
                    f"EXT:\r\n"
                    f"LOCATION: http://{local_ip}:{WEBDAV_PORT}/\r\n"
                    f"SERVER: Linux/6.x UPnP/1.0 VMSERVER-NAS-NAS/1.0\r\n"
                    f"ST: urn:schemas-upnp-org:device:Basic:1\r\n"
                    f"USN: uuid:{UUID_STR}::urn:schemas-upnp-org:device:Basic:1\r\n"
                    f"\r\n"
                )
                sock.sendto(response.encode('utf-8'), addr)
        except socket.timeout:
            pass
        except Exception:
            time.sleep(0.5)

# --------------------------------------------------------------------------
# 2. WSD (WS-Discovery) Responder (UDP 3702) for Windows Network Explorer
# --------------------------------------------------------------------------
def run_wsd_server(local_ip):
    WSD_ADDR = "239.255.255.250"
    WSD_PORT = 3702

    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        sock.bind(('', WSD_PORT))
        mreq = struct.pack("4sl", socket.inet_aton(WSD_ADDR), socket.INADDR_ANY)
        sock.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP, mreq)
        sock.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_LOOP, 0)
        sock.settimeout(2.0)
    except Exception as e:
        print(f"[WSD] Bind failed: {e}", file=sys.stderr)
        return

    print(f"[WSD] Listening on {WSD_ADDR}:{WSD_PORT}", flush=True)

    while True:
        try:
            data, addr = sock.recvfrom(4096)
            if not data or addr[0] == local_ip:
                continue
            msg = data.decode('utf-8', errors='ignore')
            msg_id = ""
            if "MessageID>" in msg:
                s = msg.split("MessageID>")[1].split("<")[0]
                msg_id = s.strip()

            if "Probe" in msg and msg_id:
                reply_id = f"urn:uuid:{uuid.uuid4()}"
                reply = f"""<?xml version="1.0" encoding="utf-8"?>
<soap:Envelope xmlns:soap="http://www.w3.org/2003/05/soap-envelope" xmlns:wsa="http://schemas.xmlsoap.org/ws/2004/08/addressing" xmlns:wsd="http://schemas.xmlsoap.org/ws/2005/04/discovery" xmlns:pub="http://schemas.microsoft.com/windows/pub/2005/07">
  <soap:Header>
    <wsa:To>http://schemas.xmlsoap.org/ws/2004/08/addressing/role/anonymous</wsa:To>
    <wsa:Action>http://schemas.xmlsoap.org/ws/2005/04/discovery/ProbeMatches</wsa:Action>
    <wsa:MessageID>{reply_id}</wsa:MessageID>
    <wsa:RelatesTo>{msg_id}</wsa:RelatesTo>
  </soap:Header>
  <soap:Body>
    <wsd:ProbeMatches>
      <wsd:ProbeMatch>
        <wsa:EndpointReference>
          <wsa:Address>urn:uuid:{UUID_STR}</wsa:Address>
        </wsa:EndpointReference>
        <wsd:Types>pub:Computer</wsd:Types>
        <wsd:Scopes>ldap: onvif://www.onvif.org/type/Network_Video_Transmitter</wsd:Scopes>
        <wsd:XAddrs>http://{local_ip}:{WEBDAV_PORT}/</wsd:XAddrs>
        <wsd:MetadataVersion>1</wsd:MetadataVersion>
      </wsd:ProbeMatch>
    </wsd:ProbeMatches>
  </soap:Body>
</soap:Envelope>"""
                sock.sendto(reply.encode('utf-8'), addr)
        except socket.timeout:
            pass
        except Exception:
            time.sleep(0.5)

# --------------------------------------------------------------------------
# 3. mDNS / Bonjour Periodic Announcer & Query Responder (UDP 5353)
# --------------------------------------------------------------------------
def encode_dns_name(name):
    parts = name.strip('.').split('.')
    res = b""
    for p in parts:
        b = p.encode('utf-8')
        res += bytes([len(b)]) + b
    return res + b"\x00"

def build_mdns_response(local_ip):
    # Standard DNS response header: ID=0, Flags=0x8400 (Response, Authoritative)
    hdr = struct.pack("!HHHHHH", 0, 0x8400, 0, 4, 0, 0)
    records = b""

    # 1. PTR: _smb._tcp.local -> VMSERVER-NAS-NAS._smb._tcp.local
    ptr_name = encode_dns_name("_smb._tcp.local")
    ptr_target = encode_dns_name(f"{SERVER_NAME}._smb._tcp.local")
    records += ptr_name + struct.pack("!HHIH", 12, 1, 120, len(ptr_target)) + ptr_target

    # 2. SRV: VMSERVER-NAS-NAS._smb._tcp.local -> port 4445, target VMSERVER-NAS-NAS.local
    srv_name = encode_dns_name(f"{SERVER_NAME}._smb._tcp.local")
    host_target = encode_dns_name(f"{SERVER_NAME}.local")
    srv_data = struct.pack("!HHH", 0, 0, SMB_PORT) + host_target
    records += srv_name + struct.pack("!HHIH", 33, 1, 120, len(srv_data)) + srv_data

    # 3. PTR: _webdav._tcp.local -> VMSERVER-NAS-NAS._webdav._tcp.local
    wd_ptr = encode_dns_name("_webdav._tcp.local")
    wd_target = encode_dns_name(f"{SERVER_NAME}._webdav._tcp.local")
    records += wd_ptr + struct.pack("!HHIH", 12, 1, 120, len(wd_target)) + wd_target

    # 4. A Record: VMSERVER-NAS-NAS.local -> local_ip
    a_name = encode_dns_name(f"{SERVER_NAME}.local")
    ip_bytes = socket.inet_aton(local_ip)
    records += a_name + struct.pack("!HHIH", 1, 1, 120, 4) + ip_bytes

    return hdr + records

def run_mdns_server(local_ip):
    MDNS_ADDR = "224.0.0.251"
    MDNS_PORT = 5353

    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        sock.bind(('', MDNS_PORT))
        mreq = struct.pack("4sl", socket.inet_aton(MDNS_ADDR), socket.INADDR_ANY)
        sock.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP, mreq)
        sock.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 255)
        sock.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_LOOP, 0)
        sock.settimeout(2.0)
    except Exception as e:
        print(f"[mDNS] Bind failed: {e}", file=sys.stderr)
        return

    print(f"[mDNS] Listening on {MDNS_ADDR}:{MDNS_PORT}", flush=True)
    resp_packet = build_mdns_response(local_ip)

    # Periodic broadcast announcer thread (every 60s)
    def periodic_announce():
        while True:
            try:
                sock.sendto(resp_packet, (MDNS_ADDR, MDNS_PORT))
            except Exception:
                pass
            time.sleep(60)

    t = threading.Thread(target=periodic_announce, daemon=True)
    t.start()

    while True:
        try:
            data, addr = sock.recvfrom(2048)
            if not data or addr[0] == local_ip or len(data) < 12:
                continue

            # Check DNS header flags: only answer queries (bit 15 == 0)
            flags = struct.unpack("!H", data[2:4])[0]
            if (flags & 0x8000) != 0:
                # This is a DNS response packet, ignore to prevent feedback loop
                continue

            # If received query containing smb or webdav or DSN
            if b"_smb" in data or b"_webdav" in data or b"DSN" in data or b"local" in data:
                sock.sendto(resp_packet, addr)
        except socket.timeout:
            pass
        except Exception:
            time.sleep(0.5)

def main():
    local_ip = get_local_ip()
    print(f"[*] Starting VMSERVER-NAS NAS Discovery Daemon for {SERVER_NAME} ({local_ip})...", flush=True)

    threads = [
        threading.Thread(target=run_ssdp_server, args=(local_ip,), daemon=True),
        threading.Thread(target=run_wsd_server, args=(local_ip,), daemon=True),
        threading.Thread(target=run_mdns_server, args=(local_ip,), daemon=True),
    ]

    for t in threads:
        t.start()

    while True:
        time.sleep(60)

if __name__ == "__main__":
    main()
