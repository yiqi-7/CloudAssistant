#!/usr/bin/env bash
# 修复清理脚本误删的 FIX-S19 代码
set -euo pipefail
SRC="${SRC_DIR:-/opt/yunzhujiao/src}"

python3 - "$SRC" <<'PY'
import io, os, sys
SRC = sys.argv[1]
p = os.path.join(SRC, "EdoyunNet/TcpConnection.cpp")
s = io.open(p, encoding="utf-8", errors="surrogateescape").read()

broken = """        { static long lf = 0; ++lf;
        return ;
    }"""
fixed = """        // [FIX-S19] 拿不到锁时绝不能直接返回：数据已经 Append 进 write_buffer_，
        //           直接 return 会让数据永远发不出去，且 EVENT_OUT 也不会被注册，
        //           事件循环再也不会回来重试（跨线程转发时几乎必然触发）。
        if(!channel_->IsWriting())
        {
            channel_->EnableWriting();
            task_schduler_->UpdateChannel(channel_);
        }
        return ;
    }"""

if broken in s:
    s = s.replace(broken, fixed, 1)
    io.open(p, "w", encoding="utf-8", errors="surrogateescape").write(s)
    print("  [OK] 已恢复 FIX-S19 代码")
else:
    print("  [WARN] 未匹配到损坏片段，请人工检查")

# 顺便检查 RtmpSession.cpp 是否被误删
p2 = os.path.join(SRC, "RtmpServer/RtmpSession.cpp")
s2 = io.open(p2, encoding="utf-8", errors="surrogateescape").read()
import re
# AddSink 里应该只剩注释+正常逻辑；检查是否有裸露的空块
if "isPublisher=%d" in s2:
    print("  [WARN] RtmpSession 仍有诊断残留")
else:
    print("  [OK] RtmpSession 无诊断残留")
PY

echo "--- 语法检查 ---"
cd /opt/yunzhujiao/build && make -j2 2>&1 | grep -E "error|Error" | head -8 || true
cd /opt/yunzhujiao/build && make -j2 2>&1 | tail -3
for e in LoadBanceSvr LoginSvr SigSvr RtmpSvr; do cp -f /opt/yunzhujiao/build/bin/$e /opt/yunzhujiao/bin/$e; done
for s in yzj-loadbance yzj-login yzj-sig yzj-rtmp; do sudo systemctl restart $s; sleep 1; done
sleep 3
for s in yzj-loadbance yzj-login yzj-sig yzj-rtmp; do printf "  %-14s: " $s; sudo systemctl is-active $s; done
echo "--- 端口 1936 状态 ---"
ss -tln 2>/dev/null | grep -E ":1936" && echo "  WARN 仍在监听" || echo "  已释放"