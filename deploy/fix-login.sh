#!/usr/bin/env bash
# =============================================================
#  登录服务修复（LoginSvr）
#
#  【缺陷 1】SIGPIPE 终止进程
#    TcpClient 每 1 秒向负载均衡发送心跳（Monitor_body）。
#    负载均衡重启/断连后，send() 会触发 SIGPIPE，默认动作是终止进程。
#    而代码里没有任何 signal(SIGPIPE, SIG_IGN)，导致登录服务被静默杀掉
#    （systemd 显示 active，但端口无响应，MySQL 连接全无）。
#
#  【缺陷 2】断线后不重连
#    TcpClient::Connect 只在构造时调用一次。负载均衡重启后，登录服务
#    的心跳永远发不出去（EPIPE），且 monitorInfos_ 里没有可用记录。
#
#  【缺陷 3】TimerQueue 回调跨线程不安全
#    心跳定时器在 EventLoop 线程里执行，但它调用的是主线程创建的 TcpClient。
#    这里不引入锁，改为：心跳失败时先尝试重连（阻塞很短），仍失败则记录并跳过。
#
#  【缺陷 4】登录服务在负载均衡未就绪时启动会永久失去心跳
#    构造函数里一次性 Connect() 失败后没有任何补救。
# =============================================================
set -euo pipefail

SRC="${SRC_DIR:-/opt/yunzhujiao/src}"
DIR="$SRC/LoginServer"

echo "[FIX] 登录服务修复…"

# ---------- 1. main.cpp：忽略 SIGPIPE ----------
python3 - "$DIR/main.cpp" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding='utf-8', errors='surrogateescape').read()
if 'SIGPIPE' in s:
    print("  [SKIP] main.cpp 已处理")
    sys.exit(0)
s = s.replace('#include <stdio.h>', '#include <stdio.h>\n#include <csignal>', 1)
s = s.replace('int main()\n{\n', 'int main()\n{\n    // 修复：网络写失败不能终止进程\n    signal(SIGPIPE, SIG_IGN);\n', 1)
open(p, 'w', encoding='utf-8', errors='surrogateescape').write(s)
print("  [OK] main.cpp: signal(SIGPIPE, SIG_IGN)")
PY

# ---------- 2. 其余服务也加 SIGPIPE 防护 ----------
for d in SigServer RtmpServer LoadBanceServer; do
    f="$SRC/$d/main.cpp"
    [ -f "$f" ] || continue
    python3 - "$f" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding='utf-8', errors='surrogateescape').read()
if 'SIGPIPE' in s:
    print("  [SKIP] %s 已处理" % p)
    sys.exit(0)
if '#include <csignal>' not in s:
    # 在第一个 #include 前插入
    i = s.find('#include')
    if i >= 0:
        s = s[:i] + '#include <csignal>\n' + s[i:]
    else:
        s = '#include <csignal>\n' + s
s = s.replace('int main()\n{\n', 'int main()\n{\n    signal(SIGPIPE, SIG_IGN);\n', 1)
open(p, 'w', encoding='utf-8', errors='surrogateescape').write(s)
print("  [OK] %s: SIGPIPE 防护" % p.split('/')[-2])
PY
done

# ---------- 3. TcpClient：心跳失败可重连 ----------
python3 - "$DIR/TcpClient.h" "$DIR/TcpClient.cpp" <<'PY'
import sys
h, cpp = sys.argv[1], sys.argv[2]

# header: 暴露重连接口 + 记录目标
sh = open(h, encoding='utf-8', errors='surrogateescape').read()
if 'Reconnect' not in sh:
    sh = sh.replace('    void getMonitorInfo();',
                    '    void getMonitorInfo();\n    bool Reconnect();')
    sh = sh.replace('\tint sockfd_;',
                    '\tint sockfd_;\n\tstd::string server_ip_;\n\tuint16_t server_port_ = 0;')
    if '#include <string>' not in sh:
        sh = sh.replace('#include "define.h"', '#include <string>\n#include "define.h"', 1)
    open(h, 'w', encoding='utf-8', errors='surrogateescape').write(sh)
    print("  [OK] TcpClient.h: +Reconnect")

sc = open(cpp, encoding='utf-8', errors='surrogateescape').read()
if 'TcpClient::Reconnect' in sc:
    print("  [SKIP] TcpClient.cpp 已处理")
    sys.exit(0)

# 记录连接目标
sc = sc.replace('''    isConnect_ = true;
    return true;
}''', '''    isConnect_ = true;
    server_ip_ = ip;
    server_port_ = port;
    return true;
}''', 1)

# Send 失败时置 isConnect_ = false
sc = sc.replace('''        len = ::send(sockfd_,data + index ,size - index,0);
        if(len < 0)
        {
            break;
        }''', '''        len = ::send(sockfd_,data + index ,size - index,0);
        if(len <= 0)
        {
            // 修复：发送失败（EPIPE 等）标记为断开，交由心跳重连
            isConnect_ = false;
            break;
        }''')

# 追加 Reconnect 实现
sc += '''
bool TcpClient::Reconnect()
{
    if(server_ip_.empty() || server_port_ == 0)
    {
        return false;
    }
    if(sockfd_ > 0)
    {
        ::close(sockfd_);
    }
    sockfd_ = ::socket(AF_INET,SOCK_STREAM,0);
    if(sockfd_ < 0)
    {
        return false;
    }
    return Connect(server_ip_, server_port_);
}
'''
open(cpp, 'w', encoding='utf-8', errors='surrogateescape').write(sc)
print("  [OK] TcpClient.cpp: +Reconnect + 发送失败标记")
PY

# ---------- 4. getMonitorInfo 前检查连接 ----------
python3 - "$DIR/TcpClient.cpp" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding='utf-8', errors='surrogateescape').read()
if '// 修复：心跳前确保连接可用' in s:
    print("  [SKIP] getMonitorInfo 已处理")
    sys.exit(0)
old = '''void TcpClient::getMonitorInfo()
{
    get_mem_usage();
}'''
new = '''void TcpClient::getMonitorInfo()
{
    // 修复：心跳前确保连接可用；负载均衡重启后能自动重连
    if(!isConnect_)
    {
        if(!Reconnect())
        {
            return;   // 连不上就跳过本次心跳，下次再试
        }
    }
    get_mem_usage();
}'''
if old in s:
    s = s.replace(old, new)
    open(p, 'w', encoding='utf-8', errors='surrogateescape').write(s)
    print("  [OK] TcpClient.cpp: getMonitorInfo 心跳前重连")
else:
    print("  [WARN] getMonitorInfo 未匹配")
PY

echo "[FIX] 完成"