# Pasos de "Profile Use" (Java/Maven, settings.xml, proxy y variables, certificados) y comando Profile.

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
