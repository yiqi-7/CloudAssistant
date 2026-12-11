#include "AAC_Encoder.h"
#include "AudioEncoder.h"

AACEncoder::AACEncoder()
{
    AAC_encoder_.reset(new AudioEncoder());
}

AACEncoder::~AACEncoder()
{
    Close();
}

bool AACEncoder::Open(int samplerate, int channels, int format, int bitrate_kbps)
{
    //初始化这个AAC编码
    if(AAC_encoder_->GetAVCodecContext())
    {
        //已经初始化完毕
        return false;
    }
    //没有初始化
    AVConfig encoder_config;
    encoder_config.audio.samplerate = samplerate;
    encoder_config.audio.channels = channels;
    encoder_config.audio.bitrate = bitrate_kbps;
    encoder_config.audio.format = (AVSampleFormat)format;
    //初始化这个编码器
    if(!AAC_encoder_->Open(encoder_config))
    {
        return false;
    }
    return true;
}

void AACEncoder::Close()
{
    channel_ = 0;
    bitrate_ = 0;
    samplerate_ = 0;
    format_ = AV_SAMPLE_FMT_NONE;
    if(AAC_encoder_)
    {
        AAC_encoder_->Close();
        AAC_encoder_.reset();
        AAC_encoder_ = nullptr;
    }
}

int AACEncoder::GetFrames()
{
    if(!AAC_encoder_->GetAVCodecContext())
    {
        return -1;
    }
    return AAC_encoder_->GetFrameSamples();
}

int AACEncoder::GetSpecificConfig(uint8_t *buf, int max_buf_size)
{
    //再是获取编码器参数
    //先要获取编码器上下文
    AVCodecContext* codecContxt = AAC_encoder_->GetAVCodecContext();
    if(!codecContxt)
    {
        return -1;
    }
    // [FIX-C47] FFmpeg 的 AAC 编码器在**编码出第一帧之前**不会生成 extradata，
    //           而 RtmpPushManager::Init() 是刚 Open 完就取序列头的，
    //           所以 extradata_size 恒为 0，AAC 序列头永远发不出去，
    //           拉流端因此看不到音频轨道（只有视频轨）。
    //           这里在 extradata 为空时手工构造 2 字节 AudioSpecificConfig。
    if(codecContxt->extradata_size <= 0 || codecContxt->extradata == nullptr)
    {
        static const int kSampleRateTable[] = {
            96000, 88200, 64000, 48000, 44100, 32000, 24000,
            22050, 16000, 12000, 11025, 8000, 7350
        };
        int freqIdx = 4;   // 默认 44100
        for(int i = 0; i < 13; ++i)
        {
            if(kSampleRateTable[i] == codecContxt->sample_rate) { freqIdx = i; break; }
        }
        int chanCfg = codecContxt->ch_layout.nb_channels;
        if(chanCfg < 1 || chanCfg > 7) chanCfg = 2;
        if(max_buf_size < 2) return -1;
        // AAC-LC(2) << 11 | samplingFrequencyIndex << 7 | channelConfiguration << 3
        int asc = (2 << 11) | (freqIdx << 7) | (chanCfg << 3);
        buf[0] = (asc >> 8) & 0xff;
        buf[1] = asc & 0xff;
        return 2;
    }
    //还需要判断这个上下文参数大小跟这个输入大小对比
    if(max_buf_size < codecContxt->extradata_size)
    {
        return -1;
    }
    //再将参数拷贝出去
    memcpy(buf,codecContxt->extradata,codecContxt->extradata_size);
    return codecContxt->extradata_size;
}

AVPacketPtr AACEncoder::Encode(const uint8_t *pcm, int samples)
{
    //编码AAC
    //先要判断aac编码器是否存在
    if(!AAC_encoder_->GetAVCodecContext())
    {
        return nullptr;
    }
    return AAC_encoder_->Encode(pcm,samples);
}
