$ErrorActionPreference = 'Continue'

# 用相对路径定位（避免中文字符编码问题）
$root = Split-Path -Parent $PSScriptRoot
$exe  = Join-Path $root 'ECloudAssistant\build\run\ECloudAssistant.exe'
$wd   = Join-Path $root 'ECloudAssistant\build\run'

"exe = $exe"
if (-not (Test-Path -LiteralPath $exe)) { "ERROR: not found"; exit 1 }

$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $exe
$psi.WorkingDirectory = $wd
$psi.UseShellExecute = $false
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true

$p = [System.Diagnostics.Process]::Start($psi)
"client started pid=$($p.Id)"
Start-Sleep -Seconds 4

if ($p.HasExited) {
    "EXITED early code=$($p.ExitCode)"
    $e = $p.StandardError.ReadToEnd()
    if ($e.Trim()) { "--- stderr ---"; $e }
    exit 1
}

function Show-Conns {
    $c = Get-NetTCPConnection -OwningProcess $p.Id -ErrorAction SilentlyContinue |
         Where-Object { $_.RemoteAddress -eq '127.0.0.1' }
    if ($c) { foreach ($x in $c) { "  -> {0}:{1}  state={2}" -f $x.RemoteAddress, $x.RemotePort, $x.State } }
    else { "  (no connection to server)" }
}

"=== 4s 后 ==="; Show-Conns
Start-Sleep -Seconds 6
$p.Refresh()
"alive: CPU=$([math]::Round($p.TotalProcessorTime.TotalSeconds,1))s WS=$([math]::Round($p.WorkingSet64/1MB))MB"
"=== 10s 后 ==="; Show-Conns

$p.Kill(); $p.WaitForExit()
$e = ''
try { $e = $p.StandardError.ReadToEnd() } catch {}
if ($e.Trim()) { "--- stderr ---"; $e }