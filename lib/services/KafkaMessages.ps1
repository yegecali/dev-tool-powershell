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
    $prop = Get-KafkaPropertyFlag $Cfg 'reader'
    if ($WithKey) { $producerArgs += @($prop, 'parse.key=true', $prop, 'key.separator=:') }

    if ($Message.Count -eq 0) {
        Start-KafkaToolWindow $Cfg "Producer $Topic" 'kafka-console-producer' $producerArgs
        Write-Log "Producer abierto en otra ventana: escribe un mensaje por linea (Ctrl+C para salir)." -Level Ok
        return
    }
    if ($script:DryRun) { Write-Log "[DRY-RUN] Se enviarian $($Message.Count) mensaje(s) a '$Topic'"; return }

    $c = Get-KafkaJavaCommand $Cfg 'kafka-console-producer' $producerArgs
    $display = Format-CommandLine $c.FilePath $c.ArgumentList
    Write-CommandStart 'Run' "$display  <<  $($Message.Count) mensaje(s)"
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $javaArgs = $c.ArgumentList
    # Consola en UTF-8 sin BOM: si no, el primer mensaje llega con un caracter invisible al inicio
    try { $out = Use-Utf8Console { $Message | & $c.FilePath @javaArgs 2>&1 | ForEach-Object { "$_" } }; $code = $LASTEXITCODE }
    finally { $ErrorActionPreference = $prev }
    Write-CommandEnd ($code -eq 0) $sw.Elapsed "exit $code"
    if ($code -ne 0) {
        $script:LastFailure = [pscustomobject]@{ Command = $display; ExitCode = $code; Output = @($out) }
        throw "El producer fallo: $((Select-KafkaOutput $out) -join ' ')"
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
    $prop = Get-KafkaPropertyFlag $Cfg 'formatter'
    $consumerArgs = @('--bootstrap-server', $Cfg.Bootstrap, '--topic', $Topic,
        $prop, 'print.key=true', $prop, 'print.partition=true', $prop, 'print.timestamp=true')
    if ($FromBeginning) { $consumerArgs += '--from-beginning' }
    if ($Group) { $consumerArgs += @('--group', $Group) }

    if ($MaxMessages -gt 0) {
        $consumerArgs += @('--max-messages', [string]$MaxMessages, '--timeout-ms', '10000')
        Write-Log "Leyendo hasta $MaxMessages mensaje(s) de '$Topic' (timeout 10s)" -Level Step
        $res = Invoke-KafkaTool $Cfg 'kafka-console-consumer' $consumerArgs
        # Sin mensajes el consumer termina por timeout (igual informa "Processed a total"); sin esa linea no llego a correr
        if ($res.ExitCode -ne 0 -and -not ($res.Output -match '^Processed a total')) {
            throw "El consumer fallo: $((Select-KafkaOutput $res.Output | Select-Object -First 3) -join ' ')"
        }
        $lines = @(Select-KafkaOutput $res.Output | Where-Object { $_ -match '^(CreateTime|LogAppendTime|NO_TIMESTAMP)' })
        if ($lines.Count -eq 0) { Write-Log 'No llegaron mensajes.' -Level Warn }
        $lines | Out-Host
        return , @($lines | ForEach-Object { ConvertFrom-KafkaConsumerLine $_ })
    }
    Start-KafkaToolWindow $Cfg "Consumer $Topic" 'kafka-console-consumer' $consumerArgs
    Write-Log "Consumer abierto en otra ventana (Ctrl+C para salir)." -Level Ok
}
