#include "RtmpPublisher.h"
#include <ws2tcpip.h>
#include <QDebug>
#include <QString>

std::shared_ptr<RtmpPublisher> RtmpPublisher::Create(EventLoop *loop)
{
    std::shared_ptr<RtmpPublisher> publisher(new RtmpPublisher(loop));
    return publisher;
}

RtmpPublisher::RtmpPublisher(EventLoop *event_loop)
    :event_loop_(event_loop)
{

}

RtmpPublisher::~RtmpPublisher()
{

}

int RtmpPublisher::SetMediaInfo(MediaInfo media_info)
{
    // assign media info
    media_info_ = media_info;

    if(media_info_.audio_codec_id == RTMP_CODEC_ID_AAC)
    {
        if(media_info_.audio_specific_config_size > 0)
        {
            // [FIX-C48] 该赋值原本被历史编码事故吞进了注释，导致 aac_sequence_header_size_ 恒为 0，AAC 序列头永远发不出去，拉流端看不到音频轨。
            aac_sequence_header_size_ = media_info_.audio_specific_config_size + 2;
            aac_sequence_header_.reset(new char[aac_sequence_header_size_]);
            //填充字段
            uint8_t* data = (uint8_t*)aac_sequence_header_.get();
            //audio tag
            data[0] = 0xAF;
            data[1] = 0;

            //拷贝数据
            memcpy(data + 2,media_info_.audio_specific_config.get(),media_info_.audio_specific_config_size);
        }
        else
        {
            media_info_.audio_codec_id = 0;
        }
    }

    if(media_info_.video_codec_id == RTMP_CODEC_ID_H264)
    {
        if(media_info_.sps_size > 0 && media_info_.pps_size > 0)
        {
            //申请内存空间
            avc_sequence_header_.reset(new char[4096],std::default_delete<char[]>());
            //填充字段
            uint8_t* data = (uint8_t*)avc_sequence_header_.get();
            uint32_t index = 0;

            data[index++] = 0x17; //keyframe
            data[index++] = 0; //avc header

            data[index++] = 0;
            data[index++] = 0;
            data[index++] = 0;

            data[index++] = 0x01;
            data[index++] = media_info_.sps.get()[1];
            data[index++] = media_info_.sps.get()[2];
            data[index++] = media_info_.sps.get()[3];
            data[index++] = 0xff;

            //sps nums;
            data[index++] = 0xE1;

            //spa data lenght;
            data[index++] = media_info_.sps_size >> 8;
            data[index++] = media_info_.sps_size & 0xff;

            //sps data
            memcpy(data + index,media_info_.sps.get(),media_info_.sps_size);
            //更新索引
            index += media_info_.sps_size;

            //pps
            data[index++] = 0x01;
            //pps lenght
            data[index++] = media_info_.pps_size >> 8;
            data[index++] = media_info_.pps_size & 0xff;

            //sps data
            memcpy(data + index,media_info_.pps.get(),media_info_.pps_size);
            index += media_info_.pps_size;

            // update total header size
            avc_sequence_header_size_ = index;
        }
    }
    return 0;
}

int RtmpPublisher::OpenUrl(std::string url, int msec)
{
    //打开url
    if(ParseRtmpUrl(url) != 0)
    {
        return -1;
    }

    if(rtmp_conn_) //连接存在，我们就需要断开连接
    {
        std::shared_ptr<RtmpConnection> con = rtmp_conn_;
        rtmp_conn_ = nullptr;
        con->DisConnect();
    }

    //创建连接
    TcpSocket socket;
    socket.Create();
    qInfo() << "[RtmpPublisher] connecting RTMP server:" << QString::fromStdString(ip_)
            << ":" << port_ << " url=" << QString::fromStdString(url);
    if(!socket.Connect(ip_,port_))
    {
        qCritical() << "[RtmpPublisher] RTMP TCP 连接失败" << QString::fromStdString(ip_)
                    << ":" << port_;
        socket.Close();
        return -1;
    }
    // print peer address
    {
        struct sockaddr_in peer = {0};
        int peerLen = sizeof(peer);
        if(getpeername(socket.GetSocket(), (struct sockaddr*)&peer, &peerLen) == 0)
        {
            char ipbuf[64] = {0};
            inet_ntop(AF_INET, &peer.sin_addr, ipbuf, sizeof(ipbuf));
            qInfo() << "[RtmpPublisher] TCP connected, peer =" << ipbuf << ":" << ntohs(peer.sin_port)
                    << " localfd=" << socket.GetSocket();
        }
        else
        {
            qWarning() << "[RtmpPublisher] getpeername failed, fd=" << socket.GetSocket();
        }
    }

    //创建rtmp_conn_
    rtmp_conn_.reset(new RtmpConnection(shared_from_this(),event_loop_->GetTaskSchduler().get(),socket.GetSocket()));
    // [FIX-C29] derive tcUrl from stream url (strip last segment)
    {
        std::string tcurl = url;
        std::size_t pos = tcurl.find_last_of('/');
        if(pos != std::string::npos) tcurl = tcurl.substr(0, pos);
        rtmp_conn_->SetTcUrl(tcurl);
        qInfo() << "[RtmpPublisher] tcUrl =" << QString::fromStdString(tcurl);
    }
    // connection ok, start rtmp handshake
    rtmp_conn_->Handshake();
    return 0;
}

int RtmpPublisher::PushVideoFrame(uint8_t *data, uint32_t size)
{
    {
        static long c = 0; ++c;
        if(c <= 2 || c % 400 == 0)
        {
            qInfo() << "[DIAG-PTR] VIDEO this=" << (void*)this
                    << " conn=" << (void*)rtmp_conn_.get()
                    << " closed=" << (rtmp_conn_ ? rtmp_conn_->IsClosed() : true)
                    << " publishing=" << (rtmp_conn_ ? rtmp_conn_->IsPublishing() : false);
        }
    }

    if(rtmp_conn_ == nullptr || rtmp_conn_->IsClosed() || size <= 5)
    {
        return -1;
    }
    // [FIX-C26] only send media after NetStream.Publish.Start
    if(!rtmp_conn_->IsPublishing())
    {
        return 0;
    }

    if(media_info_.video_codec_id == RTMP_CODEC_ID_H264)
    {
        //是否已经发送第一个包
        if(!has_key_frame_)
            {
            if(this->IsKeyFrame(data,size))
            {
                has_key_frame_ = true;
                qInfo() << "[RtmpPublisher] AVC sequence header sent, size=" << avc_sequence_header_size_;
                rtmp_conn_->SendVideoData(0,avc_sequence_header_,avc_sequence_header_size_);
                // [FIX-C46] AAC ??????????(RTMP message type = 8)?
                //           ????? SendVideoData(type = 9),
                //           ????????????? AAC ???,
                //           ????????????????(?????)?
                if(aac_sequence_header_ && aac_sequence_header_size_ > 0)
                {
                    rtmp_conn_->SendAudioData(0,aac_sequence_header_,aac_sequence_header_size_);
                    qInfo() << "[RtmpPublisher] AAC sequence header sent, size=" << aac_sequence_header_size_;
                }
            }
            else
            {
                return 0;
            }
        }
    }
    uint64_t timestamp = timestamp_.Elapsed();
    //如果已经发送第一个包
    //发送视�?tag + 264数据
    std::shared_ptr<char> playload(new char[size + 4096],std::default_delete<char[]>());
    uint32_t playload_size = 0;

    //填充这个tag
    uint8_t* body = (uint8_t*)playload.get();
    uint32_t index = 0;
    // [FIX-C31] 判断关键帧：此时 data 已经�?AVCC 格式（RtmpPushManager::PushVideo
    //           做过 Annex-B -> AVCC 转换），�?4 字节是第一�?NALU 的长度，
    //           �?5 字节才是 NALU 头。原来的 IsKeyFrame �?Annex-B 起始码，
    //           �?AVCC 数据永远返回 false，导致所有帧都被标成 0x27（非关键帧）�?    bool isKey = false;
    bool isKey = false;
    if(size >= 5)
    {
        uint8_t nalType = data[4] & 0x1f;
        isKey = (nalType == 5 || nalType == 7);   // IDR �?SPS
    }
    body[index++] = isKey ? 0x17 : 0x27;
    body[index++] = 1;

    body[index++] = 0;
    body[index++] = 0;
    body[index++] = 0;
    // [FIX-C31] 删掉原来这里多写�?4 字节 size�?    //           FLV/AVC 视频 tag �?CompositionTime 之后直接就是 AVCC 数据
    //           （每�?NALU 自带 4 字节大端长度），再写一个总长度会�?    //           解析端把整个 AVCC 缓冲区当�?一个长度为 size �?NALU"�?    //           解析必然错乱（mediamtx �?unsupported video extended type）�?
    //拷贝
    memcpy(body + index ,data,size);
    index += size;
    playload_size = index;
    rtmp_conn_->SendVideoData(timestamp,playload,playload_size);

}

int RtmpPublisher::PushAudioFrame(uint8_t *data, uint32_t size)
{
    {
        static long c = 0; ++c;
        if(c <= 2 || c % 400 == 0)
        {
            qInfo() << "[DIAG-PTR] AUDIO this=" << (void*)this
                    << " conn=" << (void*)rtmp_conn_.get()
                    << " closed=" << (rtmp_conn_ ? rtmp_conn_->IsClosed() : true)
                    << " publishing=" << (rtmp_conn_ ? rtmp_conn_->IsPublishing() : false);
        }
    }

    if(rtmp_conn_ == nullptr || rtmp_conn_->IsClosed() || size <= 0)
    {
        return -1;
    }
    // [FIX-C26] publish 完成前不发送（原 if 曾被编码事故吞进注释）
    if(!rtmp_conn_->IsPublishing())
    {
        return 0;
    }

    // [FIX-C56] 音频推送不再依赖 has_key_frame_ 与 audio_codec_id 判定。
    //           原来这两个条件任一不满足就会静默丢弃音频，
    //           表现为客户端编码正常、服务端却收不到任何音频帧。
    //           音频与视频关键帧本就无关，只要 publish 完成即可发送。
    if(true)
    {
        uint64_t timestamp = timestamp_.Elapsed();
        uint32_t play_size = size + 2;
        std::shared_ptr<char> playload(new char[size + 2],std::default_delete<char[]>());
        //填充字段
        playload.get()[0] = 0xAF;
        playload.get()[1] = 1;
        memcpy(playload.get() + 2 ,data,size);
        rtmp_conn_->SendAudioData(timestamp,playload,play_size);
    }
    return 0;
}

void RtmpPublisher::Close()
{
    if(rtmp_conn_)
    {
        std::shared_ptr<RtmpConnection> con = rtmp_conn_;
        rtmp_conn_ = nullptr;
        con->DisConnect();
        has_key_frame_ = false;
    }

}

bool RtmpPublisher::IsConnected()
{
    if(rtmp_conn_)
    {
        return (!rtmp_conn_->IsClosed());
    }
    return false;
}

bool RtmpPublisher::IsKeyFrame(uint8_t *data, uint32_t size)
{
    // [FIX-C32] data �� AVCC ��ʽ��ÿ NALU ǰ 4 �ֽڴ�˳��ȣ������� Annex-B��
    //           ԭ������ʼ���ж��� AVCC �±�ȻʧЧ������ has_key_frame_ ��Ϊ false��
    //           ��Ƶ֡ȫ��������ȥ�����ﰴ AVCC ������ NALU ���͡�
    if(data != nullptr && size >= 5)
    {
        uint32_t pos = 0;
        while(pos + 4 <= size)
        {
            uint32_t nalLen = ((uint32_t)(uint8_t)data[pos]   << 24)
                            | ((uint32_t)(uint8_t)data[pos+1] << 16)
                            | ((uint32_t)(uint8_t)data[pos+2] << 8)
                            |  (uint32_t)(uint8_t)data[pos+3];
            if(nalLen == 0 || pos + 4 + nalLen > size) break;
            uint8_t t = data[pos+4] & 0x1f;
            if(t == 5 || t == 7) return true;
            pos += 4 + nalLen;
        }
    }
    return false;
}

