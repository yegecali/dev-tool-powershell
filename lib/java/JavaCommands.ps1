# Comandos Versions, Env, Certs, All y Status.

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
