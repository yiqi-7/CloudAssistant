#!/usr/bin/env bash
# =============================================================
#  [FIX-S19] 跨线程发送时数据被永久卡在写缓冲区
#
#  现象：RtmpSvr 日志确认已向播放端转发视频帧（sinks=3 players=2），
#        但播放端（FFmpeg / 参考实现）一条视频消息都收不到，
#        avformat_open_input 永久阻塞。
#
#  根因：TcpConnection::HandleWrite() 用 try_lock()：
#        if(!mutex_.try_lock()) { return; }        // ← 直接返回
#
#        RTMP 转发是「推流者的线程」调用 player->SendMediaData()，
#        而 player 自己的事件循环线程可能正在 HandleRead 持有 mutex_，
#        于是 try_lock 失败 → 直接 return。
#        此时数据已经 Append 进 write_buffer_，但：
#          - 没有写出去
#          - 也没有走到末尾的 `else if(!channel_->IsWriting()) EnableWriting()`
#        于是一个字节都发不出去，且 **永远不会有 HandleWrite 再来重试**
#        （因为 EVENT_OUT 从未被注册）。
#
#        30fps 持续推送下这个竞争几乎必然命中，所以播放端只能收到
#        极少数由自己线程发出的消息（onStatus 等），视频数据全部丢失。
#
#  修法：try_lock 失败时不能丢弃，必须把写事件注册上，
#        让事件循环在 socket 可写时再次调用 HandleWrite 把数据补发出去。
# =============================================================
set -euo pipefail

SRC="${SRC_DIR:-/opt/yunzhujiao/src}"
echo "[FIX-S19] 修复跨线程发送丢数据…"

for f in "$SRC/EdoyunNet/TcpConnection.cpp"; do
    [ -f "$f" ] || { echo "  [WARN] 找不到 $f"; continue; }
    python3 - "$f" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding='utf-8', errors='surrogateescape').read()
if '[FIX-S19]' in s:
    print("  [SKIP] 已处理"); sys.exit(0)

old = """    //获取锁
    if(!mutex_.try_lock())
    {
        return ;
    }"""
new = """    //获取锁
    if(!mutex_.try_lock())
    {
        // [FIX-S19] 关键修复：拿不到锁时绝不能直接返回。
        // 数据已经 Append 进 write_buffer_，直接返回会导致：
        //   1) 数据永远发不出去
        //   2) 末尾的 EnableWriting() 也不会执行 → 事件循环再也不会重试
        // 正确做法：把写事件注册上，等 socket 可写时由事件循环回调 HandleWrite。
        if(!channel_->IsWriting())
        {
            channel_->EnableWriting();
            task_schduler_->UpdateChannel(channel_);
        }
        return ;
    }"""
if old in s:
    s = s.replace(old, new, 1)
else:
    print("  [WARN] try_lock 片段未匹配")
open(p, 'w', encoding='utf-8', errors='surrogateescape').write(s)
print("  [OK] TcpConnection.cpp: try_lock 失败时注册写事件")
PY
done

# 重新编译并重启
cd /opt/yunzhujiao/build && make -j2 2>&1 | tail -4
for e in LoadBanceSvr LoginSvr SigSvr RtmpSvr; do
    cp -f /opt/yunzhujiao/build/bin/$e /opt/yunzhujiao/bin/$e
done
for s in yzj-loadbance yzj-login yzj-sig yzj-rtmp; do sudo systemctl restart $s; sleep 1; done
sleep 3
for s in yzj-loadbance yzj-login yzj-sig yzj-rtmp; do printf "  %-16s: " $s; sudo systemctl is-active $s; done
sudo truncate -s 0 /opt/yunzhujiao/logs/rtmp.log
echo "[FIX-S19] 完成"