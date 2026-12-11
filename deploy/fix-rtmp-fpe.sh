#!/usr/bin/env bash
# =============================================================
#  [FIX-S17] RtmpChunk 除零崩溃（SIGFPE）—— 远程 DoS
#
#  现象：任何客户端连上 1935 推流，RtmpSvr 立刻崩溃
#        systemd: Main process exited, code=dumped, status=8/FPE
#        core dump 栈：RtmpChunk::ParseChunkBody → SIGFPE
#
#  根因：ParseChunkBody 里有
#            if (rtmp_msg.index % in_chunk_size_ == 0)
#        而 in_chunk_size_ 由客户端发来的 SET_CHUNK_SIZE 消息直接赋值：
#            rtmp_chunk_->SetInChunkSize(ReadUint32BE(payload))
#        如果客户端发 SET_CHUNK_SIZE(0)（或报文错位解析出 0），
#        in_chunk_size_ 变成 0，下一次取模就触发除零 → SIGFPE → 进程崩溃。
#
#        这是一个「一个非法报文打挂整个服务」的远程 DoS 漏洞。
#
#  修复：
#    1) SetInChunkSize 校验：只接受 (0, 0x7FFFFFFF] 范围
#    2) ParseChunkBody 双保险：in_chunk_size_ 为 0 时按 128 处理
#    3) CreateChunk / SendRtmpChunks 同样防护 out_chunk_size_
# =============================================================
set -euo pipefail

SRC="${SRC_DIR:-/opt/yunzhujiao/src}"
echo "[FIX-S17] RtmpChunk 除零防护…"

# ---------- 1. RtmpChunk.h: SetInChunkSize / SetOutChunkSize 校验 ----------
python3 - "$SRC/RtmpServer/RtmpChunk.h" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding='utf-8', errors='surrogateescape').read()
if '[FIX-S17]' in s:
    print("  [SKIP] RtmpChunk.h 已处理"); sys.exit(0)

old = """    void SetInChunkSize(uint32_t in_chunk_size)
    {
        in_chunk_size_ = in_chunk_size;
    }"""
new = """    void SetInChunkSize(uint32_t in_chunk_size)
    {
        // [FIX-S17] 必须校验！客户端可以发 SET_CHUNK_SIZE(0)，
        // 若直接赋值会让 ParseChunkBody 里的 `index % in_chunk_size_` 除零
        // → SIGFPE → 整个 RtmpSvr 崩溃（远程 DoS）。
        // RTMP 规范要求 chunk size 在 (0, 0x7FFFFFFF] 之间。
        if (in_chunk_size > 0 && in_chunk_size <= 0x7FFFFFFFu)
        {
            in_chunk_size_ = in_chunk_size;
        }
        else
        {
            printf("[FIX-S17] 忽略非法 SET_CHUNK_SIZE=%u，保持 %u\\n",
                   in_chunk_size, in_chunk_size_);
        }
    }"""
if old in s:
    s = s.replace(old, new, 1)
else:
    # 兼容单行写法
    import re
    m = re.search(r'void SetInChunkSize\(uint32_t in_chunk_size\)\s*\{[^}]*\}', s)
    if not m:
        print("  [WARN] SetInChunkSize 未找到"); sys.exit(0)
    s = s[:m.start()] + new + s[m.end():]

old_out = """    void SetOutChunkSize(uint32_t out_chunk_size)
    {
        out_chunk_size_ = out_chunk_size;
    }"""
new_out = """    void SetOutChunkSize(uint32_t out_chunk_size)
    {
        // [FIX-S17] 同理，CreateChunk 里有 `lenght / out_chunk_size_`
        if (out_chunk_size > 0 && out_chunk_size <= 0x7FFFFFFFu)
        {
            out_chunk_size_ = out_chunk_size;
        }
    }"""
if old_out in s:
    s = s.replace(old_out, new_out, 1)
else:
    import re
    m = re.search(r'void SetOutChunkSize\(uint32_t out_chunk_size\)\s*\{[^}]*\}', s)
    if m:
        s = s[:m.start()] + new_out + s[m.end():]

if '#include <cstdio>' not in s:
    s = '#include <cstdio>\n' + s
open(p, 'w', encoding='utf-8', errors='surrogateescape').write(s)
print("  [OK] RtmpChunk.h: SetIn/OutChunkSize 校验")
PY

# ---------- 2. RtmpChunk.cpp: ParseChunkBody / CreateChunk 双保险 ----------
python3 - "$SRC/RtmpServer/RtmpChunk.cpp" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding='utf-8', errors='surrogateescape').read()
if '[FIX-S17b]' in s:
    print("  [SKIP] RtmpChunk.cpp 已处理"); sys.exit(0)

old = """    auto& rtmp_msg = rtmp_message_[chunk_stream_id_];
    uint32_t chunk_size = rtmp_msg.lenght - rtmp_msg.index;
    if(chunk_size > in_chunk_size_)
    {
        chunk_size = in_chunk_size_;
    }"""
new = """    // [FIX-S17b] 双保险：即使 SetInChunkSize 校验失效（或内存被破坏），
    // 这里也绝不允许 in_chunk_size_ 为 0，否则下面的取模会 SIGFPE。
    if(in_chunk_size_ == 0)
    {
        printf("[FIX-S17b] in_chunk_size_==0，回退为 128\\n");
        fflush(stdout);
        in_chunk_size_ = 128;
    }
    auto& rtmp_msg = rtmp_message_[chunk_stream_id_];
    uint32_t chunk_size = rtmp_msg.lenght - rtmp_msg.index;
    if(chunk_size > in_chunk_size_)
    {
        chunk_size = in_chunk_size_;
    }"""
if old in s:
    s = s.replace(old, new, 1)
else:
    print("  [WARN] ParseChunkBody 关键片段未匹配")
open(p, 'w', encoding='utf-8', errors='surrogateescape').write(s)
print("  [OK] RtmpChunk.cpp: ParseChunkBody 除零双保险")
PY

# ---------- 3. 重新编译 ----------
cd /opt/yunzhujiao/build && make -j2 RtmpSvr 2>&1 | tail -3
cp -f /opt/yunzhujiao/build/bin/RtmpSvr /opt/yunzhujiao/bin/RtmpSvr
sudo systemctl restart yzj-rtmp
sleep 2
sudo systemctl is-active yzj-rtmp
echo "[FIX-S17] 完成"