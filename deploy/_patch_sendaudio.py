# -*- coding: utf-8 -*-
"""给客户端 SendAudioData 加诊断，确认音频消息是否真的被组装发送。"""
import io

p = r"F:\Notes\云助教\ECloudAssistant\Pusher\rtmp\RtmpConnection.cpp"
raw = open(p, "rb").read()
s = raw.decode("utf-8", errors="surrogateescape")

if "DIAG-SA" in s:
    print("已存在")
    raise SystemExit(0)

old = ("bool RtmpConnection::SendAudioData(uint64_t timestamp, "
       "std::shared_ptr<char> playload, uint32_t playload_size)\n{")

new = old + """
    {
        static long sc = 0; ++sc;
        if(sc <= 3 || sc % 500 == 0)
        {
            qInfo() << "[DIAG-SA] calls=" << sc
                    << " size=" << playload_size
                    << " stream_id=" << stream_id_
                    << " maxChunk=" << max_chunk_size_
                    << " b0=" << (int)(unsigned char)playload.get()[0]
                    << " b1=" << (int)(unsigned char)playload.get()[1];
        }
    }"""

if old in s:
    s = s.replace(old, new, 1)
    open(p, "w", encoding="utf-8", errors="surrogateescape", newline="").write(s)
    print("inserted")
else:
    print("anchor not found")