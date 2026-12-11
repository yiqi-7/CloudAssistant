#!/usr/bin/env bash
# =============================================================
#  云助教 ENET · 一键部署脚本（方案 A：完全隔离）
#
#  在服务器上执行：
#    bash deploy.sh              # 全流程：装依赖 → 建库 → 编译 → 装服务 → 启动
#    bash deploy.sh deps         # 只装依赖
#    bash deploy.sh build        # 只编译
#    bash deploy.sh start        # 只启动
#    bash deploy.sh stop         # 停止全部
#    bash deploy.sh status       # 查看状态
#
#  设计前提：
#    - 不碰 sub2api / mediamtx / nginx / postgres
#    - 独立目录 /opt/yunzhujiao，独立端口，独立 MySQL 库
#    - 任一步失败立即退出（set -e）
# =============================================================
set -euo pipefail

# ---------- 可调参数 ----------
export PROJECT_ROOT=/opt/yunzhujiao
export SRC_DIR=$PROJECT_ROOT/src
export BIN_DIR=$PROJECT_ROOT/bin
export LOG_DIR=$PROJECT_ROOT/logs
export BUILD_DIR=$PROJECT_ROOT/build

export DB_NAME=yunzhujiao
export DB_USER=yzj
export DB_PASS='yzj_pw_change_me'

# 端口（与现有服务错开）
export LOADBANCE_PORT=8524
export LOGIN_PORT=9868
export SIG_PORT=6540
export RTMP_PORT=1935

# 监听地址
export LISTEN_IP=0.0.0.0

# ---------- 颜色 ----------
C_OK=$'\033[32m'; C_ERR=$'\033[31m'; C_INFO=$'\033[36m'; C_END=$'\033[0m'
info() { echo "${C_INFO}[INFO]${C_END} $*"; }
ok()   { echo "${C_OK}[ OK ]${C_END} $*"; }
err()  { echo "${C_ERR}[FAIL]${C_END} $*"; }

# ---------- 1. 依赖 ----------
step_deps() {
    info "检查并安装构建/运行依赖…"

    local missing=()
    command -v g++   >/dev/null 2>&1 || missing+=(g++)
    command -v cmake >/dev/null 2>&1 || missing+=(cmake)
    command -v make  >/dev/null 2>&1 || missing+=(make)
    [ -f /usr/include/mysql/mysql.h ] || [ -f /usr/include/mariadb/mysql.h ] || missing+=(libmysqlclient-dev)
    dpkg -s mysql-server >/dev/null 2>&1 || dpkg -s mariadb-server >/dev/null 2>&1 || missing+=(mysql-server)

    if [ ${#missing[@]} -eq 0 ]; then
        ok "依赖已齐备"
        return 0
    fi

    info "需要安装：${missing[*]}"
    sudo apt-get update -qq
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "${missing[@]}"
    ok "依赖安装完成"
}

# ---------- 2. MySQL 初始化 ----------
step_db() {
    info "初始化 MySQL 库 ${DB_NAME}…"

    sudo systemctl enable --now mysql >/dev/null 2>&1 || sudo systemctl enable --now mariadb >/dev/null 2>&1 || true
    sleep 2

    # 建库建表
    sudo mysql < "$PROJECT_ROOT/sql/01-schema.sql"

    # 建专用账号（只对 yunzhujiao 库有权限）
    sudo mysql <<SQL
CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';
ALTER USER '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';
GRANT ALL PRIVILEGES ON \`${DB_NAME}\`.* TO '${DB_USER}'@'localhost';
FLUSH PRIVILEGES;
SQL

    # 验证连接
    if mysql -u"$DB_USER" -p"$DB_PASS" -h127.0.0.1 "$DB_NAME" -e "SELECT 1" >/dev/null 2>&1; then
        ok "数据库就绪：${DB_NAME}（用户 ${DB_USER}）"
    else
        err "数据库验证失败"
        exit 1
    fi
}

# ---------- 3. 源码打补丁（把硬编码改成可配置）----------
step_patch() {
    info "应用配置化补丁（IP/端口/数据库）…"
    bash "$PROJECT_ROOT/patch-src.sh"
    ok "补丁应用完成"
}

# ---------- 4. 编译 ----------
step_build() {
    info "编译 ENET 四个服务端…"
    rm -rf "$BUILD_DIR"
    mkdir -p "$BUILD_DIR" "$BIN_DIR"
    pushd "$BUILD_DIR" >/dev/null

    cmake -G "Unix Makefiles" -DCMAKE_BUILD_TYPE=Release "$SRC_DIR" >>"$LOG_DIR/build.log" 2>&1 \
        || { err "cmake 失败，见 $LOG_DIR/build.log"; popd >/dev/null; exit 1; }

    make -j2 >>"$LOG_DIR/build.log" 2>&1 \
        || { err "make 失败，见 $LOG_DIR/build.log"; tail -40 "$LOG_DIR/build.log"; popd >/dev/null; exit 1; }

    popd >/dev/null

    # 收集产物（CMake 可能输出到 build/bin）
    for exe in LoadBanceSvr LoginSvr SigSvr RtmpSvr; do
        found=$(find "$BUILD_DIR" "$SRC_DIR" -name "$exe" -type f -perm -u+x 2>/dev/null | head -1)
        if [ -n "$found" ]; then
            cp -f "$found" "$BIN_DIR/$exe"
        else
            err "未找到产物：$exe"
            exit 1
        fi
    done
    ok "编译完成：$BIN_DIR"
    ls -lh "$BIN_DIR"
}

# ---------- 5. 安装 systemd 服务 ----------
step_service() {
    info "安装 systemd 服务…"
    for svc in yzj-loadbance yzj-login yzj-sig yzj-rtmp; do
        sudo cp -f "$PROJECT_ROOT/systemd/${svc}.service" /etc/systemd/system/
    done
    sudo systemctl daemon-reload
    for svc in yzj-loadbance yzj-login yzj-sig yzj-rtmp; do
        sudo systemctl enable "$svc" >/dev/null 2>&1 || true
    done
    ok "服务已安装（开机自启已启用）"
}

step_start() {
    info "启动服务…"
    # 启动顺序：登录服务会主动连负载均衡上报心跳，所以先起负载均衡
    for svc in yzj-loadbance yzj-login yzj-sig yzj-rtmp; do
        sudo systemctl start "$svc"
        sleep 1
        if sudo systemctl is-active --quiet "$svc"; then
            ok "$svc 已启动"
        else
            err "$svc 启动失败，日志："
            sudo journalctl -u "$svc" -n 15 --no-pager
        fi
    done
}

step_stop() {
    info "停止服务…"
    for svc in yzj-rtmp yzj-sig yzj-login yzj-loadbance; do
        sudo systemctl stop "$svc" 2>/dev/null || true
    done
    ok "已停止"
}

step_status() {
    echo "===== 服务状态 ====="
    for svc in yzj-loadbance yzj-login yzj-sig yzj-rtmp; do
        printf "  %-16s : " "$svc"
        sudo systemctl is-active "$svc" 2>/dev/null || echo "inactive"
    done
    echo
    echo "===== 端口监听 ====="
    ss -tlnp 2>/dev/null | grep -E ":($LOADBANCE_PORT|$LOGIN_PORT|$SIG_PORT|$RTMP_PORT) " || echo "  无监听"
    echo
    echo "===== 进程内存 ====="
    ps -eo pid,rss,comm | grep -E "LoadBanceSvr|LoginSvr|SigSvr|RtmpSvr" || echo "  无进程"
    echo
    echo "===== 系统内存 ====="
    free -m | head -2
}

# ---------- 主流程 ----------
case "${1:-all}" in
    deps)    step_deps ;;
    db)      step_db ;;
    build)   step_patch; step_build ;;
    start)   step_service; step_start; step_status ;;
    stop)    step_stop ;;
    status)  step_status ;;
    all)
        step_deps
        step_db
        step_patch
        step_build
        step_service
        step_start
        step_status
        ;;
    *)
        echo "用法: bash deploy.sh [all|deps|db|build|start|stop|status]"
        exit 1
        ;;
esac