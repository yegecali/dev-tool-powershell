# Puertos TCP en escucha y proceso que los usa (identifica Kafka, H2, Spring Boot...).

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
