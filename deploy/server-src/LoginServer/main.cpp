#include <stdio.h>
#include <csignal>
#include "../EdoyunNet/EventLoop.h"
#include "LoginServer.h"
//#include <jsoncpp/json/json.h>

int main()
{
    // [FIX-S05] 网络写失败不能终止进程
    signal(SIGPIPE, SIG_IGN);
    // Json::Value root;
    // root["name"] = "John";
    // root["age"] = 30;
    // root["married"] = true;
    // Json::Reader gh;
    // return 0;
    int count = std::thread::hardware_concurrency();
    EventLoop loop(1);
    auto login_server = LoginServer::Create(&loop);
    //if(!login_server->Start("192.168.31.30",6539))
    if(!login_server->Start("0.0.0.0",9868))
    {
        printf("LoginServer server failed\n");
    }
    printf("LoginServer server success\n");
    while (true) { std::this_thread::sleep_for(std::chrono::milliseconds(500)); }
    return 0;
    
}