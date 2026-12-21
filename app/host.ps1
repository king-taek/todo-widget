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

$ShaFile = Join-Path $AppDir '.sha'
$SkipFile = Join-Path $Root 'skip.sha'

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
function Read-FirstLine([string]$path) {
    try { if (Test-Path -LiteralPath $path) { return ([System.IO.File]::ReadAllText($path)).Trim() } } catch {}
    return ''
}
function Install-Staged([string]$zip, [string]$sha) {
    $part = Join-Path $Root 'app.new.part'
    $new = Join-Path $Root 'app.new'
    $tmp = Join-Path $env:TEMP ('todo-widget-' + $sha.Substring(0, 8))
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
    [System.IO.File]::WriteAllText((Join-Path $part '.sha'), $sha, $Utf8NoBom)
    Rename-Item -LiteralPath $part -NewName 'app.new'
    try { Remove-Item -LiteralPath $tmp -Recurse -Force } catch {}
    try { Remove-Item -LiteralPath $zip -Force } catch {}
}
function Restart-ViaLauncher {
    try { $Mutex.ReleaseMutex() } catch {}
    try { $Mutex.Dispose() } catch {}
    # 다시 뜬 쪽은 방금 받은 버전이므로 켤 때 확인을 건너뛴다 (교체에 실패해도 되풀이하지 않게)
    $env:TODO_WIDGET_SKIP_STARTUP_UPDATE = '1'
    Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + (Join-Path $Root 'launch.ps1') + '"')) -WindowStyle Hidden
}

# ---------- 켤 때 업데이트: 창을 띄우기 전에 최신 커밋을 확인하고, 새 버전이면 받아서 바로 적용한다 ----------
# 빨라야 하므로 확인 요청은 맨 먼저 보내 두고, 그 사이에 다른 준비(선명도 설정, 창 부품 불러오기)를 한다.
# 답은 시작 후 2초까지만 기다리고, 받기는 8초까지만 기다린다. 넘기면 지금 버전으로 켜고 뒤에서 다시 시도한다.
$script:StartupChecked = $false
$script:CheckResult = 'none'
$script:CheckTask = $null
$script:CheckClient = $null
function Start-StartupCheck {
    try {
        [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
        $script:CheckClient = New-WebClient
        $script:CheckTask = $script:CheckClient.DownloadStringTaskAsync((New-Object System.Uri(('https://github.com/{0}/commits/{1}.atom' -f $Repo, $Branch))))
    } catch {
        Write-Log ('startup check could not start: ' + $_.Exception.Message)
    }
}
function Update-AtStartup {
    $watch = $script:Watch
    $sha = ''
    try {
        if ($script:CheckTask) {
            $left = [int][Math]::Max(200, 2000 - $watch.ElapsedMilliseconds)
            if ($script:CheckTask.Wait($left)) {
                $m = [regex]::Match([string]$script:CheckTask.Result, 'Commit/([0-9a-f]{40})')
                if ($m.Success) { $sha = $m.Groups[1].Value }
            } else {
                try { $script:CheckClient.CancelAsync() } catch {}
            }
        }
    } catch {
        Write-Log ('startup check failed: ' + $_.Exception.Message)
    }
    if (-not $sha) { Write-Log ('startup check: no answer after ' + $watch.ElapsedMilliseconds + ' ms'); return $false }
    $script:StartupChecked = $true
    $script:CheckResult = 'latest'
    $local = Read-FirstLine $ShaFile
    if (-not $local) {
        # 처음 설치한 폴더는 방금 받은 것이므로 지금의 최신으로 본다
        try { [System.IO.File]::WriteAllText($ShaFile, $sha, $Utf8NoBom) } catch {}
        return $false
    }
    if ($local -eq $sha) { Write-Log ('startup check: up to date, ' + $watch.ElapsedMilliseconds + ' ms'); return $false }
    if ((Read-FirstLine $SkipFile) -eq $sha) { return $false }
    $script:CheckResult = 'none'
    try {
        $zip = Join-Path $env:TEMP ('todo-widget-' + $sha.Substring(0, 8) + '.zip')
        $wc2 = New-WebClient
        $task2 = $wc2.DownloadFileTaskAsync((New-Object System.Uri(('https://github.com/{0}/archive/{1}.zip' -f $Repo, $sha))), $zip)
        if (-not $task2.Wait(8000)) {
            try { $wc2.CancelAsync() } catch {}
            $script:StartupChecked = $false
            Write-Log 'startup update: download too slow, will retry in the background'
            return $false
        }
        Install-Staged $zip $sha
        Write-Log ('startup update: staged ' + $sha + ' in ' + $watch.ElapsedMilliseconds + ' ms')
        return $true
    } catch {
        $script:StartupChecked = $false
        Write-Log ('startup update failed: ' + $_.Exception.Message)
        return $false
    }
}
if (-not $env:TODO_WIDGET_SKIP_STARTUP_UPDATE) {
    Start-StartupCheck
} else {
    # 방금 새 버전으로 바꾸고 다시 뜬 경우
    $script:StartupChecked = $true
    $script:CheckResult = 'updated'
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

# 여기까지 오는 동안 업데이트 확인 답이 왔을 것이다. 새 버전이면 받아서 교체하고 다시 띄운다.
# 이 아래에서 WebView2 DLL 을 불러오면 app 폴더를 바꿀 수 없으므로, 반드시 그 전에 끝낸다.
if (-not $env:TODO_WIDGET_SKIP_STARTUP_UPDATE) {
    if (Update-AtStartup) {
        Restart-ViaLauncher
        return
    }
}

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
$form.Opacity = 0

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

# ---------- 완료 기록: 완료할 때마다 주별 파일(done\2026-12-21~12-27.md, 월요일~일요일)에 날짜 제목 아래 적는다 ----------
# 제목 한 줄("- 09:10 할 일 [분류]") 아래에, 화면이 보낸 내용(detail: 마감일, 메일 제목, 메모, 하위 항목)을 두 칸 들여 적는다.
# 두 칸 들여 쓴 줄은 바로 위 제목에 딸린 것으로 보고, 완료를 해제하면 함께 지운다.
function Get-DoneLine($m) {
    $line = '- ' + [string]$m.time + ' ' + ([string]$m.text -replace '[\r\n]+', ' ').Trim()
    if ($m.group) { $line += ' [' + ([string]$m.group -replace '[\r\n]+', ' ').Trim() + ']' }
    return $line
}
# 그 날짜가 든 주(월요일~일요일)의 파일. 날짜는 늘 서기로 적는다 (Windows 달력 설정이 불기여도 파일 이름이 달라지지 않게)
function Get-DoneFile($date) {
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $d = [datetime]::ParseExact($date, 'yyyy-MM-dd', $inv)
    $mon = $d.AddDays(-((([int]$d.DayOfWeek) + 6) % 7))
    return (Join-Path $DoneDir ($mon.ToString('yyyy-MM-dd', $inv) + '~' + $mon.AddDays(6).ToString('MM-dd', $inv) + '.md'))
}
function Add-DoneRecord($m) {
    try {
        $date = [string]$m.date
        if ($date -notmatch '^\d{4}-\d{2}-\d{2}$') { return }
        if (-not (Test-Path -LiteralPath $DoneDir)) { New-Item -ItemType Directory -Path $DoneDir -Force | Out-Null }
        $file = Get-DoneFile $date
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
        $target = Get-DoneLine $m
        # 주별 파일에서 찾고, 없으면 예전 달별 파일(2026-12.md)에서 찾는다
        foreach ($file in @((Get-DoneFile $date), (Join-Path $DoneDir ($date.Substring(0, 7) + '.md')))) {
            if (-not (Test-Path -LiteralPath $file)) { continue }
            $lines = New-Object 'System.Collections.Generic.List[string]'
            foreach ($l in [System.IO.File]::ReadAllLines($file, [System.Text.Encoding]::UTF8)) { $lines.Add($l) }
            $idx = $lines.LastIndexOf($target)
            if ($idx -lt 0) { continue }
            $lines.RemoveAt($idx)
            while ($idx -lt $lines.Count -and $lines[$idx].StartsWith('  ')) { $lines.RemoveAt($idx) }
            # 그 날짜에 남은 줄이 없으면 날짜 제목도 지운다
            $nextIsEntry = ($idx -lt $lines.Count) -and $lines[$idx].StartsWith('- ')
            if ($idx -gt 0 -and $lines[$idx - 1].StartsWith('## ') -and -not $nextIsEntry) {
                $lines.RemoveAt($idx - 1)
                if ($idx - 2 -ge 0 -and $lines[$idx - 2].Trim() -eq '') { $lines.RemoveAt($idx - 2) }
            }
            [System.IO.File]::WriteAllLines($file, $lines.ToArray(), $Utf8Bom)
            break
        }
    } catch {
        Write-Log ('done record removal failed: ' + $_.Exception.Message)
    }
}

function Open-DoneFolder {
    try {
        if (-not (Test-Path -LiteralPath $DoneDir)) { New-Item -ItemType Directory -Path $DoneDir -Force | Out-Null }
        # 이번 주 파일이 있으면 그 파일을 골라서 연다
        $file = Get-DoneFile ((Get-Date).ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture))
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
$script:Version = ''
try {
    $v = [string](([System.IO.File]::ReadAllText((Join-Path $AppDir 'version.json')) | ConvertFrom-Json).version)
    $script:Version = ($v -replace '[^0-9A-Za-z\.\-]', '')
} catch {}
function Receive-Message([string]$json) {
    try { $m = $json | ConvertFrom-Json } catch { return }
    switch ([string]$m.type) {
        'ready' {
            $data = 'null'
            if ($script:DataText) { $data = $script:DataText }
            $shaShort = Read-FirstLine $ShaFile
            if ($shaShort.Length -gt 7) { $shaShort = $shaShort.Substring(0, 7) }
            Send-ToPage ('{"type":"init","data":' + $data + ',"version":"' + $script:Version + '","sha":"' + $shaShort + '","check":"' + $script:CheckResult + '"}')
            if (-not $script:PageReady) {
                $script:PageReady = $true
                Show-Window
                Write-Log ('window shown ' + $script:Watch.ElapsedMilliseconds + ' ms after start')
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
    $index = Join-Path $AppDir 'web\index.html'
    $core.Navigate((New-Object System.Uri($index)).AbsoluteUri)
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
    if (-not $script:Quitting) { $e.Cancel = $true; Hide-Window }
})

# ---------- 켜져 있는 동안의 업데이트: 6시간마다 확인하고, 달라졌으면 app.new 로 받아 둔다 ----------
# 쓰는 중에는 바꾸지 않는다. 교체는 다음 실행 때 launch.ps1 이 한다. app.new 는 완성된 뒤에만 그 이름을 갖는다.
$script:Updating = $false
$script:UpdateManual = $false

function Complete-Update([string]$message, [bool]$staged) {
    $script:Updating = $false
    if ($message) { Write-Log ('update: ' + $message) }
    if ($staged) {
        $miRestart.Visible = $true
        try { $tray.ShowBalloonTip(5000, 'To-do', '새 버전을 받았습니다. 다음 실행 때 적용됩니다.', [System.Windows.Forms.ToolTipIcon]::Info) } catch {}
    } elseif ($script:UpdateManual -and $message) {
        try { $tray.ShowBalloonTip(4000, 'To-do', $message, [System.Windows.Forms.ToolTipIcon]::Info) } catch {}
    }
}
function Receive-RemoteSha([string]$sha) {
    $local = Read-FirstLine $ShaFile
    if (-not $local) {
        # 처음 설치한 폴더는 방금 받은 것이므로 지금의 최신으로 본다
        try { [System.IO.File]::WriteAllText($ShaFile, $sha, $Utf8NoBom) } catch {}
        Complete-Update '최신 버전입니다.' $false
        return
    }
    if ($local -eq $sha) { Complete-Update '최신 버전입니다.' $false; return }
    if ((Read-FirstLine $SkipFile) -eq $sha) { Complete-Update '이 버전은 실행에 실패해 건너뜁니다.' $false; return }
    if (Test-Path -LiteralPath (Join-Path $Root 'app.new\.sha')) {
        if ((Read-FirstLine (Join-Path $Root 'app.new\.sha')) -eq $sha) { Complete-Update '' $true; return }
    }
    # 받기가 끝났을 때 불리는 블록은 이 함수가 끝난 뒤에 실행되므로 값은 스크립트 변수에 둔다
    $script:UpSha = $sha
    $script:UpZip = Join-Path $env:TEMP ('todo-widget-' + $sha.Substring(0, 8) + '.zip')
    $wc = New-WebClient
    $wc.add_DownloadFileCompleted({
        param($s, $e)
        try {
            if ($e.Error) { throw $e.Error }
            Install-Staged $script:UpZip $script:UpSha
            Complete-Update ('staged ' + $script:UpSha) $true
        } catch {
            Complete-Update ('받기 실패: ' + $_.Exception.Message) $false
        }
    })
    $wc.DownloadFileAsync((New-Object System.Uri(('https://github.com/{0}/archive/{1}.zip' -f $Repo, $sha))), $script:UpZip)
}
function Start-UpdateCheck([bool]$manual) {
    if ($script:Updating) { return }
    $script:Updating = $true
    $script:UpdateManual = $manual
    try {
        [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
        $wc = New-WebClient
        $wc.add_DownloadStringCompleted({
            param($s, $e)
            try {
                if ($e.Error) { throw $e.Error }
                $m = [regex]::Match([string]$e.Result, 'Commit/([0-9a-f]{40})')
                if (-not $m.Success) { throw 'commit id not found' }
                Receive-RemoteSha $m.Groups[1].Value
            } catch {
                Complete-Update ('확인 실패: ' + $_.Exception.Message) $false
            }
        })
        $wc.DownloadStringAsync((New-Object System.Uri(('https://github.com/{0}/commits/{1}.atom' -f $Repo, $Branch))))
    } catch {
        Complete-Update ('확인 실패: ' + $_.Exception.Message) $false
    }
}
$miUpdate.add_Click({ Start-UpdateCheck $true })
$miRestart.add_Click({
    try { Restart-ViaLauncher } catch { Write-Log ('restart failed: ' + $_.Exception.Message) }
    Exit-App
})

# 켤 때 확인을 마쳤으면 6시간 뒤부터, 못 마쳤으면 5초 뒤에 한 번 더 확인한다
$updateTimer = New-Object System.Windows.Forms.Timer
$updateTimer.Interval = 6 * 60 * 60 * 1000
if (-not $script:StartupChecked) { $updateTimer.Interval = 5000 }
$updateTimer.add_Tick({
    $updateTimer.Interval = 6 * 60 * 60 * 1000
    Start-UpdateCheck $false
})

# 다른 실행이 "창을 보여 달라"고 신호를 보냈는지 살핀다. 화면이 끝내 안 뜨면 3초 뒤에라도 창을 보인다.
$script:Ticks = 0
$pollTimer = New-Object System.Windows.Forms.Timer
$pollTimer.Interval = 500
$pollTimer.add_Tick({
    $script:Ticks++
    if ($ShowEvent.WaitOne(0)) { Show-Window }
    # 마지막 위치와 크기를 기억한다: 무엇으로 움직였든 달라졌으면 적어 둔다
    if ($form.Visible -and -not $script:DragKind -and $form.Bounds.ToString() -ne $script:SavedBounds) { Save-Bounds }
    if (-not $script:PageReady -and $script:Ticks -eq 6) { $script:PageReady = $true; Show-Window }
})

$form.add_Shown({
    if ($script:HasNative) {
        try { $round = 2; [void][TodoWidget.Native]::DwmSetWindowAttribute($form.Handle, 33, [ref]$round, 4) } catch {}
    }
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
