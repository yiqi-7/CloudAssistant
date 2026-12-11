set -e
f=/opt/yunzhujiao/src/RtmpServer/RtmpConnection.cpp
python3 - "$f" <<'PY'
import sys
p=sys.argv[1]
s=open(p,encoding='utf-8',errors='surrogateescape').read()

# 移除旧的诊断
import re
s = re.sub(r'\n    // \[诊断\].*?\n    \}\n', '\n', s, flags=re.S)

idx = s.find('bool RtmpConnection::OnRead')
brace = s.find('{', idx)
inject = (
'\n    // [诊断2] 详细握手状态\n'
'    {\n'
'        static int n = 0;\n'
'        if(n < 60)\n'
'        {\n'
'            printf("[DIAG2] #%d fd=%d readable=%u completed=%d state=%d\\n",\n'
'                   n, channel_ ? channel_->GetSocket() : -1,\n'
'                   (unsigned)buffer.ReadableBytes(),\n'
'                   (int)handshake_->IsCompleted(), (int)state_);\n'
'            fflush(stdout);\n'
'            ++n;\n'
'        }\n'
'    }\n'
)
s = s[:brace+1] + inject + s[brace+1:]

# 在 Parse 之后打印结果
old = 'int res_size = handshake_->Parse(buffer,res.get(),4096);'
new = ('int res_size = handshake_->Parse(buffer,res.get(),4096);\n'
       '        {\n'
       '            static int n2 = 0;\n'
       '            if(n2 < 30)\n'
       '            {\n'
       '                printf("[DIAG2] Parse res_size=%d completed=%d remain=%u\\n",\n'
       '                       res_size, (int)handshake_->IsCompleted(),\n'
       '                       (unsigned)buffer.ReadableBytes());\n'
       '                fflush(stdout);\n'
       '                ++n2;\n'
       '            }\n'
       '        }')
if old in s and 'DIAG2] Parse' not in s:
    s = s.replace(old, new, 1)

open(p,'w',encoding='utf-8',errors='surrogateescape').write(s)
print("[OK] 诊断已更新")
PY

cd /opt/yunzhujiao/build && make -j2 RtmpSvr 2>&1 | tail -3
cp -f /opt/yunzhujiao/build/bin/RtmpSvr /opt/yunzhujiao/bin/RtmpSvr
sudo systemctl restart yzj-rtmp
sleep 2
sudo systemctl is-active yzj-rtmp
sudo truncate -s 0 /opt/yunzhujiao/logs/rtmp.log 2>/dev/null || true
echo "ready"