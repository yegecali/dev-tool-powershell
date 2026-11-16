# Estado de los servicios gestionados: PID registrado, modo (ventana/oculto) y log.

function Get-ServiceRunDir {
    $dir = Join-Path $env:LOCALAPPDATA 'dev-tool\services'
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
    $dir
}

function Resolve-ServiceWindowMode([string]$Mode) {
    switch ($Mode) {
        'hidden' { 'hidden' }
        'visible' { 'visible' }
        default { if ($script:NonInteractive) { 'hidden' } else { 'visible' } }
    }
}

function Get-ServiceLogPath([string]$Name) { Join-Path (Get-ServiceRunDir) "$Name.log" }

function Get-ServiceLogTail([string]$Name, [int]$Lines = 30) {
    $log = Get-ServiceLogPath $Name
    if (Test-Path $log) { @(Get-Content $log -Tail $Lines -ErrorAction SilentlyContinue) } else { @() }
}

# Estado guardado + si el proceso sigue vivo (se compara la hora de inicio para no confundir PIDs reutilizados).
function Get-ManagedServiceState([string]$Name) {
    $file = Join-Path (Get-ServiceRunDir) "$Name.json"
    if (-not (Test-Path $file)) { return $null }
    try { $s = Get-Content $file -Raw | ConvertFrom-Json } catch { return $null }
    $proc = Get-Process -Id ([int]$s.pid) -ErrorAction SilentlyContinue
    $alive = $false
    if ($proc) {
        try { $alive = [math]::Abs(($proc.StartTime - [datetime]$s.startedAt).TotalSeconds) -lt 5 } catch { $alive = $true }
    }
    [pscustomobject]@{
        Name = $Name; Pid = [int]$s.pid; Mode = $s.mode; StartedAt = $s.startedAt; Command = $s.command
        Log = $(if ($s.mode -eq 'hidden') { Get-ServiceLogPath $Name } else { $null }); Alive = $alive; StateFile = $file
    }
}

function Save-ManagedServiceState([string]$Name, $Process, [string]$Mode, [string]$Command) {
    $start = try { $Process.StartTime.ToString('o') } catch { (Get-Date).ToString('o') }
    $state = [ordered]@{ name = $Name; pid = $Process.Id; mode = $Mode; startedAt = $start; command = $Command }
    Set-Content -Path (Join-Path (Get-ServiceRunDir) "$Name.json") -Value (ConvertTo-Json $state -Compress) -Encoding UTF8
}

function Remove-ManagedServiceState([string]$Name) {
    Remove-Item (Join-Path (Get-ServiceRunDir) "$Name.json") -ErrorAction SilentlyContinue
}

function Get-ManagedServiceInfo([string]$Name) {
    $s = Get-ManagedServiceState $Name
    if (-not $s) { return [ordered]@{ name = $Name; managed = $false } }
    [ordered]@{ name = $Name; managed = $true; alive = $s.Alive; pid = $s.Pid; mode = $s.Mode; startedAt = $s.StartedAt; log = $s.Log }
}

function Show-ManagedServiceLog {
    param([string]$Name, [int]$Lines = 60)
    $log = Get-ServiceLogPath $Name
    if (-not (Test-Path $log)) {
        Write-Log "No hay log de $Name (solo existe si se levanto en modo oculto: window = hidden, o en modo no interactivo)." -Level Warn
        return @()
    }
    Write-Log "Log de ${Name}: $log" -Level Step
    $tail = Get-ServiceLogTail $Name $Lines
    $tail | Out-Host
    $tail
}
