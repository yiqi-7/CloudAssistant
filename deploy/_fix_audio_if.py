# -*- coding: utf-8 -*-
"""修复 PushAudioFrame 中被注释吞掉的 if 语句（GBK 损坏残留）。

损坏形态：
    // [FIX-C26] ？PushVideoFrame：publish 完成前不发送？    if(!rtmp_conn_->IsPublishing())
    {
        return 0;
    }
if 被并进注释后，剩下的 { return 0; } 成了无条件代码块，
导致 PushAudioFrame 每次调用都直接返回，音频帧永远发不出去。
"""
import io

p = r"F:\Notes\云助教\ECloudAssistant\Pusher\rtmp\RtmpPublisher.cpp"
raw = open(p, "rb").read()
s = raw.decode("utf-8", errors="surrogateescape")

lines = s.split("\n")
fixed = 0
for i, line in enumerate(lines):
    # 定位「以 // 开头但里面藏着 if( 语句」的行
    st = line.strip()
    if st.startswith("//") and "if(!rtmp_conn_->IsPublishing())" in line:
        indent = line[: len(line) - len(line.lstrip())]
        lines[i] = (indent + "// [FIX-C26] publish 完成前不发送（原 if 曾被编码事故吞进注释）\n"
                    + indent + "if(!rtmp_conn_->IsPublishing())\n"
                    + indent + "{")
        fixed += 1
        print("修复行", i + 1)

if fixed:
    open(p, "w", encoding="utf-8", errors="surrogateescape", newline="").write("\n".join(lines))
    print("共修复", fixed, "处")
else:
    print("未匹配到损坏行")