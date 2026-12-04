# 推送前拦截：敏感文件名、密钥内容、单文件体积、文件夹内超大文件

function Test-BlockedName {
    param([string]$Name)
    foreach ($pattern in $script:Config.blockedNames) {
        if ($Name -like $pattern) { return $true }
    }
    return $false
}

function Test-SecretContent {
    param([string]$Path)
    $textExt = @(
        '.txt', '.md', '.json', '.yml', '.yaml', '.ini', '.cfg', '.conf', '.env',
        '.ps1', '.py', '.js', '.ts', '.sh', '.bat', '.cmd', '.xml', '.toml',
        '.properties', '.log', '.sql', '.csv', '.gitconfig', '.htaccess'
    )
    $ext = [System.IO.Path]::GetExtension($Path).ToLower()
    if ($textExt -notcontains $ext) { return $null }

    $item = Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue
    if (-not $item -or $item.Length -gt 1MB) { return $null }

    $content = Get-Content -LiteralPath $Path -Raw -ErrorAction SilentlyContinue
    if (-not $content) { return $null }

    foreach ($pattern in $script:Config.secretPatterns) {
        if ($content -match $pattern) { return $pattern }
    }
    return $null
}

function Test-DropItem {
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        throw "路径不存在：$Path"
    }

    $item = Get-Item -LiteralPath $Path -Force
    $name = $item.Name

    if (Test-BlockedName $name) {
        throw "「$name」属于密钥或凭据类文件，已拦截。"
    }

    if ($item.PSIsContainer) {
        $files = @(Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue)
        $gitMax = [double]$script:Config.thresholds.gitMaxMB

        $overs = @($files | Where-Object { $_.Length -gt ($gitMax * 1MB) })
        if ($overs.Count -gt 0) {
            $sample = ($overs | Select-Object -First 3 | ForEach-Object { $_.Name }) -join '、'
            throw ("文件夹里有 {0} 个文件超过 {1} MB（如 {2}），请把这些文件单独拖出来，走 Release 通道。" -f $overs.Count, $gitMax, $sample)
        }

        $total = ($files | Measure-Object -Property Length -Sum).Sum
        if ($null -eq $total) { $total = 0 }
        return [pscustomobject]@{ Kind = 'dir'; Size = [double]$total; Name = $name }
    }

    $hit = Test-SecretContent $Path
    if ($hit) {
        throw "「$name」内容里检出疑似密钥（匹配规则：$hit），已拦截。"
    }

    return [pscustomobject]@{ Kind = 'file'; Size = [double]$item.Length; Name = $name }
}
