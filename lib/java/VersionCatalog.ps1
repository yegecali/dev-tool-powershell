# Catalogo de versiones de Java/Maven (settings.json -> java.versions / maven.versions) y su deteccion.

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

function ConvertTo-ToolEntryData($e) {
    [ordered]@{ name = $e.Name; version = $e.Version; vendor = $e.Vendor; home = $e.Home; exists = $e.Valid; default = $e.IsDefault; active = $e.IsActive }
}
