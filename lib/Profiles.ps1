# Perfiles por empresa (config\profiles.json): un solo comando cambia JDK, Maven, settings.xml,
# proxy, variables de entorno y (opcional) certificados. El perfil activo y las variables que puso
# quedan en %LOCALAPPDATA%\dev-tool\state.json, para quitarlas al cambiar a otro perfil.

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

# Pasos de "Profile Use". $state es compartido entre pasos.
function Get-ProfileUseSteps {
    @(
        @{ Name = 'Perfil'; Run = {
                param($p, $ctx, $state)
                $state.Cfg = Get-ProfilesConfig $ctx.ProfilesConfigPath
                $state.Profile = Find-DevToolProfile $state.Cfg $p.Name
                Write-Log "Perfil '$($state.Profile.Name)'$(if ($state.Profile.Description) { ": $($state.Profile.Description)" })"
            }
        }
        @{ Name = 'Java y Maven'; Run = {
                param($p, $ctx, $state)
                $prof = $state.Profile
                if (-not $prof.Java -and -not $prof.Maven) { Write-Log 'El perfil no define java ni maven: se mantienen los actuales.'; return }
                $state.Java = if ($prof.Java) { Select-ToolVersion -Config $ctx.Config -ConfigDir $ctx.ConfigDir -Tool java -Requested $prof.Java }
                $maven = if ($prof.Maven) { Select-ToolVersion -Config $ctx.Config -ConfigDir $ctx.ConfigDir -Tool maven -Requested $prof.Maven }
                Invoke-EnvSetup -Config $ctx.Config -Java $state.Java -Maven $maven
            }
        }
        @{ Name = 'Maven settings.xml'; Run = {
                param($p, $ctx, $state)
                if (-not $state.Profile.MavenSettings) { Write-Log 'El perfil no define mavenSettings: se mantiene el actual.'; return }
                Use-M2SettingsProfile (Get-M2SettingsConfig $ctx.Config $ctx.ConfigDir) $state.Profile.MavenSettings
            }
        }
        @{ Name = 'Proxy y variables'; Run = {
                param($p, $ctx, $state)
                $prof = $state.Profile
                $scope = Get-ConfigValue $ctx.Config 'scope' 'User'
                $previous = Get-DevToolState
                $keys = New-Object System.Collections.Generic.List[string]
                # Proxy: el perfil define el estado completo (sin proxy = se quitan las variables)
                foreach ($var in $script:ProxyVars) {
                    $value = if ($prof.Proxy) { $prof.Proxy[$var] } else { $null }
                    Set-OrClearEnvVariable $var $value $scope
                }
                foreach ($k in $prof.Env.Keys) { Set-OrClearEnvVariable $k $prof.Env[$k] $scope; $keys.Add($k) }
                # Variables que puso el perfil anterior y este no define
                foreach ($old in @($previous.envKeys)) {
                    if ($old -and -not $prof.Env.Contains($old)) { Set-OrClearEnvVariable $old $null $scope }
                }
                $state.EnvKeys = $keys.ToArray()
                if (-not $script:DryRun) { Send-EnvironmentChange }
            }
        }
        @{ Name = 'Certificados'; Run = {
                param($p, $ctx, $state)
                if (-not ($state.Profile.InstallCerts -or $p.InstallCerts)) { Write-Log 'El perfil no instala certificados (installCerts / -InstallCerts).'; return }
                $domains = if ($state.Profile.DomainsFile) { $state.Profile.DomainsFile } else { $ctx.DomainsPath }
                $certCtx = [pscustomobject]@{ Config = $ctx.Config; ConfigDir = $ctx.ConfigDir; DomainsPath = $domains }
                $jdks = if ($state.Java) { @($state.Java) } else { $null }
                Invoke-CertsCommand -Ctx $certCtx -Jdks $jdks -UseDefault
            }
        }
        @{ Name = 'Registrar perfil activo'; Run = {
                param($p, $ctx, $state)
                if ($script:DryRun) { Write-Log "[DRY-RUN] Perfil activo: $($state.Profile.Name)"; return }
                Save-DevToolState ([ordered]@{ activeProfile = $state.Profile.Name; appliedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'); envKeys = @($state.EnvKeys) })
                Write-Log "Perfil activo: $($state.Profile.Name). Abre una terminal nueva para ver los cambios." -Level Ok
                [ordered]@{ profile = $state.Profile.Name; java = $(if ($state.Java) { $state.Java.Name }); envKeys = @($state.EnvKeys) }
            }
        }
    )
}

# ---------- Registro de comandos ----------

Register-DevToolCommand 'Profile' 'Perfiles por empresa: JDK, Maven, settings.xml, proxy, variables y certificados de una vez' -Group 'Java y Maven' -NeedsSettings -Actions @(
    New-DevToolAction 'List' 'Perfiles definidos en profiles.json y cual esta activo' `
        -Run { param($p, $ctx) Show-DevToolProfiles (Get-ProfilesConfig $ctx.ProfilesConfigPath) }
    New-DevToolAction 'Current' 'Perfil activo' `
        -Run {
        param($p, $ctx)
        $s = Get-DevToolState
        if ($s.activeProfile) { Write-Log "Perfil activo: $($s.activeProfile) (desde $($s.appliedAt))" -Level Ok } else { Write-Log 'No hay perfil activo.' -Level Warn }
        [ordered]@{ active = $s.activeProfile; appliedAt = $s.appliedAt; envKeys = @($s.envKeys) }
    }
    New-DevToolAction 'Use' 'Aplica un perfil completo (pasos: Java/Maven, settings.xml, proxy y variables, certificados)' -Effect write -Params @(
        New-DevToolParam Name -Required -Alias 'Profile' -Help 'Nombre del perfil'
        New-DevToolParam InstallCerts -Type switch -Help 'Instalar certificados aunque el perfil no lo indique'
    ) -Examples @('dev-tool Profile Use -Name empresa-a') -Steps (Get-ProfileUseSteps)
)
