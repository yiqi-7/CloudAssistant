# ENET 服务端部署记录

> 部署时间：2026-12-11
> 服务器：`127.0.0.1`（腾讯云 Ubuntu 24.04，2 核 1.9G）
> 部署方式：**方案 A — 完全隔离**，不影响服务器上任何现有服务

---

## 1. 部署结果

| 服务 | 端口 | 状态 | 内存 |
|---|---|---|---|
| **LoadBanceSvr**（负载均衡） | 8524 | ✅ active | ~4 MB |
| **LoginSvr**（登录/MySQL） | 9868 | ✅ active | ~6 MB |
| **SigSvr**（信令） | 6540 | ✅ active | ~4 MB |
| **RtmpSvr**（流媒体） | 1935 | ✅ active | ~4 MB |

**合计内存占用 ≈ 18 MB**，CPU 空闲 0.0%。

**端到端测试：5/5 PASS**
- 负载均衡：返回正确的登录服务器地址
- 登录服务：注册/登录正常，返回信令服务器 `127.0.0.1:6540`
- 信令服务：JOIN 成功、重复 JOIN 被拒、多客户端互斥正常

---

## 2. 与现有服务的隔离

**没有触碰任何已有服务**：

| 现有服务 | 端口 | 本项目 | 冲突 |
|---|---|---|---|
| sub2api | 8888 (127.0.0.1) | — | 无 |
| PostgreSQL | 5432 (127.0.0.1) | — | 无 |
| Redis | 6379 (127.0.0.1) | — | 无 |
| mediamtx | 8554, 8889 | — | 无 |
| nginx | 80, 443 | — | 无 |
| **MySQL（新装）** | 3306 | LoginSvr 使用 | ⚠️ 新装，已限制低内存 |
| **ENET ×4** | 8524/9868/6540/1935 | — | 无 |

**MySQL 是新装的**（服务器原本只有 PostgreSQL）。已配置：
- 独立库 `yunzhujiao`，独立用户 `yzj`（仅对本库有权限）
- `innodb_buffer_pool_size = 64M`、`max_connections = 32`（低内存模式）

---

## 3. 目录结构

```
/opt/yunzhujiao/
├── src/                    源码（已打补丁）
├── build/                  CMake 构建目录
├── bin/                    可执行文件
│   ├── LoadBanceSvr
│   ├── LoginSvr
│   ├── SigSvr
│   └── RtmpSvr
├── logs/                   运行日志
├── sql/01-schema.sql       建库建表语句
├── systemd/                4 个 systemd 单元
├── deploy.sh               一键部署脚本
├── patch-src.sh            源码配置化补丁
├── fix-server-bugs.sh      服务端运行时缺陷修复
├── fix-loadbalance.sh      负载均衡悬空指针修复
├── fix-login.sh            登录服务 SIGPIPE / 重连修复
└── test-e2e.py             端到端协议测试
```

---

## 4. 常用命令

```bash
# 状态
sudo systemctl status yzj-loadbance yzj-login yzj-sig yzj-rtmp
bash /opt/yunzhujiao/deploy.sh status

# 启停（注意顺序：负载均衡 → 登录 → 信令 → RTMP）
sudo systemctl start yzj-loadbance && sleep 1
sudo systemctl start yzj-login && sleep 1
sudo systemctl start yzj-sig && sleep 1
sudo systemctl start yzj-rtmp

sudo systemctl stop yzj-rtmp yzj-sig yzj-login yzj-loadbance

# 日志
sudo journalctl -u yzj-login -f
tail -f /opt/yunzhujiao/logs/login.log

# 重新编译部署
cd /opt/yunzhujiao && bash patch-src.sh && cd build && make -j2 \
  && cp bin/*Svr ../bin/ && sudo systemctl restart yzj-loadbance yzj-login yzj-sig yzj-rtmp
```

---

## 5. 部署中发现并修复的缺陷

**部署过程本身就是一次代码审查**——原项目在 Linux 上从未真正跑通过。以下是实际发现的缺陷：

### 5.1 致命（导致服务无法工作）

| # | 位置 | 缺陷 | 现象 | 修复 |
|---|---|---|---|---|
| **F1** | `EdoyunNet/EpoolTaskScheduler.cpp` | `epoll_wait` 超时为 `0` | **四个服务各占 ~48% CPU**（2 核机器几乎跑满） | 用 `TimerQueue::NextTimeoutMs()` 计算超时（上限 100ms） |
| **F2** | `LoadBanceServer.cpp` | `GetMonitorInfo()` 对空 vector 取 `vec[0]` | 无登录服务在线时 **SEGV 崩溃** | 判空返回 `false` |
| **F3** | `LoadBanceConnection.cpp` | `GetMonitorInfo()` 返回 null 后直接 `minotor->ip` | **SEGV 崩溃**（每次客户端连负载均衡必崩） | 判空处理 |
| **F4** | `LoadBanceServer.cpp` | `UpdateMonitor` **只存指针**，指向 `BufferReader` 内部缓冲区 | 心跳数据悬空，返回乱数据 / 崩溃 | 改为按值存储 `std::map<int, Monitor_body>` |
| **F5** | `LoadBanceServer.cpp` | 登录服务断线后**不清理**心跳记录 | 僵尸条目被当作可分配目标 | 新增 `RemoveMonitor()`，断线时清理 |
| **F6** | `LoginServer/main.cpp` 等 | **没有忽略 `SIGPIPE`** | 向已断开的连接写心跳 → 进程被信号杀死（systemd 显示 active 但无响应） | `signal(SIGPIPE, SIG_IGN)`（4 个服务都加） |
| **F7** | `LoginServer/TcpClient.cpp` | 心跳发送失败后**不重连** | 负载均衡重启后心跳永久失效 | 新增 `Reconnect()`，发送失败标记断开 |

### 5.2 编译阻塞

| # | 位置 | 问题 | 修复 |
|---|---|---|---|
| **F8** | `LoginServer/define.h:6` | 在**共享协议头文件**里 `#include <sys/sysinfo.h>`（Linux 专有） | 移到真正使用它的 `TcpClient.h` |
| **F9** | `LoginServer/ORMManager.cpp` | 用 `printf/sprintf` 但没 include `<cstdio>` | GCC 13 严格后报错，补 include |
| **F10** | 4 个 `main.cpp` | `getchar()` 在无 TTY 下立即返回 EOF | systemd 下进程秒退，改为 sleep 循环 |

### 5.3 待确认（未修改）

| # | 位置 | 问题 |
|---|---|---|
| **F11** | `LoginConnection.cpp:123` | `atoi(row[4])` 取的是 `USER_CODE` 而非 `USER_ONLINE`（应为 `row[5]`）。实测登录成功返回 `result=0`，说明该分支未走到——可能是 MySQL 列顺序与预期不同，需进一步确认 |
| **F12** | 两端 `define.h` | `Key_Body` 字段顺序相反（客户端 `{type,key}`，服务端 `{key,type}`）——**会导致键盘注入失效** |

---

## 6. 安全提醒

**必须处理**：

1. **`ORMManager.cpp` 的 SQL 注入**：`sprintf("... WHERE USER_CODE = '%s'", usercode)`，`usercode` 来自客户端。**任何能连到 9868 的人都能注入 SQL**。当前已开放公网，**建议立刻改为参数化查询，或限制来源 IP**。
2. **数据库密码**：`yzj_pw_change_me` 是占位符，**应立即修改**。
3. **端口暴露**：8524/9868/6540/1935 全部对公网开放。建议在腾讯云安全组收紧来源 IP。

---

## 7. 下一步

- [ ] 修 F11（`row[4]` → `row[5]`）并验证登录在线状态
- [ ] 修 F12（统一两端 `Key_Body` 字段顺序）
- [ ] 修 SQL 注入
- [ ] 修改数据库密码
- [ ] 客户端改为连接 `127.0.0.1`（当前是 `192.168.31.30`）
- [ ] 验证双客户端完整远程控制链路