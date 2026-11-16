# Kafka: arranque (con formateo del storage KRaft), parada y estado del broker.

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
