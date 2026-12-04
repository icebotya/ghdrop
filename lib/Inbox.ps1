# 收件箱：常驻工作副本 + 年月归档 + 空目录补 .gitkeep

function Initialize-InboxRepo {
    $repo = $script:Config.inboxPath
    if (-not (Test-Path -LiteralPath (Join-Path $repo '.git'))) {
        throw "找不到 inbox 工作副本：$repo（请先运行 install.ps1）"
    }
}

function Sync-InboxRepo {
    Initialize-InboxRepo
    $repo = $script:Config.inboxPath
    $r = Invoke-GitNative -Repo $repo -Arguments @('pull', '--rebase', '--autostash', '--quiet')
    if ($r.Code -ne 0 -and $r.Output -match 'CONFLICT|unmerged|would be overwritten') {
        throw "inbox 拉取时出现冲突，已停下保留现场：$($r.Output)"
    }
}

function Get-InboxDestDir {
    $repo = $script:Config.inboxPath
    $rel = Join-Path (Get-Date -Format 'yyyy') (Get-Date -Format 'MM')
    $dir = Join-Path $repo $rel
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    return $dir
}

function Copy-IntoInbox {
    param(
        [string]$Source,
        [string]$Name
    )

    $destDir = Get-InboxDestDir
    $dest = Join-Path $destDir $Name

    if (Test-Path -LiteralPath $dest) {
        $base = [System.IO.Path]::GetFileNameWithoutExtension($Name)
        $ext = [System.IO.Path]::GetExtension($Name)
        $dest = Join-Path $destDir ('{0}-{1}{2}' -f $base, (Get-Date -Format 'yyyyMMddHHmmss'), $ext)
    }

    Copy-Item -LiteralPath $Source -Destination $dest -Recurse -Force

    if (Test-Path -LiteralPath $dest -PathType Container) {
        Add-MissingKeepFiles -Root $dest
    }
    return $dest
}

function Add-MissingKeepFiles {
    param([string]$Root)
    Get-ChildItem -LiteralPath $Root -Recurse -Directory -Force -ErrorAction SilentlyContinue | ForEach-Object {
        $children = @(Get-ChildItem -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue)
        if ($children.Count -eq 0) {
            New-Item -ItemType File -Path (Join-Path $_.FullName '.gitkeep') -Force | Out-Null
        }
    }
    $rootChildren = @(Get-ChildItem -LiteralPath $Root -Force -ErrorAction SilentlyContinue)
    if ($rootChildren.Count -eq 0) {
        New-Item -ItemType File -Path (Join-Path $Root '.gitkeep') -Force | Out-Null
    }
}

function Publish-InboxChanges {
    param([string]$Message)

    $repo = $script:Config.inboxPath
    Invoke-GitChecked -Repo $repo -Arguments @('add', '-A') -What '暂存改动' | Out-Null

    $status = Invoke-GitNative -Repo $repo -Arguments @('status', '--porcelain')
    if (-not $status.Output) { return '无变化' }

    $commit = Invoke-GitNative -Repo $repo -Arguments @('commit', '-m', $Message)
    if ($commit.Code -ne 0) { throw "提交失败：$($commit.Output)" }

    Push-WithRetry $repo
    return '已提交并推送'
}
