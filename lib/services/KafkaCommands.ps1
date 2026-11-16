# Comando Kafka.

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
    ) -Run {
        param($p, $ctx)
        # Validar el modo antes de resolver instalaciones locales de Java/Kafka.
        if ($p.MaxMessages -le 0) { Assert-Interactive 'El consumer continuo de Kafka' 'Usa -MaxMessages N para leer N mensajes y terminar.' }
        Receive-KafkaMessage (Get-KafkaCtxConfig $ctx) $p.Topic -FromBeginning:$p.FromBeginning -Group $p.Group -MaxMessages $p.MaxMessages
    }
)
