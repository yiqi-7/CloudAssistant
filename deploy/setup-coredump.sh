set -e
echo "=== 配置全局 core dump ==="
sudo mkdir -p /var/crash
sudo chmod 777 /var/crash
sudo sysctl -w kernel.core_pattern=/var/crash/core.%e.%p | tail -1
cat /proc/sys/kernel/core_pattern

echo "=== 修改 yzj-rtmp unit：去掉 PrivateTmp, 允许 core ==="
sudo python3 - <<'PY'
p='/etc/systemd/system/yzj-rtmp.service'
s=open(p).read()
s=s.replace('PrivateTmp=true\n','')
if 'LimitCORE' not in s:
    s=s.replace('[Service]\n','[Service]\nLimitCORE=infinity\n')
open(p,'w').write(s)
print("[OK] unit updated")
PY
sudo systemctl daemon-reload
sudo systemctl restart yzj-rtmp
sleep 3
sudo systemctl is-active yzj-rtmp
echo "=== core limit ==="
pid=$(pgrep -x RtmpSvr | head -1)
sudo grep "Max core" /proc/$pid/limits
sudo rm -f /var/crash/core.*
echo "ready"