#!/usr/bin/env python3
"""
验证客户端配置指向的服务器能正确响应
—— 模拟 ECloudAssistant 的完整登录流程
"""
import socket
import struct
import time

# 与 ClientConfig.h 保持一致
HOST = "127.0.0.1"
LOADBALANCE_PORT = 8524
LOGIN_PORT = 9868
SIG_PORT = 6540
RTMP_PORT = 1935

CMD = {0: "Minotor", 1: "ERROR", 2: "Login", 3: "Register", 4: "Destory",
       5: "JOIN", 6: "OBTAINSTREAM", 7: "CREATESTREAM", 8: "PLAYSTREAM",
       9: "DELETESTREAM", 10: "MOUSE", 11: "MOUSEMOVE", 12: "KEY", 13: "WHEEL"}
RESULT = {0: "S_OK", 1: "SERVER_ERROR", 2: "REQUEST_TIMEOUT",
          3: "ALREADY_REDISTERED", 4: "USER_DISAPPEAR",
          5: "ALREADY_LOGIN", 6: "VERFICATE_FAILED"}


def recvn(s, n, timeout=6):
    s.settimeout(timeout)
    buf = b""
    while len(buf) < n:
        d = s.recv(n - len(buf))
        if not d:
            raise ConnectionError("peer closed")
        buf += d
    return buf


def recv_packet(s):
    head = recvn(s, 4)
    ln, cmd = struct.unpack("<HH", head)
    rest = recvn(s, ln - 4) if ln > 4 else b""
    return cmd, ln, rest


print("=" * 70)
print(f"模拟 ECloudAssistant 客户端 → {HOST}")
print("=" * 70)

# ---------- 步骤 1：负载均衡 ----------
print(f"\n[1] 连接负载均衡 :{LOADBALANCE_PORT}")
try:
    s = socket.create_connection((HOST, LOADBALANCE_PORT), timeout=8)
    print("    TCP 连接成功")
    info = struct.pack("<HHQ", 12, 2, int(time.time()))   # Login_Info
    s.sendall(info)
    cmd, ln, rest = recv_packet(s)
    port = struct.unpack("<H", rest[:2])[0]
    ip = rest[2:18].split(b"\x00")[0].decode()
    print(f"    <- cmd={cmd}({CMD.get(cmd,'?')}) len={ln}")
    print(f"    分配登录服务器: {ip}:{port}")
    login_ip, login_port = ip, port
    s.close()
except Exception as e:
    print(f"    FAIL: {e}")
    login_ip, login_port = HOST, LOGIN_PORT

# ---------- 步骤 2：登录服务 ----------
print(f"\n[2] 连接登录服务器 {login_ip}:{login_port}")
CODE = b"DEMO01"
try:
    s = socket.create_connection((login_ip, login_port), timeout=8)
    print("    TCP 连接成功")

    # 先注册（如果已存在会返回 ALREADY_REDISTERED）
    reg = (CODE.ljust(20, b"\x00") + b"demouser".ljust(20, b"\x00")
           + b"13800001111".ljust(12, b"\x00") + b"pw123".ljust(20, b"\x00")
           + struct.pack("<Q", int(time.time())))
    s.sendall(struct.pack("<HH", 4 + len(reg), 3) + reg)
    cmd, ln, rest = recv_packet(s)
    rc = struct.unpack("<i", rest[:4])[0]
    print(f"    Register -> cmd={cmd}({CMD.get(cmd,'?')}) result={rc}({RESULT.get(rc,'?')})")

    # 再登录
    login = (CODE.ljust(20, b"\x00") + b"13800001111".ljust(12, b"\x00")
             + b"pw123".ljust(33, b"\x00") + struct.pack("<Q", int(time.time())))
    s.sendall(struct.pack("<HH", 4 + len(login), 2) + login)
    cmd, ln, rest = recv_packet(s)
    rc = struct.unpack("<i", rest[:4])[0]
    sig_port = struct.unpack("<H", rest[4:6])[0]
    sig_ip = rest[6:22].split(b"\x00")[0].decode()
    print(f"    Login    -> cmd={cmd}({CMD.get(cmd,'?')}) result={rc}({RESULT.get(rc,'?')})")
    if rc == 0:
        print(f"    => 信令服务器: {sig_ip}:{sig_port}  ✓")
        sig_target = (sig_ip, sig_port)
    else:
        sig_target = (HOST, SIG_PORT)
    s.close()
except Exception as e:
    print(f"    FAIL: {e}")
    sig_target = (HOST, SIG_PORT)

# ---------- 步骤 3：信令服务 ----------
print(f"\n[3] 连接信令服务器 {sig_target[0]}:{sig_target[1]}")
try:
    s = socket.create_connection(sig_target, timeout=8)
    print("    TCP 连接成功")
    jb = CODE.ljust(10, b"\x00")
    s.sendall(struct.pack("<HH", 4 + len(jb), 5) + jb)
    cmd, ln, rest = recv_packet(s)
    rc = struct.unpack("<i", rest[:4])[0]
    print(f"    JOIN('{CODE.decode()}') -> cmd={cmd}({CMD.get(cmd,'?')}) result={rc}({RESULT.get(rc,'?')})")
    if rc == 0:
        print("    => 进入房间成功 ✓")
    s.close()
except Exception as e:
    print(f"    FAIL: {e}")

# ---------- 步骤 4：RTMP 端口 ----------
print(f"\n[4] RTMP 端口 :{RTMP_PORT}")
try:
    s = socket.create_connection((HOST, RTMP_PORT), timeout=8)
    print("    TCP 连接成功（RTMP 服务在线）✓")
    s.close()
except Exception as e:
    print(f"    FAIL: {e}")

print("\n" + "=" * 70)
print("客户端配置验证完成")
print("=" * 70)