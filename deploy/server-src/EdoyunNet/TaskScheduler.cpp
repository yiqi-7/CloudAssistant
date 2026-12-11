#include "TaskScheduler.h"

TaskScheduler::TaskScheduler(int id)
    :id_(id)
    ,is_shutdown_(false)
{
}

TaskScheduler::~TaskScheduler()
{
}

void TaskScheduler::Start()
{
    is_shutdown_ = false;
    while (!is_shutdown_)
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
