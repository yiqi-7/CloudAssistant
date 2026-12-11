#!/usr/bin/env bash
# =============================================================
#  [FIX-S21] 修复 SQL 注入
#  [FIX-S22] 修复 selectClientByUsercode 的悬空指针
#
#  [FIX-S21] 问题：所有 SQL 都用 sprintf 把客户端可控数据直接拼进语句
#      sprintf(query,"INSERT ... VALUES ('%s','%s',...)", name,acount,...);
#      sprintf(query,"DELETE FROM clients WHERE USER_CODE = '%s'", usercode);
#      sprintf(query,"SELECT * FROM clients WHERE USER_CODE = '%s'", usercode);
#    只要用户名/账号/密码/识别码里带单引号，就能改写 SQL 语义，
#    例如 usercode = "x' OR '1'='1" 可拖出全部用户。
#
#    修法：所有字符串一律先经 mysql_real_escape_string 转义；
#          识别码额外做「只允许字母数字、长度 <= 63」的白名单校验。
#
#  [FIX-S22] 问题：
#      res = mysql_store_result(&mysql_);
#      row = mysql_fetch_row(res);
#      mysql_free_result(res);      // 释放结果集
#      return row;                  // row 指向已释放内存 —— 悬空指针
#    修法：把结果集保存在成员里，下一次查询或对象销毁时再释放。
# =============================================================
set -euo pipefail
SRC="${SRC_DIR:-/opt/yunzhujiao/src}"
CPP="$SRC/LoginServer/ORMManager.cpp"
HDR="$SRC/LoginServer/ORMManager.h"

echo "[FIX-S21/S22] 修复 SQL 注入与悬空指针…"

python3 - "$CPP" "$HDR" <<'PY'
import io, sys, re

cpp_path, hdr_path = sys.argv[1], sys.argv[2]

# ---------- 1) 头文件：加静态辅助函数声明 + 结果集成员 ----------
h = io.open(hdr_path, encoding="utf-8", errors="surrogateescape").read()
if "FIX-S22" not in h:
    # 在 private 区插一个成员；找不到 private 就插在最后一个 };
    m = re.search(r"\n(private|protected):\n", h)
    member = ("    // [FIX-S22] 保存上一次查询的结果集，避免 mysql_free_result 之后\n"
              "    //           仍然把 row 返回给调用方（悬空指针）。\n"
              "    void* last_result_ = nullptr;\n")
    if m:
        h = h[:m.end()] + member + h[m.end():]
    else:
        idx = h.rfind("};")
        h = h[:idx] + member + h[idx:]
    io.open(hdr_path, "w", encoding="utf-8", errors="surrogateescape").write(h)
    print("  [OK] 头文件加 last_result_ 成员")

# ---------- 2) 实现文件 ----------
s = io.open(cpp_path, encoding="utf-8", errors="surrogateescape").read()

if "FIX-S21" in s:
    print("  [SKIP] 已处理"); sys.exit(0)

# 2.1 在 #include 之后插入辅助函数
anchor = '#include "ORMManager.h"'
helpers = '''#include "ORMManager.h"

// ============================================================
//  [FIX-S21] SQL 注入防护辅助函数
// ============================================================
// 把一个字符串安全地转义后写入 dst（保证 NUL 结尾）。
// 用法：所有要拼进 SQL 字符串字面量的值都必须先过这里。
static void sqlEscape(MYSQL *mysql, char *dst, size_t dstSize, const char *src)
{
    if (dst == nullptr || dstSize == 0) return;
    dst[0] = '\\0';
    if (src == nullptr || mysql == nullptr) return;

    size_t len = strlen(src);
    // mysql_real_escape_string 最坏情况需要 2*len+1 字节
    if (len * 2 + 1 > dstSize) {
        len = (dstSize - 1) / 2;
    }
    std::string tmp(src, len);
    unsigned long n = mysql_real_escape_string(mysql, dst, tmp.c_str(), tmp.size());
    dst[n] = '\\0';
}

// 识别码白名单：只允许字母和数字，长度 1..63。
// 即使转义失效，也不会造成注入；同时避免超长输入。
static bool isValidCode(const char *s)
{
    if (s == nullptr) return false;
    size_t n = strlen(s);
    if (n == 0 || n > 63) return false;
    for (size_t i = 0; i < n; ++i) {
        char c = s[i];
        bool ok = (c >= '0' && c <= '9') ||
                  (c >= 'a' && c <= 'z') ||
                  (c >= 'A' && c <= 'Z') ||
                  c == '_' || c == '-';
        if (!ok) return false;
    }
    return true;
}
'''
if anchor in s:
    s = s.replace(anchor, helpers, 1)
else:
    print("  [WARN] 未找到 include 锚点")

# 2.2 insertClient
old_ins = '''    char query[1024];
    sprintf(query,"INSERT INTO clients (USER_NAME, USER_ACOUNT, USER_PASSWD, USER_CODE, USER_ONLINE, USER_RECENTLY_LOGIN, USER_SVR_MOUNT) VALUES ('%s', '%s', '%s', '%s', '%d', '%ld', '%s')",
            name,acount,password,usercode,online,recently_login,sig_server);'''
new_ins = '''    // [FIX-S21] 所有字符串先转义再拼接，杜绝注入
    if(!isValidCode(usercode))
    {
        printf("Insert rejected: invalid usercode\\n");
        return;
    }
    char escName[512]   = {0};
    char escAcount[512] = {0};
    char escPasswd[512] = {0};
    char escCode[256]   = {0};
    char escSig[512]    = {0};
    sqlEscape(&mysql_, escName,   sizeof(escName),   name);
    sqlEscape(&mysql_, escAcount, sizeof(escAcount), acount);
    sqlEscape(&mysql_, escPasswd, sizeof(escPasswd), password);
    sqlEscape(&mysql_, escCode,   sizeof(escCode),   usercode);
    sqlEscape(&mysql_, escSig,    sizeof(escSig),    sig_server);

    char query[2048];
    snprintf(query,sizeof(query),
             "INSERT INTO clients (USER_NAME, USER_ACOUNT, USER_PASSWD, USER_CODE, USER_ONLINE, USER_RECENTLY_LOGIN, USER_SVR_MOUNT) VALUES ('%s', '%s', '%s', '%s', '%d', '%ld', '%s')",
             escName, escAcount, escPasswd, escCode, online, recently_login, escSig);'''
if old_ins in s:
    s = s.replace(old_ins, new_ins, 1); print("  [OK] insertClient")
else:
    print("  [WARN] insertClient 未匹配")

# 2.3 deleteClientByUsercode
old_del = '''    char query[1024];
    sprintf(query,"DELETE FROM clients WHERE USER_CODE = '%s'",usercode);'''
new_del = '''    // [FIX-S21] 识别码走白名单 + 转义
    if(!isValidCode(usercode))
    {
        printf("Delete rejected: invalid usercode\\n");
        return;
    }
    char escCode[256] = {0};
    sqlEscape(&mysql_, escCode, sizeof(escCode), usercode);
    char query[512];
    snprintf(query,sizeof(query),
             "DELETE FROM clients WHERE USER_CODE = '%s'", escCode);'''
if old_del in s:
    s = s.replace(old_del, new_del, 1); print("  [OK] deleteClientByUsercode")
else:
    print("  [WARN] deleteClientByUsercode 未匹配")

# 2.4 selectClientByUsercode（注入 + 悬空指针）
old_sel = '''    char qeury[1024];
    MYSQL_ROW row;
    MYSQL_RES* res;
    sprintf(qeury,"SELECT * FROM clients WHERE USER_CODE = '%s'",usercode);
    printf("selectClientByUsercode\\r\\n");'''
new_sel = '''    // [FIX-S21] 识别码走白名单 + 转义
    if(!isValidCode(usercode))
    {
        printf("Select rejected: invalid usercode\\n");
        return NULL;
    }
    // [FIX-S22] 上一次的结果集在这里释放，保证返回的 row 在被使用期间有效
    if(last_result_ != nullptr)
    {
        mysql_free_result(reinterpret_cast<MYSQL_RES*>(last_result_));
        last_result_ = nullptr;
    }

    char escCode[256] = {0};
    sqlEscape(&mysql_, escCode, sizeof(escCode), usercode);

    char qeury[512];
    MYSQL_ROW row;
    MYSQL_RES* res;
    snprintf(qeury,sizeof(qeury),
             "SELECT * FROM clients WHERE USER_CODE = '%s'", escCode);
    printf("selectClientByUsercode\\r\\n");'''
if old_sel in s:
    s = s.replace(old_sel, new_sel, 1); print("  [OK] selectClientByUsercode（注入）")
else:
    print("  [WARN] selectClientByUsercode 未匹配")

# 2.5 结果集不再立即释放
old_free = '''            //从结构获取行
            row = mysql_fetch_row(res);
            //释放这个结果
            mysql_free_result(res);
            return row;'''
new_free = '''            //从结构获取行
            row = mysql_fetch_row(res);
            // [FIX-S22] 不能再 mysql_free_result 之后返回 row —— row 是结果集内部指针，
            //           释放后即为悬空指针。把结果集留存到下一次查询时再释放。
            last_result_ = res;
            return row;'''
if old_free in s:
    s = s.replace(old_free, new_free, 1); print("  [OK] 悬空指针修复")
else:
    print("  [WARN] 结果集释放处未匹配")

# 2.6 析构时释放
m = re.search(r"ORMManager::~ORMManager\(\)\s*\n\{\n", s)
if m:
    s = s[:m.end()] + ("    // [FIX-S22] 释放最后一次查询的结果集\n"
                       "    if(last_result_ != nullptr)\n"
                       "    {\n"
                       "        mysql_free_result(reinterpret_cast<MYSQL_RES*>(last_result_));\n"
                       "        last_result_ = nullptr;\n"
                       "    }\n") + s[m.end():]
    print("  [OK] 析构函数释放")

io.open(cpp_path, "w", encoding="utf-8", errors="surrogateescape").write(s)
PY

echo "--- 编译验证 ---"
cd /opt/yunzhujiao/build && make -j2 LoginSvr 2>&1 | grep -iE "error|warning: unused" | head -10 || true
cd /opt/yunzhujiao/build && make -j2 LoginSvr 2>&1 | tail -3
echo "[FIX-S21/S22] 完成"