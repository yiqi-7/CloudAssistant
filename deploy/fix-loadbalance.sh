#!/usr/bin/env bash
# =============================================================
#  负载均衡服务修复（LoadBanceServer）
#
#  【核心缺陷】悬空指针 + 僵尸记录
#    LoadBanceServer::UpdateMonitor(int fd, Monitor_body* info)
#      -> monitorInfos_[fd] = info;      // 只存指针！
#    但 info 指向 BufferReader 的内部缓冲区（buffer.Peek()），
#    HandleMessage() 末尾会执行 buffer.Retrieve(head->len)，
#    缓冲区搬移/重置之后该指针即悬空。之后 GetMonitorInfo()
#    解引用它就得到乱数据或直接 SEGV。
#
#    另外：登录服务的 TCP 连接断开时没有从 monitorInfos_ 移除，
#    断线的"僵尸"条目会一直被当作可分配的目标返回给客户端。
#
#  【修复】
#    1. monitorInfos_ 改为按值存储 std::map<int, Monitor_body>
#    2. 新增 RemoveMonitor(fd)，在连接断开回调里调用
#    3. GetMonitorInfo() 返回副本（Monitor_body），调用方用值比较
# =============================================================
set -euo pipefail

SRC="${SRC_DIR:-/opt/yunzhujiao/src}"
DIR="$SRC/LoadBanceServer"

echo "[FIX] 负载均衡悬空指针修复…"

# ---------- 1. LoadBanceServer.h ----------
python3 - "$DIR/LoadBanceServer.h" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding='utf-8', errors='surrogateescape').read()
if 'std::map<int, Monitor_body> monitorInfos_' in s:
    print("  [SKIP] header 已修复")
    sys.exit(0)
s = s.replace('\tvoid UpdateMonitor(const int fd, Monitor_body* info);\n\tMonitor_body* GetMonitorInfo();',
              '\tvoid UpdateMonitor(const int fd, const Monitor_body& info);\n\tvoid RemoveMonitor(const int fd);\n\tbool GetMonitorInfo(Monitor_body& out);')
s = s.replace('std::map<int, Monitor_body*> monitorInfos_;',
              'std::map<int, Monitor_body> monitorInfos_;')
open(p, 'w', encoding='utf-8', errors='surrogateescape').write(s)
print("  [OK] LoadBanceServer.h: 按值存储 + RemoveMonitor")
PY

# ---------- 2. LoadBanceServer.cpp ----------
python3 - "$DIR/LoadBanceServer.cpp" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding='utf-8', errors='surrogateescape').read()
if 'void LoadBanceServer::RemoveMonitor' in s:
    print("  [SKIP] cpp 已修复")
    sys.exit(0)

import re
# 定位并整体替换 UpdateMonitor + GetMonitorInfo 两个函数
start = s.find('void LoadBanceServer::UpdateMonitor')
if start < 0:
    print("  [WARN] 未找到 UpdateMonitor，需人工处理")
    sys.exit(0)
end = s.find('}', s.find('return vec[0].second;'))
end = s.find('\n', end) + 1 if end > 0 else len(s)

new_funcs = '''void LoadBanceServer::UpdateMonitor(const int fd, const Monitor_body &info)
{
    //更新资源的时候需要加锁
    std::lock_guard<std::mutex> lock(mutex_);
    // 修复：按值存储。原实现只存指针，而指针指向 BufferReader 内部缓冲区，
    // 在 HandleMessage() 末尾 Retrieve() 之后就会悬空。
    monitorInfos_[fd] = info;
}

void LoadBanceServer::RemoveMonitor(const int fd)
{
    std::lock_guard<std::mutex> lock(mutex_);
    monitorInfos_.erase(fd);
}

bool LoadBanceServer::GetMonitorInfo(Monitor_body &out)
{
    //获取的时候先排序
    std::lock_guard<std::mutex> lock(mutex_);
    if(monitorInfos_.empty())
    {
        // 修复：没有在线登录服务时返回 false，避免 vec[0] 越界（实测 SEGV）
        return false;
    }
    //先将这个map中元素转到vector再来排序
    std::vector<MinotorPair> vec;
    vec.reserve(monitorInfos_.size());
    for(auto& kv : monitorInfos_)
    {
        vec.emplace_back(kv.first, &kv.second);
    }
    sort(vec.begin(),vec.end(),CmpByValue());//就会通过这个CmpByValue结构体来去排序
    //以为是从小到大排序，使用这个容器第一个就是最优的服务
    out = *vec[0].second;
    return true;
}
'''
s = s[:start] + new_funcs + s[end:]
open(p, 'w', encoding='utf-8', errors='surrogateescape').write(s)
print("  [OK] LoadBanceServer.cpp: UpdateMonitor/RemoveMonitor/GetMonitorInfo")
PY

# ---------- 3. LoadBanceConnection.cpp ----------
python3 - "$DIR/LoadBanceConnection.cpp" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding='utf-8', errors='surrogateescape').read()
changed = False

# 3.1 心跳：按值传
old_call = 'server->UpdateMonitor(socket_,body);'
if old_call in s:
    s = s.replace(old_call, 'server->UpdateMonitor(socket_, *body);')
    changed = True

# 3.2 登录应答：改用 return bool 的新接口
old_reply = '''            Monitor_body* minotor = server->GetMonitorInfo();//我们需要在GetMonitorInfo里面做一个资源算法来分配
            // 修复：没有登录服务上报心跳时 GetMonitorInfo 返回 nullptr，直接解引用会 SEGV
            if(minotor == nullptr)
            {
                printf("no login server available\\n");
                reply.cmd = ERROR;
            }
            else
            {
                reply.ip = minotor->ip;
                reply.port = minotor->port;
            }'''
new_reply = '''            Monitor_body minotor;
            // 修复：没有在线登录服务时返回 false，不能解引用空指针
            if(!server->GetMonitorInfo(minotor))
            {
                printf("no login server available\\n");
                reply.cmd = ERROR;
            }
            else
            {
                reply.ip = minotor.ip;
                reply.port = minotor.port;
            }'''
if old_reply in s:
    s = s.replace(old_reply, new_reply)
    changed = True

# 3.3 断开连接时移除监控条目
if 'void LoadBanceConnection::DisConnection()' in s and 'RemoveMonitor' not in s:
    old_dc = '''void LoadBanceConnection::DisConnection()
{

}'''
    new_dc = '''void LoadBanceConnection::DisConnection()
{
    // 修复：连接断开时移除心跳记录，避免断线的登录服务一直被当成可分配目标
    auto server = loadbance_server_.lock();
    if(server)
    {
        server->RemoveMonitor(socket_);
    }
}'''
    if old_dc in s:
        s = s.replace(old_dc, new_dc)
        changed = True

if changed:
    open(p, 'w', encoding='utf-8', errors='surrogateescape').write(s)
    print("  [OK] LoadBanceConnection.cpp: 按值传参 + 断线清理")
else:
    print("  [SKIP] connection 已修复或未匹配")
PY

echo "[FIX] 完成"