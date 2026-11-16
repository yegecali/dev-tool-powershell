# Operaciones sobre Jira Cloud (REST API v3): subtareas, campos y comentarios.
# Autenticacion por cookie de sesion del navegador (tenant.session.token). Esta capa (config + HTTP) la
# comparte Confluence: mismo sitio atlassian.net y misma cookie.

$script:JiraMyself = $null
$script:JiraFields = $null

# ---------- Cookie de sesion ----------
# La cookie tenant.session.token es un JWT: su campo "exp" dice cuando vence. Eso permite avisar que esta
# vencida sin llamar a Jira, y mostrar cuanto le queda (Doctor, Jira Me).

# Extrae el valor de la cookie de lo que pegue la persona: el valor solo, "nombre=valor", el header Cookie
# completo o una linea de curl copiada de las DevTools.
function ConvertTo-AtlassianToken([string]$Value, [string]$CookieName = 'tenant.session.token') {
    $v = "$Value".Trim().Trim('"', "'")
    if (-not $v) { return $null }
    $m = [regex]::Match($v, "(?i)$([regex]::Escape($CookieName))=([^;\s'`"]+)")
    if ($m.Success) { return $m.Groups[1].Value }
    $v = $v -replace '^(?i)cookie:\s*', ''
    if ($v -match '[;=\s]') { return $null }   # otro formato de header sin la cookie buscada
    $v
}

# Vencimiento de la cookie (si es un JWT); $null si no se puede leer.
function Get-AtlassianCookieInfo([string]$Token) {
    $info = [pscustomobject]@{ IsJwt = $false; ExpiresAt = $null; Expired = $false }
    $parts = "$Token".Split('.')
    if ($parts.Count -ne 3) { return $info }
    try {
        $payload = (New-Object Text.UTF8Encoding $false).GetString((ConvertFrom-Base64Text $parts[1])) | ConvertFrom-Json
        $info.IsJwt = $true
        $exp = Get-ConfigValue $payload 'exp'
        if ($null -ne $exp -and "$exp" -match '^\d+') {
            $info.ExpiresAt = [DateTimeOffset]::FromUnixTimeSeconds([long][double]$exp)
            $info.Expired = $info.ExpiresAt -le [DateTimeOffset]::UtcNow
        }
    }
    catch { }
    $info
}

# Error con codigo para que el punto de entrada (y un agente) sepa que la cookie esta vencida o falta.
function New-CookieError([string]$Product, [string]$Message, [string]$Code = 'COOKIE_EXPIRED') {
    New-DevToolError "${Product}: $Message Actualizala con: dev-tool $Product SetCookie -FromClipboard" $Code
}

function Get-JiraConfig {
    param([Parameter(Mandatory)][string]$Path, [string]$Product = "Jira", [switch]$AllowMissingCookie)
    $json = Read-JsonFile $Path
    $file = Split-Path $Path -Leaf
    $baseUrl = (Get-ConfigValue $json 'baseUrl' '').TrimEnd('/')
    if ($baseUrl -notmatch '^https?://') { throw "${file}: 'baseUrl' invalido (ej. https://miempresa.atlassian.net)." }
    $email = Get-ConfigValue $json 'email' ''

    $name = Get-ConfigValue $json 'cookieName' 'tenant.session.token'
    $configured = [string](Get-ConfigValue $json 'cookie' '')
    # Si la cookie viene de una variable (%JIRA_SESSION_TOKEN%), SetCookie actualiza esa variable
    $cookieVar = if ($configured -match '^\s*%([^%]+)%\s*$') { $Matches[1] } else { $null }
    $value = [Environment]::ExpandEnvironmentVariables($configured).Trim()
    $missing = -not $value -or $value -match '^%.+%$'
    if ($missing -and -not $AllowMissingCookie) {
        $where = if ($cookieVar) { " (la variable de entorno $cookieVar no esta definida)" } else { '' }
        throw (New-CookieError $Product "falta la cookie '$name' en $file$where." 'COOKIE_MISSING')
    }
    $token = if ($missing) { $null } else { ConvertTo-AtlassianToken $value $name }
    $info = if ($token) { Get-AtlassianCookieInfo $token } else { $null }
    $headers = @{
        Accept              = 'application/json'
        # Si se configuro el header Cookie completo se envia tal cual; si no, nombre=valor
        Cookie              = $(if ($missing) { $null } elseif ($value.Contains('=')) { $value } else { "$name=$value" })
        # Requerido por Jira para POST/PUT con autenticacion por cookie (proteccion XSRF)
        'X-Atlassian-Token' = 'no-check'
    }

    [pscustomobject]@{
        Product          = $Product
        ConfigPath       = (Resolve-Path $Path).Path
        BaseUrl          = $baseUrl
        Email            = $email
        Headers          = $headers
        CookieName       = $name
        CookieVar        = $cookieVar
        CookieLiteral    = $(if (-not $cookieVar) { $configured } else { $null })
        CookieExpiresAt  = $(if ($info) { $info.ExpiresAt } else { $null })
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
        403 { 'Sin permisos. ' }
        404 { 'No encontrado (revisa la clave o el id). ' }
        default { if ($status) { "HTTP $status. " } else { '' } }
    }
    "${Product}: $prefix$($parts -join ' | ')"
}

function Invoke-JiraApi {
    param($Cfg, [string]$Method = 'GET', [Parameter(Mandatory)][string]$Path, $Body, [hashtable]$Query)
    if (-not $Cfg.Headers.Cookie) {
        throw (New-CookieError $Cfg.Product 'no hay cookie de sesion configurada.' 'COOKIE_MISSING')
    }
    # Cookie vencida segun su propio "exp": se avisa sin llamar a Atlassian
    $expiresAt = if ($Cfg.PSObject.Properties['CookieExpiresAt']) { $Cfg.CookieExpiresAt } else { $null }
    if ($expiresAt -and $expiresAt -le [DateTimeOffset]::UtcNow) {
        throw (New-CookieError $Cfg.Product "la cookie de sesion esta vencida (vencio el $($expiresAt.ToLocalTime().ToString('yyyy-MM-dd HH:mm')))." )
    }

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
        # Cookie vencida: Atlassian responde 401 o redirige al login en vez de devolver JSON
        if ($status -eq 401) { throw (New-CookieError $Cfg.Product 'la cookie de sesion esta vencida o es invalida (HTTP 401).') }
        if (($status -ge 300 -and $status -lt 400) -or $_.Exception.Message -match 'redirect') {
            throw (New-CookieError $Cfg.Product 'la cookie de sesion esta vencida o es invalida (Atlassian redirige al login).')
        }
        throw (Get-JiraErrorMessage $_ $Cfg.Product)
    }
    $sw.Stop()
    if ($response -is [string] -and $response.TrimStart().StartsWith('<')) {
        Write-CommandEnd $false $sw.Elapsed 'HTML'
        throw (New-CookieError $Cfg.Product 'la cookie de sesion esta vencida o es invalida (se recibio la pagina de login).')
    }
    Write-CommandEnd $true $sw.Elapsed
    $response
}

# Guarda una cookie nueva: la valida contra Atlassian (salvo -NoVerify) y la escribe donde la lee la config:
# la variable de entorno de usuario (%JIRA_SESSION_TOKEN%) o, si el JSON tiene el valor literal, el propio
# archivo (y los demas archivos de config que tenian la misma cookie, p.ej. confluence.json).
function Update-AtlassianCookie {
    param(
        [Parameter(Mandatory)][string]$ConfigPath, [string]$Product = 'Jira', [string]$Cookie,
        [switch]$FromClipboard, [switch]$NoVerify, [string[]]$RelatedConfigPaths = @()
    )
    $cfg = Get-JiraConfig $ConfigPath $Product -AllowMissingCookie
    Write-Log "Actualizar la cookie de sesion de Atlassian ($($cfg.BaseUrl))" -Level Step

    if (-not $Cookie -and $FromClipboard) {
        $Cookie = [string](Get-Clipboard -Raw)
        if (-not $Cookie) { throw (New-UsageError 'El portapapeles esta vacio: copia la cookie del navegador y vuelve a intentar.') }
        Write-Log 'Cookie tomada del portapapeles.'
    }
    if (-not $Cookie) {
        Assert-Interactive 'Pedir la cookie' 'Pasala con -Cookie "<valor>" o -FromClipboard.'
        Write-Host ''
        Write-Host '   Como obtenerla: abre Jira en el navegador (con tu sesion iniciada) > F12 > Application (Chrome/Edge)' -ForegroundColor DarkGray
        Write-Host "   o Storage (Firefox) > Cookies > $($cfg.BaseUrl) > copia el valor de '$($cfg.CookieName)'." -ForegroundColor DarkGray
        $secure = Read-Host "Pega la cookie '$($cfg.CookieName)' (no se muestra)" -AsSecureString
        $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
        try { $Cookie = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
        finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
    }

    $token = ConvertTo-AtlassianToken $Cookie $cfg.CookieName
    if (-not $token) { throw (New-UsageError "No se encontro el valor de '$($cfg.CookieName)' en lo que pegaste. Copia solo el valor de esa cookie.") }
    $info = Get-AtlassianCookieInfo $token
    if ($info.Expired) {
        throw (New-UsageError "La cookie que pegaste ya esta vencida (vencio el $($info.ExpiresAt.ToLocalTime().ToString('yyyy-MM-dd HH:mm'))). Recarga Jira en el navegador y copia la nueva.")
    }

    $user = $null
    if (-not $NoVerify) {
        $test = [pscustomobject]@{
            Product = $cfg.Product; BaseUrl = $cfg.BaseUrl; TimeoutSec = $cfg.TimeoutSec; CookieExpiresAt = $info.ExpiresAt
            Headers = @{ Accept = 'application/json'; 'X-Atlassian-Token' = 'no-check'; Cookie = "$($cfg.CookieName)=$token" }
        }
        $path = if ($Product -eq 'Confluence') { '/wiki/rest/api/user/current' } else { '/rest/api/3/myself' }
        try { $me = Invoke-JiraApi $test -Path $path }
        catch { throw (New-DevToolError "La cookie nueva no funciona: $($_.Exception.Message -replace ' Actualizala con:.*$', '') No se guardo nada." 'COOKIE_INVALID') }
        $user = $me.displayName
        Write-Log "Cookie valida: conectado como $user" -Level Ok
    }

    $scope = 'User'
    if ($cfg.CookieVar) {
        $storedIn = "variable de entorno de usuario $($cfg.CookieVar)"
        if ($script:DryRun) { Write-Log "[DRY-RUN] Se actualizaria $storedIn" }
        else {
            # Sin Set-EnvVariable: ese registra el valor en pantalla y en el log
            $key = Open-EnvRegistryKey -Scope $scope -Writable $true
            try { $key.SetValue($cfg.CookieVar, $token, [Microsoft.Win32.RegistryValueKind]::String) } finally { $key.Close() }
            Set-Item "Env:$($cfg.CookieVar)" $token
            Send-EnvironmentChange
            Write-Log "Cookie guardada en la $storedIn." -Level Ok
        }
    }
    else {
        # Valor literal en el JSON: se reemplaza en este archivo y en los relacionados que tenian la misma cookie
        $old = $cfg.CookieLiteral
        $files = @($cfg.ConfigPath) + @($RelatedConfigPaths | Where-Object { $_ -and (Test-Path $_) -and (Resolve-Path $_).Path -ne $cfg.ConfigPath })
        $cookieLine = [regex]'("cookie"\s*:\s*")[^"]*"'
        $updated = @()
        foreach ($f in $files) {
            $isMain = (Resolve-Path $f).Path -eq $cfg.ConfigPath
            $current = [string](Get-ConfigValue (Read-JsonFile $f) 'cookie' '')
            # Los otros archivos solo se tocan si tenian exactamente la misma cookie literal
            if (-not $isMain -and (-not $old -or $current -ne $old)) { continue }
            if (-not $script:DryRun) {
                $text = [IO.File]::ReadAllText($f)
                $new = $cookieLine.Replace($text, { param($m) $m.Groups[1].Value + $token + '"' }, 1)
                [IO.File]::WriteAllText($f, $new, (New-Object Text.UTF8Encoding $false))
            }
            $updated += (Split-Path $f -Leaf)
        }
        $storedIn = "archivo(s) $($updated -join ', ')"
        Write-Log "$(if ($script:DryRun) { '[DRY-RUN] Se actualizaria' } else { 'Cookie guardada en' }) $storedIn." -Level Ok
    }
    if ($info.ExpiresAt) { Write-Log "La cookie vence el $($info.ExpiresAt.ToLocalTime().ToString('yyyy-MM-dd HH:mm')) ($(Format-RelativeTime ($info.ExpiresAt - [DateTimeOffset]::UtcNow)))." }
    $script:JiraMyself = $null

    [ordered]@{
        product   = $Product
        storedIn  = $storedIn
        verified  = (-not $NoVerify)
        user      = $user
        expiresAt = $(if ($info.ExpiresAt) { $info.ExpiresAt.ToString('o') } else { $null })
        dryRun    = [bool]$script:DryRun
    }
}

# Estado de la cookie sin red (para Doctor y Jira Me): definida, vencida, cuanto le queda.
function Get-AtlassianCookieStatus([string]$ConfigPath, [string]$Product = 'Jira') {
    try { $cfg = Get-JiraConfig $ConfigPath $Product -AllowMissingCookie } catch { return [ordered]@{ status = 'error'; detail = $_.Exception.Message } }
    if (-not $cfg.Headers.Cookie) { return [ordered]@{ status = 'missing'; detail = 'No hay cookie configurada'; expiresAt = $null } }
    if (-not $cfg.CookieExpiresAt) { return [ordered]@{ status = 'unknown'; detail = 'Definida (no se puede leer su vencimiento)'; expiresAt = $null } }
    $left = $cfg.CookieExpiresAt - [DateTimeOffset]::UtcNow
    $when = $cfg.CookieExpiresAt.ToLocalTime().ToString('yyyy-MM-dd HH:mm')
    $status = if ($left.TotalSeconds -le 0) { 'expired' } elseif ($left.TotalHours -lt 24) { 'expiring' } else { 'ok' }
    $detail = switch ($status) {
        'expired' { "Vencida desde el $when" }
        'expiring' { "Vence pronto: $when ($(Format-RelativeTime $left))" }
        default { "Vigente hasta el $when ($(Format-RelativeTime $left))" }
    }
    [ordered]@{ status = $status; detail = $detail; expiresAt = $cfg.CookieExpiresAt.ToString('o') }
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
    if ($Cfg.CookieExpiresAt) {
        $left = $Cfg.CookieExpiresAt - [DateTimeOffset]::UtcNow
        Write-Log "La cookie vence el $($Cfg.CookieExpiresAt.ToLocalTime().ToString('yyyy-MM-dd HH:mm')) ($(Format-RelativeTime $left))." -Level $(if ($left.TotalHours -lt 24) { 'Warn' } else { 'Info' })
    }
    [ordered]@{
        displayName = $me.displayName; email = $mail; accountId = $me.accountId; site = $Cfg.BaseUrl
        cookieExpiresAt = $(if ($Cfg.CookieExpiresAt) { $Cfg.CookieExpiresAt.ToString('o') } else { $null })
    }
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
# Acciones de cookie, compartidas por Jira y Confluence (misma cookie del sitio atlassian.net)
function New-CookieActions([string]$Product) {
    New-DevToolAction 'SetCookie' 'Actualiza la cookie de sesion: la valida contra Atlassian y la guarda (variable de usuario o config)' -Effect write -Params @(
        New-DevToolParam Cookie -Secret -Help 'Valor de tenant.session.token (o el header Cookie / linea de curl completos)'
        New-DevToolParam FromClipboard -Type switch -Help 'Tomar la cookie del portapapeles'
        New-DevToolParam NoVerify -Type switch -Help 'Guardar sin validar contra Atlassian'
    ) -Examples @("dev-tool $Product SetCookie -FromClipboard", "dev-tool $Product SetCookie -Cookie `"eyJ...`"") -Run ([scriptblock]::Create(@"
        param(`$p, `$ctx)
        `$main = if ('$Product' -eq 'Confluence') { `$ctx.ConfluenceConfigPath } else { `$ctx.JiraConfigPath }
        `$other = if ('$Product' -eq 'Confluence') { `$ctx.JiraConfigPath } else { `$ctx.ConfluenceConfigPath }
        Update-AtlassianCookie -ConfigPath `$main -Product '$Product' -Cookie `$p.Cookie -FromClipboard:`$p.FromClipboard -NoVerify:`$p.NoVerify -RelatedConfigPaths @(`$other)
"@))
    New-DevToolAction 'Cookie' 'Estado de la cookie sin usar la red: definida, vigente o vencida y cuando vence' -Run ([scriptblock]::Create(@"
        param(`$p, `$ctx)
        `$path = if ('$Product' -eq 'Confluence') { `$ctx.ConfluenceConfigPath } else { `$ctx.JiraConfigPath }
        `$s = Get-AtlassianCookieStatus `$path '$Product'
        `$level = switch (`$s.status) { 'ok' { 'Ok' } 'unknown' { 'Info' } default { 'Warn' } }
        Write-Log "Cookie de ${Product}: `$(`$s.detail)" -Level `$level
        if (`$s.status -in 'expired', 'missing', 'expiring') { Write-Log 'Actualizala con: dev-tool $Product SetCookie -FromClipboard' }
        `$s
"@))
}

Register-DevToolCommand 'Jira' 'Jira Cloud: subtareas, campos y comentarios (cookie de sesion)' -Group 'Atlassian' -Menu { Show-JiraMenu $ctx } -Actions @(
    New-DevToolAction 'Me' 'Verifica la sesion (cookie) y muestra cuando vence' `
        -Run { param($p, $ctx) Show-JiraMyself (Get-JiraConfig $ctx.JiraConfigPath) }
    (New-CookieActions 'Jira')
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
