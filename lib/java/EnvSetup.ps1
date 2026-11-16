# Configuracion de JAVA_HOME / M2_HOME / MAVEN_HOME / PATH con las versiones elegidas, y su estado.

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
