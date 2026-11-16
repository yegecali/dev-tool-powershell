# Operaciones sobre el keystore (cacerts) con keytool: huellas, alias y permisos de escritura.

function Get-JavaKeystorePath {
    param([string]$JavaHome)
    foreach ($relative in 'lib\security\cacerts', 'jre\lib\security\cacerts') {
        $candidate = Join-Path $JavaHome $relative
        if (Test-Path $candidate) { return $candidate }
    }
    throw "No se encontro cacerts dentro de $JavaHome"
}

function ConvertTo-KeystoreAlias([string]$Text) {
    ($Text.ToLowerInvariant() -replace '[^a-z0-9._-]', '-')
}

function Get-CertFingerprints {
    param([Security.Cryptography.X509Certificates.X509Certificate2]$Cert)
    $sha256 = [Security.Cryptography.SHA256]::Create()
    try { $hash = -join ($sha256.ComputeHash($Cert.RawData) | ForEach-Object { $_.ToString('X2') }) }
    finally { $sha256.Dispose() }
    @($Cert.Thumbprint.ToUpperInvariant(), $hash)
}

function Invoke-Keytool {
    param([string]$Keytool, [string[]]$Arguments, [switch]$AllowFailure)
    # Fuerza ingles para poder parsear la salida independientemente del idioma del JDK
    Invoke-Native -FilePath $Keytool -ArgumentList (@('-J-Duser.language=en') + $Arguments) -AllowFailure:$AllowFailure
}

function Get-KeystoreFingerprints {
    param([string]$Keytool, [string]$Keystore, [string]$StorePass)
    $res = Invoke-Keytool $Keytool @('-list', '-keystore', $Keystore, '-storepass', $StorePass)
    if ($res.ExitCode -ne 0) { throw "keytool -list fallo: $($res.Output -join ' ')" }
    $set = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($line in $res.Output) {
        if ($line -match '\(SHA-?\d+\):\s*([0-9A-Fa-f:]{20,})') { [void]$set.Add(($Matches[1] -replace ':', '').ToUpperInvariant()) }
    }
    , $set
}

function Test-KeystoreAlias {
    param([string]$Keytool, [string]$Keystore, [string]$StorePass, [string]$Alias)
    (Invoke-Keytool $Keytool @('-list', '-alias', $Alias, '-keystore', $Keystore, '-storepass', $StorePass) -AllowFailure).ExitCode -eq 0
}

function Test-Writable([string]$Path) {
    try { [IO.File]::Open($Path, 'Open', 'ReadWrite', 'None').Close(); $true } catch { $false }
}

function Assert-Writable {
    param([string]$Path)
    if (-not (Test-Writable $Path)) {
        throw "Sin permiso de escritura sobre $Path. Usa ""certificates.userTruststore"": ""auto"" en settings.json o ejecuta como administrador."
    }
}
