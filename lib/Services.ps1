# Servicios gestionados (Kafka, ZooKeeper, H2, Redis): arranque visible u oculto, estado por PID y logs.
#
# Modo oculto: el proceso corre sin ventana, su salida va a %LOCALAPPDATA%\dev-tool\services\<nombre>.log
# y su PID queda en <nombre>.json. Stop mata exactamente ese arbol de procesos. Si el arranque falla, el error
# incluye el final del log (el agente ve el motivo sin abrir ventanas).
# Modo visible: ventana propia, como siempre. Tambien registra el PID.
# El modo sale de la config del servicio ("window": "auto" | "hidden" | "visible"); auto = oculto en modo no interactivo.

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

function Format-CmdArgument([string]$Value) {
    if ($Value -match '^".*"$') { return $Value }
    if ($Value -match '[\s&|<>^()]' -or $Value -eq '') { return "`"$Value`"" }
    $Value
}

<#
  Arranca un servicio. -Batch: el ejecutable es un .bat/.cmd (necesita cmd.exe).
  Devuelve el proceso (en modo oculto es el cmd.exe que redirige la salida; Stop mata el arbol completo).
#>
function Start-ManagedService {
    param(
        [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$FilePath, [string[]]$ArgumentList = @(),
        [string]$WorkingDirectory, [string]$WindowMode = 'auto', [string]$Title, [switch]$Batch
    )
    $mode = Resolve-ServiceWindowMode $WindowMode
    $display = Format-CommandLine $FilePath $ArgumentList
    if (-not $Title) { $Title = $Name }

    if ($mode -eq 'hidden') {
        $log = Get-ServiceLogPath $Name
        Set-Content -Path $log -Value "===== $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $display" -Encoding UTF8
        $inner = (@(Format-CmdArgument $FilePath) + @($ArgumentList | ForEach-Object { Format-CmdArgument "$_" })) -join ' '
        $cmdLine = "/c `"$inner >> `"$log`" 2>&1`""
        Write-CommandStart 'Launch' "[$Title, oculto] $display  >>  $log"
        $params = @{ FilePath = 'cmd.exe'; ArgumentList = $cmdLine; WindowStyle = 'Hidden'; PassThru = $true }
        if ($WorkingDirectory) { $params.WorkingDirectory = $WorkingDirectory }
        $proc = Start-Process @params
    }
    elseif ($Batch) {
        $quoted = (@(Format-CmdArgument $FilePath) + @($ArgumentList | ForEach-Object { Format-CmdArgument "$_" })) -join ' '
        Write-CommandStart 'Launch' "[$Title] $display"
        $params = @{ FilePath = 'cmd.exe'; ArgumentList = "/k title $Title && $quoted"; PassThru = $true }
        if ($WorkingDirectory) { $params.WorkingDirectory = $WorkingDirectory }
        $proc = Start-Process @params
    }
    else {
        $quotedArgs = @($ArgumentList | ForEach-Object { Format-CmdArgument "$_" })
        Write-CommandStart 'Launch' "[$Title] $display"
        $params = @{ FilePath = $FilePath; PassThru = $true }
        if ($quotedArgs.Count) { $params.ArgumentList = $quotedArgs }
        if ($WorkingDirectory) { $params.WorkingDirectory = $WorkingDirectory }
        $proc = Start-Process @params
    }
    Save-ManagedServiceState $Name $proc $mode $display
    Add-LogLine "        -> PID $($proc.Id) ($mode)"
    if (-not $script:Quiet) {
        $where = if ($mode -eq 'hidden') { "sin ventana, log: $(Get-ServiceLogPath $Name)" } else { 'ventana nueva' }
        Write-Host "      $(Get-Icon 'Ok') PID $($proc.Id) ($where)" -ForegroundColor DarkGreen
    }
    $proc
}

<#
  Espera a que -Ready devuelva $true. Falla antes si el proceso termina (p.ej. error de config),
  adjuntando el final del log al error para que el agente vea el motivo.
#>
function Wait-ManagedService {
    param([string]$Name, $Process, [scriptblock]$Ready, [int]$TimeoutSeconds, [string]$Label)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        if (& $Ready) { return }
        if ($Process -and $Process.HasExited) {
            $tail = Get-ServiceLogTail $Name 40
            $script:LastFailure = [pscustomobject]@{ Command = "$Label (proceso terminado)"; ExitCode = $Process.ExitCode; Output = $tail }
            $where = if ($tail) { " Ultimas lineas en el log: $(Get-ServiceLogPath $Name)" } else { ' Revisa su ventana.' }
            throw "$Label termino al arrancar (exit $($Process.ExitCode)).$where"
        }
        Start-Sleep -Milliseconds 500
    }
    $tail = Get-ServiceLogTail $Name 40
    if ($tail) { $script:LastFailure = [pscustomobject]@{ Command = "$Label (sin respuesta)"; ExitCode = -1; Output = $tail } }
    throw "$Label no respondio en ${TimeoutSeconds}s.$(if ($tail) { " Log: $(Get-ServiceLogPath $Name)" } else { ' Revisa su ventana.' })"
}

# Detiene por PID registrado (arbol completo). Si no hay estado, ejecuta -Fallback (busqueda por linea de comandos).
function Stop-ManagedService {
    param([string]$Name, [scriptblock]$Fallback)
    $state = Get-ManagedServiceState $Name
    if ($state -and $state.Alive) {
        if ($script:DryRun) { Write-Log "[DRY-RUN] Se detendria $Name (PID $($state.Pid))"; return $true }
        $res = Invoke-Native 'taskkill.exe' @('/PID', "$($state.Pid)", '/T', '/F') -AllowFailure
        Remove-ManagedServiceState $Name
        if ($res.ExitCode -eq 0) { Write-Log "$Name detenido (PID $($state.Pid))." -Level Ok; return $true }
        Write-Log "taskkill no pudo detener $Name (PID $($state.Pid)); se intenta por linea de comandos." -Level Warn
    }
    elseif ($state) { Remove-ManagedServiceState $Name }
    if ($Fallback) { & $Fallback; return $true }
    $false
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
