# Log diario en %LOCALAPPDATA%\dev-tool\logs (se conservan 14 dias).
# Si esa carpeta no se puede crear o escribir (permisos, antivirus/EDR corporativo bloqueando la escritura),
# se intenta %TEMP%\dev-tool\logs como respaldo; si tampoco funciona, el motivo queda en $script:LogInitError
# para que quien invoca (consola, -Json, agente) sepa por que no hay log en lugar de quedarse en silencio.

$script:LogFile = $null
$script:LogInitError = $null

function Initialize-DevToolLogAt([string]$Dir, [string]$CommandLine) {
    New-Item -ItemType Directory -Force $Dir | Out-Null
    $script:LogFile = Join-Path $Dir ("{0}.log" -f (Get-Date -Format 'yyyy-MM-dd'))
    Get-ChildItem $Dir -Filter '*.log' | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-14) } | Remove-Item -ErrorAction SilentlyContinue
    Add-LogLine ''
    Add-LogLine ("===== {0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $CommandLine)
}

function Initialize-DevToolLog {
    param([string]$CommandLine)
    $script:LogFile = $null
    $script:LogInitError = $null
    $primary = Join-Path $env:LOCALAPPDATA 'dev-tool\logs'
    try { Initialize-DevToolLogAt $primary $CommandLine; return }
    catch { $primaryError = $_.Exception.Message }

    $fallback = Join-Path $env:TEMP 'dev-tool\logs'
    try { Initialize-DevToolLogAt $fallback $CommandLine }
    catch {
        $script:LogFile = $null
        $script:LogInitError = "No se pudo escribir el log ni en '$primary' ($primaryError) ni en '$fallback' ($($_.Exception.Message)). " +
        'Puede ser un antivirus/EDR corporativo (CrowdStrike, Defender, etc.) bloqueando la escritura en esas carpetas.'
    }
}

function Add-LogLine([string]$Text) {
    if (-not $script:LogFile) { return }
    try { [IO.File]::AppendAllText($script:LogFile, $Text + [Environment]::NewLine, [Text.Encoding]::UTF8) } catch { }
}
