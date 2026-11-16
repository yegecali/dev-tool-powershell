# Utilidades de texto: entrada (texto/archivo), URL encode/decode y Base64.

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
