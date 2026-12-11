set -e
f=/opt/yunzhujiao/src/RtmpServer/RtmpConnection.cpp
echo "=== 修改前 OnRead 片段 ==="
sed -n '/bool RtmpConnection::OnRead/,/^}/p' "$f"

python3 - "$f" <<'PY'
import sys
p=sys.argv[1]
s=open(p,encoding='utf-8',errors='surrogateescape').read()

# 1) 在 OnRead 入口打印
old_read = s[s.find('bool RtmpConnection::OnRead'):]
idx = s.find('bool RtmpConnection::OnRead')
if idx < 0:
    print("[WARN] OnRead not found")
else:
    brace = s.find('{', idx)
    inject = ('\n    // [诊断] 打印收到的数据量，确认推流端/拉流端是否真的发数据过来\n'
              '    {\n'
              '        static int diag_n = 0;\n'
              '        if(diag_n < 40)\n'
              '        {\n'
              '            printf("[DIAG] OnRead readable=%u state=%d\\n",\n'
              '                   (unsigned)buffer.ReadableBytes(), (int)state_);\n'
              '            fflush(stdout);\n'
              '            ++diag_n;\n'
              '        }\n'
              '    }\n')
    s = s[:brace+1] + inject + s[brace+1:]
    print("[OK] OnRead 诊断已注入")

open(p,'w',encoding='utf-8',errors='surrogateescape').write(s)
PY

cd /opt/yunzhujiao/build && make -j2 RtmpSvr 2>&1 | tail -5
cp -f /opt/yunzhujiao/build/bin/RtmpSvr /opt/yunzhujiao/bin/RtmpSvr
sudo systemctl restart yzj-rtmp
sleep 3
sudo systemctl is-active yzj-rtmp
sudo truncate -s 0 /opt/yunzhujiao/logs/rtmp.log 2>/dev/null || true
echo "=== 已重启 ==="