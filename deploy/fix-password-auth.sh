#!/usr/bin/env bash
# =============================================================
#  [FIX-S23] 登录必须校验密码（原来只看识别码是否存在）
#  [FIX-S24] 密码改为 SHA-256 存储（原来是明文）
#
#  原实现（LoginConnection::HandleLogin）：
#      MYSQL_ROW row = ORMManager::UserLogin(code);   // 只按识别码查
#      if(row == NULL) SERVER_ERROR;
#      else            S_OK;                          // ← 密码从未参与验证
#  后果：任何人知道识别码即可登录该账号。
#
#  修法：
#    1. 注册时用 MySQL 的 SHA2(pwd,256) 存哈希，不落明文；
#    2. 登录 SQL 增加 AND USER_PASSWD = SHA2('<输入密码>',256)，
#       密码不匹配时查不到行 → 直接失败；
#    3. 提供一次性迁移脚本，把历史明文密码转成哈希。
# =============================================================
set -euo pipefail
SRC="${SRC_DIR:-/opt/yunzhujiao/src}"

echo "[FIX-S23/S24] 密码校验与哈希存储…"

python3 - "$SRC" <<'PY'
import io, os, re, sys
SRC = sys.argv[1]

# ---------- 1) 头文件：UserLogin 增加 password 参数 ----------
hdr = os.path.join(SRC, "LoginServer/ORMManager.h")
h = io.open(hdr, encoding="utf-8", errors="surrogateescape").read()
if "FIX-S23" not in h:
    h2 = re.sub(r"MYSQL_ROW\s+UserLogin\s*\(\s*const\s+char\s*\*\s*usercode\s*\)\s*;",
                "// [FIX-S23] 登录必须同时校验密码\n    MYSQL_ROW UserLogin(const char *usercode, const char *password);",
                h)
    if h2 == h:
        print("  [WARN] 头文件 UserLogin 声明未匹配")
    else:
        h = h2
        io.open(hdr, "w", encoding="utf-8", errors="surrogateescape").write(h)
        print("  [OK] 头文件 UserLogin(usercode, password)")

# ---------- 2) ORMManager.cpp ----------
cpp = os.path.join(SRC, "LoginServer/ORMManager.cpp")
s = io.open(cpp, encoding="utf-8", errors="surrogateescape").read()

# 2.1 注册：密码用 SHA2 存储
old_ins = """VALUES ('%s', '%s', '%s', '%s', '%d', '%ld', '%s')",
             escName, escAcount, escPasswd, escCode, online, recently_login, escSig);"""
new_ins = """VALUES ('%s', '%s', SHA2('%s', 256), '%s', '%d', '%ld', '%s')",
             escName, escAcount, escPasswd, escCode, online, recently_login, escSig);
    // [FIX-S24] 密码不再以明文落库，统一存 SHA-256 哈希"""
if "FIX-S24" not in s:
    if old_ins in s:
        s = s.replace(old_ins, new_ins, 1); print("  [OK] 注册改存 SHA-256")
    else:
        print("  [WARN] 注册 SQL 未匹配")

# 2.2 UserLogin 增加密码校验
old_login = """MYSQL_ROW ORMManager::UserLogin(const char *usercode)
{
    return selectClientByUsercode(usercode);
}"""
new_login = """MYSQL_ROW ORMManager::UserLogin(const char *usercode, const char *password)
{
    // [FIX-S23] 关键修复：登录必须校验密码。
    //           原实现只按识别码查，密码从未参与验证，
    //           等于知道识别码就能登录任意账号。
    //           这里把密码也作为查询条件，取不到行即认证失败。
    if(!isValidCode(usercode))
    {
        printf("Login rejected: invalid usercode\\n");
        return NULL;
    }
    if(password == nullptr)
    {
        return NULL;
    }

    if(last_result_ != nullptr)
    {
        mysql_free_result(reinterpret_cast<MYSQL_RES*>(last_result_));
        last_result_ = nullptr;
    }

    char escCode[256] = {0};
    char escPwd[512]  = {0};
    sqlEscape(&mysql_, escCode, sizeof(escCode), usercode);
    sqlEscape(&mysql_, escPwd,  sizeof(escPwd),  password);

    char query[1024];
    snprintf(query,sizeof(query),
             "SELECT * FROM clients WHERE USER_CODE = '%s' AND USER_PASSWD = SHA2('%s', 256)",
             escCode, escPwd);

    if(mysql_query(&mysql_,query))
    {
        printf("Login query failed: %s\\n",mysql_error(&mysql_));
        return NULL;
    }
    MYSQL_RES* res = mysql_store_result(&mysql_);
    if(res == nullptr)
    {
        return NULL;
    }
    MYSQL_ROW row = mysql_fetch_row(res);
    if(row == nullptr)
    {
        // 密码不匹配或用户不存在
        mysql_free_result(res);
        return NULL;
    }
    // [FIX-S22] 结果集留存到下一次查询，保证返回的 row 有效
    last_result_ = res;
    return row;
}"""
if "FIX-S23" not in s:
    if old_login in s:
        s = s.replace(old_login, new_login, 1); print("  [OK] UserLogin 校验密码")
    else:
        print("  [WARN] UserLogin 实现未匹配")

io.open(cpp, "w", encoding="utf-8", errors="surrogateescape").write(s)

# ---------- 3) 调用方传入密码 ----------
lc = os.path.join(SRC, "LoginServer/LoginConnection.cpp")
t = io.open(lc, encoding="utf-8", errors="surrogateescape").read()
old_call = "MYSQL_ROW row = ORMManager::GetInstance()->UserLogin(code.c_str());"
new_call = ("// [FIX-S23] 登录时把密码一起传入校验\n"
            "        std::string passwd = login->GetPasswd();\n"
            "        MYSQL_ROW row = ORMManager::GetInstance()->UserLogin(code.c_str(), passwd.c_str());")
if old_call in t and "FIX-S23" not in t:
    t = t.replace(old_call, new_call, 1)
    io.open(lc, "w", encoding="utf-8", errors="surrogateescape").write(t)
    print("  [OK] LoginConnection 传入密码")
else:
    print("  [WARN] 调用方未匹配")
PY

echo "--- 编译 ---"
cd /opt/yunzhujiao/build && make -j2 LoginSvr 2>&1 | grep -iE "error" | head -8 || true
cd /opt/yunzhujiao/build && make -j2 LoginSvr 2>&1 | tail -2
echo "[FIX-S23/S24] 代码完成"