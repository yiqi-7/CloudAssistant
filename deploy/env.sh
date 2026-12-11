# 云助教 ENET 服务端 · 独立部署配置（方案 A）
#
# 设计原则：**隔离**。不碰服务器上任何现有服务（sub2api / mediamtx / nginx / postgres）。
#   独立目录：/opt/yunzhujiao
#   独立端口：8524 / 6540 / 9868 / 1935
#   独立数据库：MySQL 库 `yunzhujiao`（与 sub2api 的 PostgreSQL 完全无关）
#   独立 systemd 服务：yzj-loadbance / yzj-login / yzj-sig / yzj-rtmp
#
# 用法：`source /opt/yunzhujiao/env.sh` 或直接 `$PROJECT_ROOT/...`
set -a

# ---------- 部署根目录 ----------
PROJECT_ROOT=/opt/yunzhujiao
SRC_DIR=$PROJECT_ROOT/src
BUILD_DIR=$PROJECT_ROOT/build
BIN_DIR=$PROJECT_ROOT/bin
LOG_DIR=$PROJECT_ROOT/logs
RUN_DIR=$PROJECT_ROOT/run

# ---------- 对外监听地址 ----------
# 与服务端 main.cpp 里的 Start(...) 一致
export YZJ_LISTEN_IP=0.0.0.0

# ---------- 端口（与原有服务刻意错开）----------
export YZJ_LOADBANCE_PORT=8524
export YZJ_LOGIN_PORT=9868
export YZJ_SIG_PORT=6540
export YZJ_RTMP_PORT=1935

# ---------- 数据库（本机 MySQL，独立库）----------
# 注意：用户 yzj 只对 yunzhujiao 库有权限，不影响其他库
export YZJ_DB_HOST=127.0.0.1
export YZJ_DB_PORT=3306
export YZJ_DB_NAME=yunzhujiao
export YZJ_DB_USER=yzj
export YZJ_DB_PASS='yzj_pw_change_me'

set +a