# To-do 위젯 실행기. run_todo.bat 이 부른다.
# 순서: 받아 둔 새 버전(app.new)으로 교체 -> 실행 -> 새 버전이 뜨지 못하면 이전 버전(app.old)으로 되돌려 다시 실행.
# 이 파일과 run_todo.bat 은 자동 업데이트 대상이 아니다. 업데이트되는 것은 app\ 폴더뿐이다.
$ErrorActionPreference = 'Stop'
$Root = (Split-Path -Parent $MyInvocation.MyCommand.Path).TrimEnd('\')
$App = Join-Path $Root 'app'
$New = Join-Path $Root 'app.new'
$Old = Join-Path $Root 'app.old'
$Bad = Join-Path $Root 'app.bad'
$LogDir = Join-Path $env:APPDATA 'TodoWidget'

function Write-Log([string]$msg) {
    try {
        if (-not (Test-Path -LiteralPath $LogDir)) { New-Item -ItemType Directory -Path $LogDir -Force | Out-Null }
        Add-Content -LiteralPath (Join-Path $LogDir 'launch.log') -Value ('{0}  {1}' -f (Get-Date -Format 's'), $msg) -Encoding UTF8
    } catch {}
}
function Show-Error([string]$text) {
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [void][System.Windows.Forms.MessageBox]::Show($text, 'To-do', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
    } catch {}
}

# 1) 새 버전 교체. app.new 는 완성된 것만 그 이름을 갖는다.
$swapped = $false
if (Test-Path -LiteralPath $New) {
    try {
        if (Test-Path -LiteralPath $Old) { Remove-Item -LiteralPath $Old -Recurse -Force }
        if (Test-Path -LiteralPath $App) { Rename-Item -LiteralPath $App -NewName 'app.old' }
        Rename-Item -LiteralPath $New -NewName 'app'
        $swapped = $true
        Write-Log 'update applied'
    } catch {
        Write-Log ('update swap failed: ' + $_.Exception.Message)
        if (-not (Test-Path -LiteralPath $App) -and (Test-Path -LiteralPath $Old)) { Rename-Item -LiteralPath $Old -NewName 'app' }
    }
}

# 2) 인터넷에서 받은 파일 표시를 지운다. 남아 있으면 Windows 가 DLL 을 불러오지 않는다.
# 표시는 zip 을 풀 때 모든 파일에 한꺼번에 붙으므로 DLL 만 살펴보고, 있을 때만 전부 지운다. 보통 처음 한 번이다.
$blocked = $true
try {
    $blocked = $false
    foreach ($dll in (Get-ChildItem -LiteralPath (Join-Path $App 'lib') -Filter '*.dll' -File)) {
        if (Get-Item -LiteralPath $dll.FullName -Stream 'Zone.Identifier' -ErrorAction SilentlyContinue) { $blocked = $true }
    }
} catch { $blocked = $true }
if ($blocked) { try { Get-ChildItem -LiteralPath $Root -Recurse -File | Unblock-File } catch {} }

# 3) 실행
function Start-Host { & (Join-Path $App 'host.ps1') -Root $Root }
try {
    Start-Host
} catch {
    $detail = ($_ | Out-String)
    Write-Log ('start failed: ' + $detail)
    if ($swapped -and (Test-Path -LiteralPath $Old)) {
        # 방금 바꾼 새 버전이 뜨지 못했다. 이전 버전으로 되돌리고, 같은 버전을 다시 받지 않게 표시해 둔다.
        try {
            $sha = ''
            try { $sha = ([System.IO.File]::ReadAllText((Join-Path $App '.sha'))).Trim() } catch {}
            if (Test-Path -LiteralPath $Bad) { Remove-Item -LiteralPath $Bad -Recurse -Force }
            Rename-Item -LiteralPath $App -NewName 'app.bad'
            Rename-Item -LiteralPath $Old -NewName 'app'
            if ($sha) { [System.IO.File]::WriteAllText((Join-Path $Root 'skip.sha'), $sha) }
            Write-Log 'rolled back to previous version'
            Start-Host
        } catch {
            Write-Log ('rollback failed: ' + ($_ | Out-String))
            Show-Error ('To-do 위젯을 시작하지 못했습니다.' + "`r`n`r`n" + $_.Exception.Message + "`r`n`r`n" + '자세한 내용: ' + (Join-Path $LogDir 'launch.log'))
        }
    } else {
        Show-Error ('To-do 위젯을 시작하지 못했습니다.' + "`r`n`r`n" + $_.Exception.Message + "`r`n`r`n" + '자세한 내용: ' + (Join-Path $LogDir 'launch.log'))
    }
}
