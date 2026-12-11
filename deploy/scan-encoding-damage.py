# -*- coding: utf-8 -*-
"""
扫描并修复历史 GBK 事故留下的损坏：
损坏特征是「注释行把后面的代码语句吞进去了」，表现为
  1) 文件出现非法 UTF-8 字节（原中文末字节与 `"`/`;` 等被 GBK 双字节吃掉后重新编码产生）
  2) 某行以 // 开头，但该行包含形如 `  语句;` 的代码
"""
import io, os, re, sys

ROOT = r"F:\Notes\云助教\ECloudAssistant"
DRY = "--apply" not in sys.argv

bad_utf8 = []
swallowed = []

for dirpath, dirnames, filenames in os.walk(ROOT):
    if "build" in dirpath.split(os.sep):
        continue
    for fn in filenames:
        if not fn.endswith((".cpp", ".h")):
            continue
        p = os.path.join(dirpath, fn)
        raw = open(p, "rb").read()
        try:
            raw.decode("utf-8")
        except UnicodeDecodeError:
            bad_utf8.append(os.path.relpath(p, ROOT))
        text = raw.decode("utf-8", errors="surrogateescape")
        for i, line in enumerate(text.split("\n"), 1):
            st = line.strip()
            if not st.startswith("//"):
                continue
            # 注释里出现了“标识符 = ...” 且以 ; 结尾 => 语句被吞
            if re.search(r"[A-Za-z_][A-Za-z0-9_\.\->\s]*=\s*[^=].*;\s*$", st) and "?" in st:
                swallowed.append((os.path.relpath(p, ROOT), i, st))

print("=== 含非法 UTF-8 的文件 ===")
for f in bad_utf8:
    print("  ", f)
print("=== 疑似被吞进注释的语句 ===")
for f, i, st in swallowed:
    print("  %s:%d" % (f, i))
    print("     ", st)

if DRY:
    print("\n（干跑模式，未修改。加 --apply 执行修复）")
    sys.exit(0)

# ---- 修复：把被吞的语句拆出来 ----
fixed = 0
for f, i, st in swallowed:
    p = os.path.join(ROOT, f)
    raw = open(p, "rb").read()
    text = raw.decode("utf-8", errors="surrogateescape")
    lines = text.split("\n")
    line = lines[i - 1]
    # 在注释部分之后找到语句起点（最后一个 '?' 后面）
    pos = line.rfind("?")
    if pos < 0:
        continue
    stmt = line[pos + 1:].strip()
    if not stmt.endswith(";"):
        continue
    indent = line[: len(line) - len(line.lstrip())]
    lines[i - 1] = indent + "// fixed: 该行原本把下面的语句吞进了注释（GBK 事故）\n" + indent + stmt
    open(p, "w", encoding="utf-8", errors="surrogateescape").write("\n".join(lines))
    print("  [FIXED] %s:%d -> %s" % (f, i, stmt))
    fixed += 1
print("\n共修复 %d 处" % fixed)