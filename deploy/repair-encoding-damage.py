# -*- coding: utf-8 -*-
"""修复 GBK 事故残留：被吞进注释的语句 + 非法 UTF-8 字节。"""
import io, os

ROOT = r"F:\Notes\云助教\ECloudAssistant"
TARGETS = [r"Pusher\rtmp\RtmpPublisher.cpp", r"Pusher\RtmpPushManager.cpp"]

for rel in TARGETS:
    p = os.path.join(ROOT, rel)
    raw = open(p, "rb").read()

    # 1) 把非法 UTF-8 字节替换为 '?'，避免后续工具链解析失败
    text = raw.decode("utf-8", errors="replace")
    n_bad = text.count("\ufffd")

    # 2) 修复被吞进注释的 aac_sequence_header_size_ 语句
    fixed = 0
    lines = text.split("\n")
    for i, line in enumerate(lines):
        st = line.strip()
        if st.startswith("//") and "aac_sequence_header_size_" in line and line.count(";") >= 1:
            indent = line[: len(line) - len(line.lstrip())]
            stmt = "aac_sequence_header_size_ = media_info_.audio_specific_config_size + 2;"
            if stmt in line:
                lines[i] = (indent + "// [FIX-C48] 该赋值原本被历史编码事故吞进了注释，"
                                   "导致 aac_sequence_header_size_ 恒为 0，"
                                   "AAC 序列头永远发不出去，拉流端看不到音频轨。\n"
                            + indent + stmt)
                fixed += 1

    out = "\n".join(lines)
    with io.open(p, "w", encoding="utf-8", newline="") as f:
        f.write(out)
    print("  %-40s 非法字节=%d 修复语句=%d" % (rel, n_bad, fixed))

print("\n=== 复检非法 UTF-8 ===")
for dirpath, dirnames, filenames in os.walk(ROOT):
    if "build" in dirpath.split(os.sep):
        continue
    for fn in filenames:
        if fn.endswith((".cpp", ".h")):
            p = os.path.join(dirpath, fn)
            try:
                open(p, "rb").read().decode("utf-8")
            except UnicodeDecodeError:
                print("  仍有问题:", os.path.relpath(p, ROOT))
print("  (无输出表示全部合法)")