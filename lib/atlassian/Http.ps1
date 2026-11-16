# Configuracion y capa HTTP de Atlassian (Jira y Confluence): cookie, errores y cookie vencida.

$script:JiraMyself = $null

$script:JiraFields = $null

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
    # Windows PowerShell no siempre llena ErrorDetails: el motivo que manda Atlassian esta en el cuerpo
    if (-not $detail) {
        try {
            $stream = $ErrorRecord.Exception.Response.GetResponseStream()
            if ($stream.CanSeek) { [void]$stream.Seek(0, 'Begin') }
            $detail = (New-Object IO.StreamReader($stream)).ReadToEnd()
        }
        catch { }
    }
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

# Windows PowerShell 5.1 descarta el header Cookie pasado en -Headers (usa su propio contenedor de cookies, vacio):
# Atlassian recibia la peticion sin sesion (401, o datos de acceso anonimo si el sitio lo permite). Las cookies
# del header ("a=1; b=2") van en el contenedor de una WebSession para el host del sitio.
function New-AtlassianWebSession($Cfg) {
    $session = New-Object Microsoft.PowerShell.Commands.WebRequestSession
    $siteHost = ([uri]$Cfg.BaseUrl).Host
    foreach ($pair in "$($Cfg.Headers.Cookie)" -split ';') {
        $kv = $pair.Trim() -split '=', 2
        if ($kv.Count -ne 2 -or -not $kv[0]) { continue }
        $session.Cookies.Add((New-Object Net.Cookie($kv[0].Trim(), $kv[1].Trim(), '/', $siteHost)))
    }
    $session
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
    $session = New-AtlassianWebSession $Cfg
    $headers = @{}
    foreach ($h in $Cfg.Headers.GetEnumerator()) { if ($h.Key -ne 'Cookie') { $headers[$h.Key] = $h.Value } }
    $params = @{ Uri = $uri; Method = $Method; Headers = $headers; WebSession = $session; TimeoutSec = $Cfg.TimeoutSec; MaximumRedirection = 0 }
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
