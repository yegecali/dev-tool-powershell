# Decodificacion de JWT: header, payload, fechas, vigencia y verificacion de firma HS*.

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
