set -e
echo "[对照实验] 启动隔离 mediamtx :1936"

cat > /tmp/mtx-test.yml <<'YML'
logLevel: info
rtsp: no
rtmp: yes
rtmpAddress: :1936
hls: no
webrtc: no
srt: no
api: no
metrics: no
paths:
  all_others:
YML

pkill -f "mediamtx /tmp/mtx-test.yml" 2>/dev/null || true
sleep 1
nohup mediamtx /tmp/mtx-test.yml > /tmp/mtx-test.log 2>&1 &
sleep 3
echo "--- 监听 ---"
ss -tln | grep -E ":1936" || echo "  未监听"
echo "--- 日志 ---"
tail -6 /tmp/mtx-test.log