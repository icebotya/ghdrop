# 项目模式：拖入含 .git 的文件夹，直接提交并推送该仓库

function Publish-ProjectFolder {
    param([string]$Path)

    $status = Invoke-GitNative -Repo $Path -Arguments @('status', '--porcelain')
    if ($status.Code -ne 0) {
        throw "这不是有效的 Git 仓库：$($status.Output)"
    }
    if (-not $status.Output) { return '无改动，跳过' }

    $remote = Invoke-GitNative -Repo $Path -Arguments @('remote', 'get-url', 'origin')
    if ($remote.Code -ne 0) {
        throw "该仓库没有配置 origin 远程。"
    }

    Invoke-GitChecked -Repo $Path -Arguments @('add', '-A') -What '暂存改动' | Out-Null

    $userName = $script:Config.userName
    $userEmail = $script:Config.userEmail
    $msg = 'update via ghdrop ' + (Get-Date -Format 'yyyy-MM-dd HH:mm')

    $commit = Invoke-GitNative -Repo $Path -Arguments @(
        '-c', "user.name=$userName",
        '-c', "user.email=$userEmail",
        'commit', '-m', $msg
    )
    if ($commit.Code -ne 0) { throw "提交失败：$($commit.Output)" }

    $pull = Invoke-GitNative -Repo $Path -Arguments @('pull', '--rebase', '--autostash', '--quiet')
    if ($pull.Code -ne 0) {
        throw "远程有冲突，已停下（本地提交已保留，可手动解决）：$($pull.Output)"
    }

    Push-WithRetry $Path
    return '已提交并推送'
}
