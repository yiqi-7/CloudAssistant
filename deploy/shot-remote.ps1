$ErrorActionPreference = 'Continue'
Add-Type -AssemblyName System.Drawing

Add-Type @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public class Shot {
    public delegate bool EP(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EP cb, IntPtr l);
    [DllImport("user32.dll")] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out R r);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
    [StructLayout(LayoutKind.Sequential)] public struct R { public int L,T,Rr,B; }
    public static List<IntPtr> F(uint[] pids){
        var l = new List<IntPtr>();
        EnumWindows((h,x)=>{
            uint p; GetWindowThreadProcessId(h, out p);
            if(!IsWindowVisible(h)) return true;
            foreach(var q in pids) if(q==p){ l.Add(h); break; }
            return true; }, IntPtr.Zero);
        return l;
    }
}
"@

$root = (Get-ChildItem 'F:\Notes' -Directory | Where-Object { $_.Name -match '^[\u4E00-\u9FA5]+$' } | Select-Object -First 1).FullName
$run  = "$root\ECloudAssistant\build\run"
$exe  = "$run\ECloudAssistant.exe"
$ev   = "$root\deploy\evidence"
New-Item -ItemType Directory -Path $ev -Force | Out-Null

Get-ChildItem "$run\client*.log" -ErrorAction SilentlyContinue | Remove-Item -Force
Get-Process ECloudAssistant -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 1

$j1 = Start-Job -ArgumentList $run,$exe -ScriptBlock { param($d,$e) Set-Location $d; & $e '--id' '111' }
# 等实例1 真正起来（最多 20 秒）
for ($k = 0; $k -lt 20; $k++) {
    Start-Sleep -Seconds 1
    if (@(Get-Process ECloudAssistant -ErrorAction SilentlyContinue).Count -ge 1) { break }
}
Start-Sleep -Seconds 7
"instance1 procs: $(@(Get-Process ECloudAssistant -ErrorAction SilentlyContinue).Count)"

$j2 = Start-Job -ArgumentList $run,$exe -ScriptBlock { param($d,$e) Set-Location $d; & $e '--id' '222' '--remote' '111' }
# 等实例2 起来
for ($k = 0; $k -lt 20; $k++) {
    Start-Sleep -Seconds 1
    if (@(Get-Process ECloudAssistant -ErrorAction SilentlyContinue).Count -ge 2) { break }
}
"instance2 procs: $(@(Get-Process ECloudAssistant -ErrorAction SilentlyContinue).Count)"

# 等推流 + 拉流建立并播若干帧
Start-Sleep -Seconds 22

$procs = @(Get-Process ECloudAssistant -ErrorAction SilentlyContinue)
"procs: $(($procs | ForEach-Object { $_.Id }) -join ',')"
$wins = [Shot]::F(($procs | ForEach-Object { [uint32]$_.Id }))
"windows: $($wins.Count)"

$i = 0
foreach ($h in $wins) {
    $sb = New-Object System.Text.StringBuilder 512
    [Shot]::GetWindowText($h, $sb, 512) | Out-Null
    $title = $sb.ToString()
    $r = New-Object Shot+R
    [Shot]::GetWindowRect($h, [ref]$r) | Out-Null
    $w = $r.Rr - $r.L; $ht = $r.B - $r.T
    if ($w -le 100 -or $ht -le 100) { continue }
    $i++

    # 强制置顶
    [Shot]::ShowWindow($h, 9) | Out-Null      # SW_RESTORE
    [Shot]::BringWindowToTop($h) | Out-Null
    [Shot]::SetForegroundWindow($h) | Out-Null
    Start-Sleep -Milliseconds 1500

    # 方式1: PrintWindow(整窗)
    $bmp = New-Object System.Drawing.Bitmap $w, $ht
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $hdc = $g.GetHdc()
    [Shot]::PrintWindow($h, $hdc, 2) | Out-Null
    $g.ReleaseHdc($hdc); $g.Dispose()
    $p1 = "$ev\shot$i`_pw_$($title -replace '[^\w]','_').png"
    $bmp.Save($p1, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()

    # 方式2: 直接抓屏该区域（窗口已置顶）
    $r2 = New-Object Shot+R
    [Shot]::GetWindowRect($h, [ref]$r2) | Out-Null
    $w2 = $r2.Rr - $r2.L; $h2 = $r2.B - $r2.T
    if ($w2 -gt 0 -and $h2 -gt 0) {
        $bmp2 = New-Object System.Drawing.Bitmap $w2, $h2
        $g2 = [System.Drawing.Graphics]::FromImage($bmp2)
        $g2.CopyFromScreen($r2.L, $r2.T, 0, 0, (New-Object System.Drawing.Size $w2, $h2))
        $g2.Dispose()
        $p2 = "$ev\shot$i`_screen_$($title -replace '[^\w]','_').png"
        $bmp2.Save($p2, [System.Drawing.Imaging.ImageFormat]::Png); $bmp2.Dispose()
        "  [$i] '$title' ${w2}x${h2} -> $p2"
    }
}

"=== 拉流端日志 ==="
Get-Content "$run\client_222.log" -ErrorAction SilentlyContinue | Where-Object { $_ -notmatch 'TCP-TX|SELECT|TCP-RX' } | Select-Object -Last 10

Get-Process ECloudAssistant -ErrorAction SilentlyContinue | Stop-Process -Force
Remove-Job -Job $j1,$j2 -Force -ErrorAction SilentlyContinue