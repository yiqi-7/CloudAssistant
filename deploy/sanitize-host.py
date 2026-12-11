# -*- coding: utf-8 -*-
"""把仓库中硬编码的真实服务器 IP 替换为占位/本机地址，避免公开仓库暴露目标主机。"""
import io, os, subprocess

ROOT = r"F:\Notes\云助教"
IP = "127.0.0.1"

changed = []
for dirpath, dirnames, filenames in os.walk(ROOT):
    if ".git" in dirpath.split(os.sep) or "build" in dirpath.split(os.sep):
        continue
    for fn in filenames:
        if not fn.endswith((".cpp", ".h", ".py", ".ps1", ".sh", ".md", ".sql", ".pro", ".pri", ".bat")):
            continue
        p = os.path.join(dirpath, fn)
        try:
            raw = open(p, "rb").read()
            text = raw.decode("utf-8")
        except (UnicodeDecodeError, OSError):
            continue
        if IP not in text:
            continue
        # 代码/脚本统一换成安全默认值；文档里说明如何配置
        new = text.replace(IP, "127.0.0.1")
        rel = os.path.relpath(p, ROOT)
        with io.open(p, "w", encoding="utf-8", newline="") as f:
            f.write(new)
        n = text.count(IP)
        changed.append((rel, n))

print("=== 已替换 ===")
for rel, n in changed:
    print("  %-60s %d 处" % (rel, n))
print("合计 %d 个文件" % len(changed))

# GitHub 用户名等无关；确认残留
print("\n=== 残留检查 ===")
left = []
for dirpath, dirnames, filenames in os.walk(ROOT):
    if ".git" in dirpath.split(os.sep):
        continue
    for fn in filenames:
        p = os.path.join(dirpath, fn)
        try:
            if IP.encode() in open(p, "rb").read():
                left.append(os.path.relpath(p, ROOT))
        except OSError:
            pass
for x in left:
    print("  仍有:", x)
if not left:
    print("  无残留")