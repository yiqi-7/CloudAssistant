#!/usr/bin/env python3
"""
RTMP 抓包监听器：伪装成 RTMP 服务端，只做握手 + 打印客户端发来的所有字节。
用途：把 Qt 客户端发出的 C2 / SET_CHUNK_SIZE / connect 报文原始字节 dump 出来，
     与正确的参考实现逐字节对比，定位 chunk 编码错误。
"""
import socket, os, struct, sys, time, threading

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 19360
OUT = sys.argv[2] if len(sys.argv) > 2 else "/tmp/rtmp_dump.txt"

log_f = open(OUT, "w", buffering=1)

def log(s):
    print(s)
    log_f.write(s + "\n")

def hexdump(b, tag):
    log("%s (%d bytes):" % (tag, len(b)))
    for i in range(0, min(len(b), 256), 16):
        chunk = b[i:i+16]
        log("  %04x  %-47s  %s" % (i, " ".join("%02x" % c for c in chunk),
                                   "".join(chr(c) if 32 <= c < 127 else "." for c in chunk)))

def handle(conn, addr):
    log("=== 新连接 %s ===" % (addr,))
    # 读 C0+C1
    data = b""
    while len(data) < 1537:
        d = conn.recv(4096)
        if not d:
            break
        data += d
    hexdump(data[:64], "C0C1 前 64 字节")
    # 构造 S0S1S2
    s0 = b"\x03"
    s1 = struct.pack(">II", 0, 0) + b"\x00" * 1528
    s2 = data[1:1537] if len(data) >= 1537 else b"\x00" * 1536
    conn.sendall(s0 + s1 + s2)
    log("已发送 S0+S1+S2 (3073)")
    # 之后把收到的所有东西 dump 出来
    conn.settimeout(12)
    total = b""
    try:
        while True:
            d = conn.recv(65536)
            if not d:
                log("对端关闭")
                break
            total += d
            if len(total) > 8192:
                break
    except socket.timeout:
        log("接收超时")
    hexdump(total[:64], "客户端后续发送（原始前 64 字节）")
    # 前 1536 字节是 C2（回显 S1），跳过后再看真正的报文
    if len(total) > 1536:
        rest = total[1536:]
        hexdump(rest, "跳过 C2(1536) 后的报文")
        parse_chunks(rest)
    else:
        log("只收到 %d 字节（不足 C2）" % len(total))
    conn.close()

def parse_chunks(buf):
    pos = 0
    n = 0
    log("--- chunk 解析 ---")
    while pos + 1 <= len(buf) and n < 8:
        b0 = buf[pos]
        fmt = b0 >> 6
        csid = b0 & 0x3F
        p = pos + 1
        if csid == 0:
            csid = 64 + buf[p]; p += 1
        elif csid == 1:
            csid = 64 + buf[p] + buf[p+1]*256; p += 2
        mhl = {0: 11, 1: 7, 2: 3, 3: 0}[fmt]
        if p + mhl > len(buf):
            log("  #%d fmt=%d csid=%d 头部不完整" % (n, fmt, csid)); break
        hdr = buf[p:p+mhl]
        length = None; mtype = None; ts = 0; sid = 0
        if fmt <= 2: ts = int.from_bytes(hdr[0:3], "big")
        if fmt <= 1:
            length = int.from_bytes(hdr[3:6], "big"); mtype = hdr[6]
        if fmt == 0: sid = struct.unpack("<I", hdr[7:11])[0]
        log("  #%d fmt=%d csid=%d msgtype=%s length=%s streamid=%s ts=%s payload起始偏移=%d"
            % (n, fmt, csid, mtype, length, sid, ts, p + mhl))
        if length is None:
            pos = p + mhl
            n += 1
            continue
        # 跳过 payload（含续块）
        remain = length
        q = p + mhl
        while remain > 0 and q < len(buf):
            take = min(128, remain)
            q += take
            remain -= take
            if remain > 0:
                if q >= len(buf): break
                q += 1   # 续块 fmt3 头
        pos = q
        n += 1
    log("--- 解析结束 ---")

s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("0.0.0.0", PORT))
s.listen(5)
log("监听 :%d ..." % PORT)
try:
    while True:
        conn, addr = s.accept()
        threading.Thread(target=handle, args=(conn, addr), daemon=True).start()
except KeyboardInterrupt:
    pass
finally:
    s.close()
    log_f.close()