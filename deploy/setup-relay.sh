set -e
echo "=== 创建一个独立 mediamtx 实例，只开 RTMP:19350 ==="
sudo mkdir -p /opt/yunzhujiao/relay
sudo tee /opt/yunzhujiao/relay/mediamtx.yml > /dev/null <<'YML'
###############################################
# 云助教 —— 独立 RTMP 中继实例
# 只用 RTMP，端口 19350，避免影响现有 mediamtx
###############################################
logLevel: info
logDestinations: [stdout]

# 关闭所有不需要的协议
rtsp: no
hls: no
webrtc: no
srt: no

# 只启用 RTMP
rtmp: yes
rtmpAddress: :19350
rtmpEncryption: "no"
rtmpServerKey: ""
rtmpServerCert: ""

# 允许任意路径推流/拉流（学习用途）
paths:
  all_others:
YML

sudo tee /etc/systemd/system/yzj-relay.service > /dev/null <<'UNIT'
[Unit]
Description=云助教 RTMP 中继 (mediamtx :19350)
After=network.target

[Service]
Type=simple
ExecStart=/usr/local/bin/mediamtx /opt/yunzhujiao/relay/mediamtx.yml
Restart=on-failure
RestartSec=3
StandardOutput=append:/opt/yunzhujiao/logs/relay.log
StandardError=append:/opt/yunzhujiao/logs/relay.log
MemoryMax=300M

NoNewPrivileges=true

[Install]
WantedBy=multi-user.target
UNIT

sudo systemctl daemon-reload
sudo systemctl enable yzj-relay >/dev/null 2>&1 || true
sudo systemctl restart yzj-relay
sleep 3
echo "=== 状态 ==="
sudo systemctl is-active yzj-relay
ss -tlnp 2>/dev/null | grep 19350 || echo "  未监听 19350"
echo "=== 日志 ==="
sudo tail -5 /opt/yunzhujiao/logs/relay.log 2>/dev/null