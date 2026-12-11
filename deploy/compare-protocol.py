#!/usr/bin/env python3
"""
两端协议对照工具
用法: python compare-protocol.py
从客户端 defin.h 和服务端 define.h 提取结构体，逐字段比对。
"""
import re
import sys
from pathlib import Path

CLIENT = Path(r"F:\Notes\云助教\ECloudAssistant\UI\tool\defin.h")
SIG = Path(r"F:\Notes\云助教\ENET\SigServer\define.h")
LOGIN = Path(r"F:\Notes\云助教\ENET\LoginServer\define.h")

# C 类型 -> 字节数（#pragma pack(1) 下）
SIZES = {
    "uint8_t": 1, "int8_t": 1, "char": 1,
    "uint16_t": 2, "int16_t": 2,
    "uint32_t": 4, "int32_t": 4, "int": 4,
    "uint64_t": 8, "int64_t": 8, "long": 8,
    "MouseKeyType": 1, "MouseType": 1, "ResultCode": 4,
}


def parse_structs(path, prefix=""):
    """提取 struct 名 -> [(字段名, 类型, 尺寸)]"""
    txt = path.read_text(encoding="utf-8", errors="replace")
    structs = {}
    # 匹配 struct Name : public packet_head { ... };
    for m in re.finditer(r"struct\s+(\w+)\s*(?::\s*public\s+packet_head)?\s*\{(.*?)\};",
                         txt, re.S):
        name, body = m.group(1), m.group(2)
        fields = []
        # 去掉构造函数体、方法体（带括号的）
        body_nc = re.sub(r"\w+\s*\([^)]*\)\s*(?::\s*\w+\s*\([^)]*\)\s*)?\{[^{}]*\}", "", body)
        # 匹配 "类型 名字[数组];"
        for fm in re.finditer(
                r"^\s*([A-Za-z_]\w*)\s*([\w:\s]*?)\s+(\w+)\s*(?:\[\s*(\d+)\s*\])?\s*;",
                body_nc, re.M):
            typ, _, fname, arrn = fm.group(1), fm.group(2), fm.group(3), fm.group(4)
            # std::array<char,N> x;  形式
            am = re.match(r"std::array\s*<\s*(\w+)\s*,\s*(\d+)\s*>", fm.group(0))
            if am:
                typ, arrn = am.group(1), am.group(2)
            size = SIZES.get(typ, 4)
            n = int(arrn) if arrn else 1
            fields.append((fname, typ, size * n))
        structs[name] = fields
    return structs


def size_of(fields):
    return sum(f[2] for f in fields) + 4  # + packet_head


def main():
    print("=" * 78)
    print("两端协议结构体对照")
    print("=" * 78)

    c = parse_structs(CLIENT)
    s = parse_structs(SIG)
    l = parse_structs(LOGIN)

    # 映射：客户端名 -> 服务端名（忽略大小写与下划线）
    def norm(n):
        return n.lower().replace("_", "").replace("body", "")

    smap = {norm(k): k for k in s}
    lmap = {norm(k): k for k in l}

    problems = []

    print(f"\n客户端结构体: {len(c)} 个")
    print(f"SigServer:    {len(s)} 个")
    print(f"LoginServer:  {len(l)} 个\n")

    for cname, cfields in sorted(c.items()):
        key = norm(cname)
        sname = smap.get(key)
        lname = lmap.get(key)
        target, tfields, where = (sname, s.get(sname), "Sig") if sname else \
                                 ((lname, l.get(lname), "Login") if lname else (None, None, None))
        if not target:
            print(f"  [?] {cname:22s} -> 服务端无对应")
            continue

        csize, tsize = size_of(cfields), size_of(tfields)
        same_size = (csize == tsize)
        # 字段名/顺序比对（忽略名字，只看类型序列）
        ctypes = [f[1] for f in cfields]
        ttypes = [f[1] for f in tfields]
        same_layout = (ctypes == ttypes)
        # 是否字段顺序不同但类型多重集相同
        permuted = (sorted(ctypes) == sorted(ttypes)) and not same_layout

        status = "OK"
        if not same_size:
            status = "SIZE MISMATCH"
            problems.append(f"{cname} vs {target}: 大小 {csize} != {tsize}")
        elif permuted:
            status = "FIELD ORDER DIFFERS"
            problems.append(
                f"{cname} vs {target}: 字段顺序不同\n"
                f"        客户端: {[(f[0], f[1]) for f in cfields]}\n"
                f"        服务端: {[(f[0], f[1]) for f in tfields]}")
        elif not same_layout:
            status = "TYPE DIFFERS"
            problems.append(
                f"{cname} vs {target}: 类型不同\n"
                f"        客户端: {ctypes}\n"
                f"        服务端: {ttypes}")

        flag = "  " if status == "OK" else "!!"
        print(f"{flag} {cname:22s} -> {target:22s} [{where:5s}] "
              f"c={csize:3d} s={tsize:3d}  {status}")

    print("\n" + "=" * 78)
    if problems:
        print(f"发现 {len(problems)} 处不一致：\n")
        for p in problems:
            print("  " + p)
    else:
        print("两端协议完全一致")
    print("=" * 78)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())