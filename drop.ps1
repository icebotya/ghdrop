#requires -version 5.1
param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Items
)

$ErrorActionPreference = 'Stop'

try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
try { $Host.UI.RawUI.WindowTitle = 'ghdrop - 推到 GitHub' } catch { }

$script:Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$configPath = Join-Path $script:Root 'config.json'
if (-not (Test-Path -LiteralPath $configPath)) {
    Write-Host '缺少 config.json，安装不完整。' -ForegroundColor Red
    Read-Host '按回车关闭'
    exit 1
}

function Wait-ForInput {
    try {
        if ([Console]::IsInputRedirected) { return }
    } catch { return }
    Read-Host '  按回车关闭'
}

$script:Config = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
$script:GitExe = $script:Config.gitExe
$script:GhExe = $script:Config.ghExe
$script:CurlExe = $script:Config.curlExe

. (Join-Path $script:Root 'lib\Common.ps1')
. (Join-Path $script:Root 'lib\Log.ps1')
. (Join-Path $script:Root 'lib\Guard.ps1')
. (Join-Path $script:Root 'lib\Router.ps1')
. (Join-Path $script:Root 'lib\Inbox.ps1')
. (Join-Path $script:Root 'lib\Release.ps1')
. (Join-Path $script:Root 'lib\Project.ps1')

Initialize-Log

if (-not $Items -or $Items.Count -eq 0) {
    Write-Host ''
    Write-Host '  用法：把文件或文件夹拖到这个快捷方式上' -ForegroundColor Cyan
    Write-Host ''
    Write-Host '    普通文件 / 普通文件夹     归档到私有仓库 inbox' -ForegroundColor Gray
    Write-Host '    100 MB - 2 GB 的文件      上传 Release，仓库只留指针' -ForegroundColor Gray
    Write-Host '    含 .git 的项目文件夹      直接提交并推送该项目' -ForegroundColor Gray
    Write-Host ''
    Wait-ForInput
    exit 0
}

$mutex = New-Object System.Threading.Mutex($false, 'GhDrop_SingleInstance')
$acquired = $false
$exitCode = 0
$pauseAtEnd = $false

try {
    $acquired = $mutex.WaitOne(120000, $false)
    if (-not $acquired) {
        throw '上一次推送仍在进行中（已等待 2 分钟），请稍后再拖。'
    }

    Write-Log -Level 'INFO' -Message ('开始处理 ' + $Items.Count + ' 项')

    $repoSize = Get-RepoSizeBytes $script:Config.inboxPath
    $maxRepoGB = [double]$script:Config.thresholds.maxRepoGB
    if ($repoSize -gt ($maxRepoGB * 1GB)) {
        throw ("inbox 仓库已经 {0}，超过 {1} GB 上限。建议新建 inbox-{2} 仓库滚动归档。" -f (Format-Size $repoSize), $maxRepoGB, (Get-Date -Format 'yyyy'))
    }

    $valid = @()
    $failed = @()

    foreach ($p in $Items) {
        try {
            $info = Test-DropItem -Path $p
            $full = (Get-Item -LiteralPath $p -Force).FullName
            $valid += [pscustomobject]@{ Path = $full; Name = $info.Name; Size = $info.Size; Kind = $info.Kind }
        } catch {
            $failed += [pscustomobject]@{ Path = $p; Name = (Split-Path -Leaf $p); Size = 0; Message = $_.Exception.Message }
        }
    }

    $totalBytes = 0
    if ($valid.Count -gt 0) {
        $totalBytes = ($valid | Measure-Object -Property Size -Sum).Sum
    }
    if ($totalBytes -gt ([double]$script:Config.thresholds.pushMaxMB * 1MB)) {
        throw ("这一批合计 {0}，超过单次推送上限 {1} MB。请分批拖。" -f (Format-Size $totalBytes), $script:Config.thresholds.pushMaxMB)
    }

    Write-Host ''
    Write-Host ('  ghdrop  ' + $Items.Count + ' 项待处理') -ForegroundColor Cyan
    Write-Host ''

    $inboxItems = @()
    $results = @()

    foreach ($v in $valid) {
        try {
            $route = Resolve-DropRoute -Path $v.Path

            switch ($route) {
                'project' {
                    $msg = Publish-ProjectFolder -Path $v.Path
                    $results += [pscustomobject]@{ Name = $v.Name; Size = $v.Size; Text = $msg; Ok = $true }
                }
                'too-big' {
                    throw ("{0} 超过 2 GB 上限，GitHub 无法接收。请压缩后再拖，或改用网盘。" -f (Format-Size $v.Size))
                }
                'release' {
                    Sync-InboxRepo
                    $pointer = Publish-BigFile -Path $v.Path
                    $inboxItems += [pscustomobject]@{ Kind = 'pointer'; Source = $v.Path; Name = $v.Name; Dest = $pointer }
                    $results += [pscustomobject]@{ Name = $v.Name; Size = $v.Size; Text = ('已传 Release ' + (Get-ReleaseTag)); Ok = $true }
                }
                default {
                    Sync-InboxRepo
                    $dest = Copy-IntoInbox -Source $v.Path -Name $v.Name
                    $inboxItems += [pscustomobject]@{ Kind = 'copy'; Source = $v.Path; Name = $v.Name; Dest = $dest }
                    $results += [pscustomobject]@{ Name = $v.Name; Size = $v.Size; Text = ('归档到 ' + (Split-Path -Leaf (Split-Path -Parent $dest)) + ' 月'); Ok = $true }
                }
            }
        } catch {
            $results += [pscustomobject]@{ Name = $v.Name; Size = $v.Size; Text = $_.Exception.Message; Ok = $false }
            Write-Log -Level 'ERROR' -Message ($v.Name + ' : ' + $_.Exception.Message)
        }
    }

    if ($inboxItems.Count -gt 0) {
        try {
            $commitMsg = ('归档 ' + $inboxItems.Count + ' 项 (' + (Get-Date -Format 'yyyy-MM-dd HH:mm') + ')')
            $pushResult = Publish-InboxChanges -Message $commitMsg
            Write-Log -Level 'INFO' -Message ('inbox 推送：' + $pushResult)
            if ($pushResult -eq '无变化') {
                $results += [pscustomobject]@{ Name = 'inbox'; Size = 0; Text = '没有任何变化'; Ok = $true }
            }
        } catch {
            $results += [pscustomobject]@{ Name = 'inbox 推送'; Size = 0; Text = $_.Exception.Message; Ok = $false }
            Write-Log -Level 'ERROR' -Message ('inbox 推送失败：' + $_.Exception.Message)
        }
    }

    foreach ($f in $failed) {
        $results += [pscustomobject]@{ Name = $f.Name; Size = 0; Text = $f.Message; Ok = $false }
        Write-Log -Level 'WARN' -Message ($f.Name + ' : ' + $f.Message)
    }

    Write-Host ''
    foreach ($r in $results) {
        $sizeText = ''
        if ($r.Size -gt 0) { $sizeText = Format-Size $r.Size }
        if ($r.Ok) {
            Write-Host ('  [OK]   {0,-28} {1,-10} {2}' -f $r.Name, $sizeText, $r.Text) -ForegroundColor Green
        } else {
            Write-Host ('  [FAIL] {0,-28} {1,-10} {2}' -f $r.Name, $sizeText, $r.Text) -ForegroundColor Red
        }
    }
    Write-Host ''

    $failCount = @($results | Where-Object { -not $_.Ok }).Count
    if ($failCount -gt 0) {
        Write-Host ("  {0} 项成功，{1} 项失败。日志：{2}" -f ($results.Count - $failCount), $failCount, $script:LogFile) -ForegroundColor Yellow
        $pauseAtEnd = $true
        $exitCode = 1
    } else {
        Write-Host ('  全部完成。日志：' + $script:LogFile) -ForegroundColor DarkGray
        Write-Log -Level 'INFO' -Message '全部成功'
    }
}
catch {
    Write-Host ''
    Write-Host ('  [中止] ' + $_.Exception.Message) -ForegroundColor Red
    Write-Host ''
    Write-Log -Level 'ERROR' -Message ('中止：' + $_.Exception.Message)
    $pauseAtEnd = $true
    $exitCode = 1
}
finally {
    if ($acquired) {
        try { $mutex.ReleaseMutex() } catch { }
    }
    try { $mutex.Dispose() } catch { }
}

if ($pauseAtEnd) {
    Write-Host ''
    Wait-ForInput
} else {
    Start-Sleep -Milliseconds 1500
}

exit $exitCode
