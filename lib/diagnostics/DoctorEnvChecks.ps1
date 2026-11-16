# Chequeos del Doctor sobre el entorno local: PowerShell, configuracion, Java, truststore y Maven.
# Cada funcion emite objetos New-DoctorCheck (area, nombre, estado ok|warn|error|info, detalle, correccion).

function Get-DoctorShellChecks([string[]]$FuturePath) {
    New-DoctorCheck 'dev-tool' 'PowerShell' 'info' "$($PSVersionTable.PSEdition) $($PSVersionTable.PSVersion)"
    $policy = Get-ExecutionPolicy
    if ($policy -in @('Restricted', 'AllSigned')) {
        New-DoctorCheck 'dev-tool' 'Politica de ejecucion' 'warn' "$policy (dev-tool.ps1 no corre directo)" 'Set-ExecutionPolicy -Scope CurrentUser RemoteSigned, o usar dev-tool.cmd'
    }
    else { New-DoctorCheck 'dev-tool' 'Politica de ejecucion' 'ok' "$policy" }
    if (@($FuturePath | Where-Object { $_ -eq $script:Root.TrimEnd('\') }).Count) { New-DoctorCheck 'dev-tool' 'dev-tool en el PATH' 'ok' $script:Root }
    else { New-DoctorCheck 'dev-tool' 'dev-tool en el PATH' 'warn' 'No esta en el PATH: hay que invocarlo con la ruta completa' 'dev-tool Install' }
}

function Get-DoctorConfigChecks($Ctx) {
    $map = Get-ConfigFileMap $Ctx
    foreach ($n in $map.Keys) {
        $r = Test-ConfigFile $n $map[$n].File $map[$n].Schema
        $first = @($r.issues | Select-Object -First 2 | ForEach-Object { "$($_.path): $($_.message)" }) -join ' | '
        switch ($r.status) {
            'ok' { New-DoctorCheck 'Configuracion' "$n.json" 'ok' $r.file }
            'missing' {
                if ($n -eq 'settings') { New-DoctorCheck 'Configuracion' "$n.json" 'error' "No existe ($($r.file))" 'Crear config\settings.json (ver README)' }
                else { New-DoctorCheck 'Configuracion' "$n.json" 'info' "No existe ($($r.file))" }
            }
            'warning' { New-DoctorCheck 'Configuracion' "$n.json" 'warn' $first 'dev-tool Config Validate' }
            default { New-DoctorCheck 'Configuracion' "$n.json" 'error' $first 'dev-tool Config Validate' }
        }
    }
}

# JAVA_HOME valido y registrado en settings.json, y que "java" de una terminal nueva sea ese JDK.
function Get-DoctorJavaChecks($Ctx, [string[]]$FuturePath, [string]$Scope) {
    $javaHome = [string](Get-EnvRegistryValue -Name 'JAVA_HOME' -Scope $Scope)
    if (-not $javaHome) { return New-DoctorCheck 'Java' 'JAVA_HOME' 'warn' 'No definida' 'dev-tool Env -JavaVersion <v>' }
    if (-not (Test-Path (Join-Path $javaHome 'bin\java.exe'))) { return New-DoctorCheck 'Java' 'JAVA_HOME' 'error' "$javaHome no tiene bin\java.exe" 'dev-tool Env -JavaVersion <v>' }

    $known = @(Get-ToolVersions -Config $Ctx.Config -ConfigDir $Ctx.ConfigDir -Tool java | Where-Object { $_.Home -eq $javaHome.TrimEnd('\') })
    if ($known) { New-DoctorCheck 'Java' 'JAVA_HOME' 'ok' "$javaHome (version '$($known[0].Name)')" }
    else { New-DoctorCheck 'Java' 'JAVA_HOME' 'warn' "$javaHome (no esta en settings.json)" 'Agregarlo a java.versions (dev-tool Versions)' }

    $javaExe = Find-InFuturePath $FuturePath 'java.exe'
    if (-not $javaExe) { New-DoctorCheck 'Java' 'java en el PATH' 'warn' 'java.exe no aparece en el PATH' 'dev-tool Env (agrega %JAVA_HOME%\bin)' }
    elseif ($javaExe -ieq (Join-Path $javaHome 'bin\java.exe')) { New-DoctorCheck 'Java' 'java en el PATH' 'ok' $javaExe }
    else { New-DoctorCheck 'Java' 'java en el PATH' 'warn' "Una terminal nueva usara $javaExe (va antes en el PATH de maquina)" 'Quitar esa entrada del PATH de sistema (requiere admin) o anteponer %JAVA_HOME%\bin' }
}

# El truststore de usuario (JAVA_TOOL_OPTIONS) existe y corresponde al JDK activo.
function Get-DoctorTruststoreChecks($Ctx, [string]$Scope) {
    $var = Get-ConfigValue $Ctx.Config 'certificates.truststoreEnvVar' 'JAVA_TOOL_OPTIONS'
    $options = [string](Get-EnvRegistryValue -Name $var -Scope $Scope)
    if ($options -notmatch 'javax\.net\.ssl\.trustStore=("?)([^"\s]+)\1') { return }
    $store = $Matches[2]
    $javaHome = [string](Get-EnvRegistryValue -Name 'JAVA_HOME' -Scope $Scope)
    $expected = if ($javaHome) { Get-UserTruststorePath $javaHome } else { $null }
    if (-not (Test-Path $store)) { New-DoctorCheck 'Java' 'Truststore de usuario' 'error' "No existe $store" 'dev-tool Certs -JavaVersion <v>' }
    elseif ($expected -and $store -ne $expected) { New-DoctorCheck 'Java' 'Truststore de usuario' 'warn' "Apunta a $store, que no es el del JDK activo" 'dev-tool Env -JavaVersion <v> (lo reajusta)' }
    else { New-DoctorCheck 'Java' 'Truststore de usuario' 'ok' $store }
}

function Get-DoctorMavenChecks($Ctx, [string[]]$FuturePath, [string]$Scope) {
    $m2 = [string](Get-EnvRegistryValue -Name 'M2_HOME' -Scope $Scope)
    if (-not $m2) { New-DoctorCheck 'Maven' 'M2_HOME' 'warn' 'No definida' 'dev-tool Env -MavenVersion <v>' }
    elseif (-not (Test-Path (Join-Path $m2 'bin\mvn.cmd'))) { New-DoctorCheck 'Maven' 'M2_HOME' 'error' "$m2 no tiene bin\mvn.cmd" 'dev-tool Env -MavenVersion <v>' }
    else {
        New-DoctorCheck 'Maven' 'M2_HOME' 'ok' $m2
        $mvn = Find-InFuturePath $FuturePath 'mvn.cmd'
        if (-not $mvn) { New-DoctorCheck 'Maven' 'mvn en el PATH' 'warn' 'mvn.cmd no aparece en el PATH' 'dev-tool Env' }
        elseif ($mvn -ine (Join-Path $m2 'bin\mvn.cmd')) { New-DoctorCheck 'Maven' 'mvn en el PATH' 'warn' "Una terminal nueva usara $mvn" 'Revisar el PATH' }
        else { New-DoctorCheck 'Maven' 'mvn en el PATH' 'ok' $mvn }
    }
    Get-DoctorSettingsXmlCheck $Ctx
}

function Get-DoctorSettingsXmlCheck($Ctx) {
    try { $m2cfg = Get-M2SettingsConfig $Ctx.Config $Ctx.ConfigDir }
    catch { return New-DoctorCheck 'Maven' 'settings.xml' 'warn' $_.Exception.Message }
    if (-not (Test-Path $m2cfg.Target)) { return New-DoctorCheck 'Maven' 'settings.xml' 'info' "No existe $($m2cfg.Target) (Maven usa valores por defecto)" }
    try { Assert-M2SettingsXml $m2cfg.Target }
    catch { return New-DoctorCheck 'Maven' 'settings.xml' 'error' $_.Exception.Message 'dev-tool M2Settings Restore -Backup last' }
    $active = Get-M2ActiveProfile $m2cfg
    if ($active) { New-DoctorCheck 'Maven' 'settings.xml' 'ok' "$($m2cfg.Target) (perfil '$($active.Name)')" }
    else { New-DoctorCheck 'Maven' 'settings.xml' 'ok' "$($m2cfg.Target) (sin perfil)" 'dev-tool M2Settings Save -Profile <empresa>' }
}
