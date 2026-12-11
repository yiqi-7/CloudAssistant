#!/usr/bin/env bash
set -euo pipefail
SRC="${SRC_DIR:-/opt/yunzhujiao/src}"
echo "[修正] 区分「注册查重」与「登录鉴权」…"

python3 - "$SRC" <<'PY'
import io, os, sys
SRC = sys.argv[1]

# ---------- 1) ORMManager.h 增加 UserExists ----------
hdr = os.path.join(SRC, "LoginServer/ORMManager.h")
h = io.open(hdr, encoding="utf-8", errors="surrogateescape").read()
if "UserExists" not in h:
    anchor = "    MYSQL_ROW UserLogin(const char *usercode, const char *password);"
    if anchor in h:
        h = h.replace(anchor, anchor + "\n    // [FIX-S23] 仅判断识别码是否已存在（注册查重用，不校验密码）\n    bool UserExists(const char *usercode);", 1)
        io.open(hdr, "w", encoding="utf-8", errors="surrogateescape").write(h)
        print("  [OK] 头文件加 UserExists")
    else:
        print("  [WARN] 头文件锚点未匹配")

# ---------- 2) ORMManager.cpp 实现 UserExists ----------
cpp = os.path.join(SRC, "LoginServer/ORMManager.cpp")
s = io.open(cpp, encoding="utf-8", errors="surrogateescape").read()
if "ORMManager::UserExists" not in s:
    anchor = "MYSQL_ROW ORMManager::UserLogin(const char *usercode, const char *password)"
    impl = """bool ORMManager::UserExists(const char *usercode)
{
    // [FIX-S23] 注册查重：只按识别码查询，不校验密码
    return selectClientByUsercode(usercode) != nullptr;
}

"""
    if anchor in s:
        s = s.replace(anchor, impl + anchor, 1)
        io.open(cpp, "w", encoding="utf-8", errors="surrogateescape").write(s)
        print("  [OK] 实现 UserExists")
    else:
        print("  [WARN] cpp 锚点未匹配")

# ---------- 3) LoginConnection.cpp 修正两处 ----------
lc = os.path.join(SRC, "LoginServer/LoginConnection.cpp")
t = io.open(lc, encoding="utf-8", errors="surrogateescape").read()

# 3.1 HandleRegister：改回「仅查存在」
bad_reg = """    std::string code = login->GetCode();
    //通过数据库来查询code是否存在
    // [FIX-S23] 登录时把密码一起传入校验
        std::string passwd = login->GetPasswd();
        MYSQL_ROW row = ORMManager::GetInstance()->UserLogin(code.c_str(), passwd.c_str());
    if(row == NULL)//未注册"""
good_reg = """    std::string code = login->GetCode();
    //通过数据库来查询code是否存在（[FIX-S23] 注册查重只看识别码，不校验密码）
    bool exists = ORMManager::GetInstance()->UserExists(code.c_str());
    if(!exists)//未注册"""
if bad_reg in t:
    t = t.replace(bad_reg, good_reg, 1)
    print("  [OK] HandleRegister 改用 UserExists")
else:
    print("  [WARN] HandleRegister 未匹配")

# 3.2 HandleLogin：加上密码校验
old_login = """        //通过数据库来查询code是否存在
        MYSQL_ROW row = ORMManager::GetInstance()->UserLogin(code.c_str());
        if(row == NULL) //用户未注册"""
new_login = """        //通过数据库查询：识别码存在 **且** 密码哈希匹配才算认证通过
        // [FIX-S23] 原实现只按识别码查，密码从未参与验证
        MYSQL_ROW row = ORMManager::GetInstance()->UserLogin(code.c_str(), login->GetPasswd().c_str());
        if(row == NULL) //识别码不存在或密码错误"""
if old_login in t:
    t = t.replace(old_login, new_login, 1)
    print("  [OK] HandleLogin 校验密码")
else:
    print("  [WARN] HandleLogin 未匹配")

io.open(lc, "w", encoding="utf-8", errors="surrogateescape").write(t)
PY

echo "--- 编译 ---"
cd /opt/yunzhujiao/build && make -j2 LoginSvr 2>&1 | grep -iE "error" | head -8 || true
cd /opt/yunzhujiao/build && make -j2 LoginSvr 2>&1 | tail -2