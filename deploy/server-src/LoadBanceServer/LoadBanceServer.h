#ifndef LOADBANCESERVER_H_
#define LOADBANCESERVER_H_
#include "../EdoyunNet/TcpServer.h"
#include "loaddefine.h"

class LoadBanceServer : public TcpServer, public std::enable_shared_from_this<LoadBanceServer>
{
public:
    static std::shared_ptr<LoadBanceServer> Create(EventLoop* eventloop);  //设单例
    ~LoadBanceServer();
private:
    friend class LoadBanceConnection;
    LoadBanceServer(EventLoop* eventloop);
    virtual TcpConnection::Ptr OnConnect(int socket);
	void UpdateMonitor(const int fd, const Monitor_body& info);
	void RemoveMonitor(const int fd);
	bool GetMonitorInfo(Monitor_body& out);
private:
    EventLoop* loop_;
    std::mutex mutex_;
    // [FIX-S04] 原为 std::map<int, Monitor_body*>，存的是 BufferReader 内部缓冲区的
    //           指针，HandleMessage 里 Retrieve() 后即悬空。改为按值存储。
    std::map<int, Monitor_body> monitorInfos_;
};
#endif