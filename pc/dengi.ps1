# Мои деньги: программа для компьютера. Работает без интернета и без Claude.
# Записи лежат рядом, в папке «Мои деньги - записи». Страница видна только на этом компьютере.
param([string]$DataDir = (Join-Path $PSScriptRoot 'Мои деньги - записи'), [string]$TestInfo, [string]$Site = 'https://vlad-888.github.io/moi-dengi/')
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
$utf = New-Object Text.UTF8Encoding $false
# голос: включаем в окне русский язык и открываем диктовку Windows (Win + H)
function Initialize-Voice {
  if ('MoiDengi.Voice' -as [type]) { return }
  Add-Type -Namespace MoiDengi -Name Voice -MemberDefinition @'
[DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
[DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr w, IntPtr p);
[DllImport("user32.dll")] static extern IntPtr GetKeyboardLayout(uint t);
[DllImport("user32.dll")] static extern bool PostMessage(IntPtr w, uint m, IntPtr a, IntPtr b);
[DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
public static long Lang(IntPtr w) { return GetKeyboardLayout(GetWindowThreadProcessId(w, IntPtr.Zero)).ToInt64() & 0xFFFF; }
public static bool SetLang(IntPtr w, IntPtr layout) {
  long want = layout.ToInt64() & 0xFFFF;
  if (Lang(w) == want) return true;
  PostMessage(w, 0x50, IntPtr.Zero, layout);
  for (int i = 0; i < 20; i++) { System.Threading.Thread.Sleep(40); if (Lang(w) == want) { System.Threading.Thread.Sleep(120); return true; } }
  return false;
}
public static void WinH() { keybd_event(0x5B, 0, 1, UIntPtr.Zero); keybd_event(0x48, 0, 0, UIntPtr.Zero); keybd_event(0x48, 0, 2, UIntPtr.Zero); keybd_event(0x5B, 0, 3, UIntPtr.Zero); }
'@
}
function Start-Dictation {
  Initialize-Voice
  $ru = [Windows.Forms.InputLanguage]::InstalledInputLanguages | Where-Object { $_.Culture.TwoLetterISOLanguageName -eq 'ru' } | Select-Object -First 1
  if (-not $ru) { return 'none' }
  $ok = [MoiDengi.Voice]::SetLang([MoiDengi.Voice]::GetForegroundWindow(), $ru.Handle)
  [MoiDengi.Voice]::WinH()
  if ($ok) { 'ru' } else { 'other' }
}
# новая версия: берём только свои файлы со своей страницы, сверяем их и меняем разом; записи не трогаем
function Update-App {
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  $wc = New-Object Net.WebClient; $n = [DateTime]::Now.Ticks
  $v = $utf.GetString($wc.DownloadData("$($Site)version.json?u=$n")) | ConvertFrom-Json
  $new = Join-Path $PSScriptRoot 'новая версия'; $old = Join-Path $PSScriptRoot 'прошлая версия'
  [void][IO.Directory]::CreateDirectory($new); [void][IO.Directory]::CreateDirectory($old)
  $names = @('dengi.html', 'dengi.ps1')
  foreach ($f in $names) {
    $to = Join-Path $new $f; $wc.DownloadFile("$($Site)pc/$($f)?u=$n", $to)
    if ((Get-FileHash -LiteralPath $to -Algorithm SHA256).Hash -ne $v.pc.$f) { throw 'файл скачался не полностью' }
  }
  foreach ($f in $names) { Copy-Item -LiteralPath (Join-Path $PSScriptRoot $f) -Destination (Join-Path $old $f) -Force }
  try { foreach ($f in $names) { Copy-Item -LiteralPath (Join-Path $new $f) -Destination (Join-Path $PSScriptRoot $f) -Force } }
  catch { foreach ($f in $names) { Copy-Item -LiteralPath (Join-Path $old $f) -Destination (Join-Path $PSScriptRoot $f) -Force }; throw }
}
# чек с фото: распознавание встроено в Windows, снимок никуда не отправляется и не сохраняется
function Wait-Op($op, $type) {
  $m = [WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
  $t = $m.MakeGenericMethod($type).Invoke($null, @($op)); [void]$t.Wait(30000); $t.Result
}
function Read-Photo([byte[]]$bytes) {
  Add-Type -AssemblyName System.Runtime.WindowsRuntime
  [void][Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType = WindowsRuntime]
  [void][Windows.Graphics.Imaging.BitmapDecoder, Windows.Graphics, ContentType = WindowsRuntime]
  [void][Windows.Graphics.Imaging.SoftwareBitmap, Windows.Graphics, ContentType = WindowsRuntime]
  $s = [IO.WindowsRuntimeStreamExtensions]::AsRandomAccessStream((New-Object IO.MemoryStream (, $bytes)))
  $d = Wait-Op ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($s)) ([Windows.Graphics.Imaging.BitmapDecoder])
  $b = Wait-Op ($d.GetSoftwareBitmapAsync([Windows.Graphics.Imaging.BitmapPixelFormat]::Bgra8, [Windows.Graphics.Imaging.BitmapAlphaMode]::Premultiplied)) ([Windows.Graphics.Imaging.SoftwareBitmap])
  $list = foreach ($g in [Windows.Media.Ocr.OcrEngine]::AvailableRecognizerLanguages) {
    if ($g.LanguageTag -notmatch '^(de|en|ru|uk|pl)') { continue }
    $o = Wait-Op ([Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage($g).RecognizeAsync($b)) ([Windows.Media.Ocr.OcrResult])
    $w = @(foreach ($n in $o.Lines) { foreach ($x in $n.Words) { $r = $x.BoundingRect; , @($x.Text, [int]$r.X, [int]$r.Y, [int]$r.Width, [int]$r.Height) } })
    @{ lang = $g.LanguageTag; angle = [double]$o.TextAngle; words = $w }
  }
  ConvertTo-Json @($list) -Depth 5 -Compress
}
function Show-Error($t) { [void][Windows.Forms.MessageBox]::Show($t, 'Мои деньги', 'OK', 'Error') }

$prof = Join-Path $env:LOCALAPPDATA 'MoiDengi'
# второе окно не нужно: показываем уже открытое
$first = $false
$mutex = New-Object Threading.Mutex $true, $(if ($TestInfo) { 'MoiDengiTest' } else { 'MoiDengiApp' }), ([ref]$first)
if (-not $first) {
  # уже открыта: показываем её окно, даже свёрнутое; если с тех пор поставили новую версию, меняем старую на новую
  $was = $null
  try { $was = Get-CimInstance Win32_Process -Filter "Name='msedge.exe' OR Name='brave.exe' OR Name='chrome.exe'" | Where-Object { $_.CommandLine -like "*--user-data-dir=`"$prof`"*" -and $_.CommandLine -notlike '*--type=*' } | Select-Object -First 1 | ForEach-Object { Get-Process -Id $_.ProcessId } } catch {}
  $fresh = (Get-ChildItem -LiteralPath $PSScriptRoot -File | Where-Object { $_.Name -in 'dengi.html', 'dengi.ps1' } | Measure-Object LastWriteTime -Maximum).Maximum
  if (-not $was -or $was.StartTime -lt $fresh) {
    if ($was) { try { [void]$was.CloseMainWindow(); if (-not $was.WaitForExit(3000)) { $was.Kill() } } catch {} }
    try { $first = $mutex.WaitOne(8000) } catch [Threading.AbandonedMutexException] { $first = $true }
    if (-not $first) { Show-Error 'Программа ещё закрывается. Подожди немного и открой её снова.'; return }
  } else {
    Add-Type -Namespace MoiDengi -Name Win -MemberDefinition '[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr w, int c); [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr w); [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr w);'
    $h = $was.MainWindowHandle
    if ([MoiDengi.Win]::IsIconic($h)) { [void][MoiDengi.Win]::ShowWindow($h, 9) }
    [void][MoiDengi.Win]::SetForegroundWindow($h)
    try { [void](New-Object -ComObject WScript.Shell).AppActivate($was.Id) } catch {}
    return
  }
}

$http = $null
try {
  $file = Join-Path $DataDir 'data.json'; $bak = Join-Path $DataDir 'копии'
  [void][IO.Directory]::CreateDirectory($bak)
  # каждый день, когда программу открывают, остаётся копия; храним последние 60
  if (Test-Path -LiteralPath $file) {
    $c = Join-Path $bak ((Get-Date -Format 'yyyy-MM-dd') + '.json')
    if (-not (Test-Path -LiteralPath $c)) { Copy-Item -LiteralPath $file -Destination $c }
    Get-ChildItem -LiteralPath $bak -Filter '????-??-??.json' | Sort-Object Name -Descending | Select-Object -Skip 60 | Remove-Item -Force -Confirm:$false
  }

  # свободный порт, доступный только с этого компьютера
  $l = New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Loopback), 0; $l.Start(); $port = $l.LocalEndpoint.Port; $l.Stop()
  $http = New-Object Net.HttpListener; $http.Prefixes.Add("http://localhost:$port/"); $http.Start()
  # ключ не даёт другим сайтам в браузере читать или менять записи
  $key = [guid]::NewGuid().ToString('N') + [guid]::NewGuid().ToString('N')
  $rev = 0
  $page = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'dengi.html'), $utf).Replace('%KEY%', $key).Replace('%SITE%', $Site)

  $proc = $null; $again = $false
  if ($TestInfo) { [IO.File]::WriteAllText($TestInfo, "$port $key") }
  else {
    $exe = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\BraveSoftware\Brave-Browser\Application\brave.exe", "$env:ProgramFiles\Google\Chrome\Application\chrome.exe") | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $exe) { throw 'Не нашёл браузер (Edge, Brave или Chrome).' }
    $proc = Start-Process $exe -PassThru -ArgumentList "--app=http://localhost:$port/", "--user-data-dir=`"$prof`"", '--no-first-run', '--no-default-browser-check', '--disable-background-mode', '--disable-extensions', '--disable-sync', '--window-size=1180,860'
  }

  $wait = $http.GetContextAsync()
  while (-not ($proc -and $proc.HasExited) -and -not ($again -and $TestInfo)) {
    if (-not $wait.Wait(300)) { continue }
    $x = $wait.Result; $wait = $http.GetContextAsync()
    $q = $x.Request; $r = $x.Response
    try {
      $code = 200; $type = 'application/json; charset=utf-8'; $out = ''; $bytes = $null
      $url = $q.Url.AbsolutePath
      if ($q.Headers['Host'] -ne "localhost:$port") { $code = 403 }
      elseif ($q.HttpMethod -eq 'GET' -and $url -eq '/') { $type = 'text/html; charset=utf-8'; $out = $page }
      elseif ($q.HttpMethod -eq 'GET' -and $url -eq '/icon.ico') { $type = 'image/x-icon'; $bytes = [IO.File]::ReadAllBytes((Join-Path $PSScriptRoot 'money.ico')) }
      elseif ($url -ne '/data' -and $url -ne '/share' -and $url -ne '/voice' -and $url -ne '/ocr' -and $url -ne '/update') { $code = 404 }
      elseif ($q.Headers['X-Key'] -ne $key) { $code = 403 }
      elseif ($url -eq '/update') { if ($q.HttpMethod -ne 'POST') { $code = 405 } else { Update-App; $again = $true } }
      elseif ($url -eq '/ocr') {
        if ($q.HttpMethod -ne 'POST') { $code = 405 } elseif ($q.ContentLength64 -lt 1 -or $q.ContentLength64 -gt 25MB) { $code = 400 }
        else { $ms = New-Object IO.MemoryStream; $q.InputStream.CopyTo($ms); $out = Read-Photo $ms.ToArray() }
      }
      elseif ($url -eq '/voice') {
        # диктовка Windows: нажимаем за человека Win + H
        if ($q.HttpMethod -ne 'POST') { $code = 405 }
        else {
          $out = Start-Dictation
        }
      }
      elseif ($url -eq '/share') { if ($q.HttpMethod -eq 'POST') { $out = Split-Path (& (Join-Path $PSScriptRoot 'share.ps1')) -Leaf } else { $code = 405 } }
      elseif ($q.HttpMethod -eq 'GET') { $r.Headers['X-Rev'] = "$rev"; if (Test-Path -LiteralPath $file) { $out = [IO.File]::ReadAllText($file, $utf) } }
      elseif ($q.HttpMethod -eq 'POST') {
        $sr = New-Object IO.StreamReader $q.InputStream, $utf; $body = $sr.ReadToEnd()
        if ($q.Headers['X-Rev'] -ne "$rev") { $code = 409 }
        elseif ($q.ContentLength64 -ne $utf.GetByteCount($body) -or $body -notmatch '^\{"v":1,' -or -not $body.EndsWith('}')) { $code = 400 }
        else {
          # сначала пишем целиком рядом, потом подменяем: при сбое старые записи останутся
          $tmp = "$file.tmp"; [IO.File]::WriteAllText($tmp, $body, $utf)
          if (Test-Path -LiteralPath $file) { [IO.File]::Replace($tmp, $file, (Join-Path $bak 'предыдущая.json')) } else { [IO.File]::Move($tmp, $file) }
          $rev++; $out = "$rev"
        }
      } else { $code = 405 }
    } catch { $code = 500; $out = ''; $bytes = $null }
    try {
      if ($null -eq $bytes) { $bytes = $utf.GetBytes($out) }
      $r.StatusCode = $code; $r.ContentType = $type; $r.Headers['Cache-Control'] = 'no-store'; $r.Headers['X-Frame-Options'] = 'DENY'; $r.Headers['X-Content-Type-Options'] = 'nosniff'
      $r.ContentLength64 = $bytes.Length; $r.OutputStream.Write($bytes, 0, $bytes.Length); $r.Close()
    } catch {}
    if ($again -and $proc) { Start-Sleep 1; try { $proc.Refresh(); [void]$proc.CloseMainWindow(); if (-not $proc.WaitForExit(3000)) { $proc.Kill(); [void]$proc.WaitForExit(3000) } } catch {} }
  }
} catch { Show-Error "Не получилось открыть программу.`n$($_.Exception.Message)" }
finally {
  if ($http) { $http.Close() }; $mutex.ReleaseMutex(); $mutex.Dispose()
  if ($again) {
    $a = "-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`""
    if ($TestInfo) { $a += " -DataDir `"$DataDir`" -TestInfo `"$TestInfo`" -Site $Site" }
    Start-Process powershell.exe -WindowStyle Hidden -ArgumentList $a
  }
}
