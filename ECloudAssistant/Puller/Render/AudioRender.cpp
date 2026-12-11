#include "AudioRender.h"
#include <QAudioSink>
#include <QIODevice>
#include <QDebug>

AudioRender::AudioRender()
{
    // Qt6 移除了 setCodec / setByteOrder / setSampleType，统一为 setSampleFormat
    // 等价于 Qt5 的 "audio/pcm" + LittleEndian + SignedInt
    audioFmt_.setSampleFormat(QAudioFormat::Int16);
}

AudioRender::~AudioRender()
{
}

int AudioRender::AvailableBytes()
{
    //获取pcm大小
    if(!audioOut_)
    {
        return -1;
    }
    // Qt6 移除了 periodSize()，用 bytesFree() 判断可用空间即可
    return audioOut_->bytesFree();
}

bool AudioRender::InitAudio(int nChannels, int SampleRate, int nSampleSize)
{
    //初始化音频输出
    if(audioOut_ || is_initail_ || device_)
    {
        return true;
    }

    nSampleSize_ = nSampleSize;

    //设置格式
    audioFmt_.setChannelCount(nChannels);
    audioFmt_.setSampleRate(SampleRate);
    // Qt6 用 SampleFormat 取代了 setSampleSize；nSampleSize 为位数(16)
    audioFmt_.setSampleFormat(nSampleSize == 32 ? QAudioFormat::Float : QAudioFormat::Int16);

    //创建输出（Qt6 为 QAudioSink）
    audioOut_ = new QAudioSink(audioFmt_);
    //设置缓冲区大小
    audioOut_->setBufferSize(409600);
    //设置音量
    audioOut_->setVolume(volume_ / 100.0);
    //创建接入设备
    device_ = audioOut_->start();
    is_initail_ = true;
    return true;
}

void AudioRender::Write(AVFramePtr frame)
{
    //播放音频
    if(device_ && audioOut_ && nSampleSize_ != -1 && frame)
    {
        //获取frame数据
        QByteArray audioData(reinterpret_cast<char*>(frame->data[0]),(frame->nb_samples * frame->channels) * (nSampleSize_ / 8));
        //开始播放
        device_->write(audioData.data(),audioData.size());
        //释放这个frame
        av_frame_unref(frame.get());
    }
}