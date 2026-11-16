# H2: configuracion (h2.json), jar (busqueda y descarga) y JDK.

function Get-H2Config {
    param([Parameter(Mandatory)][string]$Path, [string]$FallbackJavaHome, $JavaVersions)
    $json = Read-JsonFile $Path
    $configDir = Split-Path (Resolve-Path $Path).Path -Parent

    $databases = @(foreach ($d in @(Get-ConfigValue $json 'databases' @())) {
            $name = [string](Get-ConfigValue $d 'name')
            if (-not $name) { continue }
            [pscustomobject]@{
                Name        = $name
                User        = Get-ConfigValue $d 'user' 'sa'
                Password    = [Environment]::ExpandEnvironmentVariables([string](Get-ConfigValue $d 'password' ''))
                UrlOptions  = [string](Get-ConfigValue $d 'urlOptions' '')
                InitScripts = @(Get-ConfigValue $d 'initScripts' @() | ForEach-Object { Resolve-ConfigPath $_ $configDir })
            }
        })
    if ($databases.Count -eq 0) { throw "h2.json: define al menos una base en 'databases'." }

    [pscustomobject]@{
        ConfigDir   = $configDir
        Jar         = Resolve-ConfigPath (Get-ConfigValue $json 'jar') $configDir
        Version     = Get-ConfigValue $json 'version' '2.3.232'
        JavaHome    = Resolve-ToolJavaHome $json $configDir $FallbackJavaHome $JavaVersions 'h2.json'
        BaseDir     = Resolve-ConfigPath (Get-ConfigValue $json 'baseDir' '%USERPROFILE%\h2-data') $configDir
        TcpPort     = [int](Get-ConfigValue $json 'tcpPort' 9192)
        WebPort     = [int](Get-ConfigValue $json 'webPort' 8082)
        TcpPassword = Get-ConfigValue $json 'tcpPassword' 'h2-shutdown'
        AllowOthers = [bool](Get-ConfigValue $json 'allowOthers' $false)
        IfNotExists = [bool](Get-ConfigValue $json 'ifNotExists' $true)
        TimeoutSec  = [int](Get-ConfigValue $json 'startupTimeoutSeconds' 20)
        Default     = Get-ConfigValue $json 'default' $databases[0].Name
        Window      = Get-ConfigValue $json 'window' 'auto'
        Databases   = $databases
    }
}

function Get-H2CtxConfig($ctx) { Get-H2Config $ctx.H2ConfigPath $ctx.JavaHome $ctx.JavaVersions }

function Get-H2MavenDir { Join-Path $env:USERPROFILE '.m2\repository\com\h2database\h2' }

# 'jar' puede ser el archivo o una carpeta; si esta vacio se busca la ultima version en ~/.m2.
function Find-H2Jar {
    param($Cfg)
    $candidates = @()
    if ($Cfg.Jar) {
        if (Test-Path $Cfg.Jar -PathType Leaf) { return $Cfg.Jar }
        if (Test-Path $Cfg.Jar -PathType Container) { $candidates += Get-ChildItem $Cfg.Jar -Filter 'h2*.jar' -Recurse -Depth 2 }
    }
    if (Test-Path (Get-H2MavenDir)) { $candidates += Get-ChildItem (Get-H2MavenDir) -Filter 'h2-*.jar' -Recurse }
    $best = $candidates | Where-Object { $_.Name -match '^h2-(\d+(\.\d+)*)\.jar$' } |
        Sort-Object { [version]($_.Name -replace '^h2-|\.jar$') } -Descending | Select-Object -First 1
    if ($best) { return $best.FullName }
    throw "No se encontro el jar de H2. Configura 'jar' en h2.json o ejecuta la accion Download."
}

function Install-H2Jar {
    param($Cfg)
    $v = $Cfg.Version
    $target = Join-Path (Get-H2MavenDir) "$v\h2-$v.jar"
    Write-Log "Descargando H2 $v" -Level Step
    if (Test-Path $target) { Write-Log "Ya existe $target" -Level Ok; return }
    $url = "https://repo1.maven.org/maven2/com/h2database/h2/$v/h2-$v.jar"
    if ($script:DryRun) { Write-Log "[DRY-RUN] $url -> $target"; return }
    New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $prev = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try { Invoke-WebRequest -Uri $url -OutFile $target -UseBasicParsing }
    catch { Remove-Item $target -ErrorAction SilentlyContinue; throw "No se pudo descargar $url : $($_.Exception.Message)" }
    finally { $ProgressPreference = $prev }
    Write-Log "H2 descargado en $target" -Level Ok
}

function Get-H2JavaExe {
    param($Cfg)
    if ($Cfg.JavaHome) {
        $exe = Join-Path $Cfg.JavaHome 'bin\java.exe'
        if (Test-Path $exe) { return $exe }
        throw "JDK invalido para H2: $($Cfg.JavaHome)"
    }
    $cmd = Get-Command java -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    throw 'H2 necesita Java: define java.versions en settings.json o javaVersion en h2.json.'
}

function Get-H2Database {
    param($Cfg, [string]$Name)
    if (-not $Name) { $Name = $Cfg.Default }
    $db = $Cfg.Databases | Where-Object { $_.Name -eq $Name } | Select-Object -First 1
    if (-not $db) { throw "No hay una base '$Name' en h2.json. Disponibles: $(($Cfg.Databases | ForEach-Object Name) -join ', ')" }
    $db
}
