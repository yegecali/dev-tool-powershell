# Kafka: configuracion (KRaft o ZooKeeper) y ejecucion de sus herramientas con java (sin los .bat).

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
        LibDir            = Join-Path $home_ 'libs'
        # Logs del broker (server.log, controller.log...): fuera de la carpeta de Kafka
        LogDir            = Resolve-ConfigPath (Get-ConfigValue $json 'logDir' '%LOCALAPPDATA%\dev-tool\services\kafka-logs') $configDir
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

function Get-KafkaCtxConfig($ctx) { Get-KafkaConfig $ctx.KafkaConfigPath $ctx.JavaHome $ctx.JavaVersions }

# Los .bat de bin\windows fallan en Windows actuales: arman el classpath jar por jar (rutas largas superan
# los 8191 caracteres de cmd), usan wmic y crean logs\ dentro de la carpeta de Kafka. dev-tool lee del .bat
# solo la clase principal y la lanza con "java -cp libs\*", igual en Kafka 3.x y 4.x.
$script:KafkaMainClasses = @{
    'kafka-server-start'     = 'kafka.Kafka'
    'zookeeper-server-start' = 'org.apache.zookeeper.server.quorum.QuorumPeerMain'
    'kafka-storage'          = 'kafka.tools.StorageTool'
    'kafka-topics'           = 'org.apache.kafka.tools.TopicCommand'
    'kafka-console-producer' = 'org.apache.kafka.tools.ConsoleProducer'
    'kafka-console-consumer' = 'org.apache.kafka.tools.consumer.ConsoleConsumer'
}

function Get-KafkaMainClass($Cfg, [string]$Name) {
    $bat = Join-Path $Cfg.BinDir "$Name.bat"
    if (Test-Path $bat) {
        $m = Select-String -Path $bat -Pattern 'kafka-run-class\.bat"?(?:\s+%\S+%)*\s+([A-Za-z][\w.]+)' | Select-Object -First 1
        if ($m) { return $m.Matches[0].Groups[1].Value }
    }
    if ($script:KafkaMainClasses.ContainsKey($Name)) { return $script:KafkaMainClasses[$Name] }
    throw "No se encontro $bat (ni una clase conocida para '$Name'). Revisa 'home' en kafka.json."
}

function Get-KafkaJavaExe($Cfg) {
    if ($Cfg.JavaHome) {
        $java = Join-Path $Cfg.JavaHome 'bin\java.exe'
        if (-not (Test-Path $java)) { throw "JDK invalido para Kafka: $($Cfg.JavaHome)" }
        return $java
    }
    $cmd = Get-Command java -ErrorAction SilentlyContinue
    if (-not $cmd) { throw 'Kafka necesita Java: define java.versions en settings.json o javaVersion/javaHome en kafka.json.' }
    $cmd.Source
}

# Comando java para una herramienta de Kafka -> @{ FilePath; ArgumentList }. -Server: broker/ZooKeeper
# (heap y GC de servidor, log4j del servidor); si no, herramienta de linea de comandos.
function Get-KafkaJavaCommand($Cfg, [string]$Name, [string[]]$Arguments = @(), [switch]$Server) {
    if (-not (Test-Path $Cfg.LibDir)) { throw "No se encontro $($Cfg.LibDir). Revisa 'home' en kafka.json." }
    $class = Get-KafkaMainClass $Cfg $Name
    $jvm = @(if ($Server) {
            '-Xmx1G', '-Xms1G', '-server', '-XX:+UseG1GC', '-XX:MaxGCPauseMillis=20', '-XX:InitiatingHeapOccupancyPercent=35', '-XX:+ExplicitGCInvokesConcurrent'
        }
        else { '-Xmx256M', '-Dstdout.encoding=UTF-8', '-Dstderr.encoding=UTF-8' })
    $log4j2 = Join-Path $Cfg.Home $(if ($Server) { 'config\log4j2.yaml' } else { 'config\tools-log4j2.yaml' })
    $log4j1 = Join-Path $Cfg.Home $(if ($Server) { 'config\log4j.properties' } else { 'config\tools-log4j.properties' })
    if (Test-Path $log4j2) { $jvm += "-Dlog4j2.configurationFile=$log4j2" }
    elseif (Test-Path $log4j1) { $jvm += "-Dlog4j.configuration=file:$($log4j1.Replace('\', '/'))" }
    if ($Server) {
        if (-not (Test-Path $Cfg.LogDir)) { New-Item -ItemType Directory -Force $Cfg.LogDir | Out-Null }
        $jvm += "-Dkafka.logs.dir=$($Cfg.LogDir)"
    }
    @{ FilePath = (Get-KafkaJavaExe $Cfg); ArgumentList = @($jvm + @('-cp', (Join-Path $Cfg.LibDir '*'), $class) + $Arguments) }
}

# Version de Kafka segun libs\kafka-clients-<version>.jar ($null si no se puede saber).
function Get-KafkaVersion($Cfg) {
    $jar = Get-ChildItem $Cfg.LibDir -Filter 'kafka-clients-*.jar' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($jar -and $jar.BaseName -match '^kafka-clients-(\d+\.\d+(\.\d+)?)') { return [version]$Matches[1] }
    $null
}

# Kafka 4.1+ (KIP-1147) separa --property en --formatter-property (consumer) y --reader-property (producer);
# en 4.4 el --property del consumer ya no aplica print.key/print.timestamp.
function Get-KafkaPropertyFlag($Cfg, [ValidateSet('formatter', 'reader')][string]$Kind) {
    $v = Get-KafkaVersion $Cfg
    if ($v -and $v -ge [version]'4.1') { "--$Kind-property" } else { '--property' }
}

function Invoke-KafkaTool {
    param($Cfg, [string]$Name, [string[]]$Arguments)
    $c = Get-KafkaJavaCommand $Cfg $Name $Arguments
    Use-Utf8Console { Invoke-Native -FilePath $c.FilePath -ArgumentList $c.ArgumentList }
}

# Ejecuta el bloque con la consola en UTF-8 sin BOM (lo que se envia por stdin y como se lee stdout de las
# herramientas de Kafka, que escriben UTF-8) y restaura la codificacion anterior.
function Use-Utf8Console([scriptblock]$Body) {
    $utf8 = New-Object Text.UTF8Encoding $false
    $prevIn = try { [Console]::InputEncoding } catch { $null }
    $prevOut = try { [Console]::OutputEncoding } catch { $null }
    # PowerShell 5.1 solo usa el $OutputEncoding global para escribir al stdin de un proceso
    $prevPipe = $global:OutputEncoding
    $global:OutputEncoding = $utf8
    try { [Console]::InputEncoding = $utf8; [Console]::OutputEncoding = $utf8 } catch { }
    try { & $Body }
    finally {
        if ($prevIn) { try { [Console]::InputEncoding = $prevIn } catch { } }
        if ($prevOut) { try { [Console]::OutputEncoding = $prevOut } catch { } }
        $global:OutputEncoding = $prevPipe
    }
}

# Herramienta de Kafka en una ventana nueva (producer/consumer interactivos).
function Start-KafkaToolWindow($Cfg, [string]$Title, [string]$Name, [string[]]$Arguments) {
    $c = Get-KafkaJavaCommand $Cfg $Name $Arguments
    Start-ConsoleWindow $Title $c.FilePath $c.ArgumentList $Cfg.Home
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
