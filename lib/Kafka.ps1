# Gestion de Apache Kafka local (scripts de bin\windows): broker, topicos, producer y consumer.
# Soporta modo KRaft (Kafka 3.x/4.x, sin ZooKeeper) y modo ZooKeeper (Kafka <= 3.x).

function Get-KafkaConfig {
    param([Parameter(Mandatory)][string]$Path, [string]$FallbackJavaHome, $JavaVersions)
    $json = Read-JsonFile $Path
    $configDir = Split-Path (Resolve-Path $Path).Path -Parent
    $home_ = Resolve-ConfigPath (Get-ConfigValue $json 'home') $configDir
    if (-not $home_) { throw "kafka.json: falta 'home' (carpeta raiz de Kafka)." }

    $mode = (Get-ConfigValue $json 'mode' 'kraft').ToLowerInvariant()
    if ($mode -notin @('kraft', 'zookeeper')) { throw "kafka.json: 'mode' debe ser 'kraft' o 'zookeeper'." }

    $serverConfig = Resolve-ConfigPath (Get-ConfigValue $json 'serverConfig') $home_
    if (-not $serverConfig) {
        # Kafka 3.x KRaft trae config\kraft\server.properties; Kafka 4.x solo config\server.properties
        $kraft3 = Join-Path $home_ 'config\kraft\server.properties'
        $serverConfig = if ($mode -eq 'kraft' -and (Test-Path $kraft3)) { $kraft3 } else { Join-Path $home_ 'config\server.properties' }
    }

    $bootstrap = Get-ConfigValue $json 'bootstrapServer' 'localhost:9092'
    $first = $bootstrap.Split(',')[0].Trim()
    $javaHome = Resolve-ToolJavaHome $json $configDir $FallbackJavaHome $JavaVersions "kafka.json"

    [pscustomobject]@{
        Home              = $home_
        BinDir            = Join-Path $home_ 'bin\windows'
        Mode              = $mode
        ServerConfig      = $serverConfig
        ZookeeperConfig   = Resolve-ConfigPath (Get-ConfigValue $json 'zookeeperConfig' 'config\zookeeper.properties') $home_
        ZookeeperPort     = [int](Get-ConfigValue $json 'zookeeperPort' 2181)
        Bootstrap         = $bootstrap
        BrokerHost        = $first.Substring(0, $first.LastIndexOf(':'))
        BrokerPort        = [int]$first.Substring($first.LastIndexOf(':') + 1)
        JavaHome          = $javaHome
        TimeoutSec        = [int](Get-ConfigValue $json 'startupTimeoutSeconds' 60)
        Partitions        = [int](Get-ConfigValue $json 'defaultPartitions' 1)
        ReplicationFactor = [int](Get-ConfigValue $json 'defaultReplicationFactor' 1)
        Topics            = @(Get-ConfigValue $json 'topics' @())
        Window            = Get-ConfigValue $json 'window' 'auto'
    }
}

function Get-KafkaScript {
    param($Cfg, [string]$Name)
    $path = Join-Path $Cfg.BinDir "$Name.bat"
    if (-not (Test-Path $path)) { throw "No se encontro $path. Revisa 'home' en kafka.json." }
    $path
}

# Ejecuta un bloque con JAVA_HOME/PATH apuntando al JDK configurado y lo restaura al terminar.
function Invoke-WithKafkaJava {
    param($Cfg, [scriptblock]$Script)
    $prevJava, $prevPath = $env:JAVA_HOME, $env:Path
    try {
        if ($Cfg.JavaHome) {
            if (-not (Test-Path (Join-Path $Cfg.JavaHome 'bin\java.exe'))) { throw "JDK invalido para Kafka: $($Cfg.JavaHome)" }
            $env:JAVA_HOME = $Cfg.JavaHome
            $env:Path = "$($Cfg.JavaHome)\bin;$env:Path"
        }
        elseif (-not (Get-Command java -ErrorAction SilentlyContinue)) {
            throw 'Kafka necesita Java: define java.versions en settings.json o javaVersion/javaHome en kafka.json.'
        }
        & $Script
    }
    finally {
        $env:JAVA_HOME, $env:Path = $prevJava, $prevPath
    }
}

function Invoke-KafkaTool {
    param($Cfg, [string]$Name, [string[]]$Arguments)
    $bat = Get-KafkaScript $Cfg $Name
    Invoke-WithKafkaJava $Cfg { Invoke-Native -FilePath $bat -ArgumentList $Arguments }
}

function Assert-KafkaRunning {
    param($Cfg)
    if (-not (Test-TcpPort $Cfg.BrokerHost $Cfg.BrokerPort)) {
        throw "Kafka no responde en $($Cfg.Bootstrap). Levantalo primero (accion Start)."
    }
}

# Quita lineas de log/warnings que los scripts de Kafka mezclan con la salida.
function Select-KafkaOutput([string[]]$Lines) {
    @($Lines | Where-Object { $_.Trim() -and $_ -notmatch '^\s*(\[\d{4}-|WARN|SLF4J|log4j|Picked up)' })
}

function Get-PropertiesValue {
    param([string]$File, [string]$Key)
    foreach ($line in Get-Content $File) {
        if ($line -match "^\s*$([regex]::Escape($Key))\s*[=:]\s*(.*)$") { return $Matches[1].Trim() -replace '\\\\', '\' }
    }
    $null
}

# En KRaft el directorio de logs debe formatearse una vez con un cluster id.
function Initialize-KafkaStorage {
    param($Cfg)
    $logDirs = Get-PropertiesValue $Cfg.ServerConfig 'log.dirs'
    if (-not $logDirs) { $logDirs = Get-PropertiesValue $Cfg.ServerConfig 'log.dir' }
    if (-not $logDirs) { $logDirs = '/tmp/kafka-logs' }
    $dir = $logDirs.Split(',')[0].Trim()
    # Java resuelve "/tmp/..." contra la unidad actual (WorkingDirectory = home de Kafka)
    if ($dir.StartsWith('/')) { $dir = [IO.Path]::GetPathRoot($Cfg.Home).TrimEnd('\') + $dir.Replace('/', '\') }
    elseif (-not [IO.Path]::IsPathRooted($dir)) { $dir = Join-Path $Cfg.Home $dir }

    if (Test-Path (Join-Path $dir 'meta.properties')) { return }

    Write-Log "Formateando storage KRaft en $dir"
    $uuid = Select-KafkaOutput (Invoke-KafkaTool $Cfg 'kafka-storage' @('random-uuid')).Output | Select-Object -Last 1
    if (-not $uuid) { throw 'No se pudo generar el cluster id con kafka-storage random-uuid.' }

    $formatArgs = @('format', '-t', $uuid.Trim(), '-c', $Cfg.ServerConfig, '--ignore-formatted')
    # Configs sin controller.quorum.voters (Kafka 3.9+/4.x) usan quorum dinamico -> --standalone
    if (-not (Get-PropertiesValue $Cfg.ServerConfig 'controller.quorum.voters')) { $formatArgs += '--standalone' }
    $res = Invoke-KafkaTool $Cfg 'kafka-storage' $formatArgs
    if ($res.ExitCode -ne 0) { throw "kafka-storage format fallo: $($res.Output -join ' ')" }
    Write-Log "Storage formateado (cluster id $uuid)." -Level Ok
}

function Start-KafkaServer {
    param($Cfg)
    Write-Log "Levantando Kafka ($($Cfg.Mode)) en $($Cfg.Bootstrap)" -Level Step
    if ($Cfg.Home -match '\s') { Write-Log 'La ruta de Kafka tiene espacios; los .bat de Kafka suelen fallar. Usa algo como C:\kafka.' -Level Warn }
    if (-not (Test-Path $Cfg.ServerConfig)) { throw "No existe el server.properties: $($Cfg.ServerConfig)" }
    if (Test-TcpPort $Cfg.BrokerHost $Cfg.BrokerPort) { Write-Log "Kafka ya esta escuchando en $($Cfg.Bootstrap)." -Level Warn; return Get-KafkaStatus $Cfg }
    if ($script:DryRun) { Write-Log "[DRY-RUN] Se levantaria Kafka con $($Cfg.ServerConfig)"; return }

    Invoke-WithKafkaJava $Cfg {
        if ($Cfg.Mode -eq 'zookeeper') {
            if (Test-TcpPort 'localhost' $Cfg.ZookeeperPort) {
                Write-Log "ZooKeeper ya esta corriendo en el puerto $($Cfg.ZookeeperPort)." -Level Ok
            }
            else {
                $zk = Start-ManagedService -Name 'kafka-zookeeper' -FilePath (Get-KafkaScript $Cfg 'zookeeper-server-start') -ArgumentList @($Cfg.ZookeeperConfig) `
                    -WorkingDirectory $Cfg.Home -WindowMode $Cfg.Window -Title 'ZooKeeper' -Batch
                Wait-ManagedService -Name 'kafka-zookeeper' -Process $zk -TimeoutSeconds $Cfg.TimeoutSec -Label 'ZooKeeper' -Ready { Test-TcpPort 'localhost' $Cfg.ZookeeperPort }
                Write-Log 'ZooKeeper levantado.' -Level Ok
            }
        }
        else {
            Initialize-KafkaStorage $Cfg
        }
        $broker = Start-ManagedService -Name 'kafka' -FilePath (Get-KafkaScript $Cfg 'kafka-server-start') -ArgumentList @($Cfg.ServerConfig) `
            -WorkingDirectory $Cfg.Home -WindowMode $Cfg.Window -Title 'Kafka' -Batch
        Wait-ManagedService -Name 'kafka' -Process $broker -TimeoutSeconds $Cfg.TimeoutSec -Label 'Kafka' -Ready { Test-TcpPort $Cfg.BrokerHost $Cfg.BrokerPort }
    }
    Write-Log "Kafka levantado ($($Cfg.Bootstrap))." -Level Ok
    Get-KafkaStatus $Cfg
}

# Detiene por PID registrado; si no hay, busca el proceso java (kafka-server-stop.bat depende de wmic,
# que ya no viene en Windows 11).
function Stop-KafkaServer {
    param($Cfg)
    Write-Log 'Deteniendo Kafka' -Level Step
    $targets = @(@{ Service = 'kafka'; Name = 'Kafka'; Class = 'kafka.Kafka' })
    if ($Cfg.Mode -eq 'zookeeper') { $targets += @{ Service = 'kafka-zookeeper'; Name = 'ZooKeeper'; Class = 'QuorumPeerMain' } }

    foreach ($t in $targets) {
        [void](Stop-ManagedService $t.Service -Fallback {
                $procs = @(Get-CimInstance Win32_Process -Filter "Name = 'java.exe'" |
                    Where-Object { $_.CommandLine -match "\s$([regex]::Escape($t.Class))(\s|$)" })
                if ($procs.Count -eq 0) { Write-Log "$($t.Name) no esta corriendo." -Level Warn; return }
                foreach ($proc in $procs) {
                    if ($script:DryRun) { Write-Log "[DRY-RUN] Se detendria $($t.Name) (PID $($proc.ProcessId))"; continue }
                    Stop-Process -Id $proc.ProcessId -Force
                    Write-Log "$($t.Name) detenido (PID $($proc.ProcessId))." -Level Ok
                }
            })
    }
}

function Get-KafkaStatus($Cfg) {
    $zk = if ($Cfg.Mode -eq 'zookeeper') { Test-TcpPort 'localhost' $Cfg.ZookeeperPort } else { $null }
    [ordered]@{
        running = (Test-TcpPort $Cfg.BrokerHost $Cfg.BrokerPort); bootstrap = $Cfg.Bootstrap; mode = $Cfg.Mode
        zookeeperRunning = $zk; home = $Cfg.Home; homeExists = (Test-Path $Cfg.BinDir); serverConfig = $Cfg.ServerConfig
        javaHome = $Cfg.JavaHome; service = (Get-ManagedServiceInfo 'kafka')
    }
}

function Show-KafkaStatus {
    param($Cfg)
    Write-Log "Estado de Kafka ($($Cfg.Mode))" -Level Step
    $s = Get-KafkaStatus $Cfg
    Write-Log "Home: $($Cfg.Home) $(if ($s.homeExists) { '(ok)' } else { '(NO EXISTE bin\windows)' })"
    Write-Log "Config: $($Cfg.ServerConfig)"
    if ($Cfg.Mode -eq 'zookeeper') {
        Write-Log "ZooKeeper :$($Cfg.ZookeeperPort) -> $(if ($s.zookeeperRunning) { 'arriba' } else { 'abajo' })" -Level $(if ($s.zookeeperRunning) { 'Ok' } else { 'Warn' })
    }
    Write-Log "Broker $($Cfg.Bootstrap) -> $(if ($s.running) { 'arriba' } else { 'abajo' })" -Level $(if ($s.running) { 'Ok' } else { 'Warn' })
    if ($s.service.managed) { Write-Log "Proceso registrado: PID $($s.service.pid) ($($s.service.mode))$(if ($s.service.log) { ", log: $($s.service.log)" })" }
    $s
}

function Get-KafkaTopics {
    param($Cfg)
    Assert-KafkaRunning $Cfg
    $res = Invoke-KafkaTool $Cfg 'kafka-topics' @('--bootstrap-server', $Cfg.Bootstrap, '--list')
    if ($res.ExitCode -ne 0) { throw "No se pudo listar topicos: $($res.Output -join ' ')" }
    Select-KafkaOutput $res.Output | Where-Object { $_ -notmatch '^__' }
}

function Show-KafkaTopics {
    param($Cfg)
    Write-Log "Topicos en $($Cfg.Bootstrap)" -Level Step
    $topics = @(Get-KafkaTopics $Cfg)
    if ($topics.Count -eq 0) { Write-Log 'No hay topicos.' -Level Warn }
    $topics | ForEach-Object { Write-Log $_ }
    , $topics
}

function New-KafkaTopic {
    param($Cfg, [string]$Topic, [int]$Partitions, [int]$ReplicationFactor)
    if (-not $Topic) { throw 'Falta el nombre del topico (-Topic).' }
    if ($Partitions -le 0) { $Partitions = $Cfg.Partitions }
    if ($ReplicationFactor -le 0) { $ReplicationFactor = $Cfg.ReplicationFactor }
    Assert-KafkaRunning $Cfg
    if ($script:DryRun) { Write-Log "[DRY-RUN] Se crearia '$Topic' ($Partitions particiones, RF $ReplicationFactor)"; return }

    $res = Invoke-KafkaTool $Cfg 'kafka-topics' @('--bootstrap-server', $Cfg.Bootstrap, '--create', '--if-not-exists',
        '--topic', $Topic, '--partitions', [string]$Partitions, '--replication-factor', [string]$ReplicationFactor)
    if ($res.ExitCode -ne 0) { throw "No se pudo crear '$Topic': $((Select-KafkaOutput $res.Output) -join ' ')" }
    Write-Log "Topico '$Topic' listo ($Partitions particiones, RF $ReplicationFactor)." -Level Ok
    [ordered]@{ topic = $Topic; partitions = $Partitions; replicationFactor = $ReplicationFactor }
}

function New-KafkaTopicsFromConfig {
    param($Cfg)
    Write-Log 'Creando topicos definidos en kafka.json' -Level Step
    if ($Cfg.Topics.Count -eq 0) { Write-Log "kafka.json no tiene 'topics'." -Level Warn; return }
    $created = foreach ($t in $Cfg.Topics) {
        $name = if ($t -is [string]) { $t } else { Get-ConfigValue $t 'name' }
        New-KafkaTopic $Cfg $name ([int](Get-ConfigValue $t 'partitions' 0)) ([int](Get-ConfigValue $t 'replicationFactor' 0))
    }
    , @($created)
}

function Show-KafkaTopic {
    param($Cfg, [string]$Topic)
    if (-not $Topic) { throw 'Falta el nombre del topico (-Topic).' }
    Assert-KafkaRunning $Cfg
    $res = Invoke-KafkaTool $Cfg 'kafka-topics' @('--bootstrap-server', $Cfg.Bootstrap, '--describe', '--topic', $Topic)
    if ($res.ExitCode -ne 0) { throw "No se pudo describir '$Topic': $((Select-KafkaOutput $res.Output) -join ' ')" }
    $lines = @(Select-KafkaOutput $res.Output)
    $lines | Out-Host
    , $lines
}

function Remove-KafkaTopic {
    param($Cfg, [string]$Topic)
    if (-not $Topic) { throw 'Falta el nombre del topico (-Topic).' }
    Assert-KafkaRunning $Cfg
    if ($script:DryRun) { Write-Log "[DRY-RUN] Se eliminaria '$Topic'"; return }
    $res = Invoke-KafkaTool $Cfg 'kafka-topics' @('--bootstrap-server', $Cfg.Bootstrap, '--delete', '--topic', $Topic)
    if ($res.ExitCode -ne 0) { throw "No se pudo eliminar '$Topic': $((Select-KafkaOutput $res.Output) -join ' ')" }
    Write-Log "Topico '$Topic' eliminado." -Level Ok
    [ordered]@{ deleted = $Topic }
}

# Con -Message (o -MessageFile) envia los mensajes y termina; sin mensajes abre un producer interactivo.
# Formato clave:valor -> se envia con key si se usa -WithKey.
function Send-KafkaMessage {
    param($Cfg, [string]$Topic, [string[]]$Message, [switch]$WithKey, [string]$MessageFile)
    if (-not $Topic) { throw 'Falta el nombre del topico (-Topic).' }
    $Message = @(@($Message | Where-Object { $_ -ne $null -and "$_" -ne '' }) + $(if ($MessageFile) { Read-ValueFile $MessageFile 'mensajes' } else { @() }))
    if ($Message.Count -eq 0) { Assert-Interactive 'El producer interactivo de Kafka' 'Pasa los mensajes con -Message "texto" o -MessageFile <archivo> (uno por linea).' }
    Assert-KafkaRunning $Cfg
    $producerArgs = @('--bootstrap-server', $Cfg.Bootstrap, '--topic', $Topic)
    if ($WithKey) { $producerArgs += @('--property', 'parse.key=true', '--property', 'key.separator=:') }

    if ($Message.Count -eq 0) {
        Invoke-WithKafkaJava $Cfg {
            Start-ConsoleWindow "Producer $Topic" (Get-KafkaScript $Cfg 'kafka-console-producer') $producerArgs $Cfg.Home
        }
        Write-Log "Producer abierto en otra ventana: escribe un mensaje por linea (Ctrl+C para salir)." -Level Ok
        return
    }
    if ($script:DryRun) { Write-Log "[DRY-RUN] Se enviarian $($Message.Count) mensaje(s) a '$Topic'"; return }

    $bat = Get-KafkaScript $Cfg 'kafka-console-producer'
    Invoke-WithKafkaJava $Cfg {
        $prev = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $display = Format-CommandLine $bat $producerArgs
        Write-CommandStart 'Run' "$display  <<  $($Message.Count) mensaje(s)"
        $sw = [Diagnostics.Stopwatch]::StartNew()
        try { $out = $Message | & $bat @producerArgs 2>&1 | ForEach-Object { "$_" }; $code = $LASTEXITCODE }
        finally { $ErrorActionPreference = $prev }
        Write-CommandEnd ($code -eq 0) $sw.Elapsed "exit $code"
        if ($code -ne 0) {
            $script:LastFailure = [pscustomobject]@{ Command = $display; ExitCode = $code; Output = @($out) }
            throw "El producer fallo: $((Select-KafkaOutput $out) -join ' ')"
        }
    }
    Write-Log "$($Message.Count) mensaje(s) enviados a '$Topic'." -Level Ok
    [ordered]@{ topic = $Topic; sent = $Message.Count }
}

# Una linea del consumer (print.timestamp/partition/key) -> objeto.
function ConvertFrom-KafkaConsumerLine([string]$Line) {
    $parts = $Line -split "`t"
    if ($parts.Count -ge 4 -and $parts[0] -match '^CreateTime:(\d+)$') {
        $ts = [DateTimeOffset]::FromUnixTimeMilliseconds([long]$Matches[1]).ToString('o')
        return [ordered]@{
            timestamp = $ts; partition = ($parts[1] -replace '^Partition:', '')
            key = $(if ($parts[2] -eq 'null') { $null } else { $parts[2] }); value = (($parts[3..($parts.Count - 1)]) -join "`t")
        }
    }
    [ordered]@{ timestamp = $null; partition = $null; key = $null; value = $Line }
}

# Con -MaxMessages lee en esta consola y termina; sin el abre un consumer continuo en otra ventana.
function Receive-KafkaMessage {
    param($Cfg, [string]$Topic, [switch]$FromBeginning, [string]$Group, [int]$MaxMessages)
    if (-not $Topic) { throw 'Falta el nombre del topico (-Topic).' }
    if ($MaxMessages -le 0) { Assert-Interactive 'El consumer continuo de Kafka' 'Usa -MaxMessages N para leer N mensajes y terminar.' }
    Assert-KafkaRunning $Cfg
    $consumerArgs = @('--bootstrap-server', $Cfg.Bootstrap, '--topic', $Topic,
        '--property', 'print.key=true', '--property', 'print.partition=true', '--property', 'print.timestamp=true')
    if ($FromBeginning) { $consumerArgs += '--from-beginning' }
    if ($Group) { $consumerArgs += @('--group', $Group) }

    if ($MaxMessages -gt 0) {
        $consumerArgs += @('--max-messages', [string]$MaxMessages, '--timeout-ms', '10000')
        Write-Log "Leyendo hasta $MaxMessages mensaje(s) de '$Topic' (timeout 10s)" -Level Step
        $res = Invoke-KafkaTool $Cfg 'kafka-console-consumer' $consumerArgs
        $lines = @(Select-KafkaOutput $res.Output | Where-Object { $_ -notmatch '^(Processed a total|ERROR Error processing message|org\.apache\.kafka\.common\.errors\.TimeoutException)' })
        if ($lines.Count -eq 0) { Write-Log 'No llegaron mensajes.' -Level Warn }
        $lines | Out-Host
        return , @($lines | ForEach-Object { ConvertFrom-KafkaConsumerLine $_ })
    }
    Invoke-WithKafkaJava $Cfg {
        Start-ConsoleWindow "Consumer $Topic" (Get-KafkaScript $Cfg 'kafka-console-consumer') $consumerArgs $Cfg.Home
    }
    Write-Log "Consumer abierto en otra ventana (Ctrl+C para salir)." -Level Ok
}

# ---------- Registro de comandos ----------

function Get-KafkaCtxConfig($ctx) { Get-KafkaConfig $ctx.KafkaConfigPath $ctx.JavaHome $ctx.JavaVersions }

Register-DevToolCommand 'Kafka' 'Kafka local (KRaft o ZooKeeper): broker, topicos, producer y consumer' -Group 'Servicios' -Menu { Show-KafkaMenu $ctx } -Actions @(
    New-DevToolAction 'Start' 'Levanta el broker (y ZooKeeper en modo zookeeper) y espera a que responda' -Effect window `
        -Run { param($p, $ctx) Start-KafkaServer (Get-KafkaCtxConfig $ctx) }
    New-DevToolAction 'Stop' 'Detiene el broker (PID registrado o busqueda del proceso java)' -Effect write `
        -Run { param($p, $ctx) Stop-KafkaServer (Get-KafkaCtxConfig $ctx) }
    New-DevToolAction 'Status' 'Estado del broker y del proceso registrado' `
        -Run { param($p, $ctx) Show-KafkaStatus (Get-KafkaCtxConfig $ctx) }
    New-DevToolAction 'Logs' 'Ultimas lineas del log del broker (modo oculto)' -Params @(
        New-DevToolParam Lines -Type int -Default 60 -Help 'Cantidad de lineas'
    ) -Run { param($p, $ctx) Show-ManagedServiceLog 'kafka' $p.Lines }
    New-DevToolAction 'ListTopics' 'Lista los topicos (sin los internos)' `
        -Run { param($p, $ctx) Show-KafkaTopics (Get-KafkaCtxConfig $ctx) }
    New-DevToolAction 'DescribeTopic' 'Particiones y replicas de un topico' -Params @(
        New-DevToolParam Topic -Required -Help 'Nombre del topico'
    ) -Run { param($p, $ctx) Show-KafkaTopic (Get-KafkaCtxConfig $ctx) $p.Topic }
    New-DevToolAction 'CreateTopic' 'Crea un topico (idempotente)' -Effect write -Params @(
        New-DevToolParam Topic -Required -Help 'Nombre del topico'
        New-DevToolParam Partitions -Type int -Help 'Particiones (default: defaultPartitions de kafka.json)'
        New-DevToolParam ReplicationFactor -Type int -Help 'Factor de replicacion (default: defaultReplicationFactor)'
    ) -Run { param($p, $ctx) New-KafkaTopic (Get-KafkaCtxConfig $ctx) $p.Topic $p.Partitions $p.ReplicationFactor }
    New-DevToolAction 'CreateTopics' 'Crea los topicos definidos en kafka.json' -Effect write `
        -Run { param($p, $ctx) New-KafkaTopicsFromConfig (Get-KafkaCtxConfig $ctx) }
    New-DevToolAction 'DeleteTopic' 'Borra un topico y sus mensajes (sin confirmacion)' -Effect write -Params @(
        New-DevToolParam Topic -Required -Help 'Nombre del topico'
    ) -Run { param($p, $ctx) Remove-KafkaTopic (Get-KafkaCtxConfig $ctx) $p.Topic }
    New-DevToolAction 'Produce' 'Envia mensajes y termina (sin mensajes abre un producer interactivo)' -Effect write -Params @(
        New-DevToolParam Topic -Required -Help 'Nombre del topico'
        New-DevToolParam Message -Type 'string[]' -NoSplit -Help 'Mensaje (texto; desde PowerShell admite varios: ''a'',''b'')'
        New-DevToolParam MessageFile -Help 'Archivo con un mensaje por linea'
        New-DevToolParam WithKey -Type switch -Help 'Interpreta cada mensaje como clave:valor'
    ) -Examples @('dev-tool Kafka Produce -Topic pedidos -Message "{\"id\":1}"', 'dev-tool Kafka Produce -Topic pedidos -MessageFile .\mensajes.txt') `
        -Run { param($p, $ctx) Send-KafkaMessage (Get-KafkaCtxConfig $ctx) $p.Topic $p.Message -WithKey:$p.WithKey -MessageFile $p.MessageFile }
    New-DevToolAction 'Consume' 'Lee hasta N mensajes y termina (sin -MaxMessages abre un consumer continuo)' -Params @(
        New-DevToolParam Topic -Required -Help 'Nombre del topico'
        New-DevToolParam MaxMessages -Type int -Help 'Cantidad maxima de mensajes (timeout 10 s)'
        New-DevToolParam FromBeginning -Type switch -Help 'Leer desde el inicio del topico'
        New-DevToolParam Group -Help 'Consumer group'
    ) -Run { param($p, $ctx) Receive-KafkaMessage (Get-KafkaCtxConfig $ctx) $p.Topic -FromBeginning:$p.FromBeginning -Group $p.Group -MaxMessages $p.MaxMessages }
)
