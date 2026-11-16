# Operaciones sobre Jira Cloud (REST API v3): subtareas, campos y comentarios.
# Autenticacion por cookie de sesion del navegador (tenant.session.token).

$script:JiraMyself = $null
$script:JiraFields = $null

function Get-JiraConfig {
    param([Parameter(Mandatory)][string]$Path, [string]$Product = "Jira")
    $json = Read-JsonFile $Path
    $file = Split-Path $Path -Leaf
    $baseUrl = (Get-ConfigValue $json 'baseUrl' '').TrimEnd('/')
    if ($baseUrl -notmatch '^https?://') { throw "${file}: 'baseUrl' invalido (ej. https://miempresa.atlassian.net)." }
    $email = Get-ConfigValue $json 'email' ''

    $name = Get-ConfigValue $json 'cookieName' 'tenant.session.token'
    $value = [Environment]::ExpandEnvironmentVariables((Get-ConfigValue $json 'cookie' '')).Trim()
    if (-not $value -or $value -match '^%.+%$') {
        throw "${file}: falta la cookie '$name' (o la variable de entorno $value no esta definida)."
    }
    $headers = @{
        Accept              = 'application/json'
        # Acepta el valor solo, "nombre=valor" o el header Cookie completo copiado del navegador
        Cookie              = $(if ($value.Contains('=')) { $value } else { "$name=$value" })
        # Requerido por Jira para POST/PUT con autenticacion por cookie (proteccion XSRF)
        'X-Atlassian-Token' = 'no-check'
    }

    [pscustomobject]@{
        Product          = $Product
        BaseUrl          = $baseUrl
        Email            = $email
        Headers          = $headers
        SubtaskIssueType = Get-ConfigValue $json 'subtaskIssueType'
        TimeoutSec       = [int](Get-ConfigValue $json 'timeoutSeconds' 30)
    }
}

function Get-JiraErrorMessage {
    param($ErrorRecord, [string]$Product = "Jira")
    $status = $null
    try { $status = [int]$ErrorRecord.Exception.Response.StatusCode } catch { }
    $parts = @()
    $detail = if ($ErrorRecord.ErrorDetails) { $ErrorRecord.ErrorDetails.Message }
    if ($detail) {
        try {
            $j = $detail | ConvertFrom-Json
            $parts += @(Get-ConfigValue $j 'errorMessages' @())
            $errors = Get-ConfigValue $j 'errors'
            if ($errors) { $parts += @($errors.PSObject.Properties | ForEach-Object { "$($_.Name): $($_.Value)" }) }
        }
        catch { $parts += $detail }
    }
    if (-not $parts) { $parts += $ErrorRecord.Exception.Message }
    $prefix = switch ($status) {
        401 { 'No autenticado (cookie expirada o invalida, copia una nueva del navegador). ' }
        403 { 'Sin permisos. ' }
        404 { 'No encontrado (revisa la clave o el id). ' }
        default { if ($status) { "HTTP $status. " } else { '' } }
    }
    "${Product}: $prefix$($parts -join ' | ')"
}

function Invoke-JiraApi {
    param($Cfg, [string]$Method = 'GET', [Parameter(Mandatory)][string]$Path, $Body, [hashtable]$Query)
    $uri = $Cfg.BaseUrl + $Path
    if ($Query) {
        $uri += '?' + (($Query.GetEnumerator() | ForEach-Object { "$($_.Key)=$([uri]::EscapeDataString([string]$_.Value))" }) -join '&')
    }
    $json = if ($null -ne $Body) { ConvertTo-Json -InputObject $Body -Depth 30 -Compress }

    if ($Method -ne 'GET' -and $script:DryRun) {
        Write-Log "[DRY-RUN] $Method $Path $json"
        return $null
    }

    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $params = @{ Uri = $uri; Method = $Method; Headers = $Cfg.Headers; TimeoutSec = $Cfg.TimeoutSec; MaximumRedirection = 0 }
    if ($null -ne $json) {
        $params.Body = [Text.Encoding]::UTF8.GetBytes($json)
        $params.ContentType = 'application/json; charset=utf-8'
    }
    # Se muestra la ruta sin el host ni la query (la query puede llevar JQL/CQL largo)
    Write-CommandStart 'Http' "$Method $($Cfg.Product) $Path"
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try { $response = Invoke-RestMethod @params }
    catch {
        $sw.Stop()
        $status = $null
        try { $status = [int]$_.Exception.Response.StatusCode } catch { }
        Write-CommandEnd $false $sw.Elapsed $(if ($status) { "HTTP $status" } else { 'sin respuesta' })
        # Con cookie vencida Jira suele redirigir al login en vez de devolver 401
        if (($status -ge 300 -and $status -lt 400) -or $_.Exception.Message -match "redirect") { throw "$($Cfg.Product): la sesion redirige al login. La cookie esta vencida o es invalida." }
        throw (Get-JiraErrorMessage $_ $Cfg.Product)
    }
    $sw.Stop()
    if ($response -is [string] -and $response.TrimStart().StartsWith('<')) {
        Write-CommandEnd $false $sw.Elapsed 'HTML'
        throw "$($Cfg.Product): se recibio HTML en vez de JSON. La cookie esta vencida o es invalida."
    }
    Write-CommandEnd $true $sw.Elapsed
    $response
}

# Texto plano -> Atlassian Document Format (la API v3 exige ADF en description y comentarios).
# Lineas en blanco separan parrafos; saltos de linea simples se mantienen. Acepta "\n" literal.
function ConvertTo-JiraAdf {
    param([string]$Text)
    $normalized = ($Text -replace '\\n', "`n") -replace "`r`n", "`n"
    $paragraphs = New-Object System.Collections.Generic.List[object]
    foreach ($block in ($normalized -split "`n[ \t]*`n")) {
        $nodes = New-Object System.Collections.Generic.List[object]
        $lines = @($block -split "`n")
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i]) { $nodes.Add(@{ type = 'text'; text = $lines[$i] }) }
            if ($i -lt $lines.Count - 1 -and $nodes.Count -gt 0) { $nodes.Add(@{ type = 'hardBreak' }) }
        }
        if ($nodes.Count -gt 0) { $paragraphs.Add(@{ type = 'paragraph'; content = $nodes.ToArray() }) }
    }
    @{ type = 'doc'; version = 1; content = $paragraphs.ToArray() }
}

function Get-JiraMyself {
    param($Cfg)
    if (-not $script:JiraMyself) {
        $script:JiraMyself = Invoke-JiraApi $Cfg -Path '/rest/api/3/myself'
    }
    $script:JiraMyself
}

function Show-JiraMyself {
    param($Cfg)
    Write-Log "Verificando sesion en $($Cfg.BaseUrl)" -Level Step
    $me = Get-JiraMyself $Cfg
    $mail = Get-ConfigValue $me 'emailAddress' '(oculto)'
    Write-Log "Conectado como $($me.displayName) <$mail> (accountId $($me.accountId))" -Level Ok
    if ($Cfg.Email -and $mail -ne '(oculto)' -and $mail -ne $Cfg.Email) {
        Write-Log "La cookie pertenece a $mail, no a $($Cfg.Email)." -Level Warn
    }
    [ordered]@{ displayName = $me.displayName; email = $mail; accountId = $me.accountId; site = $Cfg.BaseUrl }
}

function Get-JiraIssue {
    param($Cfg, [string]$Key, [string]$Fields = 'summary,status,issuetype,project,subtasks,parent')
    Invoke-JiraApi $Cfg -Path "/rest/api/3/issue/$($Key.Trim().ToUpperInvariant())" -Query @{ fields = $Fields }
}

function Get-JiraSubtaskKeys {
    param($Cfg, [string]$Key)
    @((Get-JiraIssue $Cfg $Key 'subtasks').fields.subtasks | ForEach-Object { $_.key })
}

function Show-JiraSubtasks {
    param($Cfg, [string[]]$Issue)
    if (-not $Issue) { throw 'Falta el ticket (-Issue).' }
    $result = foreach ($key in $Issue) {
        $i = Get-JiraIssue $Cfg $key
        Write-Log "$($i.key) [$($i.fields.issuetype.name) | $($i.fields.status.name)] $($i.fields.summary)" -Level Step
        Write-Log "$($Cfg.BaseUrl)/browse/$($i.key)"
        $subs = @($i.fields.subtasks | ForEach-Object {
                [ordered]@{
                    key      = $_.key
                    type     = Get-ConfigValue $_ 'fields.issuetype.name' ''
                    status   = Get-ConfigValue $_ 'fields.status.name' ''
                    priority = Get-ConfigValue $_ 'fields.priority.name' ''
                    summary  = Get-ConfigValue $_ 'fields.summary' ''
                }
            })
        if ($subs.Count -eq 0) { Write-Log 'Sin subtareas.' -Level Warn }
        else { $subs | ForEach-Object { [pscustomobject]$_ } | Format-Table -AutoSize | Out-Host }
        [ordered]@{
            key = $i.key; summary = $i.fields.summary; status = $i.fields.status.name; type = $i.fields.issuetype.name
            url = "$($Cfg.BaseUrl)/browse/$($i.key)"; subtasks = $subs
        }
    }
    , @($result)
}

function Get-JiraSubtaskTypeId {
    param($Cfg, [string]$ProjectKey)
    $types = @()
    try {
        $meta = Invoke-JiraApi $Cfg -Path "/rest/api/3/issue/createmeta/$ProjectKey/issuetypes" -Query @{ maxResults = 100 }
        $types = @(Get-ConfigValue $meta 'issueTypes' (Get-ConfigValue $meta 'values' @()))
    }
    catch {
        $types = @(Invoke-JiraApi $Cfg -Path '/rest/api/3/issuetype')
    }
    $subtaskTypes = @($types | Where-Object { $_.subtask -eq $true })
    if ($Cfg.SubtaskIssueType) { $subtaskTypes = @($subtaskTypes | Where-Object { $_.name -eq $Cfg.SubtaskIssueType -or $_.id -eq $Cfg.SubtaskIssueType }) }
    if ($subtaskTypes.Count -eq 0) {
        $wanted = if ($Cfg.SubtaskIssueType) { " llamado '$($Cfg.SubtaskIssueType)'" } else { '' }
        throw "El proyecto $ProjectKey no tiene un tipo de subtarea$wanted disponible."
    }
    $subtaskTypes[0].id
}

# 'me' -> usuario de la sesion, email -> busqueda de usuario, otro valor -> accountId.
function Resolve-JiraAccountId {
    param($Cfg, [string]$User)
    if (-not $User) { return $null }
    if ($User -eq 'me') { return (Get-JiraMyself $Cfg).accountId }
    if ($User -match '@') {
        $found = @(Invoke-JiraApi $Cfg -Path '/rest/api/3/user/search' -Query @{ query = $User })
        if ($found.Count -eq 0) { throw "No se encontro el usuario $User en Jira." }
        return $found[0].accountId
    }
    $User
}

# -SummaryFile: un resumen por linea (permite crear varias subtareas por dev-tool.cmd).
function New-JiraSubtask {
    param($Cfg, [string]$Parent, [string[]]$Summary, [string]$Description, [string]$Assignee, [string]$SummaryFile)
    if (-not $Parent) { throw 'Falta el ticket padre (-Issue).' }
    $Summary = @(@($Summary | Where-Object { $_ -and $_.Trim() }) + $(if ($SummaryFile) { Read-ValueFile $SummaryFile 'resumenes' } else { @() }))
    if ($Summary.Count -eq 0) { throw 'Falta el resumen de la subtarea (-Summary o -SummaryFile).' }

    $p = Get-JiraIssue $Cfg $Parent 'project,issuetype,summary'
    if ($p.fields.issuetype.subtask) { throw "$($p.key) ya es una subtarea; Jira no permite subtareas de subtareas." }
    $projectKey = $p.fields.project.key
    $typeId = Get-JiraSubtaskTypeId $Cfg $projectKey
    $accountId = Resolve-JiraAccountId $Cfg $Assignee

    Write-Log "Creando $($Summary.Count) subtarea(s) en $($p.key) - $($p.fields.summary)" -Level Step
    $created = foreach ($s in $Summary) {
        $fields = @{
            project   = @{ key = $projectKey }
            parent    = @{ key = $p.key }
            issuetype = @{ id = $typeId }
            summary   = $s.Trim()
        }
        if ($Description) { $fields.description = ConvertTo-JiraAdf $Description }
        if ($accountId) { $fields.assignee = @{ accountId = $accountId } }

        $res = Invoke-JiraApi $Cfg -Method POST -Path '/rest/api/3/issue' -Body @{ fields = $fields }
        if ($res) {
            Write-Log "$($res.key) creada: $s  ->  $($Cfg.BaseUrl)/browse/$($res.key)" -Level Ok
            [ordered]@{ key = $res.key; summary = $s.Trim(); url = "$($Cfg.BaseUrl)/browse/$($res.key)" }
        }
    }
    , @($created)
}

function Get-JiraFieldList {
    param($Cfg)
    if (-not $script:JiraFields) {
        $script:JiraFields = @(Invoke-JiraApi $Cfg -Path '/rest/api/3/field')
    }
    $script:JiraFields
}

function Show-JiraFields {
    param($Cfg, [string]$Filter)
    $fields = Get-JiraFieldList $Cfg
    if ($Filter) { $fields = @($fields | Where-Object { $_.name -like "*$Filter*" -or $_.id -like "*$Filter*" }) }
    $rows = @($fields | Sort-Object name | ForEach-Object {
            [pscustomobject]@{ Id = $_.id; Nombre = $_.name; Tipo = Get-ConfigValue $_ 'schema.type' ''; Items = Get-ConfigValue $_ 'schema.items' '' }
        })
    $rows | Format-Table -AutoSize | Out-Host
    , @($rows | ForEach-Object { [ordered]@{ id = $_.Id; name = $_.Nombre; type = $_.Tipo; items = $_.Items } })
}

# Acepta el id (customfield_10016, labels) o el nombre visible (Story Points, Etiquetas).
function Resolve-JiraField {
    param($Cfg, [string]$Field)
    $fields = Get-JiraFieldList $Cfg
    $byId = @($fields | Where-Object { $_.id -eq $Field })
    if ($byId.Count -gt 0) { return $byId[0] }
    $byName = @($fields | Where-Object { $_.name -eq $Field })
    if ($byName.Count -eq 1) { return $byName[0] }
    if ($byName.Count -gt 1) { throw "Hay varios campos llamados '$Field': $(($byName | ForEach-Object { $_.id }) -join ', '). Usa el id." }
    throw "No existe el campo '$Field'. Usa la accion Fields para buscarlo."
}

# Convierte el texto ingresado al formato que espera Jira segun el schema del campo.
function ConvertTo-JiraFieldValue {
    param($Cfg, $FieldMeta, [string]$Value)
    $type = Get-ConfigValue $FieldMeta 'schema.type' ''
    $items = Get-ConfigValue $FieldMeta 'schema.items' ''
    $system = Get-ConfigValue $FieldMeta 'schema.system' ''
    $custom = Get-ConfigValue $FieldMeta 'schema.custom' ''
    $list = @($Value.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ })

    switch ($type) {
        'string' {
            if ($system -in @('description', 'environment') -or $custom -match 'textarea') { return ConvertTo-JiraAdf $Value }
            return $Value
        }
        'number' { return [double]::Parse($Value, [Globalization.CultureInfo]::InvariantCulture) }
        'option' { return @{ value = $Value } }
        'user' { return @{ accountId = (Resolve-JiraAccountId $Cfg $Value) } }
        { $_ -in @('priority', 'resolution', 'version', 'component', 'securitylevel') } { return @{ name = $Value } }
        'array' {
            $converted = switch ($items) {
                'string' { $list }
                'option' { $list | ForEach-Object { @{ value = $_ } } }
                'user' { $list | ForEach-Object { @{ accountId = (Resolve-JiraAccountId $Cfg $_) } } }
                default { $list | ForEach-Object { @{ name = $_ } } }
            }
            return , @($converted)
        }
        default { return $Value }
    }
}

# Issue = solo los tickets indicados; Subtasks = sus subtareas; All = tickets + subtareas.
function Resolve-JiraTargets {
    param($Cfg, [string[]]$Issue, [string]$Target = 'Issue')
    if (-not $Issue) { throw 'Falta el ticket (-Issue).' }
    if ($Target -notin @('Issue', 'Subtasks', 'All')) { throw "-Target debe ser Issue, Subtasks o All." }
    $keys = foreach ($key in $Issue) {
        $k = $key.Trim().ToUpperInvariant()
        if ($Target -in @('Issue', 'All')) { $k }
        if ($Target -in @('Subtasks', 'All')) { Get-JiraSubtaskKeys $Cfg $k }
    }
    $keys = @($keys | Select-Object -Unique)
    if ($keys.Count -eq 0) { throw 'No hay tickets sobre los que operar (el ticket no tiene subtareas?).' }
    $keys
}

function Set-JiraField {
    param($Cfg, [string[]]$Issue, [string]$Field, [string]$Value, [string]$ValueJson, [string]$Target = 'Issue')
    if (-not $Field) { throw 'Falta el campo (-Field).' }
    if (-not $Value -and -not $ValueJson) { throw "Falta el valor (-Value). Para vaciar el campo usa -ValueJson 'null'." }
    $meta = Resolve-JiraField $Cfg $Field
    if ($meta.id -eq 'status') { throw 'El estado no se edita como campo: se cambia con una transicion del workflow.' }

    # Asignaciones explicitas para que un array de un elemento no se desenrolle a escalar
    if ($ValueJson) {
        $converted = ConvertFrom-Json -InputObject $ValueJson
        if ($ValueJson.TrimStart().StartsWith('[')) { $converted = @($converted) }
    }
    else {
        $converted = ConvertTo-JiraFieldValue $Cfg $meta $Value
    }
    $keys = Resolve-JiraTargets $Cfg $Issue $Target
    Write-Log "Actualizando '$($meta.name)' ($($meta.id)) en $($keys -join ', ')" -Level Step
    foreach ($key in $keys) {
        [void](Invoke-JiraApi $Cfg -Method PUT -Path "/rest/api/3/issue/$key" -Body @{ fields = @{ $meta.id = $converted } })
        Write-Log "$key actualizado." -Level Ok
    }
    [ordered]@{ field = $meta.id; fieldName = $meta.name; issues = @($keys) }
}

function Add-JiraComment {
    param($Cfg, [string[]]$Issue, [string]$Comment, [string]$Target = 'Issue')
    if (-not $Comment) { throw 'Falta el comentario (-Comment).' }
    $keys = Resolve-JiraTargets $Cfg $Issue $Target
    Write-Log "Comentando en $($keys -join ', ')" -Level Step
    $body = @{ body = (ConvertTo-JiraAdf $Comment) }
    $done = foreach ($key in $keys) {
        $res = Invoke-JiraApi $Cfg -Method POST -Path "/rest/api/3/issue/$key/comment" -Body $body
        if ($res) {
            $url = "$($Cfg.BaseUrl)/browse/${key}?focusedCommentId=$($res.id)"
            Write-Log "Comentario agregado en $key  ->  $url" -Level Ok
            [ordered]@{ issue = $key; commentId = $res.id; url = $url }
        }
    }
    , @($done)
}

# ---------- Registro de comandos ----------

$jiraTarget = { New-DevToolParam Target -Values Issue, Subtasks, All -Default 'Issue' -Help 'Issue = los tickets indicados, Subtasks = sus subtareas, All = ambos' }
Register-DevToolCommand 'Jira' 'Jira Cloud: subtareas, campos y comentarios (cookie de sesion)' -Group 'Atlassian' -Menu { Show-JiraMenu $ctx } -Actions @(
    New-DevToolAction 'Me' 'Verifica la sesion (cookie)' `
        -Run { param($p, $ctx) Show-JiraMyself (Get-JiraConfig $ctx.JiraConfigPath) }
    New-DevToolAction 'Subtasks' 'Ticket y sus subtareas' -Params @(
        New-DevToolParam Issue -Type 'string[]' -Required -Help 'Clave(s): PROJ-1,PROJ-2'
    ) -Run { param($p, $ctx) Show-JiraSubtasks (Get-JiraConfig $ctx.JiraConfigPath) $p.Issue }
    New-DevToolAction 'Fields' 'Busca campos por id o nombre (para UpdateField)' -Params @(
        New-DevToolParam Filter -Help 'Texto a buscar en id o nombre'
    ) -Run { param($p, $ctx) Show-JiraFields (Get-JiraConfig $ctx.JiraConfigPath) $p.Filter }
    New-DevToolAction 'CreateSubtask' 'Crea una o varias subtareas' -Effect write -Params @(
        New-DevToolParam Issue -Required -Help 'Ticket padre'
        New-DevToolParam Summary -Type 'string[]' -NoSplit -Help 'Resumen (desde PowerShell admite varios)'
        New-DevToolParam SummaryFile -Help 'Archivo con un resumen por linea'
        New-DevToolParam Description -Help 'Descripcion (\n = salto de linea)'
        New-DevToolParam Assignee -Help 'me, email o accountId'
    ) -Run { param($p, $ctx) New-JiraSubtask (Get-JiraConfig $ctx.JiraConfigPath) $p.Issue $p.Summary $p.Description $p.Assignee -SummaryFile $p.SummaryFile }
    New-DevToolAction 'UpdateField' 'Actualiza un campo' -Effect write -Params @(
        New-DevToolParam Issue -Type 'string[]' -Required -Help 'Clave(s)'
        New-DevToolParam Field -Required -Help 'Id o nombre del campo'
        New-DevToolParam Value -Help 'Valor (listas separadas por coma)'
        New-DevToolParam ValueJson -Help 'Valor JSON exacto ("null" vacia el campo)'
        (& $jiraTarget)
    ) -Run { param($p, $ctx) Set-JiraField (Get-JiraConfig $ctx.JiraConfigPath) $p.Issue $p.Field $p.Value $p.ValueJson $p.Target }
    New-DevToolAction 'Comment' 'Agrega un comentario' -Effect write -Params @(
        New-DevToolParam Issue -Type 'string[]' -Required -Help 'Clave(s)'
        New-DevToolParam Comment -Required -Help 'Texto (\n = salto de linea)'
        (& $jiraTarget)
    ) -Run { param($p, $ctx) Add-JiraComment (Get-JiraConfig $ctx.JiraConfigPath) $p.Issue $p.Comment $p.Target }
)
