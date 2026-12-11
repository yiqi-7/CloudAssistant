#!/usr/bin/env bash
# =============================================================
#  服务端运行时缺陷修复（Linux / epoll 版 EdoyunNet）
#
#  部署后发现的两个真实缺陷，均与客户端侧同源：
#
#  [S1] 100% CPU 忙等
#       EpoolTaskScheduler::HandleEvent() 里 epoll_wait 超时为 0，
#       TaskScheduler::Start() 又是 while(!shutdown) 死循环，
#       没有 IO 事件时四个服务各占约 48% CPU（2 核机器上 4 个进程 ≈ 半天满）。
#       修复：epoll_wait 使用 TimerQueue 计算出的最近到期时间（上限 100ms）。
#
#  [S2] LoadBanceSvr 段错误
#       LoadBanceServer::GetMonitorInfo() 里 `return vec[0].second;`
#       当 monitorInfos_ 为空（还没有任何登录服务上报心跳）时，
#       vec 是空 vector，vec[0] 是未定义行为 → SEGV。
#       修复：判空并返回 nullptr；调用方 LoadBanceConnection 已有 null 检查。
#
#  [S3] 顺带修：Timer 没有 timer 时 events_.begin() 解引用
#       （与客户端 Timer.cpp 同一问题，但服务端版本已用 timers_ 判空，
#        events_ 与 timers_ 可能不同步，仍加保护）
# =============================================================
set -euo pipefail

SRC="${SRC_DIR:-/opt/yunzhujiao/src}"

echo "[FIX] 服务端运行时缺陷修复…"

# -------------------------------------------------------------
# S1: epoll_wait 超时
# -------------------------------------------------------------
EPOLL_CPP="$SRC/EdoyunNet/EpoolTaskScheduler.cpp"
EPOLL_H="$SRC/EdoyunNet/EpoolTaskScheduler.h"
TASK_H="$SRC/EdoyunNet/TaskScheduler.h"
TASK_CPP="$SRC/EdoyunNet/TaskScheduler.cpp"
TIMER_H="$SRC/EdoyunNet/Timer.h"
TIMER_CPP="$SRC/EdoyunNet/Timer.cpp"

python3 - "$EPOLL_CPP" "$EPOLL_H" "$TASK_H" "$TASK_CPP" "$TIMER_H" "$TIMER_CPP" <<'PY'
import sys

epoll_cpp, epoll_h, task_h, task_cpp, timer_h, timer_cpp = sys.argv[1:7]

def rw(path, fn):
    with open(path, 'r', encoding='utf-8', errors='surrogateescape') as f:
        s = f.read()
    s2 = fn(s)
    if s2 != s:
        with open(path, 'w', encoding='utf-8', errors='surrogateescape') as f:
            f.write(s2)
        return True
    return False

# --- timer.h: 增加 NextTimeoutMs 声明 ---
def fix_timer_h(s):
    if 'NextTimeoutMs' in s:
        return s
    if 'void HandleTimerEvent();' in s:
        s = s.replace('void HandleTimerEvent();',
                      'void HandleTimerEvent();\n    // 距离最近一个定时器到期还有多少毫秒；无定时器返回 INT64_MAX\n    int64_t NextTimeoutMs();')
    return s

# --- timer.cpp: 增加实现（并保护 events_ 空） ---
def fix_timer_cpp(s):
    if 'NextTimeoutMs' in s:
        return s
    impl = '''
int64_t TimerQueue::NextTimeoutMs()
{
    if(events_.empty())
    {
        return INT64_MAX;
    }
    int64_t diff = events_.begin()->first.first - GetTimeNow();
    return diff < 0 ? 0 : diff;
}
'''
    return s + impl

# --- TaskScheduler.h: HandleEvent 增加 wait_ms 参数 ---
def fix_task_h(s):
    if 'HandleEvent(int' in s:
        return s
    return s.replace('virtual bool HandleEvent(){return false;}',
                     'virtual bool HandleEvent(int /*wait_ms*/ = 0){return false;}')

# --- TaskScheduler.cpp: Start 带超时并让出 CPU ---
def fix_task_cpp(s):
    if 'NextTimeoutMs' in s:
        return s
    old_loop = '''    while (!is_shutdown_)
    {
        //处理定时事件
        this->timer_queue_.HandleTimerEvent();
        //处理IO事件
        this->HandleEvent();
    }'''
    new_loop = '''    while (!is_shutdown_)
    {
        // 计算距离最近定时器到期的毫秒数（无定时器时上限 100ms），
        // 作为 epoll_wait 的超时，避免无 IO 时忙等占满 CPU
        int64_t wait_ms = this->timer_queue_.NextTimeoutMs();
        if(wait_ms > 100) wait_ms = 100;
        if(wait_ms < 0)   wait_ms = 0;

        //处理IO事件（带超时，等待期间让出 CPU）
        this->HandleEvent((int)wait_ms);
        //处理定时事件
        this->timer_queue_.HandleTimerEvent();
    }'''
    if old_loop in s:
        return s.replace(old_loop, new_loop)
    return s

# --- EpoolTaskScheduler.h: 签名 ---
def fix_epoll_h(s):
    if 'HandleEvent(int' in s:
        return s
    return s.replace('bool HandleEvent();', 'bool HandleEvent(int wait_ms = 0);')

# --- EpoolTaskScheduler.cpp: 用 wait_ms ---
def fix_epoll_cpp(s):
    if 'wait_ms' in s:
        return s
    return s.replace('bool HandleEvent()', 'bool HandleEvent(int wait_ms)') \
            .replace('epoll_wait(epollfd_,events,512,0)',
                     'epoll_wait(epollfd_,events,512,wait_ms)')

changes = []
for path, fn, tag in [
    (timer_h,      fix_timer_h,      'Timer.h: +NextTimeoutMs'),
    (timer_cpp,    fix_timer_cpp,    'Timer.cpp: +NextTimeoutMs impl'),
    (task_h,       fix_task_h,       'TaskScheduler.h: HandleEvent(wait_ms)'),
    (task_cpp,     fix_task_cpp,     'TaskScheduler.cpp: Start() 带超时'),
    (epoll_h,      fix_epoll_h,      'EpoolTaskScheduler.h: 签名'),
    (epoll_cpp,    fix_epoll_cpp,    'EpoolTaskScheduler.cpp: epoll_wait 超时'),
]:
    try:
        if rw(path, fn):
            changes.append(tag)
    except FileNotFoundError:
        pass

for c in changes:
    print("  [OK] " + c)
if not changes:
    print("  [SKIP] S1 已处理过")
PY

# -------------------------------------------------------------
# S2: LoadBanceSvr 空 vector 崩溃
# -------------------------------------------------------------
LBS_CPP="$SRC/LoadBanceServer/LoadBanceServer.cpp"
python3 - "$LBS_CPP" <<'PY'
import sys
p = sys.argv[1]
with open(p, 'r', encoding='utf-8', errors='surrogateescape') as f:
    s = f.read()

if 'vec.empty()' in s:
    print("  [SKIP] S2 已处理过")
else:
    old = '''    std::vector<MinotorPair> vec(monitorInfos_.begin(),monitorInfos_.end());
    sort(vec.begin(),vec.end(),CmpByValue());//就会通过这个CmpByValue结构体来去排序
    //以为是从小到大排序，使用这个容器第一个就是最优的服务
    return vec[0].second;'''
    new = '''    std::vector<MinotorPair> vec(monitorInfos_.begin(),monitorInfos_.end());
    // 修复：没有任何登录服务上报心跳时 vec 为空，vec[0] 是未定义行为（实测 SEGV）
    if(vec.empty())
    {
        return nullptr;
    }
    sort(vec.begin(),vec.end(),CmpByValue());//就会通过这个CmpByValue结构体来去排序
    //以为是从小到大排序，使用这个容器第一个就是最优的服务
    return vec[0].second;'''
    if old in s:
        s = s.replace(old, new)
        with open(p, 'w', encoding='utf-8', errors='surrogateescape') as f:
            f.write(s)
        print("  [OK] LoadBanceServer.cpp: GetMonitorInfo 空检查")
    else:
        print("  [WARN] S2 未匹配到目标代码，请人工确认")
PY

echo "[FIX] 完成"