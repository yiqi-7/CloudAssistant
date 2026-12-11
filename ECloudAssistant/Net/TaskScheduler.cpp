#include "TaskScheduler.h"
#include "TcpSocket.h"

TaskScheduler::TaskScheduler(int id)
    :id_(id)
    ,is_shutdown_(false)
{
    //初始化网络库，在windows需要手动初始化网络库
    static std::once_flag flag;
    std::call_once(flag,[](){
        WSADATA wsa_data;
        //初始化
        if(WSAStartup(MAKEWORD(2,2),&wsa_data))
        {
            WSACleanup();
        }
    });
}

TaskScheduler::~TaskScheduler()
{
}

void TaskScheduler::Start()
{
    is_shutdown_ = false;
    while (!is_shutdown_)
    {
        // 取一个近期的定时器到期时间；没有定时器返回一个较大的值（100ms）
        int64_t wait_ms = this->timer_queue_.NextTimeoutMs();
        if(wait_ms > 100) wait_ms = 100;
        if(wait_ms < 0)   wait_ms = 0;

        // 带超时地等待 IO 事件（等待期间让出 CPU，避免忙等空转 100%）
        this->HandleEvent((int)wait_ms);
        //处理定时事件
        this->timer_queue_.HandleTimerEvent();
    }
}

void TaskScheduler::Stop()
{
    is_shutdown_ = true;
}

TimerId TaskScheduler::AddTimer(const TimerEvent &event, uint32_t mesc)
{
    return timer_queue_.AddTimer(event,mesc);
}

void TaskScheduler::RemvoTimer(TimerId timerId)
{
    timer_queue_.RemoveTimer(timerId);
}
