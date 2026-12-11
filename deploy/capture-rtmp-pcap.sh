set -e
command -v tcpdump >/dev/null 2>&1 || sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq tcpdump 2>&1 | tail -2
sudo rm -f /tmp/rtmp.pcap
echo "=== 开始抓包 35 秒 ==="
sudo timeout 35 tcpdump -i any -s 0 -w /tmp/rtmp.pcap 'tcp port 1935' 2>/dev/null
echo "=== 抓包结束 ==="
sudo ls -l /tmp/rtmp.pcap
sudo chmod 666 /tmp/rtmp.pcap 2>/dev/null || true