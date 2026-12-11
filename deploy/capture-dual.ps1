# 完整验证：双开 + 远程连接 + 截图证明画面
$ErrorActionPreference = 'Continue'

$root = (Get-ChildItem 'F:\Notes' -Directory | Where-Object { $_.Name -match '^[\u4E00-\u9FA5]+$' } | Select-Object -First 1).FullName
$run = "$root\ECloudAssistant\build\run"
$exe = "$run\ECloudAssistant.exe"
$log = "$run\client.log"
$outDir = "$root\deploy\evidence"
if (-not (Test-Path $outDir)) { New-Item -ItemType Directory -Path $outDir | Out-Null }

Remove-Item $log -ErrorAction SilentlyContinue
Get-Process ECloudAssistant -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 2

Write-Host "=== start controlled (id=111) ==="
$j1 = Start-Job -ArgumentList $run,$exe -ScriptBlock {
    param($d,$e); Set-Location $d; & $e '--id' '111'
}
Start-Sleep -Seconds 9

Write-Host "=== start controller (id=222 -> 111) ==="
$j2 = Start-Job -ArgumentList $run,$exe -ScriptBlock {
    param($d,$e); Set-Location $d; & $e '--id' '222' '--remote' '111'
}

# 等待推送/拉流完成
Start-Sleep -Seconds 28

Write-Host "=== processes and connections ==="
$procs = @(Get-Process ECloudAssistant -ErrorAction SilentlyContinue)
foreach ($p in $procs) {
    $c = @(Get-NetTCPConnection -OwningProcess $p.Id -ErrorAction SilentlyContinue |
           Where-Object { $_.RemoteAddress -eq '127.0.0.1' -and $_.State -eq 'Established' })
    Write-Host ("  PID={0} threads={1} WS={2}MB ports={3}" -f `
        $p.Id, $p.Threads.Count, [math]::Round($p.WorkingSet64/1MB), (($c | ForEach-Object { $_.RemotePort }) -join '+'))
}

# ---- 截图所有 ECloudAssistant 窗口 ----
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public class Win {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll")] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint f);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L,T,R,B; }
    public static List<IntPtr> Find(uint[] pids) {
        var list = new List<IntPtr>();
        EnumWindows((h,l) => {
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (!IsWindowVisible(h)) return true;
            foreach (var p in pids) if (p == pid) { list.Add(h); break; }
            return true;
        }, IntPtr.Zero);
        return list;
    }
}
"@

$pids = $procs | ForEach-Object { [uint32]$_.Id }
$wins = [Win]::Find($pids)
Write-Host "`n=== found $($wins.Count) windows ==="

$idx = 0
foreach ($h in $wins) {
    $idx++
    $sb = New-Object System.Text.StringBuilder 512
    [Win]::GetWindowText($h, $sb, 512) | Out-Null
    $title = $sb.ToString()
    $r = New-Object Win+RECT
    [Win]::GetWindowRect($h, [ref]$r) | Out-Null
    $w = $r.R - $r.L; $ht = $r.B - $r.T
    if ($w -le 0 -or $ht -le 0) { Write-Host "  [$idx] skip zero-size '$title'"; continue }

    Write-Host "  [$idx] '$title' ${w}x${ht}"
    [Win]::SetForegroundWindow($h) | Out-Null
    Start-Sleep -Milliseconds 600

    $bmp = New-Object System.Drawing.Bitmap $w, $ht
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $hdc = $g.GetHdc()
    $ok = [Win]::PrintWindow($h, $hdc, 2)   # PW_RENDERFULLCONTENT
    $g.ReleaseHdc($hdc); $g.Dispose()
    if (-not $ok) {
        $bmp.Dispose()
        $bmp = New-Object System.Drawing.Bitmap $w, $ht
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.CopyFromScreen($r.L, $r.T, 0, 0, (New-Object System.Drawing.Size $w, $ht))
        $g.Dispose()
    }
    $safe = ($title -replace '[^\w\-]', '_')
    if (-not $safe) { $safe = "win$idx" }
    $path = Join-Path $outDir ("dual_{0}_{1}.png" -f $idx, $safe)
    $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    Write-Host "       saved: $path ($((Get-Item $path).Length) bytes)"
}

Write-Host "`n=== client.log (media related) ==="
if (Test-Path $log) {
    Get-Content $log | Where-Object { $_ -match 'push|streamAddr|play|Play|begin|frame|Video|Audio|error|fail|Fail' } |
        Select-Object -Last 25
}

Write-Host "`n=== keep windows for 3s then close ==="
Start-Sleep -Seconds 3
foreach ($p in $procs) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
Remove-Job -Job $j1,$j2 -Force -ErrorAction SilentlyContinue
Write-Host "done"