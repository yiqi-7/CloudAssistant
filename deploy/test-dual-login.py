#!/usr/bin/env python3
"""验证多识别码登录流程（模拟单机双开）"""
import socket, struct, time

HOST = "127.0.0.1"
RESULT = {0:"S_OK",1:"SERVER_ERROR",2:"REQUEST_TIMEOUT",3:"ALREADY_REDISTERED",
          4:"USER_DISAPPEAR",5:"ALREADY_LOGIN",6:"VERFICATE_FAILED"}

def recv_packet(s):
    s.settimeout(6)
    h = b""
    while len(h) < 4:
        d = s.recv(4-len(h))
        if not d: raise ConnectionError("closed")
        h += d
    ln, cmd = struct.unpack("<HH", h)
    rest = b""
    while len(rest) < ln-4:
        d = s.recv(ln-4-len(rest))
        if not d: raise ConnectionError("closed")
        rest += d
    return cmd, ln, rest

def register(code, acct):
    s = socket.create_connection((HOST, 9868), timeout=8)
    body = (code.encode().ljust(20,b"\0") + (code+"user").encode().ljust(20,b"\0")
            + acct.encode().ljust(12,b"\0") + b"pw".ljust(20,b"\0")
            + struct.pack("<Q", int(time.time())))
    s.sendall(struct.pack("<HH", 4+len(body), 3) + body)
    cmd, ln, rest = recv_packet(s)
    s.close()
    return struct.unpack("<i", rest[:4])[0]

def login(code, acct):
    s = socket.create_connection((HOST, 9868), timeout=8)
    body = (code.encode().ljust(20,b"\0") + acct.encode().ljust(12,b"\0")
            + b"pw".ljust(33,b"\0") + struct.pack("<Q", int(time.time())))
    s.sendall(struct.pack("<HH", 4+len(body), 2) + body)
    cmd, ln, rest = recv_packet(s)
    rc = struct.unpack("<i", rest[:4])[0]
    port = struct.unpack("<H", rest[4:6])[0] if len(rest)>=6 else 0
    ip = rest[6:22].split(b"\x00")[0].decode("utf-8","replace") if len(rest)>=22 else ""
    s.close()
    return rc, ip, port

print("="*60)
for code, acct in [("111","13800000111"), ("222","13800000222")]:
    rc = register(code, acct)
    print(f"[register] {code}: {rc} ({RESULT.get(rc,'?')})")
    rc2, ip, port = login(code, acct)
    print(f"[login]    {code}: {rc2} ({RESULT.get(rc2,'?')}) -> {ip}:{port}")
print("="*60)