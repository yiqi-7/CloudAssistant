set -e
echo "[诊断] 服务端写路径计数"
python3 - <<'PY'
import io
p = "/opt/yunzhujiao/src/EdoyunNet/TcpConnection.cpp"
s = io.open(p, encoding="utf-8", errors="surrogateescape").read()
if "[DIAG-WR]" in s:
    print("  [SKIP] 已存在"); raise SystemExit

old = """    int ret = 0;
    bool empty = false;
    do
    {
        ret = write_buffer_->Send(channel_->GetSocket());
        if(ret < 0)
        {
            this->Close();
            mutex_.unlock();
            return;
        }
        empty = write_buffer_->IsEmpty();
    }while (0);"""
new = """    int ret = 0;
    bool empty = false;
    do
    {
        ret = write_buffer_->Send(channel_->GetSocket());
        // [DIAG-WR] 统计实际写出的字节数与缓冲区积压
        {
            static long wr_calls = 0, wr_bytes = 0, wr_err = 0, wr_lockfail = 0;
            ++wr_calls;
            if(ret > 0) wr_bytes += ret;
            else if(ret < 0) ++wr_err;
            if(wr_calls <= 5 || wr_calls % 300 == 0)
            {
                printf("[DIAG-WR] calls=%ld bytes=%ld err=%ld lockfail=%ld last_ret=%d pending=%u fd=%d\\n",
                       wr_calls, wr_bytes, wr_err, wr_lockfail, ret,
                       (unsigned)write_buffer_->Size(), channel_->GetSocket());
                fflush(stdout);
            }
        }
        if(ret < 0)
        {
            this->Close();
            mutex_.unlock();
            return;
        }
        empty = write_buffer_->IsEmpty();
    }while (0);"""
if old in s:
    s = s.replace(old, new, 1)
    print("  [OK] HandleWrite 计数")
else:
    print("  [WARN] 片段未匹配")

# try_lock 失败计数
old2 = """    if(!mutex_.try_lock())
    {
        // [FIX-S19] 关键修复"""
new2 = """    if(!mutex_.try_lock())
    {
        { static long lf = 0; ++lf;
          if(lf <= 3 || lf % 500 == 0) { printf("[DIAG-WR] try_lock 失败 %ld 次\\n", lf); fflush(stdout); } }
        // [FIX-S19] 关键修复"""
if old2 in s:
    s = s.replace(old2, new2, 1)
    print("  [OK] try_lock 失败计数")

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