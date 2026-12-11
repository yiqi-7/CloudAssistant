#!/usr/bin/env python3
"""
RTMP 播放器参考实现：验证服务端发给播放端的数据是否合法。
握手 → connect → createStream → play → 持续接收并 dump 每条 RTMP 消息。
"""
import socket, os, struct, sys, time

HOST = os.environ.get("YZJ_SERVER_HOST", "127.0.0.1")
PORT = 1935
APP = "live"
STREAM = "111_2"
CHUNK = 128


def amf_str(s):
    b = s.encode(); return b"\x02" + struct.pack(">H", len(b)) + b
def amf_num(n):
    return b"\x00" + struct.pack(">d", float(n))
def amf_null():
    return b"\x05"
def amf_obj(d):
    out = b"\x03"
    for k, v in d:
        kb = k.encode(); out += struct.pack(">H", len(kb)) + kb + v
    return out + b"\x00\x00\x09"


def send_msg(sock, csid, mtype, payload, stream_id=0, ts=0, chunk=CHUNK):
    n = len(payload); out = bytearray()
    out += bytes([csid & 0x3F])
    out += struct.pack(">I", ts)[1:4]
    out += struct.pack(">I", n)[1:4]
    out += bytes([mtype])
    out += struct.pack("<I", stream_id)
    off = 0; take = min(n, chunk); out += payload[:take]; off += take
    while off < n:
        out += bytes([0xC0 | (csid & 0x3F)])
        take = min(n - off, chunk); out += payload[off:off+take]; off += take
    sock.sendall(bytes(out))


def recv_exact(sock, n, timeout=8):
    sock.settimeout(timeout); buf = b""
    while len(buf) < n:
        d = sock.recv(n - len(buf))
        if not d: raise ConnectionError("closed (%d/%d)" % (len(buf), n))
        buf += d
    return buf


class Reader:
    def __init__(self, sock):
        self.sock = sock; self.buf = b""; self.in_chunk = CHUNK; self.video = 0; self.audio = 0
        self.script = 0
    def _fill(self, need, timeout=6.0):
        self.sock.settimeout(timeout)
        while len(self.buf) < need:
            d = self.sock.recv(65536)
            if not d: raise ConnectionError("closed")
            self.buf += d
    def next_msg(self):
        self._fill(1)
        b0 = self.buf[0]; fmt = b0 >> 6; csid = b0 & 0x3F; hl = 1
        if csid == 0: self._fill(2); csid = 64 + self.buf[1]; hl = 2
        elif csid == 1: self._fill(3); csid = 64 + self.buf[1] + self.buf[2]*256; hl = 3
        mhl = {0: 11, 1: 7, 2: 3, 3: 0}[fmt]
        self._fill(hl + mhl)
        hdr = self.buf[hl:hl+mhl]; length = None; mtype = None; sid = 0; ts = 0
        if fmt <= 2: ts = int.from_bytes(hdr[0:3], "big")
        if fmt <= 1: length = int.from_bytes(hdr[3:6], "big"); mtype = hdr[6]
        if fmt == 0: sid = struct.unpack("<I", hdr[7:11])[0]
        if length is None:
            raise ValueError("fmt%d unsupported here" % fmt)
        payload = b""; need = length; pos = hl + mhl
        while len(payload) < need:
            take = min(self.in_chunk, need - len(payload))
            self._fill(pos + take)
            payload += self.buf[pos:pos+take]; pos += take
            if len(payload) < need:
                self._fill(pos + 1)
                if (self.buf[pos] >> 6) != 3:
                    raise ValueError("expected fmt3, got fmt%d" % (self.buf[pos] >> 6))
                pos += 1
        self.buf = self.buf[pos:]
        if mtype == 1 and len(payload) == 4:
            self.in_chunk = struct.unpack(">I", payload)[0]
            print("    (对端 SET_CHUNK_SIZE=%d)" % self.in_chunk)
        return mtype, sid, payload, ts


def main():
    print("=" * 70)
    print("RTMP 播放端参考实现 -> %s:%d  %s/%s" % (HOST, PORT, APP, STREAM))
    print("=" * 70)
    s = socket.create_connection((HOST, PORT), timeout=8)
    print("[1] TCP 连接成功")
    c1 = struct.pack(">II", int(time.time()) & 0xFFFFFFFF, 0) + b"\x00" * 1528
    s.sendall(b"\x03" + c1)
    resp = recv_exact(s, 1 + 1536 + 1536)
    s.sendall(resp[1:1+1536])
    print("[2] 握手完成 (S0=%d)" % resp[0])

    r = Reader(s)
    send_msg(s, 2, 1, struct.pack(">I", CHUNK))
    payload = amf_str("connect") + amf_num(1) + amf_obj([
        ("app", amf_str(APP)), ("type", amf_str("nonprivate")),
        ("flashVer", amf_str("FMLE/3.0")),
        ("tcUrl", amf_str("rtmp://%s:%d/%s" % (HOST, PORT, APP))),
    ])
    send_msg(s, 3, 20, payload)
    print("[3] 已发 connect")

    # 等 _result
    stream_id = 0
    deadline = time.time() + 8
    got = False
    while time.time() < deadline:
        mtype, sid, pl, ts = r.next_msg()
        print("    <- type=%d len=%d" % (mtype, len(pl)))
        if mtype == 20 and b"_result" in pl and not got:
            got = True
            break
    if not got:
        print("[FAIL] 没有 connect _result"); return 1

    payload = amf_str("createStream") + amf_num(2) + amf_null()
    send_msg(s, 3, 20, payload)
    print("[4] 已发 createStream")
    deadline = time.time() + 6
    while time.time() < deadline:
        mtype, sid, pl, ts = r.next_msg()
        if mtype == 20 and b"_result" in pl:
            # 最后一个 number
            nums = []; i = 0
            while i < len(pl):
                t = pl[i]
                if t == 0x00:
                    nums.append(struct.unpack(">d", pl[i+1:i+9])[0]); i += 9
                elif t == 0x02:
                    ln = struct.unpack(">H", pl[i+1:i+3])[0]; i += 3 + ln
                elif t == 0x05: i += 1
                elif t == 0x03:
                    i += 1
                    while i + 2 < len(pl) and not (pl[i] == 0 and pl[i+1] == 0 and pl[i+2] == 9):
                        kl = struct.unpack(">H", pl[i:i+2])[0]; i += 2 + kl + 1
                    i += 3
                else: i += 1
            stream_id = int(nums[-1]) if nums else 1
            print("[5] createStream -> stream_id=%d" % stream_id)
            break

    payload = amf_str("play") + amf_num(3) + amf_null() + amf_str(STREAM)
    send_msg(s, 8, 20, payload, stream_id=stream_id)
    print("[6] 已发 play('%s')" % STREAM)

    # 持续接收 15 秒或 40 条消息
    print("\n=== 开始接收服务端数据 ===")
    n = 0; t0 = time.time(); total_bytes = 0
    while n < 40 and time.time() - t0 < 15:
        try:
            mtype, sid, pl, ts = r.next_msg()
        except Exception as e:
            print("   接收异常:", e); break
        n += 1
        total_bytes += len(pl)
        tag = ""
        if mtype == 9:
            r.video += 1
            tag = "VIDEO"
            if len(pl) >= 2:
                ft = (pl[0] >> 4) & 0x0F; cid = pl[0] & 0x0F
                tag += " frame_type=%d codec=%d" % (ft, cid)
                if cid == 7 and pl[1] == 0:
                    tag += " [AVC-SEQ]"
                elif cid == 7 and pl[1] == 1:
                    tag += " [NALU]"
        elif mtype == 8:
            r.audio += 1; tag = "AUDIO"
        elif mtype == 18:
            r.script += 1; tag = "SCRIPT/META"
        elif mtype == 20:
            tag = "INVOKE " + repr(pl[:60])
        print("  #%02d type=%d stream=%d ts=%d len=%d %s"
              % (n, mtype, sid, ts, len(pl), tag))

    print("\n统计: 消息数=%d 总字节=%d video=%d audio=%d script=%d 用时=%.1fs"
          % (n, total_bytes, r.video, r.audio, r.script, time.time() - t0))
    print("=" * 70)
    if r.video > 0:
        print("结论: 服务端确实在向播放端发送视频数据 ✓")
    else:
        print("结论: 播放端没收到视频 ✗")
    s.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())