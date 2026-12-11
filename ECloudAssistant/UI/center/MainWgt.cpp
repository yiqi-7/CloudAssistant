#include "MainWgt.h"
#include "RemoteWgt.h"
#include "LoginWgt.h"
#include <QCoreApplication>
#include <QTimer>
#include <QDebug>

MainWgt::MainWgt(QWidget *parent)
    : QWidget{parent}
{
    setWindowFlag(Qt::FramelessWindowHint);
    setAttribute(Qt::WA_StyledBackground);
    setFixedSize(600,510);

    stackWgt_ = new QStackedWidget(this);
    stackWgt_->setFixedSize(600,510);
    login_ = new LoginWgt(this);
    remoteWgt_= new RemoteWgt(this);
    deviceWgt_= new QWidget(this);
    settingWgt_= new QWidget(this);

    deviceWgt_->setFixedSize(600,510);
    settingWgt_->setFixedSize(600,510);

    deviceWgt_->setStyleSheet("background-color: #664764");
    settingWgt_->setStyleSheet("background-color: #957522");

    stackWgt_->addWidget(login_); //0
    stackWgt_->addWidget(remoteWgt_); //1
    stackWgt_->addWidget(deviceWgt_); //2
    stackWgt_->addWidget(settingWgt_);//3

    connect(login_,&LoginWgt::sig_logined,remoteWgt_,&RemoteWgt::handleLogined);

    //指定显示哪个窗口：无登录服务器环境下先显示"远程控制"页，避免启动阻塞在登录连接上
    stackWgt_->setCurrentWidget(remoteWgt_);

    // [FIX-C17] 说明：登录流程本身已完全自动化——LoginWgt 构造时即 connectToHost(负载均衡)，
    // connected 信号里自动发送 Login_Info，收到 LoginReply 后自动连登录服务器并发送 UserLogin，
    // 收到 LoginResult 后自动 emit sig_logined。因此这里无需再调用 AutoLogin()。
    //
    // 早期版本在 --id 模式下 1.5 秒后再调 AutoLogin() 重发 Login_Info，
    // 会造成负载均衡重复收包并关闭连接（RemoteHostClosedError），导致登录失败。
    Q_UNUSED(login_);
}

void MainWgt::slot_ItemCliked(int index)
{
    QWidget* widget = stackWgt_->widget(index);
    if(widget)
    {
        stackWgt_->setCurrentWidget(widget);
    }
}
