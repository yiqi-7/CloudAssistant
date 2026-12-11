#include "RtmpPushManager.h"
#include "ECloudAssistant.h"
#include <QApplication>
#include <QTimer>
#include <QScreen>
#include <QStyleFactory>
#include <QFile>
#include <QTextStream>
#include <QDateTime>
#include <QDebug>
#include "PullerWgt.h"

// [FIX-C24] 把 qDebug/qInfo 输出重定向到文件，便于排查（GUI 程序没有控制台）
// 单机双开时两个实例会写同一个文件导致日志交错，因此按实例识别码分文件：
//   client_111.log / client_222.log
static QString logFilePath()
{
    static QString path;
    if (!path.isEmpty()) return path;
    const QStringList args = QCoreApplication::arguments();
    QString tag;
    int idx = args.indexOf(QStringLiteral("--id"));
    if (idx >= 0 && idx + 1 < args.size())
    {
        tag = QStringLiteral("_") + args.at(idx + 1).left(9);
    }
    path = QCoreApplication::applicationDirPath() + "/client" + tag + ".log";
    return path;
}


// [FIX-C55] 单机双开时，控制端窗口必须待在被控端**采集不到**的屏幕上。
//           否则被控端会把自己桌面上的远程画面窗口再采集一次，
//           形成画中画中画的无限递归：画面熵暴增 → 码率飙升 → 链路被打满。
//           用法：ECloudAssistant.exe --id 222 --remote 111 --screen 1
//           表示把该实例的所有窗口约束到第 1 号屏幕（副屏）。
static int targetScreenIndex()
{
    const QStringList args = QCoreApplication::arguments();
    const int idx = args.indexOf(QStringLiteral("--screen"));
    if (idx >= 0 && idx + 1 < args.size()) {
        bool ok = false;
        const int n = args.at(idx + 1).toInt(&ok);
        if (ok) return n;
    }
    return -1;
}

static void installScreenBinder(int screenIdx)
{
    if (screenIdx < 0) return;
    const auto screens = QGuiApplication::screens();
    if (screenIdx >= screens.size()) {
        qWarning() << "[ScreenBinder] 指定的屏幕不存在，忽略。screen=" << screenIdx
                   << " 可用屏幕数=" << screens.size();
        return;
    }
    const QRect target = screens.at(screenIdx)->geometry();
    qInfo() << "[ScreenBinder] 把本实例窗口约束到屏幕" << screenIdx
            << target << "避免被对端重复采集";

    auto* timer = new QTimer(qApp);
    QObject::connect(timer, &QTimer::timeout, [target](){
        for (QWidget* w : QApplication::topLevelWidgets()) {
            if (!w || !w->isVisible()) continue;
            if (!target.contains(w->frameGeometry().center())) {
                w->move(target.topLeft() + QPoint(24, 24));
            }
        }
    });
    timer->start(400);
}

static void installFileLogger()
{
    qInstallMessageHandler([](QtMsgType type, const QMessageLogContext&, const QString& msg){
        QFile f(logFilePath());
        if(f.open(QIODevice::WriteOnly | QIODevice::Append | QIODevice::Text))
        {
            QTextStream ts(&f);
            ts << QDateTime::currentDateTime().toString("hh:mm:ss.zzz") << " "
               << (type == QtDebugMsg ? "DBG" :
                   type == QtWarningMsg ? "WRN" :
                   type == QtCriticalMsg ? "CRT" : "INF")
               << " " << msg << "\n";
            ts.flush();
        }
    });
}

// ------------------------------------------------------------
// 测试入口：用命令行参数在"完整 UI / 推流 / 拉流"三种模式之间切换，
// 默认（无参数）仍是原来的完整客户端。
//
//   ECloudAssistant.exe                   -> 完整 UI 客户端
//   ECloudAssistant.exe --push <rtmpUrl>  -> 只推流（被控端）
//   ECloudAssistant.exe --pull <rtmpUrl>  -> 只拉流（控制端，播放器窗口）
// ------------------------------------------------------------
int main(int argc, char *argv[])
{
    QApplication a(argc, argv);
    installFileLogger();
    installScreenBinder(targetScreenIndex());   // [FIX-C55] 把本实例窗口约束到指定屏幕


    const QStringList args = a.arguments();
    const QString mode = args.size() > 1 ? args.at(1) : QString();
    const QString url  = args.size() > 2 ? args.at(2) : QString();

    if(mode == "--push")
    {
        qInfo() << "[push] url =" << url;
        RtmpPushManager* push = new RtmpPushManager();
        bool ok = push->Open(url);
        qInfo() << "[push] Open() returned" << ok;
        if(!ok)
        {
            qCritical() << "[push] 推流初始化失败（检查 RTMP 服务是否可达）";
            return 2;
        }
        // 依赖对象需要活到事件循环结束（析构时会自动 Close）
        QObject::connect(&a, &QApplication::aboutToQuit, [push](){
            delete push;
        });
        return a.exec();
    }

    if(mode == "--pull")
    {
        qInfo() << "[pull] url =" << url;
        static EventLoop loop(1);
        PullerWgt* wgt = new PullerWgt(&loop);
        wgt->resize(1280, 720);
        wgt->show();
        if(!wgt->Open(url))
        {
            qCritical() << "[pull] 打开流失败";
        }
        return a.exec();
    }

    ECloudAssistant w;
    w.show();
    return a.exec();
}