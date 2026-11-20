# Jar: configuracion (jars.json), apps configuradas por nombre.

function Get-JarsConfig {
    param([Parameter(Mandatory)][string]$Path, [string]$FallbackJavaHome, $JavaVersions)
    $json = Read-JsonFile $Path
    $configDir = Split-Path (Resolve-Path $Path).Path -Parent

    $apps = @(foreach ($a in @(Get-ConfigValue $json 'apps' @())) {
            $name = [string](Get-ConfigValue $a 'name')
            if (-not $name) { continue }
            $jar = Resolve-ConfigPath (Get-ConfigValue $a 'jar') $configDir
            $port = [int](Get-ConfigValue $a 'port' 0)
            $url = [string](Get-ConfigValue $a 'url' '')
            if (-not $url -and $port) { $url = "http://localhost:$port" }
            $envRaw = Get-ConfigValue $a 'env' $null
            $envMap = [ordered]@{}
            if ($envRaw) { foreach ($p in $envRaw.PSObject.Properties) { $envMap[$p.Name] = [Environment]::ExpandEnvironmentVariables([string]$p.Value) } }
            [pscustomobject]@{
                Name = $name; Jar = $jar
                JavaHome = Resolve-ToolJavaHome $a $configDir $FallbackJavaHome $JavaVersions "jars.json ($name)"
                Args = @(Get-ConfigValue $a 'args' @())
                JarArgs = @(Get-ConfigValue $a 'jarArgs' @())
                Env = $envMap
                WorkingDirectory = $(if (Get-ConfigValue $a 'workingDirectory') { Resolve-ConfigPath (Get-ConfigValue $a 'workingDirectory') $configDir } else { $configDir })
                Port = $port; Url = $url
                Window = Get-ConfigValue $a 'window' 'auto'
                TimeoutSec = [int](Get-ConfigValue $a 'startupTimeoutSeconds' 30)
            }
        })

    [pscustomobject]@{ ConfigDir = $configDir; Apps = $apps }
}

function Get-JarsCtxConfig($ctx) { Get-JarsConfig $ctx.JarsConfigPath $ctx.JavaHome $ctx.JavaVersions }

function Get-JarApp {
    param($Cfg, [string]$Name)
    if (-not $Name) {
        if ($Cfg.Apps.Count -eq 1) { return $Cfg.Apps[0] }
        throw (New-UsageError "Falta -Name <app>. Configuradas en jars.json: $(($Cfg.Apps | ForEach-Object Name) -join ', ').")
    }
    $app = $Cfg.Apps | Where-Object { $_.Name -eq $Name } | Select-Object -First 1
    if (-not $app) { throw (New-UsageError "No hay una app '$Name' en jars.json. Disponibles: $(($Cfg.Apps | ForEach-Object Name) -join ', ').") }
    $app
}

function Get-JarJavaExe {
    param($App)
    if ($App.JavaHome) {
        $exe = Join-Path $App.JavaHome 'bin\java.exe'
        if (Test-Path $exe) { return $exe }
        throw "JDK invalido para '$($App.Name)': $($App.JavaHome)"
    }
    $cmd = Get-Command java -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    throw "'$($App.Name)' necesita Java: define java.versions en settings.json o javaVersion/javaHome en jars.json."
}
