$ErrorActionPreference='Continue'
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;using System.Collections.Generic;using System.Runtime.InteropServices;using System.Text;
public class W9 {
  public delegate bool EP(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EP cb, IntPtr l);
  [DllImport("user32.dll")] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out R r);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
  [StructLayout(LayoutKind.Sequential)] public struct R { public int L,T,Rr,B; }
  public static List<IntPtr> F(uint[] pids){
    var l=new List<IntPtr>();
    EnumWindows((h,x)=>{ uint p; GetWindowThreadProcessId(h,out p);
      if(!IsWindowVisible(h)) return true;
      foreach(var q in pids) if(q==p){ l.Add(h); break; }
      return true; }, IntPtr.Zero);
    return l; }
}
"@
$root=(Get-ChildItem 'F:\Notes' -Directory | Where-Object { $_.Name -match '^[\u4E00-\u9FA5]+$' } | Select-Object -First 1).FullName
$run="$root\ECloudAssistant\build\run"; $exe="$run\ECloudAssistant.exe"
$ev="$root\deploy\evidence"
Get-Process ECloudAssistant -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 1
$j1=Start-Job -ArgumentList $run,$exe -ScriptBlock{param($d,$e) Set-Location $d; & $e '--id' '111'}
for($k=0;$k -lt 20;$k++){Start-Sleep -Seconds 1; if(@(Get-Process ECloudAssistant -ErrorAction SilentlyContinue).Count -ge 1){break}}
Start-Sleep -Seconds 8
$j2=Start-Job -ArgumentList $run,$exe -ScriptBlock{param($d,$e) Set-Location $d; & $e '--id' '222' '--remote' '111'}
for($k=0;$k -lt 20;$k++){Start-Sleep -Seconds 1; if(@(Get-Process ECloudAssistant -ErrorAction SilentlyContinue).Count -ge 2){break}}
Start-Sleep -Seconds 20
$procs=@(Get-Process ECloudAssistant -ErrorAction SilentlyContinue)
$wins=[W9]::F(($procs|ForEach-Object{[uint32]$_.Id}))
"窗口总数: $($wins.Count)"
$i=0
foreach($h in $wins){
  $sb=New-Object System.Text.StringBuilder 512
  [W9]::GetWindowText($h,$sb,512) | Out-Null
  $t=$sb.ToString()
  $r=New-Object W9+R
  [W9]::GetWindowRect($h,[ref]$r) | Out-Null
  $w=$r.Rr-$r.L; $ht=$r.B-$r.T
  "  [$($i+1)] title='$t' ${w}x${ht} pos=($($r.L),$($r.T))"
  if($w -le 100){continue}
  $i++
  [W9]::ShowWindow($h,9)|Out-Null
  [W9]::BringWindowToTop($h)|Out-Null
  [W9]::SetForegroundWindow($h)|Out-Null
  Start-Sleep -Milliseconds 1200
  # 重新取位置（置顶后可能变了）
  $r2=New-Object W9+R; [W9]::GetWindowRect($h,[ref]$r2)|Out-Null
  $w2=$r2.Rr-$r2.L; $h2=$r2.B-$r2.T
  if($w2 -le 0 -or $h2 -le 0){continue}
  $bmp=New-Object System.Drawing.Bitmap $w2,$h2
  $g=[System.Drawing.Graphics]::FromImage($bmp)
  $g.CopyFromScreen($r2.L,$r2.T,0,0,(New-Object System.Drawing.Size $w2,$h2))
  $g.Dispose()
  $p="$ev\final_$i`_$($t -replace '[^\w]','_').png"
  $bmp.Save($p,[System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
  "       -> $p ($((Get-Item $p).Length) bytes)"
}
$procs|Stop-Process -Force -ErrorAction SilentlyContinue
Remove-Job -Job $j1,$j2 -Force -ErrorAction SilentlyContinue