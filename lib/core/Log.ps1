# Log diario en %LOCALAPPDATA%\dev-tool\logs (se conservan 14 dias).

$script:LogFile = $null

function Initialize-DevToolLog {
    param([string]$CommandLine)
    $dir = Join-Path $env:LOCALAPPDATA 'dev-tool\logs'
    try {
        New-Item -ItemType Directory -Force $dir | Out-Null
        $script:LogFile = Join-Path $dir ("{0}.log" -f (Get-Date -Format 'yyyy-MM-dd'))
        Get-ChildItem $dir -Filter '*.log' | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-14) } | Remove-Item -ErrorAction SilentlyContinue
        Add-LogLine ''
        Add-LogLine ("===== {0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $CommandLine)
    }
    catch { $script:LogFile = $null }
}

function Add-LogLine([string]$Text) {
    if (-not $script:LogFile) { return }
    try { [IO.File]::AppendAllText($script:LogFile, $Text + [Environment]::NewLine, [Text.Encoding]::UTF8) } catch { }
}
