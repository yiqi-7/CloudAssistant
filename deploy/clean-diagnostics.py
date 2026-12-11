# -*- coding: utf-8 -*-
"""清理本轮排查时加的临时诊断日志，保留所有 [FIX-xx] 修复注释。"""
import io, os, re

ROOT = r"F:\Notes\云助教\ECloudAssistant"

def strip_file(rel, patterns):
    path = os.path.join(ROOT, rel.replace("/", os.sep))
    if not os.path.exists(path):
        print("  [MISS]", rel); return
    with io.open(path, "r", encoding="utf-8", errors="surrogateescape") as f:
        s = f.read()
    orig = s
    for p in patterns:
        s = re.sub(p, "", s, flags=re.S)
    if s != orig:
        with io.open(path, "w", encoding="utf-8", errors="surrogateescape") as f:
            f.write(s)
        print("  [OK]", rel)
    else:
        print("  [SKIP]", rel)

# 1) TcpConnection.cpp: 三段诊断
strip_file("Net/TcpConnection.cpp", [
    # Send 里的诊断
    r'\n\s*// \[诊断\] 确认 Send 被调用\n\s*\{\n\s*static int snd_n = 0;\n(?:.*?\n)*?\s*\}\n',
    # HandleWrite 里的诊断
    r'\n\s*// \[诊断\] 确认实际写给 socket 的字节数\n\s*\{\n\s*static int wr_n = 0;\n(?:.*?\n)*?\s*\}\n',
    # HandleRead 里的诊断（保留 FIX-C25 的 ret==0 分支）
    r'\n\s*// \[诊断\] 确认 recv 是否还在被调用、返回值是多少\n\s*\{\n\s*static int hr_n = 0;\n(?:.*?\n)*?\s*\}\n',
])

# 2) SelectTaskScheduler.cpp: [SELECT] 诊断 + 头文件成员
strip_file("Net/SelectTaskScheduler.cpp", [
    r'\n\s*// \[诊断\] 只在 socket 集合变化时打印，确认 RTMP 连接是否还在被监听\n\s*\{\n(?:.*?\n)*?\s*\}\n(?=\s*if\(ret < 0\))',
])
strip_file("Net/SelectTaskScheduler.h", [
    r'\n\s*QString last_sig_;[^\n]*',
])

# 3) 客户端 RtmpConnection.cpp: [RTMP-RX] 诊断
strip_file("Pusher/rtmp/RtmpConnection.cpp", [
    r'\n\s*// \[诊断\] 确认握手后是否还有数据到达 / OnRead 是否被调用\n\s*static int onread_n = 0;\n(?:.*?\n)*?\s*\}\n(?=\s*if\(handshake_',
    r'\n\s*// \[诊断\] 打印收到的每条 RTMP 消息，确认服务端应答是否到达/能否解析\n(?:.*?\n)*?\s*<< state_;\n',
    r'\n\s*// \[诊断\] 打印 AMF 解析出的数值与当前状态\n(?:.*?\n)*?\s*<< QString::fromStdString\(amf_decoder_->getString\(\)\);\n',
    r'\n\s*qWarning\(\) << "\[RTMP-RX\] Parse 返回" << ret << "，关闭连接";',
])

print("\n清理完成。保留的诊断（有用且低频）：")
print("  RtmpPublisher.cpp: 连接地址/对端/失败原因")
print("  RtmpPushManager.cpp: 采集尺寸/编码参数/推流计数（每 30 帧一条）")