# Kafka: producir y consumir mensajes.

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
