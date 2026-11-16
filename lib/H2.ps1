# Base de datos H2: servidor TCP + consola web, consultas, scripts y exportacion.
# Usa las herramientas incluidas en el jar de H2 (org.h2.tools.Server / Shell / RunScript / Script).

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

function Test-H2Server($Cfg) { Test-TcpPort 'localhost' $Cfg.TcpPort }

# Con el servidor arriba se conecta por TCP; si no, abre el archivo directamente (modo embebido).
function Get-H2Url {
    param($Cfg, $Db, [switch]$Tcp)
    if ($Tcp -or (Test-H2Server $Cfg)) { return "jdbc:h2:tcp://localhost:$($Cfg.TcpPort)/$($Db.Name)$($Db.UrlOptions)" }
    $file = (Join-Path $Cfg.BaseDir $Db.Name) -replace '\\', '/'
    "jdbc:h2:file:$file$($Db.UrlOptions)"
}

# Windows PowerShell 5.1 no escapa comillas dobles al pasar argumentos a un exe.
function ConvertTo-NativeArgument([string]$Value) {
    $legacy = $PSVersionTable.PSVersion.Major -lt 7 -or
    ((Get-Variable PSNativeCommandArgumentPassing -ValueOnly -ErrorAction SilentlyContinue) -eq 'Legacy')
    if ($legacy) { $Value -replace '"', '\"' } else { $Value }
}

function Invoke-H2Tool {
    param($Cfg, [string]$Class, [string[]]$Arguments)
    $java = Get-H2JavaExe $Cfg
    $jar = Find-H2Jar $Cfg
    $res = Invoke-Native -FilePath $java -ArgumentList (@('-cp', $jar, $Class) + $Arguments)
    $errors = @($res.Output | Where-Object { $_ -match '^(Error: |Exception in thread|org\.h2\.jdbc\.\w+Exception)' })
    if ($res.ExitCode -ne 0 -or $errors.Count -gt 0) {
        $msg = if ($errors) { $errors -join ' ' } else { $res.Output -join ' ' }
        throw "H2: $($msg -replace '\s*\[\d+-\d+\]$', '')"
    }
    $res.Output
}

# Password vacio: PS 5.1 descarta argumentos '' (hay que pasar '""'); PS 7 si pasa '' correctamente.
# -CommandLine: para Start-Process, que recibe la linea ya armada.
function Get-H2ConnectionArgs($Cfg, $Db, [switch]$CommandLine) {
    $legacy = $PSVersionTable.PSVersion.Major -lt 7 -or
    ((Get-Variable PSNativeCommandArgumentPassing -ValueOnly -ErrorAction SilentlyContinue) -eq 'Legacy')
    $password = if ($Db.Password) { $Db.Password } elseif ($CommandLine -or $legacy) { '""' } else { '' }
    @('-url', (Get-H2Url $Cfg $Db), '-user', $Db.User, '-password', $password)
}

# Archivo de la consola web con una conexion guardada por cada base de h2.json (aparecen en el desplegable).
function Write-H2ConsoleSettings {
    param($Cfg)
    $lines = @('webAllowOthers=' + $Cfg.AllowOthers.ToString().ToLower(), "webPort=$($Cfg.WebPort)", 'webSSL=false')
    $i = 0
    foreach ($db in $Cfg.Databases) {
        $url = Get-H2Url $Cfg $db -Tcp
        $lines += ("{0}=H2 {1}|org.h2.Driver|{2}|{3}" -f $i, $db.Name, ($url -replace ':', '\:' -replace '=', '\='), $db.User)
        $i++
    }
    Set-Content -Path (Join-Path $Cfg.BaseDir '.h2.server.properties') -Value $lines -Encoding ASCII
}

function Start-H2Server {
    param($Cfg)
    Write-Log "Levantando H2 (tcp $($Cfg.TcpPort), web $($Cfg.WebPort))" -Level Step
    if (Test-H2Server $Cfg) { Write-Log "H2 ya esta corriendo en el puerto $($Cfg.TcpPort)." -Level Warn; return Get-H2Status $Cfg }
    if (Test-TcpPort 'localhost' $Cfg.WebPort) { throw "El puerto web $($Cfg.WebPort) ya esta en uso. Cambia webPort en h2.json." }
    $java = Get-H2JavaExe $Cfg
    $jar = Find-H2Jar $Cfg
    if ($script:DryRun) { Write-Log "[DRY-RUN] Se levantaria H2 con $jar"; return }

    New-Item -ItemType Directory -Force $Cfg.BaseDir | Out-Null
    Write-H2ConsoleSettings $Cfg
    $serverArgs = @('-cp', $jar, 'org.h2.tools.Server',
        '-tcp', '-tcpPort', $Cfg.TcpPort, '-tcpPassword', $Cfg.TcpPassword,
        '-web', '-webPort', $Cfg.WebPort,
        '-baseDir', $Cfg.BaseDir, '-properties', $Cfg.BaseDir)
    if ($Cfg.AllowOthers) { $serverArgs += @('-tcpAllowOthers', '-webAllowOthers') }
    if ($Cfg.IfNotExists) { $serverArgs += '-ifNotExists' }

    $proc = Start-ManagedService -Name 'h2' -FilePath $java -ArgumentList $serverArgs -WorkingDirectory $Cfg.BaseDir -WindowMode $Cfg.Window -Title 'H2'
    Wait-ManagedService -Name 'h2' -Process $proc -TimeoutSeconds $Cfg.TimeoutSec -Label 'H2' -Ready { Test-H2Server $Cfg }
    Write-Log "H2 levantado. Datos en $($Cfg.BaseDir)" -Level Ok
    foreach ($db in $Cfg.Databases) { Write-Log ("{0,-12} {1}  (user {2})" -f $db.Name, (Get-H2Url $Cfg $db -Tcp), $db.User) }
    Write-Log "Consola web: http://localhost:$($Cfg.WebPort)"
    Get-H2Status $Cfg
}

function Stop-H2Server {
    param($Cfg)
    Write-Log 'Deteniendo H2' -Level Step
    if ($script:DryRun) { Write-Log '[DRY-RUN] Se detendria H2'; return }
    if (Test-H2Server $Cfg) {
        # Cierra las bases de forma ordenada; la consola web sigue viva en el mismo proceso
        try { [void](Invoke-H2Tool $Cfg 'org.h2.tools.Server' @('-tcpShutdown', "tcp://localhost:$($Cfg.TcpPort)", '-tcpPassword', $Cfg.TcpPassword)) }
        catch { Write-Log "tcpShutdown: $($_.Exception.Message)" -Level Warn }
    }
    [void](Stop-ManagedService 'h2' -Fallback {
            $procs = @(Get-CimInstance Win32_Process -Filter "Name = 'java.exe' OR Name = 'javaw.exe'" |
                Where-Object { $_.CommandLine -match 'org\.h2\.tools\.Server' -and $_.CommandLine -match "-tcpPort\s+`"?$($Cfg.TcpPort)\b" })
            foreach ($proc in $procs) { Stop-Process -Id $proc.ProcessId -Force; Write-Log "Proceso H2 detenido (PID $($proc.ProcessId))." -Level Ok }
            if ($procs.Count -eq 0 -and -not (Test-H2Server $Cfg)) { Write-Log 'H2 no esta corriendo.' -Level Warn }
        })
}

function Get-H2Status($Cfg) {
    $jar = try { Find-H2Jar $Cfg } catch { $null }
    $java = try { Get-H2JavaExe $Cfg } catch { $null }
    [ordered]@{
        running = (Test-H2Server $Cfg); tcpPort = $Cfg.TcpPort; webRunning = (Test-TcpPort 'localhost' $Cfg.WebPort)
        consoleUrl = "http://localhost:$($Cfg.WebPort)"; jar = $jar; java = $java; baseDir = $Cfg.BaseDir
        databases = @($Cfg.Databases | ForEach-Object {
                $file = Join-Path $Cfg.BaseDir "$($_.Name).mv.db"
                [ordered]@{
                    name = $_.Name; default = ($_.Name -eq $Cfg.Default); url = (Get-H2Url $Cfg $_ -Tcp); user = $_.User
                    exists = (Test-Path $file); sizeBytes = $(if (Test-Path $file) { (Get-Item $file).Length } else { 0 })
                }
            })
        service = (Get-ManagedServiceInfo 'h2')
    }
}

function Show-H2Status {
    param($Cfg)
    Write-Log 'Estado de H2' -Level Step
    $s = Get-H2Status $Cfg
    if ($s.jar) { Write-Log "Jar: $($s.jar)" -Level Ok } else { Write-Log "No se encontro el jar de H2 (dev-tool H2 Download)." -Level Warn }
    Write-Log "Java: $(if ($s.java) { $s.java } else { '(no encontrado)' })"
    Write-Log "Servidor TCP :$($Cfg.TcpPort) -> $(if ($s.running) { 'arriba' } else { 'abajo' })" -Level $(if ($s.running) { 'Ok' } else { 'Warn' })
    Write-Log "Consola web  :$($Cfg.WebPort) -> $(if ($s.webRunning) { "arriba ($($s.consoleUrl))" } else { 'abajo' })" -Level $(if ($s.webRunning) { 'Ok' } else { 'Warn' })
    if ($s.service.managed) { Write-Log "Proceso registrado: PID $($s.service.pid) ($($s.service.mode))$(if ($s.service.log) { ", log: $($s.service.log)" })" }
    Write-Log "Bases en $($Cfg.BaseDir)" -Level Step
    foreach ($db in $s.databases) {
        $size = if ($db.exists) { '{0:N1} MB' -f ($db.sizeBytes / 1MB) } else { '(aun no creada)' }
        Write-Log ("{0,-12} {1,-16} {2}{3}" -f $db.name, $size, $db.url, $(if ($db.default) { ' (default)' } else { '' }))
    }
    $s
}

function Open-H2Console {
    param($Cfg)
    if (-not (Test-TcpPort 'localhost' $Cfg.WebPort)) { throw 'La consola web no esta levantada. Usa la accion Start.' }
    Write-CommandStart 'Launch' "navegador http://localhost:$($Cfg.WebPort)"
    Start-Process "http://localhost:$($Cfg.WebPort)"
    Write-Log "Consola abierta en el navegador. Elige la conexion guardada 'H2 <base>' en el desplegable." -Level Ok
}

<#
  Salida del Shell de H2 -> objetos:
     ID | NOMBRE     | EMAIL
     1  | Ana Torres | ana@example.com
     (2 rows, 3 ms)
  Para INSERT/UPDATE/DDL devuelve @{ updateCount = n }.
#>
function ConvertFrom-H2ShellOutput([string[]]$Lines) {
    $lines = @($Lines | Where-Object { $_ -ne $null })
    $update = $lines | Where-Object { $_ -match '^\(Update count: (\d+)' } | Select-Object -First 1
    if ($update) { return [ordered]@{ updateCount = [int]($update -replace '^\(Update count: (\d+).*$', '$1') } }
    $end = [Array]::FindIndex([string[]]$lines, [Predicate[string]] { param($l) $l -match '^\(\d+ rows?, ' })
    if ($end -lt 1) { return , @() }
    $split = { param($l) @($l -split ' \| ' | ForEach-Object { $_.Trim() }) }
    $header = & $split $lines[0]
    $rows = for ($i = 1; $i -lt $end; $i++) {
        $cells = & $split $lines[$i]
        $row = [ordered]@{}
        for ($c = 0; $c -lt $header.Count; $c++) {
            $v = if ($c -lt $cells.Count) { $cells[$c] } else { $null }
            $row[$header[$c]] = if ($v -eq 'null') { $null } else { $v }
        }
        $row
    }
    , @($rows | Where-Object { $null -ne $_ })
}

function Invoke-H2Sql {
    param($Cfg, [string]$Database, [string]$Sql)
    if (-not $Sql) { throw 'Falta la consulta (-Sql).' }
    $db = Get-H2Database $Cfg $Database
    Write-Log "[$($db.Name)] $Sql" -Level Step
    if ($script:DryRun -and $Sql -notmatch '^\s*(SELECT|SHOW|EXPLAIN|WITH)\b') { Write-Log '[DRY-RUN] La sentencia modifica datos: no se ejecuta.'; return }
    $out = @(Invoke-H2Tool $Cfg 'org.h2.tools.Shell' ((Get-H2ConnectionArgs $Cfg $db) + @('-sql', (ConvertTo-NativeArgument $Sql))))
    $out | Out-Host
    ConvertFrom-H2ShellOutput $out
}

function Assert-SqlIdentifier([string]$Name) {
    if ($Name -notmatch '^[A-Za-z_][\w$]*(\.[A-Za-z_][\w$]*)?$') { throw (New-UsageError "Nombre de tabla invalido: '$Name' (usa TABLA o ESQUEMA.TABLA).") }
}

function Show-H2Tables {
    param($Cfg, [string]$Database)
    Invoke-H2Sql $Cfg $Database ("SELECT TABLE_SCHEMA, TABLE_NAME, TABLE_TYPE FROM INFORMATION_SCHEMA.TABLES " +
        "WHERE TABLE_SCHEMA <> 'INFORMATION_SCHEMA' ORDER BY TABLE_SCHEMA, TABLE_NAME")
}

function Show-H2Table {
    param($Cfg, [string]$Database, [string]$Table)
    if (-not $Table) { throw 'Falta la tabla (-Table).' }
    Assert-SqlIdentifier $Table
    $parts = $Table.Split('.')
    $where = "UPPER(TABLE_NAME) = UPPER('$($parts[-1])')"
    if ($parts.Count -eq 2) { $where += " AND UPPER(TABLE_SCHEMA) = UPPER('$($parts[0])')" }
    Invoke-H2Sql $Cfg $Database ("SELECT COLUMN_NAME, DATA_TYPE, CHARACTER_MAXIMUM_LENGTH AS LONGITUD, IS_NULLABLE, COLUMN_DEFAULT " +
        "FROM INFORMATION_SCHEMA.COLUMNS WHERE $where ORDER BY ORDINAL_POSITION")
}

function Show-H2Rows {
    param($Cfg, [string]$Database, [string]$Table, [int]$Limit = 20)
    if (-not $Table) { throw 'Falta la tabla (-Table).' }
    Assert-SqlIdentifier $Table
    if ($Limit -le 0) { $Limit = 20 }
    Invoke-H2Sql $Cfg $Database "SELECT * FROM $Table LIMIT $Limit"
}

function Invoke-H2Script {
    param($Cfg, [string]$Database, [string]$ScriptFile)
    if (-not $ScriptFile -or -not (Test-Path $ScriptFile)) { throw "No existe el script SQL: $ScriptFile" }
    $db = Get-H2Database $Cfg $Database
    $file = (Resolve-Path $ScriptFile).Path
    Write-Log "[$($db.Name)] Ejecutando $file" -Level Step
    if ($script:DryRun) { Write-Log '[DRY-RUN] no se ejecuta'; return }
    $out = Invoke-H2Tool $Cfg 'org.h2.tools.RunScript' ((Get-H2ConnectionArgs $Cfg $db) + @('-script', $file, '-showResults'))
    $out | Select-Object -Last 30 | Out-Host
    Write-Log 'Script ejecutado.' -Level Ok
    [ordered]@{ database = $db.Name; script = $file }
}

function Initialize-H2Database {
    param($Cfg, [string]$Database)
    $db = Get-H2Database $Cfg $Database
    if ($db.InitScripts.Count -eq 0) { Write-Log "La base '$($db.Name)' no tiene initScripts en h2.json." -Level Warn; return }
    , @(foreach ($s in $db.InitScripts) { Invoke-H2Script $Cfg $db.Name $s })
}

function Export-H2Database {
    param($Cfg, [string]$Database, [string]$ScriptFile)
    $db = Get-H2Database $Cfg $Database
    if (-not $ScriptFile) {
        $dir = Join-Path $Cfg.BaseDir 'backups'
        New-Item -ItemType Directory -Force $dir | Out-Null
        $ScriptFile = Join-Path $dir ("{0}-{1}.sql" -f $db.Name, (Get-Date -Format 'yyyyMMdd-HHmmss'))
    }
    Write-Log "[$($db.Name)] Exportando a $ScriptFile" -Level Step
    [void](Invoke-H2Tool $Cfg 'org.h2.tools.Script' ((Get-H2ConnectionArgs $Cfg $db) + @('-script', $ScriptFile)))
    Write-Log "Exportado (se restaura con: H2 RunScript -Database $($db.Name) -ScriptFile <archivo>)." -Level Ok
    [ordered]@{ database = $db.Name; file = $ScriptFile }
}

function Open-H2Shell {
    param($Cfg, [string]$Database)
    Assert-Interactive 'El shell SQL de H2' 'Usa la accion Query -Sql "..." o RunScript -ScriptFile <archivo>.'
    $db = Get-H2Database $Cfg $Database
    $shellArgs = @('-cp', (Find-H2Jar $Cfg), 'org.h2.tools.Shell') + (Get-H2ConnectionArgs $Cfg $db -CommandLine)
    [void](Start-Detached (Get-H2JavaExe $Cfg) $shellArgs $Cfg.BaseDir "H2 Shell")
    Write-Log "Shell SQL de '$($db.Name)' abierto en otra ventana (escribe 'exit' para salir)." -Level Ok
}

# ---------- Registro de comandos ----------

function Get-H2CtxConfig($ctx) { Get-H2Config $ctx.H2ConfigPath $ctx.JavaHome $ctx.JavaVersions }

$h2Db = { New-DevToolParam Database -Help 'Base de h2.json (default: "default")' }
Register-DevToolCommand 'H2' 'Base de datos H2: servidor, consola web, consultas, scripts y exportacion' -Group 'Servicios' -Menu { Show-H2Menu $ctx } -Actions @(
    New-DevToolAction 'Download' 'Descarga el jar de H2 (version de h2.json) a ~\.m2' -Effect write `
        -Run { param($p, $ctx) Install-H2Jar (Get-H2CtxConfig $ctx) }
    New-DevToolAction 'Start' 'Levanta el servidor TCP + consola web y espera a que responda' -Effect window `
        -Run { param($p, $ctx) Start-H2Server (Get-H2CtxConfig $ctx) }
    New-DevToolAction 'Stop' 'Detiene el servidor' -Effect write `
        -Run { param($p, $ctx) Stop-H2Server (Get-H2CtxConfig $ctx) }
    New-DevToolAction 'Status' 'Jar, Java, puertos y bases (tamano, URL JDBC)' `
        -Run { param($p, $ctx) Show-H2Status (Get-H2CtxConfig $ctx) }
    New-DevToolAction 'Logs' 'Ultimas lineas del log del servidor (modo oculto)' -Params @(
        New-DevToolParam Lines -Type int -Default 60 -Help 'Cantidad de lineas'
    ) -Run { param($p, $ctx) Show-ManagedServiceLog 'h2' $p.Lines }
    New-DevToolAction 'Console' 'Abre la consola web en el navegador' -Effect window `
        -Run { param($p, $ctx) Open-H2Console (Get-H2CtxConfig $ctx) }
    New-DevToolAction 'Tables' 'Lista las tablas' -Params @((& $h2Db)) `
        -Run { param($p, $ctx) Show-H2Tables (Get-H2CtxConfig $ctx) $p.Database }
    New-DevToolAction 'Describe' 'Columnas de una tabla' -Params @(
        (& $h2Db); New-DevToolParam Table -Required -Help 'TABLA o ESQUEMA.TABLA'
    ) -Run { param($p, $ctx) Show-H2Table (Get-H2CtxConfig $ctx) $p.Database $p.Table }
    New-DevToolAction 'Select' 'Primeras filas de una tabla' -Params @(
        (& $h2Db); New-DevToolParam Table -Required -Help 'TABLA o ESQUEMA.TABLA'; New-DevToolParam Limit -Type int -Default 20 -Help 'Cantidad de filas'
    ) -Run { param($p, $ctx) Show-H2Rows (Get-H2CtxConfig $ctx) $p.Database $p.Table $p.Limit }
    New-DevToolAction 'Query' 'Ejecuta una sentencia SQL (data = filas o updateCount)' -Effect write -Params @(
        (& $h2Db); New-DevToolParam Sql -Required -Help 'Una sentencia SQL'
    ) -Run { param($p, $ctx) Invoke-H2Sql (Get-H2CtxConfig $ctx) $p.Database $p.Sql }
    New-DevToolAction 'RunScript' 'Ejecuta un archivo .sql' -Effect write -Params @(
        (& $h2Db); New-DevToolParam ScriptFile -Required -Help 'Ruta del .sql'
    ) -Run { param($p, $ctx) Invoke-H2Script (Get-H2CtxConfig $ctx) $p.Database $p.ScriptFile }
    New-DevToolAction 'Init' 'Ejecuta los initScripts de la base' -Effect write -Params @((& $h2Db)) `
        -Run { param($p, $ctx) Initialize-H2Database (Get-H2CtxConfig $ctx) $p.Database }
    New-DevToolAction 'Export' 'Dump SQL de la base (default en <baseDir>\backups)' -Params @(
        (& $h2Db); New-DevToolParam ScriptFile -Help 'Archivo de salida'
    ) -Run { param($p, $ctx) Export-H2Database (Get-H2CtxConfig $ctx) $p.Database $p.ScriptFile }
    New-DevToolAction 'Shell' 'Shell SQL interactivo' -Effect interactive -Params @((& $h2Db)) `
        -Run { param($p, $ctx) Open-H2Shell (Get-H2CtxConfig $ctx) $p.Database }
)
