#include "RemoteWgt.h"
#include <QVBoxLayout>
#include <QDebug>
#include <QTimer>
#include "StyleLoader.h"
#include "ClientConfig.h"

RemoteWgt::RemoteWgt(QWidget *parent)
    : QWidget{parent}
{
    setWindowFlag(Qt::FramelessWindowHint);
    setAttribute(Qt::WA_StyledBackground);
    setFixedSize(600,510);

    selfCodeEdit_ = new QLineEdit(this);
    rmoteCodeEdit_ = new QLineEdit(this);
    startRmoteBtn_ = new QPushButton(QString("开始远程"),this);
    manager_.reset(new RemoteManager());

    // [FIX-C18] 本机识别码：来自 --id 参数（单机双开）或默认值（原为硬编码 "345"）
    selfCodeEdit_->setText(ClientConfig::instanceCode());
    // --remote 指定目标码：登录完成后自动发起连接（单机双开自动化）
    pendingRemote_ = ClientConfig::remoteTargetCode();
    if(!pendingRemote_.isEmpty())
    {
        rmoteCodeEdit_->setText(pendingRemote_);
    }
    qDebug() << "[RemoteWgt] 本机识别码 =" << ClientConfig::instanceCode()
             << " 控制端匿名码 =" << ClientConfig::anonymousCode()
             << " 自动远程目标 =" << pendingRemote_;

    this->setObjectName("RemoteWgt");
    selfCodeEdit_->setObjectName("selfCodeEdit");
    rmoteCodeEdit_->setObjectName("remoteCodeEdit");
    startRmoteBtn_->setObjectName("remoteBtn");

    selfCodeEdit_->setPlaceholderText(QString("本机识别码"));
    rmoteCodeEdit_->setPlaceholderText(QString("远程识别码"));

    QVBoxLayout* layout = new QVBoxLayout(this);
    layout->addStretch(3);
    layout->addWidget(selfCodeEdit_,0,Qt::AlignCenter);
    layout->addSpacing(30);
    layout->addWidget(rmoteCodeEdit_,1,Qt::AlignCenter);
    layout->addWidget(startRmoteBtn_,2,Qt::AlignCenter);
    layout->addStretch(1);
    setLayout(layout);

    StyleLoader::getInstance()->loadStyle(":/UI/brown/main.css",this);

    connect(startRmoteBtn_,&QPushButton::clicked,this,[this](){
        //开始远程
        //获取远程code
        QString code = rmoteCodeEdit_->text();
        if(code.isEmpty())
        {
            return;
        }
        DoStartRemote(code);
    });
}

void RemoteWgt::DoStartRemote(const QString &targetCode)
{
    if(!logined_)
    {
        qWarning() << "[RemoteWgt] 尚未登录完成，无法发起远程";
        return;
    }
    if(targetCode.isEmpty())
    {
        return;
    }
    if(targetCode == selfCodeEdit_->text())
    {
        qWarning() << "[RemoteWgt] 不能控制自己（目标码与本机识别码相同）:" << targetCode;
        return;
    }
    qDebug() << "[RemoteWgt] 开始远程 -> 目标" << targetCode
             << " 信令" << ip_ << port_;
    manager_->StartRemote(ip_,port_,targetCode);
}

void RemoteWgt::handleLogined(const std::string ip, uint16_t port)
{
    //code怎么来，按理说code应该是注册的时候由这个服务器通过算法来去创建分配，由客户端来创建。
    //连接信令服务器
    QString code = selfCodeEdit_->text();
    if(code.isEmpty())
    {
        return;
    }
    ip_ = QString(ip.c_str());
    port_ = port;
    manager_->Init(QString(ip.c_str()),port,code);
    logined_ = true;
    qDebug() << "[RemoteWgt] 已接入信令服务器，本机识别码 =" << code;

    // --remote 模式：登录完成后自动发起远程（延迟 2 秒，等信令 JOIN 完成进入 IDLE）
    if(!pendingRemote_.isEmpty())
    {
        const QString target = pendingRemote_;
        qInfo() << "[RemoteWgt] 2 秒后自动发起远程 ->" << target;
        QTimer::singleShot(2000, this, [this, target](){
            DoStartRemote(target);
        });
    }
}
