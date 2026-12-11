// 最小化测试程序：验证客户端能连上负载均衡
// 直接复用客户端的 ClientConfig + 协议头，不启动 GUI

#include <QCoreApplication>
#include <QTcpSocket>
#include <QTimer>
#include <QDebug>
#include "defin.h"
#include "ClientConfig.h"
#include <cstdint>
#include <QDateTime>

int main(int argc, char* argv[])
{
    QCoreApplication app(argc, argv);

    qInfo() << "=== 客户端配置 ===";
    qInfo() << "  host:" << ClientConfig::serverHost();
    qInfo() << "  loadBalance:" << ClientConfig::loadBalancePort();
    qInfo() << "  login:" << ClientConfig::loginPort();
    qInfo() << "  sig:" << ClientConfig::sigPort();
    qInfo() << "  rtmpBase:" << ClientConfig::rtmpBase();

    QTcpSocket sock;
    QObject::connect(&sock, &QTcpSocket::connected, [&](){
        qInfo() << "[OK] connected to" << ClientConfig::serverHost()
                << ClientConfig::loadBalancePort();

        // 发送 Login_Info（负载均衡请求）
        Login_Info info;
        info.timestamp = static_cast<uint64_t>(QDateTime::currentSecsSinceEpoch());
        qint64 n = sock.write((const char*)&info, info.len);
        sock.flush();
        qInfo() << "  sent Login_Info len=" << info.len << "bytes written=" << n;
    });

    QObject::connect(&sock, &QTcpSocket::readyRead, [&](){
        QByteArray data = sock.readAll();
        qInfo() << "[OK] received" << data.size() << "bytes";
        qInfo() << "  raw:" << data.toHex(' ');
        if(data.size() >= (int)sizeof(packet_head))
        {
            auto* h = (const packet_head*)data.constData();
            qInfo() << "  cmd=" << h->cmd << "len=" << h->len;
            if(h->cmd == Login && h->len >= (int)sizeof(LoginReply))
            {
                auto* r = (const LoginReply*)data.constData();
                qInfo() << "  => 登录服务器:" << QString::fromStdString(std::string(r->ip.data())) << ":" << r->port;
            }
        }
        app.quit();
    });

    QObject::connect(&sock, &QTcpSocket::errorOccurred, [&](QAbstractSocket::SocketError e){
        qWarning() << "[FAIL] socket error:" << e << sock.errorString();
        app.quit();
    });

    qInfo() << "connecting...";
    sock.connectToHost(ClientConfig::serverHost(), ClientConfig::loadBalancePort());

    QTimer::singleShot(ClientConfig::connectTimeoutMs(), [&](){
        qWarning() << "[TIMEOUT] no response in" << ClientConfig::connectTimeoutMs() << "ms";
        app.quit();
    });

    return app.exec();
}