#include "RtmpPushManager.h"
#include "GDISreenScapture.h"
#include "AAC_Encoder.h"
#include "H264Encoder.h"
#include "AudioCapture.h"
#include "H264Paraser.h"

RtmpPushManager::~RtmpPushManager()
{
    Close();
}

RtmpPushManager::RtmpPushManager()
    :aac_encoder_(nullptr)
    ,h264_encoder_(nullptr)
    ,pusher_(nullptr)
    ,audio_Capture_(nullptr)
    ,screen_Capture_(nullptr)
{
    loop_ = new EventLoop(1);
}

bool RtmpPushManager::Open(const QString &str)
{
    if(!Init())
    {
        return false;
    }
    //通过推流器打开这个url
    if(pusher_->OpenUrl(str.toStdString(),1000) < 0) //解析url失败
    {
        return false;
    }

    isConnect = true;

    //开始采集视�?
    videoCaptureThread_.reset(new std::thread([this](){
        this->EncodeVideo();
    }));
    //开始采集音�?
    audioCaptureThread_.reset(new std::thread([this](){
        this->EncodeAudio();
    }));
    return true;
}

bool RtmpPushManager::Init()
{
    //创建一个推流器
    pusher_ = RtmpPublisher::Create(loop_);
    // [FIX-C23] 不再在握手前�?chunk size 改成 60000�?
    // 原代�?pusher_->SetChunkSize(60000) 会让 RtmpConnection �?out_chunk_size_
    // 立刻变成 60000，但 RTMP 协议要求：SET_CHUNK_SIZE 这条消息本身必须用旧�?
    // chunk size(128) 发送，之后才能切换。更关键的是本实现里
    // RtmpConnection::SetChunkSize() 会先 SetOutChunkSize(60000) 再发包，
    // 而服务端解析器仍�?128 切分 �?后续 AMF connect 报文错位 �?
    // 服务端一直把客户端数据当成残块累积（缓冲区无限增长），publish 永远失败�?
    // 保守做法：两端都用默�?128，先保证互通�?
    // pusher_->SetChunkSize(60000);

    //创建视频采集
    screen_Capture_.reset(new GDIScreenCapture()); //采集器采集的像素要跟这个编码器初始化一�?
    if(!screen_Capture_->Init())
    {
        qCritical() << "[RtmpPushManager] screen capture init failed";
        return false;
    }

    //视频编码
    // [FIX-C22] 原代码硬编码 2560x1440 / 80000kbps�?
    // 与实际屏幕分辨率不一致时采集/编码会失败或画面错乱�?
    // 这里跟随采集器的真实尺寸，码率按 �?�?fps 自适应估算�?
    const quint32 capWidth  = screen_Capture_->GetWidth();
    const quint32 capHeight = screen_Capture_->GetHeight();
    const quint32 fps       = 30;
    // [FIX-C27] 原用 0.12 bit/pixel�?080p@30 �?7.5Mbps），实测会打满公网上行链路：`n    //   ss -tni 显示发送队列积�?200+KB、拥塞窗口塌缩到 2、RTT 200ms+，`n    //   播放端迟迟拿不到完整数据。降�?0.05�?080p@30 �?3.1Mbps）�?
    // 1920x1080@30 -> ~7.5 Mbps
    quint32 bitrateKbps = static_cast<quint32>(
        (static_cast<double>(capWidth) * capHeight * fps * 0.006) / 1000.0);
    if(bitrateKbps < 300)  bitrateKbps = 300;    // 下限 1.2 Mbps
    if(bitrateKbps > 4000)  bitrateKbps = 4000;    // 上限 8 Mbps
    qInfo() << "[RtmpPushManager] 编码参数:" << capWidth << "x" << capHeight
            << "@" << fps << "fps, bitrate =" << bitrateKbps << "kbps";

    h264_encoder_.reset(new H264Encoder());
    if(!h264_encoder_->OPen(capWidth,capHeight,fps,bitrateKbps,AV_PIX_FMT_BGRA))
    {
        qCritical() << "[RtmpPushManager] H264 编码器初始化失败";
        return false;
    }
    //音频采集
    audio_Capture_.reset(new AudioCapture());
    if(!audio_Capture_->Init())
    {
        return false;
    }
    //音频编码
    aac_encoder_.reset(new AACEncoder());
    //初始�?
    if(!aac_encoder_->Open(audio_Capture_->GetSamplerate(),audio_Capture_->GetChannels(),AV_SAMPLE_FMT_S16,64))
    {
        return false;
    }
    //获取音频视频编码参数
    MediaInfo mediaInfo;
    uint8_t extradata[1024] = {0};
    int extradatdSize = 0;

    //获取H264编码参数
    extradatdSize = h264_encoder_->GetSequenceParams(extradata,1024);
    if(extradatdSize <= 0)
    {
        return false;
    }
    //获取sps pps
    // [FIX-C34] ??????????? H264Paraser::findNal?
    //   extradata ??? Annex-B ?? 4 ?????:00 00 00 01 67(SPS) ... 00 00 00 01 68(PPS)
    //   ? findNal ?????? 4 ???????????????? 0x00 ?,
    //   ?? (*sps.first & 0x1f) == 7 ????,SPS/PPS ???,
    //   ?? avc_sequence_header_size_ = 0,??????? AVC sequence header,
    //   ???? "no tracks found"?
    {
        int p = 0;
        while(p + 3 <= extradatdSize)
        {
            int scLen = 0;
            if(extradata[p] == 0 && extradata[p+1] == 0 && extradata[p+2] == 1)
            {
                scLen = 3;
            }
            else if(p + 3 < extradatdSize && extradata[p] == 0 && extradata[p+1] == 0
                    && extradata[p+2] == 0 && extradata[p+3] == 1)
            {
                scLen = 4;
            }
            if(scLen == 0) { ++p; continue; }

            int nalStart = p + scLen;
            // ?????????? NALU ???
            int q = nalStart;
            while(q + 3 <= extradatdSize)
            {
                if(extradata[q] == 0 && extradata[q+1] == 0 && extradata[q+2] == 1) break;
                if(q + 3 < extradatdSize && extradata[q] == 0 && extradata[q+1] == 0
                   && extradata[q+2] == 0 && extradata[q+3] == 1) break;
                ++q;
            }
            int nalLen = q - nalStart;
            if(nalLen > 0 && nalStart < extradatdSize)
            {
                uint8_t nalType = extradata[nalStart] & 0x1f;
                if(nalType == 7 && mediaInfo.sps_size == 0)
                {
                    mediaInfo.sps_size = nalLen;
                    mediaInfo.sps.reset(new uint8_t[nalLen], std::default_delete<uint8_t[]>());
                    memcpy(mediaInfo.sps.get(), extradata + nalStart, nalLen);
                }
                else if(nalType == 8 && mediaInfo.pps_size == 0)
                {
                    mediaInfo.pps_size = nalLen;
                    mediaInfo.pps.reset(new uint8_t[nalLen], std::default_delete<uint8_t[]>());
                    memcpy(mediaInfo.pps.get(), extradata + nalStart, nalLen);
                }
            }
            p = q;
        }
    }
    uint32_t audioExtraSize = aac_encoder_->GetSpecificConfig(extradata,1024);

    mediaInfo.audio_specific_config_size = audioExtraSize;
    mediaInfo.audio_specific_config.reset(new uint8_t[mediaInfo.audio_specific_config_size],std::default_delete<uint8_t[]>());
    //拷贝数据
    memcpy(mediaInfo.audio_specific_config.get(),extradata,audioExtraSize);

    //发送这个编码参�?
    // [FIX-C35] ????:?????????? ID?
    //   RtmpPublisher::SetMediaInfo ??? AVC sequence header ????
    //   media_info_.video_codec_id == RTMP_CODEC_ID_H264,
    //   ???????? video_codec_id / audio_codec_id ??(???? 0),
    //   ????????????(avc_sequence_header_size_ = 0),
    //   ??????? AVC sequence header,????? "no tracks found"?
    mediaInfo.video_codec_id = RTMP_CODEC_ID_H264;
    mediaInfo.audio_codec_id = RTMP_CODEC_ID_AAC;    pusher_->SetMediaInfo(mediaInfo);
    return true;
}

void RtmpPushManager::Close()
{
    //释放资源
    exit_ = true;//结束线程
    isConnect = false;
    if(pusher_ && pusher_->IsConnected())
    {
        pusher_->Close();
        pusher_.reset();
        pusher_ = nullptr;
    }

    StopEncoder();
    StopCapture();

}

void RtmpPushManager::EncodeVideo()
{
    //我们控制发送速率 每一秒发�?0�?
    static Timestamp timeStamp;
    uint32_t fameRate = 30;
    while(!exit_ && isConnect)
    {
        uint32_t elapsed = timeStamp.Elapsed();
        //获取延迟时间
        uint32_t delay = fameRate;
        if(elapsed > delay)
        {
            //重置延迟
            delay = 0;
        }
        else
        {
            delay -= elapsed;
        }
        //休眠这个延迟时间
        std::this_thread::sleep_for(std::chrono::milliseconds(delay));
        //重新获取这个时间
        timeStamp.Reset();
        FrameContainer bgra_image;
        uint32_t width = 0,height = 0;
        //采集
        if(screen_Capture_ && h264_encoder_ && pusher_)
        {
            if(screen_Capture_->CaptureFrame(bgra_image,width,height))
            {
                //采集之后，我们需要编�?
                FrameContainer out_frame;
                int encRet = h264_encoder_->Encode(&bgra_image[0],width,height,bgra_image.size(),out_frame);
                if(encRet > 0)
                {
                    //编码之后开始推�?
                    if(out_frame.size() > 0)
                    {
                        int ret = 0;
                        PushVideo(&out_frame[0],out_frame.size());
                        // 诊断日志：前几帧与每 30 帧打印一次，确认是否真的在推�?
                        static std::atomic<int> capCount{0}, encCount{0}, pushOk{0}, pushFail{0};
                        ++capCount; ++encCount;
                        if(ret >= 0) ++pushOk; else ++pushFail;
                        int n = pushOk.load() + pushFail.load();
                        if(n <= 5 || n % 30 == 0)
                        {
                            qInfo() << "[EncodeVideo] cap=" << capCount.load()
                                    << " enc=" << encCount.load()
                                    << " size=" << out_frame.size()
                                    << " pushOk=" << pushOk.load()
                                    << " pushFail=" << pushFail.load();
                        }
                    }
                }
                else
                {
                    static std::atomic<int> encFail{0};
                    int n = ++encFail;
                    if(n <= 3 || n % 30 == 0)
                    {
                        qWarning() << "[EncodeVideo] 编码失败次数=" << n
                                   << " capture_size=" << width << "x" << height
                                   << " data_size=" << bgra_image.size();
                    }
                }
            }
        }
    }
    qInfo() << "[EncodeVideo] 推流线程退�? exit_=" << exit_ << " isConnect=" << isConnect;
}

void RtmpPushManager::EncodeAudio()
{
    //准备buffer存放音频数据
    std::shared_ptr<uint8_t> pcm_buffer(new uint8_t[48000 * 8],std::default_delete<uint8_t[]>());
    //获取样本�?
    uint32_t frame_samples = aac_encoder_->GetFrames();
    while(!exit_ && isConnect)
    {
        if(audio_Capture_->GetSamples() >= (int)frame_samples)
        {
            if(audio_Capture_->Read(pcm_buffer.get(),frame_samples) != frame_samples)
            {
                continue;//数据不全
            }
            //编码aac
            AVPacketPtr pkt_ptr = aac_encoder_->Encode(pcm_buffer.get(),frame_samples);
            if(pkt_ptr)
            {
                //推�?
                // [FIX-C52] 音频编码低频统计，便于确认音频链路是否真的在工作
                {
                    static std::atomic<long> aenc{0};
                    long an = ++aenc;
                    if(an <= 3 || an % 400 == 0)
                    {
                        qInfo() << "[EncodeAudio] audio packets =" << an
                                << " size=" << pkt_ptr->size;
                    }
                }
                PushAudio(pkt_ptr->data,pkt_ptr->size);
            }
        }
        else
        {
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
        }
    }
}

void RtmpPushManager::StopEncoder()
{
    if(audioCaptureThread_)
    {
        //结束线程
        audioCaptureThread_->join();
        audioCaptureThread_.reset();
        audioCaptureThread_ = nullptr;
    }

    if(videoCaptureThread_)
    {
        //结束线程
        videoCaptureThread_->join();
        videoCaptureThread_.reset();
        videoCaptureThread_ = nullptr;
    }

    //编码�?
    if(h264_encoder_)
    {
        h264_encoder_->Close();
        h264_encoder_.reset();
        h264_encoder_ = nullptr;
    }

    if(aac_encoder_)
    {
        aac_encoder_->Close();
        aac_encoder_.reset();
        aac_encoder_ = nullptr;
    }
}

void RtmpPushManager::StopCapture()
{
    if(audio_Capture_)
    {
        audio_Capture_->Close();
        audio_Capture_.reset();
        audio_Capture_ = nullptr;
    }

    if(screen_Capture_)
    {
        screen_Capture_->Close();
        screen_Capture_.reset();
        screen_Capture_ = nullptr;
    }
}

bool RtmpPushManager::IsKeyFrame(const uint8_t *data, uint32_t size)
{
    //判断关键�?startcode 3 4
    int startcode = 0;
    if(data[0] == 0 && data[1] == 0 && data[2] == 0)
    {
        startcode = 3;
    }
    else if(data[0] == 0 && data[1] == 0 && data[2] == 0 && data[3] == 0)
    {
        startcode = 4;
    }

    //再去获取类型
    int type = data[startcode] & 0x1f;
    if(type == 5 || type == 7)//关键�?
    {
        return true;
    }
    return false;
}

void RtmpPushManager::PushVideo(const quint8 *data, quint32 size)
{
    // [FIX-C30] 关键修复：Annex-B -> AVCC 转换
    //
    // 原来这里只是 memcpy(data + 4, size - 4)，即「只剥掉开头的 4 字节起始码」，
    // �?H.264 编码器（FFmpeg/libx264）输出的�?**Annex-B** 格式�?
    //     00 00 00 01 | NALU | 00 00 00 01 | NALU | ...
    // �?RTMP/FLV 的视�?tag 内部要求 **AVCC** 格式�?
    //     [4 字节大端长度][NALU] [4 字节大端长度][NALU] ...
    //
    // 后果：FLV 解析端（FFmpeg / mediamtx）把起始码当�?NALU 长度�?
    // 读出天文数字，整个码流解析崩溃：
    //   - mediamtx �?"unsupported video extended type: 15" 并断开
    //   - FFmpeg 拉流�?avformat_find_stream_info 永远拿不到流（nb_streams=0�?
    //   - 自研 RtmpSvr 是盲转发，不校验 NALU，所以看起来"推流成功"
    //
    // 这里把每�?NALU 前面补上 4 字节大端长度，真正转�?AVCC�?
    if(size <= 4 || data == nullptr)
    {
        return;
    }

    // 输出最多比输入�?3 字节/NALU，这里给足余�?
    std::shared_ptr<uint8_t> frame(new uint8_t[size + 4096], std::default_delete<uint8_t[]>());
    uint8_t *outBuf = frame.get();
    uint32_t outLen = 0;

    const uint8_t *p   = data;
    const uint8_t *end = data + size;

    // 跳过第一个起始码
    while(p + 3 <= end)
    {
        if(p[0] == 0 && p[1] == 0 && p[2] == 1)            { p += 3; break; }
        if(p + 3 < end && p[0] == 0 && p[1] == 0 && p[2] == 0 && p[3] == 1) { p += 4; break; }
        ++p;
    }

    while(p < end)
    {
        const uint8_t *nalStart = p;
        const uint8_t *q = p;
        // 找下一个起始码
        while(q + 3 <= end)
        {
            if(q[0] == 0 && q[1] == 0 && q[2] == 1) break;
            if(q + 3 < end && q[0] == 0 && q[1] == 0 && q[2] == 0 && q[3] == 1) break;
            ++q;
        }
        uint32_t nalLen = (uint32_t)(q - nalStart);
        // 去掉 NALU 末尾�?trailing_zero_8bits
        while(nalLen > 0 && nalStart[nalLen - 1] == 0)
        {
            --nalLen;
        }
        if(nalLen > 0)
        {
            outBuf[outLen++] = (uint8_t)((nalLen >> 24) & 0xff);
            outBuf[outLen++] = (uint8_t)((nalLen >> 16) & 0xff);
            outBuf[outLen++] = (uint8_t)((nalLen >> 8)  & 0xff);
            outBuf[outLen++] = (uint8_t)( nalLen        & 0xff);
            memcpy(outBuf + outLen, nalStart, nalLen);
            outLen += nalLen;
        }
        // 跳到下一�?NALU
        if(q + 3 < end && q[0] == 0 && q[1] == 0 && q[2] == 0 && q[3] == 1)
        {
            p = q + 4;
        }
        else if(q + 3 <= end && q[0] == 0 && q[1] == 0 && q[2] == 1)
        {
            p = q + 3;
        }
        else
        {
            break;
        }
    }

    if(outLen > 0 && pusher_ && pusher_->IsConnected())
    {
        pusher_->PushVideoFrame(outBuf, outLen);
    }
}

void RtmpPushManager::PushAudio(const quint8 *data, quint32 size)
{
    {
        static long pc = 0; ++pc;
        if(pc <= 3 || pc % 500 == 0)
        {
            qInfo() << "[DIAG-PUSHA] calls=" << pc
                    << " size=" << size
                    << " pusher=" << (pusher_ != nullptr)
                    << " connected=" << (pusher_ ? pusher_->IsConnected() : false);
        }
    }
    std::shared_ptr<uint8_t> frame(new uint8_t[size],std::default_delete<uint8_t[]>());
    //拷贝数据
    memcpy(frame.get(),data,size);
    if(size > 0)
    {
        if(pusher_ && pusher_->IsConnected())
        {
            pusher_->PushAudioFrame(frame.get(),size);
        }
    }
}
