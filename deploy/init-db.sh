#!/usr/bin/env bash
# =============================================================
#  云助教 ENET · 数据库初始化（独立 MySQL 库）
#
#  创建：
#    库   yunzhujiao
#    用户 yzj@localhost（仅对本库有权限）
#    表   clients
#
#  幂等：可重复执行
# =============================================================
set -euo pipefail

DB_NAME="${DB_NAME:-yunzhujiao}"
DB_USER="${DB_USER:-yzj}"
DB_PASS="${DB_PASS:-yzj_pw_change_me}"
SCHEMA="${SCHEMA:-/opt/yunzhujiao/sql/01-schema.sql}"

echo "[DB] 初始化 ${DB_NAME} …"

# Ubuntu 的 MySQL root 默认走 auth_socket，sudo mysql 即可免密
sudo mysql <<SQL
CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\`
  DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';
ALTER USER '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';
GRANT ALL PRIVILEGES ON \`${DB_NAME}\`.* TO '${DB_USER}'@'localhost';
FLUSH PRIVILEGES;
SQL

echo "[DB] 建表 …"
sudo mysql "${DB_NAME}" < "${SCHEMA}"

echo "[DB] 验证 …"
if mysql -u"${DB_USER}" -p"${DB_PASS}" -h127.0.0.1 "${DB_NAME}" -e "SHOW TABLES;" 2>/dev/null; then
    echo "[ OK ] 数据库就绪：${DB_NAME}（用户 ${DB_USER}）"
else
    echo "[FAIL] 连接验证失败"
    exit 1
fi

# 把 MySQL 内存占用压到最低（这台机器只有 1.9G，且要跑 sub2api）
echo "[DB] 应用低内存配置 …"
sudo tee /etc/mysql/conf.d/yzj-lowmem.cnf > /dev/null <<'CNF'
[mysqld]
# 云助教 ENET 专用低内存配置
innodb_buffer_pool_size = 64M
innodb_log_buffer_size  = 8M
max_connections         = 32
performance_schema      = OFF
table_open_cache        = 64
CNF
sudo systemctl restart mysql
sleep 3
sudo systemctl is-active mysql > /dev/null && echo "[ OK ] MySQL 已重启（低内存模式）"
mysql -u"${DB_USER}" -p"${DB_PASS}" -h127.0.0.1 "${DB_NAME}" -e "SELECT 1 AS ok;" 2>/dev/null