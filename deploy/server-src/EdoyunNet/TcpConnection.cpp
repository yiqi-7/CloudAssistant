#include <errno.h>
#include "TcpConnection.h"
#include <unistd.h>
#include "Channel.h"

TcpConnection::TcpConnection(TaskScheduler *task_schduler, int sockfd)
    :task_schduler_(task_schduler)
    ,read_buffer_(new BufferReader())
    ,write_buffer_(new BufferWriter(500))
    ,channel_(new Channel(sockfd))
{
    is_closed_ = false;
        auto task = [this]() {
        char buffer[] = "this is server.\n";
        this->Send(buffer, sizeof(buffer));
        return true;
    };
    //task_schduler_->AddTimer(task, 1000);
    channel_->SetReadCallback([this](){this->HandleRead();});
    channel_->SetWriteCallback([this](){this->HandleWrite();});
    channel_->SetCloseCallback([this](){this->HandleClose();});
    channel_->SetErrorCallback([this](){this->HandleError();});

    //设置套接字属性
    SocketUtil::SetNonBlock(sockfd);
    SocketUtil::SetSendBufSize(sockfd,100 * 1024);
    SocketUtil::SetKeepAlive(sockfd);

    channel_->EnableReading();
    task_schduler_->UpdateChannel(channel_);    
}

TcpConnection::~TcpConnection()
{
    int fd = channel_->GetSocket();
    if(fd > 0)
    {
        ::close(fd);
    }
}

void TcpConnection::Send(std::shared_ptr<char> data, uint32_t size)
{
    if(!is_closed_)
    {
        mutex_.lock();
        write_buffer_->Append(data,size);
        mutex_.unlock();
        this->HandleWrite();
    }
}

void TcpConnection::Send(const char *data, uint32_t size)
{
    if(!is_closed_)
    {
        mutex_.lock();
        write_buffer_->Append(data,size);
        mutex_.unlock();
        this->HandleWrite();
    }
}

void TcpConnection::DisConnect()
{
    std::lock_guard<std::mutex> lock(mutex_);
    this->Close();
}

void TcpConnection::HandleRead()
{
    {
        std::lock_guard<std::mutex> lock(mutex_);
        if(is_closed_)
        {
            return;
   	    }
        int ret = read_buffer_->Read(channel_->GetSocket());
        // [FIX-S08] recv 返回 0 表示对端正常关闭（FIN）。原代码只判 ret<0，
        // 导致对端关闭后 fd 仍留在 epoll 中、EPOLLIN 持续就绪、recv 反复返回 0，
        // 线程用户态 100% 空转（实测 LoginSvr/SigSvr/LoadBanceSvr 各占 ~40% CPU）。
        if(ret <= 0)
   	    {
            // ret<0：错误或 EAGAIN；ret==0：对端关闭。
            // EAGAIN 时不应关闭连接（非阻塞 socket 无数据可读时立即返回）。
            int err = (ret < 0) ? errno : 0;
            if(ret < 0 && (err == EAGAIN || err == EWOULDBLOCK || err == EINTR))
            {
                // 非阻塞无数据，直接返回，保持连接
            }
            else
            {
                this->Close();
                return;
            }
        } //这个锁会释放掉
    }
    if(readCb_)
    {
        bool ret = readCb_(shared_from_this(),*read_buffer_);
        if(!ret)
        {
            std::lock_guard<std::mutex> lock(mutex_);
            this->Close();
        }
    }
}

void TcpConnection::HandleWrite()
{
    if(is_closed_)
    {
        return;
    }
    //获取锁
    if(!mutex_.try_lock())
    {
        return ;
    }
    int ret = 0;
    bool empty = false;
    do
    {
        ret = write_buffer_->Send(channel_->GetSocket());
        if(ret < 0)
        {
            this->Close();
            mutex_.unlock();
            return;
        }
        empty = write_buffer_->IsEmpty();
    }while (0);

    if(empty)
    {
        if(channel_->IsWriting())
        {
            channel_->DisableWriting();
            task_schduler_->UpdateChannel(channel_);
        }
    }
    else if(!channel_->IsWriting())
    {
        channel_->EnableWriting();
        task_schduler_->UpdateChannel(channel_);
    }
    mutex_.unlock();
}

void TcpConnection::HandleClose()
{
    std::lock_guard<std::mutex> lock(mutex_);
    this->Close();
}

void TcpConnection::HandleError()
{
    std::lock_guard<std::mutex> lock(mutex_);
    this->Close();
}

void TcpConnection::Close()
{
    if(!is_closed_)
    {
        is_closed_ = true;
        task_schduler_->RmoveChannel(channel_);
        if(closeCb_)
        {
            closeCb_(shared_from_this());
        }
        if(disconnectCb_)
        {
            disconnectCb_(shared_from_this());
        }
    }
}
