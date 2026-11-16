# Utilidades de codificacion: URL encode/decode, Base64 encode/decode y hashes (hex/base64, HMAC opcional).
# El resultado se emite al pipeline (se puede capturar: $b64 = dev-tool Util B64Encode -Text hola).

function Get-TextEncoding([string]$Name) {
    switch ($Name) {
        { $_ -in @('', 'UTF8', 'UTF-8') } { return New-Object Text.UTF8Encoding $false }
        'ASCII' { return [Text.Encoding]::ASCII }
        { $_ -in @('Unicode', 'UTF16', 'UTF-16') } { return [Text.Encoding]::Unicode }
        { $_ -in @('Latin1', 'ISO-8859-1') } { return [Text.Encoding]::GetEncoding('ISO-8859-1') }
        default { return [Text.Encoding]::GetEncoding($Name) }
    }
}

# Bytes de entrada: -InputFile (bytes tal cual) o -Text (con la codificacion indicada).
function Get-InputBytes {
    param([string]$Text, [string]$InputFile, [string]$Encoding)
    if ($InputFile) {
        if (-not (Test-Path $InputFile -PathType Leaf)) { throw "No existe el archivo: $InputFile" }
        return , [IO.File]::ReadAllBytes((Resolve-Path $InputFile).Path)
    }
    if ($null -eq $Text -or $Text -eq '') { throw 'Falta la entrada: usa -Text "..." o -InputFile <archivo> (o envialo por pipeline).' }
    , (Get-TextEncoding $Encoding).GetBytes($Text)
}

function Get-InputText {
    param([string]$Text, [string]$InputFile, [string]$Encoding)
    if ($InputFile) { return (Get-TextEncoding $Encoding).GetString((Get-InputBytes -InputFile $InputFile)).Trim() }
    if ($null -eq $Text -or $Text -eq '') { throw 'Falta la entrada: usa -Text "..." o -InputFile <archivo> (o envialo por pipeline).' }
    $Text
}

function ConvertTo-Base64Text([byte[]]$Bytes, [switch]$UrlSafe) {
    $b64 = [Convert]::ToBase64String($Bytes)
    if ($UrlSafe) { $b64 = $b64.TrimEnd('=').Replace('+', '-').Replace('/', '_') }
    $b64
}

# Acepta Base64 normal o URL-safe, con o sin relleno '=' y con saltos de linea.
function ConvertFrom-Base64Text([string]$Value) {
    $clean = ($Value -replace '\s', '').Replace('-', '+').Replace('_', '/')
    switch ($clean.Length % 4) { 2 { $clean += '==' } 3 { $clean += '=' } 1 { throw 'Base64 invalido: la longitud no es valida.' } }
    try { , [Convert]::FromBase64String($clean) }
    catch { throw "Base64 invalido: $($_.Exception.Message)" }
}

# Escribe el resultado: al pipeline, y opcionalmente al portapapeles o a un archivo.
function Write-UtilResult {
    param([string]$Value, [switch]$Copy, [string]$OutFile)
    if ($OutFile) {
        [IO.File]::WriteAllText($OutFile, $Value, (New-Object Text.UTF8Encoding $false))
        Write-Log "Guardado en $OutFile" -Level Ok
    }
    if ($Copy) { Set-Clipboard -Value $Value; Write-Log 'Copiado al portapapeles.' -Level Ok }
    Write-Output $Value
}

function Invoke-UrlEncode {
    param([string]$Text, [string]$InputFile, [switch]$Form, [switch]$Copy, [string]$OutFile)
    $value = Get-InputText $Text $InputFile 'UTF8'
    # RFC 3986 (espacio -> %20) por defecto; -Form usa application/x-www-form-urlencoded (espacio -> +)
    $result = if ($Form) { [Net.WebUtility]::UrlEncode($value) }
    else { -join (0..([math]::Ceiling($value.Length / 30000) - 1) | ForEach-Object { [uri]::EscapeDataString($value.Substring($_ * 30000, [math]::Min(30000, $value.Length - $_ * 30000))) }) }
    Write-Log "URL encode ($(if ($Form) { 'form, espacio = +' } else { 'RFC 3986, espacio = %20' }))" -Level Step
    Write-UtilResult $result -Copy:$Copy -OutFile $OutFile
}

function Invoke-UrlDecode {
    param([string]$Text, [string]$InputFile, [switch]$Copy, [string]$OutFile)
    $value = Get-InputText $Text $InputFile 'UTF8'
    Write-Log 'URL decode' -Level Step
    Write-UtilResult ([Net.WebUtility]::UrlDecode($value)) -Copy:$Copy -OutFile $OutFile
}

function Invoke-Base64Encode {
    param([string]$Text, [string]$InputFile, [string]$Encoding, [switch]$UrlSafe, [switch]$Copy, [string]$OutFile)
    $bytes = Get-InputBytes $Text $InputFile $Encoding
    $source = if ($InputFile) { "archivo $InputFile ($($bytes.Length) bytes)" } else { "texto $(if ($Encoding) { $Encoding } else { 'UTF8' })" }
    Write-Log "Base64 encode$(if ($UrlSafe) { ' URL-safe' }) de $source" -Level Step
    Write-UtilResult (ConvertTo-Base64Text $bytes -UrlSafe:$UrlSafe) -Copy:$Copy -OutFile $OutFile
}

# Sin -OutFile muestra el texto decodificado; con -OutFile guarda los bytes tal cual (sirve para binarios).
function Invoke-Base64Decode {
    param([string]$Text, [string]$InputFile, [string]$Encoding, [switch]$Copy, [string]$OutFile)
    $value = Get-InputText $Text $InputFile 'ASCII'
    $bytes = ConvertFrom-Base64Text $value
    Write-Log "Base64 decode ($($bytes.Length) bytes)" -Level Step
    if ($OutFile) {
        [IO.File]::WriteAllBytes($OutFile, $bytes)
        Write-Log "Bytes guardados en $OutFile" -Level Ok
        return
    }
    $decoded = (Get-TextEncoding $Encoding).GetString($bytes)
    if ($decoded -match '[\x00-\x08\x0E-\x1F]') {
        Write-Log 'El contenido parece binario; usa -OutFile <archivo> para guardarlo sin perder bytes.' -Level Warn
    }
    if ($Copy) { Set-Clipboard -Value $decoded; Write-Log 'Copiado al portapapeles.' -Level Ok }
    Write-Output $decoded
}

$script:HashAlgorithms = @('MD5', 'SHA1', 'SHA256', 'SHA384', 'SHA512')

function Invoke-Hash {
    param(
        [string]$Text, [string]$InputFile, [string]$Encoding,
        [string]$Algorithm = 'SHA256', [string]$Format = 'Hex', [string]$Key,
        [switch]$UrlSafe, [switch]$Copy, [string]$OutFile
    )
    $alg = ($Algorithm -replace '-', '').ToUpperInvariant()
    if ($alg -eq 'ALL') {
        $lines = foreach ($a in $script:HashAlgorithms) {
            $h = Invoke-Hash -Text $Text -InputFile $InputFile -Encoding $Encoding -Algorithm $a -Format $Format -Key $Key -UrlSafe:$UrlSafe 6>$null
            "{0,-7} {1}" -f $a, $h
        }
        if ($OutFile) { [IO.File]::WriteAllText($OutFile, ($lines -join [Environment]::NewLine), (New-Object Text.UTF8Encoding $false)); Write-Log "Guardado en $OutFile" -Level Ok }
        if ($Copy) { Set-Clipboard -Value ($lines -join [Environment]::NewLine); Write-Log 'Copiado al portapapeles.' -Level Ok }
        $lines
        return
    }
    if ($script:HashAlgorithms -notcontains $alg) { throw "Algoritmo no soportado: '$Algorithm'. Usa: $($script:HashAlgorithms -join ', ') o All." }
    if ($Format -notin @('Hex', 'HEX', 'Base64')) { throw "Formato no valido: '$Format'. Usa Hex, HEX (mayusculas) o Base64." }

    # Constructores explicitos: HashAlgorithm.Create(nombre) esta obsoleto en .NET moderno (PowerShell 7)
    $hasher = if ($Key) {
        $keyBytes = (Get-TextEncoding $Encoding).GetBytes($Key)
        switch ($alg) {
            'MD5' { New-Object Security.Cryptography.HMACMD5 (, $keyBytes) }
            'SHA1' { New-Object Security.Cryptography.HMACSHA1 (, $keyBytes) }
            'SHA256' { New-Object Security.Cryptography.HMACSHA256 (, $keyBytes) }
            'SHA384' { New-Object Security.Cryptography.HMACSHA384 (, $keyBytes) }
            'SHA512' { New-Object Security.Cryptography.HMACSHA512 (, $keyBytes) }
        }
    }
    else {
        switch ($alg) {
            'MD5' { [Security.Cryptography.MD5]::Create() }
            'SHA1' { [Security.Cryptography.SHA1]::Create() }
            'SHA256' { [Security.Cryptography.SHA256]::Create() }
            'SHA384' { [Security.Cryptography.SHA384]::Create() }
            'SHA512' { [Security.Cryptography.SHA512]::Create() }
        }
    }
    try {
        if ($InputFile) {
            if (-not (Test-Path $InputFile -PathType Leaf)) { throw "No existe el archivo: $InputFile" }
            $stream = [IO.File]::OpenRead((Resolve-Path $InputFile).Path)
            try { $digest = $hasher.ComputeHash($stream) } finally { $stream.Dispose() }
            $source = "archivo $InputFile"
        }
        else {
            $digest = $hasher.ComputeHash((Get-InputBytes $Text '' $Encoding))
            $source = "texto $(if ($Encoding) { $Encoding } else { 'UTF8' })"
        }
    }
    finally { $hasher.Dispose() }

    $result = switch ($Format) {
        'Base64' { ConvertTo-Base64Text $digest -UrlSafe:$UrlSafe }
        default {
            $hex = -join ($digest | ForEach-Object { $_.ToString('x2') })
            if ($Format -ceq 'HEX') { $hex.ToUpperInvariant() } else { $hex }
        }
    }
    Write-Log "$(if ($Key) { "HMAC-$alg" } else { $alg }) de $source -> $Format" -Level Step
    Write-UtilResult $result -Copy:$Copy -OutFile $OutFile
}

# ---------- JWT ----------

function Format-RelativeTime([TimeSpan]$Span) {
    $s = [math]::Abs($Span.TotalSeconds)
    $text = if ($s -lt 60) { '{0}s' -f [int]$s }
    elseif ($s -lt 3600) { '{0}m {1}s' -f [int][math]::Floor($s / 60), ([int]$s % 60) }
    elseif ($s -lt 86400) { '{0}h {1}m' -f [int][math]::Floor($s / 3600), ([int][math]::Floor($s / 60) % 60) }
    else { '{0}d {1}h' -f [int][math]::Floor($s / 86400), ([int][math]::Floor($s / 3600) % 24) }
    if ($Span.TotalSeconds -ge 0) { "en $text" } else { "hace $text" }
}

function ConvertFrom-JwtSegment([string]$Segment, [string]$Name) {
    try { (New-Object Text.UTF8Encoding $false).GetString((ConvertFrom-Base64Text $Segment)) }
    catch { throw "JWT invalido: el $Name no es Base64 URL-safe valido." }
}

function ConvertTo-PrettyJson([string]$Json) {
    try { ConvertFrom-Json $Json | ConvertTo-Json -Depth 20 } catch { $Json }
}

<#
  Decodifica un JWT (no necesita la clave): header, payload, fechas legibles y vigencia.
  Con -Key verifica la firma de tokens HS256/HS384/HS512. Acepta "Bearer <token>".
  El payload (JSON) se emite al pipeline; el resto se muestra en pantalla.
#>
function Invoke-JwtDecode {
    param([string]$Text, [string]$InputFile, [string]$Key, [switch]$Copy, [string]$OutFile)
    $token = (Get-InputText $Text $InputFile 'ASCII').Trim().Trim('"', "'")
    $token = $token -replace '^(?i)(authorization:\s*)?bearer\s+', ''
    $parts = $token.Split('.')
    if ($parts.Count -eq 5) { throw 'Es un JWE (token cifrado): el payload no se puede leer sin la clave privada.' }
    if ($parts.Count -ne 3) { throw "JWT invalido: tiene $($parts.Count) partes separadas por '.', se esperan 3." }

    $headerJson = ConvertFrom-JwtSegment $parts[0] 'header'
    $payloadJson = ConvertFrom-JwtSegment $parts[1] 'payload'
    try { $header = ConvertFrom-Json $headerJson; $payload = ConvertFrom-Json $payloadJson }
    catch { throw 'JWT invalido: el header o el payload no son JSON.' }
    $alg = [string](Get-ConfigValue $header 'alg' '?')

    Write-Log "JWT ($alg)" -Level Step
    Write-Host '   Header:' -ForegroundColor DarkGray
    (ConvertTo-PrettyJson $headerJson) -split "`r?`n" | ForEach-Object { Write-Host "     $_" -ForegroundColor Gray }

    # Fechas estandar (segundos desde epoch)
    $now = [DateTimeOffset]::UtcNow
    $labels = [ordered]@{ iat = 'emitido'; nbf = 'valido desde'; exp = 'vence'; auth_time = 'login' }
    $dates = @{}
    foreach ($claim in $labels.Keys) {
        $raw = Get-ConfigValue $payload $claim
        if ($null -eq $raw -or "$raw" -notmatch '^\d+(\.\d+)?$') { continue }
        $dt = [DateTimeOffset]::FromUnixTimeSeconds([long][double]$raw)
        $dates[$claim] = $dt
        Write-Log ("{0,-10} {1,-13} {2}  ({3} UTC)  {4}" -f $claim, $labels[$claim], $dt.ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss'),
            $dt.UtcDateTime.ToString('yyyy-MM-dd HH:mm:ss'), (Format-RelativeTime ($dt - $now)))
    }
    foreach ($claim in 'iss', 'sub', 'aud', 'azp', 'scope', 'client_id', 'preferred_username', 'email') {
        $v = Get-ConfigValue $payload $claim
        if ($null -ne $v) { Write-Log ("{0,-10} {1}" -f $claim, (@($v) -join ', ')) }
    }

    # Vigencia
    $status = 'no-exp'
    if ($dates.ContainsKey('exp') -and $dates['exp'] -le $now) {
        $status = 'expired'
        Write-Log "Estado: VENCIDO $(Format-RelativeTime ($dates['exp'] - $now))" -Level Error
    }
    elseif ($dates.ContainsKey('nbf') -and $dates['nbf'] -gt $now) {
        $status = 'not-yet-valid'
        Write-Log "Estado: aun no es valido (nbf $(Format-RelativeTime ($dates['nbf'] - $now)))" -Level Warn
    }
    elseif ($dates.ContainsKey('exp')) {
        $status = 'valid'
        Write-Log "Estado: vigente, vence $(Format-RelativeTime ($dates['exp'] - $now))" -Level Ok
    }
    else { Write-Log 'Estado: sin fecha de vencimiento (exp)' -Level Warn }

    # Firma
    $signature = 'not-verified'
    if (-not $parts[2]) { $signature = 'none'; Write-Log 'Firma: ninguna (alg none / token sin firmar)' -Level Warn }
    elseif ($Key -and $alg -match '^HS(256|384|512)$') {
        $hmac = switch ($Matches[1]) {
            '256' { New-Object Security.Cryptography.HMACSHA256 (, [Text.Encoding]::UTF8.GetBytes($Key)) }
            '384' { New-Object Security.Cryptography.HMACSHA384 (, [Text.Encoding]::UTF8.GetBytes($Key)) }
            '512' { New-Object Security.Cryptography.HMACSHA512 (, [Text.Encoding]::UTF8.GetBytes($Key)) }
        }
        try { $expected = ConvertTo-Base64Text $hmac.ComputeHash([Text.Encoding]::ASCII.GetBytes("$($parts[0]).$($parts[1])")) -UrlSafe }
        finally { $hmac.Dispose() }
        if ($expected -ceq $parts[2]) { $signature = 'valid'; Write-Log "Firma: valida ($alg con la clave indicada)" -Level Ok }
        else { throw "Firma invalida: el token no fue firmado con esa clave ($alg)." }
    }
    elseif ($Key) { Write-Log "Firma: no verificada ($alg usa clave publica/privada; -Key solo verifica HS256/384/512)" -Level Warn }
    else { Write-Log 'Firma: no verificada (usa -Key <secreto> para tokens HS256/384/512)' }

    Write-Host '   Payload:' -ForegroundColor DarkGray
    $pretty = ConvertTo-PrettyJson $payloadJson
    $pretty -split "`r?`n" | ForEach-Object { Write-Host "     $_" -ForegroundColor Gray }
    if ($Copy) { Set-Clipboard -Value $pretty; Write-Log 'Payload copiado al portapapeles.' -Level Ok }
    if ($OutFile) { [IO.File]::WriteAllText($OutFile, $pretty, (New-Object Text.UTF8Encoding $false)); Write-Log "Payload guardado en $OutFile" -Level Ok }

    $times = [ordered]@{}
    foreach ($k in $dates.Keys) { $times[$k] = $dates[$k].UtcDateTime.ToString('yyyy-MM-ddTHH:mm:ssZ') }
    [ordered]@{
        algorithm = $alg; status = $status; signature = $signature
        expiresInSeconds = $(if ($dates.ContainsKey('exp')) { [long]($dates['exp'] - $now).TotalSeconds } else { $null })
        times = $times; header = $header; payload = $payload
    }
}

# ---------- Registro de comandos ----------

$utilInput = {
    New-DevToolParam Text -Pipeline -Help 'Texto de entrada (tambien por pipeline)'
    New-DevToolParam InputFile -Help 'Archivo de entrada (bytes)'
}
$utilOutput = {
    New-DevToolParam OutFile -Help 'Guardar el resultado en un archivo'
    New-DevToolParam Copy -Type switch -Help 'Copiar el resultado al portapapeles'
}
$utilEncoding = { New-DevToolParam Encoding -Default 'UTF8' -Help 'Codificacion del texto: UTF8, ASCII, Unicode, Latin1 u otra de .NET' }

Register-DevToolCommand 'Util' 'Utilidades: URL, Base64, hash/HMAC y JWT (data = resultado)' -Group 'Utilidades' -Menu { Show-UtilMenu } -Actions @(
    New-DevToolAction 'UrlEncode' 'URL encode (RFC 3986; -Form = formulario, espacio = +)' -Display raw -Params @(
        (& $utilInput); New-DevToolParam Form -Type switch -Help 'application/x-www-form-urlencoded'; (& $utilOutput)
    ) -Run { param($p, $ctx) Invoke-UrlEncode -Text $p.Text -InputFile $p.InputFile -Form:$p.Form -Copy:$p.Copy -OutFile $p.OutFile }
    New-DevToolAction 'UrlDecode' 'URL decode' -Display raw -Params @((& $utilInput); (& $utilOutput)) `
        -Run { param($p, $ctx) Invoke-UrlDecode -Text $p.Text -InputFile $p.InputFile -Copy:$p.Copy -OutFile $p.OutFile }
    New-DevToolAction 'B64Encode' 'Base64 encode de texto o archivo' -Display raw -Params @(
        (& $utilInput); (& $utilEncoding); New-DevToolParam UrlSafe -Type switch -Help 'Base64 URL-safe (JWT), sin "="'; (& $utilOutput)
    ) -Run { param($p, $ctx) Invoke-Base64Encode -Text $p.Text -InputFile $p.InputFile -Encoding $p.Encoding -UrlSafe:$p.UrlSafe -Copy:$p.Copy -OutFile $p.OutFile }
    New-DevToolAction 'B64Decode' 'Base64 decode (normal o URL-safe); -OutFile guarda bytes' -Display raw -Params @(
        (& $utilInput); (& $utilEncoding); (& $utilOutput)
    ) -Run { param($p, $ctx) Invoke-Base64Decode -Text $p.Text -InputFile $p.InputFile -Encoding $p.Encoding -Copy:$p.Copy -OutFile $p.OutFile }
    New-DevToolAction 'Hash' 'Hash MD5/SHA (o HMAC con -Key)' -Display raw -Params @(
        (& $utilInput); (& $utilEncoding)
        New-DevToolParam Algorithm -Values MD5, SHA1, SHA256, SHA384, SHA512, All -Default 'SHA256' -Help 'Algoritmo'
        New-DevToolParam Format -Values Hex, HEX, Base64 -CaseSensitive -Default 'Hex' -Help 'Hex (minusculas), HEX (mayusculas) o Base64'
        New-DevToolParam Key -Secret -Help 'Clave para HMAC'
        New-DevToolParam UrlSafe -Type switch -Help 'Base64 URL-safe'
        (& $utilOutput)
    ) -Run {
        param($p, $ctx)
        Invoke-Hash -Text $p.Text -InputFile $p.InputFile -Encoding $p.Encoding -Algorithm $p.Algorithm -Format $p.Format -Key $p.Key `
            -UrlSafe:$p.UrlSafe -Copy:$p.Copy -OutFile $p.OutFile
    }
    New-DevToolAction 'Jwt' 'Decodifica un JWT: header, payload, fechas, estado; con -Key verifica HS256/384/512' -Params @(
        (& $utilInput)
        New-DevToolParam Key -Secret -Help 'Secreto para verificar la firma'
        New-DevToolParam OutFile -Help 'Guardar el payload (JSON) en un archivo'
        New-DevToolParam Copy -Type switch -Help 'Copiar el payload al portapapeles'
    ) -Run { param($p, $ctx) Invoke-JwtDecode -Text $p.Text -InputFile $p.InputFile -Key $p.Key -Copy:$p.Copy -OutFile $p.OutFile }
)
