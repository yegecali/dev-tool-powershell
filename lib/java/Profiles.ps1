# Perfiles por empresa (config\profiles.json) y estado del perfil activo
# (%LOCALAPPDATA%\dev-tool\state.json, con las variables que puso para quitarlas al cambiar).

$script:ProxyVars = @('HTTP_PROXY', 'HTTPS_PROXY', 'NO_PROXY')

function Get-DevToolStatePath { Join-Path $env:LOCALAPPDATA 'dev-tool\state.json' }

function Get-DevToolState {
    $file = Get-DevToolStatePath
    if (Test-Path $file) { try { return Get-Content $file -Raw | ConvertFrom-Json } catch { } }
    [pscustomobject]@{ activeProfile = $null; appliedAt = $null; envKeys = @() }
}

function Save-DevToolState($State) {
    $file = Get-DevToolStatePath
    New-Item -ItemType Directory -Force (Split-Path $file) | Out-Null
    Set-Content -Path $file -Value (ConvertTo-Json $State -Depth 5) -Encoding UTF8
}

function Get-ProfilesConfig {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path $Path)) { throw "No existe $Path. Crea config\profiles.json (ver README)." }
    $json = Read-JsonFile $Path
    $configDir = Split-Path (Resolve-Path $Path).Path -Parent
    $profiles = @(foreach ($p in @(Get-ConfigValue $json 'profiles' @())) {
            $name = [string](Get-ConfigValue $p 'name')
            if (-not $name) { continue }
            $proxy = Get-ConfigValue $p 'proxy'
            $envMap = [ordered]@{}
            $envObj = Get-ConfigValue $p 'env'
            if ($envObj) { foreach ($prop in $envObj.PSObject.Properties) { $envMap[$prop.Name] = $(if ($null -eq $prop.Value) { $null } else { [string]$prop.Value }) } }
            [pscustomobject]@{
                Name          = $name
                Description   = Get-ConfigValue $p 'description' ''
                Java          = Get-ConfigValue $p 'java'
                Maven         = Get-ConfigValue $p 'maven'
                MavenSettings = Get-ConfigValue $p 'mavenSettings'
                DomainsFile   = Resolve-ConfigPath (Get-ConfigValue $p 'domainsFile') $configDir
                InstallCerts  = [bool](Get-ConfigValue $p 'installCerts' $false)
                Proxy         = $(if ($proxy) {
                        [ordered]@{
                            HTTP_PROXY  = Get-ConfigValue $proxy 'http'
                            HTTPS_PROXY = Get-ConfigValue $proxy 'https' (Get-ConfigValue $proxy 'http')
                            NO_PROXY    = Get-ConfigValue $proxy 'noProxy'
                        }
                    })
                Env           = $envMap
            }
        })
    [pscustomobject]@{ Path = $Path; Profiles = $profiles }
}

function Find-DevToolProfile($Cfg, [string]$Name) {
    $p = $Cfg.Profiles | Where-Object { $_.Name -eq $Name } | Select-Object -First 1
    if (-not $p) { throw (New-UsageError "No existe el perfil '$Name'. Disponibles: $(($Cfg.Profiles | ForEach-Object Name) -join ', ')") }
    $p
}

function Show-DevToolProfiles {
    param($Cfg)
    $state = Get-DevToolState
    Write-Log "Perfiles en $($Cfg.Path)" -Level Step
    if ($Cfg.Profiles.Count -eq 0) { Write-Log 'No hay perfiles definidos.' -Level Warn }
    foreach ($p in $Cfg.Profiles) {
        $active = $p.Name -eq $state.activeProfile
        $parts = @()
        if ($p.Java) { $parts += "java $($p.Java)" }
        if ($p.Maven) { $parts += "maven $($p.Maven)" }
        if ($p.MavenSettings) { $parts += "settings.xml $($p.MavenSettings)" }
        if ($p.Proxy) { $parts += "proxy $($p.Proxy.HTTP_PROXY)" }
        if ($p.Env.Count) { $parts += "$($p.Env.Count) variable(s)" }
        if ($p.InstallCerts) { $parts += 'certificados' }
        Write-Log ("{0,-16} {1}{2}" -f $p.Name, $(if ($p.Description) { "$($p.Description) - " }), ($parts -join ', ')) -Level $(if ($active) { 'Ok' } else { 'Info' })
        if ($active) { Write-Host "                   (ACTIVO desde $($state.appliedAt))" -ForegroundColor DarkGreen }
    }
    [ordered]@{
        active = $state.activeProfile; appliedAt = $state.appliedAt
        profiles = @($Cfg.Profiles | ForEach-Object {
                [ordered]@{
                    name = $_.Name; description = $_.Description; java = $_.Java; maven = $_.Maven; mavenSettings = $_.MavenSettings
                    proxy = $_.Proxy; env = $_.Env; installCerts = $_.InstallCerts; active = ($_.Name -eq $state.activeProfile)
                }
            })
    }
}

# Define o quita (valor vacio/null) una variable de entorno del usuario y de la sesion actual.
function Set-OrClearEnvVariable([string]$Name, $Value, [string]$Scope) {
    if ($null -ne $Value -and "$Value" -ne '') { Set-EnvVariable -Name $Name -Value ([Environment]::ExpandEnvironmentVariables("$Value")) -Scope $Scope; return }
    if ($null -ne (Get-EnvRegistryValue -Name $Name -Scope $Scope)) {
        Remove-EnvRegistryValue -Name $Name -Scope $Scope
        if (-not $script:DryRun) { Remove-Item "Env:$Name" -ErrorAction SilentlyContinue }
        Write-Log "$Name eliminada" -Level Ok
    }
}
