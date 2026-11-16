# Hash MD5/SHA y HMAC con salida hexadecimal o Base64.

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
