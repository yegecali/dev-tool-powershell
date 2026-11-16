# Instalacion de los certificados de domains.json en el cacerts de un JDK.

# Keystore donde se instalan los certificados: el de settings.json, el cacerts del JDK o (si ese no se puede
# modificar, o userTruststore=always) una copia de usuario que se crea aca si hace falta.
function Resolve-CertKeystore($Config, [string]$ConfigDir, [string]$JavaHome, [switch]$CheckOnly) {
    $keystore = Resolve-ConfigPath (Get-ConfigValue $Config 'certificates.keystore') $ConfigDir
    if ($keystore) { return [pscustomobject]@{ Path = $keystore; UserStore = $false } }

    $keystore = Get-JavaKeystorePath $JavaHome
    # auto: usar la copia de usuario si ya existe o si el cacerts del JDK no se puede modificar
    $mode = Get-ConfigValue $Config 'certificates.userTruststore' 'auto'
    $userStore = Get-UserTruststorePath $JavaHome
    $useUser = $mode -eq 'always' -or ($mode -eq 'auto' -and ((Test-Path $userStore) -or (-not $CheckOnly -and -not (Test-Writable $keystore))))
    if (-not $useUser) { return [pscustomobject]@{ Path = $keystore; UserStore = $false } }

    if (Test-Path $userStore) { return [pscustomobject]@{ Path = $userStore; UserStore = $true } }
    if ($CheckOnly) { return [pscustomobject]@{ Path = $keystore; UserStore = $false } }
    if ($script:DryRun) {
        Write-Log "[DRY-RUN] Se crearia el truststore de usuario $userStore (copia de $keystore)" -Level Warn
        return [pscustomobject]@{ Path = $keystore; UserStore = $false }
    }
    Write-Log "Sin permisos sobre $keystore (o userTruststore=always): se usa un truststore de usuario." -Level Warn
    New-Item -ItemType Directory -Force (Split-Path $userStore) | Out-Null
    Copy-Item $keystore $userStore
    Write-Log "Truststore de usuario creado: $userStore" -Level Ok
    [pscustomobject]@{ Path = $userStore; UserStore = $true }
}

# Cadena de certificados del dominio (vacia si no hay conexion; el error ya queda en el log).
function Get-DomainCertChain($Domain, [int]$TimeoutMs) {
    $target = "$($Domain.Host):$($Domain.Port)"
    Write-CommandStart 'Http' "TLS $target (obtener cadena de certificados)"
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        $chain = @([TlsCertFetcher]::GetChain($Domain.Host, $Domain.Port, $TimeoutMs))
        Write-CommandEnd $true $sw.Elapsed "$($chain.Count) certificado(s)"
        return , $chain
    }
    catch {
        Write-CommandEnd $false $sw.Elapsed 'sin conexion'
        $msg = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }
        Write-Log "${target}: no se pudo obtener el certificado ($msg)" -Level Error
        return , @()
    }
}

# Importa un certificado con keytool (reemplaza el alias si ya existia). Devuelve el estado para el resumen.
# $Store lleva Keytool, Path, Pass, Known (huellas ya instaladas), TempDir, Backup y BackupDone.
function Import-KeystoreCert($Store, $Cert, [string]$Alias, [string]$Target) {
    if ($Store.Backup -and -not $Store.BackupDone) {
        $backupPath = "$($Store.Path).bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
        Copy-Item $Store.Path $backupPath
        Write-Log "Backup del keystore: $backupPath"
        $Store.BackupDone = $true
    }
    $replaced = Test-KeystoreAlias $Store.Keytool $Store.Path $Store.Pass $Alias
    if ($replaced) {
        [void](Invoke-Keytool $Store.Keytool @('-delete', '-alias', $Alias, '-keystore', $Store.Path, '-storepass', $Store.Pass))
    }
    $certFile = Join-Path $Store.TempDir "$Alias.cer"
    [IO.File]::WriteAllBytes($certFile, $Cert.RawData)
    $res = Invoke-Keytool $Store.Keytool @('-importcert', '-noprompt', '-trustcacerts', '-alias', $Alias,
        '-file', $certFile, '-keystore', $Store.Path, '-storepass', $Store.Pass)
    if ($res.ExitCode -ne 0) {
        Write-Log "${Target}: fallo importando '$Alias': $($res.Output -join ' ')" -Level Error
        return 'ERROR import'
    }
    Get-CertFingerprints $Cert | ForEach-Object { [void]$Store.Known.Add($_) }
    if ($replaced) { 'Reemplazado' } else { 'Importado' }
}

# Filas del resumen para un dominio: un certificado por fila con su estado.
function Install-DomainCerts($Store, $Domain, [int]$TimeoutMs, [bool]$ImportChain, [switch]$Force, [switch]$CheckOnly) {
    $target = "$($Domain.Host):$($Domain.Port)"
    $chain = Get-DomainCertChain $Domain $TimeoutMs
    if (-not $chain.Count) { return [pscustomobject]@{ Dominio = $target; Alias = '-'; Sujeto = '-'; Estado = 'ERROR conexion' } }
    if (-not $ImportChain) { $chain = @($chain[0]) }

    for ($i = 0; $i -lt $chain.Count; $i++) {
        $cert = $chain[$i]
        $alias = ConvertTo-KeystoreAlias $(if ($i -eq 0) { $Domain.Alias } else { "$($Domain.Alias)-ca$i" })
        $present = @(Get-CertFingerprints $cert | Where-Object { $Store.Known.Contains($_) }).Count -gt 0
        $status =
        if ($present -and -not $Force) { 'Ya existe' }
        elseif ($CheckOnly) { 'FALTA' }
        elseif ($script:DryRun) { 'Se importaria' }
        else { Import-KeystoreCert $Store $cert $alias $target }
        [pscustomobject]@{ Dominio = $target; Alias = $alias; Sujeto = $cert.GetNameInfo('SimpleName', $false); Estado = $status }
    }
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
    if (-not $JavaHome) { $JavaHome = $env:JAVA_HOME }
    if (-not $JavaHome) { throw 'No hay versiones de Java en settings.json ni JAVA_HOME definido.' }
    $keytool = Join-Path $JavaHome 'bin\keytool.exe'
    if (-not (Test-Path $keytool)) { throw "No se encontro keytool en $keytool" }

    $ks = Resolve-CertKeystore $Config $ConfigDir $JavaHome -CheckOnly:$CheckOnly
    $storePass = [Environment]::ExpandEnvironmentVariables((Get-ConfigValue $Config 'certificates.storePassword' 'changeit'))
    $importChain = [bool](Get-ConfigValue $Config 'certificates.importChain' $true)
    $timeoutMs = [int](Get-ConfigValue $Config 'certificates.timeoutSeconds' 10) * 1000

    Write-Log "$(if ($CheckOnly) { 'Verificando' } else { 'Instalando' }) certificados en $($ks.Path)" -Level Step
    Write-Log "Dominios: $DomainsPath"
    $domains = @(Get-DomainList $DomainsPath)
    if ($domains.Count -eq 0) { Write-Log 'No hay dominios habilitados en el archivo.' -Level Warn; return }

    if (-not $CheckOnly -and -not $script:DryRun) { Assert-Writable $ks.Path }
    $store = [pscustomobject]@{
        Keytool = $keytool; Path = $ks.Path; Pass = $storePass; BackupDone = $false
        Known   = Get-KeystoreFingerprints -Keytool $keytool -Keystore $ks.Path -StorePass $storePass
        Backup  = [bool](Get-ConfigValue $Config 'certificates.backup' $true)
        TempDir = Join-Path ([IO.Path]::GetTempPath()) ("cacerts-devtool-" + [guid]::NewGuid().ToString('N'))
    }
    New-Item -ItemType Directory -Path $store.TempDir | Out-Null
    try { $summary = @(foreach ($domain in $domains) { Install-DomainCerts $store $domain $timeoutMs $importChain -Force:$Force -CheckOnly:$CheckOnly }) }
    finally { Remove-Item $store.TempDir -Recurse -Force -ErrorAction SilentlyContinue }

    $summary | Format-Table -AutoSize | Out-Host

    # Si este JDK es el JAVA_HOME activo, Java debe leer el truststore de usuario
    if ($ks.UserStore -and -not $CheckOnly) {
        $activeHome = [string](Get-EnvRegistryValue -Name 'JAVA_HOME' -Scope (Get-ConfigValue $Config 'scope' 'User'))
        if ($activeHome.TrimEnd('\') -eq $JavaHome.TrimEnd('\')) { Sync-JavaTruststoreEnv -Config $Config -JavaHome $JavaHome }
        else { Write-Log "Este JDK no es el JAVA_HOME activo: JAVA_TOOL_OPTIONS se ajusta cuando lo actives con 'dev-tool Env'." }
    }

    $errors = @($summary | Where-Object { $_.Estado -like 'ERROR*' }).Count
    if ($errors -gt 0) { throw "$errors certificado(s)/dominio(s) con error." }
    Write-Log 'Proceso de certificados terminado.' -Level Ok
    [ordered]@{
        jdk = $JavaHome; keystore = $ks.Path; userTruststore = $ks.UserStore; checkOnly = [bool]$CheckOnly
        certificates = @($summary | ForEach-Object { [ordered]@{ target = $_.Dominio; alias = $_.Alias; subject = $_.Sujeto; status = $_.Estado } })
    }
}
