# To-do 위젯 호스트 (Windows PowerShell 5.1)
# 하는 일: WebView2 창 띄우기, 항상 위/투명도/트레이, 창 이동과 크기 조절, 파일 저장, 자동 업데이트.
# 화면은 web\ 폴더의 HTML 이 그리고, 이 스크립트와는 메시지로만 주고받는다.
param([string]$Root)

$ErrorActionPreference = 'Stop'
$script:Watch = [System.Diagnostics.Stopwatch]::StartNew()
$AppDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $Root) { $Root = Split-Path -Parent $AppDir }
$Root = $Root.TrimEnd('\')

$Repo = 'king-taek/todo-widget'
$Branch = 'main'
$DataDir = Join-Path $env:APPDATA 'TodoWidget'
$DataFile = Join-Path $DataDir 'todo.json'
$WindowFile = Join-Path $DataDir 'window.json'
$LogFile = Join-Path $DataDir 'host.log'
$Utf8NoBom = New-Object System.Text.UTF8Encoding $false
$Utf8Bom = New-Object System.Text.UTF8Encoding $true
$DoneDir = Join-Path $DataDir 'done'

if (-not (Test-Path -LiteralPath $DataDir)) { New-Item -ItemType Directory -Path $DataDir -Force | Out-Null }

function Write-Log([string]$msg) {
    try { Add-Content -LiteralPath $LogFile -Value ('{0}  {1}' -f (Get-Date -Format 's'), $msg) -Encoding UTF8 } catch {}
}

# ---------- 한 번에 하나만 실행: 이미 떠 있으면 그 창을 보이게 하고 끝낸다 ----------
$createdNew = $false
$Mutex = New-Object System.Threading.Mutex($true, 'Local\TodoWidget.Instance', [ref]$createdNew)
$ShowEvent = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::AutoReset, 'Local\TodoWidget.Show')
if (-not $createdNew) {
    [void]$ShowEvent.Set()
    return
}
# 켜는 도중에 실패하면 "실행 중" 표시(뮤텍스)를 지우고 오류를 launch.ps1 로 넘긴다.
# 남겨 두면 launch.ps1 이 되돌려 실행한 이전 버전이 이미 떠 있는 줄 알고 조용히 끝난다.
trap {
    try { $Mutex.Dispose() } catch {}
    break
}

$ShaFile = Join-Path $AppDir '.sha'
function Read-FirstLine([string]$path) {
    try { if (Test-Path -LiteralPath $path) { return ([System.IO.File]::ReadAllText($path)).Trim() } } catch {}
    return ''
}
function Restart-ViaLauncher {
    # 이 프로세스가 끝난 뒤에 launch.ps1 을 부른다. WebView2 DLL 이 잡혀 있는 동안에는 app 폴더를 교체할 수 없다.
    try { $Mutex.ReleaseMutex() } catch {}
    try { $Mutex.Dispose() } catch {}
    $launch = (Join-Path $Root 'launch.ps1') -replace "'", "''"
    $command = "Wait-Process -Id $PID -Timeout 15 -ErrorAction SilentlyContinue; & '$launch'"
    Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-Command', ('"' + $command + '"')) -WindowStyle Hidden
}

# ---------- 업데이트 상태: 설정 창의 작은 글씨로 보인다 ----------
# checking 확인 중, latest 최신, updated 방금 업데이트됨, staged 받아 둠(다음에 켤 때 적용), skipped 실행에 실패한 버전이라 건너뜀, none 확인 못함
# "방금 업데이트됨"은 지난번에 제대로 뜬 버전과 지금 버전이 다를 때만 쓴다. 교체에 실패했으면 버전이 그대로이므로 나오지 않는다.
$LastShaFile = Join-Path $env:LOCALAPPDATA 'TodoWidget\last.sha'
$script:CheckResult = 'checking'
$script:JustUpdated = $false
$shaNow = Read-FirstLine $ShaFile
$shaBefore = Read-FirstLine $LastShaFile
if ($shaNow -and $shaBefore -and $shaNow -ne $shaBefore) { $script:JustUpdated = $true; $script:CheckResult = 'updated' }
function Save-LastSha {
    $sha = Read-FirstLine $ShaFile
    if (-not $sha) { return }
    try {
        $dir = Split-Path -Parent $LastShaFile
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [System.IO.File]::WriteAllText($LastShaFile, $sha, $Utf8NoBom)
    } catch { Write-Log ('last version could not be saved: ' + $_.Exception.Message) }
}

# ---------- 선택 기능: 선명한 글자(DPI)와 둥근 모서리. 막혀 있으면 건너뛴다 ----------
$NativeSource = @'
using System;
using System.Runtime.InteropServices;
namespace TodoWidget {
    public static class Native {
        [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
        [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr value);
        [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
    }
}
'@
# 한 번 만든 것을 저장해 두고 다음부터는 그대로 불러온다. 켤 때마다 새로 만들면 1초쯤 더 걸린다.
$NativeDll = Join-Path $env:LOCALAPPDATA 'TodoWidget\native-1.dll'
function Import-Native {
    if (Test-Path -LiteralPath $NativeDll) {
        try { Add-Type -Path $NativeDll; return $true }
        catch {
            Write-Log ('saved native helper not usable: ' + $_.Exception.Message)
            try { Remove-Item -LiteralPath $NativeDll -Force } catch {}
        }
    }
    try {
        $dir = Split-Path -Parent $NativeDll
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Add-Type -TypeDefinition $NativeSource -OutputAssembly $NativeDll
        Add-Type -Path $NativeDll
        return $true
    } catch {
        Write-Log ('native helper could not be saved: ' + $_.Exception.Message)
    }
    try { Add-Type -TypeDefinition $NativeSource; return $true }
    catch { Write-Log ('native helpers unavailable: ' + $_.Exception.Message) }
    return $false
}
$script:HasNative = Import-Native
if ($script:HasNative) {
    try {
        if (-not [TodoWidget.Native]::SetProcessDpiAwarenessContext([IntPtr](-4))) { [void][TodoWidget.Native]::SetProcessDPIAware() }
    } catch {
        try { [void][TodoWidget.Native]::SetProcessDPIAware() } catch {}
    }
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

# ---------- WebView2 ----------
$Lib = Join-Path $AppDir 'lib'
$arch = 'win-x86'
if ([IntPtr]::Size -eq 8) { if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { $arch = 'win-arm64' } else { $arch = 'win-x64' } }
$LoaderDir = Join-Path $Lib ('runtimes\' + $arch + '\native')
$env:PATH = $LoaderDir + ';' + $env:PATH
Add-Type -Path (Join-Path $Lib 'Microsoft.Web.WebView2.Core.dll')
Add-Type -Path (Join-Path $Lib 'Microsoft.Web.WebView2.WinForms.dll')
try { [Microsoft.Web.WebView2.Core.CoreWebView2Environment]::SetLoaderDllFolderPath($LoaderDir) } catch {}

# ---------- 저장된 내용 읽기 ----------
$script:DataText = $null
$script:Op = 1.0
$script:Pinned = $true
$script:Theme = 'light'
if (Test-Path -LiteralPath $DataFile) {
    try {
        $text = [System.IO.File]::ReadAllText($DataFile, [System.Text.Encoding]::UTF8)
        $parsed = $text | ConvertFrom-Json
        $script:DataText = $text
        if ($parsed.op) { $script:Op = [Math]::Max(0.3, [Math]::Min(1.0, [double]$parsed.op / 100)) }
        if ($null -ne $parsed.pinned) { $script:Pinned = [bool]$parsed.pinned }
        if ($parsed.theme -eq 'dark') { $script:Theme = 'dark' }
    } catch {
        # 읽을 수 없는 파일은 지우지 않고 옆에 보관한다
        $keep = $DataFile + '.broken-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
        try { Copy-Item -LiteralPath $DataFile -Destination $keep -Force } catch {}
        Write-Log ('data unreadable, kept as ' + $keep + ': ' + $_.Exception.Message)
    }
}

function Get-BackColor {
    if ($script:Theme -eq 'dark') { return [System.Drawing.Color]::FromArgb(27, 30, 34) }
    return [System.Drawing.Color]::FromArgb(253, 253, 252)
}

# ---------- 창 ----------
$g0 = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
$Scale = $g0.DpiX / 96.0
$g0.Dispose()

$form = New-Object System.Windows.Forms.Form
$form.Text = 'To-do'
$form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
$form.ShowInTaskbar = $false
$form.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
$form.MinimumSize = New-Object System.Drawing.Size([int](220 * $Scale), [int](160 * $Scale))
$form.BackColor = Get-BackColor
$form.TopMost = $script:Pinned
# 켤 때는 흐려짐 없이 빈 창부터 바로 보인다. 내용은 WebView2 가 준비되면 채워진다.
$form.Opacity = $script:Op

function Test-OnScreen([System.Drawing.Rectangle]$r) {
    foreach ($s in [System.Windows.Forms.Screen]::AllScreens) {
        $i = [System.Drawing.Rectangle]::Intersect($s.WorkingArea, $r)
        if ($i.Width -ge 80 -and $i.Height -ge 40) { return $true }
    }
    return $false
}

$bounds = $null
if (Test-Path -LiteralPath $WindowFile) {
    try {
        $w = [System.IO.File]::ReadAllText($WindowFile) | ConvertFrom-Json
        $r = New-Object System.Drawing.Rectangle([int]$w.x, [int]$w.y, [int]$w.w, [int]$w.h)
        if ($r.Width -ge $form.MinimumSize.Width -and $r.Height -ge $form.MinimumSize.Height -and (Test-OnScreen $r)) { $bounds = $r }
    } catch {}
}
if (-not $bounds) {
    $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $bw = [int](300 * $Scale); $bh = [int](420 * $Scale); $gap = [int](24 * $Scale)
    $bounds = New-Object System.Drawing.Rectangle(($wa.Right - $bw - $gap), ($wa.Bottom - $bh - $gap), $bw, $bh)
}
$form.Bounds = $bounds

$script:SavedBounds = ''
function Save-Bounds {
    try {
        $b = $form.Bounds
        $script:SavedBounds = $b.ToString()
        $json = '{"x":' + $b.X + ',"y":' + $b.Y + ',"w":' + $b.Width + ',"h":' + $b.Height + '}'
        [System.IO.File]::WriteAllText($WindowFile, $json, $Utf8NoBom)
    } catch {}
}

$wv = New-Object Microsoft.Web.WebView2.WinForms.WebView2
$props = New-Object Microsoft.Web.WebView2.WinForms.CoreWebView2CreationProperties
$props.UserDataFolder = Join-Path $env:LOCALAPPDATA 'TodoWidget\WebView2'
$wv.CreationProperties = $props
$wv.Dock = [System.Windows.Forms.DockStyle]::Fill
try { $wv.DefaultBackgroundColor = Get-BackColor } catch {}
$form.Controls.Add($wv)

# ---------- 저장 ----------
$script:SaveWarned = $false
function Save-Data([string]$json) {
    if (-not $json) { return }
    try {
        $tmp = $DataFile + '.tmp'
        [System.IO.File]::WriteAllText($tmp, $json, $Utf8NoBom)
        if (Test-Path -LiteralPath $DataFile) { [System.IO.File]::Replace($tmp, $DataFile, ($DataFile + '.bak')) }
        else { [System.IO.File]::Move($tmp, $DataFile) }
        $script:DataText = $json
    } catch {
        Write-Log ('save failed: ' + $_.Exception.Message)
        if (-not $script:SaveWarned) {
            $script:SaveWarned = $true
            try { $tray.ShowBalloonTip(5000, 'To-do', '저장하지 못했습니다. ' + $DataFile + ' 에 쓸 수 있는지 확인하세요.', [System.Windows.Forms.ToolTipIcon]::Warning) } catch {}
        }
    }
}

# ---------- 완료 기록: 완료할 때마다 달별 파일(done\2026-12.md)에 날짜 제목 아래 적는다 ----------
# 제목 한 줄("- 09:10 할 일 [분류]") 아래에, 화면이 보낸 내용(detail: 마감일, 메일 제목, 메모, 하위 항목)을 두 칸 들여 적는다.
# 두 칸 들여 쓴 줄은 바로 위 제목에 딸린 것으로 보고, 완료를 해제하면 함께 지운다.
function Get-DoneLine($m) {
    $line = '- ' + [string]$m.time + ' ' + ([string]$m.text -replace '[\r\n]+', ' ').Trim()
    if ($m.group) { $line += ' [' + ([string]$m.group -replace '[\r\n]+', ' ').Trim() + ']' }
    return $line
}
function Add-DoneRecord($m) {
    try {
        $date = [string]$m.date
        if ($date -notmatch '^\d{4}-\d{2}-\d{2}$') { return }
        if (-not (Test-Path -LiteralPath $DoneDir)) { New-Item -ItemType Directory -Path $DoneDir -Force | Out-Null }
        $file = Join-Path $DoneDir ($date.Substring(0, 7) + '.md')
        $add = ''
        $hasDay = $false
        if (Test-Path -LiteralPath $file) {
            $existing = [System.IO.File]::ReadAllText($file, [System.Text.Encoding]::UTF8)
            $hasDay = $existing.Contains('## ' + $date)
            if ($existing.Length -gt 0 -and -not $existing.EndsWith("`n")) { $add += "`r`n" }
            if (-not $hasDay -and $existing.Trim().Length -gt 0) { $add += "`r`n" }
        }
        if (-not $hasDay) {
            $head = '## ' + $date
            if ($m.dow) { $head += ' (' + [string]$m.dow + ')' }
            $add += $head + "`r`n"
        }
        $add += (Get-DoneLine $m) + "`r`n"
        foreach ($d in @($m.detail)) {
            if ($null -eq $d) { continue }
            $t = ([string]$d -replace '[\r\n]+', ' ').TrimEnd()
            if ($t.Trim().Length -gt 0) { $add += '  ' + $t + "`r`n" }
        }
        [System.IO.File]::AppendAllText($file, $add, $Utf8Bom)
    } catch {
        Write-Log ('done record failed: ' + $_.Exception.Message)
    }
}
function Remove-DoneRecord($m) {
    try {
        $date = [string]$m.date
        if ($date -notmatch '^\d{4}-\d{2}-\d{2}$') { return }
        $file = Join-Path $DoneDir ($date.Substring(0, 7) + '.md')
        if (-not (Test-Path -LiteralPath $file)) { return }
        $lines = New-Object 'System.Collections.Generic.List[string]'
        foreach ($l in [System.IO.File]::ReadAllLines($file, [System.Text.Encoding]::UTF8)) { $lines.Add($l) }
        $idx = $lines.LastIndexOf((Get-DoneLine $m))
        if ($idx -lt 0) { return }
        $lines.RemoveAt($idx)
        while ($idx -lt $lines.Count -and $lines[$idx].StartsWith('  ')) { $lines.RemoveAt($idx) }
        # 그 날짜에 남은 줄이 없으면 날짜 제목도 지운다
        $nextIsEntry = ($idx -lt $lines.Count) -and $lines[$idx].StartsWith('- ')
        if ($idx -gt 0 -and $lines[$idx - 1].StartsWith('## ') -and -not $nextIsEntry) {
            $lines.RemoveAt($idx - 1)
            if ($idx - 2 -ge 0 -and $lines[$idx - 2].Trim() -eq '') { $lines.RemoveAt($idx - 2) }
        }
        [System.IO.File]::WriteAllLines($file, $lines.ToArray(), $Utf8Bom)
    } catch {
        Write-Log ('done record removal failed: ' + $_.Exception.Message)
    }
}
function Open-DoneFolder {
    try {
        if (-not (Test-Path -LiteralPath $DoneDir)) { New-Item -ItemType Directory -Path $DoneDir -Force | Out-Null }
        $file = Join-Path $DoneDir ((Get-Date -Format 'yyyy-MM') + '.md')
        if (Test-Path -LiteralPath $file) { Start-Process -FilePath 'explorer.exe' -ArgumentList ('/select,"' + $file + '"') }
        else { Start-Process -FilePath 'explorer.exe' -ArgumentList ('"' + $DoneDir + '"') }
    } catch {
        Write-Log ('open done folder failed: ' + $_.Exception.Message)
    }
}

function Send-ToPage([string]$json) {
    try { if ($wv.CoreWebView2) { $wv.CoreWebView2.PostWebMessageAsJson($json) } } catch { Write-Log ('post failed: ' + $_.Exception.Message) }
}

# ---------- 보이기 / 숨기기 (짧게 페이드) ----------
$script:Fading = $false
$script:FadeTo = 1.0
$script:FadeStep = 0.1
$script:FadeHide = $false
$fadeTimer = New-Object System.Windows.Forms.Timer
$fadeTimer.Interval = 15
$fadeTimer.add_Tick({
    $cur = $form.Opacity
    $next = $cur + $script:FadeStep
    $done = ($script:FadeStep -gt 0 -and $next -ge $script:FadeTo) -or ($script:FadeStep -lt 0 -and $next -le $script:FadeTo)
    if ($done) {
        $fadeTimer.Stop()
        $script:Fading = $false
        if ($script:FadeHide) { $form.Hide(); $form.Opacity = 0 } else { $form.Opacity = $script:Op }
    } else {
        $form.Opacity = [Math]::Max(0.0, [Math]::Min(1.0, $next))
    }
})
function Start-Fade([double]$to, [int]$ms, [bool]$hideAfter) {
    $steps = [Math]::Max(1, [int]($ms / 15))
    $script:FadeTo = $to
    $script:FadeStep = ($to - $form.Opacity) / $steps
    $script:FadeHide = $hideAfter
    if ([Math]::Abs($script:FadeStep) -lt 0.0001) {
        if ($hideAfter) { $form.Hide(); $form.Opacity = 0 } else { $form.Opacity = $script:Op }
        return
    }
    $script:Fading = $true
    $fadeTimer.Start()
}
function Show-Window {
    if (-not $form.Visible) { $form.Opacity = 0; $form.Show() }
    $form.Activate()
    Start-Fade $script:Op 200 $false
}
function Hide-Window {
    if (-not $form.Visible) { return }
    Save-Bounds
    Start-Fade 0 120 $true
}
function Switch-Window {
    if ($form.Visible -and -not $script:FadeHide) { Hide-Window } else { Show-Window }
}

# ---------- 창 끌기 / 크기 조절: 누르고 있는 동안 마우스 위치를 따라간다 ----------
$script:DragKind = $null
$moveTimer = New-Object System.Windows.Forms.Timer
$moveTimer.Interval = 10
function Stop-Drag {
    $moveTimer.Stop()
    if ($script:DragKind) { $script:DragKind = $null; Save-Bounds }
}
$moveTimer.add_Tick({
    if ([System.Windows.Forms.Control]::MouseButtons -eq [System.Windows.Forms.MouseButtons]::None) { Stop-Drag; return }
    $p = [System.Windows.Forms.Cursor]::Position
    $dx = $p.X - $script:DragCur.X
    $dy = $p.Y - $script:DragCur.Y
    if ($script:DragKind -eq 'drag') {
        $form.Location = New-Object System.Drawing.Point(($script:DragLoc.X + $dx), ($script:DragLoc.Y + $dy))
    } elseif ($script:DragKind -eq 'resize') {
        $nw = [Math]::Max($form.MinimumSize.Width, $script:DragSize.Width + $dx)
        $nh = [Math]::Max($form.MinimumSize.Height, $script:DragSize.Height + $dy)
        $form.Size = New-Object System.Drawing.Size($nw, $nh)
    }
})
function Start-Drag([string]$kind) {
    $script:DragKind = $kind
    $script:DragCur = [System.Windows.Forms.Cursor]::Position
    $script:DragLoc = $form.Location
    $script:DragSize = $form.Size
    $moveTimer.Start()
}

# ---------- 화면에서 온 메시지 ----------
$script:PageReady = $false
# 걸린 시간 두 가지: host.ps1 이 시작한 뒤, 그리고 PowerShell 이 켜진 뒤(launch.ps1 까지 포함)
function Get-StartTimes {
    $text = [string]$script:Watch.ElapsedMilliseconds + ' ms after start'
    try {
        $total = [int]((Get-Date) - [System.Diagnostics.Process]::GetCurrentProcess().StartTime).TotalMilliseconds
        $text += ', ' + $total + ' ms after powershell'
    } catch {}
    return $text
}
$script:Version = ''
try {
    $v = [string](([System.IO.File]::ReadAllText((Join-Path $AppDir 'version.json')) | ConvertFrom-Json).version)
    $script:Version = ($v -replace '[^0-9A-Za-z\.\-]', '')
} catch {}
function Get-ShortSha {
    $sha = Read-FirstLine $ShaFile
    if ($sha.Length -gt 7) { return $sha.Substring(0, 7) }
    return $sha
}
function Receive-Message([string]$json) {
    try { $m = $json | ConvertFrom-Json } catch { return }
    switch ([string]$m.type) {
        'ready' {
            $data = 'null'
            if ($script:DataText) { $data = $script:DataText }
            $shaShort = Get-ShortSha
            Send-ToPage ('{"type":"init","data":' + $data + ',"version":"' + $script:Version + '","sha":"' + $shaShort + '","check":"' + $script:CheckResult + '"}')
            if (-not $script:PageReady) {
                $script:PageReady = $true
                Write-Log ('page ready ' + (Get-StartTimes))
                Save-LastSha
            }
        }
        'save' { Save-Data ([string]$m.json) }
        'opacity' {
            $script:Op = [Math]::Max(0.3, [Math]::Min(1.0, [double]$m.value / 100))
            if ($form.Visible -and -not $script:Fading) { $form.Opacity = $script:Op }
        }
        'pin' { $script:Pinned = [bool]$m.value; $form.TopMost = $script:Pinned }
        'hide' { Hide-Window }
        'done' { Add-DoneRecord $m }
        'undone' { Remove-DoneRecord $m }
        'openDone' { Open-DoneFolder }
        'dragStart' { Start-Drag 'drag' }
        'resizeStart' { Start-Drag 'resize' }
        'dragEnd' { Stop-Drag }
        'resizeEnd' { Stop-Drag }
    }
}

function Stop-WithMessage([string]$text) {
    Write-Log $text
    [void][System.Windows.Forms.MessageBox]::Show($text, 'To-do', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
    Exit-App
}

$wv.add_CoreWebView2InitializationCompleted({
    param($s, $e)
    if (-not $e.IsSuccess) {
        Stop-WithMessage ('WebView2 를 시작하지 못했습니다. Microsoft Edge WebView2 런타임이 설치되어 있는지 확인하세요.' + "`r`n`r`n" + $e.InitializationException.Message)
        return
    }
    $core = $wv.CoreWebView2
    try { $core.Settings.IsZoomControlEnabled = $false } catch {}
    try { $core.Settings.IsStatusBarEnabled = $false } catch {}
    try { $core.Settings.AreBrowserAcceleratorKeysEnabled = $false } catch {}
    try { if (-not $env:TODO_WIDGET_DEBUG) { $core.Settings.AreDevToolsEnabled = $false } } catch {}
    # 창이 이미 보이고 있으므로, 저장된 내용을 받기 전에도 테마에 맞는 바탕이 나오게 테마를 주소에 붙인다
    $index = Join-Path $AppDir 'web\index.html'
    $core.Navigate((New-Object System.Uri($index)).AbsoluteUri + '#' + $script:Theme)
})
$wv.add_WebMessageReceived({
    param($s, $e)
    try { Receive-Message $e.WebMessageAsJson } catch { Write-Log ('message failed: ' + $_.Exception.Message) }
})

# ---------- 트레이 ----------
function New-TrayIcon {
    $bmp = New-Object System.Drawing.Bitmap(32, 32)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.Color]::Transparent)
    $brush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(37, 99, 235))
    $g.FillEllipse($brush, 1, 1, 30, 30)
    $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::White, 4)
    $pen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $pen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    $pen.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
    $g.DrawLine($pen, 9, 16, 14, 21)
    $g.DrawLine($pen, 14, 21, 23, 11)
    $pen.Dispose(); $brush.Dispose(); $g.Dispose()
    return [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}

$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.Icon = New-TrayIcon
$tray.Text = 'To-do'
$tray.Visible = $true

$menu = New-Object System.Windows.Forms.ContextMenuStrip
$miToggle = New-Object System.Windows.Forms.ToolStripMenuItem('열기 / 숨기기')
$miTheme = New-Object System.Windows.Forms.ToolStripMenuItem('테마')
$miLight = New-Object System.Windows.Forms.ToolStripMenuItem('밝게')
$miDark = New-Object System.Windows.Forms.ToolStripMenuItem('어둡게')
$miDone = New-Object System.Windows.Forms.ToolStripMenuItem('완료 기록 폴더 열기')
$miUpdate = New-Object System.Windows.Forms.ToolStripMenuItem('업데이트 확인')
$miRestart = New-Object System.Windows.Forms.ToolStripMenuItem('업데이트 적용 (다시 시작)')
$miRestart.Visible = $false
$miQuit = New-Object System.Windows.Forms.ToolStripMenuItem('종료')
[void]$miTheme.DropDownItems.Add($miLight)
[void]$miTheme.DropDownItems.Add($miDark)
[void]$menu.Items.Add($miToggle)
[void]$menu.Items.Add($miTheme)
[void]$menu.Items.Add($miDone)
[void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$menu.Items.Add($miUpdate)
[void]$menu.Items.Add($miRestart)
[void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$menu.Items.Add($miQuit)
$tray.ContextMenuStrip = $menu

function Set-Theme([string]$name) {
    $script:Theme = $name
    $miLight.Checked = ($name -eq 'light')
    $miDark.Checked = ($name -eq 'dark')
    $form.BackColor = Get-BackColor
    try { $wv.DefaultBackgroundColor = Get-BackColor } catch {}
    Send-ToPage ('{"type":"theme","value":"' + $name + '"}')
}
$miLight.Checked = ($script:Theme -eq 'light')
$miDark.Checked = ($script:Theme -eq 'dark')

$script:Quitting = $false
function Exit-App {
    if ($script:Quitting) { return }
    $script:Quitting = $true
    try { Save-Bounds } catch {}
    try { $fadeTimer.Stop(); $moveTimer.Stop(); $pollTimer.Stop(); $updateTimer.Stop() } catch {}
    try { $tray.Visible = $false; $tray.Dispose() } catch {}
    try { $form.Close() } catch {}
    [System.Windows.Forms.Application]::Exit()
}

$miToggle.add_Click({ Switch-Window })
$miDone.add_Click({ Open-DoneFolder })
$miLight.add_Click({ Set-Theme 'light' })
$miDark.add_Click({ Set-Theme 'dark' })
$miQuit.add_Click({ Exit-App })
$tray.add_MouseClick({
    param($s, $e)
    if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) { Switch-Window }
})

$form.add_FormClosing({
    param($s, $e)
    # Windows 가 끝나는 중이면 막지 않는다. 여기서 취소하면 PC 종료까지 멈춘다.
    if ($e.CloseReason -eq [System.Windows.Forms.CloseReason]::WindowsShutDown) { Save-Bounds; return }
    if (-not $script:Quitting) { $e.Cancel = $true; Hide-Window }
})

# ---------- 업데이트: 창이 뜬 뒤에 확인하고, 달라졌으면 app.new 로 받아 둔다 ----------
# 쓰는 중에는 바꾸지 않는다. 교체는 다음 실행 때 launch.ps1 이 한다. app.new 는 완성된 뒤에만 그 이름을 갖는다.
# 확인부터 압축 풀기까지 모두 별도 runspace(다른 스레드)에서 한다. 인터넷이 느리거나 끊겨 있으면
# 주소와 프록시를 찾는 동안 부른 쪽이 멈추므로, 창을 그리는 스레드에서 하면 안 된다.
# 이 블록은 따로 돌기 때문에 바깥의 함수와 변수를 쓸 수 없다. 필요한 값은 param 으로 받고, 결과 하나만 돌려준다.
$UpdateWorker = {
    param([string]$Root, [string]$AppDir, [string]$Repo, [string]$Branch)
    $ErrorActionPreference = 'Stop'
    $utf8 = New-Object System.Text.UTF8Encoding $false
    function New-WebClient {
        $wc = New-Object System.Net.WebClient
        $wc.Encoding = [System.Text.Encoding]::UTF8
        $wc.Headers['User-Agent'] = 'todo-widget-updater'
        try {
            $proxy = [System.Net.WebRequest]::GetSystemWebProxy()
            $proxy.Credentials = [System.Net.CredentialCache]::DefaultCredentials
            $wc.Proxy = $proxy
        } catch {}
        return $wc
    }
    function Read-Sha([string]$path) {
        try { if (Test-Path -LiteralPath $path) { return ([System.IO.File]::ReadAllText($path)).Trim() } } catch {}
        return ''
    }
    function Install-Staged([string]$zip, [string]$sha) {
        $part = Join-Path $Root 'app.new.part'
        $new = Join-Path $Root 'app.new'
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('todo-widget-' + $sha.Substring(0, 8))
        foreach ($p in @($part, $new, $tmp)) { if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force } }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zip, $tmp)
        $top = Get-ChildItem -LiteralPath $tmp -Directory | Select-Object -First 1
        if (-not $top) { throw 'zip has no folder' }
        $src = Join-Path $top.FullName 'app'
        foreach ($need in @('host.ps1', 'web\index.html', 'web\app.js', 'web\app.css', 'lib\Microsoft.Web.WebView2.Core.dll', 'lib\Microsoft.Web.WebView2.WinForms.dll')) {
            if (-not (Test-Path -LiteralPath (Join-Path $src $need))) { throw ('missing in download: ' + $need) }
        }
        Copy-Item -LiteralPath $src -Destination $part -Recurse -Force
        [System.IO.File]::WriteAllText((Join-Path $part '.sha'), $sha, $utf8)
        Rename-Item -LiteralPath $part -NewName 'app.new'
        try { Remove-Item -LiteralPath $tmp -Recurse -Force } catch {}
        try { Remove-Item -LiteralPath $zip -Force } catch {}
    }
    $step = 'check'
    try {
        [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
        $feed = (New-WebClient).DownloadString(('https://github.com/{0}/commits/{1}.atom' -f $Repo, $Branch))
        $m = [regex]::Match($feed, 'Commit/([0-9a-f]{40})')
        if (-not $m.Success) { throw 'commit id not found' }
        $sha = $m.Groups[1].Value
        $shaFile = Join-Path $AppDir '.sha'
        $local = Read-Sha $shaFile
        if (-not $local) {
            # 처음 설치한 폴더는 방금 받은 것이므로 지금의 최신으로 본다
            try { [System.IO.File]::WriteAllText($shaFile, $sha, $utf8) } catch {}
            return @{ state = 'latest'; sha = $sha }
        }
        if ($local -eq $sha) { return @{ state = 'latest'; sha = $sha } }
        if ((Read-Sha (Join-Path $Root 'skip.sha')) -eq $sha) { return @{ state = 'skipped'; sha = $sha } }
        if ((Read-Sha (Join-Path $Root 'app.new\.sha')) -eq $sha) { return @{ state = 'staged'; sha = $sha } }
        $step = 'download'
        $zip = Join-Path ([System.IO.Path]::GetTempPath()) ('todo-widget-' + $sha.Substring(0, 8) + '.zip')
        (New-WebClient).DownloadFile(('https://github.com/{0}/archive/{1}.zip' -f $Repo, $sha), $zip)
        Install-Staged $zip $sha
        return @{ state = 'staged'; sha = $sha }
    } catch {
        return @{ state = 'failed'; step = $step; error = $_.Exception.Message }
    }
}

$UpdateFirst = 3000                    # 창이 뜬 뒤 첫 확인까지. WebView2 가 뜨는 동안에는 방해하지 않는다
$UpdateRetry = 10 * 60 * 1000          # 확인하지 못했을 때 (예: PC 를 막 켜서 아직 인터넷이 안 됨)
$UpdateEvery = 6 * 60 * 60 * 1000
$script:Worker = $null
$script:WorkerWait = $null
$script:UpdateManual = $false
$script:UpdateError = ''

function Start-UpdateCheck([bool]$manual) {
    if ($manual) { $script:UpdateManual = $true }
    if ($script:Worker) { return }
    try {
        $script:Worker = [PowerShell]::Create()
        [void]$script:Worker.AddScript($UpdateWorker.ToString()).AddParameter('Root', $Root).AddParameter('AppDir', $AppDir).AddParameter('Repo', $Repo).AddParameter('Branch', $Branch)
        $script:WorkerWait = $script:Worker.BeginInvoke()
    } catch {
        $script:Worker = $null
        Complete-Update @{ state = 'failed'; step = 'check'; error = $_.Exception.Message }
    }
}
# 확인 작업이 끝났는지 pollTimer 가 0.5초마다 살피다가, 끝났으면 결과를 받아 화면에 알린다
function Receive-UpdateResult {
    if (-not $script:Worker -or -not $script:WorkerWait.IsCompleted) { return }
    $result = $null
    try { foreach ($o in $script:Worker.EndInvoke($script:WorkerWait)) { $result = $o } }
    catch { $result = @{ state = 'failed'; step = 'check'; error = $_.Exception.Message } }
    try { $script:Worker.Dispose() } catch {}
    $script:Worker = $null
    if (-not $result) { $result = @{ state = 'failed'; step = 'check'; error = 'no result' } }
    Complete-Update $result
}
function Complete-Update($result) {
    $manual = $script:UpdateManual
    $script:UpdateManual = $false
    $say = ''
    $updateTimer.Interval = $UpdateEvery
    if ($result.state -eq 'staged') {
        $script:CheckResult = 'staged'
        # 알림은 처음 받았을 때 한 번만 띄운다. 직접 확인을 눌렀으면 다시 알려 준다
        if ($manual -or -not $script:Staged) { $say = '새 버전을 받았습니다. 다음 실행 때 적용됩니다.' }
        if (-not $script:Staged) { Write-Log ('update: staged ' + $result.sha) }
        $script:Staged = $true
        $miRestart.Visible = $true
    } elseif ($result.state -eq 'failed') {
        $updateTimer.Interval = $UpdateRetry
        if ($script:CheckResult -eq 'checking') { $script:CheckResult = 'none' }
        $what = '확인 실패: '
        if ($result.step -eq 'download') { $what = '받기 실패: ' }
        # 인터넷이 끊긴 동안 같은 오류로 기록이 불어나지 않게 달라졌을 때만 적는다
        if ($result.error -ne $script:UpdateError) { Write-Log ('update: ' + $what + $result.error) }
        $script:UpdateError = [string]$result.error
        if ($manual) { $say = $what + $result.error }
    } else {
        $script:UpdateError = ''
        if ($result.state -eq 'skipped') {
            $script:CheckResult = 'skipped'
            Write-Log ('update: skipped ' + $result.sha)
            if ($manual) { $say = '새 버전이 실행에 실패한 적이 있어 건너뜁니다.' }
        } else {
            $script:CheckResult = 'latest'
            if ($script:JustUpdated) { $script:CheckResult = 'updated' }
            if ($manual) { $say = '최신 버전입니다.' }
        }
    }
    Send-ToPage ('{"type":"check","value":"' + $script:CheckResult + '","sha":"' + (Get-ShortSha) + '"}')
    if ($say) { try { $tray.ShowBalloonTip(5000, 'To-do', $say, [System.Windows.Forms.ToolTipIcon]::Info) } catch {} }
}
$script:Staged = $false
$miUpdate.add_Click({ Start-UpdateCheck $true })
$miRestart.add_Click({
    try { Restart-ViaLauncher } catch { Write-Log ('restart failed: ' + $_.Exception.Message) }
    Exit-App
})
$updateTimer = New-Object System.Windows.Forms.Timer
$updateTimer.Interval = $UpdateFirst
$updateTimer.add_Tick({
    $updateTimer.Interval = $UpdateEvery
    Start-UpdateCheck $false
})

# 다른 실행이 "창을 보여 달라"고 신호를 보냈는지, 업데이트 확인이 끝났는지 살핀다
$script:SlowLogged = $false
$pollTimer = New-Object System.Windows.Forms.Timer
$pollTimer.Interval = 500
$pollTimer.add_Tick({
    if ($ShowEvent.WaitOne(0)) { Show-Window }
    Receive-UpdateResult
    # 마지막 위치와 크기를 기억한다: 무엇으로 움직였든 달라졌으면 적어 둔다
    if ($form.Visible -and -not $script:DragKind -and $form.Bounds.ToString() -ne $script:SavedBounds) { Save-Bounds }
    # 화면이 끝내 준비되지 않는 경우도 기록에 남긴다
    if (-not $script:PageReady -and -not $script:SlowLogged -and $script:Watch.ElapsedMilliseconds -gt 15000) {
        $script:SlowLogged = $true
        Write-Log ('page still not ready ' + (Get-StartTimes))
    }
})

$form.add_Shown({
    if ($script:HasNative) {
        try { $round = 2; [void][TodoWidget.Native]::DwmSetWindowAttribute($form.Handle, 33, [ref]$round, 4) } catch {}
    }
    # 빈 창을 먼저 화면에 그려 놓고 WebView2 를 시작한다
    $form.Activate()
    $form.Refresh()
    Write-Log ('window shown ' + (Get-StartTimes))
    [void]$wv.EnsureCoreWebView2Async($null)
    $pollTimer.Start()
    $updateTimer.Start()
})

Write-Log 'started'
try {
    [System.Windows.Forms.Application]::Run($form)
} finally {
    try { $tray.Visible = $false; $tray.Dispose() } catch {}
    try { $Mutex.ReleaseMutex() } catch {}
}
