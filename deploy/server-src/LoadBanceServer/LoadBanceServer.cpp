#include "LoadBanceServer.h"
#include "LoadBanceConnection.h"
#include "../EdoyunNet/EventLoop.h"
#include <vector>
#include <algorithm>

std::shared_ptr<LoadBanceServer> LoadBanceServer::Create(EventLoop *eventloop)
{
    std::shared_ptr<LoadBanceServer> server(new LoadBanceServer(eventloop));
    return server;
}

LoadBanceServer::LoadBanceServer(EventLoop *eventloop)
    :TcpServer(eventloop)
    ,loop_(eventloop)
{
}


LoadBanceServer::~LoadBanceServer()
{
    // [FIX-S04] monitorInfos_ 已改为按值存储，无需手动 delete（原实现对指针容器 delete）
    std::lock_guard<std::mutex> lock(mutex_);
    monitorInfos_.clear();
}

TcpConnection::Ptr LoadBanceServer::OnConnect(int socket)
{
    return std::make_shared<LoadBanceConnection>(shared_from_this(),loop_->GetTaskSchduler().get(),socket);
}

void LoadBanceServer::UpdateMonitor(const int fd, const Monitor_body &info)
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

// [FIX-S02] 原返回 Monitor_body* 且对空 vector 取 vec[0] -> SEGV；改返回 bool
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
