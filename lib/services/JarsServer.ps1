# Jar: arranque, parada, estado y logs de un .jar configurado (p.ej. akhq.jar como cliente de Kafka).

function Get-JarServiceName([string]$Name) { "jar-$Name" }

function Start-JarApp {
    param($App)
    $svc = Get-JarServiceName $App.Name
    Write-Log "Levantando '$($App.Name)'" -Level Step
    $state = Get-ManagedServiceState $svc
    if ($state -and $state.Alive) {
        Write-Log "'$($App.Name)' ya esta corriendo (PID $($state.Pid))." -Level Warn
        return Get-JarStatus $App
    }
    if ($App.Port -and (Test-TcpPort 'localhost' $App.Port)) {
        throw "El puerto $($App.Port) ya esta en uso. Revisalo con: dev-tool Port Who -Port $($App.Port)"
    }
    if (-not $App.Jar -or -not (Test-Path $App.Jar -PathType Leaf)) {
        throw "No existe el jar de '$($App.Name)': $($App.Jar). Configura 'jar' en jars.json."
    }
    $java = Get-JarJavaExe $App
    if ($script:DryRun) { Write-Log "[DRY-RUN] Se levantaria '$($App.Name)' con $($App.Jar)"; return }

    if ($App.WorkingDirectory) { New-Item -ItemType Directory -Force $App.WorkingDirectory -ErrorAction SilentlyContinue | Out-Null }
    $prevEnv = @{}
    foreach ($k in $App.Env.Keys) { $prevEnv[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, $App.Env[$k]) }
    try {
        $procArgs = @($App.Args) + @('-jar', $App.Jar) + @($App.JarArgs)
        $proc = Start-ManagedService -Name $svc -FilePath $java -ArgumentList $procArgs -WorkingDirectory $App.WorkingDirectory -WindowMode $App.Window -Title $App.Name
    }
    finally {
        foreach ($k in $prevEnv.Keys) { [Environment]::SetEnvironmentVariable($k, $prevEnv[$k]) }
    }

    if ($App.Port) {
        Wait-ManagedService -Name $svc -Process $proc -TimeoutSeconds $App.TimeoutSec -Label $App.Name -Ready { Test-TcpPort 'localhost' $App.Port }
        Write-Log "'$($App.Name)' levantado en $($App.Url)" -Level Ok
    }
    else {
        Start-Sleep -Seconds 2
        if ($proc.HasExited) {
            $tail = Get-ServiceLogTail $svc 40
            if ($tail) { $script:LastFailure = [pscustomobject]@{ Command = "$($App.Name) (proceso terminado)"; ExitCode = $proc.ExitCode; Output = $tail } }
            throw "'$($App.Name)' termino al arrancar (exit $($proc.ExitCode))."
        }
        Write-Log "'$($App.Name)' levantado (PID $($proc.Id)); no tiene -Port configurado para confirmar que responde." -Level Ok
    }
    Get-JarStatus $App
}

function Stop-JarApp {
    param($App)
    $svc = Get-JarServiceName $App.Name
    Write-Log "Deteniendo '$($App.Name)'" -Level Step
    if ($script:DryRun) { Write-Log "[DRY-RUN] Se detendria '$($App.Name)'"; return }
    [void](Stop-ManagedService $svc -Fallback {
            Write-Log "'$($App.Name)' no esta corriendo (o no lo levanto dev-tool)." -Level Warn
        })
}

function Get-JarStatus($App) {
    $svc = Get-JarServiceName $App.Name
    $state = Get-ManagedServiceState $svc
    $alive = [bool]($state -and $state.Alive)
    [ordered]@{
        name = $App.Name; jar = $App.Jar
        running = $(if ($App.Port) { Test-TcpPort 'localhost' $App.Port } else { $alive })
        port = $App.Port; url = $(if ($App.Port) { $App.Url } else { $null })
        service = (Get-ManagedServiceInfo $svc)
    }
}

function Show-JarStatus($Cfg, [string]$Name) {
    $apps = if ($Name) { , @(Get-JarApp $Cfg $Name) } else { , @($Cfg.Apps) }
    if ($apps.Count -eq 0) { Write-Log 'No hay apps configuradas en jars.json.' -Level Warn; return , @() }
    $results = foreach ($app in $apps) {
        $s = Get-JarStatus $app
        $where = if ($s.running -and $s.url) { "arriba ($($s.url))" } elseif ($s.running) { 'arriba' } else { 'abajo' }
        Write-Log "$($s.name): $where" -Level $(if ($s.running) { 'Ok' } else { 'Warn' })
        if ($s.service.managed) { Write-Log "  PID $($s.service.pid) ($($s.service.mode))$(if ($s.service.log) { ", log: $($s.service.log)" })" }
        $s
    }
    , @($results)
}
