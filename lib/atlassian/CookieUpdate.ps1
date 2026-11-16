# Actualizar la cookie (SetCookie): validarla y guardarla; acciones SetCookie/Cookie de Jira y Confluence.

# Cookie en texto: -Cookie, el portapapeles o (solo en modo interactivo) un prompt que no la muestra.
function Read-AtlassianCookieInput($Cfg, [string]$Cookie, [switch]$FromClipboard) {
    if ($Cookie) { return $Cookie }
    if ($FromClipboard) {
        $Cookie = [string](Get-Clipboard -Raw)
        if (-not $Cookie) { throw (New-UsageError 'El portapapeles esta vacio: copia la cookie del navegador y vuelve a intentar.') }
        Write-Log 'Cookie tomada del portapapeles.'
        return $Cookie
    }
    Assert-Interactive 'Pedir la cookie' 'Pasala con -Cookie "<valor>" o -FromClipboard.'
    Write-Host ''
    Write-Host '   Como obtenerla: abre Jira en el navegador (con tu sesion iniciada) > F12 > Application (Chrome/Edge)' -ForegroundColor DarkGray
    Write-Host "   o Storage (Firefox) > Cookies > $($Cfg.BaseUrl) > copia el valor de '$($Cfg.CookieName)'." -ForegroundColor DarkGray
    $secure = Read-Host "Pega la cookie '$($Cfg.CookieName)' (no se muestra)" -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

# Prueba el token contra Atlassian antes de guardarlo; devuelve el nombre del usuario conectado.
function Test-AtlassianCookieLogin($Cfg, [string]$Token, $ExpiresAt) {
    $test = [pscustomobject]@{
        Product = $Cfg.Product; BaseUrl = $Cfg.BaseUrl; TimeoutSec = $Cfg.TimeoutSec; CookieExpiresAt = $ExpiresAt
        Headers = @{ Accept = 'application/json'; 'X-Atlassian-Token' = 'no-check'; Cookie = "$($Cfg.CookieName)=$Token" }
    }
    $path = if ($Cfg.Product -eq 'Confluence') { '/wiki/rest/api/user/current' } else { '/rest/api/3/myself' }
    try { $me = Invoke-JiraApi $test -Path $path }
    catch { throw (New-DevToolError "La cookie nueva no funciona: $($_.Exception.Message -replace ' Actualizala con:.*$', '') No se guardo nada." 'COOKIE_INVALID') }
    Write-Log "Cookie valida: conectado como $($me.displayName)" -Level Ok
    $me.displayName
}

# Guarda el token en la variable de entorno de usuario. Devuelve donde quedo.
function Save-AtlassianCookieEnv([string]$VarName, [string]$Token) {
    $storedIn = "variable de entorno de usuario $VarName"
    if ($script:DryRun) { Write-Log "[DRY-RUN] Se actualizaria $storedIn"; return $storedIn }
    # Sin Set-EnvVariable: ese registra el valor en pantalla y en el log
    $key = Open-EnvRegistryKey -Scope 'User' -Writable $true
    try { $key.SetValue($VarName, $Token, [Microsoft.Win32.RegistryValueKind]::String) } finally { $key.Close() }
    Set-Item "Env:$VarName" $Token
    Send-EnvironmentChange
    Write-Log "Cookie guardada en la $storedIn." -Level Ok
    $storedIn
}

# Valor literal en el JSON: se reemplaza en este archivo y en los relacionados que tenian la misma cookie.
function Save-AtlassianCookieFiles($Cfg, [string]$Token, [string[]]$RelatedConfigPaths) {
    $old = $Cfg.CookieLiteral
    $files = @($Cfg.ConfigPath) + @($RelatedConfigPaths | Where-Object { $_ -and (Test-Path $_) -and (Resolve-Path $_).Path -ne $Cfg.ConfigPath })
    $cookieLine = [regex]'("cookie"\s*:\s*")[^"]*"'
    $updated = @()
    foreach ($f in $files) {
        $isMain = (Resolve-Path $f).Path -eq $Cfg.ConfigPath
        $current = [string](Get-ConfigValue (Read-JsonFile $f) 'cookie' '')
        # Los otros archivos solo se tocan si tenian exactamente la misma cookie literal
        if (-not $isMain -and (-not $old -or $current -ne $old)) { continue }
        if (-not $script:DryRun) {
            $text = [IO.File]::ReadAllText($f)
            $new = $cookieLine.Replace($text, { param($m) $m.Groups[1].Value + $Token + '"' }, 1)
            [IO.File]::WriteAllText($f, $new, (New-Object Text.UTF8Encoding $false))
        }
        $updated += (Split-Path $f -Leaf)
    }
    $storedIn = "archivo(s) $($updated -join ', ')"
    Write-Log "$(if ($script:DryRun) { '[DRY-RUN] Se actualizaria' } else { 'Cookie guardada en' }) $storedIn." -Level Ok
    $storedIn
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

    $raw = Read-AtlassianCookieInput $cfg $Cookie -FromClipboard:$FromClipboard
    $token = ConvertTo-AtlassianToken $raw $cfg.CookieName
    if (-not $token) { throw (New-UsageError "No se encontro el valor de '$($cfg.CookieName)' en lo que pegaste. Copia solo el valor de esa cookie.") }
    $info = Get-AtlassianCookieInfo $token
    if ($info.Expired) {
        throw (New-UsageError "La cookie que pegaste ya esta vencida (vencio el $($info.ExpiresAt.ToLocalTime().ToString('yyyy-MM-dd HH:mm'))). Recarga Jira en el navegador y copia la nueva.")
    }

    $user = if ($NoVerify) { $null } else { Test-AtlassianCookieLogin $cfg $token $info.ExpiresAt }
    $storedIn = if ($cfg.CookieVar) { Save-AtlassianCookieEnv $cfg.CookieVar $token } else { Save-AtlassianCookieFiles $cfg $token $RelatedConfigPaths }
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
