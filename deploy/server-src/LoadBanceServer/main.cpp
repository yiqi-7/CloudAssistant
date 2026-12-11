
#include <csignal>
#include <stdio.h>
#include "LoadBanceServer.h"
#include "../EdoyunNet/EventLoop.h"

 // 8523
 //启动负载 登陆服务器
int main()
{
    signal(SIGPIPE, SIG_IGN);   // [FIX-S05] 同上
    EventLoop loop(1);
    std::shared_ptr<LoadBanceServer> loginServer = nullptr;
    auto loadServer = LoadBanceServer::Create(&loop);
    // if(loadServer->Start("192.168.31.30",8523))
    // {
    //     loginServer = LoginServer::Create(&loop);
    //     if(loginServer->Start("192.168.31.30",9867))
    //     {
    //         printf("server start succefful\n");
    //     }
    // }
    // [FIX-S09] 原代码在这里又创建了一个 LoadBanceServer 去监听 9868，
    // 与真正的 LoginSvr 端口冲突（两个进程同时 bind 0.0.0.0:9868）。
    // 负载均衡服务只应监听自己的端口。
    if(loadServer->Start("0.0.0.0",8524))
    {
        printf("loadbance server start successful\n");
    }
    while (true) { std::this_thread::sleep_for(std::chrono::milliseconds(500)); }
    return 0;
}