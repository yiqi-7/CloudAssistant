#!/usr/bin/env bash
# =============================================================
#  [FIX-S20] 写缓冲区每次只发一个包，转发大流量时排空过慢
#
#  现象：RtmpSvr 确认在向播放端 SendMediaData（players=2），
#        但播放端（FFmpeg）迟迟收不到数据；ss -tni 显示
#        发送队列积压、数据推进极慢。
#
#  根因：TcpConnection::HandleWrite() 里
#            do { ret = write_buffer_->Send(fd); ... } while(0);
#        只调用一次 BufferWriter::Send，而后者「每次只发一个 Packet」。
#        视频一帧按 60000 分块后会产生多个 Packet，队列可能有几十上百个，
#        每次 EPOLLOUT 只吐一个 → 排空速度远跟不上生产速度。
#
#  修法：在 HandleWrite 里循环排空（带上限，避免长时间占用事件循环线程）。
# =============================================================
set -euo pipefail
SRC="${SRC_DIR:-/opt/yunzhujiao/src}"
echo "[FIX-S20] 批量排空写缓冲区…"

python3 - "$SRC/EdoyunNet/TcpConnection.cpp" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding='utf-8', errors='surrogateescape').read()
if '[FIX-S20]' in s:
    print("  [SKIP] 已处理"); sys.exit(0)

old = """    int ret = 0;
    bool empty = false;
    do
    {
        ret = write_buffer_->Send(channel_->GetSocket());"""
new = """    int ret = 0;
    bool empty = false;
    // [FIX-S20] 循环排空，而不是只发一个包。
    // 原来 while(0) 只调用一次 BufferWriter::Send（每次只发一个 Packet），
    // 视频帧被 60000 分块后队列里会有大量 Packet，单次 EPOLLOUT 根本排不完，
    // 导致播放端迟迟收不到数据。设 256 次上限避免长期占用事件循环线程。
    int drain_rounds = 0;
    do
    {
        ++drain_rounds;
        ret = write_buffer_->Send(channel_->GetSocket());"""
if old in s:
    s = s.replace(old, new, 1)
else:
    print("  [WARN] 片段1未匹配"); sys.exit(1)

old2 = """        empty = write_buffer_->IsEmpty();
    }while (0);"""
new2 = """        empty = write_buffer_->IsEmpty();
        // [FIX-S20] 队列还没空、且还没到上限，就继续发
        if(empty || drain_rounds >= 256)
        {
            break;
        }
    }while (true);"""
if old2 in s:
    s = s.replace(old2, new2, 1)
    print("  [OK] HandleWrite 改为批量排空")
else:
    print("  [WARN] 片段2未匹配"); sys.exit(1)

open(p, 'w', encoding='utf-8', errors='surrogateescape').write(s)
PY

cd /opt/yunzhujiao/build && make -j2 2>&1 | tail -3
for e in LoadBanceSvr LoginSvr SigSvr RtmpSvr; do cp -f /opt/yunzhujiao/build/bin/$e /opt/yunzhujiao/bin/$e; done
for s in yzj-loadbance yzj-login yzj-sig yzj-rtmp; do sudo systemctl restart $s; sleep 1; done
sleep 3
for s in yzj-loadbance yzj-login yzj-sig yzj-rtmp; do printf "  %-16s: " $s; sudo systemctl is-active $s; done
sudo truncate -s 0 /opt/yunzhujiao/logs/rtmp.log
echo "[FIX-S20] 完成"