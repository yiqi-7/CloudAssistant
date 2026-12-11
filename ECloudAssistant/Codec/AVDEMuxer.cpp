#include <chrono>
#include <thread>
#include "AVDEMuxer.h"
#include "H264_Decoder.h"
#include "AAC_Decoder.h"
#include <QDebug>

AVDEMuxer::AVDEMuxer(AVContext *ac)
    :avContext_(ac)
    ,avDict_(nullptr)
    ,readthread_(nullptr)
{
    aacDecoder_.reset(new AAC_Decoder(avContext_));
    h264Decoder_.reset(new H264_Decoder(avContext_));
    //设置字典
//    av_dict_set(&avDict_,"stimeout","1000000",0);
//    av_dict_set(&avDict_,"analyzeduration","0",0);//设为0可以快速播放
//    av_dict_set(&avDict_,"fflags","nobuffer",0);//可以快速播放
//    av_dict_set(&avDict_,"flags","low_delay",0);//无延迟
//    av_dict_set(&avDict_,"tune","zerolatency",0);//零延迟

    av_dict_set(&avDict_, "stimeout", "1000000", 0);
    av_dict_set(&avDict_, "analyzeduration", "0", 0);
    av_dict_set(&avDict_, "max_analyze_duration","10",0);
    av_dict_set(&avDict_, "fflags", "nobuffer", 0);
    av_dict_set(&avDict_, "flags", "low_delay", 0);
    av_dict_set(&avDict_, "tune","zerolatency",0);
    av_dict_set(&avDict_, "reconnect", "0", 0);
    av_dict_set(&avDict_, "reconnect_streamed", "0", 0);
    av_dict_set(&avDict_, "reconnect_delay_max", "5", 0);

    //创建这个封装格式上下文
    pFormateCtx_ = avformat_alloc_context();
    //设置参数
    pFormateCtx_->max_ts_probe = 50;
    pFormateCtx_->probesize = 500000;
    pFormateCtx_->interrupt_callback.callback = InterruptFouction;//通过这个回调函数来去退出
    pFormateCtx_->interrupt_callback.opaque = this;
    pFormateCtx_->flags |= AVFMT_FLAG_DISCARD_CORRUPT;//加速
}

AVDEMuxer::~AVDEMuxer()
{
    Close();
}

bool AVDEMuxer::Open(const std::string &path)
{
    //启动线程去查询流消息
    readthread_.reset(new std::thread([this,path](){
        this->FetchStream(path);
    }));
    return true;
}

void AVDEMuxer::Close()
{
    //将退出标志置为true;
    quit_ = true;
    //释放字典
    if(avDict_)
    {
        av_dict_free(&avDict_);
    }
    //回收线程资源
    if(readthread_)
    {
        if(readthread_->joinable())
        {
            readthread_->join();
            readthread_.reset();
            readthread_ = nullptr;
        }
    }
    //释放这个封装格式上下文
    if(pFormateCtx_)
    {
        avformat_close_input(&pFormateCtx_);
        pFormateCtx_ = nullptr;
    }

}

void AVDEMuxer::FetchStream(const std::string &path)
{
    bool ret = true;
    //读流信息
    //返回这个流查询结果
    if(streamCb_)
    {
        ret = FetchStreamInfo(path);
        streamCb_(ret);
    }
    if(!ret)
    {
        return;
    }
    //如果这个结果为true就是有流信息，我们开始读取数据；
    AVPacketPtr packet = nullptr;
    long pktCount = 0, vidCount = 0, audCount = 0;
    while(!quit_ && pFormateCtx_)
    {
        packet = AVPacketPtr(av_packet_alloc(),[](AVPacket* p){av_packet_free(&p);});
        //在开始读取
        int r = av_read_frame(pFormateCtx_,packet.get());
        if(r == 0) //读取成功
        {
            ++pktCount;
            if(packet->stream_index == videoIndex)//h264数据包
            {
                ++vidCount;
                //将数据传到这个264解码器队列中
                h264Decoder_->put_packet(packet);
            }
            else if(packet->stream_index == audioIndex)
            {
                ++audCount;
                //将数据传到AAC解码器队列
                aacDecoder_->put_packet(packet);
            }
            else
            {
                //释放包
                av_packet_unref(packet.get());
            }
            // [诊断] 前几次 + 每 60 个包打印一次
            if(pktCount <= 5 || pktCount % 60 == 0)
            {
                qInfo() << "[Demux] 读到包 total=" << pktCount
                        << " video=" << vidCount << " audio=" << audCount
                        << " 本包stream=" << packet->stream_index
                        << " size=" << packet->size;
            }
        }
        else
        {
            qWarning() << "[Demux] av_read_frame 结束/失败, r=" << r
                       << " 已读 total=" << pktCount << " video=" << vidCount;
            av_packet_unref(packet.get());
            break;
        }
    }

}

bool AVDEMuxer::FetchStreamInfo(const std::string &path)
{
    // [诊断] 拉流端信息：确认 URL 是否正确、FFmpeg 是否能打开
    qInfo() << "[Demux] 打开流:" << QString::fromStdString(path);
    // [FIX-C28] 给 RTMP 输入设置超时与探测上限，避免 avformat_find_stream_info 无限阻塞
    if(!avDict_)
    {
        av_dict_set(&avDict_, "rw_timeout", "6000000", 0);       // 单次 IO 超时 6s
        av_dict_set(&avDict_, "analyzeduration", "4000000", 0);  // 探测时长 4s
        av_dict_set(&avDict_, "probesize", "2000000", 0);        // 探测数据量 2MB
        av_dict_set(&avDict_, "rtmp_live", "live", 0);           // 直播模式
    }
    //获取流信息
    // [FIX-C37] ?????:???????????? 1 ??,
    //   RTMP ????????(mediamtx: "no stream is available on path"),
    //   avformat_open_input ?? -5????????,??????
    int openRet = -1;
    for(int attempt = 0; attempt < 12; attempt++)
    {
        if(attempt > 0)
        {
            qInfo() << "[Demux] open_input ??" << attempt << " ret=" << openRet;
            std::this_thread::sleep_for(std::chrono::milliseconds(800));
            if(pFormateCtx_)
            {
                avformat_close_input(&pFormateCtx_);
                pFormateCtx_ = nullptr;
            }
        }
        // [FIX-C41] ???????????:avformat_open_input ???/????,
        //           ??????????????????????,
        //           ?? find_stream_info ????????????
        //           ?????????,???????????
        AVDictionary* opts = nullptr;
        av_dict_set(&opts, "rw_timeout",     "6000000", 0);
        av_dict_set(&opts, "analyzeduration", "1000000", 0);
        av_dict_set(&opts, "probesize",       "1000000", 0);
        av_dict_set(&opts, "fflags",          "nobuffer", 0);
        av_dict_set(&opts, "flags",           "low_delay", 0);
        av_dict_set(&opts, "max_delay",       "500000", 0);
        av_dict_set(&opts, "rtmp_live",       "live", 0);
        openRet = avformat_open_input(&pFormateCtx_,path.c_str(),nullptr,&opts);
        av_dict_free(&opts);
        if(openRet == 0)
        {
            break;
        }
    }
    if(openRet != 0)
    {
        qCritical() << "[Demux] avformat_open_input 失败, ret=" << openRet
                    << " url=" << QString::fromStdString(path);
        return false;
    }
    qInfo() << "[Demux] avformat_open_input 成功, nb_streams=" << pFormateCtx_->nb_streams;
    //查询流信息
    if(avformat_find_stream_info(pFormateCtx_,nullptr) < 0)//查询失败
    {
        qCritical() << "[Demux] avformat_find_stream_info 失败";
        return false;
    }
    //遍历流
    for(int i = 0;i < pFormateCtx_->nb_streams;i++)
    {
        if(pFormateCtx_->streams[i]->codecpar->codec_type == AVMEDIA_TYPE_VIDEO)
        {
            //更新视频流索引
            videoIndex = i;
            qInfo() << "[Demux] 视频流 index=" << i
                    << " codec=" << pFormateCtx_->streams[i]->codecpar->codec_id
                    << " " << pFormateCtx_->streams[i]->codecpar->width
                    << "x" << pFormateCtx_->streams[i]->codecpar->height
                    << " extradata=" << pFormateCtx_->streams[i]->codecpar->extradata_size;
            //时长
            avContext_->videoDuration = pFormateCtx_->streams[i]->duration * av_q2d(pFormateCtx_->streams[i]->time_base);
        }
        else if(pFormateCtx_->streams[i]->codecpar->codec_type == AVMEDIA_TYPE_AUDIO)
        {
            //更新视频流索引
            audioIndex = i;
            qInfo() << "[Demux] 音频流 index=" << i
                    << " codec=" << pFormateCtx_->streams[i]->codecpar->codec_id;
            //时长
            avContext_->audioDuration = pFormateCtx_->streams[i]->duration * av_q2d(pFormateCtx_->streams[i]->time_base);
        }
    }

    if(videoIndex != -1) //存在视频流
    {
        //初始化视频解码器
        if(h264Decoder_->Open(pFormateCtx_->streams[videoIndex]->codecpar) != 0)
        {
            qCritical() << "[Demux] H264 解码器打开失败";
            h264Decoder_.reset();
            h264Decoder_ = nullptr;
            return false;
        }
        // [FIX-C39] H264_Decoder ?? QThread,?? start() ???????? run()
        h264Decoder_->start();
        qInfo() << "[Demux] H264 解码器打开成功";
    }
    else
    {
        qWarning() << "[Demux] 没有找到视频流！";
    }
    if(audioIndex != -1) //存在音频
    {
        //初始化音频解码器
        if(aacDecoder_->Open(pFormateCtx_->streams[audioIndex]->codecpar) != 0)
        {
            qCritical() << "[Demux] AAC 解码器打开失败";
            aacDecoder_.reset();
            aacDecoder_ = nullptr;
            return false;
        }
            aacDecoder_->start();
    }
    return true;
}

double AVDEMuxer::audioDuration()
{
    //音频时长
    return avContext_->audioDuration;
}

double AVDEMuxer::videoDuration()
{
    return avContext_->videoDuration;
}

int AVDEMuxer::InterruptFouction(void *arg)
{
    //退出标志
    AVDEMuxer* thiz = (AVDEMuxer*)arg;
    return thiz->quit_; //0 false 1 true;
}
