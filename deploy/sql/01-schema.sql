-- 云助教 ENET 服务端 · 独立数据库初始化
-- 库名：yunzhujiao（与服务器上 sub2api 的 PostgreSQL 完全无关）
-- 执行：sudo mysql < 01-schema.sql

CREATE DATABASE IF NOT EXISTS `yunzhujiao`
  DEFAULT CHARACTER SET utf8mb4
  DEFAULT COLLATE utf8mb4_unicode_ci;

-- 专用账号：只对 yunzhujiao 库有权限
-- 密码由 02-create-user.sh 注入，这里只声明结构
-- CREATE USER 'yzj'@'localhost' IDENTIFIED BY '<PASSWORD>';
-- GRANT ALL PRIVILEGES ON `yunzhujiao`.* TO 'yzj'@'localhost';

USE `yunzhujiao`;

-- clients 表
-- 结构从 ENET/LoginServer/ORMManager.cpp 的 SQL 反推：
--   INSERT INTO clients (USER_NAME, USER_ACOUNT, USER_PASSWD, USER_CODE,
--                        USER_ONLINE, USER_RECENTLY_LOGIN, USER_SVR_MOUNT)
-- 字段长度参考 LoginServer/define.h 里的结构体定义：
--   UserRegister: code[20] name[20] count[12] passwd[20]
--   UserLogin:    code[20] count[12] passwd[33]  (33 = MD5 hex，但它其实存明文)
CREATE TABLE IF NOT EXISTS `clients` (
    `USER_ID`             INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '主键',
    `USER_NAME`           VARCHAR(20)  NOT NULL DEFAULT ''       COMMENT '显示名',
    `USER_ACOUNT`         VARCHAR(12)  NOT NULL DEFAULT ''       COMMENT '账号（手机号）',
    `USER_PASSWD`         VARCHAR(33)  NOT NULL DEFAULT ''       COMMENT '密码（本项目为明文，见缺陷清单）',
    `USER_CODE`           VARCHAR(20)  NOT NULL DEFAULT ''       COMMENT '识别码（客户端自定）',
    `USER_ONLINE`         TINYINT      NOT NULL DEFAULT 0        COMMENT '0=离线 1=在线',
    `USER_RECENTLY_LOGIN` BIGINT       NOT NULL DEFAULT 0        COMMENT '最近登录秒级时间戳',
    `USER_SVR_MOUNT`      VARCHAR(16)  NOT NULL DEFAULT ''       COMMENT '挂载的信令服务器 IP',
    PRIMARY KEY (`USER_ID`),
    -- ORMManager 的所有查询都以 USER_CODE 为条件，必须建索引
    UNIQUE KEY `uk_user_code` (`USER_CODE`),
    KEY `idx_user_acount` (`USER_ACOUNT`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
  COMMENT='云助教用户表（ENET/LoginServer/ORMManager.cpp 使用）';

-- 验证
SELECT 'schema ready' AS status, TABLE_NAME, TABLE_ROWS
FROM information_schema.TABLES
WHERE TABLE_SCHEMA = 'yunzhujiao';