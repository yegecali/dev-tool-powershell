# Cookie de sesion de Atlassian (tenant.session.token, compartida por Jira y Confluence).
# Es un JWT: su campo exp permite saber sin red si esta vencida.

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
