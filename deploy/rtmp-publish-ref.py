#!/usr/bin/env python3
"""
RTMP 推流参考实现（最小可用）
用途：独立验证服务端 RtmpSvr 能否正确处理 publish。
  - 若本脚本能 publish 成功 → 服务端 OK，问题在 Qt 客户端
  - 若本脚本也失败 → 服务端有 bug

协议要点（本脚本严格遵守）：
  1. C0+C1(1537) → 收 S0+S1+S2(3073) → 发 C2(1536，回显 S1)
  2. SET_CHUNK_SIZE 这条消息本身必须用旧的 chunk size(128) 发送
  3. 首块 fmt=0（完整 11 字节消息头），续块 fmt=3（仅 1 字节基础头）
"""
import socket, os
import struct
import sys
import time

HOST = os.environ.get("YZJ_SERVER_HOST", "127.0.0.1")
PORT = 1935
APP = "live"
STREAM = "pytest_1"

CSID_CONTROL = 2
CSID_COMMAND = 3
CSID_STREAM = 8
CHUNK = 128


# ---------------- AMF0 ----------------
def amf_str(s):
    b = s.encode()
    return b"\x02" + struct.pack(">H", len(b)) + b


def amf_num(n):
    return b"\x00" + struct.pack(">d", float(n))


def amf_bool(v):
    return b"\x01" + (b"\x01" if v else b"\x00")


def amf_null():
    return b"\x05"


def amf_obj(d):
    out = b"\x03"
    for k, v in d:
        kb = k.encode()
        out += struct.pack(">H", len(kb)) + kb + v
    out += b"\x00\x00\x09"
    return out


# ---------------- 分块发送 ----------------
def send_msg(sock, csid, msg_type, payload, stream_id=0, timestamp=0):
    """按 RTMP 规范分块：首块 fmt0，续块 fmt3。"""
    n = len(payload)
    out = bytearray()
    # fmt0 基础头
    out += bytes([csid & 0x3F])
    # fmt0 消息头：timestamp(3) length(3) type(1) streamid(4,LE)
    out += struct.pack(">I", timestamp)[1:4]
    out += struct.pack(">I", n)[1:4]
    out += bytes([msg_type])
    out += struct.pack("<I", stream_id)
    # 首块 payload
    off = 0
    take = min(n, CHUNK)
    out += payload[:take]
    off += take
    # 续块：fmt3（仅 1 字节基础头）
    while off < n:
        out += bytes([0xC0 | (csid & 0x3F)])
        take = min(n - off, CHUNK)
        out += payload[off:off + take]
        off += take
    sock.sendall(bytes(out))
    return len(out)


def recv_exact(sock, n, timeout=6):
    sock.settimeout(timeout)
    buf = b""
    while len(buf) < n:
        d = sock.recv(n - len(buf))
        if not d:
            raise ConnectionError("peer closed (got %d/%d)" % (len(buf), n))
        buf += d
    return buf


# ---------------- 解析返回的 chunk（简化版） ----------------
class ChunkReader:
    def __init__(self, sock):
        self.sock = sock
        self.buf = b""
        self.in_chunk = CHUNK   # 必须跟随对端下发的 SET_CHUNK_SIZE
        self.msgs = []

    def _fill(self, need, timeout=2.0):
        self.sock.settimeout(timeout)
        while len(self.buf) < need:
            d = self.sock.recv(65536)
            if not d:
                raise ConnectionError("closed")
            self.buf += d

    def parse_one(self):
        """解析一条完整消息，返回 (type, stream_id, payload) 或 None"""
        # 基础头
        self._fill(1)
        b0 = self.buf[0]
        fmt = b0 >> 6
        csid = b0 & 0x3F
        hl = 1
        if csid == 0:
            self._fill(2); csid = 64 + self.buf[1]; hl = 2
        elif csid == 1:
            self._fill(3); csid = 64 + self.buf[1] + self.buf[2] * 256; hl = 3

        # 消息头长度
        mhl = {0: 11, 1: 7, 2: 3, 3: 0}[fmt]
        self._fill(hl + mhl)
        hdr = self.buf[hl:hl + mhl]
        length = None
        mtype = None
        sid = 0
        ts = 0
        if fmt <= 2:
            ts = int.from_bytes(hdr[0:3], "big")
        if fmt <= 1:
            length = int.from_bytes(hdr[3:6], "big")
            mtype = hdr[6]
        if fmt == 0:
            sid = struct.unpack("<I", hdr[7:11])[0]

        if length is None:
            # fmt2/3：用之前记录
            return None

        # 读 payload（可能跨多个 chunk）
        payload = b""
        need = length
        pos = hl + mhl
        while len(payload) < need:
            take = min(self.in_chunk, need - len(payload))
            self._fill(pos + take)
            payload += self.buf[pos:pos + take]
            pos += take
            if len(payload) < need:
                # 续块头
                self._fill(pos + 1)
                nb = self.buf[pos]
                nfmt = nb >> 6
                if nfmt != 3:
                    raise ValueError("expected fmt3 continuation, got fmt=%d" % nfmt)
                pos += 1
        self.buf = self.buf[pos:]
        # 对端下发 SET_CHUNK_SIZE 后，后续消息按新长度切分
        if mtype == 1 and len(payload) == 4:
            self.in_chunk = struct.unpack(">I", payload)[0]
            print("    (对端 SET_CHUNK_SIZE = %d，后续按此解析)" % self.in_chunk)
        return (mtype, sid, payload)


def main():
    print("=" * 66)
    print("RTMP 参考推流测试 -> %s:%d  stream=%s/%s" % (HOST, PORT, APP, STREAM))
    print("=" * 66)

    s = socket.create_connection((HOST, PORT), timeout=8)
    print("[1] TCP 连接成功")

    # ---- 握手 ----
    c1 = struct.pack(">II", int(time.time()) & 0xFFFFFFFF, 0) + b"\x00" * 1528
    s.sendall(b"\x03" + c1)
    print("[2] 已发送 C0+C1 (1537)")

    resp = recv_exact(s, 1 + 1536 + 1536)
    print("[3] 收到 S0+S1+S2 (%d 字节), S0=%d" % (len(resp), resp[0]))
    s1 = resp[1:1 + 1536]
    s.sendall(s1)
    print("[4] 已发送 C2 (1536, 回显 S1)")

    cr = ChunkReader(s)

    # ---- SET_CHUNK_SIZE(128)：用旧 chunk size 发送，等于 no-op ----
    send_msg(s, CSID_CONTROL, 1, struct.pack(">I", CHUNK))
    print("[5] 已发送 SET_CHUNK_SIZE(%d)" % CHUNK)

    # ---- connect ----
    payload = amf_str("connect") + amf_num(1) + amf_obj([
        ("app", amf_str(APP)),
        ("type", amf_str("nonprivate")),
        ("flashVer", amf_str("FMLE/3.0")),
        ("tcUrl", amf_str("rtmp://%s:%d/%s" % (HOST, PORT, APP))),
    ])
    send_msg(s, CSID_COMMAND, 20, payload)
    print("[6] 已发送 connect")

    # ---- 读响应 ----
    got_connect = False
    deadline = time.time() + 8
    while time.time() < deadline:
        try:
            m = cr.parse_one()
        except Exception as e:
            print("    解析异常:", e)
            break
        if m is None:
            continue
        mtype, sid, pl = m
        print("    <- 消息 type=%d stream=%d len=%d" % (mtype, sid, len(pl)))
        if mtype == 20 and b"_result" in pl:
            got_connect = True
            print("    [OK] 收到 _result（connect 成功）")
            break
        if mtype == 20 and b"_error" in pl:
            print("    [FAIL] 收到 _error")
            return 1

    if not got_connect:
        print("[FAIL] 未收到 connect 的 _result —— 服务端没正确响应")
        return 1

    # ---- createStream ----
    payload = amf_str("createStream") + amf_num(2) + amf_null()
    send_msg(s, CSID_COMMAND, 20, payload)
    print("[7] 已发送 createStream")

    stream_id = 0
    deadline = time.time() + 6
    while time.time() < deadline:
        m = cr.parse_one()
        if m is None:
            continue
        mtype, sid, pl = m
        if mtype == 20 and b"_result" in pl:
            # 解析 AMF0，取最后一个 number 作为 stream id
            nums = []
            i = 0
            while i < len(pl):
                t = pl[i]
                if t == 0x00:      # number
                    if i + 9 <= len(pl):
                        nums.append(struct.unpack(">d", pl[i + 1:i + 9])[0])
                    i += 9
                elif t == 0x02:    # string
                    ln = struct.unpack(">H", pl[i + 1:i + 3])[0]
                    i += 3 + ln
                elif t == 0x05:    # null
                    i += 1
                elif t == 0x01:    # bool
                    i += 2
                elif t == 0x03:    # object start
                    i += 1
                    while i + 2 < len(pl) and not (pl[i] == 0 and pl[i + 1] == 0 and pl[i + 2] == 9):
                        klen = struct.unpack(">H", pl[i:i + 2])[0]
                        i += 2 + klen
                        vt = pl[i]
                        if vt == 0x00:
                            i += 9
                        elif vt == 0x01:
                            i += 2
                        elif vt == 0x02:
                            sl = struct.unpack(">H", pl[i + 1:i + 3])[0]
                            i += 3 + sl
                        else:
                            i += 1
                    i += 3
                else:
                    i += 1
            if nums:
                stream_id = int(nums[-1])
            print("    [OK] createStream _result, stream_id=%d" % stream_id)
            break

    if stream_id == 0:
        print("[FAIL] 没解析出 stream_id")
        return 1

    # ---- publish ----
    payload = (amf_str("publish") + amf_num(3) + amf_null()
               + amf_str(STREAM) + amf_str("live"))
    send_msg(s, CSID_STREAM, 20, payload, stream_id=stream_id)
    print("[8] 已发送 publish('%s')" % STREAM)

    published = False
    deadline = time.time() + 8
    while time.time() < deadline:
        try:
            m = cr.parse_one()
        except Exception as e:
            print("    解析异常:", e)
            break
        if m is None:
            continue
        mtype, sid, pl = m
        if mtype == 20:
            if b"Publish.Start" in pl or b"publish.start" in pl:
                print("    [OK] 收到 NetStream.Publish.Start —— 服务端接受推流！")
                published = True
                break
            if b"BadName" in pl or b"error" in pl:
                print("    [FAIL] onStatus:", pl[:200])
                return 1

    if not published:
        print("[FAIL] 未收到 Publish.Start")
        return 1

    # ---- 发几帧假的 H.264（AVC sequence header + 关键帧标记） ----
    print("[9] 开始发送 FLV 视频帧 ...")
    def flv_video(ts, data):
        return struct.pack(">B", 0x17) + struct.pack(">I", ts)[1:4] + b"\x00\x00\x00" + data

    # AVC sequence header（假的 SPS/PPS，服务端不应解析内容）
    avc_seq = bytes([0x17, 0x00, 0x00, 0x00, 0x00,
                     0x01, 0x42, 0xC0, 0x1F, 0xFF, 0xE1, 0x00, 0x04, 0x67, 0x42, 0xC0, 0x1F,
                     0x01, 0x00, 0x04, 0x68, 0xCE, 0x3C, 0x80])
    send_msg(s, CSID_STREAM, 9, avc_seq, stream_id=stream_id, timestamp=0)
    for i in range(20):
        ts = i * 40
        body = bytes([0x17, 0x01, 0x00, 0x00, 0x00]) + b"\xAA" * 200
        send_msg(s, CSID_STREAM, 9, body, stream_id=stream_id, timestamp=ts)
        time.sleep(0.04)
    print("[10] 已发送 21 帧（1 个 sequence header + 20 个视频帧）")

    # ---- 等服务端广播（这里只是确认连接没被踢） ----
    time.sleep(1)
    print("[11] 保持 3 秒，观察连接是否存活 ...")
    try:
        s.settimeout(3)
        d = s.recv(4096)
        print("    服务端返回 %d 字节（可能是 onStatus/控制消息）" % len(d))
    except socket.timeout:
        print("    无额外数据（正常）")

    print("\n" + "=" * 66)
    print("结论：服务端 RTMP publish 流程 OK ✓")
    print("=" * 66)
    s.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())