set -e
echo "=== 给服务端已修复位置打 [FIX-Sxx] 标记 ==="
python3 - <<'PY'
import io, os, re

SRC = "/opt/yunzhujiao/src"

EDITS = [
    # FIX-S01 epoll_wait 超时
    ("EdoyunNet/EpoolTaskScheduler.cpp",
     "epoll_wait(epollfd_",
     "epoll_wait(epollfd_",
     "S01", "// [FIX-S01] 原来超时固定传 0（非阻塞轮询）导致 CPU 48%/核，改为按定时器计算"),
    # FIX-S07 Timer 空 events_
    ("EdoyunNet/Timer.cpp",
     "    // 修复：必须同时判 events_ 非空。",
     "    // [FIX-S07] 必须同时判 events_ 非空。",
     "S07", None),
    # FIX-S08 recv 返回 0
    ("EdoyunNet/TcpConnection.cpp",
     "        // 修复：recv 返回 0 表示对端正常关闭（FIN）。原代码只判 ret<0，",
     "        // [FIX-S08] recv 返回 0 表示对端正常关闭（FIN）。原代码只判 ret<0，",
     "S08", None),
    # FIX-S02 GetMonitorInfo 判空
    ("LoadBanceServer/LoadBanceServer.cpp",
     "            // 修复：没有在线登录服务时返回 false，不能解引用空指针",
     "            // [FIX-S02] 没有在线登录服务时返回 false，不能解引用空指针",
     "S02", None),
    # FIX-S04 按值存储
    ("LoadBanceServer/LoadBanceServer.h",
     "// monitorInfos_ 已改为按值存储",
     "// [FIX-S04] monitorInfos_ 已改为按值存储",
     "S04", None),
    # FIX-S09 重复监听
    ("LoadBanceServer/main.cpp",
     "    // 修复：原代码在这里又创建了一个 LoadBanceServer 去监听 9868，",
     "    // [FIX-S09] 原代码在这里又创建了一个 LoadBanceServer 去监听 9868，",
     "S09", None),
    # FIX-S10 row[5]
    ("LoginServer/LoginConnection.cpp",
     "if(row[5] && atoi(row[5])) //在线",
     "if(row[5] && atoi(row[5])) // [FIX-S10] 原为 row[4]（USER_CODE），导致永远判定已在线",
     "S10", None),
    # FIX-S06 Reconnect
    ("LoginServer/TcpClient.cpp",
     "    // 修复：心跳前确保连接可用；负载均衡重启后能自动重连",
     "    // [FIX-S06] 心跳前确保连接可用；负载均衡重启后能自动重连",
     "S06", None),
    # FIX-S05 SIGPIPE
    ("LoginServer/main.cpp",
     "    // 修复：网络写失败不能终止进程",
     "    // [FIX-S05] 网络写失败不能终止进程",
     "S05", None),
    ("SigServer/main.cpp",
     "    signal(SIGPIPE, SIG_IGN);",
     "    signal(SIGPIPE, SIG_IGN);   // [FIX-S05] 不忽略会被信号杀死且 systemd 显示 active",
     "S05", None),
    ("RtmpServer/main.cpp",
     "    signal(SIGPIPE, SIG_IGN);",
     "    signal(SIGPIPE, SIG_IGN);   // [FIX-S05] 同上",
     "S05", None),
    ("LoadBanceServer/main.cpp",
     "    signal(SIGPIPE, SIG_IGN);",
     "    signal(SIGPIPE, SIG_IGN);   // [FIX-S05] 同上",
     "S05", None),
    # FIX-S12 cstdio
    ("LoginServer/ORMManager.cpp",
     "#include <cstdio>",
     "#include <cstdio>   // [FIX-S12] GCC13 下使用 printf/sprintf 必须显式包含",
     "S12", None),
]

ok = 0
miss = []
for rel, old, new, tag, prefix_comment in EDITS:
    path = os.path.join(SRC, rel)
    if not os.path.exists(path):
        miss.append((rel, "文件不存在")); continue
    with io.open(path, "r", encoding="utf-8", errors="surrogateescape") as f:
        s = f.read()
    if ("[FIX-%s]" % tag) in s:
        ok += 1; continue
    if old not in s:
        miss.append((rel, "片段未找到: " + old.strip()[:40])); continue
    if prefix_comment:
        # 在命中行的上一行插入独立注释
        lines = s.split("\n")
        for i, ln in enumerate(lines):
            if old in ln:
                indent = re.match(r"\s*", ln).group(0)
                lines.insert(i, indent + prefix_comment)
                break
        s = "\n".join(lines)
    else:
        s = s.replace(old, new, 1)
    with io.open(path, "w", encoding="utf-8", errors="surrogateescape") as f:
        f.write(s)
    ok += 1
    print("  [OK] FIX-%s  %s" % (tag, rel))

print("\n成功 %d / %d" % (ok, len(EDITS)))
for m in miss:
    print("  MISS:", m[0], "|", m[1])
PY

echo
echo "=== systemd unit 标记 (FIX-S15) ==="
for s in yzj-loadbance yzj-login yzj-sig yzj-rtmp; do
  f=/etc/systemd/system/$s.service
  if grep -q "stdbuf" $f && ! grep -q "FIX-S15" $f; then
    sudo sed -i 's|^ExecStart=/usr/bin/stdbuf|# [FIX-S15] stdbuf 行缓冲：C 程序 stdout 非终端时全缓冲，日志不落盘\nExecStart=/usr/bin/stdbuf|' $f
    echo "  [OK] $s"
  fi
done
sudo systemctl daemon-reload
echo done