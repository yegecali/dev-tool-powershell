# Puertos TCP en escucha: que proceso usa un puerto (Who), liberarlo (Kill) y listar todos (List).
# Usa Get-NetTCPConnection (no requiere administrador); si no esta disponible, netstat -ano.

# Procesos que nunca se matan desde aqui.
$script:ProtectedProcesses = @('System', 'Idle', 'svchost', 'wininit', 'services', 'lsass', 'csrss', 'smss', 'winlogon')

function Get-TcpListeners {
    param([int[]]$Port)
    $rows = @()
    if (Get-Command Get-NetTCPConnection -ErrorAction SilentlyContinue) {
        $params = @{ State = 'Listen'; ErrorAction = 'SilentlyContinue' }
        if ($Port) { $params.LocalPort = $Port }
        $rows = @(Get-NetTCPConnection @params | ForEach-Object {
                [pscustomobject]@{ Port = [int]$_.LocalPort; Address = [string]$_.LocalAddress; ProcessId = [int]$_.OwningProcess }
            })
    }
    else {
        $rows = @((Invoke-Native 'netstat.exe' @('-ano', '-p', 'TCP') -Silent).Output | ForEach-Object {
                if ($_ -match '^\s*TCP\s+(\S+):(\d+)\s+\S+\s+(LISTENING|ESCUCHANDO)\s+(\d+)') {
                    [pscustomobject]@{ Port = [int]$Matches[2]; Address = $Matches[1]; ProcessId = [int]$Matches[4] }
                }
            } | Where-Object { -not $Port -or $Port -contains $_.Port })
    }
    # Un mismo proceso suele escuchar en IPv4 e IPv6: una fila por puerto+proceso
    $rows | Group-Object Port, ProcessId | ForEach-Object {
        [pscustomobject]@{
            Port      = $_.Group[0].Port
            ProcessId = $_.Group[0].ProcessId
            Address   = (@($_.Group | ForEach-Object Address | Sort-Object -Unique) -join ', ')
        }
    } | Sort-Object Port, ProcessId
}

# Que es el proceso: para java distingue Kafka, ZooKeeper, H2, Spring Boot o el jar/clase principal.
function Get-ProcessLabel([string]$Name, [string]$CommandLine) {
    if (-not $CommandLine) { return '' }
    $known = [ordered]@{
        'kafka\.Kafka(\s|$)'                       = 'Kafka broker'
        'QuorumPeerMain'                           = 'ZooKeeper'
        'org\.h2\.tools\.Server'                   = 'H2 server'
        'org\.springframework\.boot\.loader'       = 'Spring Boot'
        'org\.codehaus\.plexus\.classworlds'       = 'Maven'
        'org\.gradle\.'                            = 'Gradle'
        'org\.apache\.catalina\.startup\.Bootstrap' = 'Tomcat'
        'jetbrains|idea\.'                         = 'IntelliJ'
        'redis-server|memurai'                     = 'Redis'
    }
    foreach ($k in $known.Keys) { if ($CommandLine -match $k) { return $known[$k] } }
    if ($Name -match '^javaw?$') {
        if ($CommandLine -match '-jar\s+"?([^"]+?\.jar)"?(\s|$)') { return "jar: $([IO.Path]::GetFileName($Matches[1]))" }
        $main = ([regex]::Matches($CommandLine, '(?<=\s)[a-zA-Z_][\w$]*(\.[a-zA-Z_][\w$]*)+(?=\s|$)') | Where-Object { $_.Value -cmatch '\.[A-Z]\w*$' } | Select-Object -Last 1)
        if ($main) { return "main: $($main.Value)" }
    }
    ''
}

function Get-PortProcessInfo([int]$ProcessId, [hashtable]$CimCache) {
    $proc = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
    $cim = if ($CimCache) { $CimCache[$ProcessId] } else { Get-CimInstance Win32_Process -Filter "ProcessId = $ProcessId" -ErrorAction SilentlyContinue }
    $name = if ($proc) { $proc.ProcessName } elseif ($cim) { [IO.Path]::GetFileNameWithoutExtension($cim.Name) } else { '?' }
    $cmd = if ($cim) { [string]$cim.CommandLine } else { '' }
    $path = $null; $start = $null
    if ($proc) {
        try { $path = $proc.Path } catch { }
        try { $start = $proc.StartTime } catch { }
    }
    [pscustomobject]@{
        ProcessId   = $ProcessId
        Name        = $name
        Path        = $path
        CommandLine = $cmd
        StartTime   = $start
        Label       = Get-ProcessLabel $name $cmd
        Protected   = $ProcessId -le 4 -or $script:ProtectedProcesses -contains $name
    }
}

function Format-ShortCommand([string]$CommandLine, [int]$Max = 220) {
    if (-not $CommandLine) { return '(no disponible: proceso de otro usuario o del sistema)' }
    # Los classpath de java son enormes: se resumen
    $short = $CommandLine -replace '(-cp|-classpath|--class-path)\s+("[^"]+"|\S+)', '$1 <classpath>'
    if ($short.Length -gt $Max) { $short.Substring(0, $Max) + '...' } else { $short }
}

function Show-PortOwner {
    param([int[]]$Port)
    if (-not $Port) { throw (New-UsageError 'Falta el puerto (-Port 8080, o varios: -Port 8080,9092).') }
    $result = foreach ($p in $Port) {
        $listeners = @(Get-TcpListeners -Port $p)
        if ($listeners.Count -eq 0) {
            Write-Log "Puerto $p libre." -Level Ok
            [ordered]@{ port = $p; free = $true; processes = @() }
            continue
        }
        $procs = foreach ($l in $listeners) {
            $info = Get-PortProcessInfo $l.ProcessId
            $label = if ($info.Label) { " - $($info.Label)" } else { '' }
            Write-Log "Puerto $p ocupado por $($info.Name) (PID $($info.ProcessId))$label" -Level Warn
            Write-Log "Escucha en: $($l.Address)"
            if ($info.Path) { Write-Log "Ejecutable: $($info.Path)" }
            if ($info.StartTime) { Write-Log "Iniciado:   $($info.StartTime.ToString('yyyy-MM-dd HH:mm:ss')) (hace $((Format-RelativeTime ($info.StartTime - (Get-Date))) -replace '^hace ', ''))" }
            Write-Log "Comando:    $(Format-ShortCommand $info.CommandLine)"
            if ($info.Protected) { Write-Log 'Es un proceso del sistema: no se puede liberar desde dev-tool.' -Level Warn }
            else { Write-Log "Para liberarlo: dev-tool Port Kill -Port $p" }
            [ordered]@{
                pid = $info.ProcessId; name = $info.Name; app = $info.Label; address = $l.Address; path = $info.Path
                startTime = $(if ($info.StartTime) { $info.StartTime.ToString('o') }); command = (Format-ShortCommand $info.CommandLine 500)
                protected = $info.Protected
            }
        }
        [ordered]@{ port = $p; free = $false; processes = @($procs) }
    }
    , @($result)
}

function Show-TcpListeners {
    param([string]$Filter)
    # Una sola consulta de procesos para toda la lista (por proceso seria lento)
    $cache = @{}
    Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | ForEach-Object { $cache[[int]$_.ProcessId] = $_ }
    $rows = foreach ($l in Get-TcpListeners) {
        $info = Get-PortProcessInfo $l.ProcessId $cache
        [pscustomobject]@{ Puerto = $l.Port; PID = $l.ProcessId; Proceso = $info.Name; App = $info.Label; Direccion = $l.Address }
    }
    if ($Filter) { $rows = @($rows | Where-Object { $_.Proceso -like "*$Filter*" -or $_.App -like "*$Filter*" -or "$($_.Puerto)" -eq $Filter }) }
    Write-Log "Puertos TCP en escucha$(if ($Filter) { " (filtro: $Filter)" })" -Level Step
    if (-not $rows) { Write-Log 'Ninguno.' -Level Warn; return , @() }
    $rows | Format-Table -AutoSize | Out-Host
    , @($rows | ForEach-Object { [ordered]@{ port = $_.Puerto; pid = $_.PID; name = $_.Proceso; app = $_.App; address = $_.Direccion } })
}

# Mata el/los procesos que escuchan en el puerto. Pide confirmacion salvo con -Force.
function Stop-PortOwner {
    param([int[]]$Port, [switch]$Force)
    if (-not $Port) { throw (New-UsageError 'Falta el puerto (-Port 8080).') }
    $failed = @()
    $killed = New-Object System.Collections.Generic.List[object]
    foreach ($p in $Port) {
        $pids = @(Get-TcpListeners -Port $p | ForEach-Object ProcessId | Sort-Object -Unique)
        if ($pids.Count -eq 0) { Write-Log "Puerto $p ya esta libre." -Level Ok; continue }
        foreach ($procId in $pids) {
            $info = Get-PortProcessInfo $procId
            $desc = "$($info.Name) (PID $procId)$(if ($info.Label) { " - $($info.Label)" })"
            if ($info.Protected) { $failed += "$p ($desc es del sistema)"; Write-Log "No se mata $($desc): es un proceso del sistema." -Level Error; continue }
            if ($script:DryRun) { Write-Log "[DRY-RUN] Se mataria $desc que usa el puerto $p"; continue }
            if (-not $Force -and $script:NonInteractive) {
                throw (New-UsageError "Port Kill en modo no interactivo requiere -Force para matar $desc (puerto $p).")
            }
            if (-not $Force -and -not ((Read-Host "Matar $desc que usa el puerto ${p}? (s/N)") -match '^(s|si|y|yes)$')) {
                Write-Log 'Cancelado.' -Level Warn; continue
            }
            Write-CommandStart 'Run' "Stop-Process -Id $procId -Force   # $desc"
            $sw = [Diagnostics.Stopwatch]::StartNew()
            try {
                Stop-Process -Id $procId -Force -ErrorAction Stop
                Write-CommandEnd $true $sw.Elapsed
                $killed.Add([ordered]@{ port = $p; pid = $procId; name = $info.Name; app = $info.Label })
            }
            catch {
                Write-CommandEnd $false $sw.Elapsed 'acceso denegado'
                $failed += "$p ($($desc): $($_.Exception.Message))"
                continue
            }
        }
        if ($script:DryRun) { continue }
        # Esperar a que el sistema libere el puerto
        $deadline = (Get-Date).AddSeconds(5)
        while ((Get-Date) -lt $deadline -and @(Get-TcpListeners -Port $p).Count -gt 0) { Start-Sleep -Milliseconds 300 }
        if (@(Get-TcpListeners -Port $p).Count -eq 0) { Write-Log "Puerto $p liberado." -Level Ok }
        elseif (-not ($failed -match "^$p ")) { Write-Log "El puerto $p sigue ocupado (otro proceso lo tomo o se cancelo)." -Level Warn }
    }
    if ($failed) { throw "No se pudo liberar: $($failed -join '; ')" }
    , $killed.ToArray()
}

# ---------- Registro de comandos ----------

$portParam = { New-DevToolParam Port -Type 'string[]' -Required -Help 'Puerto(s): 8080 o 8080,9092' }
Register-DevToolCommand 'Port' 'Puertos TCP: quien usa un puerto, liberarlo y listar' -Group 'Utilidades' -Menu { Show-PortMenu } -Actions @(
    New-DevToolAction 'Who' 'Proceso que escucha en cada puerto (PID, ejecutable, comando, app)' -Params @((& $portParam)) `
        -Run { param($p, $ctx) Show-PortOwner -Port (ConvertTo-PortList $p.Port) }
    New-DevToolAction 'List' 'Puertos TCP en escucha' -Params @(
        New-DevToolParam Filter -Help 'Filtra por proceso, app o puerto'
    ) -Run { param($p, $ctx) Show-TcpListeners -Filter $p.Filter }
    New-DevToolAction 'Kill' 'Mata el proceso que usa el puerto y espera a que se libere' -Effect write -Params @(
        (& $portParam)
        New-DevToolParam Force -Type switch -Help 'Sin confirmacion (obligatorio en modo no interactivo)'
    ) -Run { param($p, $ctx) Stop-PortOwner -Port (ConvertTo-PortList $p.Port) -Force:$p.Force }
)
