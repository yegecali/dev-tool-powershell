# Arranque y parada de servicios (Kafka, ZooKeeper, H2, Redis): oculto con log o en ventana,
# espera a que respondan y adjunta el final del log si fallan.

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
