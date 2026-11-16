# H2: servidor TCP + consola web (arranque, parada, estado) y shell interactivo.

function Start-H2Server {
    param($Cfg)
    Write-Log "Levantando H2 (tcp $($Cfg.TcpPort), web $($Cfg.WebPort))" -Level Step
    if (Test-H2Server $Cfg) { Write-Log "H2 ya esta corriendo en el puerto $($Cfg.TcpPort)." -Level Warn; return Get-H2Status $Cfg }
    if (Test-TcpPort 'localhost' $Cfg.WebPort) { throw "El puerto web $($Cfg.WebPort) ya esta en uso. Cambia webPort en h2.json." }
    $java = Get-H2JavaExe $Cfg
    $jar = Find-H2Jar $Cfg
    if ($script:DryRun) { Write-Log "[DRY-RUN] Se levantaria H2 con $jar"; return }

    New-Item -ItemType Directory -Force $Cfg.BaseDir | Out-Null
    Write-H2ConsoleSettings $Cfg
    $serverArgs = @('-cp', $jar, 'org.h2.tools.Server',
        '-tcp', '-tcpPort', $Cfg.TcpPort, '-tcpPassword', $Cfg.TcpPassword,
        '-web', '-webPort', $Cfg.WebPort,
        '-baseDir', $Cfg.BaseDir, '-properties', $Cfg.BaseDir)
    if ($Cfg.AllowOthers) { $serverArgs += @('-tcpAllowOthers', '-webAllowOthers') }
    if ($Cfg.IfNotExists) { $serverArgs += '-ifNotExists' }

    $proc = Start-ManagedService -Name 'h2' -FilePath $java -ArgumentList $serverArgs -WorkingDirectory $Cfg.BaseDir -WindowMode $Cfg.Window -Title 'H2'
    Wait-ManagedService -Name 'h2' -Process $proc -TimeoutSeconds $Cfg.TimeoutSec -Label 'H2' -Ready { Test-H2Server $Cfg }
    Write-Log "H2 levantado. Datos en $($Cfg.BaseDir)" -Level Ok
    foreach ($db in $Cfg.Databases) { Write-Log ("{0,-12} {1}  (user {2})" -f $db.Name, (Get-H2Url $Cfg $db -Tcp), $db.User) }
    Write-Log "Consola web: http://localhost:$($Cfg.WebPort)"
    Get-H2Status $Cfg
}

function Stop-H2Server {
    param($Cfg)
    Write-Log 'Deteniendo H2' -Level Step
    if ($script:DryRun) { Write-Log '[DRY-RUN] Se detendria H2'; return }
    if (Test-H2Server $Cfg) {
        # Cierra las bases de forma ordenada; la consola web sigue viva en el mismo proceso
        try { [void](Invoke-H2Tool $Cfg 'org.h2.tools.Server' @('-tcpShutdown', "tcp://localhost:$($Cfg.TcpPort)", '-tcpPassword', $Cfg.TcpPassword)) }
        catch { Write-Log "tcpShutdown: $($_.Exception.Message)" -Level Warn }
    }
    [void](Stop-ManagedService 'h2' -Fallback {
            $procs = @(Get-CimInstance Win32_Process -Filter "Name = 'java.exe' OR Name = 'javaw.exe'" |
                Where-Object { $_.CommandLine -match 'org\.h2\.tools\.Server' -and $_.CommandLine -match "-tcpPort\s+`"?$($Cfg.TcpPort)\b" })
            foreach ($proc in $procs) { Stop-Process -Id $proc.ProcessId -Force; Write-Log "Proceso H2 detenido (PID $($proc.ProcessId))." -Level Ok }
            if ($procs.Count -eq 0 -and -not (Test-H2Server $Cfg)) { Write-Log 'H2 no esta corriendo.' -Level Warn }
        })
}

function Get-H2Status($Cfg) {
    $jar = try { Find-H2Jar $Cfg } catch { $null }
    $java = try { Get-H2JavaExe $Cfg } catch { $null }
    [ordered]@{
        running = (Test-H2Server $Cfg); tcpPort = $Cfg.TcpPort; webRunning = (Test-TcpPort 'localhost' $Cfg.WebPort)
        consoleUrl = "http://localhost:$($Cfg.WebPort)"; jar = $jar; java = $java; baseDir = $Cfg.BaseDir
        databases = @($Cfg.Databases | ForEach-Object {
                $file = Join-Path $Cfg.BaseDir "$($_.Name).mv.db"
                [ordered]@{
                    name = $_.Name; default = ($_.Name -eq $Cfg.Default); url = (Get-H2Url $Cfg $_ -Tcp); user = $_.User
                    exists = (Test-Path $file); sizeBytes = $(if (Test-Path $file) { (Get-Item $file).Length } else { 0 })
                }
            })
        service = (Get-ManagedServiceInfo 'h2')
    }
}

function Show-H2Status {
    param($Cfg)
    Write-Log 'Estado de H2' -Level Step
    $s = Get-H2Status $Cfg
    if ($s.jar) { Write-Log "Jar: $($s.jar)" -Level Ok } else { Write-Log "No se encontro el jar de H2 (dev-tool H2 Download)." -Level Warn }
    Write-Log "Java: $(if ($s.java) { $s.java } else { '(no encontrado)' })"
    Write-Log "Servidor TCP :$($Cfg.TcpPort) -> $(if ($s.running) { 'arriba' } else { 'abajo' })" -Level $(if ($s.running) { 'Ok' } else { 'Warn' })
    Write-Log "Consola web  :$($Cfg.WebPort) -> $(if ($s.webRunning) { "arriba ($($s.consoleUrl))" } else { 'abajo' })" -Level $(if ($s.webRunning) { 'Ok' } else { 'Warn' })
    if ($s.service.managed) { Write-Log "Proceso registrado: PID $($s.service.pid) ($($s.service.mode))$(if ($s.service.log) { ", log: $($s.service.log)" })" }
    Write-Log "Bases en $($Cfg.BaseDir)" -Level Step
    foreach ($db in $s.databases) {
        $size = if ($db.exists) { '{0:N1} MB' -f ($db.sizeBytes / 1MB) } else { '(aun no creada)' }
        Write-Log ("{0,-12} {1,-16} {2}{3}" -f $db.name, $size, $db.url, $(if ($db.default) { ' (default)' } else { '' }))
    }
    $s
}

function Open-H2Console {
    param($Cfg)
    if (-not (Test-TcpPort 'localhost' $Cfg.WebPort)) { throw 'La consola web no esta levantada. Usa la accion Start.' }
    Write-CommandStart 'Launch' "navegador http://localhost:$($Cfg.WebPort)"
    Start-Process "http://localhost:$($Cfg.WebPort)"
    Write-Log "Consola abierta en el navegador. Elige la conexion guardada 'H2 <base>' en el desplegable." -Level Ok
}

function Open-H2Shell {
    param($Cfg, [string]$Database)
    Assert-Interactive 'El shell SQL de H2' 'Usa la accion Query -Sql "..." o RunScript -ScriptFile <archivo>.'
    $db = Get-H2Database $Cfg $Database
    $shellArgs = @('-cp', (Find-H2Jar $Cfg), 'org.h2.tools.Shell') + (Get-H2ConnectionArgs $Cfg $db -CommandLine)
    [void](Start-Detached (Get-H2JavaExe $Cfg) $shellArgs $Cfg.BaseDir "H2 Shell")
    Write-Log "Shell SQL de '$($db.Name)' abierto en otra ventana (escribe 'exit' para salir)." -Level Ok
}
