set -e
echo "=== 停止 systemd 服务，用 gdb 跑 RtmpSvr ==="
sudo systemctl stop yzj-rtmp
sleep 1
pkill -f RtmpSvr 2>/dev/null || true
sleep 1

cd /opt/yunzhujiao
sudo rm -f /tmp/rtmp_gdb.log
# gdb 在崩溃时打印 backtrace 后退出
sudo nohup gdb -batch -ex "set pagination off" -ex "run" -ex "echo \n===CRASH===\n" -ex "thread apply all bt" -ex "info registers rip" ./bin/RtmpSvr > /tmp/rtmp_gdb.log 2>&1 &
echo "gdb started, waiting 6s..."
sleep 6
echo "=== 监听检查 ==="
ss -tlnp 2>/dev/null | grep 1935 || echo "  未监听"