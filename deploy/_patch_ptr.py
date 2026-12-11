# -*- coding: utf-8 -*-
"""在 PushVideoFrame / PushAudioFrame 入口打印对象指针与连接状态。"""
import io

p = r"F:\Notes\云助教\ECloudAssistant\Pusher\rtmp\RtmpPublisher.cpp"
raw = open(p, "rb").read()
s = raw.decode("utf-8", errors="surrogateescape")

if "DIAG-PTR" in s:
    print("已存在")
    raise SystemExit(0)

TEMPLATE = """
    {
        static long c = 0; ++c;
        if(c <= 2 || c % 400 == 0)
        {
            qInfo() << "[DIAG-PTR] TAG this=" << (void*)this
                    << " conn=" << (void*)rtmp_conn_.get()
                    << " closed=" << (rtmp_conn_ ? rtmp_conn_->IsClosed() : true)
                    << " publishing=" << (rtmp_conn_ ? rtmp_conn_->IsPublishing() : false);
        }
    }
"""

targets = [
    ("int RtmpPublisher::PushVideoFrame(uint8_t *data, uint32_t size)\n{", "VIDEO"),
    ("int RtmpPublisher::PushAudioFrame(uint8_t *data, uint32_t size)\n{", "AUDIO"),
]

for anchor, tag in targets:
    if anchor in s:
        s = s.replace(anchor, anchor + TEMPLATE.replace("TAG", tag), 1)
        print("inserted", tag)
    else:
        print("anchor not found", tag)

open(p, "w", encoding="utf-8", errors="surrogateescape", newline="").write(s)