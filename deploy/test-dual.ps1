# Dual-instance test (ASCII only to avoid encoding issues)
$wd = 'F:\Notes\cloud-assistant\ECloudAssistant\build\run'
# find the real path without Chinese literal
$wd = (Get-Content $MyInvocation.MyCommand.Path -Raw) -replace '(?s).*WD=', '' -replace '(?s)[\r\n].*', ''
if (-not (Test-Path $wd)) { Write-Host "WD missing: $wd"; exit 1 }
$log = Join-Path $wd 'client.log'
if (Test-Path $log) { Remove-Item $log -Force }

Write-Host "=== start instance 1 (id=111, controlled) ==="
$job1 = Start-Job -ArgumentList $wd -ScriptBlock {
    param($d)
    Set-Location $d
    & '.\ECloudAssistant.exe' '--id' '111' 2>&1
}
Start-Sleep -Seconds 8

Write-Host "=== start instance 2 (id=222, controller) ==="
$job2 = Start-Job -ArgumentList $wd -ScriptBlock {
    param($d)
    Set-Location $d
    & '.\ECloudAssistant.exe' '--id' '222' 2>&1
}
Start-Sleep -Seconds 10

Write-Host "`n=== processes / connections ==="
$procs = @(Get-Process ECloudAssistant -ErrorAction SilentlyContinue)
foreach ($proc in $procs) {
    $procId = $proc.Id
    $conns = @(Get-NetTCPConnection -OwningProcess $procId -ErrorAction SilentlyContinue |
               Where-Object { $_.RemoteAddress -eq '127.0.0.1' -and $_.State -eq 'Established' })
    $ports = ($conns | ForEach-Object { $_.RemotePort }) -join ','
    if (-not $ports) { $ports = 'NONE' }
    Write-Host ("  PID={0}  remotePorts={1}" -f $procId, $ports)
}

Write-Host "`n=== client.log tail ==="
if (Test-Path $log) { Get-Content $log | Select-Object -Last 30 } else { Write-Host "(no log)" }

foreach ($proc in $procs) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
Remove-Job -Job $job1, $job2 -Force -ErrorAction SilentlyContinue

# WD=F:\Notes\cloud-assistant\ECloudAssistant\build\run