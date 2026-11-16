# Truststore de usuario (sin administrador): copia del cacerts en %LOCALAPPDATA%\dev-tool\truststores
# que Java usa via JAVA_TOOL_OPTIONS cuando el cacerts del JDK no es escribible.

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
