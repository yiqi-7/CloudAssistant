# 云助教 · CloudAssistant

一个从零手写的**直播推拉流**系统：主端采集屏幕与系统声音，H.264/AAC 编码后经自研 RTMP 协议推流，服务端负责登录、信令与媒体一对多中转，观看端拉流解码后渲染画面并播放声音。在此之上还实现了键盘、鼠标事件的远程注入，因此也具备远程协助能力。

项目不使用现成的流媒体框架，RTMP 协议、信令协议、网络库均为自行实现，适合作为**音视频 + 后台开发**的学习样本。

---

## 目录

- [功能特性](#功能特性)
- [系统架构](#系统架构)
- [技术栈](#技术栈)
- [目录结构](#目录结构)
- [协议设计](#协议设计)
- [快速开始](#快速开始)
- [当前状态](#当前状态)
- [已知问题](#已知问题)
- [文档](#文档)
- [排障工具](#排障工具)
- [开发约定](#开发约定)

---

## 功能特性

| 模块 | 说明 |
|---|---|
| 屏幕采集 | Windows GDI 采集，自动适配主屏分辨率与 DPI |
| 视频编码 | FFmpeg / libx264，H.264，码率按分辨率自适应 |
| 音频采集 | WASAPI 环回采集（采集系统声音），float32 → AAC |
| 推流 | 手写 RTMP 客户端，支持 connect / createStream / publish |
| 拉流 | FFmpeg 解封装 + H.264/AAC 解码 + OpenGL 渲染 |
| 远程控制 | 键盘、鼠标、滚轮事件通过信令通道回传并注入 |
| 账号体系 | 登录鉴权、在线状态、设备识别码 |
| 负载均衡 | 客户端先连负载均衡服务，再被分配到登录服务 |
| 媒体中转 | 自研 RTMP 服务，支持一路推流多路拉流 |

---

## 系统架构

```
┌──────────────────────────── 客户端 (Windows) ────────────────────────────┐
│                                                                          │
│  ┌────────────┐   ┌───────────┐   ┌──────────────┐   ┌───────────────┐   │
│  │ 屏幕/音频  │──▶│ H.264/AAC │──▶│ RTMP 推流器  │──▶│               │   │
│  │   采集     │   │   编码    │   │  (手写协议)  │   │               │   │
│  └────────────┘   └───────────┘   └──────────────┘   │               │   │
│                                                       │   RtmpServer  │   │
│  ┌────────────┐   ┌───────────┐   ┌──────────────┐   │    :1935      │   │
│  │ OpenGL     │◀──│  H.264    │◀──│ RTMP 拉流    │◀──│               │   │
│  │  渲染      │   │   解码    │   │  (FFmpeg)    │   │               │   │
│  └────────────┘   └───────────┘   └──────────────┘   └───────────────┘   │
│                                                                          │
│  ┌────────────────────────────────────────────────────────────────────┐  │
│  │  信令通道 (TCP :6540)  — 登录/建房/建流/键鼠事件                    │  │
│  └────────────────────────────────────────────────────────────────────┘  │
└──────────────────────────────────────────────────────────────────────────┘
                                   │
┌──────────────────────────── 服务端 (Linux) ──────────────────────────────┐
│                                                                          │
│  ┌──────────────────┐   ┌──────────────┐   ┌──────────────┐             │
│  │ LoadBanceServer  │──▶│  LoginServer │   │  SigServer   │             │
│  │      :8524       │   │    :9868     │   │    :6540     │             │
│  │    (负载均衡)     │   │  (MySQL 鉴权)│   │  (信令/控制) │             │
│  └──────────────────┘   └──────────────┘   └──────────────┘             │
│                                                                          │
│  ┌──────────────────────────────────────────────────────────────────┐   │
│  │  EdoyunNet — 基于 epoll 的网络库（事件循环 / Channel / Buffer）    │   │
│  └──────────────────────────────────────────────────────────────────┘   │
└──────────────────────────────────────────────────────────────────────────┘
```

**控制面与数据面分离**：登录、建房、协商走 TCP 信令通道；音视频走 RTMP 数据通道。
这样信令可以做可靠重传与状态同步，媒体则可以独立选择传输策略。

---

## 技术栈

### 客户端

| 项 | 版本 / 说明 |
|---|---|
| 语言 | C++17 |
| GUI | Qt 6.5.3（Core / Gui / Widgets / Network / Multimedia / OpenGLWidgets） |
| 编译器 | MSVC 2019 x64 |
| 构建 | qmake（`.pro`） |
| 音视频 | FFmpeg 6.0（avcodec-60 / avformat / swscale / swresample / avutil） |
| 渲染 | QOpenGLWidget |
| 平台 | Windows 10/11 |

### 服务端

| 项 | 版本 / 说明 |
|---|---|
| 语言 | C++11 |
| 编译器 | GCC 13.3 |
| 构建 | CMake 3.28 + Make |
| 网络 | epoll + 自研事件循环（`EdoyunNet`） |
| 数据库 | MySQL 8.0 |
| 平台 | Linux（Ubuntu 24.04 验证） |

---

## 目录结构

```
云助教/
├── ECloudAssistant/           # 客户端
│   ├── UI/                    # 界面：登录页、主窗口、远程控制页
│   │   ├── center/            # LoginWgt / MainWgt / RemoteWgt
│   │   └── tool/              # ClientConfig（连接参数）、协议结构体
│   ├── Net/                   # 网络：TcpConnection / TcpClient / 事件调度
│   ├── Codec/                 # 编解码：H264Encoder / H264_Decoder / AAC / 解封装
│   ├── Pusher/                # 推流：屏幕采集、音频采集、RTMP 客户端
│   │   ├── capture/           # GDI 屏幕采集、WASAPI 音频采集
│   │   └── rtmp/              # RTMP 协议实现（握手/chunk/AMF）
│   └── Puller/                # 拉流：解封装、解码、OpenGL 渲染、音频播放
│
├── ENET/                      # 服务端
│   ├── EdoyunNet/             # 网络库：事件循环、Channel、Buffer、定时器
│   ├── LoadBanceServer/       # 负载均衡服务
│   ├── LoginServer/           # 登录服务（MySQL）
│   ├── SigServer/             # 信令服务
│   ├── RtmpServer/            # RTMP 媒体中转服务
│   └── TCPServer/             # TCP 服务基类
│
├── deploy/                    # 部署与排障工具（详见下文）
└── docs/                      # 学习与部署文档
```

---

## 协议设计

### 信令协议

所有信令结构体遵循统一约定：

```cpp
#pragma pack(1)
struct packet_head
{
    uint16_t len;   // 整包长度（含头）
    uint16_t cmd;   // 命令字
};

struct SomeBody : public packet_head
{
    // 业务字段
};
```

- 收到数据后**必须按 `len` 循环拆包**（一个 TCP 报文可能含多个协议包）
- `cmd` 决定分发到哪个处理函数
- 键鼠事件结构体对字段顺序、符号类型敏感，两端必须严格一致

### RTMP 媒体

按 RTMP 1.0 规范手写实现，关键流程：

```
C0/C1  ──▶
       ◀── S0/S1/S2
C2（必须回显 S1）
       ──▶ SetChunkSize / connect
       ◀── _result
       ──▶ createStream
       ◀── _result（stream_id）
       ──▶ publish
       ◀── NetStream.Publish.Start
       ──▶ 音视频帧（FLV tag）
```

**几个容易踩的坑**（本项目都实际踩过，详见缺陷总账）：

1. **C2 必须回显 S1**，不能重新随机生成
2. **SET_CHUNK_SIZE 要先用旧 chunk size 发送，之后再切换**
3. **FLV 视频 tag 内必须是 AVCC 格式**（4 字节长度前缀），
   而编码器输出的是 Annex-B（`00 00 00 01` 起始码），**必须转换**
4. **AAC 序列头必须走音频消息（type 8）**，不能混进视频消息（type 9）
5. **必须等 `NetStream.Publish.Start` 之后才能推帧**，否则会把对端解析冲乱

---

## 快速开始

### 1. 客户端

**环境要求**

- Windows 10/11 x64
- Qt 6.5.3 MSVC2019_64
- FFmpeg 6.0 shared（需含开发头文件与 .lib）

**配置**

编辑 `ECloudAssistant/UI/tool/ClientConfig.h`：

```cpp
inline QString serverHost()      { return "你的服务器IP"; }
inline quint16 loadBalancePort() { return 8524; }
inline quint16 loginPort()       { return 9868; }
inline quint16 sigPort()         { return 6540; }
inline quint16 rtmpPort()        { return 1935; }
```

**编译与运行**

```bat
cd ECloudAssistant
build.bat          :: 编译
run.bat            :: 运行默认实例

:: 单机双开（两个识别码）
ECloudAssistant.exe --id 111
ECloudAssistant.exe --id 222 --remote 111
```

日志输出到 `build/run/client_<识别码>.log`。

### 2. 服务端

**环境要求**

- Linux（Ubuntu 24.04 验证）
- GCC 13+ / CMake 3.28+
- MySQL 8.0

**部署**

```bash
# 一键部署脚本见 deploy/ 目录
bash deploy/env.sh        # 安装依赖
bash deploy/deploy.sh     # 编译并安装
bash deploy/init-db.sh    # 初始化数据库
```

**服务与端口**

| 服务 | 端口 | systemd unit |
|---|---|---|
| LoadBanceServer | 8524 | `yzj-loadbance` |
| LoginServer | 9868 | `yzj-login` |
| SigServer | 6540 | `yzj-sig` |
| RtmpServer | 1935 | `yzj-rtmp` |

```bash
systemctl status yzj-loadbance yzj-login yzj-sig yzj-rtmp
```

---

## 当前状态

### ✅ 已验证跑通

整条视频链路已在真实环境（客户端 Windows + 服务端 Ubuntu 云主机）完整跑通：

```
采集 1920x1080 → H.264 编码 → RTMP 推流 → RtmpSvr 中转 → RTMP 拉流
→ 解封装 → H.264 解码 → OpenGL 渲染
```

**验证证据**

服务端：

```
[Event]publish.start,stream_path/live/111_2
[Event]Play.start,stream_path/live/111_2
```

客户端拉流端：

```
[Demux] 视频流 index= 0  codec= 27  1920 x 1080  extradata= 39
[Demux] H264 解码器打开成功
[Render] 已渲染视频帧 = 90  尺寸 = 1920 x 1080
```

客户端推流端：

```
[EncodeVideo] cap= 1200  enc= 1200  size= 3229  pushOk= 1200  pushFail= 0
```

即 **30 fps 稳定推流、零失败，拉流端连续渲染 90 帧 1920×1080 画面**。

### 🚧 进行中

- **音频链路**：已修复 WASAPI 格式误改（float32 被当成 int16）、
  FLT→S16 转换缺失、AAC 序列头走错通道、序列头长度被历史编码事故清零等问题，
  推流端现已能正确发送 `AAC sequence header, size= 7`；
  **拉流端音频轨道的端到端验证尚未完成**。

---

## 已知问题

| 编号 | 问题 | 影响 | 优先级 |
|---|---|---|---|
| BUG-02 | 音频端到端未验证 | 目前只有画面 | 高 |
| BUG-03 | 服务端 `ORMManager` 用 `sprintf` 拼接用户输入 | **SQL 注入** | **上线前必须修** |
| BUG-04 | 数据库密码明文存储、弱口令 | **安全风险** | **上线前必须修** |
| BUG-05 | `PullerWgt` 重复设置布局 | 仅告警 | 低 |

完整缺陷清单（含根因、证据、修法）见
[docs/08-部署/03-缺陷修复总账.md](docs/08-部署/03-缺陷修复总账.md)。

---

## 文档

| 文档 | 内容 |
|---|---|
| [docs/README.md](docs/README.md) | 文档中心，阅读路径 |
| [docs/00-全景解读.md](docs/00-全景解读.md) | 项目全景与设计思路 |
| [docs/LEARNING.md](docs/LEARNING.md) | 学习路线 |
| [docs/01-编码原理/](docs/01-编码原理/) | 色彩空间、YUV、帧类型、GOP、H.264 码流、OpenGL 渲染、音频采样 |
| [docs/08-部署/01-ENET服务端部署记录.md](docs/08-部署/01-ENET服务端部署记录.md) | 服务端部署全过程 |
| [docs/08-部署/02-客户端对接改造记录.md](docs/08-部署/02-客户端对接改造记录.md) | 客户端对接改造 |
| [docs/08-部署/03-缺陷修复总账.md](docs/08-部署/03-缺陷修复总账.md) | **全部缺陷的根因分析与修法** |
| [docs/08-部署/04-端到端跑通记录.md](docs/08-部署/04-端到端跑通记录.md) | 端到端跑通与排查过程 |

---

## 排障工具

`deploy/` 目录下附带一批本次排查过程中沉淀的验证工具，**它们是把「黑盒故障」变成「可定位问题」的关键**：

| 工具 | 用途 |
|---|---|
| `rtmp-publish-ref.py` | 参考 RTMP **推流**实现，用于证明服务端是否正常 |
| `rtmp-play-ref.py` | 参考 RTMP **播放**实现，逐条打印收到的消息 |
| `rtmp-dump-server.py` | 伪装 RTMP 服务端，dump 客户端发出的原始字节 |
| `probe-rtmp.py` | 只做握手探测 |
| `compare-protocol.py` | 两端协议结构体比对 |
| `test-e2e.py` | 端到端测试 |
| `fix-rtmp-fpe.sh` | 修复 RtmpSvr 除零崩溃 |
| `fix-write-stuck.sh` | 修复跨线程发送丢数据 |
| `fix-drain.sh` | 修复写缓冲区排空过慢 |
| `scan-encoding-damage.py` | 扫描源码中的编码损坏 |

**核心排障方法**：自研服务端是「盲转发」，即使协议错了也会显示"成功"。
引入一个**规范严格的第三方服务端**（如 mediamtx）作为裁判，它会逐条报出协议违规，
再用 Python 参考实现做对照，就能快速区分「服务端没发 / 网络没到 / 格式不对」。

---

## 开发约定

### 修复痕迹保留

每处修复都在代码中留下 `[FIX-xx]` 注释，并在缺陷总账中登记：

- 服务端：`[FIX-Sxx]`
- 客户端：`[FIX-Cxx]`
- 未修复问题：`BUG-xx`

这样任何一处改动都能回溯到「当时为什么这么改」。

### 编码规范

- 源码统一使用 **UTF-8（无 BOM）**
- 修改前确认文件编码，**不要用 GBK 回写 UTF-8 文件**
  （本项目曾因此把赋值语句吞进注释，产生极难排查的静默 bug）

---

## License

本项目仅用于学习与研究。