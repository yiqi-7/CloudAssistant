#!/usr/bin/env python3
"""
SQL 注入防护验证：向登录服务发送带注入 payload 的注册请求，
预期被识别码白名单拦截（服务端日志出现 "Insert rejected: invalid usercode"），
且数据库中不会新增该行。
"""
import os
import socket
import struct
import sys
import time

HOST = os.environ.get("YZJ_SERVER_HOST", "127.0.0.1")
PORT = int(os.environ.get("YZJ_LOGIN_PORT", "9868"))

PAYLOADS = [
    b"x' OR '1'='1",                 # 经典 OR 注入
    b"'; DROP TABLE clients; --",    # 堆叠/注释注入
    b"a' UNION SELECT * FROM clients --",
]


def send_register(code: bytes) -> tuple:
    s = socket.create_connection((HOST, PORT), timeout=6)
    body = (code.ljust(20, b"\0")
            + b"inj".ljust(20, b"\0")
            + b"13800000099".ljust(12, b"\0")
            + b"pw".ljust(20, b"\0")
            + struct.pack("<Q", int(time.time())))
    pkt = struct.pack("<HH", 4 + len(body), 3) + body
    s.sendall(pkt)
    try:
        d = s.recv(64)
    except socket.timeout:
        d = b""
    finally:
        s.close()
    if len(d) >= 8:
        _ln, cmd = struct.unpack("<HH", d[:4])
        rc = struct.unpack("<i", d[4:8])[0]
        return cmd, rc
    return None, None


def main():
    print("=" * 64)
    print("SQL 注入防护验证 -> %s:%d" % (HOST, PORT))
    print("=" * 64)
    for p in PAYLOADS:
        try:
            cmd, rc = send_register(p)
            status = "已被拦截/无正常应答" if rc != 0 else "⚠ 竟然返回成功"
            print("  payload=%-32r cmd=%s result=%s  %s" % (p, cmd, rc, status))
        except Exception as e:
            print("  payload=%-32r 连接异常: %s" % (p, e))
    print("=" * 64)
    print("请到服务端日志确认出现 'Insert rejected: invalid usercode'，")
    print("并用 mysql 确认 clients 表没有新增 CODE 为注入串的行。")


if __name__ == "__main__":
    sys.exit(main())