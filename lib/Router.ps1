# 路由判定：项目直推 / 收件箱归档 / Release 大文件 / 拒绝

function Resolve-DropRoute {
    param([string]$Path)

    $item = Get-Item -LiteralPath $Path -Force
    $gitMaxMB = [double]$script:Config.thresholds.gitMaxMB
    $releaseMaxMB = [double]$script:Config.thresholds.releaseMaxMB

    if ($item.PSIsContainer) {
        if (Test-Path -LiteralPath (Join-Path $Path '.git')) { return 'project' }
        return 'inbox-dir'
    }

    if ($item.Length -ge ($releaseMaxMB * 1MB)) { return 'too-big' }
    if ($item.Length -gt ($gitMaxMB * 1MB)) { return 'release' }
    return 'inbox'
}
