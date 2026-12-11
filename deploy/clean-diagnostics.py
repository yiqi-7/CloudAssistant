# -*- coding: utf-8 -*-
"""清理本轮排查时加入的临时诊断日志，保留所有 [FIX-xx] 修复注释与有价值的错误日志。"""
import io, os, re, sys

ROOT = r"F:\Notes\云助教\ECloudAssistant"


def rw(path, fn):
    with io.open(path, "r", encoding="utf-8", errors="surrogateescape") as f:
        s = f.read()
    out = fn(s)
    if out != s:
        with io.open(path, "w", encoding="utf-8", newline="", errors="surrogateescape") as f:
            f.write(out)
        print("  [OK]", os.path.relpath(path, ROOT))
    else:
        print("  [SKIP]", os.path.relpath(path, ROOT))


# ---------- 1) H264_Decoder.cpp：把调试用的 if(int _sr=...) + if(false) 还原为正常错误处理 ----------
def fix_decoder(s):
    old = """        if(int _sr = avcodec_send_packet(codecCtx_,pkt.get()))
        {
            qCritical() << "[DIAG-DEC] send_packet failed ret=" << _sr << " size=" << pkt->size;
            break;
        }
        if(false)
        {
            //如果是不为0，erro
            break;
        }
"""
    new = """        // [FIX-C42] 喂包失败不再静默 break，打印错误码便于排查
        if(int _sr = avcodec_send_packet(codecCtx_,pkt.get()))
        {
            qCritical() << "[H264] avcodec_send_packet failed, ret=" << _sr
                        << " size=" << pkt->size;
            break;
        }
"""
    return s.replace(old, new, 1)


# ---------- 2) AVPlayer.cpp：移除每 30 帧一次的渲染计数诊断 ----------
def fix_player(s):
    old = """        // [诊断] 统计真正送到渲染器的视频帧数（用于验证端到端画面链路）
        if(frame)
        {
            static std::atomic<long> rendered{0};
            long n = ++rendered;
            if(n <= 3 || n % 30 == 0)
            {
                qInfo() << "[Render] 已渲染视频帧 =" << n
                        << " 尺寸 =" << frame->width << "x" << frame->height
                        << " 格式 =" << frame->format;
            }
        }
"""
    return s.replace(old, "", 1)


# ---------- 3) RtmpPublisher.cpp：移除 [DIAG] 诊断，保留一条序列头发送日志 ----------
def fix_publisher(s):
    # 入口诊断（多行）
    s = re.sub(r'[ \t]*qInfo\(\)[^;]*\[DIAG\] SetMediaInfo[^;]*;\n', "", s)
    # 序列头长度诊断（单行，形如 ...qInfo() << "[DIAG] avc_sequence_header_size=..."; ）
    s = re.sub(r'[ \t]*qInfo\(\)[^;]*\[DIAG\] avc_sequence_header_size=[^;]*;\n', "", s)
    # 发送序列头：改成正式日志
    s = s.replace(
        'qInfo() << "[DIAG] send AVC sequence header, size=" << avc_sequence_header_size_;',
        'qInfo() << "[RtmpPublisher] AVC sequence header sent, size=" << avc_sequence_header_size_;')
    return s


# ---------- 4) RtmpPushManager.cpp ----------
def fix_pushmanager(s):
    # extradata 十六进制诊断（多行）
    s = re.sub(r'[ \t]*qInfo\(\)[^;]*\[DIAG\] extradataSize=[^;]*;\n', "", s)
    # scan done 诊断
    s = re.sub(r'[ \t]*qInfo\(\)[^;]*\[DIAG\] scan done[^;]*;\n', "", s)
    # AVCC 解析诊断
    s = re.sub(r'[ \t]*qInfo\(\)[^;]*\[DIAG\] AVCC extradata parsed[^;]*;\n', "", s)
    return s


# ---------- 5) AVDEMuxer.cpp ----------
def fix_demuxer(s):
    # 每包打印（多行）
    s = re.sub(r'[ \t]*// \[诊断\][^\n]*\n[ \t]*if\(pktCount <= 5 \|\| pktCount % 60 == 0\)\n[ \t]*\{\n(?:.*?\n)*?[ \t]*\}\n', "", s)
    # 打开流提示（保留，改为简短）
    s = s.replace('qInfo() << "[Demux] 打开流:" << QString::fromStdString(path);',
                  'qInfo() << "[Demux] 打开流:" << QString::fromStdString(path);')
    # open 成功 / 视频流 / 音频流 / 解码器成功：保留（低频且有价值）
    return s


rw(os.path.join(ROOT, "Codec", "H264_Decoder.cpp"), fix_decoder)
rw(os.path.join(ROOT, "Puller", "UI", "AVPlayer.cpp"), fix_player)
rw(os.path.join(ROOT, "Pusher", "rtmp", "RtmpPublisher.cpp"), fix_publisher)
rw(os.path.join(ROOT, "Pusher", "RtmpPushManager.cpp"), fix_pushmanager)
rw(os.path.join(ROOT, "Codec", "AVDEMuxer.cpp"), fix_demuxer)

print("\n=== 残留检查 ===")
for dirpath, dirnames, filenames in os.walk(ROOT):
    if "build" in dirpath.split(os.sep):
        continue
    for fn in filenames:
        if not fn.endswith((".cpp", ".h")):
            continue
        p = os.path.join(dirpath, fn)
        with io.open(p, "r", encoding="utf-8", errors="surrogateescape") as f:
            for i, line in enumerate(f, 1):
                if "[DIAG" in line or "[诊断]" in line or "[Render]" in line or "[Demux] 读到包" in line:
                    print("  %s:%d: %s" % (os.path.relpath(p, ROOT), i, line.strip()))