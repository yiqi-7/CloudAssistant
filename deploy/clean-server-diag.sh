#!/usr/bin/env bash
# 清理服务端排查期间插入的临时诊断代码（保留 [FIX-] 注释与正常错误日志）
set -euo pipefail
SRC="${SRC_DIR:-/opt/yunzhujiao/src}"

echo "[清理] 移除服务端 [DIAG-RELAY] / [DIAG-WR] 诊断…"

python3 - "$SRC" <<'PY'
import io, os, sys, re

SRC = sys.argv[1]
TARGETS = [
    ("RtmpServer/RtmpSession.cpp",        ["[DIAG-RELAY]"]),
    ("EdoyunNet/TcpConnection.cpp",       ["[DIAG-WR]"]),
]

def remove_diag(text, markers):
    lines = text.split("\n")
    out = []
    i = 0
    removed = 0
    while i < len(lines):
        ln = lines[i]
        if any(m in ln for m in markers):
            # 情况 A：注释行后面跟一个 { } 块（可能跨多行）
            j = i + 1
            # 跳过紧随的空行，看下一有效行
            k = j
            while k < len(lines) and lines[k].strip() == "":
                k += 1
            if k < len(lines) and lines[k].strip() == "{":
                depth = 0
                m = k
                while m < len(lines):
                    depth += lines[m].count("{") - lines[m].count("}")
                    m += 1
                    if depth <= 0:
                        break
                i = m
                removed += 1
                continue
            # 情况 B：单行注释 + 若干语句行，直到出现 ';' 结尾
            m = j
            while m < len(lines):
                if lines[m].strip() == "":
                    m += 1
                    continue
                if lines[m].strip() == "{":      # 形如 { static ... } 的单行块
                    depth = 0
                    while m < len(lines):
                        depth += lines[m].count("{") - lines[m].count("}")
                        m += 1
                        if depth <= 0:
                            break
                    break
                if lines[m].rstrip().endswith(";"):
                    m += 1
                    break
                m += 1
            i = m
            removed += 1
            continue
        out.append(ln)
        i += 1
    return "\n".join(out), removed

for rel, markers in TARGETS:
    p = os.path.join(SRC, rel)
    if not os.path.exists(p):
        print("  [MISS]", rel); continue
    s = io.open(p, encoding="utf-8", errors="surrogateescape").read()
    if not any(m in s for m in markers):
        print("  [SKIP]", rel); continue
    s2, n = remove_diag(s, markers)
    io.open(p, "w", encoding="utf-8", errors="surrogateescape").write(s2)
    print("  [OK]", rel, "移除块数 =", n)

print("\n=== 残留检查 ===")
for dirpath, dirnames, filenames in os.walk(SRC):
    if "build" in dirpath.split(os.sep):
        continue
    for fn in filenames:
        if fn.endswith((".cpp", ".h")):
            p = os.path.join(dirpath, fn)
            for i, line in enumerate(io.open(p, encoding="utf-8", errors="surrogateescape"), 1):
                if "[DIAG-RELAY]" in line or "[DIAG-WR]" in line:
                    print("  %s:%d: %s" % (os.path.relpath(p, SRC), i, line.strip()))
PY

# 重新编译并重启
cd /opt/yunzhujiao/build && make -j2 2>&1 | tail -4
for e in LoadBanceSvr LoginSvr SigSvr RtmpSvr; do
    cp -f /opt/yunzhujiao/build/bin/$e /opt/yunzhujiao/bin/$e
done
for s in yzj-loadbance yzj-login yzj-sig yzj-rtmp; do sudo systemctl restart $s; sleep 1; done
sleep 3
for s in yzj-loadbance yzj-login yzj-sig yzj-rtmp; do printf "  %-14s: " $s; sudo systemctl is-active $s; done

# 清理临时 mediamtx 对照实例
echo "[清理] 关闭临时 mediamtx 实例…"
pkill -f "mediamtx /tmp/mtx-test.yml" 2>/dev/null || true
sleep 1
rm -f /tmp/mtx-test.yml /tmp/mtx-test.log
ss -tln 2>/dev/null | grep -E ":1936" && echo "  WARN: 1936 仍在监听" || echo "  1936 已释放"
echo "[清理] 完成"