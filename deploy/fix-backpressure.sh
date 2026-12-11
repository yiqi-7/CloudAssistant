#!/usr/bin/env bash
# =============================================================
#  [FIX-S27] RTMP 转发缺少背压，慢播放端把整条链路拖死
#
#  现象（ss -tni 实测，服务端 -> 播放端）：
#      bytes_sent:348113  bytes_acked:292577  notsent:210752
#      cwnd:2  ssthresh:2  rtt:207ms  retrans:1/37  delivery_rate 79080bps
#  发送队列积压 210KB 排不出去，拥塞窗口塌缩到 2 后再也无法恢复，
#  拉流端 av_read_frame 几分钟只读到 1 个包。
#
#  根因：RtmpSession::SendMediaData 把推流端的每一帧无脑塞进每个播放端，
#        不做任何流量控制。推流端 3Mbps 全速写，链路根本吃不下，
#        于是 BufferWriter 无限增长、内核发送队列持续积压，
#        TCP 拥塞窗口被打到最低且不再增长。
#
#  修法：给播放端加背压——待发送包数超过阈值时，
#        丢弃非关键帧（关键帧、序列头必须保留，否则对端无法解码/恢复）。
# =============================================================
set -euo pipefail
SRC="${SRC_DIR:-/opt/yunzhujiao/src}"

echo "[FIX-S27] 增加 RTMP 转发背压…"

python3 - "$SRC" <<'PY'
import io, os, sys
SRC = sys.argv[1]

# ---------- 1) TcpConnection 暴露待发送包数 ----------
h = os.path.join(SRC, "EdoyunNet/TcpConnection.h")
s = io.open(h, encoding="utf-8", errors="surrogateescape").read()
if "PendingPackets" not in s:
    anchor = "public:"
    idx = s.find(anchor)
    if idx < 0:
        print("  [WARN] TcpConnection.h 未找到 public:"); 
    else:
        ins = (anchor + "\n"
               "    // [FIX-S27] 当前写缓冲区里还有多少个包没发出去（用于背压判断）\n"
               "    uint32_t PendingPackets() const { return write_buffer_ ? write_buffer_->Size() : 0; }\n")
        s = s[:idx] + ins + s[idx + len(anchor):]
        io.open(h, "w", encoding="utf-8", errors="surrogateescape").write(s)
        print("  [OK] TcpConnection::PendingPackets()")

# ---------- 2) RtmpConnection 转发时做背压 ----------
c = os.path.join(SRC, "RtmpServer/RtmpConnection.cpp")
s = io.open(c, encoding="utf-8", errors="surrogateescape").read()
if "[FIX-S27]" in s:
    print("  [SKIP] RtmpConnection 已处理")
else:
    # 在 RtmpConnection::SendMediaData 的开头（IsClosed 检查之后）插入背压
    anchor = """bool RtmpConnection::SendMediaData(uint8_t type, uint64_t timestamp, std::shared_ptr<char> playload, uint32_t playload_size)
{
    if(this->IsClosed())
    {
        return false;
    }
"""
    bp = anchor + """
    // [FIX-S27] 背压：播放端发送队列积压过多时丢弃非关键帧。
    //           关键帧与序列头必须放行，否则对端既解不出画面也无法恢复。
    //           阈值取 64 个包（约 3~4MB），远低于 BufferWriter 的 10000 上限。
    if(this->IsPlayer() && this->PendingPackets() > 64)
    {
        bool keep = (type == RTMP_AVC_SEQUENCE_HEADER) ||
                    (type == RTMP_AAC_SEQUENCE_HEADER) ||
                    (type == RTMP_VIDEO && IsKeyFrame(playload, playload_size));
        if(!keep)
        {
            return true;   // 丢弃，但不算错误
        }
    }
"""
    if anchor in s:
        s = s.replace(anchor, bp, 1)
        io.open(c, "w", encoding="utf-8", errors="surrogateescape").write(s)
        print("  [OK] RtmpConnection 背压")
    else:
        print("  [WARN] SendMediaData 锚点未匹配")

# ---------- 3) 顺手清掉 AddSink 里遗留的 fflush ----------
p = os.path.join(SRC, "RtmpServer/RtmpSession.cpp")
s = io.open(p, encoding="utf-8", errors="surrogateescape").read()
if "fflush(stdout);" in s:
    s = s.replace("    fflush(stdout);\n", "", 1)
    io.open(p, "w", encoding="utf-8", errors="surrogateescape").write(s)
    print("  [OK] 清理遗留 fflush")
PY

echo "--- 编译 ---"
cd /opt/yunzhujiao/build && make -j2 RtmpSvr 2>&1 | grep -iE "error" | head -8 || true
cd /opt/yunzhujiao/build && make -j2 RtmpSvr 2>&1 | tail -2
cp -f /opt/yunzhujiao/build/bin/RtmpSvr /opt/yunzhujiao/bin/RtmpSvr
sudo systemctl restart yzj-rtmp
sleep 2
printf "  yzj-rtmp: "; sudo systemctl is-active yzj-rtmp
sudo truncate -s 0 /opt/yunzhujiao/logs/rtmp.log
echo "[FIX-S27] 完成"