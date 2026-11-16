# Descarga de certificados TLS por dominio e importacion al cacerts de Java con keytool.

if (-not ('TlsCertFetcher' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Security.Cryptography.X509Certificates;

public static class TlsCertFetcher
{
    // Devuelve la cadena presentada por el servidor (hoja primero). Acepta cualquier
    // certificado a proposito: el objetivo es justamente obtener los que Java no confia.
    public static X509Certificate2[] GetChain(string host, int port, int timeoutMs)
    {
        var result = new List<X509Certificate2>();
        using (var client = new TcpClient())
        {
            var ar = client.BeginConnect(host, port, null, null);
            if (!ar.AsyncWaitHandle.WaitOne(timeoutMs))
                throw new TimeoutException("Timeout conectando a " + host + ":" + port);
            client.EndConnect(ar);
            client.ReceiveTimeout = timeoutMs;
            client.SendTimeout = timeoutMs;

            RemoteCertificateValidationCallback callback = (sender, cert, chain, errors) =>
            {
                if (chain != null)
                    foreach (var element in chain.ChainElements)
                        result.Add(new X509Certificate2(element.Certificate.RawData));
                if (result.Count == 0 && cert != null)
                    result.Add(new X509Certificate2(cert.GetRawCertData()));
                return true;
            };

            using (var ssl = new SslStream(client.GetStream(), false, callback))
            {
                ssl.AuthenticateAsClient(host, null, SslProtocols.None, false);
            }
        }
        return result.ToArray();
    }
}
'@
}

function Get-JavaKeystorePath {
    param([string]$JavaHome)
    foreach ($relative in 'lib\security\cacerts', 'jre\lib\security\cacerts') {
        $candidate = Join-Path $JavaHome $relative
        if (Test-Path $candidate) { return $candidate }
    }
    throw "No se encontro cacerts dentro de $JavaHome"
}

# Acepta: "host", "host:puerto", "https://host:puerto/..." u objetos { host, port, alias, enabled }.
function Get-DomainList {
    param([string]$Path)
    $json = Read-JsonFile $Path
    $items = if ($json -is [array]) { $json } else { @(Get-ConfigValue $json 'domains' @()) }

    foreach ($item in $items) {
        if ($item -is [string]) {
            $text = $item.Trim()
            $alias = $null
            $enabled = $true
        }
        else {
            $text = [string](Get-ConfigValue $item 'host' '')
            $port = Get-ConfigValue $item 'port'
            if ($port) { $text = "${text}:$port" }
            $alias = Get-ConfigValue $item 'alias'
            $enabled = [bool](Get-ConfigValue $item 'enabled' $true)
        }
        if (-not $text -or -not $enabled) { continue }
        if ($text -notmatch '://') { $text = "https://$text" }
        $uri = [uri]$text
        [pscustomobject]@{
            Host  = $uri.Host
            Port  = $(if ($uri.IsDefaultPort) { 443 } else { $uri.Port })
            Alias = $(if ($alias) { $alias } else { $uri.Host })
        }
    }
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

# ---------- Truststore de usuario (sin permisos de administrador) ----------
# Si el cacerts del JDK no es escribible (p.ej. JDK en C:\Program Files), se trabaja sobre una copia en
# %LOCALAPPDATA%\dev-tool\truststores\<jdk>\cacerts y Java la usa via JAVA_TOOL_OPTIONS (variable de usuario).

function Get-UserTruststorePath([string]$JavaHome) {
    $name = (Split-Path $JavaHome.TrimEnd('\') -Leaf) -replace '[^\w.-]', '_'
    Join-Path $env:LOCALAPPDATA "dev-tool\truststores\$name\cacerts"
}

function Remove-TruststoreOptions([string]$Value) {
    ([string]$Value -replace '\s*("-Djavax\.net\.ssl\.trustStore(Password)?=[^"]*"|-Djavax\.net\.ssl\.trustStore(Password)?=\S+)', '').Trim()
}

# Deja la variable (JAVA_TOOL_OPTIONS por defecto) apuntando al truststore de usuario del JDK indicado,
# o sin opciones de truststore si ese JDK no tiene uno (usa su cacerts normal). El resto de opciones se conserva.
function Sync-JavaTruststoreEnv {
    param($Config, [string]$JavaHome)
    if ((Get-ConfigValue $Config 'certificates.userTruststore' 'auto') -eq 'never') { return }
    $var = Get-ConfigValue $Config 'certificates.truststoreEnvVar' 'JAVA_TOOL_OPTIONS'
    $scope = Get-ConfigValue $Config 'scope' 'User'
    $pass = [Environment]::ExpandEnvironmentVariables((Get-ConfigValue $Config 'certificates.storePassword' 'changeit'))
    $current = [string](Get-EnvRegistryValue -Name $var -Scope $scope)
    $new = Remove-TruststoreOptions $current

    $store = if ($JavaHome) { Get-UserTruststorePath $JavaHome }
    if ($store -and (Test-Path $store)) {
        $opt = "-Djavax.net.ssl.trustStore=$store"
        if ($opt -match '\s') { $opt = "`"$opt`"" }
        $new = ("$new $opt -Djavax.net.ssl.trustStorePassword=$pass").Trim()
    }
    if ($new -eq $current) { return }

    if ($new) { Set-EnvRegistryValue -Name $var -Value $new -Scope $scope }
    else { Remove-EnvRegistryValue -Name $var -Scope $scope }
    if (-not $script:DryRun) {
        if ($new) { Set-Item "Env:$var" $new } else { Remove-Item "Env:$var" -ErrorAction SilentlyContinue }
        Send-EnvironmentChange
    }
    if ($store -and (Test-Path $store)) { Write-Log "$var -> truststore de usuario ($store)" -Level Ok }
    else { Write-Log "$var sin truststore de usuario (Java usa el cacerts del JDK)" -Level Ok }
}

function Invoke-CertSetup {
    param(
        $Config,
        [string]$ConfigDir,
        [string]$DomainsPath,
        [switch]$Force,
        [switch]$CheckOnly,
        # JDK cuyo cacerts se actualiza; vacio = JAVA_HOME actual
        [string]$JavaHome
    )
    if (-not $javaHome) { $javaHome = $env:JAVA_HOME }
    if (-not $javaHome) { throw 'No hay versiones de Java en settings.json ni JAVA_HOME definido.' }
    $keytool = Join-Path $javaHome 'bin\keytool.exe'
    if (-not (Test-Path $keytool)) { throw "No se encontro keytool en $keytool" }

    $keystore = Resolve-ConfigPath (Get-ConfigValue $Config 'certificates.keystore') $ConfigDir
    $usingUserStore = $false
    if (-not $keystore) {
        $keystore = Get-JavaKeystorePath $javaHome
        # auto: usar la copia de usuario si ya existe o si el cacerts del JDK no se puede modificar
        $mode = Get-ConfigValue $Config 'certificates.userTruststore' 'auto'
        $userStore = Get-UserTruststorePath $javaHome
        $useUser = $mode -eq 'always' -or ($mode -eq 'auto' -and ((Test-Path $userStore) -or (-not $CheckOnly -and -not (Test-Writable $keystore))))
        if ($useUser) {
            if (Test-Path $userStore) { $keystore = $userStore; $usingUserStore = $true }
            elseif ($CheckOnly) { }
            elseif ($script:DryRun) { Write-Log "[DRY-RUN] Se crearia el truststore de usuario $userStore (copia de $keystore)" -Level Warn }
            else {
                Write-Log "Sin permisos sobre $keystore (o userTruststore=always): se usa un truststore de usuario." -Level Warn
                New-Item -ItemType Directory -Force (Split-Path $userStore) | Out-Null
                Copy-Item $keystore $userStore
                Write-Log "Truststore de usuario creado: $userStore" -Level Ok
                $keystore = $userStore
                $usingUserStore = $true
            }
        }
    }
    $storePass = [Environment]::ExpandEnvironmentVariables((Get-ConfigValue $Config 'certificates.storePassword' 'changeit'))
    $importChain = [bool](Get-ConfigValue $Config 'certificates.importChain' $true)
    $backup = [bool](Get-ConfigValue $Config 'certificates.backup' $true)
    $timeoutMs = [int](Get-ConfigValue $Config 'certificates.timeoutSeconds' 10) * 1000

    $title = if ($CheckOnly) { 'Verificando' } else { 'Instalando' }
    Write-Log "$title certificados en $keystore" -Level Step
    Write-Log "Dominios: $DomainsPath"

    $domains = @(Get-DomainList $DomainsPath)
    if ($domains.Count -eq 0) { Write-Log 'No hay dominios habilitados en el archivo.' -Level Warn; return }

    $known = Get-KeystoreFingerprints -Keytool $keytool -Keystore $keystore -StorePass $storePass
    $canWrite = -not $CheckOnly -and -not $script:DryRun
    if ($canWrite) { Assert-Writable $keystore }

    $tempDir = Join-Path ([IO.Path]::GetTempPath()) ("cacerts-devtool-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tempDir | Out-Null
    $backupDone = $false
    $summary = New-Object System.Collections.Generic.List[object]

    try {
        foreach ($domain in $domains) {
            $target = "$($domain.Host):$($domain.Port)"
            Write-CommandStart 'Http' "TLS $target (obtener cadena de certificados)"
            $sw = [Diagnostics.Stopwatch]::StartNew()
            try {
                $chain = @([TlsCertFetcher]::GetChain($domain.Host, $domain.Port, $timeoutMs))
                Write-CommandEnd $true $sw.Elapsed "$($chain.Count) certificado(s)"
            }
            catch {
                Write-CommandEnd $false $sw.Elapsed 'sin conexion'
                $msg = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }
                Write-Log "${target}: no se pudo obtener el certificado ($msg)" -Level Error
                $summary.Add([pscustomobject]@{ Dominio = $target; Alias = '-'; Sujeto = '-'; Estado = 'ERROR conexion' })
                continue
            }
            if (-not $importChain) { $chain = @($chain[0]) }

            for ($i = 0; $i -lt $chain.Count; $i++) {
                $cert = $chain[$i]
                $alias = ConvertTo-KeystoreAlias $(if ($i -eq 0) { $domain.Alias } else { "$($domain.Alias)-ca$i" })
                $subject = $cert.GetNameInfo('SimpleName', $false)
                $present = @(Get-CertFingerprints $cert | Where-Object { $known.Contains($_) }).Count -gt 0

                $status =
                if ($present -and -not $Force) { 'Ya existe' }
                elseif ($CheckOnly) { 'FALTA' }
                elseif ($script:DryRun) { 'Se importaria' }
                else {
                    if ($backup -and -not $backupDone) {
                        $backupPath = "$keystore.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
                        Copy-Item $keystore $backupPath
                        Write-Log "Backup del keystore: $backupPath"
                        $backupDone = $true
                    }
                    $replaced = Test-KeystoreAlias $keytool $keystore $storePass $alias
                    if ($replaced) {
                        [void](Invoke-Keytool $keytool @('-delete', '-alias', $alias, '-keystore', $keystore, '-storepass', $storePass))
                    }
                    $certFile = Join-Path $tempDir "$alias.cer"
                    [IO.File]::WriteAllBytes($certFile, $cert.RawData)
                    $res = Invoke-Keytool $keytool @('-importcert', '-noprompt', '-trustcacerts', '-alias', $alias,
                        '-file', $certFile, '-keystore', $keystore, '-storepass', $storePass)
                    if ($res.ExitCode -ne 0) {
                        Write-Log "${target}: fallo importando '$alias': $($res.Output -join ' ')" -Level Error
                        'ERROR import'
                    }
                    else {
                        Get-CertFingerprints $cert | ForEach-Object { [void]$known.Add($_) }
                        if ($replaced) { 'Reemplazado' } else { 'Importado' }
                    }
                }
                $summary.Add([pscustomobject]@{ Dominio = $target; Alias = $alias; Sujeto = $subject; Estado = $status })
            }
        }
    }
    finally {
        Remove-Item $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    $summary | Format-Table -AutoSize | Out-Host

    # Si este JDK es el JAVA_HOME activo, Java debe leer el truststore de usuario
    if ($usingUserStore -and -not $CheckOnly) {
        $activeHome = [string](Get-EnvRegistryValue -Name 'JAVA_HOME' -Scope (Get-ConfigValue $Config 'scope' 'User'))
        if ($activeHome.TrimEnd('\') -eq $javaHome.TrimEnd('\')) { Sync-JavaTruststoreEnv -Config $Config -JavaHome $javaHome }
        else { Write-Log "Este JDK no es el JAVA_HOME activo: JAVA_TOOL_OPTIONS se ajusta cuando lo actives con 'dev-tool Env'." }
    }

    $errors = @($summary | Where-Object { $_.Estado -like 'ERROR*' }).Count
    if ($errors -gt 0) { throw "$errors certificado(s)/dominio(s) con error." }
    Write-Log 'Proceso de certificados terminado.' -Level Ok
    [ordered]@{
        jdk = $javaHome; keystore = $keystore; userTruststore = $usingUserStore; checkOnly = [bool]$CheckOnly
        certificates = @($summary | ForEach-Object { [ordered]@{ target = $_.Dominio; alias = $_.Alias; subject = $_.Sujeto; status = $_.Estado } })
    }
}
