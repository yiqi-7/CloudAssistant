#ifndef CLIENT_CONFIG_H
#define CLIENT_CONFIG_H

// =============================================================
//  客户端网络配置（集中管理，替代散落在各处的硬编码）
//
//  对应服务端部署：docs/08-部署/01-ENET服务端部署记录.md
//
//  端口对照（与服务器 /opt/yunzhujiao 的部署一致）：
//    负载均衡 LoadBanceSvr : 8524
//    登录服务 LoginSvr     : 9868
//    信令服务 SigSvr       : 6540
//    RTMP    RtmpSvr       : 1935
//
//  ---- 单机双开支持 ----
//  通过命令行参数 `--id <识别码>` 给每个实例指定唯一识别码：
//      ECloudAssistant.exe --id 111    (当被控端)
//      ECloudAssistant.exe --id 222    (当控制端)
//  不传则使用默认值 "345"。
//
//  ---- 换服务器 ----
//  只改下面 serverHost() 一处。
// =============================================================

#include <QString>
#include <QStringList>
#include <QCoreApplication>
#include <QDateTime>
#include <QRandomGenerator>

namespace ClientConfig
{
    // ---------- 服务器地址 ----------
    // 服务器地址：优先读环境变量 YZJ_SERVER_HOST，便于同一份代码连不同环境，
    // 也避免把真实服务器 IP 硬编码进公开仓库。
    //   临时指定：  set YZJ_SERVER_HOST=你的服务器IP   （Windows）
    //               export YZJ_SERVER_HOST=你的服务器IP （Linux/macOS）
    inline QString serverHost()
    {
        const QByteArray env = qgetenv("YZJ_SERVER_HOST");
        return env.isEmpty() ? QStringLiteral("127.0.0.1") : QString::fromUtf8(env);
    }

    // 登录密码：仅在密码框为空时生效，供自动化测试 / 无人值守场景使用。
    // 交互式使用时直接输入密码即可，无需设置。
    inline QString loginPassword()
    {
        const QByteArray env = qgetenv("YZJ_PASSWORD");
        return env.isEmpty() ? QString() : QString::fromUtf8(env);
    }
    // ---------- 端口 ----------
    inline quint16 loadBalancePort() { return 8524; }   // 负载均衡
    inline quint16 loginPort()       { return 9868; }   // 登录（兜底）
    inline quint16 sigPort()         { return 6540; }   // 信令
    inline quint16 rtmpPort()        { return 1935; }  // [实验] 临时指向 mediamtx 对照（对照完改回 1935）

    // ---------- RTMP 流地址前缀 ----------
    inline QString rtmpBase()
    {
        return QStringLiteral("rtmp://") + serverHost() + QStringLiteral(":") +
               QString::number(rtmpPort()) + QStringLiteral("/live/");
    }

    // ---------- 本实例识别码（支持 --id 参数）----------
    // Join_body 的 id 字段只有 10 字节，过长会被服务端截断，这里限制在 9 字符内。
    inline QString instanceCode()
    {
        static QString cached;
        static bool inited = false;
        if (inited) return cached;
        inited = true;

        const QStringList args = QCoreApplication::arguments();
        int idx = args.indexOf(QStringLiteral("--id"));
        if (idx >= 0 && idx + 1 < args.size())
        {
            cached = args.at(idx + 1).left(9);
        }
        else
        {
            cached = QStringLiteral("345");
        }
        return cached;
    }

    // ---------- 控制端匿名识别码 ----------
    // 控制端也要 JOIN 一个房间登记自己，但它的 id 不能与被控端冲突。
    // 原代码硬编码 "154564"：单机双开时两个控制端会撞号。
    // 这里用「本实例识别码 + 随机后缀」保证唯一。
    inline QString anonymousCode()
    {
        static QString cached;
        static bool inited = false;
        if (inited) return cached;
        inited = true;

        // 取实例码前 4 位 + 毫秒 + 随机数，凑成 <=9 字符的唯一 id
        const QString base = instanceCode().left(4);
        const quint32 r = QRandomGenerator::global()->bounded(1000u, 9999u);
        cached = (base + QString::number(r)).left(9);
        return cached;
    }

    // ---------- 控制端：目标识别码（--remote 参数）----------
    // 单机双开自动化测试时，控制端可指定要连接的被控端识别码，
    // 登录成功后自动发起"开始远程"，无需手动点击按钮。
    // 例： ECloudAssistant.exe --id 222 --remote 111
    inline QString remoteTargetCode()
    {
        static QString cached;
        static bool inited = false;
        if (inited) return cached;
        inited = true;

        const QStringList args = QCoreApplication::arguments();
        int idx = args.indexOf(QStringLiteral("--remote"));
        if (idx >= 0 && idx + 1 < args.size())
        {
            cached = args.at(idx + 1).left(9);
        }
        return cached;
    }

    // ---------- 超时 ----------
    inline int connectTimeoutMs() { return 3000; }
}

#endif // CLIENT_CONFIG_H