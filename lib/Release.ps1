# 大文件：上传 Release（curl 直传，支持中文路径），仓库里只留带 SHA256 的指针 JSON
#
# 注意：GitHub 会把 Release 资产名里的非 ASCII 字符剥掉，纯中文名会变成空名。
# 因此资产名统一转成 ASCII 安全形式；原始文件名完整保存在指针里。

function Get-ReleaseTag {
    return ('assets-' + (Get-Date -Format 'yyyy-MM'))
}

function Get-InboxFullName {
    return ('{0}/{1}' -f $script:Config.owner, $script:Config.inboxRepo)
}

function Ensure-ReleaseExists {
    param([string]$Tag)

    $full = Get-InboxFullName
    $view = Invoke-GhNative -Arguments @('release', 'view', $Tag, '--repo', $full)
    if ($view.Code -eq 0) { return }

    $create = Invoke-GhNative -Arguments @(
        'release', 'create', $Tag,
        '--repo', $full,
        '--title', ('归档 ' + $Tag),
        '--notes', '大文件归档资产，由 ghdrop 自动创建。仓库中仅保留指针 JSON。'
    )
    if ($create.Code -ne 0) {
        throw "创建 Release 失败：$($create.Output)"
    }
}

function Get-AsciiAssetName {
    param(
        [string]$Name,
        [string]$Sha
    )
    if ($Name -match '^[A-Za-z0-9._-]+$') { return $Name }
    $ext = [System.IO.Path]::GetExtension($Name)
    $prefix = $Sha.Substring(0, 8)
    return ('asset-' + $prefix + $ext)
}

function Remove-ExistingAsset {
    param(
        [string]$Tag,
        [string]$AssetName
    )
    $full = Get-InboxFullName
    $view = Invoke-GhNative -Arguments @('release', 'view', $Tag, '--repo', $full, '--json', 'assets')
    if ($view.Code -ne 0) { return }

    $assets = $null
    try { $assets = ($view.Output | ConvertFrom-Json).assets } catch { return }
    if (-not $assets) { return }

    foreach ($a in $assets) {
        if ($a.name -eq $AssetName) {
            $del = Invoke-GhNative -Arguments @('api', '-X', 'DELETE', ("repos/$full/releases/assets/" + $a.id))
            if ($del.Code -ne 0) {
                throw "同名资产已存在且删除失败：$($del.Output)"
            }
        }
    }
}

function Upload-ReleaseAsset {
    param(
        [string]$Tag,
        [string]$Path,
        [string]$AssetName
    )

    $full = Get-InboxFullName

    Remove-ExistingAsset -Tag $Tag -AssetName $AssetName

    $rid = (Invoke-GhNative -Arguments @('api', "repos/$full/releases/tags/$Tag", '--jq', '.id')).Output
    if (-not $rid) { throw '拿不到 Release id' }

    $token = (Invoke-GhNative -Arguments @('auth', 'token')).Output
    if (-not $token) { throw 'gh 未登录，取不到 token' }

    $enc = [uri]::EscapeDataString($AssetName)
    $url = "https://uploads.github.com/repos/$full/releases/$rid/assets?name=$enc"

    # token 写进临时 curl 配置文件，避免出现在命令行被其他进程看到
    $conf = Join-Path $env:TEMP ('ghdrop-curl-' + [guid]::NewGuid().ToString('N') + '.conf')
    $confLines = @(
        ('header = "Authorization: Bearer ' + $token + '"'),
        ('url = "' + $url + '"')
    )
    [System.IO.File]::WriteAllText($conf, ($confLines -join "`n"), (New-Object System.Text.UTF8Encoding($false)))

    $out = ''
    $code = 1
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & $script:CurlExe -sS --ssl-no-revoke -K $conf -X POST -H 'Content-Type: application/octet-stream' --data-binary ("@" + $Path) 2>&1
        $code = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $old
        Remove-Item -LiteralPath $conf -Force -ErrorAction SilentlyContinue
    }

    if ($code -ne 0) { throw "上传 Release 失败：$out" }

    $json = $null
    try { $json = ($out | Out-String) | ConvertFrom-Json } catch { throw "上传返回无法解析：$out" }
    if (-not $json.name) { throw "上传返回异常：$out" }

    return $json
}

function Publish-BigFile {
    param([string]$Path)

    $item = Get-Item -LiteralPath $Path -Force
    $tag = Get-ReleaseTag
    $full = Get-InboxFullName

    Ensure-ReleaseExists -Tag $tag

    $hash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLower()
    $assetName = Get-AsciiAssetName -Name $item.Name -Sha $hash

    $uploaded = Upload-ReleaseAsset -Tag $tag -Path $Path -AssetName $assetName

    $url = "https://github.com/$full/releases/download/$tag/$assetName"

    $pointer = [ordered]@{
        name         = $item.Name
        size         = $item.Length
        sha256       = $hash
        release_tag  = $tag
        asset_name   = $assetName
        url          = $url
        uploaded_at  = (Get-Date -Format 'o')
    }

    $destDir = Get-InboxDestDir
    $pointerPath = Join-Path $destDir ($item.Name + '.pointer.json')

    $json = $pointer | ConvertTo-Json
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($pointerPath, $json, $utf8NoBom)

    return $pointerPath
}
