#include "LoginWgt.h"
#include <QVBoxLayout>
#include "StyleLoader.h"
#include "ClientConfig.h"
#include <QDateTime>

uint64_t GetTimeStamp()
{
    QDateTime currentDataTime = QDateTime::currentDateTime();
    qint64 timestamp = currentDataTime.toSecsSinceEpoch();
    return static_cast<uint64_t>(timestamp);
}

LoginWgt::LoginWgt(QWidget *parent)
    : QWidget{parent}
{
    setWindowFlag(Qt::FramelessWindowHint);
    setAttribute(Qt::WA_StyledBackground);
    setFixedSize(600,510);

    acountEdit_ = new QLineEdit(this);
    passwordEdit_ = new QLineEdit(this);

    acountEdit_->setPlaceholderText(QString("?????"));
    // [FIX-S26] ??????????(???? + ????)

    loginBtn_ = new QPushButton(QString("登录"),this);
    connect(loginBtn_,&QPushButton::clicked,this,[this](){
        //未连接时先发起一次异步连接，等 connected 信号后再由用户再次点击登录
        if(!socket_ || socket_->state() != QAbstractSocket::ConnectedState)
        {
            socket_->connectToHost(ClientConfig::serverHost(), ClientConfig::loadBalancePort());
            qDebug() << "正在连接负载服务器" << ClientConfig::serverHost()
                     << ClientConfig::loadBalancePort();
            return;
        }
        if(is_connect_)
        { //请求负载返回登陆服务器IP和端口去开始登录
            Login_Info info;
            info.timestamp = GetTimeStamp();
            socket_->write((const char*)&info,info.len);
            socket_->flush();
        }
    });

    //创建套接字
    socket_ = new QTcpSocket(this);
    //关联信号与槽
    connect(socket_,SIGNAL(readyRead()),this,SLOT(ReadData()));
    //连接负载（异步连接：不在构造阶段阻塞 GUI；连不上就保持"未连接"，用户点登录时自动重连）
    connect(socket_,&QTcpSocket::connected,this,[this](){
        is_connect_ = true;
        qDebug() << "[LoginWgt] 连接成功"
                 << socket_->peerAddress().toString() << socket_->peerPort();
        // [FIX-C14] 只有"连接负载均衡"阶段才发 Login_Info。
        //    HandleLoadLogin 之后会改连登录服务器(9868)，那时 connected 也会触发，
        //    若再发 12 字节的 Login_Info（cmd 同为 Login=2），
        //    服务端会按 UserLogin(77字节) 解析 → 读到越界数据 → 返回 REQUEST_TIMEOUT(2)。
        if(!is_login_)
        {
            Login_Info info;
            info.timestamp = GetTimeStamp();
            socket_->write((const char*)&info,info.len);
            socket_->flush();
            qDebug() << "[LoginWgt] 已发送 Login_Info 到负载均衡";
        }
        else
        {
            // 已连上登录服务器：由 HandleLoadLogin 里主动发送 UserLogin
            qDebug() << "[LoginWgt] 已连上登录服务器，等待 UserLogin 应答";
        }
    });
    connect(socket_,&QTcpSocket::errorOccurred,this,[this](QAbstractSocket::SocketError e){
        is_connect_ = false;
        qDebug() << "[LoginWgt] socket error:" << e << socket_->errorString();
    });
    qDebug() << "[LoginWgt] connectToHost ->"
             << ClientConfig::serverHost() << ":" << ClientConfig::loadBalancePort();
    socket_->connectToHost(ClientConfig::serverHost(), ClientConfig::loadBalancePort());

    this->setObjectName("Loginer");
    acountEdit_->setObjectName("AcountEdit");
    passwordEdit_->setObjectName("PasswdEdit");
    loginBtn_->setObjectName("login_Btn");

    acountEdit_->setPlaceholderText(QString("请输入账号"));
    passwordEdit_->setPlaceholderText(QString("请输入密码"));
    passwordEdit_->setEchoMode(QLineEdit::Password);

    QVBoxLayout* layout = new QVBoxLayout(this);
    layout->addStretch(3);
    layout->addWidget(acountEdit_,0,Qt::AlignCenter);
    layout->addSpacing(30);
    layout->addWidget(passwordEdit_,1,Qt::AlignCenter);
    layout->addWidget(loginBtn_,2,Qt::AlignCenter);
    layout->addStretch(1);
    setLayout(layout);

    StyleLoader::getInstance()->loadStyle(":/UI/brown/main.css",this);
}

void LoginWgt::AutoLogin()
{
    // 注意：socket 的 connected 信号里已经会自动发送 Login_Info，
    // 这里只处理"已连接但仍停留在负载均衡阶段"的情况。
    // ⚠️ 绝不能无条件发送：HandleLoadLogin 之后 socket_ 已改连登录服务器（9868），
    //    此时再发 Login_Info(12 字节, cmd=Login) 会被服务端当成 UserLogin 解析，
    //    读到越界数据 → 返回 REQUEST_TIMEOUT(2)，导致登录失败。
    if(is_login_)
    {
        qDebug() << "[LoginWgt] AutoLogin: 已在登录服务器阶段，跳过";
        return;
    }
    if(socket_ && socket_->state() == QAbstractSocket::ConnectedState && is_connect_)
    {
        qDebug() << "[LoginWgt] AutoLogin: 重发 Login_Info 到负载均衡";
        Login_Info info;
        info.timestamp = GetTimeStamp();
        socket_->write((const char*)&info,info.len);
        socket_->flush();
    }
    else
    {
        qDebug() << "[LoginWgt] AutoLogin: 尚未连接，等待 connected 信号自动发送";
    }
}

void LoginWgt::ReadData()
{
    QByteArray buf = socket_->readAll();
    if(buf.isEmpty())
    {
        return;
    }
    qDebug() << "[LoginWgt] ReadData" << buf.size() << "bytes, is_login_=" << is_login_;
    // [FIX-C16] 一包可能含多个协议包（负载均衡应答 + 登录服务器应答粘包），循环处理
    int offset = 0;
    while(offset + (int)sizeof(packet_head) <= buf.size())
    {
        const packet_head* head = (const packet_head*)(buf.constData() + offset);
        if(head->len < (int)sizeof(packet_head) || offset + head->len > buf.size())
        {
            qDebug() << "[LoginWgt] 包不完整 len=" << head->len;
            break;
        }
        HandleMessage(head);
        offset += head->len;
    }
}

void LoginWgt::HandleMessage(const packet_head *data)
{
    qDebug() << "[LoginWgt] HandleMessage cmd=" << data->cmd << "len=" << data->len
             << "is_login_=" << is_login_;
    switch (data->cmd) {
    case Login:
        HandleLogin((LoginResult*)data);
        break;
    case Register:
        HandleRegister((RegisterResult*)data);
        break;
    case ERROR_:
        HandleError((packet_head*)data);
        break;
    default:
        break;
    }
}

void LoginWgt::HandleRegister(RegisterResult *data)
{

}

void LoginWgt::HandleLogin(LoginResult *data)
{
    //登录有两个回应 一个是负载返回登录结果/返回一个登陆服务器ip，port,在是一个登陆服务器，返回信令服务器ip,POrt
    qDebug() << "[LoginWgt] HandleLogin is_login_=" << is_login_ << "resultCode=" << data->resultCode;
    if(is_login_) //这是登陆服务器返回 返回信令服务器IP port
    {
        if(data->resultCode == S_OK_) //登录成功，获取信令服务器ip,port
        {
            std::string sigserver = data->GetIp();
            qDebug() << "[LoginWgt] 登录成功 sigIp:" << QString::fromStdString(sigserver)
                     << "port:" << data->port;
            emit sig_logined(data->GetIp(),data->port);
        }
        else
        {
            qWarning() << "[LoginWgt] 登录失败 resultCode=" << data->resultCode;
        }
    }
    else //这是负载均衡返回的登陆服务器IP port 去登陆
    {
        HandleLoadLogin((LoginReply*)data);
    }
}

void LoginWgt::HandleError(const packet_head *data)
{
    qDebug() << "error";
}

void LoginWgt::HandleLoadLogin(LoginReply *data)
{
    //请求负载，返回的结果
    ip_ = QString(data->ip.data());
    port_  = data->port;
    qDebug() << "login ip: " << ip_ << "port: " << port_;

    //获取到登陆服务器
    //断开负载连接登录服务
    socket_->disconnectFromHost();
    is_connect_ = false;
    // [FIX-C15] 必须在 connectToHost 之前置位：waitForConnected 期间会触发 connected 信号，
    //    若此时 is_login_ 还是 false，connected 回调会向登录服务器误发 Login_Info。
    is_login_ = true;

    // 用非阻塞方式连接登录服务器
    socket_->connectToHost(ip_,port_);
    if(socket_->waitForConnected(ClientConfig::connectTimeoutMs()))
    {
        is_connect_ = true;

        qDebug() << "登录服务器";

        //开始登录
        UserLogin login;
        QString acount = acountEdit_->text();
        QString passwd = passwordEdit_->text();
        // [FIX-S24] 密码框为空时回退到环境变量（自动化测试 / 无人值守用）
        if(passwd.isEmpty())
        {
            passwd = ClientConfig::loginPassword();
        }
        // 识别码：用 --id 指定的本机识别码，而不是硬编码 "345"
        login.SetCode(ClientConfig::instanceCode().toStdString());
        login.SetCount(acount.toStdString());
        login.SetPasswd(passwd.toStdString());
        login.timestamp = GetTimeStamp();
        socket_->write((const char*)&login,login.len);
        socket_->flush();
        qDebug() << "[LoginWgt] 发送 UserLogin code=" << ClientConfig::instanceCode()
                 << "account=" << acount;
    }
}
