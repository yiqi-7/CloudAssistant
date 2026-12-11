# ECloudAssistant 音视频学习规划

> **文档总入口**：[`README.md`](README.md) · **系统全景**：[`00-全景解读.md`](00-全景解读.md)
> **工程记录**：`docs/00-项目概览/03-跑通记录.md`
>
> 本文件是**活文档**。它记录"为什么这样学"，而不是"要学什么"。
> 目标：通过解剖一个真实但粗糙的项目，建立可迁移的音视频知识体系。
> 约定：每完成一项，把 `- [ ]` 改成 `- [x]`，并在该阶段末尾的「日志」里补一行结论。结论必须是一句**自己的判断**，不是抄下来的资料。

- **文档位置**：`F:\Notes\云助教\docs\LEARNING.md`
- **项目路径**：`F:\Notes\云助教`（客户端 `ECloudAssistant\` + 服务端 `ENET\`）
- **客户端定位**：Windows-only、qmake、UI + Net + Codec + Pusher(RTMP) + Puller(OpenGL)
- **服务端定位**：Linux-only、CMake、5 个可执行程序（负载均衡/登录/信令/RTMP/示例）
- **一句话**：**这是一套完整的分布式远程控制系统，也是一份写得很糙、但每个瑕疵都对应一个知识点的标本。**

---

## 0. 为什么这样学（决策与取舍）

### 0.1 对项目的基本判断

这个项目**不是范例，是标本**。它能跑，但音视频链路的代码质量经不起推敲：

- `Codec/AudioEncoder.cpp` 用 `AV_SAMPLE_FMT_FLT` 的 frame 承载 **S16** PCM（格式标签与实际数据不符）
- `Pusher/RtmpPushManager.cpp` 硬编码 2560×1440 与 80 Mbps 码率
- `Pusher/capture/GDISreenScapture.cpp` 硬编码 `video_size=2560x1440`，与屏幕实际分辨率无关
- `Pusher/RtmpPushManager.cpp` 的帧率控制把"帧率"当成"毫秒"参与睡眠计算
- `Net/BufferReader.cpp` 的 `ReadUint32BE` 等函数存在 `char` 符号扩展问题
- `Codec/H264Paraser.cpp:74` 有一处 `==` 误写成比较语句（无效表达式）
- `Codec/AV_Common.h` 用的是 `AVCodec*` + `avcodec_find_encoder`，属 FFmpeg 6.0 **已废弃 API**
- **服务端** `SigServer/SigConnection.cpp:53` 同样的 `==` 笔误（`state_ == IDLE;`）
- **服务端** `LoginServer/ORMManager.cpp` 用 `sprintf` 拼接 SQL（**注入漏洞**）
- **两端协议定义不一致**（`Key_Body` 字段顺序相反）

**学习上的正确用法**：不要模仿它的写法，而是**每次停下来追问两件事**——
1. 这一段在音视频语义上**对应什么概念**？
2. 它**哪里偏离了规范**，偏离的后果是什么？

答对这两件事，比照着抄一遍代码有价值得多。

### 0.2 方向判断：为什么先纵深，而不是先广度

用户自我定位是"后台开发体系更强，音视频更重知识体系"。对这个判断的修正如下：

> **后台的能力是"广而可组合"**：数据库、消息队列、缓存、RPC、容器化，每一项都是装好即用的**产品**。学的是"使用者的决策能力"，有官方正确答案，路径清晰。
>
> **音视频的能力是"纵深且不可组合"**：你无法"调用"一个编解码原理。少了字节，画面是绿的；时间戳算错，音画不同步。这里没有配置一下的空间，**每一层都要求理解 bit 级语义**。

结论：
- **音视频：必须一手一手啃**，按数据流走完，每站停住追问 bit
- **后台：只学"能把音视频系统撑起来"的最小集**（但完整项目让这个最小集变得很具体，见 §7）

### 0.3 本项目的"高价值区"与"低价值区"

| 区域 | 价值 | 原因 |
|---|---|---|
| `ENET/RtmpServer/`（44K） | **最高** | 手写 RTMP **服务端**：握手、chunk、AMF、一对多分发。与客户端双端对照 |
| `Pusher/rtmp/`（~1.5K 行） | **最高** | 手写 RTMP 客户端。市面上讲全的教程少 |
| `ENET/SigServer/SigConnection.cpp` | 高 | 5 状态信令状态机，后台核心能力 |
| `Codec/H264Paraser.cpp` | 高 | 手写 NALU 扫描器，一文件讲透 H.264 码流结构 |
| `Codec/AVDEMuxer.cpp` | 高 | 低延迟调优参数的活样本 |
| `Codec/H264_Decoder` / `AAC_Decoder` | 高 | 新版 `send/receive` 拉取式 API 的标准用法 |
| `Puller/Render/OpenGLRender.cpp` | 中高 | YUV420P 三平面 → 三纹理 → shader 矩阵 |
| `ENET/LoginServer/ORMManager.cpp` | 中 | MySQL 操作的反面教材（SQL 注入） |
| `ENET/LoadBanceServer/` | 中 | 负载均衡算法（最简版） |
| `Net/`（客户端，约 2k 行） | 中 | Select-Reactor 雏形，但应与 `ENET/EdoyunNet/` 对照看 |
| `UI/` | 低（对音视频） | 但对理解"控制面/数据面分离"有价值 |

### 0.4 学习方法的三条铁律

1. **先跑再读**：跑不起来的项目，连调试工具都用不上。客户端已跑通（见 `00-项目概览/03-跑通记录.md`）。
2. **先规范再代码**：读 `Pusher/rtmp/` 之前先看 RTMP 规范；读 `H264Paraser` 之前先看 NALU 结构。**先用规范建立"应该是什么样"，再用代码找"实际是什么样"**。
3. **产出导向**：每个阶段必须有可检查的产物。没有产物 = 没学会。**所有产出放进 `docs/` 对应的阶段目录**（见 §12）。

---

## 1. 环境（Phase 0：先跑起来）

> ✅ **已完成**。完整记录见 [`00-项目概览/03-跑通记录.md`](00-项目概览/03-跑通记录.md)。

### 1.1 已核实的环境事实

| 项 | 值 | 影响 |
|---|---|---|
| Qt | `E:\Qt\6.5.3\msvc2019_64`（**仅此一套**） | 必须用 **MSVC** kit |
| MSVC | `E:\Coding Tools\Visual Studio\2019\Community`，工具集 14.29.30133 | — |
| FFmpeg | `E:\Environment\ffmpeg-6.0-full_build-shared`（`avcodec-60.dll`） | FFmpeg 6.0 |
| MinGW | `C:\MinW`（GCC 8.2）**不能编 Qt6** | 勿用 |

### 1.2 构建与运行

```powershell
cmd /c F:\Notes\云助教\ECloudAssistant\build.bat   # 编译
cmd /c F:\Notes\云助教\ECloudAssistant\run.bat     # 部署 Qt/FFmpeg DLL
F:\Notes\云助教\ECloudAssistant\build\run\ECloudAssistant.exe
```

### 1.3 客户端已解决的构建问题

| # | 问题 | 修复 |
|---|---|---|
| B1 | Qt6 的 `QOpenGLWidget` 在 `openglwidgets` 模块 | `QT += openglwidgets` |
| B2 | `$(FFMPEG_HOME)` 被拼成相对路径 | 修正 `INCLUDEPATH` |
| B3 | Windows 无 `unistd.h`、`close()` 不适用 SOCKET | 条件编译 + `closesocket` |
| B4 | Qt6 移除 `setCodec/setSampleType`、`QAudioOutput` 改名 `QAudioSink` | 移植到新 API |

### 1.4 服务端现状

**服务端（`ENET`）当前无法在本机编译**：`build/` 是从 Linux（`/root/projects/ENET`）拷来的产物（`libEdoyunNet.a` + ELF），依赖 `sys/epoll.h`、`sys/sysinfo.h`、`mysqlclient`。

- 详细分析见 [`00-全景解读.md`](00-全景解读.md) §5
- **决策**：先"读而不跑"，等前 3 层理解完成后再决定是否搭 Linux（见 [`00-全景解读.md`](00-全景解读.md) §9）

---

## 2. 编码原理（Phase 1）

> 📄 **已产出的文档**：[`01-编码原理/01-编码原理总览.md`](01-编码原理/01-编码原理总览.md)
> 5 篇正文 + 25 道自测题，直接按总览的索引读。

**先不看代码。** 先把概念钉死，再回来对照本项目的实现。

### 2.1 必须搞懂的概念（按依赖顺序）

1. **色彩空间**：RGB → YUV 为什么分离亮度/色度；**YUV420P 平面布局**（Y 全分辨率，U/V 各 1/4）
2. **帧类型**：I/P/B、GOP、参考帧、**IDR 与 I 帧的区别**（IDR 会清空参考帧列表）
3. **码率控制**：CBR/VBR/ABR、QP、GOP 与码率的关系
4. **H.264 码流结构**：startcode、NALU 头 `(byte & 0x1f)`、SPS(7)/PPS(8)/IDR(5)/SEI(6)、Annex B vs AVCC
5. **AAC 结构**：ADTS vs 裸 AAC、AudioSpecificConfig 的 2 字节如何编码采样率与声道

### 2.2 对照本项目阅读

- [ ] **P1-1 色彩/纹理**：`Puller/Render/OpenGLRender.cpp` + `UI/brown/fragment.fsh`
      要能答：**为什么 U/V 纹理是宽高的 1/2？为什么用 3 张 R8 纹理？shader 里的矩阵在做什么（BT.601）**
- [ ] **P1-2 编码参数**：`Codec/VideoEncoder.cpp` 的 `Open()`
      要能答：**`gop_size=30`、`max_b_frames=0`、`rc_min/max_rate`、`tune=zerolatency`、`preset=ultrafast`、`AV_CODEC_FLAG_GLOBAL_HEADER` 各自为了什么**
- [ ] **P1-3 NALU 解析**：`Codec/H264Paraser.cpp` 全文 + `Codec/H264Encoder.cpp` 的 `Encode()`
      要能答：**`findNal` 为什么要求 `size >= 5`？为什么区分 3/4 字节 startcode？为什么关键帧要拼 SPS/PPS？** 并指出第 74 行的无效表达式
- [ ] **P1-4 采样格式**：`Codec/AudioEncoder.cpp` 的 `Encode()` 和 `Codec/Audio_Resampler.cpp`
      要能答：**plane vs packed 的内存差异；为什么这里有 bug**

### 2.3 不要用 FFmpeg 接口，手写 SPS 解析

**这是本阶段最硬的验收。** 只查 ITU-T H.264 规范，从一段 SPS 的十六进制字节里手动解析出：
profile_idc、level_idc、`pic_width_in_mbs_minus1`、`pic_height_in_map_units_minus1`、`frame_crop_*` → 算出真实分辨率。

> **产出**：`docs/01-编码原理/01-03-H264码流结构.md` 的自测部分（已合入）+ 一张手绘的 NALU/startcode 图。

**日志**：

---

## 3. FFmpeg API 抽象（Phase 2）

**工具的中枢。** FFmpeg 必须按"四层抽象"来理解，而不是按函数名背。

| 层 | 本项目文件 | 必须掌握 |
|---|---|---|
| 容器 / AVFormatContext | `Codec/AVDEMuxer.cpp` | `avformat_open_input` → `find_stream_info` → `av_read_frame` 循环；**`codecpar`（参数）与 `codecCtx`（状态）的区别** |
| 解码 / AVCodecContext | `Codec/H264_Decoder.cpp`、`AAC_Decoder.cpp` | `send_packet`/`receive_frame` **为什么必须 while 循环** |
| 格式转换 | `Codec/VideoConvert.cpp`、`Audio_Resampler.cpp` | `sws_getContext`；`swr_convert` 的**延迟补偿**（`swr_get_delay`） |
| 编码 / AVCodecContext | `Codec/VideoEncoder.cpp`、`AudioEncoder.cpp` | 参数配置 → `avcodec_open2` → `send_frame`/`receive_packet` |

### 3.1 任务

- [ ] **P2-1 读官方示例**：`doc/examples/demuxing_decoding.c` 与 `encode_video.c`，列出本项目"简化了什么、错了什么"（≥3 条）
- [ ] **P2-2 读本项目四个解码器/编码器**，对照上表逐层标注
- [ ] **P2-3 版本适配**：本项目用 `AVCodec*` + `avcodec_find_encoder(id)`，属 FFmpeg 6.0 已废弃 API
- [ ] **P2-4 转码器 demo**：读 mp4 → H264 解码 → 重采样 48k/2ch/S16 → 重新编码 → 写 mkv

> **阶段出口条件**：转码 demo 跑通，输出在 VLC 正常播放且音画同步。
> **产出物**：`docs/02-FFmpeg_API/`（正文 + `demo/` 源码 + 四层抽象对照表）。
> **日志**：

---

## 4. 传输协议（Phase 3）—— **本规划最值钱的阶段**

> ⚡ **升级**：现在有**客户端 + 服务端双端**的 RTMP 实现，可以对照读。这是学 RTMP 最好的方式。

### 4.1 双端对照读法（重要）

**不要从头读，按流程并排看每一步：**

| 步骤 | 客户端（推流器） | 服务端（接收者） |
|---|---|---|
| 握手 | `Pusher/rtmp/RtmpHandshake.cpp` `BuildC0C1` / `Parse(S0S1S2)` | `ENET/RtmpServer/RtmpHandshake.cpp` `Parse(C0C1)` / 构建 S0S1S2 |
| chunk 拆分 | `Pusher/rtmp/RtmpChunk.cpp` `CreateChunk` | `ENET/RtmpServer/RtmpChunk.cpp` `Parse` |
| AMF | `Pusher/rtmp/amf.cpp` | `ENET/RtmpServer/amf.cpp` |
| 命令流 | `Pusher/rtmp/RtmpConnection.cpp`（connect→createStream→publish） | `ENET/RtmpServer/RtmpConnection.cpp`（19K，最完整） |
| 一对多分发 | —（推流器只推一次） | `ENET/RtmpServer/RtmpSession.cpp` **新观众补发 sequence header** |

### 4.2 必须理解的点

1. **握手**：C0/C1/C2、S0/S1/S2。**本项目客户端的 C2 曾是错的**（发随机数而非回显 S1），已在 Phase 0 修复
2. **Chunk 分块**：csid 编码、fmt 0–3 头长度（11/7/3/0）、`0xffffff` 扩展时间戳、chunk size 协商
3. **AMF0**：connect / createStream / publish；`NetConnection.Connect.Success` / `NetStream.Publish.Start`
4. **FLV Tag 体与 RTMP 的关系**：`0x17 0x00 + AVCDecoderConfigurationRecord` 就是 FLV 视频 Tag body
5. **新观众接入**：推流端 `has_key_frame_` + 服务端 `RtmpSession::SendMediaData` 的补发逻辑——**同一个问题的两端**

### 4.3 任务

- [ ] **P3-1 手绘 chunk 位布局**：fmt 0/1/2/3 四种头的字段位布局各画一张图（**面试必问**）
- [ ] **P3-2 双端串读**：按 §4.1 的表逐步对照，画出握手时序图 + 命令状态图
- [ ] **P3-3 Wireshark 抓包标注**：逐包标出：握手 → connect → createStream → publish → `0x17 0x00` → `0xAF 0x00` → `0x17 0x01` → `0x27 0x01`
- [ ] **P3-4 协议横向对比表**：RTMP / WebRTC / SRT / HLS

### 4.4 协议对比（骨架，待你补全判断）

| 协议 | 典型延迟 | 传输 | 本项目是否使用 | 用于远程控制是否合适 |
|---|---|---|---|---|
| RTMP | 1–3 s | TCP | 是（推/拉） | 否：TCP 队头阻塞 + 服务端缓冲 |
| WebRTC | < 500 ms | UDP/SRTP | 否 | **是**：远程控制的正解 |
| SRT | 200 ms–1 s | UDP | 否 | 可，偏直播回传 |
| HLS | 数十秒 | HTTP | 否 | 否 |

> **产出物**：`docs/03-传输协议/`（chunk 布局图 + 抓包截图 + 双端时序图 + 协议对比表）。
> **日志**：

---

## 5. 架构与延迟（Phase 4）

- [ ] **P4-1 控制面/数据面分离**：`Net/SigConnection.cpp` + `UI/tool/defin.h` + `ENET/SigServer/SigConnection.cpp`
      信令（TCP）与媒体（RTMP）是**两条独立通道**——这正是 WebRTC SFU 的信令/媒体分离模型
- [ ] **P4-2 线程图**：`UI/center/RemoteManager.cpp` + `Pusher/RtmpPushManager.cpp` + `Puller/UI/AVPlayer.cpp`
      画出线程与锁边界（客户端推流侧 6 线程，拉流侧 7 线程）
- [ ] **P4-3 延迟拆解**：采集 → 编码 → 网络 → 服务端转发 → 网络 → 解封装 → 解码 → 渲染
      逐项对应 `AVDEMuxer.cpp` 的 `stimeout/nobuffer/low_delay/zerolatency`
- [ ] **P4-4 为什么本项目延迟是秒级**：RTMP over TCP + 服务端缓冲 + 25fps 定时器误差

> **产出物**：`docs/04-架构与延迟/` + 线程/数据流图 + 一页延迟拆解报告。
> **日志**：

---

## 6. 改造（Phase 5）—— 真正的学习

- [ ] **P5-1 分辨率自适应**：`GDISreenScapture` 的 `video_size="2560x1440"` 改为主屏实际尺寸
- [ ] **P5-2 码率自适应**：按 `宽 × 高 × fps × 系数` 估算，替换 `80000`
- [ ] **P5-3 帧率控制**：用 `steady_clock` + 下一帧截止时间
- [ ] **P5-4（进阶，可选）**：抽一层"传输抽象"接口，为对接 WebRTC 预留

> **产出物**：改动 diff + `docs/05-改造实践/`（原问题 → 现象 → 原因 → 改法 → 验证方法）。
> **日志**：

---

## 7. 后台知识：从"够用"到"有实物"（Phase 6）

> 📌 **现在有的实物支撑**（以前只有理论清单）：
> | 领域 | 项目里的实物 | 要学到 |
> |---|---|---|
> | MySQL | `ENET/LoginServer/ORMManager.cpp` | 索引、事务、**SQL 注入与参数化**、连接池（当前只有一个连接） |
> | 状态机/连接管理 | `ENET/SigServer/SigConnection.cpp` | 5 状态机、多对多房间、`ConnectionManager` 映射 |
> | 负载均衡 | `ENET/LoadBanceServer/` | 心跳、健康检查、分配算法（`CmpByValue` 最小负载） |
> | 中间件 | `ENET/RtmpServer/RtmpSession` | publisher→players 的分发、`RtmpSink` 抽象接口 |
> | 工程化 | `ENET/CMakeLists.txt` | `add_subdirectory` 多子项目、静态库链接 |
> | 跨端协议 | 两套 `define.h` | **契约即服务**：为什么需要共享 protocol 或 IDL |

- [ ] **P6-1 MySQL**：从 `ORMManager` 出发，理解"单连接无池"为什么撑不住并发
- [ ] **P6-2 信令设计**：画出状态机，回答"为什么需要 `objectes_` 和 `conn_` 两个字段"
- [ ] **P6-3 负载均衡**：读懂 `CmpByValue`，思考"用内存做权重"合理吗
- [ ] **P6-4 协议一致性**：做一张客户端/服务端协议**三方对照表**，找出所有不一致

---

## 8. 工程化（Phase 7）

- [ ] **P7-1 CMake 多子项目**：读懂 `ENET/CMakeLists.txt` 的 5 个 `add_subdirectory`
- [ ] **P7-2 跨端协议**：把两套 `define.h` 合并成一份 `protocol.h`（**实践练习**）
- [ ] **P7-3 部署**：写一份 Linux 侧服务端启动脚本（含 MySQL 建库建表）

---

## 9. 排期（按周，可随时调整）

| 阶段 | 建议时长 | 关键产出 |
|---|---|---|
| Phase 0 跑通 | ✅ 已完成 | 推拉流闭环 + 跑通记录 |
| Phase 1 编码原理 | 1 周 | 手算 SPS 得出分辨率 + 5 篇文档自测 |
| Phase 2 FFmpeg | 1 周 | 转码器 demo |
| Phase 3 传输协议 | 1–2 周 | chunk 布局图 + **双端时序图** + 抓包标注 |
| Phase 4 架构延迟 | 1 周 | 延迟拆解报告 |
| Phase 5 改造 | 2–3 周 | 三处改造 + diff 讲稿 |
| Phase 6 后台 | 穿插 | 协议对照表 + 状态机图 |
| Phase 7 工程化 | 穿插 | CMake 理解 + 协议合并练习 |

**总计约 8–10 周**（业余时间）。

---

## 10. 验收方式（不靠"读完了"判断）

| 阶段 | 验收问题 |
|---|---|
| Phase 1 | 给你一段 SPS 十六进制，手算分辨率 |
| Phase 2 | `demux` 读到的 `codecpar` 和 `codecCtx` 分别是什么？为什么解码器要 `open2` 之后才知道真实宽高？ |
| Phase 3 | 为什么 RTMP 要在 `createStream` 之后、`publish` 之前协商 chunk size？**新观众接入时，服务端为什么要补发 sequence header？** |
| Phase 4 | 本项目端到端延迟大概多少？哪一段可优化，哪一段是协议决定的？ |
| Phase 5 | 你改的三处，每一处改前会有什么现象？ |
| Phase 6 | 为什么 `objectes_` 和 `conn_` 要分开存？ |

---

## 11. 工具清单

| 工具 | 用途 | 何时用 |
|---|---|---|
| `ffplay` / `ffprobe` | 验证码流、查看参数 | Phase 1 起 |
| `ffmpeg` CLI | 生成测试 mp4、抓 H264 裸流 | Phase 1/2 |
| Wireshark | RTMP 抓包标注 | Phase 3（核心） |
| SRS / nginx-rtmp | 本机流服务器（若暂无 Linux） | Phase 3 |
| 十六进制编辑器（HxD） | 看 SPS/PPS、FLV Tag | Phase 1/3 |
| Qt Creator 调试器 | 断点看 `avcodec_receive_frame` 返回 | Phase 2 |
| `docs/` | 存放所有产出 | 全程 |

---

## 12. 产出目录约定

**所有文档与产出统一放在 `docs/` 下**（`ECloudAssistant/docs/` 已删除）：

```
docs/
├── README.md                 ← 总入口
├── 00-全景解读.md             ← 系统全景
├── LEARNING.md               ← 本文件
├── 00-项目概览/
│   ├── README.md
│   ├── 01-架构与模块划分.md
│   ├── 02-核心数据流.md
│   └── 03-跑通记录.md         ← 原 RUNNING.md
├── 01-编码原理/               ← Phase 1
├── 02-FFmpeg_API/            ← Phase 2
├── 03-传输协议/               ← Phase 3
├── 04-架构与延迟/             ← Phase 4
├── 05-改造实践/               ← Phase 5
├── 06-后台基础/               ← Phase 6
└── 07-工程化/                 ← Phase 7
```

---

## 13. 风险与调整

1. **服务端跑不起来**：`ENET` 只能在 Linux 构建。**降级方案**：先"读而不跑"，前 3 层（协议契约、状态机、RTMP 双端）读代码即可完成，**理解不会打折**。
2. **卡在 Exp-Golomb**：不要求精确解析所有 SPS 字段，能算出宽高与 profile 即可。
3. **代码读不懂**：允许跳过 `Net/` 内部实现，只保留接口理解，精力集中在 `Codec/`、`Pusher/rtmp/`、`ENET/RtmpServer/`。
4. **时间不够**：Phase 5 是"锦上添花"，Phase 1/3 是必需。**Phase 1 的 SPS 手算 + Phase 3 的抓包标注是硬指标**。

**调整原则**：只增删阶段内容，不动"先跑再读、先规范再代码、产出导向"三条铁律。任何一次调整，在 §14 追加一行。

---

## 14. 决策日志（改了就在这里记一行）

> 格式：`日期 | 改了什么 | 为什么`

- 2026-12-11 | 初版建立 | 用户要求"先写规划文档，后面随时改变"；核实 Qt 6.5.3 MSVC、FFmpeg 6.0 shared 环境
- 2026-12-11 | Phase 0 完成 | 客户端编译 0 error、GUI 正常、推流 PASS、拉流画面已渲染。详见 `00-项目概览/03-跑通记录.md`
- 2026-12-11 | Phase 0 验证方式调整 | 本机无 VLC/Docker/WSL/SRS，改用自写严格校验 RTMP 服务器 + 画面截图双证据
- 2026-12-11 | 项目升级为完整系统 | 发现 `F:\Notes\云助教` 包含客户端 + 服务端（ENET）。Phase 3 升级为**双端对照**；新增 Phase 6（后台）、Phase 7（工程化）
- 2026-12-11 | 文档目录统一 | `ECloudAssistant/docs/` 已删除，**所有文档收敛到 `F:\Notes\云助教\docs\`**
- （待续）