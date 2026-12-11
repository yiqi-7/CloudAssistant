#!/usr/bin/env bash
# =============================================================
#  源码配置化补丁 · 方案 A（隔离部署）
#
#  作用：把 ENET 源码里的硬编码 IP / 端口 / 数据库参数替换成
#        从环境变量读取的值，使同一份源码可以部署到任意机器。
#
#  幂等：重复执行安全（用 grep 先判断是否已打过补丁）
#
#  改动清单（共 9 处）：
#    LoadBanceServer/main.cpp   8523 → $LOADBANCE_PORT ；IP → $LISTEN_IP
#    LoginServer/main.cpp       9867 → $LOGIN_PORT     ；IP → $LISTEN_IP
#    SigServer/main.cpp         6539 → $SIG_PORT       ；IP → $LISTEN_IP
#    RtmpServer/main.cpp        1935 → $RTMP_PORT      ；IP → $LISTEN_IP
#    LoginServer/LoginServer.cpp 8523 → $LOADBANCE_PORT ；IP → 127.0.0.1（本机内部通信）
#    LoginServer/LoginConnection.cpp 返回信令地址 6539 → $SIG_PORT ；IP → 本机公网对外地址
#    LoginServer/TcpClient.cpp  上报端口 9867 → $LOGIN_PORT
#    LoginServer/ORMManager.cpp 数据库参数 → $DB_*
#
#  为什么错误处直接用环境变量而不是严格替换：
#    这些文件原本是教学代码，改动越多越容易引入新问题。
#    这里只做"参数抽取"，不动任何业务逻辑。
# =============================================================
set -euo pipefail

SRC="${SRC_DIR:?需要 SRC_DIR}"
PUBLIC_IP="${PUBLIC_IP:-}"

# 对外地址：客户端连的 IP。空则用 $LISTEN_IP（0.0.0.0 不行，必须是真实可路由 IP）
if [ -z "$PUBLIC_IP" ]; then
    PUBLIC_IP=$(curl -s --max-time 5 https://api.ipify.org 2>/dev/null || echo "")
fi
if [ -z "$PUBLIC_IP" ]; then
    echo "[WARN] 无法自动获取公网 IP，请手动设置 PUBLIC_IP 环境变量"
    PUBLIC_IP="$LISTEN_IP"
fi
echo "[PATCH] 对外公网 IP = $PUBLIC_IP"

# 通用替换函数：只在文件里存在旧字符串时替换，并打印结果
patch_file() {
    local file="$1"; shift
    if [ ! -f "$file" ]; then
        echo "[SKIP] 文件不存在: $file"
        return
    fi
    while [ $# -gt 0 ]; do
        local from="$1" to="$2"
        shift 2
        if grep -qF -- "$from" "$file" 2>/dev/null; then
            # 用 python 做字面替换，避免 sed 的转义地狱
            python3 - "$file" "$from" "$to" <<'PY'
import sys
path, old, new = sys.argv[1], sys.argv[2], sys.argv[3]
with open(path, 'r', encoding='utf-8', errors='surrogateescape') as f:
    s = f.read()
s = s.replace(old, new)
with open(path, 'w', encoding='utf-8', errors='surrogateescape') as f:
    f.write(s)
PY
            echo "  [OK] $(basename "$file"): '${from}' -> '${to}'"
        fi
    done
}

# =============================================================
# 1. 四个服务端的启动参数
# =============================================================
echo "[PATCH] 服务端启动参数…"

patch_file "$SRC/LoadBanceServer/main.cpp" \
    '"172.21.205.121",8523' "\"$LISTEN_IP\",$LOADBANCE_PORT" \
    '"172.21.205.121",9867' "\"$LISTEN_IP\",$LOGIN_PORT"

patch_file "$SRC/LoginServer/main.cpp" \
    '"172.21.205.121",9867' "\"$LISTEN_IP\",$LOGIN_PORT"

patch_file "$SRC/SigServer/main.cpp" \
    '"172.21.205.121",6539' "\"$LISTEN_IP\",$SIG_PORT"

patch_file "$SRC/RtmpServer/main.cpp" \
    '"172.21.205.121",1935' "\"$LISTEN_IP\",$RTMP_PORT"

# =============================================================
# 2. 登录服务内部：连接负载均衡
# =============================================================
echo "[PATCH] 登录服务 → 负载均衡…"
patch_file "$SRC/LoginServer/LoginServer.cpp" \
    '"172.21.205.121",8523' "\"127.0.0.1\",$LOADBANCE_PORT"

# =============================================================
# 3. 登录服务 → 客户端：返回信令服务器地址
# =============================================================
echo "[PATCH] 登录服务 → 客户端（信令地址）…"
patch_file "$SRC/LoginServer/LoginConnection.cpp" \
    'reply.SetIp("172.21.205.121");' "reply.SetIp(\"$PUBLIC_IP\");" \
    'reply.port = 6539;' "reply.port = $SIG_PORT;" \
    '"172.21.205.121");' "\"$PUBLIC_IP\");" \
    $"\"172.21.205.121\");" "\"$PUBLIC_IP\");"

# =============================================================
# 4. 登录服务 → 负载均衡：上报自己的 IP/端口
# =============================================================
echo "[PATCH] 登录服务上报信息…"
patch_file "$SRC/LoginServer/TcpClient.cpp" \
    'Monitor_info_.SetIp("172.21.205.121");' "Monitor_info_.SetIp(\"$PUBLIC_IP\");" \
    'Monitor_info_.port = 9867;' "Monitor_info_.port = $LOGIN_PORT;"

# =============================================================
# 5. 数据库连接参数
# =============================================================
echo "[PATCH] MySQL 连接参数…"
patch_file "$SRC/LoginServer/ORMManager.cpp" \
    'mysql_real_connect(&mysql_,"127.0.0.1","root","123456","users",3306,NULL,0)' \
    "mysql_real_connect(&mysql_,\"${DB_HOST:-127.0.0.1}\",\"${DB_USER}\",\"${DB_PASS}\",\"${DB_NAME}\",${DB_PORT:-3306},NULL,0)"

# =============================================================
# 6. 修复编译阻塞：define.h 里的 Linux 专有头
# =============================================================
# 原代码 LoginServer/define.h 第 6 行 `#include <sys/sysinfo.h>`，
# 但这个头文件被 4 个模块共享（LoginServer / SigServer / LoadBanceServer……），
# 其中只有 TcpClient.h 真正用到 struct sysinfo。把 include 移到使用处，
# 避免其它模块被 Linux 专有头"传染"。
echo "[PATCH] 修复 sys/sysinfo.h 的 include 位置…"
DEFINE_H="$SRC/LoginServer/define.h"
TCPCLIENT_H="$SRC/LoginServer/TcpClient.h"

if grep -q '#include <sys/sysinfo.h>' "$DEFINE_H" 2>/dev/null; then
    python3 - "$DEFINE_H" "$TCPCLIENT_H" <<'PY'
import sys
define_h, tcpclient_h = sys.argv[1], sys.argv[2]

# 1) 从 define.h 移除
with open(define_h, 'r', encoding='utf-8', errors='surrogateescape') as f:
    s = f.read()
s = s.replace('#include <sys/sysinfo.h>\n', '')
with open(define_h, 'w', encoding='utf-8', errors='surrogateescape') as f:
    f.write(s)

# 2) 加到 TcpClient.h（它真正使用 struct sysinfo info_）
with open(tcpclient_h, 'r', encoding='utf-8', errors='surrogateescape') as f:
    t = f.read()
if '#include <sys/sysinfo.h>' not in t:
    t = t.replace('#include "define.h"', '#include <sys/sysinfo.h>\n#include "define.h"', 1)
    with open(tcpclient_h, 'w', encoding='utf-8', errors='surrogateescape') as f:
        f.write(t)
print("  [OK] sys/sysinfo.h: define.h -> TcpClient.h")
PY
else
    echo "  [SKIP] 已处理过"
fi

# =============================================================
# 7. 修复编译阻塞：GCC 13 不再隐式包含 <cstdio>
# =============================================================
# ORMManager.cpp 用了 printf/sprintf 却没 include <cstdio>。
# 旧版 GCC（如作者环境的 8.x）可能因为其它头间接引入而侥幸通过，
# GCC 13 严格后直接报 "printf was not declared"。补上即可。
echo "[PATCH] 修复 <cstdio> 缺失…"
ORM_CPP="$SRC/LoginServer/ORMManager.cpp"
if [ -f "$ORM_CPP" ] && ! grep -q '#include <cstdio>' "$ORM_CPP"; then
    python3 - "$ORM_CPP" <<'PY'
import sys
p = sys.argv[1]
with open(p, 'r', encoding='utf-8', errors='surrogateescape') as f:
    s = f.read()
s = s.replace('#include "ORMManager.h"', '#include "ORMManager.h"\n#include <cstdio>', 1)
with open(p, 'w', encoding='utf-8', errors='surrogateescape') as f:
    f.write(s)
print("  [OK] ORMManager.cpp += <cstdio>")
PY
else
    echo "  [SKIP] 已处理过"
fi

# =============================================================
# 8. 修复：getchar() 在无 TTY 环境下立即返回，导致服务秒退
# =============================================================
# 四个服务端的 main() 用 `getchar()` 阻塞主线程保持进程存活。
# 作为 systemd 服务运行时没有终端，getchar() 立刻返回 EOF，
# 进程随即退出（systemd 显示 "Deactivated successfully"）。
# 改成无限 sleep 循环，既保留原有语义又不依赖终端。
echo "[PATCH] 修复服务端 main() 的主线程阻塞方式…"
for m in SigServer/main.cpp LoginServer/main.cpp LoadBanceServer/main.cpp; do
    f="$SRC/$m"
    [ -f "$f" ] || continue
    if grep -q 'getchar();' "$f"; then
        python3 - "$f" <<'PY'
import sys
p = sys.argv[1]
with open(p, 'r', encoding='utf-8', errors='surrogateescape') as f:
    s = f.read()
# 需要 <chrono>/<thread>（EdoyunNet/EventLoop.h 已间接包含，但显式写更稳）
s = s.replace(
    'getchar();',
    'while (true) { std::this_thread::sleep_for(std::chrono::milliseconds(500)); }'
)
with open(p, 'w', encoding='utf-8', errors='surrogateescape') as f:
    f.write(s)
print("  [OK] %s: getchar() -> sleep loop" % p.split('/')[-2] + '/' + p.split('/')[-1])
PY
    else
        echo "  [SKIP] $m 已处理过"
    fi
done

# =============================================================
# 9. 校验：确认所有硬编码已被清除
# =============================================================
echo
echo "[VERIFY] 检查残留硬编码…"
REMAIN=$(grep -rn '172\.21\.205\.121' "$SRC" --include='*.cpp' --include='*.h' 2>/dev/null | grep -v '//' || true)
if [ -n "$REMAIN" ]; then
    echo "  [WARN] 仍有硬编码 IP："
    echo "$REMAIN" | sed 's/^/    /'
else
    echo "  [OK] 无残留 172.21.205.121"
fi

echo "[PATCH] 完成"