# 端到端媒体验证：启动双实例，再用独立 FFmpeg 播放器拉流，统计真实解码帧数
$ErrorActionPreference = 'Continue'
$root = (Get-ChildItem 'F:\Notes' -Directory | Where-Object { $_.Name -match '^[\u4E00-\u9FA5]+$' } | Select-Object -First 1).FullName
$run  = "$root\ECloudAssistant\build\run"
$exe  = "$run\ECloudAssistant.exe"
$ff   = 'E:\Environment\ffmpeg-6.0-full_build-shared\bin\ffmpeg.exe'

Get-ChildItem "$run\client*.log" -ErrorAction SilentlyContinue | Remove-Item -Force
Get-Process ECloudAssistant -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 1

# 1) 被控端
$j1 = Start-Job -ArgumentList $run,$exe -ScriptBlock { param($d,$e) Set-Location $d; & $e '--id' '111' }
for ($k=0; $k -lt 20; $k++) { Start-Sleep -Seconds 1; if (@(Get-Process ECloudAssistant -ErrorAction SilentlyContinue).Count -ge 1) { break } }
Start-Sleep -Seconds 7
"instance1 up: $(@(Get-Process ECloudAssistant -ErrorAction SilentlyContinue).Count)"

# 2) 控制端（触发 CreateStream，被控端开始推流）
$j2 = Start-Job -ArgumentList $run,$exe -ScriptBlock { param($d,$e) Set-Location $d; & $e '--id' '222' '--remote' '111' }
for ($k=0; $k -lt 20; $k++) { Start-Sleep -Seconds 1; if (@(Get-Process ECloudAssistant -ErrorAction SilentlyContinue).Count -ge 2) { break } }
"instance2 up: $(@(Get-Process ECloudAssistant -ErrorAction SilentlyContinue).Count)"

# 3) 等推流就绪
Start-Sleep -Seconds 12

# 4) 用独立 ffmpeg 当播放器拉流，统计解码帧
"=== FFmpeg 拉流验证（8 秒）==="
$args = @('-hide_banner','-loglevel','info','-rtmp_live','live',
          '-i','rtmp://127.0.0.1:1935/live/111_2',
          '-t','8','-f','null','-')
$out = & $ff @args 2>&1 | Out-String
$out -split "`n" | Where-Object { $_ -match 'Stream #|Video:|frame=|fps=|time=|bitrate|Input #|error|Error|failed' } | Select-Object -First 25

"=== 客户端日志关键行 ==="
Get-Content "$run\client_111.log" -ErrorAction SilentlyContinue | Where-Object { $_ -match 'publish|Publish|EncodeVideo|streamaddr' } | Select-Object -Skip 3 -First 3
Get-Content "$run\client_222.log" -ErrorAction SilentlyContinue | Where-Object { $_ -match '远程|播放|publish' } | Select-Object -Last 5

Get-Process ECloudAssistant -ErrorAction SilentlyContinue | Stop-Process -Force
Remove-Job -Job $j1,$j2 -Force -ErrorAction SilentlyContinue