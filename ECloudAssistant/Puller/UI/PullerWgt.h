#ifndef PULLERWGT_H
#define PULLERWGT_H
#include "AVPlayer.h"
#include <QMainWindow>

class PullerWgt : public QMainWindow
{
    Q_OBJECT
public:
    explicit PullerWgt(EventLoop* loop,QWidget *parent = nullptr);
    bool Connect(QString ip,uint16_t port,QString code);
    // 直接打开一个流地址（绕过信令服务器，用于本地验证音视频链路）
    bool Open(const QString& streamUrl);
protected:
    virtual void resizeEvent(QResizeEvent *event);
private:
    std::unique_ptr<AVPlayer> player_;
};

#endif // PULLERWGT_H
