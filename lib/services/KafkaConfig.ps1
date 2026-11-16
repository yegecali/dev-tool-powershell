# Kafka: configuracion (KRaft o ZooKeeper), scripts de bin\windows y JDK con el que corren.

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

function Get-KafkaCtxConfig($ctx) { Get-KafkaConfig $ctx.KafkaConfigPath $ctx.JavaHome $ctx.JavaVersions }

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
