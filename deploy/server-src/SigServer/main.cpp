#include <csignal>
#include "../EdoyunNet/EventLoop.h"
#include "SigServer.h"

int main()
{
    signal(SIGPIPE, SIG_IGN);   // [FIX-S05] 不忽略会被信号杀死且 systemd 显示 active
    int count = std::thread::hardware_concurrency();
    EventLoop loop(1);
    auto sig_server = SigServer::Create(&loop);
    if(!sig_server->Start("0.0.0.0",6540))
    {
        printf("sig server failed\n");
    }
    printf("sig server success\n");
    while (true) { std::this_thread::sleep_for(std::chrono::milliseconds(500)); }
    return 0;
}

