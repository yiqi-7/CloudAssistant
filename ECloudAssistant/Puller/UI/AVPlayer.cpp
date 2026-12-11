#include "TcpSocket.h"
#include "AVPlayer.h"
#include <atomic>
#include "EventLoop.h"
#include "SigConnection.h"
#include <QWheelEvent>
#include <QMouseEvent>
#include <QKeyEvent>
#include "defin.h"
#include <QResizeEvent>

//注册信号
Q_DECLARE_METATYPE(AVFramePtr)

AVPlayer::~AVPlayer()
{
    Close();
}

AVPlayer::AVPlayer(EventLoop* loop,QWidget *parent)
    :OpenGLRender(parent)
    ,loop_(loop)
{
    setFocus();
    //设置窗口属性
    this->resize(parentWidget()->size());
    //设置无边框
    this->setWindowFlags(Qt::FramelessWindowHint);
    //背景颜色
    this->setAttribute(Qt::WA_StyledBackground);
    Init();
}

void AVPlayer::Init()
{
    //准备一个音频上下文
    avContext_ = new AVContext();
    //创建这个解封装器
    avDEMuxer_.reset(new AVDEMuxer(avContext_));
    //初始化这个音频播放器
    this->InitAudio(2,44100,16);
    //绑定信号与槽 去播放视频
    connect(this,&AVPlayer::sig_repaint,this,&OpenGLRender::Repaint,Qt::QueuedConnection);
}

void AVPlayer::Close()
{
    stop_ = true;
    // 修复：线程可能从未创建（未开始拉流就析构），必须先判空
    if(audioThread_ && audioThread_->joinable())
    {
        audioThread_->join();
        audioThread_.reset();
        audioThread_ = nullptr;
    }
    if(videoThread_ && videoThread_->joinable())
    {
        videoThread_->join();
        videoThread_.reset();
        videoThread_ = nullptr;
    }
    if(avDEMuxer_)
    {
        avDEMuxer_.reset();
        avDEMuxer_ = nullptr;
    }
}

bool AVPlayer::Connect(QString ip, uint16_t port, QString code)
{
    TcpSocket tcp_socket;
    tcp_socket.Create();
    if(!tcp_socket.Connect(ip.toStdString(),port))
    {
        qDebug() << "连接信令服务器失败";
        return false;
    }
    qDebug() << "连接信令服务器成功";
    //生成一个信令连接器
    sig_conn_.reset(new SigConnection(loop_->GetTaskSchduler().get(),tcp_socket.GetSocket(),code,SigConnection::CONTROLLING));//控制端
    sig_conn_->SetStopStreamCallBack([this](){
        this->HandleStopStream();
    });
    sig_conn_->SetStartStreamCallBack([this](const QString& streamAddr){
        return this->HandleStartStream(streamAddr);
    });
    return true;
}

void AVPlayer::audioPlay()
{
    //音频播放，从这个音频帧队列来取pcm去播放
    AVFramePtr frame = nullptr;
    static bool warned_no_device = false;
    static std::atomic<long> played{0};
    while(!stop_ && avDEMuxer_ && avContext_)
    {
        if(avContext_->audio_queue_.empty())
        {
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
            continue;
        }
        // [FIX-C51] 原判断是 `if(!AvailableBytes() || queue.empty())` 就等待。
        //           当系统没有可用音频输出设备时 bytesFree() 恒为 0，
        //           于是这个条件永远成立：队列只进不出、无限增长，音频永不播放。
        //           改为：只要队列有数据就取出；有设备空间才写，否则丢弃并只告警一次。
        int avail = AvailableBytes();
        avContext_->audio_queue_.pop(frame);
        if(frame)
        {
            long n = ++played;
            if(n <= 3 || n % 400 == 0)
            {
                qInfo() << "[AudioRender] 音频帧 =" << n
                        << " 采样数=" << frame->nb_samples
                        << " 采样率=" << frame->sample_rate
                        << " bytesFree=" << avail;
            }
            if(avail > 0)
            {
                Write(frame);     // Write 内部会 av_frame_unref
            }
            else
            {
                if(!warned_no_device)
                {
                    warned_no_device = true;
                    qWarning() << "[AudioRender] 无可用音频输出（bytesFree=" << avail
                               << "），音频仅解码不播放";
                }
                av_frame_unref(frame.get());
            }
        }
    }
}
void AVPlayer::videoPlay()
{
    //视频播放
    AVFramePtr frame = nullptr;
    while(!stop_ && avDEMuxer_ && avContext_)
    {
        if(avContext_->video_queue_.empty())
        {
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
            continue;
        }
        //pop
        avContext_->video_queue_.pop(frame);
        sig_repaint(frame);
    }
}

void AVPlayer::resizeEvent(QResizeEvent *event)
{
    OpenGLRender::resizeEvent(event);
}

void AVPlayer::wheelEvent(QWheelEvent *event)
{
    if(!sig_conn_->IsClosed())
    {
        //准备一个事件
        Wheel_Body body;
        // [FIX-C11] 原代码用了 Qt6 已移除的 QWheelEvent::Wheel
        // 滚轮方向：上滚 = 1，下滚 = 0（uint8_t，与服务端一致）
        // 注意：Qt6 已移除 QWheelEvent::Wheel，只能用 pixelDelta / angleDelta。
        QPoint pixeDelta  = event->pixelDelta();
        QPoint angleDelta = event->angleDelta();
        int delta = pixeDelta.isNull() ? angleDelta.y() : pixeDelta.y();
        // 服务端使用 uint8_t，不能传 -1（会被解释为 255）。
        // 约定：1 = 向上滚动，0 = 向下滚动；服务端按 (wheel>0) 判断方向。
        body.wheel = (delta > 0) ? 1 : 0;
        //发送这个数据包
        sig_conn_->Send((const char*)&body,body.len);
    }
    QWidget::wheelEvent(event);
}

void AVPlayer::mouseMoveEvent(QMouseEvent *event)
{
    if(!sig_conn_->IsClosed())
    {
        MouseMove_Body body;
        //获取这个x,y比值，后面实现
        this->GetPosRation(body);
        sig_conn_->Send((const char*)&body,body.len);
    }
    QWidget::mouseMoveEvent(event);
}

void AVPlayer::mousePressEvent(QMouseEvent *event)
{
    if(!sig_conn_->IsClosed())
    {
        Mouse_Body body;
        body.type = MouseKeyType::PRESS;
        body.mouseButtons = (MouseType)event->button();
        //发送
        sig_conn_->Send((const char*)&body,body.len);
    }
    QWidget::mousePressEvent(event);
}

void AVPlayer::mouseReleaseEvent(QMouseEvent *event)
{
    if(!sig_conn_->IsClosed())
    {
        Mouse_Body body;
        body.type = MouseKeyType::RELEASE;
        body.mouseButtons = (MouseType)event->button();
        //发送
        sig_conn_->Send((const char*)&body,body.len);
    }
    QWidget::mouseReleaseEvent(event);
}

void AVPlayer::keyPressEvent(QKeyEvent *event)
{
    if(!sig_conn_->IsClosed())
    {
        Key_Body body;
        body.type = MouseKeyType::PRESS;
        body.key = event->key();
        //发送
        sig_conn_->Send((const char*)&body,body.len);
    }
    QWidget::keyPressEvent(event);
}

void AVPlayer::keyReleaseEvent(QKeyEvent *event)
{
    if(!sig_conn_->IsClosed())
    {
        Key_Body body;
        body.type = MouseKeyType::RELEASE;   // [FIX-C12] 原代码误写成 body.key = RELEASE
        body.key = event->key();
        //发送
        sig_conn_->Send((const char*)&body,body.len);
    }
    QWidget::keyReleaseEvent(event);
}

void AVPlayer::HandleStopStream()
{
    //停止拉流
    Close();
}

bool AVPlayer::HandleStartStream(const QString &streamAddr)
{
    //开始拉流
    avDEMuxer_->Open(streamAddr.toStdString());

    //开始启动线程
    audioThread_.reset(new std::thread([this](){
        this->audioPlay();
    }));
    videoThread_.reset(new std::thread([this](){
        this->videoPlay();
    }));
    return true;
}

bool AVPlayer::Open(const std::string &streamUrl)
{
    if(!avDEMuxer_)
    {
        return false;
    }
    return HandleStartStream(QString::fromStdString(streamUrl));
}
