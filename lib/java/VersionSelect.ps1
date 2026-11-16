# Eleccion de la version a usar (pregunta, default o modo no interactivo) e instalaciones del equipo.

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
    $valid = @($versions | Where-Object Valid)

    if ($Requested) {
        if ($AllowAll -and $Requested -match '^(all|todas)$') { return $valid }
        $found = if ($versions.Count) { Find-ToolVersion $versions $Requested }
        # Una carpeta que no esta en settings.json tambien sirve (p.ej. un JDK en otra ruta de la laptop)
        if (-not $found) { $found = Get-ToolVersionFromPath $Tool $Requested }
        if (-not $found) {
            $names = if ($versions.Count) { ($versions | ForEach-Object Name) -join ', ' } else { 'ninguna' }
            throw "No hay $label '$Requested' en settings.json (disponibles: $names). Tambien puedes pasar la carpeta de la instalacion."
        }
        if (-not $found.Valid) { throw "$label '$($found.Name)' no existe en $($found.Home)" }
        return $found
    }
    if ($versions.Count -eq 0) { return $null }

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

# -JavaVersion / -MavenVersion con una carpeta que no esta en settings.json: se usa si tiene bin\java.exe o
# bin\mvn.cmd. $null si $Requested no parece una ruta.
function Get-ToolVersionFromPath([string]$Tool, [string]$Requested) {
    if ($Requested -notmatch '[\\/:]') { return $null }
    $label = $script:ToolInfo[$Tool].Label
    $exe = $script:ToolInfo[$Tool].Exe
    $path = [Environment]::ExpandEnvironmentVariables($Requested.Trim().Trim('"'))
    if (-not (Test-Path $path -PathType Container)) { throw "No existe la carpeta $path." }
    $homePath = (Resolve-Path $path).Path.TrimEnd('\')
    # Se acepta tambien la carpeta bin (C:\jdk\bin -> C:\jdk)
    if (-not (Test-Path (Join-Path $homePath $exe)) -and (Split-Path $homePath -Leaf) -ieq 'bin') { $homePath = Split-Path $homePath -Parent }
    if (-not (Test-Path (Join-Path $homePath $exe))) { throw "$homePath no es una instalacion de ${label}: no tiene $exe." }
    $section = if ($Tool -eq 'java') { 'java' } else { 'maven' }
    Write-Log "$label en $homePath no esta en settings.json: se usa igual. Para tenerla siempre a mano, agregala a $section.versions." -Level Warn
    New-ToolEntry -Tool $Tool -HomePath $homePath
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
