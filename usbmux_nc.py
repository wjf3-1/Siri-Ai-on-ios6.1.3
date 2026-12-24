#!/usr/bin/env python3
import os
import plistlib
import select
import socket
import struct
import sys


def send_plist(sock, payload, tag=1):
    data = plistlib.dumps(payload)
    sock.sendall(struct.pack('<IIII', 16 + len(data), 1, 8, tag) + data)


def recv_plist(sock):
    hdr = b''
    while len(hdr) < 16:
        chunk = sock.recv(16 - len(hdr))
        if not chunk:
            raise EOFError("usbmuxd closed")
        hdr += chunk
    length, _, _, _ = struct.unpack('<IIII', hdr)
    body = b''
    while len(body) < length - 16:
        chunk = sock.recv((length - 16) - len(body))
        if not chunk:
            raise EOFError("usbmuxd closed")
        body += chunk
    return plistlib.loads(body)


def main():
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 22
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.connect('/var/run/usbmuxd')
    send_plist(s, {'MessageType': 'ListDevices', 'ClientVersionString': 'aisiri6', 'ProgName': 'aisiri6'})
    devices = recv_plist(s).get('DeviceList', [])
    s.close()
    if not devices:
        sys.stderr.write("No USB iOS device found\n")
        sys.exit(1)

    dev_id = devices[0]['DeviceID']
    mux = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    mux.connect('/var/run/usbmuxd')
    send_plist(mux, {
        'MessageType': 'Connect',
        'DeviceID': dev_id,
        'PortNumber': socket.htons(port),
        'ClientVersionString': 'aisiri6',
        'ProgName': 'aisiri6'
    })
    res = recv_plist(mux)
    if res.get('Number') != 0:
        sys.stderr.write(f"usbmuxd connect failed: {res}\n")
        sys.exit(1)

    stdin_fd = sys.stdin.fileno()
    stdout_fd = sys.stdout.fileno()
    mux_fd = mux.fileno()

    while True:
        r, _, _ = select.select([stdin_fd, mux_fd], [], [])
        if stdin_fd in r:
            data = os.read(stdin_fd, 65536)
            if not data:
                break
            mux.sendall(data)
        if mux_fd in r:
            data = mux.recv(65536)
            if not data:
                break
            os.write(stdout_fd, data)


if __name__ == '__main__':
    main()
