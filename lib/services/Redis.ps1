# Servidor Redis local (redis-server.exe / Memurai) y comando Redis.

function Get-RedisConfig {
    param([Parameter(Mandatory)][string]$Path)
    $json = Read-JsonFile $Path
    $configDir = Split-Path (Resolve-Path $Path).Path -Parent
    $home_ = Resolve-ConfigPath (Get-ConfigValue $json 'home') $configDir
    if (-not $home_) { throw "redis.json: falta 'home' (carpeta del binario de Redis)." }
    $configFile = Get-ConfigValue $json 'configFile'

    [pscustomobject]@{
        Home       = $home_
        ServerExe  = Resolve-ConfigPath (Get-ConfigValue $json 'serverExe' 'redis-server.exe') $home_
        CliExe     = Resolve-ConfigPath (Get-ConfigValue $json 'cliExe' 'redis-cli.exe') $home_
        ConfigFile = $(if ($configFile) { Resolve-ConfigPath $configFile $home_ })
        Host       = Get-ConfigValue $json 'host' '127.0.0.1'
        Port       = [int](Get-ConfigValue $json 'port' 6379)
        Password   = [Environment]::ExpandEnvironmentVariables((Get-ConfigValue $json 'password' ''))
        TimeoutSec = [int](Get-ConfigValue $json 'startupTimeoutSeconds' 10)
        Window     = Get-ConfigValue $json 'window' 'auto'
    }
}

function Assert-RedisFile([string]$Path, [string]$What) {
    if (-not (Test-Path $Path)) { throw "No se encontro $What en $Path. Revisa 'home' en redis.json." }
}

# Los builds de Redis para Windows compilados con Cygwin (traen cygwin1.dll) no entienden "C:\...":
# la ruta va como /cygdrive/c/...
function ConvertTo-RedisPath($Cfg, [string]$Path) {
    if (-not (Test-Path (Join-Path $Cfg.Home 'cygwin1.dll'))) { return $Path }
    if ($Path -notmatch '^([A-Za-z]):\\(.*)$') { return $Path }
    "/cygdrive/$($Matches[1].ToLowerInvariant())/$($Matches[2].Replace('\', '/'))"
}

function Get-RedisCliArgs($Cfg) {
    $cliArgs = @('-h', $Cfg.Host, '-p', [string]$Cfg.Port)
    if ($Cfg.Password) { $cliArgs += @('-a', $Cfg.Password, '--no-auth-warning') }
    $cliArgs
}

function Start-RedisServer {
    param($Cfg)
    Write-Log "Levantando Redis en $($Cfg.Host):$($Cfg.Port)" -Level Step
    Assert-RedisFile $Cfg.ServerExe 'redis-server'
    if (Test-TcpPort $Cfg.Host $Cfg.Port) { Write-Log "Ya hay algo escuchando en el puerto $($Cfg.Port)." -Level Warn; return Get-RedisStatus $Cfg }

    $serverArgs = @()
    if ($Cfg.ConfigFile) {
        if (Test-Path $Cfg.ConfigFile) { $serverArgs += ConvertTo-RedisPath $Cfg $Cfg.ConfigFile }
        else { Write-Log "No existe $($Cfg.ConfigFile), se levanta sin archivo de config." -Level Warn }
    }
    $serverArgs += @('--port', [string]$Cfg.Port)
    if ($Cfg.Password) { $serverArgs += @('--requirepass', $Cfg.Password) }
    if ($script:DryRun) { Write-Log "[DRY-RUN] Se levantaria $(Format-CommandLine $Cfg.ServerExe $serverArgs)"; return }

    $proc = Start-ManagedService -Name 'redis' -FilePath $Cfg.ServerExe -ArgumentList $serverArgs -WorkingDirectory $Cfg.Home -WindowMode $Cfg.Window -Title 'Redis'
    Wait-ManagedService -Name 'redis' -Process $proc -TimeoutSeconds $Cfg.TimeoutSec -Label 'Redis' -Ready { Test-TcpPort $Cfg.Host $Cfg.Port }
    Write-Log "Redis levantado ($($Cfg.Host):$($Cfg.Port))." -Level Ok
    Get-RedisStatus $Cfg
}

function Stop-RedisServer {
    param($Cfg)
    Write-Log 'Deteniendo Redis' -Level Step
    if (-not (Test-TcpPort $Cfg.Host $Cfg.Port)) {
        Write-Log 'Redis no esta corriendo.' -Level Warn
        Remove-ManagedServiceState 'redis'
        return
    }
    if ($script:DryRun) { Write-Log '[DRY-RUN] Se enviaria SHUTDOWN a Redis'; return }
    # SHUTDOWN guarda los datos si hay persistencia; si no hay redis-cli se mata el proceso registrado
    if (Test-Path $Cfg.CliExe) { [void](Invoke-Native $Cfg.CliExe ((Get-RedisCliArgs $Cfg) + 'shutdown') -AllowFailure) }
    if (Test-TcpPort $Cfg.Host $Cfg.Port) { [void](Stop-ManagedService 'redis') }
    else { Remove-ManagedServiceState 'redis' }
    if (Test-TcpPort $Cfg.Host $Cfg.Port) { throw 'Redis sigue respondiendo despues de SHUTDOWN.' }
    Write-Log 'Redis detenido.' -Level Ok
}

function Get-RedisStatus($Cfg) {
    $up = Test-TcpPort $Cfg.Host $Cfg.Port
    $ping = $null
    if ($up -and (Test-Path $Cfg.CliExe)) { $ping = ((Invoke-Native $Cfg.CliExe ((Get-RedisCliArgs $Cfg) + 'ping') -AllowFailure -Silent).Output -join ' ').Trim() }
    [ordered]@{
        running = $up; host = $Cfg.Host; port = $Cfg.Port; ping = $ping
        binary = $Cfg.ServerExe; binaryExists = (Test-Path $Cfg.ServerExe); service = (Get-ManagedServiceInfo 'redis')
    }
}

function Show-RedisStatus {
    param($Cfg)
    Write-Log "Estado de Redis ($($Cfg.Host):$($Cfg.Port))" -Level Step
    $s = Get-RedisStatus $Cfg
    Write-Log "Binario: $($Cfg.ServerExe) $(if ($s.binaryExists) { '(ok)' } else { '(NO EXISTE)' })"
    if (-not $s.running) { Write-Log 'Redis no esta corriendo.' -Level Warn }
    elseif ($s.ping) { Write-Log "PING -> $($s.ping)" -Level Ok }
    else { Write-Log 'Puerto abierto (redis-cli no encontrado para hacer PING).' -Level Ok }
    if ($s.service.managed) { Write-Log "Proceso registrado: PID $($s.service.pid) ($($s.service.mode))$(if ($s.service.log) { ", log: $($s.service.log)" })" }
    $s
}

function Open-RedisCli {
    param($Cfg)
    Assert-Interactive 'redis-cli' 'Para verificar Redis usa la accion Status.'
    Assert-RedisFile $Cfg.CliExe 'redis-cli'
    [void](Start-Detached $Cfg.CliExe (Get-RedisCliArgs $Cfg) $Cfg.Home "redis-cli")
    Write-Log 'redis-cli abierto en una ventana nueva.' -Level Ok
}

Register-DevToolCommand 'Redis' 'Servidor Redis local (redis-server / Memurai)' -Group 'Servicios' -Menu { Show-RedisMenu $ctx } -Actions @(
    New-DevToolAction 'Start' 'Levanta redis-server (oculto o en ventana segun "window") y espera a que responda' -Effect window `
        -Run { param($p, $ctx) Start-RedisServer (Get-RedisConfig $ctx.RedisConfigPath) }
    New-DevToolAction 'Stop' 'Detiene Redis (SHUTDOWN, o el proceso registrado)' -Effect write `
        -Run { param($p, $ctx) Stop-RedisServer (Get-RedisConfig $ctx.RedisConfigPath) }
    New-DevToolAction 'Status' 'Estado: puerto, PING y proceso registrado' `
        -Run { param($p, $ctx) Show-RedisStatus (Get-RedisConfig $ctx.RedisConfigPath) }
    New-DevToolAction 'Logs' 'Ultimas lineas del log (solo si se levanto en modo oculto)' -Params @(
        New-DevToolParam Lines -Type int -Default 60 -Help 'Cantidad de lineas'
    ) -Run { param($p, $ctx) Show-ManagedServiceLog 'redis' $p.Lines }
    New-DevToolAction 'Cli' 'Abre redis-cli (interactivo)' -Effect interactive `
        -Run { param($p, $ctx) Open-RedisCli (Get-RedisConfig $ctx.RedisConfigPath) }
)
