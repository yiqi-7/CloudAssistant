#!/usr/bin/env python3
"""
云助教服务端 · 端到端协议测试

不依赖客户端，直接用原始 socket 验证整条信令链路：
  1. 负载均衡 :8524   —— 发 Login_Info，期望收到 LoginReply(登录服务器 IP/端口)
  2. 登录服务 :9868   —— 发 UserRegister，期望收到 RegisterResult
  3. 信令服务 :6540   —— 两个客户端 JOIN，验证房间登记与互斥

协议结构体全部来自 ENET/{LoginServer,SigServer}/define.h，#pragma pack(1)。
"""
import socket
import struct
import sys
import time

HOST = "127.0.0.1"
LB_PORT = 8524
LOGIN_PORT = 9868
SIG_PORT = 6540

PASS, FAIL = [], []


def ok(m):
    PASS.append(m)
    print(f"  [ok]   {m}")


def bad(m):
    FAIL.append(m)
    print(f"  [FAIL] {m}")


def conn(host, port, timeout=5):
    s = socket.create_connection((host, port), timeout=timeout)
    s.settimeout(timeout)
    return s


def recvn(s, n):
    buf = b""
    while len(buf) < n:
        d = s.recv(n - len(buf))
        if not d:
            raise ConnectionError("peer closed")
        buf += d
    return buf


# ------------------------------------------------------------------
# 1. 负载均衡
# ------------------------------------------------------------------
def test_loadbalance():
    print("\n[1] 负载均衡服务 :%d" % LB_PORT)
    try:
        s = conn(HOST, LB_PORT)
    except Exception as e:
        bad(f"连接失败: {e}")
        return

    # Login_Info { packet_head {u16 len; u16 cmd} ; u64 timestamp }
    # cmd = Login = 2
    ts = int(time.time())
    pkt = struct.pack("<HHQ", 12, 2, ts)
    s.sendall(pkt)

    try:
        head = recvn(s, 4)
        ln, cmd = struct.unpack("<HH", head)
        rest = recvn(s, ln - 4) if ln > 4 else b""
        # LoginReply { head; u16 port; char ip[16] }
        port = struct.unpack("<H", rest[:2])[0] if len(rest) >= 2 else 0
        ip = rest[2:18].split(b"\x00")[0].decode("utf-8", "replace")
        if cmd == 2 and ip:
            ok(f"LoginReply: cmd={cmd} len={ln} -> 登录服务器 {ip}:{port}")
        else:
            bad(f"LoginReply 异常: cmd={cmd} len={ln} ip='{ip}' port={port}")
    except Exception as e:
        bad(f"接收失败: {e}")
    finally:
        s.close()


# ------------------------------------------------------------------
# 2. 登录服务
# ------------------------------------------------------------------
def test_login(code="TEST01"):
    print("\n[2] 登录服务 :%d" % LOGIN_PORT)
    try:
        s = conn(HOST, LOGIN_PORT)
    except Exception as e:
        bad(f"连接失败: {e}")
        return

    # UserRegister 结构（来自 LoginServer/define.h，pack(1)）：
    #   packet_head (4)
    #   char code[20]; char name[20]; char count[12]; char passwd[20]
    #   u64 timestamp
    # => 4 + 20 + 20 + 12 + 20 + 8 = 84
    body = (
        code.encode().ljust(20, b"\x00")
        + b"testname".ljust(20, b"\x00")
        + b"13800000000".ljust(12, b"\x00")
        + b"123456".ljust(20, b"\x00")
        + struct.pack("<Q", int(time.time()))
    )
    pkt = struct.pack("<HH", 4 + len(body), 3) + body  # cmd = Register = 3
    s.sendall(pkt)

    try:
        head = recvn(s, 4)
        ln, cmd = struct.unpack("<HH", head)
        rest = recvn(s, ln - 4) if ln > 4 else b""
        rc = struct.unpack("<i", rest[:4])[0] if len(rest) >= 4 else -1
        names = {0: "S_OK", 1: "SERVER_ERROR", 2: "REQUEST_TIMEOUT",
                 3: "ALREADY_REDISTERED"}
        if cmd == 3:
            ok(f"RegisterResult: cmd={cmd} result={rc}({names.get(rc,'?')})")
        else:
            bad(f"意外应答: cmd={cmd} len={ln}")
    except Exception as e:
        bad(f"接收失败: {e}")
    finally:
        s.close()


# ------------------------------------------------------------------
# 3. 信令服务
# ------------------------------------------------------------------
def test_sig():
    print("\n[3] 信令服务 :%d" % SIG_PORT)
    try:
        a = conn(HOST, SIG_PORT)
    except Exception as e:
        bad(f"连接失败: {e}")
        return

    # Join_body { head; char id[10] }  cmd = JOIN = 5
    def join(sock, cid):
        body = cid.encode().ljust(10, b"\x00")
        sock.sendall(struct.pack("<HH", 4 + len(body), 5) + body)
        head = recvn(sock, 4)
        ln, cmd = struct.unpack("<HH", head)
        rest = recvn(sock, ln - 4) if ln > 4 else b""
        rc = struct.unpack("<i", rest[:4])[0] if len(rest) >= 4 else -1
        return cmd, rc

    try:
        cmd, rc = join(a, "AAAA")
        if cmd == 5 and rc == 0:
            ok(f"客户端 A JOIN('AAAA') -> SUCCESSFUL")
        else:
            bad(f"客户端 A JOIN 失败 rc={rc}")

        # 同 id 再 JOIN 应被拒绝
        b = conn(HOST, SIG_PORT)
        cmd, rc = join(b, "AAAA")
        if cmd == 5 and rc != 0:
            ok(f"重复 JOIN('AAAA') -> 被拒绝 rc={rc}（预期行为）")
        else:
            bad(f"重复 JOIN 未被拒绝 rc={rc}")
        b.close()

        # 新 id 应成功
        c = conn(HOST, SIG_PORT)
        cmd, rc = join(c, "BBBB")
        if cmd == 5 and rc == 0:
            ok(f"客户端 C JOIN('BBBB') -> SUCCESSFUL")
        else:
            bad(f"客户端 C JOIN 失败 rc={rc}")
        c.close()

    except Exception as e:
        bad(f"信令测试异常: {e}")
    finally:
        a.close()


if __name__ == "__main__":
    print("=" * 60)
    print(f"云助教服务端端到端测试 @ {HOST}")
    print("=" * 60)
    test_loadbalance()
    test_login()
    test_sig()
    print("\n" + "=" * 60)
    print(f"PASS: {len(PASS)}   FAIL: {len(FAIL)}")
    for f in FAIL:
        print("  - " + f)
    print("RESULT:", "PASS" if not FAIL else "FAIL")
    sys.exit(0 if not FAIL else 1)