# -*- coding: utf-8 -*-
"""给已修复的代码位置统一打上 [FIX-xx] 标记，便于后续 grep 追溯。"""
import io
import os
import sys

ROOT = r"F:\Notes\云助教\ECloudAssistant"

# (相对路径, 旧片段, 新片段, 标记说明)
EDITS = [
    # ---- FIX-C09 / C10 协议结构体 ----
    ("UI/tool/defin.h",
     "    // ⚠️ 字段顺序必须与服务端 ENET/SigServer/define.h 的 Key_body 保持一致：",
     "    // [FIX-C09] 字段顺序必须与服务端 ENET/SigServer/define.h 的 Key_body 保持一致：",
     "C09"),
    ("UI/tool/defin.h",
     "    // ⚠️ 服务端 ENET/SigServer/define.h 用的是 uint8_t，",
     "    // [FIX-C10] 服务端 ENET/SigServer/define.h 用的是 uint8_t，",
     "C10"),

    # ---- FIX-C11 滚轮 ----
    ("Puller/UI/AVPlayer.cpp",
     "        // 滚轮方向：上滚 = 1，下滚 = 0（uint8_t，与服务端一致）",
     "        // [FIX-C11] 原代码用了 Qt6 已移除的 QWheelEvent::Wheel\n        // 滚轮方向：上滚 = 1，下滚 = 0（uint8_t，与服务端一致）",
     "C11"),

    # ---- FIX-C12 按键释放 ----
    ("Puller/UI/AVPlayer.cpp",
     "        body.type = MouseKeyType::RELEASE;   // 修复：原代码这里误写成了 body.key",
     "        body.type = MouseKeyType::RELEASE;   // [FIX-C12] 原代码误写成 body.key = RELEASE",
     "C12"),

    # ---- FIX-C13 S_OK 被 HRESULT 遮蔽 ----
    ("Net/SigConnection.cpp",
     "    if(reply->result == S_OK_)",
     "    if(reply->result == S_OK_)   // [FIX-C13] 原为 S_OK，会被 Windows 的 HRESULT S_OK(0L) 遮蔽",
     "C13"),
    ("Net/SigConnection.cpp",
     "        if(playStream->result == S_OK_)",
     "        if(playStream->result == S_OK_)   // [FIX-C13] 同上",
     "C13"),

    # ---- FIX-C14 connected 误发 Login_Info ----
    ("UI/center/LoginWgt.cpp",
     "        // ⚠️ 只有\"连接负载均衡\"阶段才发 Login_Info。",
     "        // [FIX-C14] 只有\"连接负载均衡\"阶段才发 Login_Info。",
     "C14"),

    # ---- FIX-C15 is_login_ 置位顺序 ----
    ("UI/center/LoginWgt.cpp",
     "    // ⚠️ 必须在 connectToHost 之前置位：waitForConnected 期间会触发 connected 信号，",
     "    // [FIX-C15] 必须在 connectToHost 之前置位：waitForConnected 期间会触发 connected 信号，",
     "C15"),

    # ---- FIX-C16 粘包 ----
    ("UI/center/LoginWgt.cpp",
     "    // 一包可能含多个协议包（负载均衡应答 + 登录服务器应答粘包），循环处理",
     "    // [FIX-C16] 一包可能含多个协议包（负载均衡应答 + 登录服务器应答粘包），循环处理",
     "C16"),

    # ---- FIX-C17 冗余 AutoLogin ----
    ("UI/center/MainWgt.cpp",
     "    // 说明：登录流程本身已完全自动化",
     "    // [FIX-C17] 说明：登录流程本身已完全自动化",
     "C17"),

    # ---- FIX-C18 识别码 ----
    ("UI/center/RemoteWgt.cpp",
     "    // 本机识别码：来自 --id 参数（单机双开）或默认值",
     "    // [FIX-C18] 本机识别码：来自 --id 参数（单机双开）或默认值（原为硬编码 \"345\"）",
     "C18"),

    # ---- FIX-C19 流名冲突 ----
    ("Net/SigConnection.cpp",
     "        // 准备一个流地址。",
     "        // [FIX-C19] 流名原为进程内自增序号，双开时会撞流，改为「识别码_序号」",
     "C19"),

    # ---- FIX-C20 分辨率 ----
    ("Pusher/capture/GDISreenScapture.cpp",
     "    // 修复：原代码硬编码 video_size=\"2560x1440\"，",
     "    // [FIX-C20] 原代码硬编码 video_size=\"2560x1440\"，",
     "C20"),

    # ---- FIX-C21 帧大小 ----
    ("Pusher/capture/GDISreenScapture.cpp",
     "        // 修复：原代码用 av_frame->pkt_size（原始视频帧可能为 0 或不是 4 字节/像素），",
     "        // [FIX-C21] 原代码用 av_frame->pkt_size（原始视频帧可能为 0 或不是 4 字节/像素），",
     "C21"),

    # ---- FIX-C22 码率 ----
    ("Pusher/RtmpPushManager.cpp",
     "    // 修复：原代码硬编码 2560x1440 / 80000kbps，",
     "    // [FIX-C22] 原代码硬编码 2560x1440 / 80000kbps，",
     "C22"),

    # ---- FIX-C23 chunk size ----
    ("Pusher/RtmpPushManager.cpp",
     "    // 【修复】不再在握手前把 chunk size 改成 60000。",
     "    // [FIX-C23] 不再在握手前把 chunk size 改成 60000。",
     "C23"),

    # ---- FIX-C24 日志 ----
    ("main.cpp",
     "// 把 qDebug/qInfo 输出重定向到文件，便于排查（GUI 程序没有控制台）",
     "// [FIX-C24] 把 qDebug/qInfo 输出重定向到文件，便于排查（GUI 程序没有控制台）",
     "C24"),

    # ---- FIX-C25 屏幕采集尺寸覆盖 ----
    ("Pusher/capture/GDISreenScapture.cpp",
     "    // 修复：用实际解码帧尺寸覆盖（gdigrab 可能因为 DPI 或对齐返回不同尺寸）",
     "    // [FIX-C20] 用实际解码帧尺寸覆盖（gdigrab 可能因为 DPI 或对齐返回不同尺寸）",
     "C20"),
]

ok = 0
miss = []
for rel, old, new, tag in EDITS:
    path = os.path.join(ROOT, rel.replace("/", os.sep))
    if not os.path.exists(path):
        miss.append((rel, "文件不存在"))
        continue
    with io.open(path, "r", encoding="utf-8", errors="surrogateescape") as f:
        s = f.read()
    if new in s:
        ok += 1
        continue
    if old not in s:
        miss.append((rel, "片段未找到: " + old.strip()[:50]))
        continue
    s = s.replace(old, new, 1)
    with io.open(path, "w", encoding="utf-8", errors="surrogateescape") as f:
        f.write(s)
    ok += 1
    print("  [OK] %-14s %s" % (tag, rel))

print("\n成功 %d / %d" % (ok, len(EDITS)))
if miss:
    print("未处理：")
    for m in miss:
        print("  -", m[0], "|", m[1])