#requires -version 5.1

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path

Write-Host ''
Write-Host '  ghdrop 安装' -ForegroundColor Cyan
Write-Host ''

$configPath = Join-Path $root 'config.json'
if (-not (Test-Path -LiteralPath $configPath)) {
    throw '缺少 config.json'
}
$config = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json

# 1. 数据目录
if (-not (Test-Path -LiteralPath $config.logPath)) {
    New-Item -ItemType Directory -Path $config.logPath -Force | Out-Null
    Write-Host ('  [OK] 日志目录 ' + $config.logPath)
}

# 2. inbox 工作副本
if (-not (Test-Path -LiteralPath (Join-Path $config.inboxPath '.git'))) {
    Write-Host ('  [..] 克隆 ' + $config.owner + '/' + $config.inboxRepo + ' 到 ' + $config.inboxPath)
    $parent = Split-Path -Parent $config.inboxPath
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    & $config.gitExe -c http.sslBackend=schannel clone ("https://github.com/" + $config.owner + "/" + $config.inboxRepo + ".git") $config.inboxPath
    if ($LASTEXITCODE -ne 0) { throw '克隆 inbox 失败' }
}
& $config.gitExe -C $config.inboxPath config core.longpaths true
& $config.gitExe -C $config.inboxPath config core.quotepath false
Write-Host ('  [OK] inbox 工作副本就绪')

# 3. 快捷方式
$target = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$argsLine = '-NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $root 'drop.ps1') + '"'

$shell = New-Object -ComObject WScript.Shell

$shortcutPlaces = @(
    @{ Path = (Join-Path ([Environment]::GetFolderPath('Desktop')) '推到 GitHub.lnk'); Label = '桌面' },
    @{ Path = (Join-Path $env:APPDATA 'Microsoft\Windows\SendTo\推到 GitHub.lnk'); Label = '发送到菜单' }
)

foreach ($place in $shortcutPlaces) {
    $parent = Split-Path -Parent $place.Path
    if (-not (Test-Path -LiteralPath $parent)) { continue }

    $lnk = $shell.CreateShortcut($place.Path)
    $lnk.TargetPath = $target
    $lnk.Arguments = $argsLine
    $lnk.WorkingDirectory = $root
    $lnk.IconLocation = "$target,0"
    $lnk.Description = '把文件拖到这里，自动推送到 GitHub'
    $lnk.Save()
    Write-Host ('  [OK] ' + $place.Label + ' -> ' + $place.Path)
}

Write-Host ''
Write-Host '  安装完成。两种用法：' -ForegroundColor Green
Write-Host '    1) 把文件直接拖到桌面上的「推到 GitHub」图标'
Write-Host '    2) 右键文件 -> 发送到 -> 推到 GitHub'
Write-Host ''
try {
    if (-not [Console]::IsInputRedirected) { Read-Host '  按回车关闭' }
} catch { }
