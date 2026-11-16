# Catalogo de versiones de Java/Maven (settings.json -> java.versions / maven.versions),
# seleccion de la version a usar y deteccion de instalaciones en el equipo.

$script:ToolInfo = @{
    java  = @{ Label = 'Java'; Exe = 'bin\java.exe'; EnvVar = 'JAVA_HOME' }
    maven = @{ Label = 'Maven'; Exe = 'bin\mvn.cmd'; EnvVar = 'M2_HOME' }
}

# Carpetas donde se buscan instalaciones (ademas de settings.json -> discoveryPaths).
$script:DiscoveryRoots = @(
    'C:\Program Files\Java', 'C:\Program Files (x86)\Java', 'C:\Program Files\Eclipse Adoptium',
    'C:\Program Files\Microsoft', 'C:\Program Files\Zulu', 'C:\Program Files\Amazon Corretto',
    'C:\Program Files\BellSoft', 'C:\Program Files\Semeru', "$env:USERPROFILE\.jdks",
    'C:\bin', 'C:\tools', 'C:\java', 'C:\dev', 'C:\maven', 'C:\Program Files\Apache', 'C:\Program Files\Maven'
)

function Get-ReleaseProperty([string]$JavaHome, [string]$Key) {
    $release = Join-Path $JavaHome 'release'
    if (-not (Test-Path $release)) { return $null }
    $m = Select-String -Path $release -Pattern "^$Key=`"?([^`"]*)`"?" | Select-Object -First 1
    if ($m) { $m.Matches[0].Groups[1].Value }
}

function Get-JdkVersion([string]$JavaHome) {
    $v = Get-ReleaseProperty $JavaHome 'JAVA_VERSION'
    if ($v) { return $v }
    $java = Join-Path $JavaHome 'bin\java.exe'
    if (Test-Path $java) {
        $out = (Invoke-Native $java @('-version') -Silent).Output -join ' '
        if ($out -match 'version "([^"]+)"') { return $Matches[1] }
    }
    $null
}

function Get-MavenVersion([string]$MavenHome) {
    $jar = Get-ChildItem (Join-Path $MavenHome 'lib') -Filter 'maven-core-*.jar' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($jar -and $jar.BaseName -match '^maven-core-(.+)$') { $Matches[1] }
}

# "1.8.0_202" -> "8", "21.0.12" -> "21"
function Get-JavaMajor([string]$Version) {
    if ($Version -match '^1\.(\d+)') { return $Matches[1] }
    if ($Version -match '^(\d+)') { return $Matches[1] }
    $Version
}

function New-ToolEntry {
    param([string]$Tool, [string]$HomePath, [string]$Name)
    $valid = Test-Path (Join-Path $HomePath $script:ToolInfo[$Tool].Exe)
    $version = $null
    $vendor = ''
    if ($valid) {
        if ($Tool -eq 'java') {
            $version = Get-JdkVersion $HomePath
            $vendor = [string](Get-ReleaseProperty $HomePath 'IMPLEMENTOR')
        }
        else { $version = Get-MavenVersion $HomePath }
    }
    if (-not $Name) {
        $Name = if (-not $version) { Split-Path $HomePath -Leaf } elseif ($Tool -eq 'java') { Get-JavaMajor $version } else { $version }
    }
    [pscustomobject]@{
        Tool = $Tool; Name = $Name; Home = $HomePath; Version = $version; Vendor = $vendor
        Valid = $valid; IsDefault = $false; IsActive = $false
    }
}

# Acepta "java": { "default": "21", "versions": [ {name, home}, ... ] }, "java": [ ... ] o el formato viejo "java": { "home": ... }.
function Get-ToolVersions {
    param($Config, [string]$ConfigDir, [ValidateSet('java', 'maven')][string]$Tool)
    $section = Get-ConfigValue $Config $Tool
    $default = $null
    if ($section -is [array]) { $entries = $section }
    else {
        $entries = @(Get-ConfigValue $section 'versions' @())
        $legacy = Get-ConfigValue $section 'home'
        if ($entries.Count -eq 0 -and $legacy) { $entries = @([pscustomobject]@{ home = $legacy }) }
        $default = Get-ConfigValue $section 'default'
    }

    $scope = Get-ConfigValue $Config 'scope' 'User'
    $active = Get-EnvRegistryValue -Name $script:ToolInfo[$Tool].EnvVar -Scope $scope
    if (-not $active) { $active = [Environment]::GetEnvironmentVariable($script:ToolInfo[$Tool].EnvVar) }

    $list = @(foreach ($e in $entries) {
            $homePath = Resolve-ConfigPath (Get-ConfigValue $e 'home') $ConfigDir
            if (-not $homePath) { continue }
            $entry = New-ToolEntry -Tool $Tool -HomePath $homePath -Name (Get-ConfigValue $e 'name')
            $entry.IsActive = $active -and ($active.TrimEnd('\') -eq $homePath)
            if ($e.PSObject.Properties['default'] -and $e.default -eq $true) { $entry.IsDefault = $true }
            $entry
        })

    if ($default) { $list | Where-Object { $_.Name -eq $default } | ForEach-Object { $_.IsDefault = $true } }
    if (-not ($list | Where-Object IsDefault)) {
        $first = $list | Where-Object Valid | Select-Object -First 1
        if ($first) { $first.IsDefault = $true }
    }
    $list
}

# Busca por nombre, por version ("17", "17.0.9", "8" -> 1.8.x), por ruta o por nombre de carpeta.
function Find-ToolVersion {
    param($Versions, [string]$Requested)
    $r = $Requested.Trim()
    $checks = @(
        { param($v) $v.Name -eq $r },
        { param($v) $v.Version -and ($v.Version -eq $r -or $v.Version.StartsWith("$r.") -or $v.Version.StartsWith("${r}_") -or $v.Version -match "^1\.$([regex]::Escape($r))([._]|$)") },
        { param($v) $v.Home -eq $r.TrimEnd('\') -or (Split-Path $v.Home -Leaf) -eq $r }
    )
    foreach ($check in $checks) {
        $found = @($Versions | Where-Object { & $check $_ })
        if ($found.Count -gt 0) { return ($found | Sort-Object { -not $_.Valid } | Select-Object -First 1) }
    }
    $null
}

function Format-ToolEntry($v) {
    $details = @($v.Version, $v.Vendor) | Where-Object { $_ }
    $flags = @()
    if ($v.IsDefault) { $flags += 'default' }
    if ($v.IsActive) { $flags += 'activa' }
    if (-not $v.Valid) { $flags += 'NO EXISTE' }
    $text = "{0,-8} {1,-32} {2}" -f $v.Name, ($details -join ', '), $v.Home
    if ($flags) { $text += "  ($($flags -join ', '))" }
    $text
}

<#
  Devuelve la version a usar:
    -Requested  nombre/version pedida ("all" con -AllowAll devuelve todas las validas)
    -NoPrompt   no pregunta: usa la activa (con -PreferActive) o la default
  Si hay varias y no se indico nada, pregunta al usuario.
#>
function Select-ToolVersion {
    param(
        $Config, [string]$ConfigDir, [ValidateSet('java', 'maven')][string]$Tool,
        [string]$Requested, [switch]$NoPrompt, [switch]$PreferActive, [switch]$AllowAll
    )
    $label = $script:ToolInfo[$Tool].Label
    $versions = @(Get-ToolVersions -Config $Config -ConfigDir $ConfigDir -Tool $Tool)
    if ($versions.Count -eq 0) { return $null }
    $valid = @($versions | Where-Object Valid)

    if ($Requested) {
        if ($AllowAll -and $Requested -match '^(all|todas)$') { return $valid }
        $found = Find-ToolVersion $versions $Requested
        if (-not $found) { throw "No hay $label '$Requested' en settings.json. Disponibles: $(($versions | ForEach-Object Name) -join ', ')" }
        if (-not $found.Valid) { throw "$label '$($found.Name)' no existe en $($found.Home)" }
        return $found
    }

    if ($valid.Count -eq 0) { throw "Ninguna version de $label configurada en settings.json existe en disco." }
    $default = $versions | Where-Object { $_.IsDefault -and $_.Valid } | Select-Object -First 1
    if (-not $default) { $default = $valid[0] }
    if ($PreferActive) {
        $active = $valid | Where-Object IsActive | Select-Object -First 1
        if ($active) { $default = $active }
    }
    if ($valid.Count -eq 1 -or $NoPrompt) { return $default }
    if ($script:NonInteractive) {
        $flag = if ($Tool -eq 'java') { '-JavaVersion' } else { '-MavenVersion' }
        Write-Log "Modo no interactivo: se usa $label $($default.Name) ($($default.Home)). Para otra version usa $flag." -Level Warn
        return $default
    }

    Write-Host ''
    Write-Host "Versiones de $label configuradas:" -ForegroundColor Cyan
    for ($i = 0; $i -lt $versions.Count; $i++) {
        $color = if ($versions[$i].Valid) { 'Gray' } else { 'DarkGray' }
        Write-Host ("  [{0}] {1}" -f ($i + 1), (Format-ToolEntry $versions[$i])) -ForegroundColor $color
    }
    if ($AllowAll) { Write-Host '  [A] Todas' }

    while ($true) {
        $answer = Read-Host "Version de $label a usar [Enter = $($default.Name)]"
        if (-not $answer) { return $default }
        if ($AllowAll -and $answer -match '^(a|all|todas)$') { return $valid }
        $n = 0
        $pick = if ([int]::TryParse($answer, [ref]$n) -and $n -ge 1 -and $n -le $versions.Count) { $versions[$n - 1] } else { Find-ToolVersion $versions $answer }
        if ($pick -and $pick.Valid) { return $pick }
        Write-Log 'Opcion invalida o la version no existe en disco.' -Level Warn
    }
}

# Busca JDKs y Mavens instalados en carpetas comunes, el PATH y JAVA_HOME/M2_HOME.
function Find-InstalledTools {
    param($Config, [ValidateSet('java', 'maven')][string]$Tool)
    $roots = @($script:DiscoveryRoots) + @(Get-ConfigValue $Config 'discoveryPaths' @() | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_) })
    $candidates = New-Object System.Collections.Generic.List[string]
    foreach ($root in $roots | Where-Object { $_ -and (Test-Path $_) }) {
        $candidates.Add($root)
        Get-ChildItem $root -Directory -Depth 1 -ErrorAction SilentlyContinue | ForEach-Object { $candidates.Add($_.FullName) }
    }
    $exe = $script:ToolInfo[$Tool].Exe
    $envHome = [Environment]::GetEnvironmentVariable($script:ToolInfo[$Tool].EnvVar)
    if ($envHome) { $candidates.Add($envHome) }
    $cmd = Get-Command $(if ($Tool -eq 'java') { 'java' } else { 'mvn' }) -ErrorAction SilentlyContinue
    if ($cmd) { $candidates.Add((Split-Path (Split-Path $cmd.Source -Parent) -Parent)) }

    $candidates | ForEach-Object { $_.TrimEnd('\') } | Sort-Object -Unique |
        Where-Object { (Test-Path (Join-Path $_ $exe)) -and $_ -notmatch '\\jre$' } |
        ForEach-Object { New-ToolEntry -Tool $Tool -HomePath $_ }
}

function ConvertTo-ToolEntryData($e) {
    [ordered]@{ name = $e.Name; version = $e.Version; vendor = $e.Vendor; home = $e.Home; exists = $e.Valid; default = $e.IsDefault; active = $e.IsActive }
}

function Show-ToolVersions {
    param($Config, [string]$ConfigDir, [switch]$NoDiscovery)
    $data = [ordered]@{}
    foreach ($tool in 'java', 'maven') {
        $label = $script:ToolInfo[$tool].Label
        $configured = @(Get-ToolVersions -Config $Config -ConfigDir $ConfigDir -Tool $tool)
        Write-Log "$label configurado en settings.json ($tool.versions)" -Level Step
        if ($configured.Count -eq 0) { Write-Log 'Ninguna version configurada.' -Level Warn }
        $configured | ForEach-Object { Write-Log (Format-ToolEntry $_) -Level $(if ($_.Valid) { 'Info' } else { 'Warn' }) }
        $data[$tool] = [ordered]@{ configured = @($configured | ForEach-Object { ConvertTo-ToolEntryData $_ }); discovered = @() }

        if ($NoDiscovery) { continue }
        $known = @($configured | ForEach-Object { $_.Home.ToLowerInvariant() })
        $extra = @(Find-InstalledTools -Config $Config -Tool $tool | Where-Object { $known -notcontains $_.Home.ToLowerInvariant() })
        $data[$tool].discovered = @($extra | ForEach-Object { ConvertTo-ToolEntryData $_ })
        if ($extra.Count -eq 0) { Write-Log "No se encontraron otras instalaciones de $label." -Level Ok; continue }
        Write-Log "Instalaciones de $label encontradas que no estan en settings.json:" -Level Warn
        $extra | ForEach-Object { Write-Log (Format-ToolEntry $_) }
        Write-Host "   Para agregarlas, copia en settings.json -> $tool.versions:" -ForegroundColor DarkGray
        $extra | ForEach-Object {
            Write-Host ('     { "name": "' + $_.Name + '", "home": "' + ($_.Home -replace '\\', '\\') + '" },') -ForegroundColor DarkGray
        }
    }
    $data
}

# --- Comandos de alto nivel (usados por dev-tool.ps1 y el menu) ---

function Invoke-EnvCommand {
    param($Ctx, [string]$JavaVersion, [string]$MavenVersion, [switch]$UseDefault)
    $java = Select-ToolVersion -Config $Ctx.Config -ConfigDir $Ctx.ConfigDir -Tool java -Requested $JavaVersion -NoPrompt:$UseDefault
    $maven = Select-ToolVersion -Config $Ctx.Config -ConfigDir $Ctx.ConfigDir -Tool maven -Requested $MavenVersion -NoPrompt:$UseDefault
    Invoke-EnvSetup -Config $Ctx.Config -Java $java -Maven $maven
}

function Invoke-CertsCommand {
    param($Ctx, [string]$JavaVersion, [switch]$UseDefault, [switch]$Force, [switch]$CheckOnly, $Jdks)
    if (-not $Jdks) {
        $Jdks = @(Select-ToolVersion -Config $Ctx.Config -ConfigDir $Ctx.ConfigDir -Tool java -Requested $JavaVersion `
                -NoPrompt:($UseDefault -or $CheckOnly) -PreferActive:$CheckOnly -AllowAll)
    }
    $Jdks = @($Jdks | Where-Object { $_ })
    if ($Jdks.Count -eq 0) {
        Write-Log 'No hay versiones de Java en settings.json; se usa JAVA_HOME.' -Level Warn
        return , @(Invoke-CertSetup -Config $Ctx.Config -ConfigDir $Ctx.ConfigDir -DomainsPath $Ctx.DomainsPath -Force:$Force -CheckOnly:$CheckOnly)
    }
    $failed = @()
    $results = foreach ($jdk in $Jdks) {
        Write-Log "JDK $($jdk.Name) ($($jdk.Version)) - $($jdk.Home)" -Level Step
        try {
            $r = Invoke-CertSetup -Config $Ctx.Config -ConfigDir $Ctx.ConfigDir -DomainsPath $Ctx.DomainsPath -JavaHome $jdk.Home -Force:$Force -CheckOnly:$CheckOnly
            if ($r) { $r.jdk = $jdk.Name; $r }
        }
        catch {
            Write-Log $_.Exception.Message -Level Error
            $failed += "$($jdk.Name) ($($_.Exception.Message))"
        }
    }
    if ($failed) { throw "Hubo errores con los JDK: $($failed -join '; ')" }
    , @($results)
}

function Invoke-StatusCommand {
    param($Ctx)
    [ordered]@{
        environment  = (Show-EnvStatus -Config $Ctx.Config -ConfigDir $Ctx.ConfigDir)
        certificates = (Invoke-CertsCommand -Ctx $Ctx -CheckOnly)
    }
}

# ---------- Registro de comandos ----------

$javaParam = { New-DevToolParam JavaVersion -Alias 'Java' -Help 'Version de java.versions (name, 17, 17.0.9 o ruta)' }
$mavenParam = { New-DevToolParam MavenVersion -Alias 'Maven' -Help 'Version de maven.versions' }
$defaultParam = { New-DevToolParam UseDefault -Type switch -Help 'No preguntar: usar la version default' }

Register-DevToolCommand 'Versions' 'Versiones de Java/Maven configuradas e instalaciones detectadas' -Group 'Java y Maven' -NeedsSettings -Actions @(
    New-DevToolAction '' 'Lista las versiones (default, activa, inexistentes) y las instalaciones no configuradas' `
        -Run { param($p, $ctx) Show-ToolVersions -Config $ctx.Config -ConfigDir $ctx.ConfigDir }
)
Register-DevToolCommand 'Env' 'Define JAVA_HOME, M2_HOME, MAVEN_HOME y el PATH del usuario' -Group 'Java y Maven' -NeedsSettings -Actions @(
    New-DevToolAction '' 'Configura las variables con la version elegida (pregunta si hay varias, salvo -UseDefault o modo no interactivo)' -Effect write `
        -Params @((& $javaParam); (& $mavenParam); (& $defaultParam)) `
        -Examples @('dev-tool Env -JavaVersion 17 -MavenVersion 3.9.9') `
        -Run { param($p, $ctx) Invoke-EnvCommand -Ctx $ctx -JavaVersion $p.JavaVersion -MavenVersion $p.MavenVersion -UseDefault:$p.UseDefault }
)
Register-DevToolCommand 'Certs' 'Instala en el cacerts los certificados de los dominios de domains.json' -Group 'Java y Maven' -NeedsSettings -Actions @(
    New-DevToolAction '' 'Descarga e importa los certificados (-JavaVersion all = todos los JDK)' -Effect write -Params @(
        (& $javaParam); (& $defaultParam)
        New-DevToolParam Force -Type switch -Help 'Reimportar aunque ya existan'
    ) -Run { param($p, $ctx) Invoke-CertsCommand -Ctx $ctx -JavaVersion $p.JavaVersion -UseDefault:$p.UseDefault -Force:$p.Force }
)
Register-DevToolCommand 'All' 'Elegir versiones + Env + Certs con el mismo JDK' -Group 'Java y Maven' -NeedsSettings -Actions @(
    New-DevToolAction '' 'Prepara el entorno completo' -Effect write -Params @(
        (& $javaParam); (& $mavenParam); (& $defaultParam)
        New-DevToolParam Force -Type switch -Help 'Reimportar certificados aunque ya existan'
    ) -Steps @(
        @{ Name = 'Elegir versiones de Java/Maven'; Run = {
                param($p, $ctx, $state)
                if ($p.JavaVersion -match '^(all|todas)$') { throw (New-UsageError 'All configura un solo JAVA_HOME: usa -JavaVersion <version> (o Certs -JavaVersion all).') }
                $state.Java = Select-ToolVersion -Config $ctx.Config -ConfigDir $ctx.ConfigDir -Tool java -Requested $p.JavaVersion -NoPrompt:$p.UseDefault
                $state.Maven = Select-ToolVersion -Config $ctx.Config -ConfigDir $ctx.ConfigDir -Tool maven -Requested $p.MavenVersion -NoPrompt:$p.UseDefault
                if ($state.Java) { Write-Log "Java  -> $($state.Java.Name) ($($state.Java.Home))" }
                if ($state.Maven) { Write-Log "Maven -> $($state.Maven.Name) ($($state.Maven.Home))" }
            }
        }
        @{ Name = 'Variables de entorno'; Run = { param($p, $ctx, $state) Invoke-EnvSetup -Config $ctx.Config -Java $state.Java -Maven $state.Maven } }
        @{ Name = 'Certificados (cacerts)'; Run = { param($p, $ctx, $state) Invoke-CertsCommand -Ctx $ctx -Jdks @($state.Java) -Force:$p.Force } }
    )
)
Register-DevToolCommand 'Status' 'Estado de variables, herramientas en el PATH y certificados' -Group 'Java y Maven' -NeedsSettings -Actions @(
    New-DevToolAction '' 'No modifica nada' -Steps @(
        @{ Name = 'Estado de variables de entorno'; Run = { param($p, $ctx, $state) Show-EnvStatus -Config $ctx.Config -ConfigDir $ctx.ConfigDir } }
        @{ Name = 'Estado de certificados'; Run = { param($p, $ctx, $state) Invoke-CertsCommand -Ctx $ctx -CheckOnly } }
    )
)

# JDK para una herramienta (Kafka, H2...): javaHome directo > javaVersion de settings.json > fallback.
function Resolve-ToolJavaHome {
    param($Json, [string]$ConfigDir, [string]$FallbackJavaHome, $JavaVersions, [string]$ConfigName)
    $javaHome = Resolve-ConfigPath (Get-ConfigValue $Json 'javaHome') $ConfigDir
    $javaVersion = Get-ConfigValue $Json 'javaVersion'
    if (-not $javaHome -and $javaVersion) {
        $match = Find-ToolVersion @($JavaVersions) ([string]$javaVersion)
        if (-not $match -or -not $match.Valid) { throw "${ConfigName}: javaVersion '$javaVersion' no existe en settings.json -> java.versions." }
        $javaHome = $match.Home
    }
    if (-not $javaHome) { $javaHome = $FallbackJavaHome }
    $javaHome
}
