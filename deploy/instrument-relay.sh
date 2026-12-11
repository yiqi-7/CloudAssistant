set -e
echo "[诊断] 给 RtmpSession 加转发链路日志"
python3 - <<'PY'
import io
p = "/opt/yunzhujiao/src/RtmpServer/RtmpSession.cpp"
s = io.open(p, encoding="utf-8", errors="surrogateescape").read()

if "[DIAG-RELAY]" in s:
    print("  [SKIP] 已存在"); raise SystemExit

# AddSink 里打印
old_add = """void RtmpSession::AddSink(std::shared_ptr<RtmpSink> sink)
{
    std::lock_guard<std::mutex> lock(mutex_);"""
new_add = """void RtmpSession::AddSink(std::shared_ptr<RtmpSink> sink)
{
    std::lock_guard<std::mutex> lock(mutex_);
    // [DIAG-RELAY] 观察谁加入了 session
    printf("[DIAG-RELAY] AddSink id=%u isPublisher=%d isPlayer=%d\\n",
           (unsigned)sink->GetId(), (int)sink->IsPublisher(), (int)sink->IsPlayer());
    fflush(stdout);"""
if old_add in s:
    s = s.replace(old_add, new_add, 1)
    print("  [OK] AddSink 日志")

# SendMediaData 入口打印
old_send = """void RtmpSession::SendMediaData(uint8_t type, uint64_t timestamp, std::shared_ptr<char> data, uint32_t size)
{
    std::lock_guard<std::mutex> lock(mutex_);"""
new_send = """void RtmpSession::SendMediaData(uint8_t type, uint64_t timestamp, std::shared_ptr<char> data, uint32_t size)
{
    std::lock_guard<std::mutex> lock(mutex_);
    // [DIAG-RELAY] 统计转发：sinks 数量、时间戳、大小
    {
        static long relay_n = 0;
        static long player_n = 0;
        if(relay_n < 8 || relay_n % 60 == 0)
        {
            int players = 0;
            for(auto& kv : rtmp_sinks_)
            {
                auto c = kv.second.lock();
                if(c && c->IsPlayer()) ++players;
            }
            if(players > 0) player_n++;
            printf("[DIAG-RELAY] SendMediaData type=%u ts=%llu size=%u sinks=%zu players=%d\\n",
                   (unsigned)type, (unsigned long long)timestamp, size,
                   rtmp_sinks_.size(), players);
            fflush(stdout);
        }
        ++relay_n;
    }"""
if old_send in s:
    s = s.replace(old_send, new_send, 1)
    print("  [OK] SendMediaData 日志")

if "#include <cstdio>" not in s:
    s = "#include <cstdio>\n" + s
io.open(p, "w", encoding="utf-8", errors="surrogateescape").write(s)
PY

cd /opt/yunzhujiao/build && make -j2 RtmpSvr 2>&1 | tail -3
cp -f /opt/yunzhujiao/build/bin/RtmpSvr /opt/yunzhujiao/bin/RtmpSvr
sudo systemctl restart yzj-rtmp
sleep 2
sudo systemctl is-active yzj-rtmp
sudo truncate -s 0 /opt/yunzhujiao/logs/rtmp.log
echo ready