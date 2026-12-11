#ifndef REMOTEWGT_H
#define REMOTEWGT_H
#include <QLineEdit>
#include <QWidget>
#include <QPushButton>
#include "RemoteManager.h"

class RemoteWgt : public QWidget
{
    Q_OBJECT
public:
    explicit RemoteWgt(QWidget *parent = nullptr);
public slots:
    void handleLogined(const std::string ip, uint16_t port);
private:
    // 执行"开始远程"：填目标识别码并发起连接（按钮点击与 --remote 自动触发共用）
    void DoStartRemote(const QString& targetCode);

    QString ip_ = "";
    uint16_t port_ = -1;
    bool logined_ = false;        // 是否已完成登录（拿到信令服务器地址）
    QString pendingRemote_;       // --remote 指定的目标码（登录完成后自动发起）
    EventLoop* loop_ = nullptr;
    QLineEdit* selfCodeEdit_;
    QLineEdit* rmoteCodeEdit_;
    QPushButton* startRmoteBtn_;
    std::unique_ptr<RemoteManager> manager_;
};

#endif // REMOTEWGT_H
