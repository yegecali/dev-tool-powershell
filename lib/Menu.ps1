# Menu interactivo de consola. $Ctx trae las rutas de config y lo que necesita cada modulo.

function Read-MenuChoice {
    param([string]$Title, [string[]]$Options, [string]$Back = 'Volver')
    while ($true) {
        Write-Host ''
        Write-Host "$(Get-Icon 'Tool') $Title" -ForegroundColor Cyan
        for ($i = 0; $i -lt $Options.Count; $i++) { Write-Host ("  [{0}] {1}" -f ($i + 1), $Options[$i]) }
        Write-Host "  [0] $Back" -ForegroundColor DarkGray
        $raw = Read-Host 'Opcion'
        $n = 0
        if ([int]::TryParse($raw, [ref]$n) -and $n -ge 0 -and $n -le $Options.Count) { return $n }
        Write-Log 'Opcion invalida.' -Level Warn
    }
}

function Read-MenuValue {
    param([string]$Prompt, $Default)
    $label = if ($null -ne $Default -and "$Default" -ne '') { "$Prompt [$Default]" } else { $Prompt }
    $v = Read-Host $label
    if ($v) { $v.Trim() } else { $Default }
}

function Read-MenuYesNo([string]$Prompt) {
    (Read-Host "$Prompt (s/N)") -match '^(s|si|y|yes)$'
}

# La cookie de Atlassian vencio: ofrece pegar una nueva en el momento (solo con una persona del otro lado).
function Invoke-CookieRecovery($Ctx, [string]$Product = 'Jira') {
    if ($script:NonInteractive) { return }
    Write-Host ''
    if (-not (Read-MenuYesNo "La cookie de $Product esta desactualizada. Actualizarla ahora?")) {
        Write-Log "Cuando quieras: dev-tool $Product SetCookie -FromClipboard"
        return
    }
    $useClipboard = Read-MenuYesNo 'La copiaste al portapapeles? (No = pegarla aqui, sin mostrarla)'
    $main = if ($Product -eq 'Confluence') { $Ctx.ConfluenceConfigPath } else { $Ctx.JiraConfigPath }
    $other = if ($Product -eq 'Confluence') { $Ctx.JiraConfigPath } else { $Ctx.ConfluenceConfigPath }
    try {
        [void](Update-AtlassianCookie -ConfigPath $main -Product $Product -FromClipboard:$useClipboard -RelatedConfigPaths @($other))
        Write-Log 'Listo: vuelve a ejecutar la accion.' -Level Ok
    }
    catch { Write-ErrorReport $_ 'Actualizar cookie' }
}

# Ejecuta una accion sin que un error saque al usuario del menu.
function Invoke-MenuAction {
    # El parametro no se llama $Action: taparia el $action que usan los bloques del menu
    param([scriptblock]$Body)
    $script:LastFailure = $null
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        # Las funciones muestran su salida y ademas devuelven datos (para -Json): aqui se descartan
        $null = & $Body
        Write-Host "$(Get-Icon 'Ok') Listo ($(Format-Duration $sw.Elapsed))" -ForegroundColor Green
    }
    catch {
        Write-ErrorReport $_
        # Cookie vencida dentro del menu de Jira/Confluence: ofrecer actualizarla sin salir
        if ([string]$_.Exception.Data['DevToolCode'] -in 'COOKIE_EXPIRED', 'COOKIE_MISSING') {
            $menuCtx = Get-Variable -Name Ctx -ValueOnly -ErrorAction SilentlyContinue
            if ($menuCtx) { Invoke-CookieRecovery $menuCtx $(if ($_.Exception.Message -like 'Confluence:*') { 'Confluence' } else { 'Jira' }) }
        }
    }
    [void](Read-Host "`nEnter para continuar")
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

function Read-ProduceMode {
    Read-MenuChoice 'Producir eventos' @('Producer interactivo en otra ventana', 'Escribir mensajes aqui y enviarlos') 'Cancelar'
}

function Show-M2SettingsMenu {
    param($Ctx)
    while ($true) {
        $cfg = Get-M2SettingsConfig $Ctx.Config $Ctx.ConfigDir
        $active = Get-M2ActiveProfile $cfg
        $choice = Read-MenuChoice "Maven settings.xml  (activo: $(if ($active) { $active.Name } else { 'sin perfil' }))" @(
            'Ver settings.xml actual y perfiles', 'Cambiar de perfil (empresa)', 'Hacer backup del actual',
            'Ver backups', 'Restaurar un backup', 'Guardar el actual como perfil nuevo')
        if ($choice -eq 0) { return }
        Invoke-MenuAction {
            switch ($choice) {
                1 { Show-M2Settings $cfg }
                2 {
                    if ($cfg.Profiles.Count -eq 0) { throw "No hay perfiles en $($cfg.ProfilesDir)." }
                    $n = Read-MenuChoice 'Perfil a activar' @($cfg.Profiles | ForEach-Object {
                            $d = if ($_.Description) { " - $($_.Description)" } else { '' }
                            $m = if ($active -and $active.File -eq $_.File) { '  (ACTIVO)' } else { '' }
                            "$($_.Name)$d$m"
                        }) 'Cancelar'
                    if ($n -gt 0) { Use-M2SettingsProfile $cfg $cfg.Profiles[$n - 1].Name }
                }
                3 { [void](Backup-M2Settings $cfg) }
                4 { Show-M2Backups $cfg }
                5 {
                    $backups = Get-M2Backups $cfg
                    if ($backups.Count -eq 0) { throw 'No hay backups.' }
                    $n = Read-MenuChoice 'Backup a restaurar' @($backups | Select-Object -First 15 | ForEach-Object Name) 'Cancelar'
                    if ($n -gt 0) { Restore-M2Settings $cfg ([string]$n) }
                }
                6 {
                    $name = Read-MenuValue 'Nombre del perfil (ej. empresa-a)'
                    $exists = Test-Path (Join-Path $cfg.ProfilesDir "$name.xml")
                    if ($exists -and -not (Read-MenuYesNo "El perfil '$name' ya existe. Sobrescribir?")) { Write-Log 'Cancelado.' -Level Warn }
                    else { Save-M2SettingsProfile $cfg $name -Force:$exists }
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

function Show-ConfluenceMenu {
    param($Ctx)
    while ($true) {
        $cfg = Get-ConfluenceConfig $Ctx.ConfluenceConfigPath -AllowMissingCookie
        $space = if ($cfg.DefaultSpace) { $cfg.DefaultSpace } else { '-' }
        $choice = Read-MenuChoice "Confluence  ($($cfg.BaseUrl)/wiki, espacio $space)" @(
            'Verificar sesion', 'Listar espacios', 'Listar paginas de un espacio', 'Buscar paginas',
            'Leer una pagina', 'Exportar una pagina a .md', 'Ver paginas hijas',
            'Publicar los documentos de confluence.json', 'Publicar un archivo (.md/.html)',
            'Agregar contenido al final de una pagina', 'Comentar una pagina', 'Actualizar cookie de sesion')
        if ($choice -eq 0) { return }
        Invoke-MenuAction {
            switch ($choice) {
                1 { Show-ConfluenceMyself $cfg }
                2 { Show-ConfluenceSpaces $cfg }
                3 { Show-ConfluencePages $cfg (Read-MenuValue 'Espacio' $cfg.DefaultSpace) }
                4 { Search-Confluence $cfg (Read-MenuValue 'Texto o CQL') (Read-MenuValue 'Espacio (vacio = todos)') }
                5 { Read-ConfluencePage $cfg (Read-MenuValue 'Id de la pagina') }
                6 { Read-ConfluencePage $cfg (Read-MenuValue 'Id de la pagina') -OutFile 'auto' }
                7 { Show-ConfluenceChildren $cfg (Read-MenuValue 'Id de la pagina') }
                8 {
                    $cfg.Documents | ForEach-Object { Write-Log "$($_.Title)  <-  $($_.File)" }
                    if (Read-MenuYesNo 'Publicar (crea o reemplaza) estas paginas?') { Publish-ConfluenceDocuments $cfg }
                }
                9 {
                    $file = Read-MenuValue 'Archivo'
                    $title = Read-MenuValue 'Titulo' ([IO.Path]::GetFileNameWithoutExtension($file))
                    $sp = Read-MenuValue 'Espacio' $cfg.DefaultSpace
                    $parent = Read-MenuValue 'Id de la pagina padre (opcional)' $cfg.DefaultParentId
                    Publish-ConfluenceDocument $cfg -InputFile $file -Title $title -Space $sp -ParentId $parent
                }
                10 {
                    $page = Get-ConfluencePage $cfg (Read-MenuValue 'Id de la pagina')
                    $text = Read-MenuMultiline 'Contenido (Markdown)'
                    Update-ConfluencePage $cfg $page (ConvertTo-ConfluenceStorage $text) -Append
                }
                11 { Add-ConfluenceComment $cfg (Read-MenuValue 'Id de la pagina') -Content (Read-MenuMultiline 'Comentario') }
                12 {
                    $clip = Read-MenuYesNo 'La copiaste al portapapeles? (No = pegarla aqui, sin mostrarla)'
                    Update-AtlassianCookie -ConfigPath $Ctx.ConfluenceConfigPath -Product 'Confluence' -FromClipboard:$clip -RelatedConfigPaths @($Ctx.JiraConfigPath)
                }
            }
        }
    }
}

function Read-PortList([string]$Prompt = 'Puerto(s), separados por coma') {
    $ports = @((Read-MenuValue $Prompt) -split '[,\s]+' | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ })
    if ($ports.Count -eq 0) { throw 'No se indico un puerto valido.' }
    $ports
}

function Show-PortMenu {
    while ($true) {
        $choice = Read-MenuChoice 'Puertos' @('Quien usa un puerto', 'Liberar un puerto (matar el proceso)', 'Listar puertos en escucha', 'Listar solo procesos java')
        if ($choice -eq 0) { return }
        Invoke-MenuAction {
            switch ($choice) {
                1 { Show-PortOwner -Port (Read-PortList) }
                2 { Stop-PortOwner -Port (Read-PortList) }
                3 { Show-TcpListeners -Filter (Read-MenuValue 'Filtro (proceso, app o puerto; vacio = todos)') }
                4 { Show-TcpListeners -Filter 'java' }
            }
        }
    }
}

function Show-UtilMenu {
    while ($true) {
        $choice = Read-MenuChoice 'Utilidades (encode / decode / hash)' @(
            'URL encode', 'URL decode', 'Base64 encode', 'Base64 decode', 'Hash (MD5/SHA)', 'HMAC (hash con clave)', 'Hash de un archivo',
            'Decodificar JWT')
        if ($choice -eq 0) { return }
        Invoke-MenuAction {
            $result = switch ($choice) {
                1 { Invoke-UrlEncode -Text (Read-MenuValue 'Texto') -Form:(Read-MenuYesNo 'Formato formulario (espacio = +)?') }
                2 { Invoke-UrlDecode -Text (Read-MenuValue 'Texto') }
                3 { Invoke-Base64Encode -Text (Read-MenuValue 'Texto') -UrlSafe:(Read-MenuYesNo 'Base64 URL-safe (JWT)?') }
                4 { Invoke-Base64Decode -Text (Read-MenuValue 'Base64') }
                5 {
                    $text = Read-MenuValue 'Texto'
                    Invoke-Hash -Text $text -Algorithm (Read-MenuValue 'Algoritmo (MD5/SHA1/SHA256/SHA384/SHA512/All)' 'SHA256') -Format (Read-MenuValue 'Salida (Hex/Base64)' 'Hex')
                }
                6 {
                    $text = Read-MenuValue 'Texto'
                    $key = Read-MenuValue 'Clave'
                    Invoke-Hash -Text $text -Key $key -Algorithm (Read-MenuValue 'Algoritmo' 'SHA256') -Format (Read-MenuValue 'Salida (Hex/Base64)' 'Hex')
                }
                7 { Invoke-Hash -InputFile (Read-MenuValue 'Archivo') -Algorithm (Read-MenuValue 'Algoritmo (o All)' 'SHA256') -Format (Read-MenuValue 'Salida (Hex/Base64)' 'Hex') }
                8 { Invoke-JwtDecode -Text (Read-MenuValue 'Token (puede incluir "Bearer ")') -Key (Read-MenuValue 'Secreto HS256 para verificar la firma (opcional)') }
            }
            Write-Host ''
            @($result) | ForEach-Object { Write-Host "   $_" -ForegroundColor White }
            if (@($result).Count -eq 1 -and (Read-MenuYesNo 'Copiar al portapapeles?')) { Set-Clipboard -Value "$result" }
        }
    }
}

# Lee lineas hasta una linea vacia.
function Read-MenuMultiline([string]$Prompt) {
    Write-Host "$Prompt (linea vacia para terminar):" -ForegroundColor DarkGray
    $lines = @(while ($true) { $line = Read-Host '>'; if (-not $line) { break }; $line })
    $lines -join "`n"
}

function Read-JiraTarget {
    $choice = Read-MenuChoice 'Aplicar sobre' @(
        'Solo el ticket principal', 'El ticket principal y todas sus subtareas', 'Solo las subtareas',
        'Claves especificas (separadas por coma)') 'Cancelar'
    switch ($choice) {
        0 { $null }
        1 { 'Issue' }
        2 { 'All' }
        3 { 'Subtasks' }
        4 { 'Keys' }
    }
}

function Show-JiraMenu {
    param($Ctx)
    while ($true) {
        $cfg = Get-JiraConfig $Ctx.JiraConfigPath -AllowMissingCookie
        $choice = Read-MenuChoice "Jira  ($($cfg.BaseUrl))" @(
            'Verificar sesion', 'Consultar subtareas de un ticket', 'Crear subtareas',
            'Actualizar un campo', 'Agregar comentario', 'Buscar campos (id/nombre)', 'Actualizar cookie de sesion')
        if ($choice -eq 0) { return }

        Invoke-MenuAction {
            switch ($choice) {
                1 { Show-JiraMyself $cfg }
                2 { Show-JiraSubtasks $cfg @((Read-MenuValue 'Ticket (ej. PROJ-123)')) }
                3 {
                    $parent = Read-MenuValue 'Ticket padre'
                    $summaries = @((Read-MenuMultiline 'Resumen de cada subtarea, una por linea') -split "`n" | Where-Object { $_ })
                    $description = Read-MenuValue 'Descripcion comun (opcional, \n = salto de linea)'
                    $assignee = Read-MenuValue "Asignar a (me / email / accountId, vacio = nadie)"
                    New-JiraSubtask $cfg $parent $summaries $description $assignee
                }
                4 {
                    $key = Read-MenuValue 'Ticket'
                    $target = Read-JiraTarget
                    if (-not $target) { return }
                    if ($target -eq 'Keys') { $keys = @((Read-MenuValue 'Claves') -split ',' | Where-Object { $_.Trim() }); $target = 'Issue' }
                    else { $keys = @($key) }
                    $field = Read-MenuValue 'Campo (id o nombre, ej. labels, Story Points, customfield_10016)'
                    $value = Read-MenuValue 'Valor (listas separadas por coma)'
                    Set-JiraField $cfg $keys $field $value -Target $target
                }
                5 {
                    $key = Read-MenuValue 'Ticket'
                    $target = Read-JiraTarget
                    if (-not $target) { return }
                    if ($target -eq 'Keys') { $keys = @((Read-MenuValue 'Claves') -split ',' | Where-Object { $_.Trim() }); $target = 'Issue' }
                    else { $keys = @($key) }
                    $comment = Read-MenuMultiline 'Comentario'
                    Add-JiraComment $cfg $keys $comment -Target $target
                }
                6 { Show-JiraFields $cfg (Read-MenuValue 'Filtro (vacio = todos)') }
                7 {
                    $clip = Read-MenuYesNo 'La copiaste al portapapeles? (No = pegarla aqui, sin mostrarla)'
                    Update-AtlassianCookie -ConfigPath $Ctx.JiraConfigPath -Product 'Jira' -FromClipboard:$clip -RelatedConfigPaths @($Ctx.ConfluenceConfigPath)
                }
            }
        }
    }
}

# Aplica un perfil con los mismos pasos que "dev-tool Profile Use" (resumen incluido).
function Show-ProfileMenu {
    param($Ctx)
    while ($true) {
        $cfg = Get-ProfilesConfig $Ctx.ProfilesConfigPath
        $active = (Get-DevToolState).activeProfile
        $names = @($cfg.Profiles | ForEach-Object { if ($_.Name -eq $active) { "$($_.Name)  (ACTIVO)" } else { "$($_.Name)$(if ($_.Description) { " - $($_.Description)" })" } })
        $choice = Read-MenuChoice "Perfiles  (activo: $(if ($active) { $active } else { 'ninguno' }))" (@('Ver detalle de los perfiles') + $names)
        if ($choice -eq 0) { return }
        Invoke-MenuAction {
            if ($choice -eq 1) { Show-DevToolProfiles $cfg; return }
            $profileName = $cfg.Profiles[$choice - 2].Name
            $params = @{ Name = $profileName; InstallCerts = $false }
            $state = @{}
            $script:Steps.Clear()
            foreach ($s in Get-ProfileUseSteps) {
                Write-Log $s.Name -Level Step
                try { [void](Invoke-Step $s.Name $s.Run -ArgumentList @($params, $Ctx, $state)) }
                catch { Add-SkippedSteps @(Get-ProfileUseSteps | ForEach-Object Name); Write-StepSummary; throw }
            }
            Write-StepSummary
        }
    }
}

function Show-MainMenu {
    param($Ctx)
    while ($true) {
        $choice = Read-MenuChoice 'dev-tool' @(
            'Doctor: revisar el entorno', 'Perfiles por empresa (aplicar uno)',
            'Configurar JAVA_HOME / M2_HOME (elegir version)', 'Instalar certificados (cacerts)', 'Estado Java/Maven/certificados',
            'Ver versiones de Java/Maven (configuradas e instaladas)', 'Maven settings.xml (perfiles por empresa)',
            'Redis', 'Kafka', 'H2', 'Jira', 'Confluence', 'Utilidades (URL, Base64, hash, JWT)', 'Puertos (quien usa / liberar)',
            'Validar archivos de configuracion') 'Salir'
        switch ($choice) {
            0 { return }
            1 { Invoke-MenuAction { Invoke-Doctor $Ctx -Online:(Read-MenuYesNo 'Incluir chequeos con red (certificados, Jira/Confluence)?') } }
            2 { try { Show-ProfileMenu $Ctx } catch { Write-ErrorReport $_ } }
            3 { Invoke-MenuAction { Invoke-EnvCommand $Ctx } }
            4 { Invoke-MenuAction { Invoke-CertsCommand $Ctx } }
            5 { Invoke-MenuAction { Invoke-StatusCommand $Ctx } }
            6 { Invoke-MenuAction { Show-ToolVersions -Config $Ctx.Config -ConfigDir $Ctx.ConfigDir } }
            7 { try { Show-M2SettingsMenu $Ctx } catch { Write-ErrorReport $_ } }
            8 { try { Show-RedisMenu $Ctx } catch { Write-ErrorReport $_ } }
            9 { try { Show-KafkaMenu $Ctx } catch { Write-ErrorReport $_ } }
            10 { try { Show-H2Menu $Ctx } catch { Write-ErrorReport $_ } }
            11 { try { Show-JiraMenu $Ctx } catch { Write-ErrorReport $_ } }
            12 { try { Show-ConfluenceMenu $Ctx } catch { Write-ErrorReport $_ } }
            13 { try { Show-UtilMenu } catch { Write-ErrorReport $_ } }
            14 { try { Show-PortMenu } catch { Write-ErrorReport $_ } }
            15 { Invoke-MenuAction { Invoke-ConfigValidate $Ctx } }
        }
    }
}
