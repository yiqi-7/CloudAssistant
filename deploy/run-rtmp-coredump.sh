set -e
echo "=== 停止服务，手动跑（开 core dump）==="
sudo systemctl stop yzj-rtmp
sleep 1
sudo pkill -x RtmpSvr 2>/dev/null || true
sleep 1
sudo rm -f /tmp/core.*

cd /opt/yunzhujiao
# 用 bash -c 设置 ulimit 后再启动
sudo bash -c 'ulimit -c unlimited; cd /opt/yunzhujiao && exec ./bin/RtmpSvr' > /tmp/rtmp_manual.log 2>&1 &
sleep 4
echo "=== 监听 ==="
ss -tlnp 2>/dev/null | grep 1935 || echo "  未监听"
echo "=== core 限制 ==="
pid=$(pgrep -x RtmpSvr | head -1)
echo "  pid=$pid"
sudo grep -E "Max core file size" /proc/$pid/limits 2>/dev/null
echo "core_pattern: $(cat /proc/sys/kernel/core_pattern)"