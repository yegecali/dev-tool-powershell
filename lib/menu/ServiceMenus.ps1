# Menus de Redis, Kafka y H2.

function Show-RedisMenu {
    param($Ctx)
    while ($true) {
        $cfg = Get-RedisConfig $Ctx.RedisConfigPath
        $choice = Read-MenuChoice "Redis  ($($cfg.ServerExe))" @(
            'Levantar servidor', 'Detener servidor', 'Estado (PING)', 'Ver log (modo oculto)', 'Abrir redis-cli')
        if ($choice -eq 0) { return }
        Invoke-MenuAction {
            switch ($choice) {
                1 { Start-RedisServer $cfg }
                2 { Stop-RedisServer $cfg }
                3 { Show-RedisStatus $cfg }
                4 { Show-ManagedServiceLog 'redis' }
                5 { Open-RedisCli $cfg }
            }
        }
    }
}

# Muestra los topicos existentes y deja elegir por numero o escribir un nombre.
function Read-KafkaTopicName {
    param($Cfg, [string]$Prompt = 'Topico')
    $topics = @(Get-KafkaTopics $Cfg)
    if ($topics.Count -gt 0) {
        Write-Host 'Topicos existentes:' -ForegroundColor DarkGray
        for ($i = 0; $i -lt $topics.Count; $i++) { Write-Host ("  {0}) {1}" -f ($i + 1), $topics[$i]) }
    }
    $answer = Read-MenuValue "$Prompt (numero o nombre)"
    if (-not $answer) { throw 'No se indico topico.' }
    $n = 0
    if ([int]::TryParse($answer, [ref]$n) -and $n -ge 1 -and $n -le $topics.Count) { return $topics[$n - 1] }
    $answer
}

function Read-ProduceMode {
    Read-MenuChoice 'Producir eventos' @('Producer interactivo en otra ventana', 'Escribir mensajes aqui y enviarlos') 'Cancelar'
}

function Show-KafkaMenu {
    param($Ctx)
    while ($true) {
        $cfg = Get-KafkaConfig $Ctx.KafkaConfigPath $Ctx.JavaHome $Ctx.JavaVersions
        $choice = Read-MenuChoice "Kafka  ($($cfg.Home), $($cfg.Bootstrap))" @(
            'Levantar Kafka', 'Detener Kafka', 'Estado',
            'Listar topicos', 'Crear topico', 'Crear topicos de kafka.json', 'Describir topico', 'Eliminar topico',
            'Producir eventos', 'Consumir eventos')
        if ($choice -eq 0) { return }

        Invoke-MenuAction {
            switch ($choice) {
                1 { Start-KafkaServer $cfg }
                2 { Stop-KafkaServer $cfg }
                3 { Show-KafkaStatus $cfg }
                4 { Show-KafkaTopics $cfg }
                5 {
                    Assert-KafkaRunning $cfg
                    $name = Read-MenuValue 'Nombre del topico'
                    $parts = [int](Read-MenuValue 'Particiones' $cfg.Partitions)
                    $rf = [int](Read-MenuValue 'Replication factor' $cfg.ReplicationFactor)
                    New-KafkaTopic $cfg $name $parts $rf
                }
                6 { New-KafkaTopicsFromConfig $cfg }
                7 { Show-KafkaTopic $cfg (Read-KafkaTopicName $cfg) }
                8 {
                    $topic = Read-KafkaTopicName $cfg 'Topico a eliminar'
                    if (Read-MenuYesNo "Eliminar '$topic' y todos sus mensajes?") { Remove-KafkaTopic $cfg $topic }
                    else { Write-Log 'Cancelado.' -Level Warn }
                }
                9 {
                    $topic = Read-KafkaTopicName $cfg
                    $mode = Read-ProduceMode
                    if ($mode -eq 1) {
                        Send-KafkaMessage $cfg $topic
                    }
                    elseif ($mode -eq 2) {
                        $withKey = Read-MenuYesNo 'Usar formato clave:valor?'
                        Write-Host 'Escribe un mensaje por linea; linea vacia para enviar.' -ForegroundColor DarkGray
                        $messages = @(while ($true) { $line = Read-Host '>'; if (-not $line) { break }; $line })
                        if ($messages.Count -eq 0) { Write-Log 'No se escribio ningun mensaje.' -Level Warn }
                        else { Send-KafkaMessage $cfg $topic $messages -WithKey:$withKey }
                    }
                }
                10 {
                    $topic = Read-KafkaTopicName $cfg
                    $fromBeginning = Read-MenuYesNo 'Leer desde el inicio?'
                    $group = Read-MenuValue 'Consumer group (vacio = ninguno)'
                    $max = [int](Read-MenuValue 'Maximo de mensajes (0 = consumer continuo en otra ventana)' 0)
                    Receive-KafkaMessage $cfg $topic -FromBeginning:$fromBeginning -Group $group -MaxMessages $max
                }
            }
        }
    }
}

function Read-H2DatabaseName($Cfg) {
    if ($Cfg.Databases.Count -eq 1) { return $Cfg.Databases[0].Name }
    $n = Read-MenuChoice 'Base de datos' @($Cfg.Databases | ForEach-Object {
            if ($_.Name -eq $Cfg.Default) { "$($_.Name) (default)" } else { $_.Name } }) 'Cancelar'
    if ($n -eq 0) { throw 'Cancelado.' }
    $Cfg.Databases[$n - 1].Name
}

function Show-H2Menu {
    param($Ctx)
    while ($true) {
        $cfg = Get-H2Config $Ctx.H2ConfigPath $Ctx.JavaHome $Ctx.JavaVersions
        $state = if (Test-H2Server $cfg) { 'arriba' } else { 'abajo' }
        $choice = Read-MenuChoice "H2  (servidor $state, tcp $($cfg.TcpPort), web $($cfg.WebPort))" @(
            'Levantar servidor', 'Detener servidor', 'Estado y bases', 'Abrir consola web',
            'Listar tablas', 'Describir tabla', 'Ver registros de una tabla', 'Ejecutar consulta SQL',
            'Ejecutar script .sql', 'Inicializar base (initScripts)', 'Exportar base a .sql', 'Abrir shell SQL',
            'Descargar jar de H2')
        if ($choice -eq 0) { return }
        Invoke-MenuAction {
            switch ($choice) {
                1 { Start-H2Server $cfg }
                2 { Stop-H2Server $cfg }
                3 { Show-H2Status $cfg }
                4 { Open-H2Console $cfg }
                5 { Show-H2Tables $cfg (Read-H2DatabaseName $cfg) }
                6 { $db = Read-H2DatabaseName $cfg; Show-H2Table $cfg $db (Read-MenuValue 'Tabla') }
                7 { $db = Read-H2DatabaseName $cfg; Show-H2Rows $cfg $db (Read-MenuValue 'Tabla') ([int](Read-MenuValue 'Cantidad' 20)) }
                8 { $db = Read-H2DatabaseName $cfg; Invoke-H2Sql $cfg $db (Read-MenuValue 'SQL (una sentencia)') }
                9 { $db = Read-H2DatabaseName $cfg; Invoke-H2Script $cfg $db (Read-MenuValue 'Ruta del .sql') }
                10 { Initialize-H2Database $cfg (Read-H2DatabaseName $cfg) }
                11 { Export-H2Database $cfg (Read-H2DatabaseName $cfg) }
                12 { Open-H2Shell $cfg (Read-H2DatabaseName $cfg) }
                13 { Install-H2Jar $cfg }
            }
        }
    }
}
