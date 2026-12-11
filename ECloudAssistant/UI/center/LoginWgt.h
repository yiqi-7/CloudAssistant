#ifndef LOGINWGT_H
#define LOGINWGT_H
#include <QTcpSocket>
#include <QLineEdit>
#include <QPushButton>
#include <QWidget>
#include "defin.h"

class LoginWgt : public QWidget
{
    Q_OBJECT
public:
    explicit LoginWgt(QWidget *parent = nullptr);
    // 单机双开/自动化测试用：跳过点击，直接走完整登录流程
    void AutoLogin();
signals:
    void sig_logined(const std::string ip, uint16_t port);
protected slots:
    void ReadData();
    void HandleMessage(const packet_head* data);
protected:
    void HandleRegister(RegisterResult* data);
    void HandleLogin(LoginResult* data);
    void HandleError(const packet_head* data);
    void HandleLoadLogin(LoginReply* data);
private:
    QLineEdit* acountEdit_;
    QLineEdit* passwordEdit_;
    QPushButton* loginBtn_;
private:
    QString ip_;
    uint16_t port_;
    bool is_login_ = false;
    bool is_connect_ = false;
    bool auto_connect_pending_ = false;   // AutoLogin 时若尚未连接，连上后自动发 Login_Info
    QTcpSocket* socket_ = nullptr;
};

#endif // LOGINWGT_H
