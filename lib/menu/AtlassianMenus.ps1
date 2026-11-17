# Menus de Jira y Confluence.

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
            'Actualizar un campo', 'Agregar comentario', 'Buscar campos (id/nombre)', 'Mis subtareas pendientes',
            'Mis tickets asignados (elegir tipo)', 'Actualizar cookie de sesion')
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
                7 { Show-JiraSearch $cfg (Get-JiraAssignedToMeJql 'Subtask') }
                8 {
                    $type = Read-MenuValue 'Tipo de issue (vacio = todos, ej. Story, Bug, Task, Subtask)'
                    Show-JiraSearch $cfg (Get-JiraAssignedToMeJql $type)
                }
                9 {
                    $clip = Read-MenuYesNo 'La copiaste al portapapeles? (No = pegarla aqui, sin mostrarla)'
                    Update-AtlassianCookie -ConfigPath $Ctx.JiraConfigPath -Product 'Jira' -FromClipboard:$clip -RelatedConfigPaths @($Ctx.ConfluenceConfigPath)
                }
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
