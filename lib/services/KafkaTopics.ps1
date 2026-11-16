# Kafka: listar, crear, describir y borrar topicos.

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
    $restarted = Repair-KafkaAfterDelete $Cfg $Topic
    [ordered]@{ deleted = $Topic; brokerRestarted = $restarted }
}

# Kafka en Windows (KAFKA-1194): al borrar un topico el broker renombra la carpeta de cada particion con los
# archivos abiertos, Windows lo rechaza y el broker se apaga; al volver a arrancar encuentra esas carpetas y
# se cae otra vez. Si se cayo: borra solo las carpetas de ese topico y lo levanta de nuevo.
function Repair-KafkaAfterDelete($Cfg, [string]$Topic) {
    $deadline = (Get-Date).AddSeconds(10)
    while ((Get-Date) -lt $deadline -and (Test-TcpPort $Cfg.BrokerHost $Cfg.BrokerPort)) { Start-Sleep -Milliseconds 500 }
    if (Test-TcpPort $Cfg.BrokerHost $Cfg.BrokerPort) { return $false }

    Write-Log "Kafka se detuvo al borrar '$Topic' (limitacion de Kafka en Windows): se limpian sus carpetas y se reinicia." -Level Warn
    Stop-KafkaServer $Cfg
    Remove-KafkaTopicDirs $Cfg $Topic
    [void](Start-KafkaServer $Cfg)
    $true
}

# Carpetas de las particiones del topico (<topic>-N y <topic>-N.<id>-delete) en los log.dirs del broker.
function Remove-KafkaTopicDirs($Cfg, [string]$Topic) {
    $pattern = '^' + [regex]::Escape($Topic) + '-\d+(\.[0-9a-f]+-delete)?$'
    foreach ($dir in Get-KafkaDataDirs $Cfg) {
        foreach ($d in @(Get-ChildItem $dir -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match $pattern })) {
            Remove-Item $d.FullName -Recurse -Force
            Write-Log "Eliminada $($d.FullName)"
        }
    }
}
