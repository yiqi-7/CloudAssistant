#!/usr/bin/env python3
"""RTMP 服务器握手探针：发 C0+C1，看是否回 S0+S1"""
import socket
import struct
import os
import time

HOST = os.environ.get("YZJ_SERVER_HOST", "127.0.0.1")
PORT = 1935

print("=" * 60)
print(f"RTMP 握手探测 {HOST}:{PORT}")
print("=" * 60)

s = socket.create_connection((HOST, PORT), timeout=8)
print("[1] TCP 连接成功")

# C0: version 3
c0 = bytes([3])
# C1: time(4) + zero(4) + random(1528)
c1 = struct.pack(">II", int(time.time()) & 0xFFFFFFFF, 0) + os.urandom(1528)
s.sendall(c0 + c1)
print(f"[2] 已发送 C0+C1 ({len(c0)+len(c1)} 字节)")

s.settimeout(8)
try:
    data = b""
    while len(data) < 1 + 1536:
        chunk = s.recv(4096)
        if not chunk:
            print("[3] 服务器关闭了连接")
            break
        data += chunk
        if len(data) >= 1 + 1536:
            break
    print(f"[3] 收到 {len(data)} 字节")

    if len(data) >= 1:
        print(f"    S0 version = {data[0]} (期望 3)")
    if len(data) >= 1537:
        s1 = data[1:1537]
        t = struct.unpack(">I", s1[0:4])[0]
        z = struct.unpack(">I", s1[4:8])[0]
        print(f"    S1 time={t} zero={z} (期望 zero=0)")
        # C2 = 回显 S1
        s.sendall(s1)
        print("[4] 已发送 C2（回显 S1）")
        print("    => 服务器握手正常 ✓")

        # 尝试发 AMF0 connect
        # 简单验证：等一会儿看服务器是否主动发数据
        s.settimeout(3)
        try:
            extra = s.recv(4096)
            print(f"[5] 握手后服务器主动发送 {len(extra)} 字节: {extra[:32].hex()}")
        except socket.timeout:
            print("[5] 握手后服务器未主动发数据（正常，需客户端发 connect）")
    else:
        print("    => 服务器未返回完整 S0S1 ✗")
except socket.timeout:
    print("[3] 超时：服务器未响应握手 ✗")

s.close()
print("=" * 60)