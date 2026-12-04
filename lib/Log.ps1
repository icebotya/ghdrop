# 日志：按月份切分，UTF-8 写入

function Initialize-Log {
    $dir = $script:Config.logPath
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $script:LogFile = Join-Path $dir ('ghdrop-{0}.log' -f (Get-Date -Format 'yyyy-MM'))
}

function Write-Log {
    param(
        [string]$Level,
        [string]$Message
    )
    if (-not $script:LogFile) { return }
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    try {
        Add-Content -LiteralPath $script:LogFile -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
    } catch { }
}
