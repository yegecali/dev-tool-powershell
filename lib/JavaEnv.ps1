# Configuracion de JAVA_HOME, M2_HOME/MAVEN_HOME y PATH.
# Se escribe directo en el registro para guardar el PATH como REG_EXPAND_SZ
# (asi %JAVA_HOME%\bin se expande y cambiar de JDK solo requiere cambiar JAVA_HOME).

function Open-EnvRegistryKey {
    param([ValidateSet('User', 'Machine')][string]$Scope, [bool]$Writable = $false)
    if ($Scope -eq 'Machine') {
        [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Control\Session Manager\Environment', $Writable)
    }
    else {
        [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $Writable)
    }
}

function Get-EnvRegistryValue {
    param([string]$Name, [string]$Scope)
    $key = Open-EnvRegistryKey -Scope $Scope
    try { $key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames) }
    finally { $key.Close() }
}

function Set-EnvRegistryValue {
    param([string]$Name, [string]$Value, [string]$Scope, [Microsoft.Win32.RegistryValueKind]$Kind = 'String')
    if ($script:DryRun) { Write-Log "[DRY-RUN] $Scope $Name = $Value"; return }
    $key = Open-EnvRegistryKey -Scope $Scope -Writable $true
    try { $key.SetValue($Name, $Value, $Kind) }
    finally { $key.Close() }
}

function Remove-EnvRegistryValue {
    param([string]$Name, [string]$Scope)
    if ($script:DryRun) { Write-Log "[DRY-RUN] Se eliminaria $Scope $Name"; return }
    $key = Open-EnvRegistryKey -Scope $Scope -Writable $true
    try { $key.DeleteValue($Name, $false) }
    finally { $key.Close() }
}

function Set-EnvVariable {
    param([string]$Name, [string]$Value, [string]$Scope)
    $current = Get-EnvRegistryValue -Name $Name -Scope $Scope
    if ($current -eq $Value) {
        Write-Log "$Name ya apunta a $Value" -Level Ok
    }
    else {
        Set-EnvRegistryValue -Name $Name -Value $Value -Scope $Scope
        $from = if ($current) { " (antes: $current)" } else { '' }
        if (-not $script:DryRun) { Write-Log "$Name = $Value$from" -Level Ok }
    }
    if (-not $script:DryRun) { Set-Item -Path "Env:$Name" -Value $Value }
}

function Format-PathEntry([string]$Entry) {
    [Environment]::ExpandEnvironmentVariables($Entry).Trim().TrimEnd('\').ToLowerInvariant()
}

# Antepone entradas al PATH del scope indicado, sin duplicar.
function Add-PathEntries {
    param([string[]]$Entries, [string]$Scope)
    $raw = Get-EnvRegistryValue -Name 'Path' -Scope $Scope
    $current = @(if ($raw) { $raw.Split(';') | Where-Object { $_.Trim() } })
    $currentNorm = @($current | ForEach-Object { Format-PathEntry $_ })

    $toAdd = @($Entries | Where-Object { $currentNorm -notcontains (Format-PathEntry $_) })
    foreach ($entry in $Entries) {
        if ($toAdd -notcontains $entry) { Write-Log "PATH ya contiene $entry" -Level Ok }
    }
    if ($toAdd.Count -gt 0) {
        Set-EnvRegistryValue -Name 'Path' -Value (($toAdd + $current) -join ';') -Scope $Scope -Kind ExpandString
        foreach ($entry in $toAdd) { Write-Log "PATH += $entry" -Level Ok }
    }

    # Refresca la sesion actual para poder usar java/mvn sin abrir otra terminal
    $sessionNorm = @($env:Path.Split(';') | ForEach-Object { Format-PathEntry $_ })
    $resolved = @($Entries | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_) } |
        Where-Object { $sessionNorm -notcontains (Format-PathEntry $_) })
    if ($resolved.Count -gt 0 -and -not $script:DryRun) { $env:Path = (($resolved + $env:Path) -join ';') }
}


function Get-EnvOptions {
    param($Config)
    [pscustomobject]@{
        Scope        = Get-ConfigValue $Config 'scope' 'User'
        JavaPath     = [bool](Get-ConfigValue $Config 'java.addToPath' $true)
        MavenPath    = [bool](Get-ConfigValue $Config 'maven.addToPath' $true)
        SetMavenHome = [bool](Get-ConfigValue $Config 'maven.setMavenHome' $true)
    }
}

# $Java / $Maven: entradas elegidas con Select-ToolVersion (pueden ser $null para omitir).
function Invoke-EnvSetup {
    param($Config, $Java, $Maven)
    $t = Get-EnvOptions $Config

    Write-Log "Configurando variables de entorno (scope: $($t.Scope))" -Level Step
    if ($t.Scope -notin @('User', 'Machine')) { throw "scope debe ser 'User' o 'Machine' (valor: $($t.Scope))" }
    if ($t.Scope -eq 'Machine' -and -not (Test-IsAdmin)) {
        throw "scope 'Machine' requiere ejecutar PowerShell como administrador."
    }

    $pathEntries = @()

    if ($Java) {
        Write-Log "Java $($Java.Name) ($((@($Java.Version, $Java.Vendor) | Where-Object { $_ }) -join ', '))"
        Set-EnvVariable -Name 'JAVA_HOME' -Value $Java.Home -Scope $t.Scope
        if ($t.JavaPath) { $pathEntries += '%JAVA_HOME%\bin' }
        # Si este JDK tiene truststore de usuario (sus certificados), Java debe usarlo; si no, se limpia
        Sync-JavaTruststoreEnv -Config $Config -JavaHome $Java.Home
    }
    else {
        Write-Log 'No hay versiones de Java en settings.json (java.versions), se omite JAVA_HOME.' -Level Warn
    }

    if ($Maven) {
        Write-Log "Maven $($Maven.Name)"
        Set-EnvVariable -Name 'M2_HOME' -Value $Maven.Home -Scope $t.Scope
        if ($t.SetMavenHome) { Set-EnvVariable -Name 'MAVEN_HOME' -Value $Maven.Home -Scope $t.Scope }
        if ($t.MavenPath) { $pathEntries += '%M2_HOME%\bin' }
    }
    else {
        Write-Log 'No hay versiones de Maven en settings.json (maven.versions), se omite M2_HOME.' -Level Warn
    }

    if ($pathEntries.Count -gt 0) { Add-PathEntries -Entries $pathEntries -Scope $t.Scope }
    if (-not $script:DryRun) { Send-EnvironmentChange }

    # El PATH de Machine va antes que el de User: avisar si otro java gana
    $cmd = Get-Command java -ErrorAction SilentlyContinue
    if ($Java -and -not $script:DryRun -and $cmd -and -not $cmd.Source.StartsWith($Java.Home, [StringComparison]::OrdinalIgnoreCase)) {
        Write-Log "Ojo: 'java' resuelve a $($cmd.Source). Revisa el PATH del sistema (p.ej. Oracle\Java\javapath)." -Level Warn
    }
    Write-Log 'Variables configuradas. Abre una terminal nueva para que otros procesos las vean.' -Level Ok
    [ordered]@{
        scope = $t.Scope
        java  = $(if ($Java) { [ordered]@{ name = $Java.Name; version = $Java.Version; home = $Java.Home } })
        maven = $(if ($Maven) { [ordered]@{ name = $Maven.Name; version = $Maven.Version; home = $Maven.Home } })
        dryRun = [bool]$script:DryRun
    }
}

function Show-EnvStatus {
    param($Config, [string]$ConfigDir)
    $t = Get-EnvOptions $Config
    Write-Log "Estado de variables de entorno (scope: $($t.Scope))" -Level Step
    $vars = [ordered]@{}
    foreach ($name in 'JAVA_HOME', 'M2_HOME', 'MAVEN_HOME', 'JAVA_TOOL_OPTIONS') {
        $value = Get-EnvRegistryValue -Name $name -Scope $t.Scope
        $vars[$name] = $value
        Write-Log ("{0,-17} = {1}" -f $name, $(if ($value) { $value } else { '(no definida)' }))
    }
    $versions = Show-ToolVersions -Config $Config -ConfigDir $ConfigDir -NoDiscovery

    Write-Log 'Herramientas en el PATH de esta sesion' -Level Step
    $tools = [ordered]@{}
    foreach ($tool in 'java', 'mvn', 'keytool') {
        $cmd = Get-Command $tool -ErrorAction SilentlyContinue
        $tools[$tool] = $(if ($cmd) { $cmd.Source })
        if ($cmd) { Write-Log "$tool -> $($cmd.Source)" -Level Ok } else { Write-Log "$tool no esta en el PATH de esta sesion" -Level Warn }
    }
    [ordered]@{ scope = $t.Scope; variables = $vars; versions = $versions; tools = $tools }
}
