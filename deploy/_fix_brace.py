# -*- coding: utf-8 -*-
import io
p = r"F:\Notes\云助教\ECloudAssistant\Pusher\rtmp\RtmpPublisher.cpp"
raw = open(p, "rb").read()
s = raw.decode("utf-8", errors="surrogateescape")
old = "    if(!rtmp_conn_->IsPublishing())\n    {\n    {\n        return 0;\n    }"
new = "    if(!rtmp_conn_->IsPublishing())\n    {\n        return 0;\n    }"
if old in s:
    s = s.replace(old, new, 1)
    open(p, "w", encoding="utf-8", errors="surrogateescape", newline="").write(s)
    print("已去掉重复大括号")
else:
    print("未匹配")