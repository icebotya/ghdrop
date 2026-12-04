# 公共函数：git / gh 调用封装、尺寸格式化、仓库体积

# 说明：Windows PowerShell 5.1 在 $ErrorActionPreference='Stop' 时，
# 会把原生命令写到 stderr 的 warning 当成终止错误抛出，导致 git 正常输出警告就中断。
# 因此调用原生命令时临时降到 Continue，只看退出码。

function Invoke-GitNative {
    param(
        [string]$Repo,
        [string[]]$Arguments
    )
    $base = @(
        '-C', $Repo,
        '-c', 'http.sslBackend=schannel',
        '-c', 'core.longpaths=true',
        '-c', 'core.quotepath=false'
    )
    $all = $base + $Arguments

    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & $script:GitExe @all 2>&1
        $code = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $old
    }

    [pscustomobject]@{
        Code   = $code
        Output = (($out | Out-String).Trim())
    }
}

function Invoke-GitChecked {
    param(
        [string]$Repo,
        [string[]]$Arguments,
        [string]$What = 'git 操作'
    )
    $r = Invoke-GitNative -Repo $Repo -Arguments $Arguments
    if ($r.Code -ne 0) {
        throw "$What 失败：$($r.Output)"
    }
    return $r
}

function Invoke-GhNative {
    param([string[]]$Arguments)

    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & $script:GhExe @Arguments 2>&1
        $code = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $old
    }

    [pscustomobject]@{
        Code   = $code
        Output = (($out | Out-String).Trim())
    }
}

function Format-Size {
    param([double]$Bytes)
    if ($Bytes -ge 1GB) { return ('{0:N2} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N0} KB' -f ($Bytes / 1KB)) }
    return ('{0:N0} B' -f $Bytes)
}

function Get-RepoSizeBytes {
    param([string]$Repo)
    $gitDir = Join-Path $Repo '.git'
    if (-not (Test-Path -LiteralPath $gitDir)) { return 0 }
    $sum = (Get-ChildItem -LiteralPath $gitDir -Recurse -File -Force -ErrorAction SilentlyContinue |
            Measure-Object -Property Length -Sum).Sum
    if ($null -eq $sum) { return 0 }
    return [double]$sum
}

function Push-WithRetry {
    param([string]$Repo)
    $delays = @(2, 5, 10)
    $last = ''
    for ($i = 0; $i -lt 3; $i++) {
        $r = Invoke-GitNative -Repo $Repo -Arguments @('push', 'origin', 'HEAD')
        if ($r.Code -eq 0) { return }
        $last = $r.Output
        if ($i -lt 2) { Start-Sleep -Seconds $delays[$i] }
    }
    throw "推送失败（已重试 3 次）：$last"
}

# 没有交互输入时（被脚本调用 / 管道）不要卡在 Read-Host
function Wait-ForUserClose {
    try {
        if ([Console]::IsInputRedirected) { return }
    } catch { return }
    Read-Host '  按回车关闭'
}
